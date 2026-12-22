import UIKit
import Testing
@testable import TelegramSticker

@MainActor
struct StickerGridLayoutTests {
    @Test func oneCollectionRecalculatesFourRowsAcrossHostHeightChanges() throws {
        let source = GridDataSource(counts: [60, 45])
        let layout = StickerGridLayout()
        let grid = UICollectionView(frame: .zero, collectionViewLayout: layout)
        grid.register(UICollectionViewCell.self, forCellWithReuseIdentifier: "cell")
        grid.dataSource = source
        grid.contentInsetAdjustmentBehavior = .never
        grid.reloadData()
        for height in [218.0, 202.0, 194.0, 182.0, 218.0, 202.0] {
            grid.frame = CGRect(x: 0, y: 0, width: 385, height: height)
            grid.layoutIfNeeded()
            let first = try #require(layout.layoutAttributesForItem(at: IndexPath(item: 0, section: 0)))
            let seventh = try #require(layout.layoutAttributesForItem(at: IndexPath(item: 6, section: 0)))
            let eighth = try #require(layout.layoutAttributesForItem(at: IndexPath(item: 7, section: 0)))
            let last = try #require(layout.layoutAttributesForItem(at: IndexPath(item: 27, section: 0)))
            #expect(first.frame.minY == seventh.frame.minY)
            #expect(eighth.frame.minY > first.frame.maxY)
            #expect(abs(last.frame.maxY - height) < 0.001)
            #expect((layout.layoutAttributesForElements(in: grid.bounds) ?? []).count == 28)
            #expect(first.frame.height >= 44)
        }
        let lastA = try #require(layout.layoutAttributesForItem(at: IndexPath(item: 59, section: 0)))
        let firstB = try #require(layout.layoutAttributesForItem(at: IndexPath(item: 0, section: 1)))
        #expect(firstB.frame.minX == 0)
        #expect(abs(firstB.frame.minY - lastA.frame.maxY - 6) < 0.001)
    }

    @Test func narrowShortAndEmptyViewportsRemainValidAndScrollable() throws {
        let source = GridDataSource(counts: [1000, 1000])
        let layout = StickerGridLayout()
        let grid = UICollectionView(frame: CGRect(x: 0, y: 0, width: 320, height: 140), collectionViewLayout: layout)
        grid.register(UICollectionViewCell.self, forCellWithReuseIdentifier: "cell")
        grid.dataSource = source; grid.reloadData(); grid.layoutIfNeeded()
        let visible = try #require(layout.layoutAttributesForElements(in: grid.bounds))
        #expect(visible.count == 21) // 7 columns, 3 complete rows.
        #expect(visible.allSatisfy { grid.bounds.contains($0.frame) })
        #expect(layout.collectionViewContentSize.height > 140)
        grid.bounds.origin.y = 2000
        let scrolled = try #require(layout.layoutAttributesForElements(in: grid.bounds))
        #expect(!scrolled.isEmpty && scrolled.count <= 30)
        #expect(scrolled.allSatisfy { $0.frame.intersects(grid.bounds) })
        source.counts = [0]
        grid.reloadData(); grid.layoutIfNeeded()
        #expect(layout.collectionViewContentSize.height == 0)
        #expect(layout.layoutAttributesForElements(in: grid.bounds)?.isEmpty == true)
    }

    /// Large cells on a full keyboard, an iPhone's small ones on the keyboard that floats.
    @Test(arguments: [(CGFloat(1024), 11), (312, 6)]) func anIPadsColumnsFollowTheKeyboardsWidth(width: CGFloat, columns: Int) throws {
        let source = GridDataSource(counts: [60])
        let layout = StickerGridLayout()
        let grid = UICollectionView(frame: CGRect(x: 0, y: 0, width: width, height: 229), collectionViewLayout: layout)
        grid.traitOverrides.userInterfaceIdiom = .pad
        grid.updateTraitsIfNeeded()
        try #require(grid.traitCollection.userInterfaceIdiom == .pad)
        grid.register(UICollectionViewCell.self, forCellWithReuseIdentifier: "cell")
        grid.dataSource = source; grid.reloadData(); grid.layoutIfNeeded()
        let tops = try (0..<60).map { try #require(layout.layoutAttributesForItem(at: IndexPath(item: $0, section: 0))).frame.minY }
        #expect(tops.filter { $0 == 0 }.count == columns)
    }

    @Test func positionShowsTheSameStickerWithOtherColumnsAndRows() throws {
        let source = GridDataSource(counts: [60, 200])
        let layout = StickerGridLayout()
        let portrait = CGRect(x: 0, y: 0, width: 385, height: 218), landscape = CGRect(x: 0, y: 0, width: 850, height: 166)
        let grid = UICollectionView(frame: portrait, collectionViewLayout: layout)
        grid.register(UICollectionViewCell.self, forCellWithReuseIdentifier: "cell")
        grid.dataSource = source
        grid.contentInsetAdjustmentBehavior = .never
        grid.reloadData(); grid.layoutIfNeeded()
        let end = layout.collectionViewContentSize.height - portrait.height
        for offset in stride(from: 0, through: end, by: 37) {
            let position = layout.position(at: offset)
            #expect(abs(layout.offset(for: position) - offset) < 0.001, "The same grid restores the same offset")
            let anchor = try #require(position.anchor)
            grid.frame = landscape; grid.layoutIfNeeded()
            let viewport = CGRect(x: 0, y: layout.offset(for: position), width: landscape.width, height: landscape.height)
            let sticker = try #require(layout.layoutAttributesForItem(at: IndexPath(item: anchor.item, section: anchor.section)))
            #expect(sticker.frame.intersects(viewport))
            grid.frame = portrait; grid.layoutIfNeeded()
        }
        // Without an anchor, or without its sticker, the saved points still count.
        #expect(layout.offset(for: GridPosition(offset: 50)) == 50)
        #expect(layout.offset(for: GridPosition(offset: 50, anchor: .init(section: 7, item: 0, rows: 0))) == 50)
        #expect(layout.offset(for: GridPosition(offset: 1_000_000)) == end)
    }
}

@MainActor
private final class GridDataSource: NSObject, UICollectionViewDataSource {
    var counts: [Int]
    init(counts: [Int]) { self.counts = counts }
    func numberOfSections(in collectionView: UICollectionView) -> Int { counts.count }
    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int { counts[section] }
    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        collectionView.dequeueReusableCell(withReuseIdentifier: "cell", for: indexPath)
    }
}
