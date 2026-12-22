import SwiftUI

/// Running work, shown by the tab bar like the system's mini player.
struct WorkAccessory: View {
    @Environment(\.tabViewBottomAccessoryPlacement) private var placement
    @Environment(AppRouter.self) private var router

    var body: some View {
        let background = BackgroundWork.shared
        // The system animates the bar away after the work has ended. Without content it would be an empty capsule.
        if let work = background.current ?? background.last { content(work).allowsHitTesting(background.current != nil) }
    }

    private func content(_ work: BackgroundWork.Summary) -> some View {
        HStack(spacing: 12) {
            Button { if let running = work.work { router.show(running) } } label: {
                HStack(spacing: 12) {
                    ProgressRing(fraction: work.fraction, tint: work.hasFailures ? .red : .accentColor)
                        .frame(width: 26, height: 26)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(work.title).font(.subheadline.weight(.semibold))
                        if placement != .inline {
                            Text(work.subtitle).font(.caption.monospacedDigit())
                                .foregroundStyle(work.hasFailures ? Color.red : Color.secondary)
                                .contentTransition(work.isStopping ? .identity : .numericText())
                                .appMotion(work.subtitle)
                        }
                    }
                    .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(work.work == nil ? work.title : "진행 중인 작업 열기")
            .accessibilityValue("\(work.title), \(work.subtitle)")
            .accessibilityIdentifier("backgroundWorkDetails")
            Button("중단", systemImage: "stop.fill", action: work.cancel)
                .labelStyle(.iconOnly)
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .disabled(work.isStopping)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .padding(.leading, 14).padding(.trailing, 4)
    }
}

struct ProgressRing: View {
    let fraction: Double
    var tint: Color = .accentColor
    var body: some View {
        ZStack {
            Circle().stroke(tint.opacity(0.18), lineWidth: 3)
            Circle().trim(from: 0, to: max(0.02, min(1, fraction)))
                .stroke(tint, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .padding(1.5)
        .appMotion(fraction)
        .accessibilityHidden(true)
    }
}
