import Foundation
import Testing
@testable import TelegramSticker

struct DownloadLogTests {
    @Test func successfulWorkIsNotAnIssue() {
        #expect(!DownloadLogEntry(detail: "CONVERTED pack=a stickerID=b queueWait=1 elapsed=2").isIssue)
        #expect(!DownloadLogEntry(detail: "CONVERSION_READY pack=a stickerID=b").isIssue)
        #expect(DownloadLogEntry(detail: "CONVERSION pack=a quality=512px errorType=X").isIssue)
        #expect(DownloadLogEntry(detail: "FAIL pack=a code=network").isIssue)
    }

    @Test func splitsTheSharedLogOfEarlierVersionsOnce() async throws {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let first = UUID(), second = UUID()
        let old = """
        {"operations":[{"id":"\(first)","started":1,"ended":2,"title":"첫 작업","outcome":"완료"},{"id":"\(second)","started":3,"title":"둘째","outcome":"진행 중"}],
         "entries":[{"id":"\(UUID())","date":1,"detail":"one","operationID":"\(first)"},{"id":"\(UUID())","date":3,"detail":"two","operationID":"\(second)"}]}
        """
        let archive = root.appendingPathComponent("download-log.json")
        try Data(old.utf8).write(to: archive)
        let records = await DownloadLogFiles(root: root).load()
        #expect(records.map(\.operation.id) == [first, second] && records.map(\.operation.state) == [.finished, .running])
        #expect(records.map { $0.entries.map(\.detail) } == [["one"], ["two"]])
        #expect(!FileManager.default.fileExists(atPath: archive.path))
        let files = DownloadLogFiles(root: root)
        await files.remove([first])
        #expect(await files.load().map(\.operation.id) == [second])
        await files.removeAll()
        #expect(await files.load().isEmpty)
    }
}
