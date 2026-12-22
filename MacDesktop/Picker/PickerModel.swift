import Foundation

struct PickerSection {
    let title: String?
    let stickers: [DesktopSticker]
}
/// What the popup shows and remembers. Only the user's own choices are written back;
/// a fallback for a missing pack stays in memory.
@MainActor
final class PickerModel {
    /// Why a page has no stickers.
    enum EmptyState: Equatable { case loading, unavailable(String), noPacks, noRecents, emptyPack }

    static let recentLimit = 24
    static let cellSizes: ClosedRange<CGFloat> = 36...144
    let defaults: UserDefaults
    private(set) var packs: [DesktopPack] = []
    private(set) var isLoaded = false
    /// Names the saved pack until the library has loaded, even if that pack turns out to be gone.
    private(set) var selected: String
    private(set) var recent: [String]
    private(set) var cellTarget: CGFloat
    var choices: [String] { ["all", "recent"] + packs.map(\.id) }

    init(defaults: UserDefaults) {
        self.defaults = defaults
        selected = defaults.string(forKey: "mac.lastPack") ?? "all"
        var seen = Set<String>()
        recent = Array((defaults.stringArray(forKey: "mac.recentStickers") ?? [])
            .filter { seen.insert($0).inserted }.prefix(Self.recentLimit))
        let savedSize = CGFloat(defaults.double(forKey: "mac.pickerCellSize.v1"))
        cellTarget = Self.cellSizes.contains(savedSize) ? savedSize : 72
    }

    func load(_ library: DesktopSnapshot) {
        packs = library.packs
        isLoaded = true
        applyPackOrder(prune: library.isComplete)
        if library.isComplete {
            let available = Set(packs.flatMap(\.stickers).map(\.id))
            recent = recent.filter { available.contains($0) }
            defaults.set(recent, forKey: "mac.recentStickers")
        }
        if !choices.contains(selected) { selected = "all" }
    }

    func select(_ id: String) {
        selected = id
        defaults.set(id, forKey: "mac.lastPack")
    }

    /// The choice `step` tabs away. A selection that is not listed counts as the first tab.
    func choice(_ step: Int) -> String? {
        let choices = choices
        let index = (choices.firstIndex(of: selected) ?? 0) + step
        return choices.indices.contains(index) ? choices[index] : nil
    }

    func setCellTarget(_ size: CGFloat, persist: Bool) {
        guard size.isFinite else { return }
        cellTarget = min(Self.cellSizes.upperBound, max(Self.cellSizes.lowerBound, size))
        if persist { defaults.set(Double(cellTarget), forKey: "mac.pickerCellSize.v1") }
    }

    func emptyState(for id: String) -> EmptyState? {
        guard isLoaded else { return .loading }
        guard !packs.isEmpty else { return .noPacks }
        guard sections(for: id).allSatisfy(\.stickers.isEmpty) else { return nil }
        return id == "recent" ? .noRecents : .emptyPack
    }

    func sections(for id: String) -> [PickerSection] {
        if id == "all" { return packs.map { PickerSection(title: $0.title, stickers: $0.stickers) } }
        if id == "recent" {
            let all = Dictionary(packs.flatMap(\.stickers).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            return [PickerSection(title: nil, stickers: recent.compactMap { all[$0] })]
        }
        return [PickerSection(title: nil, stickers: packs.first { $0.id == id }?.stickers ?? [])]
    }
    func record(_ id: String) {
        recent.removeAll { $0 == id }; recent.insert(id, at: 0)
        recent = Array(recent.prefix(Self.recentLimit))
        defaults.set(recent, forKey: "mac.recentStickers")
    }
    func clearRecent() {
        recent = []
        defaults.removeObject(forKey: "mac.recentStickers")
        defaults.removeObject(forKey: "mac.pickerScroll.v1.recent")
    }
    @discardableResult
    func movePack(_ id: String, to index: Int) -> Bool {
        guard let from = packs.firstIndex(where: { $0.id == id }), packs.indices.contains(index) else { return false }
        guard from != index else { return true }
        let pack = packs.remove(at: from)
        packs.insert(pack, at: index)
        defaults.set(packs.map(\.id), forKey: "mac.pickerPackOrder.v1")
        return true
    }
    private func applyPackOrder(prune: Bool) {
        guard let saved = defaults.stringArray(forKey: "mac.pickerPackOrder.v1") else { return }
        let ranks = Dictionary(saved.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: { min($0, $1) })
        packs = packs.enumerated().sorted {
            let lhs = ranks[$0.element.id] ?? Int.max, rhs = ranks[$1.element.id] ?? Int.max
            return lhs == rhs ? $0.offset < $1.offset : lhs < rhs
        }.map(\.element)
        if prune { defaults.set(packs.map(\.id), forKey: "mac.pickerPackOrder.v1") }
    }
}
