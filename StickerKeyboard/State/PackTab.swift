#if KEYBOARD_TEST_SUPPORT
@testable import TelegramSticker
#endif

nonisolated struct PackTab: Equatable {
    let selection: KeyboardSelection
    let title: String
    var cover: Sticker?

    static func identifier(for selection: KeyboardSelection) -> String {
        switch selection {
        case .all: "packTab.all"
        case .recent: "packTab.recent"
        case .pack(let id): "packTab." + id
        }
    }
    var identifier: String { Self.identifier(for: selection) }
}
