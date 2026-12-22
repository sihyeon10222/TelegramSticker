import Foundation

nonisolated final class RejectRedirects: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

// Shared across previews, batch downloads and updates; concurrent callers reuse one handshake.
private actor ImportServiceSession {
    static let shared = ImportServiceSession()
    private struct Credential: Decodable, Sendable { let token: String; let expiresAt: Double }
    private struct Token: Sendable { let value: String; let validUntil: ContinuousClock.Instant }
    /// A caller that must fail at once cannot share a handshake that waits for the network.
    private struct Handshake: Hashable { let origin: URL; let waits: Bool }
    /// One request to the server and everyone who waits for its answer.
    private struct Exchange {
        let id: UUID
        let task: Task<Void, Never>
        var waiting: [UUID: CheckedContinuation<String, Error>] = [:]
    }
    private var credentials: [URL: Token] = [:]
    private var pending: [Handshake: Exchange] = [:]

    /// A cancelled caller leaves at once. The request goes on as long as someone else still waits for it.
    func token(origin: URL, session: URLSession) async throws -> String {
        if let credential = credentials[origin], credential.validUntil > .now.advanced(by: .seconds(60)) {
            return credential.value
        }
        let handshake = Handshake(origin: origin, waits: session.configuration.waitsForConnectivity)
        let caller = UUID()
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                if pending[handshake] == nil { pending[handshake] = exchange(handshake, session: session) }
                pending[handshake]?.waiting[caller] = continuation
            }
        } onCancel: { Task { await self.leave(handshake, caller: caller) } }
    }

    private func exchange(_ handshake: Handshake, session: URLSession) -> Exchange {
        let id = UUID()
        return Exchange(id: id, task: Task {
            do { finish(handshake, id: id, .success(try await Self.requestToken(origin: handshake.origin, session: session))) }
            catch { finish(handshake, id: id, .failure(error)) }
        })
    }

    private func finish(_ handshake: Handshake, id: UUID, _ result: Result<Token, Error>) {
        // After a reset, or once everyone has left, a newer request may have taken this place.
        guard let exchange = pending[handshake], exchange.id == id else { return }
        pending[handshake] = nil
        if case .success(let token) = result { credentials[handshake.origin] = token }
        for continuation in exchange.waiting.values { continuation.resume(with: result.map(\.value)) }
    }

    private func leave(_ handshake: Handshake, caller: UUID) {
        guard let continuation = pending[handshake]?.waiting.removeValue(forKey: caller) else { return }
        continuation.resume(throwing: CancellationError())
        if pending[handshake]?.waiting.isEmpty == true { pending.removeValue(forKey: handshake)?.task.cancel() }
    }

    private static func requestToken(origin: URL, session: URLSession) async throws -> Token {
        var request = URLRequest(url: origin.appendingPathComponent("v1/session"))
        request.httpMethod = "POST"
        let (file, response) = try await session.download(for: request)
        defer { try? FileManager.default.removeItem(at: file) }
        guard let response = response as? HTTPURLResponse else { throw StickerImportError.invalidResponse }
        guard response.statusCode == 200 else {
            throw StickerImportError.server(code: "http_\(response.statusCode)",
                retryable: response.statusCode == 429 || response.statusCode >= 500,
                retryAfter: Int(response.value(forHTTPHeaderField: "Retry-After") ?? "") ?? 2)
        }
        guard (try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? Int.max) <= 4096 else {
            throw StickerImportError.invalidResponse
        }
        let credential = try JSONDecoder().decode(Credential.self, from: Data(contentsOf: file))
        // Measure the lifetime against the server's own clock. A device whose
        // time is a few minutes off must still be able to import.
        let serverNow = response.value(forHTTPHeaderField: "Date").flatMap(httpDate) ?? Date()
        let remaining = credential.expiresAt - serverNow.timeIntervalSince1970
        guard credential.token.hasPrefix("sb1."), credential.token.utf8.count < 256,
              credential.token.utf8.allSatisfy({ $0 >= 33 && $0 <= 126 }),
              remaining > 0, remaining <= 3700 else { throw StickerImportError.invalidResponse }
        return Token(value: credential.token, validUntil: .now.advanced(by: .seconds(remaining)))
    }
    private static func httpDate(_ value: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return formatter.date(from: value)
    }
    func reset() {
        for exchange in pending.values {
            exchange.task.cancel()
            for continuation in exchange.waiting.values { continuation.resume(throwing: CancellationError()) }
        }
        pending.removeAll(); credentials.removeAll()
    }
    func invalidate(origin: URL, token: String) {
        if credentials[origin]?.value == token { credentials[origin] = nil }
    }
}

/// How a request behaves when the network or the server does not answer.
nonisolated enum RequestPolicy: Sendable {
    /// Someone is looking at the screen: report a missing connection at once and try other errors once more.
    case interactive
    /// Part of a longer job. Files wait for the connection to return; metadata is retried for about a minute.
    case background
}

