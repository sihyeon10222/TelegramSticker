import AppKit

/// Borderless windows refuse the keyboard by default.
final class PickerPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}
