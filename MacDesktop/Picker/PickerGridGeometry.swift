import CoreGraphics
import Foundation

/// Positions of the cells and titles of one page, and the way the arrow keys move between them.
/// Coordinates start at the top left.
struct PickerGridGeometry {
    enum Direction { case left, right, up, down }

    /// Between stickers, and between the page and the popup's edge.
    static let spacing: CGFloat = 2
    let width: CGFloat
    let columns: Int
    let cellSide: CGFloat
    let height: CGFloat
    private let sections: [Section]
    private struct Section {
        let index: Int
        /// The first sticker of this section among all stickers of the page.
        let start: Int
        let count: Int
        let title: CGRect?
        let cellsY: CGFloat
        let bottom: CGFloat
    }

    /// Sections without stickers take no space.
    init(sections: [PickerSection], width: CGFloat, cellTarget: CGFloat) {
        let columns = Self.columns(width: width, cellTarget: cellTarget)
        let cellSide = floor((width - CGFloat(columns - 1) * Self.spacing) / CGFloat(columns))
        var placed: [Section] = []
        var y: CGFloat = 0
        var start = 0
        for (index, section) in sections.enumerated() where !section.stickers.isEmpty {
            if !placed.isEmpty { y += 6 }
            let title = section.title.map { _ in CGRect(x: 0, y: y, width: width, height: 18) }
            if title != nil { y += 20 }
            let count = section.stickers.count
            let rows = (count + columns - 1) / columns
            let bottom = y + CGFloat(rows) * (cellSide + Self.spacing) - Self.spacing
            placed.append(Section(index: index, start: start, count: count, title: title, cellsY: y, bottom: bottom))
            y = bottom
            start += count
        }
        self.width = width; self.columns = columns; self.cellSide = cellSide
        self.sections = placed; height = y
    }

    /// Cells never grow beyond the target; they shrink to fill the row.
    static func columns(width: CGFloat, cellTarget: CGFloat) -> Int {
        max(1, Int(ceil((width + spacing) / (cellTarget + spacing))))
    }

    func frame(ofSticker index: Int) -> CGRect? {
        section(of: index).map { frame(ofSticker: index - $0.start, in: $0) }
    }

    func stickers(from minY: CGFloat, to maxY: CGFloat) -> [Int: CGRect] {
        var frames: [Int: CGRect] = [:]
        for section in sections where section.bottom >= minY && section.cellsY <= maxY {
            let pitch = cellSide + Self.spacing
            let first = max(0, Int(floor((minY - section.cellsY) / pitch))) * columns
            let last = min(section.count, (Int(floor((maxY - section.cellsY) / pitch)) + 1) * columns)
            guard first < last else { continue }
            for index in first..<last { frames[section.start + index] = frame(ofSticker: index, in: section) }
        }
        return frames
    }

    func titles(from minY: CGFloat, to maxY: CGFloat) -> [Int: CGRect] {
        Dictionary(uniqueKeysWithValues: sections.compactMap { section in
            section.title.flatMap { $0.maxY >= minY && $0.minY <= maxY ? (section.index, $0) : nil }
        })
    }

    /// Left and right follow reading order across packs; up and down keep the column where they can.
    /// Nil at the ends of the page.
    func sticker(_ direction: Direction, of index: Int) -> Int? {
        guard let position = sections.firstIndex(where: { index >= $0.start && index < $0.start + $0.count }),
              let last = sections.last else { return nil }
        let section = sections[position]
        let local = index - section.start
        switch direction {
        case .left: return index > 0 ? index - 1 : nil
        case .right: return index + 1 < last.start + last.count ? index + 1 : nil
        case .up:
            if local >= columns { return index - columns }
            guard position > 0 else { return nil }
            let above = sections[position - 1]
            let lastRow = (above.count - 1) / columns * columns
            return above.start + min(lastRow + local, above.count - 1)
        case .down:
            if local / columns < (section.count - 1) / columns { return min(index + columns, section.start + section.count - 1) }
            guard position + 1 < sections.count else { return nil }
            let below = sections[position + 1]
            return below.start + min(local % columns, below.count - 1)
        }
    }

    private func section(of index: Int) -> Section? {
        sections.first { index >= $0.start && index < $0.start + $0.count }
    }

    private func frame(ofSticker local: Int, in section: Section) -> CGRect {
        CGRect(x: CGFloat(local % columns) * (cellSide + Self.spacing),
               y: section.cellsY + CGFloat(local / columns) * (cellSide + Self.spacing), width: cellSide, height: cellSide)
    }
}