actor WorkerClient {
    private enum Resource {
        case gallery
        case pack(String, refresh: Bool)
        case asset(pack: String, stickerID: String, thumbnail: Bool)

        var isAsset: Bool { if case .asset = self { true } else { false } }
        var path: String {
            switch self {
            case .gallery: "/v1/gallery"
            case .pack(let name, _): "/v1/packs/\(name)"
            case .asset(let pack, let id, _): "/v1/packs/\(pack)/assets/\(id)"
            }
        }
        var query: [URLQueryItem]? {
            switch self {
            case .gallery, .pack(_, refresh: false): nil
            case .pack(_, refresh: true): [URLQueryItem(name: "refresh", value: "1")]
            case .asset(_, _, let thumbnail): [URLQueryItem(name: "variant", value: thumbnail ? "thumbnail" : "original")]
            }
        }
        var maximumBytes: Int { isAsset ? 20 * 1024 * 1024 : 2 * 1024 * 1024 }
    }

    let configuration: WorkerConfiguration
    private let session: URLSession
    /// Waits for a connection instead of failing, so losing the signal does not use up a sticker's attempts.
    private let waitingSession: URLSession
    private let requests = RequestGate(limit: 6)

    init(configuration: WorkerConfiguration, session: URLSession? = nil) {
        self.configuration = configuration
        self.session = session ?? Self.makeSession(waitsForConnectivity: false)
        waitingSession = session ?? Self.makeSession(waitsForConnectivity: true)
    }
    /// URLSession keeps its delegate and itself alive until it is invalidated.
    deinit { session.finishTasksAndInvalidate(); waitingSession.finishTasksAndInvalidate() }

    private static func makeSession(waitsForConnectivity: Bool) -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 45
        configuration.timeoutIntervalForResource = 600
        configuration.waitsForConnectivity = waitsForConnectivity
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        return URLSession(configuration: configuration, delegate: RejectRedirects(), delegateQueue: nil)
    }

    static func resetServiceSession() async { await ImportServiceSession.shared.reset() }

    func gallery() async throws -> RemoteGallery {
        let catalog = try JSONDecoder().decode(RemoteGallery.self, from: try await data(.gallery, policy: .interactive))
        try catalog.validate()
        return catalog
    }

    func pack(name: String, refresh: Bool = false, policy: RequestPolicy = .interactive) async throws -> RemotePack {
        guard StickerLink.validName(name) else { throw StickerImportError.invalidLink }
        let data = try await data(.pack(name, refresh: refresh), policy: policy)
        let result: RemotePack
        do { result = try JSONDecoder().decode(RemotePack.self, from: data) }
        catch { throw StickerImportError.invalidResponse }
        try result.validate(requestedName: name)
        if refresh, result.refreshed != true || result.fetchedAt == nil { throw StickerImportError.refreshUnsupported }
        return result
    }

    func asset(pack: String, sticker: RemoteSticker, thumbnail: Bool = false) async throws -> Data {
        try await data(Self.resource(pack: pack, sticker: sticker, thumbnail: thumbnail), policy: .interactive)
    }

    func assetFile(pack: String, sticker: RemoteSticker, destination: URL, policy: RequestPolicy = .interactive) async throws -> URL {
        let file = try await file(Self.resource(pack: pack, sticker: sticker, thumbnail: false), policy: policy)
        defer { try? FileManager.default.removeItem(at: file) }
        try? FileManager.default.removeItem(at: destination)
        try FileManager.default.moveItem(at: file, to: destination)
        return destination
    }

    private static func resource(pack: String, sticker: RemoteSticker, thumbnail: Bool) throws -> Resource {
        guard StickerLink.validName(pack), sticker.id.range(of: "^[a-f0-9]{64}$", options: .regularExpression) != nil else {
            throw StickerImportError.invalidResponse
        }
        let resource = Resource.asset(pack: pack, stickerID: sticker.id, thumbnail: thumbnail)
        if !thumbnail, let size = sticker.fileSize, size > resource.maximumBytes {
            throw ImportLimitFailure(check: "telegram_declared_bytes", actual: String(size), limit: "\(resource.maximumBytes) bytes")
        }
        return resource
    }

    private func data(_ resource: Resource, policy: RequestPolicy) async throws -> Data {
        let file = try await file(resource, policy: policy)
        defer { try? FileManager.default.removeItem(at: file) }
        return try Data(contentsOf: file, options: .mappedIfSafe)
    }

    private func file(_ resource: Resource, policy: RequestPolicy) async throws -> URL {
        // Whoever asked for a file repeats the download together with its conversion.
        let maximumRetries = resource.isAsset ? 0 : policy == .interactive ? 1 : 5
        var retries = 0
        while true {
            try await BackgroundWork.shared.waitForExecution()
            do {
                return try await requests.withPermit { try await self.send(resource, policy: policy) }
            } catch {
                if error is CancellationError || Task.isCancelled { throw CancellationError() }
                // One broken file must not pause every other download; a rate limit concerns all of them.
                if let failure = error as? StickerImportError, failure.isRateLimit, case .server(_, true, let retryAfter) = failure {
                    await DownloadRequestBudget.shared.backOff(seconds: retryAfter)
                }
                let delay = retries < maximumRetries ? Self.retryDelay(after: error, retries: retries, policy: policy) : nil
                await DownloadDiagnostics.shared.record("REQUEST_FAILED path=\(resource.path) attempt=\(retries + 1)/\(maximumRetries + 1) retryIn=\(delay.map { "\(Int(ceil($0)))s" } ?? "none") " + DownloadDiagnostics.errorDetails(error))
                guard let delay else {
                    if error is URLError { throw StickerImportError.network }
                    throw error
                }
                retries += 1
                try await Task.sleep(for: .seconds(delay))
            }
        }
    }

    /// Nil when another request would end the same way, or when the person waiting should hear about it now.
    private static func retryDelay(after error: Error, retries: Int, policy: RequestPolicy) -> Double? {
        let jitter = Double.random(in: 0.2...1.5)
        if case StickerImportError.server(_, let retryable, let retryAfter) = error {
            return retryable ? Double(max(1, retryAfter)) + jitter : nil
        }
        guard let network = error as? URLError else { return nil }
        switch network.code {
        case .notConnectedToInternet where policy == .interactive: return nil
        case .notConnectedToInternet, .timedOut, .networkConnectionLost, .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed:
            return min(30, pow(2, Double(retries + 1))) + jitter
        default: return nil
        }
    }

    private func send(_ resource: Resource, policy: RequestPolicy, renewingToken: Bool = false) async throws -> URL {
        if !renewingToken { try await DownloadRequestBudget.shared.wait(asset: resource.isAsset) }
        try await BackgroundWork.shared.waitForExecution()
        var components = URLComponents(url: configuration.origin, resolvingAgainstBaseURL: false)!
        components.path = resource.path
        components.queryItems = resource.query
        guard let url = components.url else { throw StickerImportError.invalidConfiguration }
        let session = resource.isAsset && policy == .background ? waitingSession : session
        let usesServiceToken = configuration.accessKey.isEmpty
        let token = usesServiceToken
            ? try await ImportServiceSession.shared.token(origin: configuration.origin, session: session)
            : configuration.accessKey
        var request = URLRequest(url: url)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let started = ContinuousClock.now
        let (file, response) = try await session.download(for: request)
        do {
            guard let response = response as? HTTPURLResponse else { throw StickerImportError.invalidResponse }
            if response.statusCode == 401, usesServiceToken, !renewingToken {
                try? FileManager.default.removeItem(at: file)
                await ImportServiceSession.shared.invalidate(origin: configuration.origin, token: token)
                return try await send(resource, policy: policy, renewingToken: true)
            }
            let bytes = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? Int.max
            func header(_ name: String) -> String { response.value(forHTTPHeaderField: name) ?? "none" }
            await DownloadDiagnostics.shared.record("HTTP path=\(url.path) query=\(url.query ?? "none") status=\(response.statusCode) contentType=\(header("Content-Type")) declaredBytes=\(header("Content-Length")) receivedBytes=\(bytes) limitBytes=\(resource.maximumBytes) elapsed=\(started.duration(to: .now)) retryAfter=\(header("Retry-After")) cfRay=\(header("CF-Ray"))")
            guard bytes <= resource.maximumBytes else {
                throw ImportLimitFailure(check: resource.isAsset ? "download_asset_bytes" : "download_metadata_bytes",
                                         actual: String(bytes), limit: "\(resource.maximumBytes) bytes")
            }
            guard response.statusCode == 200 else { throw Self.serverError(response, body: try Data(contentsOf: file)) }
            return file
        } catch {
            try? FileManager.default.removeItem(at: file)
            throw error
        }
    }

    private static func serverError(_ response: HTTPURLResponse, body: Data) -> StickerImportError {
        struct Envelope: Decodable { struct Failure: Decodable { let code: String; let retryable: Bool }; let error: Failure }
        let failure = (try? JSONDecoder().decode(Envelope.self, from: body))?.error
        let status = response.statusCode
        return .server(code: failure?.code ?? "http_\(status)",
            retryable: (status == 429 || (500...599).contains(status)) && (failure?.retryable ?? true),
            retryAfter: Int(response.value(forHTTPHeaderField: "Retry-After") ?? "") ?? 2)
    }
}

extension WorkerClient {
    static func standard() -> WorkerClient {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--import-ui-fixture"), let fixture = try? ImportPreviewFixture.client() { return fixture }
        #endif
        return WorkerClient(configuration: .production)
    }
}
