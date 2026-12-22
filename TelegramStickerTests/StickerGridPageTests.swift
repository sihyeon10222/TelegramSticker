import Testing
import UIKit
@testable import TelegramSticker

@MainActor
struct StickerGridPageTests {
    private func stickers(_ pack: String, _ count: Int) -> [Sticker] {
        (0..<count).map { Sticker(id: "\(pack).\($0)", name: "\($0)", detail: pack) }
    }

    private func page(width: CGFloat, _ sections: [[Sticker]]) -> StickerGridPage {
        let page = StickerGridPage(images: StickerImages(maximumPixelSize: 160))
        resize(page, width: width)
        page.update(sections, emptyText: "", animated: false)
        page.layOutCells()
        return page
    }

    private func resize(_ page: StickerGridPage, width: CGFloat) {
        page.frame = CGRect(x: 0, y: 0, width: width, height: 220)
        page.layOutCells()
    }

    @Test func repeatedRotationKeepsThePlace() throws {
        let page = page(width: 430, [stickers("a", 60), stickers("b", 600)])
        page.scroll(to: GridPosition(offset: 2_000))
        let place = page.position
        try #require(place.anchor != nil)
        // Column counts that do not divide each other round to another row every time.
        for width in [640, 760, 550, 430] as [CGFloat] {
            resize(page, width: width)
            #expect(page.position == place)
        }
        #expect(abs(page.position.offset - 2_000) < 0.5)
    }

    @Test func scrollingOrOtherContentReplacesTheRequestedPlace() {
        let page = page(width: 430, [stickers("a", 600)])
        page.scroll(to: GridPosition(offset: 2_000))
        page.scroll(to: page.position)
        let place = page.position
        page.update([stickers("a", 12)], emptyText: "", animated: false)
        page.layOutCells()
        #expect(page.position != place)
        page.open([stickers("b", 600)], emptyText: "", at: place)
        #expect(page.position == place)
    }

    /// Packs before the one in view can move or disappear while the list is open or saved.
    @Test func aSavedPlaceFollowsItsStickerToAnotherSection() throws {
        let a = stickers("a", 60), b = stickers("b", 60), c = stickers("c", 60)
        let page = page(width: 430, [a, b, c])
        // Saved by an older version, without the sticker.
        page.scroll(to: GridPosition(offset: 0, anchor: .init(section: 1, item: 14, rows: 0)))
        let place = page.position, anchor = try #require(place.anchor), id = try #require(anchor.stickerID)
        #expect(id == "b.14")
        #expect(anchor.found(in: [a, b, c]) == anchor)
        let moved = anchor.found(in: [c, a, b])
        #expect(moved.section == 2 && moved.item == anchor.item)
        // The sticker is gone: stay in its pack. The pack is gone: keep the numbers.
        #expect(anchor.found(in: [Array(b.prefix(3))]).section == 0)
        #expect(anchor.found(in: [Array(b.prefix(3))]).item == 2)
        #expect(anchor.found(in: [a, c]) == anchor)
        page.open([c, a, b], emptyText: "", at: place)
        #expect(page.position.anchor?.stickerID == id && page.position.anchor?.section == 2)
    }

    @Test func openedPageShowsTheSavedPlaceFromAnotherWidth() throws {
        let wide = page(width: 760, [stickers("a", 600)])
        wide.scroll(to: GridPosition(offset: 1_500))
        let place = wide.position
        let narrow = page(width: 430, [stickers("b", 600)])
        narrow.open([stickers("a", 600)], emptyText: "", at: place)
        resize(narrow, width: 760)
        #expect(narrow.position == place)
        let anchor = try #require(place.anchor)
        #expect(anchor.item > 0 && narrow.hasVisibleItems)
    }
}
