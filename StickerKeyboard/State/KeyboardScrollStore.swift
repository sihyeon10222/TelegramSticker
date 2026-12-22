import Foundation

/// Where each list was left, in the extension's own defaults.
@MainActor
final class KeyboardScrollStore {
    private let defaults: UserDefaults
    private let offsetPrefix = "keyboard.scroll.v1."
    private let anchorsKey = "keyboard.scrollAnchors.v1"

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    private func name(of selection: KeyboardSelection) -> String {
        switch selection {
        case .all: "all"
        case .recent: "recent"
        case .pack(let id): "pack." + id
        }
    }

    private var anchors: [String: GridPosition.Anchor] {
        get {
            defaults.data(forKey: anchorsKey)
                .flatMap { try? JSONDecoder().decode([String: GridPosition.Anchor].self, from: $0) } ?? [:]
        }
        set { defaults.set(try? JSONEncoder().encode(newValue), forKey: anchorsKey) }
    }

    func save(_ position: GridPosition, for selection: KeyboardSelection) {
        guard position.offset.isFinite else { return }
        let name = name(of: selection)
        defaults.set(Double(max(0, position.offset)), forKey: offsetPrefix + name)
        anchors[name] = position.anchor
    }

    func position(for selection: KeyboardSelection) -> GridPosition {
        let name = name(of: selection)
        let offset = defaults.double(forKey: offsetPrefix + name)
        return GridPosition(offset: offset.isFinite ? max(0, offset) : 0, anchor: anchors[name])
    }

    /// Positions are keyed by pack. A pack that is gone, or reinstalled later, starts at the top.
    func prune(keeping packIDs: Set<String>) {
        let packs = name(of: .pack(""))
        let isGone = { (name: String) in name.hasPrefix(packs) && !packIDs.contains(String(name.dropFirst(packs.count))) }
        for key in defaults.dictionaryRepresentation().keys
        where key.hasPrefix(offsetPrefix) && isGone(String(key.dropFirst(offsetPrefix.count))) {
            defaults.removeObject(forKey: key)
        }
        let kept = anchors.filter { !isGone($0.key) }
        if kept != anchors { anchors = kept }
    }

    func reset() {
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix(offsetPrefix) {
            defaults.removeObject(forKey: key)
        }
        defaults.removeObject(forKey: anchorsKey)
    }
}
