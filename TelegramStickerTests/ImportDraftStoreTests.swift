import Foundation
import Testing
@testable import TelegramSticker

struct ImportDraftStoreTests {
    private let origin = PackFixtures.origin
    private let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)

    @Test func onlyAnInterruptedBatchResumesByItself() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ImportDraftStore(root: root)
        try await store.begin(["a", "b"], mode: .install, origin: origin)
        // Read by a new instance, as after a crash.
        let interrupted = try #require(await ImportDraftStore(root: root).load(for: origin))
        #expect(interrupted.stopped != true && interrupted.links == ["a", "b"] && interrupted.mode == .install)
        #expect(try await store.load(for: URL(string: "https://other.example")!) == nil)
        try await store.finish(remaining: ["b"], mode: .install, origin: origin)
        let stopped = try #require(await store.load(for: origin))
        #expect(stopped.stopped == true && stopped.installLinks == ["b"])
        try await store.finish(remaining: [], mode: .install, origin: origin)
        #expect(!FileManager.default.fileExists(atPath: ImportDraftStore.file(in: root).path))
    }

    @Test func aNewImportKeepsTheLinksOfAnEarlierStoppedOne() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ImportDraftStore(root: root)
        try await store.begin(["a", "b"], mode: .install, origin: origin)
        try await store.finish(remaining: ["a", "b"], mode: .install, origin: origin)
        try await store.begin(["b", "c"], mode: .install, origin: origin)
        let running = try #require(await store.load(for: origin))
        #expect(running.links == ["b", "c"] && running.earlierLinks == ["a"])
        try await store.finish(remaining: ["c"], mode: .install, origin: origin)
        #expect(try await store.load(for: origin)?.installLinks == ["c", "a"])
        // Updates and restores have no unfinished links of their own.
        for mode in [ImportMode.update, .restore] {
            try await store.begin(["x"], mode: mode, origin: origin)
            let draft = try #require(await store.load(for: origin))
            #expect(draft.mode == mode && draft.links == ["x"] && draft.installLinks == ["c", "a"])
            try await store.finish(remaining: ["x"], mode: mode, origin: origin)
            #expect(try await store.load(for: origin)?.installLinks == ["c", "a"])
        }
    }

    @Test func linksThatWereNotStartedAreKeptButNeverStartedByTheApp() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ImportDraftStore(root: root)
        try await store.keep([], origin: origin)
        #expect(!FileManager.default.fileExists(atPath: ImportDraftStore.file(in: root).path))
        try await store.keep(["a", "b"], origin: origin)
        try await store.keep(["b", "c"], origin: origin)
        let kept = try #require(await store.load(for: origin))
        #expect(kept.stopped == true && kept.installLinks == ["a", "b", "c"])
        // A download or an update that is running goes on with its own links after a crash.
        for (mode, link) in [(ImportMode.install, "d"), (.update, "e")] {
            try await store.begin(["x"], mode: mode, origin: origin)
            try await store.keep([link], origin: origin)
            let running = try #require(await store.load(for: origin))
            #expect(running.links == ["x"] && running.stopped != true && running.installLinks.last == link)
            try await store.finish(remaining: [], mode: mode, origin: origin)
            #expect(try await store.load(for: origin)?.installLinks.last == link)
        }
        #expect(try await store.load(for: origin)?.installLinks == ["a", "b", "c", "d", "e"])
    }

    @Test func removedLinksAreNotOfferedAgain() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ImportDraftStore(root: root)
        try await store.begin(["a", "b", "c", "d"], mode: .install, origin: origin)
        // Also from a list that a crash interrupted.
        try await store.discard(["d"], origin: origin)
        #expect(try await store.load(for: origin)?.installLinks == ["a", "b", "c"])
        try await store.finish(remaining: ["a", "b", "c"], mode: .install, origin: origin)
        // Trying one of them again neither loses nor doubles the others.
        try await store.begin(["b"], mode: .install, origin: origin)
        try await store.finish(remaining: ["a", "b", "c"], mode: .install, origin: origin)
        #expect(try await store.load(for: origin)?.installLinks == ["a", "b", "c"])
        try await store.discard(["b"], origin: origin)
        #expect(try await store.load(for: origin)?.installLinks == ["a", "c"])
        // An update in progress keeps its own links.
        try await store.begin(["a"], mode: .update, origin: origin)
        try await store.discard(["a"], origin: origin)
        let update = try #require(await store.load(for: origin))
        #expect(update.links == ["a"] && update.stopped != true && update.installLinks == ["c"])
        try await store.finish(remaining: [], mode: .update, origin: origin)
        // Removing the last own link leaves the earlier ones.
        try await store.begin(["b"], mode: .install, origin: origin)
        try await store.discard(["b"], origin: origin)
        #expect(try await store.load(for: origin)?.installLinks == ["c"])
        try await store.discard(["c"], origin: origin)
        #expect(!FileManager.default.fileExists(atPath: ImportDraftStore.file(in: root).path))
    }

    @Test func readsDraftsOfEarlierVersionsAndSurvivesADamagedFile() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let file = ImportDraftStore.file(in: root), store = ImportDraftStore(root: root)
        #expect(file.lastPathComponent == "batch-draft.json")
        try Data(#"{"origin":"https://fixture.example","links":["a"],"updating":true,"updateScope":"all","stopped":true}"#.utf8).write(to: file)
        let draft = try #require(await store.load(for: origin))
        #expect(draft.mode == .update && draft.links == ["a"] && draft.installLinks.isEmpty)
        try Data("broken".utf8).write(to: file)
        try await store.begin(["b"], mode: .install, origin: origin)
        #expect(try await store.load(for: origin)?.links == ["b"])
    }
}
