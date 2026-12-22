import CoreGraphics
import Foundation
import Testing

/// The Mac popup's files are compiled into this target, because the app never contains them.
@MainActor
final class PickerModelTests {
    private let suite = "StickerBridgeTests." + UUID().uuidString
    private let defaults: UserDefaults

    init() throws { defaults = try #require(UserDefaults(suiteName: suite)) }
    deinit { UserDefaults.standard.removePersistentDomain(forName: suite) }

    private func pack(_ id: String, stickers: Int = 2) -> DesktopPack {
        DesktopPack(id: id, title: id, stickers: (0..<stickers).map {
            DesktopSticker(id: "\(id).\($0)", name: "\($0)", thumbnail: nil, playback: nil, animation: nil)
        })
    }
    private func library(_ packs: String..., isComplete: Bool = true) -> DesktopSnapshot {
        DesktopSnapshot(packs: packs.map { pack($0) }, isComplete: isComplete, cacheGeneration: nil)
    }
    private func model(_ library: DesktopSnapshot? = nil) -> PickerModel {
        let model = PickerModel(defaults: defaults)
        if let library { model.load(library) }
        return model
    }

    // MARK: Selection

    @Test func savedPackIsSelectedAgain() {
        model(library("a", "b")).select("b")
        #expect(model(library("a", "b")).selected == "b")
    }

    @Test func savedPackIsKeptUntilTheLibraryHasLoaded() {
        defaults.set("b", forKey: "mac.lastPack")
        let model = model()
        #expect(model.selected == "b")
        #expect(model.emptyState(for: model.selected) == .loading)
        model.load(library("a", "b"))
        #expect(model.selected == "b")
        #expect(model.emptyState(for: model.selected) == nil)
    }

    @Test(arguments: [true, false]) func missingPackOpensAllWithoutForgettingIt(isComplete: Bool) {
        defaults.set("gone", forKey: "mac.lastPack")
        let model = model(library("a", isComplete: isComplete))
        #expect(model.selected == "all")
        #expect(defaults.string(forKey: "mac.lastPack") == "gone")
        #expect(model.choice(2) == "a")
    }

    @Test func packRemovedWhileSelectedFallsBackToAll() {
        let model = model(library("a", "b"))
        model.select("b")
        model.load(library("a"))
        #expect(model.selected == "all")
    }

    @Test func neighbouringTabsStopAtTheEnds() {
        let model = model(library("a"))
        #expect(model.choice(-1) == nil)
        #expect(model.choice(1) == "recent")
        model.select("a")
        #expect(model.choice(-1) == "recent")
        #expect(model.choice(1) == nil)
    }

    @Test func emptyPagesSayWhy() {
        let model = model(library())
        #expect(model.emptyState(for: "all") == .noPacks)
        #expect(model.emptyState(for: "recent") == .noPacks)
        model.load(DesktopSnapshot(packs: [pack("a"), pack("b", stickers: 0)], isComplete: true, cacheGeneration: nil))
        #expect(model.emptyState(for: "all") == nil)
        #expect(model.emptyState(for: "recent") == .noRecents)
        #expect(model.emptyState(for: "b") == .emptyPack)
    }

    // MARK: Recent stickers

    @Test func recentStickersAreUniqueNewestFirstAndLimited() {
        let model = model()
        for index in 0..<30 { model.record("a.\(index)") }
        model.record("a.10")
        #expect(model.recent.count == PickerModel.recentLimit)
        #expect(model.recent.prefix(2) == ["a.10", "a.29"])
        #expect(Set(model.recent).count == model.recent.count)
        #expect(self.model().recent == model.recent)
    }

    @Test func recentStickersOfDeletedPacksAreDroppedOnlyFromACompleteLibrary() {
        let saved = ["a.0", "gone.0", "a.0", "a.1"]
        defaults.set(saved, forKey: "mac.recentStickers")
        #expect(model(library("a", isComplete: false)).recent == ["a.0", "gone.0", "a.1"])
        #expect(defaults.stringArray(forKey: "mac.recentStickers") == saved)
        let model = model(library("a"))
        #expect(model.recent == ["a.0", "a.1"])
        #expect(model.sections(for: "recent").flatMap(\.stickers).map(\.id) == ["a.0", "a.1"])
        #expect(defaults.stringArray(forKey: "mac.recentStickers") == ["a.0", "a.1"])
    }

    // MARK: Order

    @Test func movedPacksKeepTheirOrderAndNewOnesFollow() {
        let model = model(library("a", "b", "c"))
        #expect(model.movePack("c", to: 0))
        #expect(!model.movePack("missing", to: 0))
        #expect(!model.movePack("a", to: 3))
        #expect(model.packs.map(\.id) == ["c", "a", "b"])
        #expect(self.model(library("new", "a", "b", "c")).packs.map(\.id) == ["c", "a", "b", "new"])
    }

    @Test func orderForgetsDeletedPacksOnlyInACompleteLibrary() {
        defaults.set(["b", "gone", "a"], forKey: "mac.pickerPackOrder.v1")
        #expect(model(library("a", "b", isComplete: false)).packs.map(\.id) == ["b", "a"])
        #expect(defaults.stringArray(forKey: "mac.pickerPackOrder.v1") == ["b", "gone", "a"])
        _ = model(library("a", "b"))
        #expect(defaults.stringArray(forKey: "mac.pickerPackOrder.v1") == ["b", "a"])
    }

    // MARK: Grid

    /// Three columns: a pack of four above a pack of two.
    private var grid: PickerGridGeometry {
        let sections = [PickerSection(title: "a", stickers: pack("a", stickers: 4).stickers),
                        PickerSection(title: "empty", stickers: []),
                        PickerSection(title: "b", stickers: pack("b", stickers: 2).stickers)]
        return PickerGridGeometry(sections: sections, width: 220, cellTarget: 72)
    }

    @Test func arrowKeysCrossPacks() {
        #expect(grid.columns == 3)
        #expect(grid.sticker(.left, of: 0) == nil)
        #expect(grid.sticker(.right, of: 3) == 4)
        #expect(grid.sticker(.right, of: 5) == nil)
        #expect(grid.sticker(.down, of: 0) == 3)
        #expect(grid.sticker(.down, of: 2) == 3)
        #expect(grid.sticker(.down, of: 3) == 4)
        #expect(grid.sticker(.down, of: 5) == nil)
        #expect(grid.sticker(.up, of: 5) == 3)
        #expect(grid.sticker(.up, of: 3) == 0)
        #expect(grid.sticker(.up, of: 1) == nil)
    }

    @Test func onlyVisibleCellsGetAFrame() throws {
        let all = grid.stickers(from: 0, to: grid.height)
        #expect(all.count == 6)
        #expect(all.allSatisfy { grid.frame(ofSticker: $0.key) == $0.value })
        #expect(grid.titles(from: 0, to: grid.height).keys.sorted() == [0, 2])
        let lastRow = try #require(grid.frame(ofSticker: 4))
        #expect(grid.stickers(from: lastRow.minY + 1, to: grid.height).keys.sorted() == [4, 5])
    }

    // MARK: Placement

    @Test func popupKeepsItsRelativePlaceOnAnotherDisplay() {
        let left = CGRect(x: 0, y: 0, width: 1000, height: 800), right = CGRect(x: 1000, y: 0, width: 2000, height: 1600)
        let saved = CGRect(x: 500, y: 400, width: 500, height: 400)
        #expect(PickerPlacement.frame(saved: saved, screens: [left, right], target: left) == saved)
        #expect(PickerPlacement.frame(saved: saved, screens: [left, right], target: right)
            == CGRect(x: 2500, y: 1200, width: 500, height: 400))
    }

    @Test func popupFromADisconnectedDisplayIsCentered() {
        let screen = CGRect(x: 0, y: 0, width: 1000, height: 800)
        let saved = CGRect(x: 5000, y: 0, width: 500, height: 400)
        #expect(PickerPlacement.frame(saved: saved, screens: [screen], target: screen) == CGRect(x: 250, y: 200, width: 500, height: 400))
        #expect(PickerPlacement.frame(saved: nil, screens: [screen], target: screen) == CGRect(x: 240, y: 220, width: 520, height: 360))
    }
}
