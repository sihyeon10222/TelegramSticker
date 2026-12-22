import Foundation
import Testing
@testable import TelegramSticker

struct ImportPlanTests {
    private typealias F = PackFixtures

    @Test func firstInstallRequestsEverySticker() {
        let pack = F.remote([F.sticker("a"), F.sticker("b")])
        let plan = ImportPlan(pack: pack, existing: nil, mode: .install)
        #expect(plan.requestedIDs == [F.id("a"), F.id("b")] && plan.total == 2)
        #expect(plan.skipped(attempting: [F.id("a")]) == 1)
    }

    @Test func retryRequestsOnlyMissingStickersAndExplainsLostOnes() {
        let existing = F.installed([F.sticker("a")], pending: [F.id("b"), F.id("c")])
        let plan = ImportPlan(pack: F.remote([F.sticker("a"), F.sticker("b")]), existing: existing, mode: .install)
        #expect(plan.requestedIDs == [F.id("b"), F.id("c")] && plan.candidates.map(\.id) == [F.id("b")] && plan.total == 3)
        // The earlier failure of the sticker that is tried again is dropped.
        let old = [F.failure("a", StickerImportError.network), F.failure("b", StickerImportError.network)]
        let failures = plan.failures(carriedOver: old, attempting: [F.id("b")])
        #expect(failures.map(\.id) == [F.id("c")] && failures.first?.stage == .lookup)
        // Another single retry keeps it.
        #expect(plan.failures(carriedOver: old, attempting: []).map(\.id) == [F.id("b"), F.id("c")])
    }

    @Test func updateRequestsNewChangedDamagedAndPendingStickers() {
        let existing = F.installed([F.sticker("a"), F.sticker("b"), F.sticker("c")], pending: [F.id("d")])
        let pack = F.remote([F.sticker("a"), F.sticker("b", format: "video"), F.sticker("c"), F.sticker("d"), F.sticker("e")])
        let plan = ImportPlan(pack: pack, existing: existing, mode: .update, intactIDs: [F.id("a"), F.id("b")])
        #expect(plan.requestedIDs == ["b", "c", "d", "e"].map { F.id($0) } && plan.total == 5)
        // The old format of b is still installed, so leaving it out loses nothing.
        #expect(plan.skipped(attempting: []) == 3)
        #expect(plan.unresolved(prepared: [F.id("e")], attempting: [F.id("b"), F.id("e")]) == ["b", "c", "d"].map { F.id($0) })
    }

    @Test func updateLeavesOutStickersTheUserDeletedAndRestoreDoesNot() {
        let existing = F.installed([F.sticker("a")])
        let pack = F.remote([F.sticker("a"), F.sticker("b"), F.sticker("c")])
        let removed: Set = [F.id("b")]
        let update = ImportPlan(pack: pack, existing: existing, mode: .update, intactIDs: [F.id("a")], removedIDs: removed)
        #expect(update.requestedIDs == [F.id("c")] && update.total == 2)
        let restore = ImportPlan(pack: pack, existing: existing, mode: .restore, intactIDs: [F.id("a")], removedIDs: removed)
        #expect(restore.requestedIDs == pack.stickers.map(\.id) && restore.total == 3)
    }

    /// Prepared files on a device are found by these bytes.
    @Test func jobSignatureNeverChanges() throws {
        let json = #"{"name":"testpack","stickerType":"regular","stickers":[{"emoji":"🙂","format":"video","hasThumbnail":true,"height":512,"id":"\#(F.id("a"))","width":512}],"title":"팩"}"#
        let pack = F.remote([F.sticker("a", format: "video")])
        func text(_ mode: ImportMode) throws -> String {
            let plan = ImportPlan(pack: pack, existing: F.installed([]), mode: mode, intactIDs: [])
            return String(decoding: try ImportJobSignature.bytes(pack: pack, plan: plan, origin: F.origin), as: UTF8.self)
        }
        let install = ImportPlan(pack: pack, existing: nil, mode: .install)
        #expect(String(decoding: try ImportJobSignature.bytes(pack: pack, plan: install, origin: F.origin), as: UTF8.self)
            == json + "https://fixture.exampleanimation-pipeline-v3-file")
        #expect(try text(.update) == json + "allhttps://fixture.exampleanimation-pipeline-v3-file")
        #expect(try text(.restore) == json + "restore-original-v1allhttps://fixture.exampleanimation-pipeline-v3-file")
        #expect(WorkerConfiguration.production.origin.absoluteString == "https://stickerbridge.stickerbridge-worker.workers.dev")
    }

    @Test func appliedEmptyPackIsFinished() {
        #expect(ImportProgress(completed: 0, total: 0, failed: 0, applied: true).fraction == 1)
        #expect(ImportProgress(completed: 0, total: 0, failed: 0).fraction == 0)
        #expect(ImportProgress(completed: 2, total: 2, failed: 0).fraction < 1)
    }
}
