import Foundation
import ImageIO
import Testing
import UIKit
@testable import TelegramSticker

nonisolated final class FixtureURLProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var respond: ((URLRequest) throws -> (Int, Data, [String: String]))?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        do {
            let (status, data, headers) = try Self.respond!(request)
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }
    override func stopLoading() {}
}

@Suite(.serialized) @MainActor
struct ImportTests {
    private func fixture(_ name: String) throws -> Data {
        let bundle = Bundle(for: FixtureURLProtocol.self)
        let url = bundle.url(forResource: name, withExtension: "webp") ?? bundle.url(forResource: name, withExtension: "webp", subdirectory: "Fixtures")
        return try Data(contentsOf: #require(url))
    }
    private func client() throws -> WorkerClient {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FixtureURLProtocol.self]
        return WorkerClient(configuration: try WorkerConfiguration(address: "https://fixture.example", accessKey: "private-test-key-long-enough"),
                            session: URLSession(configuration: config))
    }
    private func pack() -> RemotePack {
        RemotePack(name: "testpack", title: "테스트 팩", stickerType: "regular", stickers: [
            RemoteSticker(id: String(repeating: "a", count: 64), format: "static", width: 512, height: 512, emoji: "🙂", fileSize: nil, hasThumbnail: true),
            RemoteSticker(id: String(repeating: "b", count: 64), format: "static", width: 512, height: 512, emoji: nil, fileSize: nil, hasThumbnail: true)
        ])
    }

