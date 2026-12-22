import Foundation
import Testing
@testable import TelegramSticker

/// Each test has an instance of its own, so work started by other suites does not count.
@MainActor
struct BackgroundWorkTests {
    private func wait(until condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(20))
        while ContinuousClock.now < deadline {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        Issue.record("Timed out")
    }

    @Test func shortWorkNeverShowsTheBar() async throws {
        let work = BackgroundWork()
        let id = await work.begin(kind: .updateCheck, title: "확인") {}
        // Progress must not bring the bar forward.
        for step in 1...3 { work.report(id: id, completed: Int64(step), total: 3, subtitle: "\(step)/3") }
        #expect(!work.hasWork && work.current?.subtitle == "3/3")
        work.end(id: id, success: true)
        try await Task.sleep(for: .seconds(1))
        #expect(!work.hasWork)
    }

    @Test func theBarStaysForAMomentAndKeepsItsContentWhileItLeaves() async throws {
        let work = BackgroundWork()
        let id = await work.begin(kind: .updateCheck, title: "확인") {}
        work.report(id: id, completed: 1, total: 2, subtitle: "1/2")
        try await wait { work.hasWork }
        work.end(id: id, success: true)
        #expect(work.hasWork && work.current == nil)
        try await wait { !work.hasWork }
        #expect(work.last?.title == "확인" && work.last?.subtitle == "1/2" && work.last?.fraction == 0.5)
    }

    @Test func workThatFollowsAtOnceKeepsTheBar() async throws {
        let work = BackgroundWork()
        let first = await work.begin(kind: .updateCheck, title: "처음") {}
        try await wait { work.hasWork }
        work.end(id: first, success: true)
        let second = await work.begin(kind: .updateCheck, title: "다음") {}
        try await Task.sleep(for: .milliseconds(1_500))
        #expect(work.hasWork && work.current?.title == "다음")
        work.end(id: second, success: true)
        #expect(!work.hasWork)
    }

    @Test func stoppingShowsAtOnceAndOnce() async throws {
        let work = BackgroundWork()
        var stops = 0
        let id = await work.begin(kind: .updateCheck, title: "확인") { stops += 1 }
        #expect(work.current?.isStopping == false)
        work.current?.cancel()
        // The work reports once more before it notices.
        work.report(id: id, completed: 1, total: 2, subtitle: "1/2")
        #expect(stops == 1 && work.current?.isStopping == true && work.current?.subtitle == "중단하는 중")
        work.end(id: id, success: false, cancelled: true)
        #expect(work.last?.isStopping == true && work.last?.work == nil)
    }
}
