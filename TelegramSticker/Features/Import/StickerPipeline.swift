import Foundation

/// Files of one sticker that are ready for the library.
nonisolated struct PreparedSticker: Sendable {
    let id: String
    let image: URL
    var animation: URL? = nil
    var playback: URL? = nil
    var quality: String? = nil
}

nonisolated enum StickerOutcome: Sendable {
    case prepared(PreparedSticker)
    case failed(ImportFailure)
}

/// Takes one sticker from the server to files the library can publish, trying again when that can help.
nonisolated struct StickerPipeline: Sendable {
    let packName: String
    let client: WorkerClient
    let directory: URL

    // Process-wide, because every pack of a batch has its own coordinator. A slot covers one
    // whole attempt, so the next files download while one animation is being converted.
    private static let slots = RequestGate(limit: 8)
    private static let conversions = RequestGate(limit: 1)
    private static let attempts = 6

    private enum Attempt: Sendable {
        case prepared(PreparedSticker)
        case failed(ImportFailure, retryAfter: Int)
    }

    @concurrent func prepare(_ sticker: RemoteSticker) async throws -> StickerOutcome {
        try await DiagnosticContext.$packName.withValue(packName) {
            var number = 1
            while true {
                let current = number
                switch try await Self.slots.withPermit({ try await attempt(sticker, number: current) }) {
                case .prepared(let result): return .prepared(result)
                case .failed(let failure, let retryAfter):
                    guard failure.retriesAutomatically, number < Self.attempts else { return .failed(failure) }
                    let seconds = max(min(30, pow(2, Double(number))), Double(retryAfter))
                    try await Task.sleep(for: .seconds(seconds + Double.random(in: 0.2...1.5)))
                    number += 1
                }
            }
        }
    }

    private func attempt(_ sticker: RemoteSticker, number: Int) async throws -> Attempt {
        try await BackgroundWork.shared.waitForExecution()
        let files = StickerJobFiles(directory: directory, stickerID: sticker.id)
        if let ready = reuse(files, of: sticker) { return .prepared(ready) }

        let started = ContinuousClock.now
        var stage = ImportFailure.Stage.download
        var input = "receivedBytes=unknown magic16=unknown"
        defer { try? FileManager.default.removeItem(at: files.source) }
        do {
            _ = try await client.assetFile(pack: packName, sticker: sticker, destination: files.source, policy: .background)
            let original = try Data(contentsOf: files.source, options: .mappedIfSafe)
            input = "receivedBytes=\(original.count) magic16=\(original.prefix(16).map { String(format: "%02x", $0) }.joined())"
            await log("DOWNLOADED", sticker, "attempt=\(number)/\(Self.attempts) elapsed=\(started.duration(to: .now)) format=\(sticker.format) dimensions=\(sticker.width)x\(sticker.height) declaredBytes=\(sticker.fileSize.map(String.init) ?? "unknown") \(input)")

            stage = .conversion
            let converted = try await convert(original, sticker, to: files.animation)
            // Outside the conversion gate: the keyboard copy of one sticker is built while the next one converts.
            let playback = sticker.isAnimated ? buildPlayback(files) : nil
            try Task.checkCancellation()

            stage = .saving
            if let quality = converted.quality { try quality.write(to: files.quality, atomically: true, encoding: .utf8) }
            else { try? FileManager.default.removeItem(at: files.quality) }
            // Last, because a later run takes this file as proof that the others are complete.
            try converted.image.write(to: files.image, options: .atomic)
            return .prepared(PreparedSticker(id: sticker.id, image: files.image, animation: sticker.isAnimated ? files.animation : nil,
                                             playback: playback, quality: converted.quality))
        } catch {
            if error is CancellationError || Task.isCancelled { throw CancellationError() }
            let failure = ImportFailure.record(sticker: sticker, stage: stage, error: error)
            let next = !failure.retriesAutomatically ? "stop" : number < Self.attempts ? "retry" : "exhausted"
            await log("FAIL", sticker, "code=\(failure.code) attempt=\(number)/\(Self.attempts) elapsed=\(started.duration(to: .now)) \(input) next=\(next) " + (failure.technicalDetails ?? failure.message))
            if case let StickerImportError.server(_, _, retryAfter) = error { return .failed(failure, retryAfter: retryAfter) }
            return .failed(failure, retryAfter: 0)
        }
    }

    /// Files an interrupted run already prepared.
    private func reuse(_ files: StickerJobFiles, of sticker: RemoteSticker) -> PreparedSticker? {
        guard let image = try? Data(contentsOf: files.image, options: .mappedIfSafe), PNGValidation.isValid(image) else { return nil }
        guard sticker.isAnimated else { return PreparedSticker(id: sticker.id, image: files.image) }
        guard GIFValidation.isValid(url: files.animation) else { return nil }
        let playback = GIFValidation.isValid(url: files.playback) ? files.playback : buildPlayback(files)
        return PreparedSticker(id: sticker.id, image: files.image, animation: files.animation, playback: playback,
                               quality: try? String(contentsOf: files.quality, encoding: .utf8))
    }

    /// Optional work: LibraryWriter still builds the file when this one is missing.
    private func buildPlayback(_ files: StickerJobFiles) -> URL? {
        do { try KeyboardPlaybackBuilder.build(from: files.animation, to: files.playback); return files.playback }
        catch { return nil }
    }

    private func convert(_ data: Data, _ sticker: RemoteSticker, to animation: URL) async throws -> (image: Data, quality: String?) {
        let queued = ContinuousClock.now
        return try await Self.conversions.withPermit {
            try await BackgroundWork.shared.waitForExecution()
            let started = ContinuousClock.now
            let result: (image: Data, quality: String?)
            if sticker.isAnimated {
                let converted = try await animate(data, sticker, to: animation)
                result = (converted.poster, converted.quality)
            } else { result = (try await StaticImageConverter().png(from: data), nil) }
            await log("CONVERTED", sticker, "queueWait=\(queued.duration(to: started)) elapsed=\(started.duration(to: .now))")
            return result
        }
    }

    /// Falls back to a smaller, slower animation when the full one is too expensive for this device.
    private func animate(_ data: Data, _ sticker: RemoteSticker, to output: URL) async throws -> ConvertedAnimation {
        var remaining = AnimationQuality.fallback[...]
        while let quality = remaining.popFirst() {
            do {
                var converted = sticker.format == "animated"
                    ? try await TGSConverter.convert(data, output: output, quality: quality)
                    : try await WebMConverter().convert(data, output: output, quality: quality)
                if quality.pixels < AnimationQuality.original.pixels, converted.quality == nil { converted.quality = quality.label }
                return converted
            } catch {
                await log("CONVERSION", sticker, "quality=\(quality.label) " + DownloadDiagnostics.errorDetails(error))
                guard Self.isTooExpensive(error), !remaining.isEmpty else { throw error }
            }
        }
        throw StickerImportError.unsupportedFormat
    }

    private static func isTooExpensive(_ error: Error) -> Bool {
        switch error {
        case StickerImportError.conversionTimeout, WebMConversionFailure.deadline, WebMConversionFailure.image, WebMConversionFailure.output: true
        default: false
        }
    }

    private func log(_ event: String, _ sticker: RemoteSticker, _ detail: String) async {
        await DownloadDiagnostics.shared.record("\(event) pack=\(packName) stickerID=\(sticker.id) " + detail)
    }
}
