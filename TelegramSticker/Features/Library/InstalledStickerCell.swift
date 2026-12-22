import SwiftUI

/// One installed sticker. The sticker is the content, so it has no tile or badge around it.
struct InstalledStickerCell: View {
    let sticker: Sticker
    let pixels: Int
    let paused: Bool
    /// Nil outside selection mode.
    let selected: Bool?
    let copyGeneration: Int

    var body: some View {
        StickerLargePreview(sticker: sticker, pixels: pixels, paused: paused)
            .clipShape(.rect(cornerRadius: 8))
            .modifier(StickerCopyFeedback(generation: copyGeneration))
            .opacity(selected == false ? 0.6 : 1)
            .overlay {
                if let selected { SelectionMark(selected: selected).transition(.scale(scale: 0.5, anchor: .bottomTrailing).combined(with: .opacity)) }
            }
            .appMotion(selected)
            .aspectRatio(1, contentMode: .fit)
            .contentShape(Rectangle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(sticker.isAnimated ? "\(sticker.name), 움직이는 스티커" : sticker.name)
            .accessibilityHint(selected == nil ? "두 번 탭하면 복사해요." : "두 번 탭하면 선택하거나 해제해요.")
            .accessibilityAddTraits(selected == true ? [.isButton, .isSelected] : .isButton)
    }
}

/// Follows the cell, not the text size: ten columns leave 34 points for a sticker.
private struct SelectionMark: View {
    let selected: Bool
    var body: some View {
        GeometryReader { cell in
            Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                .font(.system(size: min(20, cell.size.width * 0.32), weight: .medium))
                .symbolRenderingMode(.palette)
                .foregroundStyle(selected ? .white : .white.opacity(0.9), selected ? Color.accentColor : .clear)
                .background { Circle().fill(selected ? .clear : .black.opacity(0.25)) }
                .shadow(color: .black.opacity(0.25), radius: 1.5)
                .contentTransition(.symbolEffect(.replace))
                .padding(min(5, cell.size.width * 0.06))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        }
    }
}

/// A local, finite acknowledgement; repeated copies of the same sticker restart it.
private struct StickerCopyFeedback: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let generation: Int
    private struct Frame {
        var scale: CGFloat = 1
        var badgeOpacity: Double = 0
    }

    func body(content: Content) -> some View {
        let scales = !reduceMotion
        return content.keyframeAnimator(initialValue: Frame(), trigger: generation) { preview, frame in
            preview
                .scaleEffect(scales ? frame.scale : 1)
                .overlay {
                    GeometryReader { cell in
                        let size = min(20, cell.size.width * 0.32)
                        Image(systemName: "doc.on.doc")
                            .font(.system(size: size, weight: .bold))
                            .padding(size * 0.45)
                            .glassEffect(.regular, in: .circle)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    .opacity(frame.badgeOpacity)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
        } keyframes: { _ in
            KeyframeTrack(\.scale) {
                CubicKeyframe(0.9, duration: 0.1)
                CubicKeyframe(1.05, duration: 0.16)
                CubicKeyframe(1, duration: 0.16)
            }
            KeyframeTrack(\.badgeOpacity) {
                LinearKeyframe(1, duration: 0.08)
                LinearKeyframe(1, duration: 0.28)
                LinearKeyframe(0, duration: 0.2)
            }
        }
    }
}
