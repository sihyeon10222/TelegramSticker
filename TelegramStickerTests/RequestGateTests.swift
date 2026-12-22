import Foundation
import Testing
@testable import TelegramSticker

struct RequestGateTests {
    private actor Counter {
        private var running = 0
        private(set) var highest = 0
        func enter() { running += 1; highest = max(highest, running) }
        func leave() { running -= 1 }
    }

    @Test func neverRunsMoreThanTheLimit() async throws {
        let gate = RequestGate(limit: 2), counter = Counter()
        try await withThrowingTaskGroup(of: Void.self) { group in
            for _ in 0..<8 {
                group.addTask {
                    try await gate.withPermit {
                        await counter.enter()
                        try await Task.sleep(for: .milliseconds(5))
                        await counter.leave()
                    }
                }
            }
            try await group.waitForAll()
        }
        #expect(await counter.highest == 2)
    }

    @Test func releasesAfterErrorsAndCancellation() async throws {
        let gate = RequestGate(limit: 1)
        await #expect(throws: URLError.self) { try await gate.withPermit { throw URLError(.timedOut) } }
        let (held, signal) = AsyncStream<Void>.makeStream()
        let holder = Task { try await gate.withPermit { signal.yield(); try await Task.sleep(for: .seconds(60)) } }
        for await _ in held { break }
        let queued = Task { try await gate.withPermit { true } }
        queued.cancel()
        await #expect(throws: CancellationError.self) { try await queued.value }
        holder.cancel()
        await #expect(throws: CancellationError.self) { try await holder.value }
        // Waits for ever if either of them kept the permit.
        #expect(try await gate.withPermit { true })
    }
}
