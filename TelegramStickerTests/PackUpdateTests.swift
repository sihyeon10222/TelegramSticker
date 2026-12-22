import Foundation
import Testing
@testable import TelegramSticker

struct PackUpdateTests {
    private typealias F = PackFixtures

    private func difference(_ installed: PackManifestV1, _ remote: RemotePack, removed: Set<String> = []) -> PackUpdateDifference {
        PackUpdateDifference(installed: installed, remote: remote, removedIDs: removed)
    }

    @Test func reportsAddedRemovedChangedAndReorderedStickers() {
        let installed = F.installed([F.sticker("a"), F.sticker("b"), F.sticker("c")])
        let result = difference(installed, F.remote([F.sticker("c"), F.sticker("b", emoji: "😎"), F.sticker("d")]))
        #expect(result.added.map(\.id) == [F.id("d")] && result.removed.map(\.id) == [F.id("a")])
        #expect(result.changed.map(\.id) == [F.id("b")] && result.orderChanged && !result.titleChanged && result.hasChanges)
        #expect(!difference(installed, F.remote([F.sticker("a"), F.sticker("b"), F.sticker("c")])).hasChanges)
    }

    @Test func stickersTheUserDeletedAreNotAnUpdate() {
        // Without emoji, names are numbers from the original order. Deleting a must not make b look renamed.
        let original = [F.sticker("a", emoji: nil), F.sticker("b", emoji: nil), F.sticker("c", emoji: nil)]
        let full = F.installed(original)
        let installed = PackManifestV1(id: full.id, title: full.title, revision: "two", originalCount: 2, stickers: Array(full.stickers.dropFirst()),
                                       telegramName: full.telegramName, pendingStickerIDs: [])
        let removed: Set = [F.id("a")]
        #expect(difference(installed, F.remote(original)).added.map(\.id) == [F.id("a")])
        #expect(!difference(installed, F.remote(original), removed: removed).hasChanges)
        let more = difference(installed, F.remote(original + [F.sticker("d")]), removed: removed)
        #expect(more.added.map(\.id) == [F.id("d")] && more.countChanged)
        // Deleted here first, then on the server.
        #expect(!difference(installed, F.remote(Array(original.dropFirst())), removed: removed).hasChanges)
    }

    @Test func missingStickersAloneAreNotAnUpdate() {
        let installed = F.installed([F.sticker("a")], pending: [F.id("b")])
        let same = difference(installed, F.remote([F.sticker("a"), F.sticker("b")]))
        #expect(same.recovery.map(\.id) == [F.id("b")] && !same.hasChanges)
        // The server gave up on it: an update brings the list in line again.
        #expect(difference(installed, F.remote([F.sticker("a")])).hasChanges)
    }

    @Test func removedStickersAreRememberedPerPackUntilItIsGone() async throws {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("RemovedStickers.json")
        let store = RemovedStickerStore(file: file)
        try await store.add(["one"], packID: "first")
        try await store.add(["two"], packID: "first")
        try await store.add(["three"], packID: "second")
        #expect(await RemovedStickerStore(file: file).all() == ["first": ["one", "two"], "second": ["three"]])
        try await store.forget(packIDs: ["first"])
        #expect(await RemovedStickerStore(file: file).all() == ["second": ["three"]])
        try await store.forgetPacks(missingFrom: LibraryReader(root: root.appendingPathComponent("library")))
        #expect(await RemovedStickerStore(file: file).all().isEmpty)
    }
}
