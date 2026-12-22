import Foundation
@testable import TelegramSticker

/// Self-made PNGs from the Debug host app. Release builds and the keyboard contain none of them.
nonisolated extension Sticker {
    static let all = [
        sample("sample-smile", name: "웃는 얼굴", detail: "투명한 바깥 배경"),
        sample("sample-hearts", name: "겹친 하트", detail: "반투명한 작은 하트"),
        sample("sample-sparkle", name: "반짝 별", detail: "반투명한 빛 테두리")
    ]

    private static func sample(_ id: String, name: String, detail: String) -> Sticker {
        Sticker(id: id, name: name, detail: detail, imageURL: Bundle.main.url(forResource: id, withExtension: "png"))
    }
}
