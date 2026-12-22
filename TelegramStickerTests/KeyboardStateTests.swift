import Foundation
import Testing
@testable import TelegramSticker

@MainActor
struct KeyboardStateTests {
    private struct Fixture {
        let defaults: UserDefaults
        private let suite = "KeyboardStateTests." + UUID().uuidString
        init() throws { defaults = try #require(UserDefaults(suiteName: suite)) }
        func remove() { defaults.removePersistentDomain(forName: suite) }

        /// A new keyboard in a new process with the same stored preferences.
        @MainActor func state() -> KeyboardState {
            let state = KeyboardState(defaults: defaults, selectionStore: KeyboardSelectionStore(defaults: defaults),
                                      cache: KeyboardLibraryCache())
            state.reloadPreferences()
            return state
        }
    }

    private func library(_ packs: [String], revision: String = UUID().uuidString, unreadable: Bool = false) -> LibraryContents {
        let manifests = packs.map { id in
            PackManifestV1(id: id, title: id.uppercased(), revision: "r", originalCount: 2, stickers: ["1", "2"].map { name in
                StickerRecord(id: name, name: name, format: "png", pngPath: "packs/\(id)/r/\(name).png",
                              thumbnailPath: "packs/\(id)/r/\(name)-thumb.png", sha256: "")
            })
        }
        return LibraryContents(reader: LibraryReader(root: URL(fileURLWithPath: "/keyboard-state-tests")),
            snapshot: LibrarySnapshot(revision: revision, packs: manifests, warnings: unreadable ? ["일부 팩을 읽을 수 없어요."] : []))
    }

    private func order(_ state: KeyboardState) -> [String] { state.packs.map(\.id) }

    @Test func acceptedLibraryPrunesWhatWasDeleted() throws {
        let fixture = try Fixture(), state = fixture.state()
        defer { fixture.remove() }
        state.acceptLibrary(library(["a", "b"]))
        state.recordCopy("a.1"); state.recordCopy("b.2")
        state.savePosition(GridPosition(offset: 80), for: .pack("a"))
        state.savePosition(GridPosition(offset: 90), for: .pack("b"))
        #expect(state.acceptLibrary(library(["b"])))
        #expect(state.sections(for: .recent).flatMap(\.self).map(\.id) == ["b.2"])
        #expect(state.position(for: .pack("a")) == GridPosition())
        #expect(state.position(for: .pack("b")).offset == 90)
        #expect(fixture.state().hasRecentStickers)
    }

    @Test func unreadablePackKeepsHistoryOrderAndSelection() throws {
        let fixture = try Fixture(), state = fixture.state()
        defer { fixture.remove() }
        state.acceptLibrary(library(["a", "b"]))
        state.previewPackMove(from: 1, to: 0)
        #expect(state.finishPackMove(commit: true))
        state.recordCopy("b.1")
        state.select(.pack("b"))
        state.persistSelection(.pack("b"))
        state.acceptLibrary(library(["a"], unreadable: true))
        #expect(state.selection == .pack("b"))
        #expect(state.libraryNote != nil)
        state.acceptLibrary(library(["a", "b"]))
        #expect(order(state) == ["b", "a"])
        #expect(state.sections(for: .recent).flatMap(\.self).map(\.id) == ["b.1"])
        #expect(state.libraryNote == nil)
    }

    @Test func deletingTheSelectedPackFallsBackToAll() throws {
        let fixture = try Fixture(), state = fixture.state()
        defer { fixture.remove() }
        state.acceptLibrary(library(["a", "b"]))
        state.select(.pack("a"))
        state.persistSelection(.pack("a"))
        state.acceptLibrary(library(["b"]))
        #expect(state.selection == .all)
        #expect(fixture.state().selection == .all)
        #expect(state.stickerCount == 2)
    }

