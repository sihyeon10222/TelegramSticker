import Foundation

/// Keeps every request open until the test answers it, so a test decides what arrives first.
nonisolated final class HeldURLProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var held: [HeldURLProtocol] = []
    nonisolated(unsafe) private static var started: [String] = []
    private var thread: Thread?
    private var answer: (status: Int, body: Data)?
    private var address: String { request.url!.host()! + request.url!.path }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        thread = Thread.current
        Self.lock.withLock { Self.held.append(self); Self.started.append(address) }
    }
    override func stopLoading() { Self.lock.withLock { Self.held.removeAll { $0 === self } } }

    /// How often `address`, a host and a path, was requested.
    static func requests(to address: String) -> Int { lock.withLock { started.count { $0 == address } } }

    static func wait(for address: String) async throws { _ = try await request(to: address) }

    static func answer(_ address: String, status: Int = 200, _ body: Data) async throws {
        try await request(to: address).answer(status, body)
    }

    /// URLSession expects the answer on the thread that started the request.
    private func answer(_ status: Int, _ body: Data) {
        Self.lock.withLock { Self.held.removeAll { $0 === self }; answer = (status, body) }
        if let thread { perform(#selector(deliver), on: thread, with: nil, waitUntilDone: false) }
    }

    private static func request(to address: String) async throws -> HeldURLProtocol {
        let deadline = ContinuousClock.now.advanced(by: .seconds(20))
        while ContinuousClock.now < deadline {
            if let request = lock.withLock({ held.first { $0.address == address } }) { return request }
            try await Task.sleep(for: .milliseconds(20))
        }
        throw URLError(.timedOut)
    }

    @objc private func deliver() {
        guard let answer else { return }
        let response = HTTPURLResponse(url: request.url!, statusCode: answer.status, httpVersion: "HTTP/1.1", headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: answer.body)
        client?.urlProtocolDidFinishLoading(self)
    }
}
