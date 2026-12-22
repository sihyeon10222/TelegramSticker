import Foundation
import Testing
@testable import TelegramSticker

struct PackMergeTests {
    private typealias F = PackFixtures
    private let broken = StickerImportError.unsupportedFormat

    @Test func retryAddsNewStickersInPackOrderAndKeepsThoseTheServerLost() throws {
        let existing = F.installed([F.sticker("b"), F.sticker("z")], pending: [F.id("a"), F.id("c")])
        let pack = F.remote([F.sticker("a"), F.sticker("b"), F.sticker("c")])
        let plan = ImportPlan(pack: pack, existing: existing, mode: .install)
        let merge = try PackMerge(pack: pack, plan: plan, installed: F.inputs(existing), prepared: F.prepared("a"),
                                  failures: [F.failure("c", StickerImportError.network)])
        #expect(merge.stickers.map(\.id) == ["a", "b", "z"].map { F.id($0) } && merge.pendingIDs == [F.id("c")])
        #expect(merge.stickers.count + merge.pendingIDs.count == plan.total)
    }

    @Test func updateMirrorsOrderAndDeletion() throws {
        let existing = F.installed([F.sticker("a"), F.sticker("b")])
        let pack = F.remote([F.sticker("c"), F.sticker("b", emoji: "😎")])
        let plan = ImportPlan(pack: pack, existing: existing, mode: .update, intactIDs: [F.id("a"), F.id("b")])
        let merge = try PackMerge(pack: pack, plan: plan, installed: F.inputs(existing), prepared: F.prepared("c"), failures: [])
        #expect(merge.stickers.map(\.id) == [F.id("c"), F.id("b")] && merge.pendingIDs.isEmpty)
        #expect(merge.stickers.last?.name == "😎")
    }

    @Test func updateWaitsForAStickerThatCanStillArriveButNotForABrokenOne() throws {
        let existing = F.installed([F.sticker("a")])
        let pack = F.remote([F.sticker("a"), F.sticker("b")])
        let plan = ImportPlan(pack: pack, existing: existing, mode: .update, intactIDs: [F.id("a")])
        func merge(_ error: Error) throws -> PackMerge {
            try PackMerge(pack: pack, plan: plan, installed: F.inputs(existing), prepared: [:], failures: [F.failure("b", error)])
        }
        #expect(throws: StickerImportError.self) { try merge(StickerImportError.network) }
        #expect(throws: StickerImportError.self) { try merge(CocoaError(.fileWriteOutOfSpace)) }
        for error in [broken, StickerImportError.conversionTimeout] {
            let result = try merge(error)
            #expect(result.stickers.map(\.id) == [F.id("a")] && result.pendingIDs == [F.id("b")])
        }
    }

    @Test func failedReplacementKeepsTheInstalledFileOnlyWhileItIsIntact() throws {
        let existing = F.installed([F.sticker("a"), F.sticker("b")])
        let pack = F.remote([F.sticker("a", format: "video"), F.sticker("b", format: "video")])
        let plan = ImportPlan(pack: pack, existing: existing, mode: .update, intactIDs: [F.id("a")])
        let merge = try PackMerge(pack: pack, plan: plan, installed: F.inputs(existing), prepared: [:],
                                  failures: [F.failure("a", broken), F.failure("b", broken)])
        #expect(merge.stickers.map(\.id) == [F.id("a")] && merge.stickers.first?.sourceFormat == "static")
        #expect(merge.pendingIDs == [F.id("b")])
    }

    @Test func updateNeverReplacesAPackWithNothing() {
        let existing = F.installed([F.sticker("a")])
        let pack = F.remote([F.sticker("b")])
        let plan = ImportPlan(pack: pack, existing: existing, mode: .update, intactIDs: [F.id("a")])
        #expect(throws: StickerImportError.self) {
            try PackMerge(pack: pack, plan: plan, installed: F.inputs(existing), prepared: [:], failures: [F.failure("b", broken)])
        }
    }
}