    @Test func dragIsSavedOrRevertedAsAWhole() throws {
        let fixture = try Fixture(), state = fixture.state()
        defer { fixture.remove() }
        state.acceptLibrary(library(["a", "b", "c"]))
        state.previewPackMove(from: 0, to: 1)
        state.previewPackMove(from: 1, to: 2)
        #expect(order(state) == ["b", "c", "a"])
        #expect(!state.finishPackMove(commit: false))
        #expect(order(state) == ["a", "b", "c"])

        state.previewPackMove(from: 0, to: 2)
        #expect(state.finishPackMove(commit: true))
        #expect(order(state) == ["b", "c", "a"])
        #expect(state.sections(for: .all).map { $0[0].id } == ["b.1", "c.1", "a.1"])
        let restarted = fixture.state()
        restarted.acceptLibrary(library(["a", "b", "c"]))
        #expect(order(restarted) == ["b", "c", "a"])

        state.resetPackOrder()
        #expect(order(state) == ["a", "b", "c"])
    }

    @Test func returningAPackToItsPlaceIsNotAnOrder() throws {
        let fixture = try Fixture(), state = fixture.state()
        defer { fixture.remove() }
        state.acceptLibrary(library(["a", "b"]))
        #expect(!state.finishPackMove(commit: true), "A long press without movement")
        state.previewPackMove(from: 0, to: 1)
        state.previewPackMove(from: 1, to: 0)
        #expect(!state.finishPackMove(commit: true))
        // The app's own order still applies.
        state.acceptLibrary(library(["b", "a"]))
        #expect(order(state) == ["b", "a"])
    }

    @Test func accessibilityMovesStopAtTheEnds() throws {
        let fixture = try Fixture(), state = fixture.state()
        defer { fixture.remove() }
        state.acceptLibrary(library(["a", "b"]))
        #expect(!state.movePack("a", offset: -1))
        #expect(state.movePack("a", offset: 1))
        #expect(state.tabs.map(\.identifier) == ["packTab.all", "packTab.recent", "packTab.b", "packTab.a"])
    }

    @Test func positionsAreKeptPerList() throws {
        let fixture = try Fixture(), state = fixture.state()
        defer { fixture.remove() }
        let place = GridPosition(offset: 120, anchor: .init(section: 1, item: 14, rows: 0.25))
        state.savePosition(place, for: .all)
        state.savePosition(GridPosition(offset: 40), for: .recent)
        #expect(fixture.state().position(for: .all) == place)
        #expect(fixture.state().position(for: .recent) == GridPosition(offset: 40))
        // Offsets from before anchors were saved keep working.
        fixture.defaults.set(64.0, forKey: "keyboard.scroll.v1.pack.a")
        #expect(state.position(for: .pack("a")) == GridPosition(offset: 64))
    }

    @Test func newPackOrderMovesSectionsInsteadOfReloading() throws {
        let fixture = try Fixture(), state = fixture.state()
        defer { fixture.remove() }
        state.acceptLibrary(library(["a", "b", "c"]))
        let before = state.sections(for: .all)
        state.movePack("a", offset: 1)
        let reordered = try #require(GridChanges<Int>(from: before, to: state.sections(for: .all)))
        #expect(reordered.moved.count == 1)
        #expect(reordered.deleted.isEmpty && reordered.inserted.isEmpty)
        let current = state.sections(for: .all)
        state.acceptLibrary(library(["a", "b", "c", "d"]))
        let added = try #require(GridChanges<Int>(from: current, to: state.sections(for: .all)))
        #expect(added.inserted == [3] && added.deleted.isEmpty && added.moved.isEmpty)
        #expect(GridChanges<Int>(from: [current[0]], to: [current[1]]) == nil)
    }

    @Test func copiedStickerMovesToTheFrontOfTheRecentList() throws {
        let fixture = try Fixture(), state = fixture.state()
        defer { fixture.remove() }
        state.acceptLibrary(library(["a"]))
        state.recordCopy("a.1"); state.recordCopy("a.2")
        let before = state.sections(for: .recent)
        state.recordCopy("a.1")
        let changes = try #require(GridChanges<IndexPath>(from: before, to: state.sections(for: .recent)))
        #expect(changes.moved.count == 1 && changes.inserted.isEmpty && changes.deleted.isEmpty)
        #expect(state.lastCopiedID == "a.1")
    }
}