    @Test func batchContinuesAfterInvalidLinkAndMissingPackAndSkipsDuplicates() async throws {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let reader = LibraryReader(root: root.appendingPathComponent("library"))
        let model = ImportModel(writer: LibraryWriter(reader: reader), root: root.appendingPathComponent("jobs"))
        model.client = try client()
        let data = try fixture("alpha-lossless")
        FixtureURLProtocol.respond = { request in
            let path = request.url!.path
            if path.contains("/missing") { return (404, Data(#"{"error":{"code":"pack_unavailable","retryable":false}}"#.utf8), [:]) }
            if path.contains("/assets/") { return (200, data, [:]) }
            return (200, try JSONEncoder().encode(RemotePack(name: "testpack", title: "테스트", stickerType: "regular", stickers: [
                RemoteSticker(id: String(repeating: "a", count: 64), format: "static", width: 512, height: 512, emoji: nil, fileSize: nil, hasThumbnail: false)
            ])), [:])
        }
        #expect(!model.add(text: "잘못된링크"))
        #expect(model.notice?.isError == true && model.items.isEmpty)
        model.add(names: ["missing", "testpack", "TESTPACK"], lookingUp: false)
        #expect(model.items.map(\.name) == ["missing", "testpack"])
        #expect(model.start())
        let deadline = ContinuousClock.now.advanced(by: .seconds(20))
        while model.busy && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        #expect(model.stage == .finished)
        #expect(try reader.snapshot().packs.map(\.id) == ["telegram-testpack"])
        #expect(model.items.map(\.phase) == [.unavailable(StickerImportError.server(code: "pack_unavailable", retryable: false, retryAfter: 2).localizedDescription), .installed])
        // A pack that does not exist is reported once and not offered for another try.
        #expect(model.pending.isEmpty)
        // Links that are already complete are recognised without installing them again.
        let again = ImportModel(writer: LibraryWriter(reader: reader), root: root.appendingPathComponent("jobs"))
        again.client = try client()
        again.add(names: ["testpack"], lookingUp: false)
        while !again.start() && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        while again.busy && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        #expect(again.items.map(\.phase) == [.alreadyInstalled])
    }

    @Test func linkParserAcceptsOnlyExplicitPublicStickerLinks() throws {
        #expect(try StickerLink.parse("  https://t.me/addstickers/My_Pack/ \n") == "my_pack")
        #expect(try StickerLink.parse("https://telegram.me/addstickers/A1") == "a1")
        for link in ["http://t.me/addstickers/a", "https://t.me.evil.test/addstickers/a", "https://t.me:443/addstickers/a",
                     "https://me@t.me/addstickers/a", "https://t.me/addstickers/a?x=1", "https://t.me/addstickers/a#x",
                     "https://t.me/addstickers/%61", "https://t.me/addstickers/a//", "https://t.me/addstickers/../a",
                     "https://t.me/addstickers/" + String(repeating: "a", count: 65), "tg://addstickers?set=a"] {
            #expect(throws: StickerImportError.self) { try StickerLink.parse(link) }
        }
    }

    @Test func serverConfigurationRejectsCredentialURLsAndBotTokens() {
        for address in ["http://fixture.example", "https://a:b@fixture.example", "https://fixture.example/path", "https://fixture.example?token=1"] {
            #expect(throws: StickerImportError.self) { try WorkerConfiguration(address: address, accessKey: "private-test-key-long-enough") }
        }
        #expect(throws: StickerImportError.self) { try WorkerConfiguration(address: "https://fixture.example", accessKey: "123456:THIS_IS_NOT_AN_ACCESS_KEY") }
    }

    @Test func imageIOConvertsLossyAndLosslessWebPWithAlphaAndRejectsAnimation() async throws {
        let converter = StaticImageConverter()
        for name in ["alpha-lossless", "alpha-lossy"] {
            let png = try await converter.png(from: fixture(name))
            #expect(PNGValidation.isValid(png))
            let source = try #require(CGImageSourceCreateWithData(png as CFData, nil))
            let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
            #expect(image.width == 512 && image.height == 512)
            let context = try #require(CGContext(data: nil, width: 512, height: 512, bitsPerComponent: 8, bytesPerRow: 2048,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(image, in: CGRect(x: 0, y: 0, width: 512, height: 512))
            let bytes = try #require(context.data?.assumingMemoryBound(to: UInt8.self))
            let alpha = stride(from: 3, to: 512 * 512 * 4, by: 4).map { bytes[$0] }
            #expect(alpha.contains(0)); #expect(alpha.contains(255)); #expect(alpha.contains { $0 > 0 && $0 < 255 })
        }
        await #expect(throws: StickerImportError.self) { try await converter.png(from: fixture("animated")) }
        await #expect(throws: StickerImportError.self) { try await converter.png(from: Data("broken".utf8)) }
        await #expect(throws: StickerImportError.self) { try await converter.png(from: Data(repeating: 0, count: 2 * 1024 * 1024 + 1)) }
    }

    @Test func clientValidatesMetadataAndDoesNotRetryUnauthorized() async throws {
        let body = try JSONEncoder().encode(pack())
        var requests = 0
        FixtureURLProtocol.respond = { request in
            requests += 1
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer private-test-key-long-enough")
            return (200, body, [:])
        }
        let client = try client()
        #expect(try await client.pack(name: "testpack") == pack())
        await #expect(throws: StickerImportError.self) { try await client.pack(name: "different") }
        requests = 0
        FixtureURLProtocol.respond = { _ in
            requests += 1
            return (401, Data(#"{"error":{"code":"unauthorized","retryable":false}}"#.utf8), [:])
        }
        await #expect(throws: StickerImportError.self) { try await client.pack(name: "testpack") }
        #expect(requests == 1)
    }

    @Test func partialImportIsUsableAndRetryAfterRestartFetchesOnlyMissingFiles() async throws {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let reader = LibraryReader(root: root.appendingPathComponent("library"))
        let writer = LibraryWriter(reader: reader)
        let coordinator = ImportCoordinator(writer: writer, root: root.appendingPathComponent("jobs"))
        let webp = try fixture("alpha-lossless")
        let pack = pack(), client = try client()
        let firstID = pack.stickers[0].id, secondID = pack.stickers[1].id
        let lock = NSLock()
        var requests: [String: Int] = [:]
        var allowSecond = false
        FixtureURLProtocol.respond = { request in
            lock.lock(); defer { lock.unlock() }
            let id = request.url!.lastPathComponent
            requests[id, default: 0] += 1
            #expect(id == firstID || id == secondID)
            return (200, id == secondID && !allowSecond ? Data("bad file".utf8) : webp, [:])
        }
        let partial = try await coordinator.install(pack, client: client) { _ in }
        #expect(partial.installed == 1 && partial.failed == 1 && partial.total == 2)
        let first = try #require(reader.snapshot().packs.first)
        #expect(first.stickers.map(\.id) == [firstID])
        #expect(first.pendingStickerIDs == [secondID])
        #expect(first.telegramName == "testpack")
        let jobs = try FileManager.default.subpathsOfDirectory(atPath: root.appendingPathComponent("jobs").path)
        #expect(!jobs.contains { $0.contains(firstID) }) // The library has its own copy.
        let oldPNG = try reader.file(first.stickers[0].pngPath)
        #expect(PNGValidation.isValid(try Data(contentsOf: oldPNG)))
        let changedRemote = RemotePack(name: pack.name, title: pack.title, stickerType: pack.stickerType,
            stickers: [pack.stickers[0]])
        let unavailable = try await coordinator.install(changedRemote, client: client) { _ in }
        #expect(unavailable.installed == 1 && unavailable.failed == 1 && unavailable.total == 2)
        #expect(requests[firstID] == 1 && requests[secondID] == 1)
        // A different import may reclaim all job files. Installed files still supply retry inputs.
        try FileManager.default.removeItem(at: root.appendingPathComponent("jobs"))
        let restarted = ImportCoordinator(writer: LibraryWriter(reader: LibraryReader(root: reader.root)), root: root.appendingPathComponent("jobs"))
        let unchanged = try await restarted.install(pack, client: client) { _ in }
        #expect(unchanged.installed == 1 && unchanged.failed == 1)
        #expect(try reader.snapshot().packs.first?.revision == first.revision)
        allowSecond = true
        let complete = try await restarted.install(pack, client: client) { _ in }
        #expect(complete.installed == 2 && complete.failed == 0)
        let installed = try #require(reader.snapshot().packs.first)
        #expect(installed.stickers.count == 2)
        #expect(installed.originalCount == 2)
        #expect(requests[firstID] == 1 && requests[secondID] == 3)
        #expect(installed.pendingStickerIDs == [])
        #expect(installed.stickers.map(\.id) == [firstID, secondID])
        #expect(FileManager.default.fileExists(atPath: oldPNG.path)) // Old keyboard snapshot remains readable.
        #expect(installed.stickers.allSatisfy { $0.sourceFormat == "static" })
        await #expect(throws: LibraryError.self) { try await coordinator.install(pack, client: client) { _ in } }
        #expect(requests[firstID] == 1 && requests[secondID] == 3) // Duplicate import makes no network requests.
        #expect(try reader.snapshot().packs.count == 1)
    }

    @Test func allFailedImportDoesNotPublishAnEmptyPack() async throws {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let reader = LibraryReader(root: root.appendingPathComponent("library"))
        let coordinator = ImportCoordinator(writer: LibraryWriter(reader: reader), root: root.appendingPathComponent("jobs"))
        FixtureURLProtocol.respond = { _ in (200, Data("bad".utf8), [:]) }
        await #expect(throws: StickerImportError.self) { try await coordinator.install(pack(), client: client()) { _ in } }
        #expect(try reader.snapshot().packs.isEmpty)
    }

    @Test func animatedImportPublishesGIFAndPosterAndRetryReusesBothFiles() async throws {
        let bundle = Bundle(for: FixtureURLProtocol.self)
        func animation(_ ext: String) throws -> Data {
            try Data(contentsOf: #require(bundle.url(forResource: "moving-circle", withExtension: ext)
                ?? bundle.url(forResource: "moving-circle", withExtension: ext, subdirectory: "Fixtures")))
        }
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let reader = LibraryReader(root: root.appendingPathComponent("library"))
        let coordinator = ImportCoordinator(writer: LibraryWriter(reader: reader), root: root.appendingPathComponent("jobs"))
        let tgs = try animation("tgs"), webm = try animation("webm")
        let ids = [String(repeating: "d", count: 64), String(repeating: "e", count: 64)]
        let pack = RemotePack(name: "animations", title: "움직이는 자체 테스트", stickerType: "regular", stickers: [
            RemoteSticker(id: ids[0], format: "animated", width: 512, height: 512, emoji: nil, fileSize: tgs.count, hasThumbnail: false),
            RemoteSticker(id: ids[1], format: "video", width: 512, height: 512, emoji: nil, fileSize: webm.count, hasThumbnail: false)
        ])
        var retry = false, calls: [String: Int] = [:]
        FixtureURLProtocol.respond = { request in
            let id = request.url!.lastPathComponent
            calls[id, default: 0] += 1
            return (200, id == ids[0] ? tgs : retry ? webm : Data("broken".utf8), [:])
        }
        let partial = try await coordinator.install(pack, client: client()) { _ in }
        #expect(partial.installed == 1 && partial.failed == 1)
        let first = try #require(reader.snapshot().packs.first)
        #expect(first.stickers.count == 1 && first.stickers[0].animationPath != nil)
        retry = true
        try await coordinator.install(pack, client: client()) { _ in }
        #expect(calls[ids[0]] == 1 && calls[ids[1]] == 2)
        let installed = try #require(reader.snapshot().packs.first)
        #expect(installed.stickers.map(\.sourceFormat) == ["animated", "video"])
        for record in installed.stickers {
            let gif = try Data(contentsOf: reader.file(#require(record.animationPath)))
            let png = try Data(contentsOf: reader.file(record.pngPath))
            #expect(GIFValidation.isValid(gif)); #expect(PNGValidation.isValid(png))
            var writtenGIF: Data?, writtenPNG: Data?, reads = 0
            let service = StickerCopyService(loadData: { url in reads += 1; return try Data(contentsOf: url) },
                writePNG: { writtenPNG = $0 }, writeGIF: { writtenGIF = $0 })
            let sticker = Sticker(id: record.id, name: record.name, detail: installed.title,
                imageURL: try reader.file(record.pngPath), animationURL: try reader.file(#require(record.animationPath)))
            #expect(service.copy(sticker, isAllowed: false) == .fullAccessRequired)
            #expect(reads == 0 && writtenGIF == nil && writtenPNG == nil)
            #expect(service.copy(sticker, isAllowed: true) == .copied && writtenGIF == gif)
            #expect(service.copy(sticker, isAllowed: true, asPNG: true) == .copied && writtenPNG == png)
            let bad = StickerCopyService(loadData: { _ in Data("invalid".utf8) }, writeGIF: { _ in Issue.record("invalid GIF written") })
            #expect(bad.copy(sticker, isAllowed: true) == .invalidPNG)
        }
    }

    @Test func jobCacheRetainsRetryButReclaimsOtherJobsAndProtectsActiveImport() async throws {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let cache = ImportJobCache()
        let first = String(repeating: "a", count: 64), second = String(repeating: "b", count: 64)
        let directory = try await cache.begin(root: root, key: first)
        let png = directory.appendingPathComponent("prepared.png")
        try Data("prepared".utf8).write(to: png)
        await #expect(throws: StickerImportError.self) { try await cache.begin(root: root, key: second) }
        #expect(FileManager.default.fileExists(atPath: png.path))
        await cache.end(root: root)
        _ = try await cache.begin(root: root, key: first)
        #expect(FileManager.default.fileExists(atPath: png.path))
        await cache.end(root: root)
        let unknown = root.appendingPathComponent("notes.txt")
        try Data("untouched".utf8).write(to: unknown)
        _ = try await cache.begin(root: root, key: second)
        #expect(!FileManager.default.fileExists(atPath: directory.path))
        #expect(FileManager.default.fileExists(atPath: unknown.path))
        await cache.end(root: root)
    }

    @Test func anotherImportKeepsThePreparedFilesOfAStoppedBatchForAFewDays() async throws {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let writer = LibraryWriter(reader: LibraryReader(root: root.appendingPathComponent("library")))
        let jobs = root.appendingPathComponent("jobs"), fm = FileManager.default
        let stopped = try await ImportBatch.begin(names: ["done", "half"], root: jobs, writer: writer)
        for name in ["done", "half"] {
            try fm.createDirectory(at: stopped.directory.appendingPathComponent(name + "/job"), withIntermediateDirectories: true)
            try Data("prepared".utf8).write(to: stopped.directory.appendingPathComponent(name + "/job/one.png"))
        }
        await stopped.end(finished: ["done"])
        #expect(!fm.fileExists(atPath: stopped.directory.appendingPathComponent("done").path))
        let half = stopped.directory.appendingPathComponent("half/job/one.png")
        // Another pack is installed completely in between.
        let other = try await ImportBatch.begin(names: ["other"], root: jobs, writer: writer)
        await other.end(finished: ["other"])
        #expect(fm.fileExists(atPath: half.path))
        let resumed = try await ImportBatch.begin(names: ["half"], root: jobs, writer: writer, now: Date() + 30 * 86_400)
        #expect(resumed.directory == stopped.directory)
        #expect(fm.fileExists(atPath: half.path))
        await resumed.end(finished: [])
        let later = try await ImportBatch.begin(names: ["other"], root: jobs, writer: writer, now: Date() + 4 * 86_400)
        #expect(!fm.fileExists(atPath: half.path))
        await later.end(finished: ["other"])
        #expect(!fm.fileExists(atPath: later.directory.path))
    }

    @Test func automaticRetryIsLimitedToErrorsThatCanHeal() {
        let sticker = pack().stickers[0]
        func retries(_ error: Error) -> Bool { ImportFailure.record(sticker: sticker, stage: .download, error: error).retriesAutomatically }
        #expect(retries(StickerImportError.network))
        #expect(retries(StickerImportError.server(code: "upstream_unavailable", retryable: true, retryAfter: 2)))
        #expect(!retries(StickerImportError.server(code: "asset_unavailable", retryable: false, retryAfter: 2)))
        #expect(!retries(StickerImportError.unsupportedFormat))
        #expect(!retries(CocoaError(.fileWriteOutOfSpace)))
        #expect(!retries(StickerImportError.conversionTimeout) && !retries(WebMConversionFailure.deadline))
        #expect(ImportFailure.record(sticker: sticker, stage: .conversion, error: StickerImportError.conversionTimeout).retryable)
        #expect(StickerImportError.server(code: "rate_limited", retryable: true, retryAfter: 60).isRateLimit)
        #expect(!StickerImportError.server(code: "upstream_unavailable", retryable: true, retryAfter: 2).isRateLimit)
    }

    @Test func cancellationDoesNotPublishAndCanResumeWithoutStaleLease() async throws {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let reader = LibraryReader(root: root.appendingPathComponent("library"))
        let writer = LibraryWriter(reader: reader)
        let webp = try fixture("alpha-lossless")
        let original = root.appendingPathComponent("existing.png")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try await StaticImageConverter().png(from: webp).write(to: original)
        try await writer.install(id: "existing", title: "기존 팩", stickers: [LocalStickerInput(id: "one", name: "하트", url: original)])
        let previous = try reader.index().libraryRevision
        let coordinator = ImportCoordinator(writer: writer, root: root.appendingPathComponent("jobs"))
        let client = try client(), pack = pack()
        FixtureURLProtocol.respond = { _ in (200, webp, [:]) }
        let operation = Task {
            try await coordinator.install(pack, client: client) { progress in
                if progress.completed > 0 { withUnsafeCurrentTask { $0?.cancel() } }
            }
        }
        await #expect(throws: CancellationError.self) { try await operation.value }
        #expect(try reader.index().libraryRevision == previous)
        #expect(try reader.snapshot().packs.map(\.id) == ["existing"])
        try await coordinator.install(pack, client: client) { _ in }
        #expect(try reader.snapshot().packs.map(\.id) == ["existing", "telegram-testpack"])
    }

    @Test func freshUpdateMirrorsOrderAndDeletionAndIsNotBlockedByABrokenSticker() async throws {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let reader = LibraryReader(root: root.appendingPathComponent("library"))
        let writer = LibraryWriter(reader: reader)
        let coordinator = ImportCoordinator(writer: writer, root: root.appendingPathComponent("jobs"))
        let client = try client(), original = pack(), webp = try fixture("alpha-lossless")
        var requests = 0
        FixtureURLProtocol.respond = { _ in requests += 1; return (200, webp, [:]) }
        try await coordinator.install(original, client: client) { _ in }
        let new = RemoteSticker(id: String(repeating: "c", count: 64), format: "static", width: 512, height: 512, emoji: nil, fileSize: nil, hasThumbnail: false)
        let update = RemotePack(name: original.name, title: "업데이트", stickerType: "regular",
            stickers: [original.stickers[1], new], fetchedAt: Date().timeIntervalSince1970, refreshed: true)
        FixtureURLProtocol.respond = { _ in requests += 1; return (200, Data("damaged".utf8), [:]) }
        let partial = try await coordinator.install(update, client: client, mode: .update) { _ in }
        #expect(partial.installed == 1 && partial.failed == 1 && partial.total == 2)
        let incomplete = try #require(reader.snapshot().packs.first)
        #expect(incomplete.title == "업데이트" && incomplete.stickers.map(\.id) == [original.stickers[1].id])
        #expect(incomplete.pendingStickerIDs == [new.id])
        let failures = await ImportFailureStore.shared.load(name: original.name)
        #expect(failures.count == 1 && failures.first?.stage == .conversion)
        FixtureURLProtocol.respond = { _ in requests += 1; return (200, webp, [:]) }
        let result = try await coordinator.install(update, client: client, mode: .update) { _ in }
        #expect(result.installed == 2 && result.failed == 0)
        let updated = try #require(reader.snapshot().packs.first)
        #expect(updated.stickers.map(\.id) == [original.stickers[1].id, new.id])
        #expect(updated.lastCheckedAt != nil)
        #expect(requests == 4) // Two initial files, one failed new file, one retry; unchanged item reused.
        try FileManager.default.removeItem(at: reader.file(updated.stickers[0].pngPath))
        try await coordinator.install(update, client: client, mode: .update) { _ in }
        #expect(requests == 5) // Repair only the missing local original.
        #expect(PNGValidation.isValid(try Data(contentsOf: reader.file(#require(reader.snapshot().packs.first?.stickers.first?.pngPath)))))
        let empty = RemotePack(name: original.name, title: original.title, stickerType: "regular", stickers: [], fetchedAt: Date().timeIntervalSince1970, refreshed: true)
        try await coordinator.install(empty, client: client, mode: .update) { _ in }
        #expect(try reader.snapshot().packs.first?.stickers.isEmpty == true)
        #expect(requests == 5)
    }

    @Test func updateLeavesOutDeletedStickersAndRestoreBringsThemBack() async throws {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let reader = LibraryReader(root: root.appendingPathComponent("library"))
        let writer = LibraryWriter(reader: reader), client = try client(), webp = try fixture("alpha-lossless"), original = pack()
        let coordinator = ImportCoordinator(writer: writer, root: root.appendingPathComponent("jobs"))
        let kept = original.stickers[0].id, deleted = original.stickers[1].id
        var requested: [String] = []
        FixtureURLProtocol.respond = { requested.append($0.url!.lastPathComponent); return (200, webp, [:]) }
        try await coordinator.install(original, client: client) { _ in }
        let installed = try #require(reader.snapshot().packs.first)
        try await writer.deleteStickers(packID: installed.id, revision: installed.revision, ids: [deleted])
        requested = []
        var fresh = original
        fresh.fetchedAt = Date().timeIntervalSince1970; fresh.refreshed = true
        let result = try await coordinator.install(fresh, client: client, mode: .update, removedIDs: [deleted]) { _ in }
        #expect(result.installed == 1 && result.total == 1 && result.failed == 0 && requested.isEmpty)
        #expect(try reader.snapshot().packs.first?.stickers.map(\.id) == [kept])
        // One original is gone from the server. The installed copy stays.
        FixtureURLProtocol.respond = { request in
            if request.url!.lastPathComponent == kept { return (404, Data(#"{"error":{"code":"asset_unavailable","retryable":false}}"#.utf8), [:]) }
            return (200, webp, [:])
        }
        let restored = try await coordinator.install(fresh, client: client, mode: .restore) { _ in }
        #expect(restored.installed == 1 && restored.failed == 1)
        let complete = try #require(reader.snapshot().packs.first)
        #expect(complete.stickers.map(\.id) == [kept, deleted] && complete.pendingStickerIDs == [])
    }

    @Test func missingConnectionIsReportedAtOnceWhileSomeoneWaits() async throws {
        var requests = 0
        FixtureURLProtocol.respond = { _ in requests += 1; throw URLError(.notConnectedToInternet) }
        let client = try client()
        await #expect(throws: StickerImportError.self) { try await client.pack(name: "testpack") }
        #expect(requests == 1)
    }

    @Test func cancelledOrDeletedUpdateCannotResurrectPackAndLegacyServerCannotClaimFreshness() async throws {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let reader = LibraryReader(root: root.appendingPathComponent("library")), original = pack()
        let writer = LibraryWriter(reader: reader), webp = try fixture("alpha-lossless"), client = try client()
        let coordinator = ImportCoordinator(writer: writer, root: root.appendingPathComponent("jobs"))
        FixtureURLProtocol.respond = { _ in (200, webp, [:]) }
        try await coordinator.install(original, client: client) { _ in }
        FixtureURLProtocol.respond = { _ in (200, try JSONEncoder().encode(original), [:]) }
        await #expect(throws: StickerImportError.self) { try await client.pack(name: original.name, refresh: true) }
        let fresh = RemotePack(name: original.name, title: original.title, stickerType: "regular", stickers: original.stickers,
            fetchedAt: Date().timeIntervalSince1970, refreshed: true)
        let operation = Task {
            try await coordinator.install(fresh, client: client, mode: .update) { _ in try? await writer.delete(id: "telegram-testpack") }
        }
        await #expect(throws: LibraryError.self) { try await operation.value }
        #expect(try reader.snapshot().packs.isEmpty)
    }

    @Test func cacheClearPreservesInstalledFilesAndRefusesActiveJob() async throws {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let reader = LibraryReader(root: root.appendingPathComponent("library")), webp = try fixture("alpha-lossless")
        let writer = LibraryWriter(reader: reader), jobs = root.appendingPathComponent("jobs")
        let coordinator = ImportCoordinator(writer: writer, root: jobs)
        FixtureURLProtocol.respond = { _ in (200, webp, [:]) }
        try await coordinator.install(pack(), client: client()) { _ in }
        let snapshot = try reader.snapshot(), index = try reader.index()
        let job = try await ImportJobCache.shared.begin(root: jobs, key: String(repeating: "d", count: 64))
        try Data("cache".utf8).write(to: job.appendingPathComponent("temp"))
        await #expect(throws: StickerImportError.self) { try await ImportJobCache.shared.clear(root: jobs, writer: writer) }
        await ImportJobCache.shared.end(root: jobs)
        try await ImportJobCache.shared.clear(root: jobs, writer: writer)
        #expect(!FileManager.default.fileExists(atPath: job.path))
        #expect(try reader.index().libraryRevision == index.libraryRevision)
        #expect(try reader.index().cacheGeneration != nil)
        #expect(try reader.snapshot().packs.map(\.revision) == snapshot.packs.map(\.revision))
        for sticker in snapshot.packs.flatMap(\.stickers) { #expect(PNGValidation.isValid(try Data(contentsOf: reader.file(sticker.pngPath)))) }
    }

    // MARK: Runs whose answers arrive in an order the test chooses

    /// Without an access key the client asks the server for a session first.
    private func heldClient(_ host: String, accessKey: String = "private-test-key-long-enough") throws -> WorkerClient {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [HeldURLProtocol.self]
        return WorkerClient(configuration: try WorkerConfiguration(address: "https://" + host, accessKey: accessKey), session: URLSession(configuration: config))
    }
    private func wait(_ seconds: Double = 20, until condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(seconds))
        while ContinuousClock.now < deadline {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        Issue.record("Timed out")
    }

    /// Dropped, the result left the other pack "looking up" for good and nothing in the list could be started.
    @Test(arguments: [200, 404]) func aPackLookedUpDuringTheRetryOfAnotherStillGetsItsResult(status: Int) async throws {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let writer = LibraryWriter(reader: LibraryReader(root: root.appendingPathComponent("library"))), jobs = root.appendingPathComponent("jobs")
        let webp = try fixture("alpha-lossless"), host = "retry-\(status).example"
        let partial = RemotePack(name: "retried_pack", title: "일부", stickerType: "regular", stickers: pack().stickers)
        let other = RemotePack(name: "other_pack", title: "다른 팩", stickerType: "regular", stickers: pack().stickers)
        let missing = partial.stickers[1].id
        FixtureURLProtocol.respond = { (200, $0.url!.lastPathComponent == missing ? Data("bad".utf8) : webp, [:]) }
        let first = try await ImportCoordinator(writer: writer, root: jobs).install(partial, client: client()) { _ in }
        #expect(first.failed == 1)

        let model = ImportModel(writer: writer, root: jobs)
        model.client = try heldClient(host)
        model.add(names: [partial.name, other.name])
        try await HeldURLProtocol.answer(host + "/v1/packs/retried_pack", JSONEncoder().encode(partial))
        try await wait { model.items[0].phase == .partial(missing: 1) && model.items[1].phase == .lookingUp }
        // Another suite may hold the library for a moment.
        try await wait { model.start(stickerIDs: [missing]) }
        try await HeldURLProtocol.wait(for: host + "/v1/packs/retried_pack/assets/" + missing)
        try await HeldURLProtocol.answer(host + "/v1/packs/other_pack", status: status, status == 200 ? JSONEncoder().encode(other)
            : Data(#"{"error":{"code":"pack_unavailable","retryable":false}}"#.utf8))
        try await wait { model.items[1].phase != .lookingUp }
        #expect(model.busy)
        try await HeldURLProtocol.answer(host + "/v1/packs/retried_pack/assets/" + missing, webp)
        try await wait { !model.busy }
        #expect(model.items[0].phase == .installed)
        #expect(status == 200 ? model.items[1].phase == .ready : model.items[1].phase.isUnavailable)
        // Only packs of the run that did not finish are offered again on the next launch.
        let drafts = ImportDraftStore(root: jobs), origin = try await #require(model.client).configuration.origin
        #expect(try await drafts.load(for: origin) == nil)
        // If another screen takes over now, what the run left out is kept, and so is what is still in the field.
        model.entry = "t.me/addstickers/typed_pack"
        await model.keepLinks()
        #expect(try await drafts.load(for: origin)?.installLinks == ((status == 200 ? [other.name] : []) + ["typed_pack"]).map(StickerLink.address))
        await ImportFailureStore.shared.remove(name: partial.name)
    }

    @Test func stoppingDoesNotWaitForAServerThatNeverAnswers() async throws {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let model = ImportModel(writer: LibraryWriter(reader: LibraryReader(root: root.appendingPathComponent("library"))), root: root.appendingPathComponent("jobs"))
        model.client = try heldClient("silent.example", accessKey: "")
        model.add(names: ["silent_pack"], lookingUp: false)
        model.cancel()
        #expect(!model.isStopping)
        try await wait { model.start() }
        try await HeldURLProtocol.wait(for: "silent.example/v1/session")
        model.cancel()
        #expect(model.busy && model.isStopping)
        // The request itself would only give up after a minute.
        try await wait(10) { !model.busy }
        #expect(!model.isStopping && model.items[0].phase == .stopped)
    }

    @Test func aCancelledCallerLeavesTheSharedSessionRequestToTheOthers() async throws {
        let host = "shared.example", client = try heldClient(host, accessKey: "")
        let remote = RemotePack(name: "kept_pack", title: "팩", stickerType: "regular", stickers: pack().stickers)
        let kept = Task { try await client.pack(name: "kept_pack") }
        try await HeldURLProtocol.wait(for: host + "/v1/session")
        let cancelled = Task { try await client.pack(name: "cancelled_pack") }
        // Long enough to join the request that is already under way.
        try await Task.sleep(for: .milliseconds(500))
        cancelled.cancel()
        await #expect(throws: CancellationError.self) { try await cancelled.value }
        let expiry = Date().timeIntervalSince1970 + 3_000
        try await HeldURLProtocol.answer(host + "/v1/session", Data(#"{"token":"sb1.test","expiresAt":\#(expiry)}"#.utf8))
        try await HeldURLProtocol.answer(host + "/v1/packs/kept_pack", JSONEncoder().encode(remote))
        #expect(try await kept.value.name == "kept_pack")
        #expect(HeldURLProtocol.requests(to: host + "/v1/session") == 1)
    }
}
