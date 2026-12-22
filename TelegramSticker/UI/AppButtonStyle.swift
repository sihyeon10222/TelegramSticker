import SwiftUI

extension View {
    /// Buttons inside content. Glass belongs to bars and floating controls, so these are flat.
    func appButton(_ prominence: AppButtonStyle.Prominence = .secondary) -> some View {
        buttonStyle(AppButtonStyle(prominence: prominence))
    }
}

/// App-owned rather than a system glass style: those play their own press feedback,
/// and the app deliberately has no haptics.
struct AppButtonStyle: ButtonStyle {
    enum Prominence { case primary, secondary }
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.controlSize) private var controlSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let prominence: Prominence

    private var metrics: (horizontal: CGFloat, height: CGFloat, font: Font) {
        switch controlSize {
        case .mini, .small: (14, 32, .subheadline.weight(.semibold))
        case .large, .extraLarge: (20, 50, .body.weight(.semibold))
        default: (16, 40, .subheadline.weight(.semibold))
        }
    }

    private func colors(_ role: ButtonRole?) -> (label: Color, fill: Color) {
        guard isEnabled else { return (.secondary, Color(uiColor: .tertiarySystemFill)) }
        let destructive = role == .destructive
        // The dark accent is light enough to read as text, and too light to carry white text.
        if prominence == .primary { return (.white, destructive ? .red : .buttonFill) }
        let tint: Color = destructive ? .red : .accentColor
        return (tint, tint.opacity(0.12))
    }

    func makeBody(configuration: Configuration) -> some View {
        let colors = colors(configuration.role)
        configuration.label
            .font(metrics.font)
            .multilineTextAlignment(.center)
            .padding(.horizontal, metrics.horizontal)
            .padding(.vertical, 6)
            .frame(minHeight: metrics.height)
            .foregroundStyle(colors.label)
            .background(colors.fill, in: .capsule)
            .contentShape(FingerHeight())
            .opacity(configuration.isPressed ? 0.7 : 1)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
            .animation(.snappy(duration: 0.2), value: configuration.isPressed)
            .appMotion(isEnabled)
    }
}

/// Small capsules keep their size but answer to a finger-sized height. Only the height grows:
/// sideways the area would reach into the button next to it.
private struct FingerHeight: Shape {
    func path(in rect: CGRect) -> Path { Path(rect.insetBy(dx: 0, dy: min(0, (rect.height - 44) / 2))) }
}

/// A switch drawn with a plain button avoids the native switch's selection haptic.
struct AppQuietToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            HStack {
                configuration.label
                Spacer()
                Capsule()
                    .fill(configuration.isOn ? Color.accentColor : Color.secondary.opacity(0.25))
                    .frame(width: 51, height: 31)
                    .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                        Circle().fill(.white).frame(width: 27, height: 27).padding(2)
                    }
                    .accessibilityHidden(true)
                    .animation(.snappy(duration: 0.25), value: configuration.isOn)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(configuration.isOn ? Text("켬") : Text("끔"))
        .accessibilityAddTraits(configuration.isOn ? [.isToggle, .isSelected] : [.isToggle])
    }
}
