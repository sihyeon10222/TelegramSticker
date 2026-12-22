import CoreGraphics

/// Where the popup opens: on the display in use, at the place it had on its previous display.
enum PickerPlacement {
    static let defaultSize = CGSize(width: 520, height: 360)
    static let minimumSize = CGSize(width: 360, height: 260)

    /// `screens` and `target` are the visible areas of the displays, without menu bar and Dock.
    static func frame(saved: CGRect?, screens: [CGRect], target: CGRect) -> CGRect {
        let size = saved?.size ?? defaultSize
        let origin = saved.flatMap { saved in
            source(of: saved, in: screens).map { relativeOrigin(of: saved, in: $0) }
        } ?? CGPoint(x: 0.5, y: 0.5)
        let width = min(max(size.width, minimumSize.width), target.width)
        let height = min(max(size.height, minimumSize.height), target.height)
        return CGRect(x: (target.minX + origin.x * (target.width - width)).rounded(),
                      y: (target.minY + origin.y * (target.height - height)).rounded(), width: width, height: height)
    }

    /// The display that showed most of the popup. Nil when it has been disconnected.
    private static func source(of frame: CGRect, in screens: [CGRect]) -> CGRect? {
        func area(_ screen: CGRect) -> CGFloat {
            let shared = frame.intersection(screen)
            return shared.isNull ? 0 : shared.width * shared.height
        }
        return screens.filter { area($0) > 0 }.max { area($0) < area($1) }
    }

    /// 0 is the left or bottom edge, 1 the right or top edge.
    private static func relativeOrigin(of frame: CGRect, in screen: CGRect) -> CGPoint {
        func position(_ offset: CGFloat, _ room: CGFloat) -> CGFloat { room > 0 ? min(max(offset / room, 0), 1) : 0 }
        return CGPoint(x: position(frame.minX - screen.minX, screen.width - frame.width),
                       y: position(frame.minY - screen.minY, screen.height - frame.height))
    }
}
