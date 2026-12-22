import SwiftUI

struct OptimizationView: View {
    let session: OptimizationSession
    @Environment(\.dismiss) private var dismiss
    @Environment(AppRouter.self) private var router
    private var activity: LibraryActivity { .shared }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 24) {
                    status
                    Text("스티커를 최대 256px, 초당 15프레임으로 줄여요. 이미 작은 파일은 그대로 둬요.")
                        .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                .padding(24).padding(.top, 16)
                .frame(maxWidth: 480).frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
            .safeAreaBar(edge: .bottom) {
                actions.padding(.horizontal, 20).padding(.vertical, 12).frame(maxWidth: 480)
            }
            .navigationTitle("용량 최적화").navigationBarTitleDisplayMode(.inline)
            .toolbar { SheetCloseButton(accessibilityID: "closeOptimization") { dismiss() } }
        }
        .presentationDetents([.medium, .large])
        .appSheetBackground()
        .workNotificationScreen("optimization:" + session.id.uuidString)
    }

    @ViewBuilder private var status: some View {
        switch session.state {
        case .running:
            VStack(spacing: 16) {
                ProgressRing(fraction: session.fraction).frame(width: 96, height: 96)
                    .overlay {
                        Text(session.fraction, format: .percent.precision(.fractionLength(0)))
                            .font(.title3.bold().monospacedDigit()).contentTransition(.numericText()).appMotion(session.completed)
                    }
                VStack(spacing: 4) {
                    Text("스티커를 줄이는 중").font(.title3.bold())
                    Text(session.isStopping ? "중단하는 중" : session.total > 0 ? session.summary : "준비하는 중").font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
        case .finished(let result):
            VStack(spacing: 8) {
                Image(systemName: result.isTotalFailure ? "exclamationmark.circle.fill" : "checkmark.circle.fill").font(.system(size: 56))
                    .foregroundStyle(result.isTotalFailure ? .orange : .green).accessibilityHidden(true)
                Text(session.summary).font(.title2.bold()).multilineTextAlignment(.center).accessibilityIdentifier("optimizationResult")
                if result.optimizedPacks > 0 { Text("팩 \(result.optimizedPacks)개에 적용했어요.").foregroundStyle(.secondary) }
                ForEach(result.failures, id: \.self) { Text($0).font(.footnote).foregroundStyle(.red) }
            }
        case .failed(let reason):
            VStack(spacing: 8) {
                Image(systemName: "exclamationmark.circle.fill").font(.system(size: 56)).foregroundStyle(.orange).accessibilityHidden(true)
                Text(reason).font(.headline).multilineTextAlignment(.center).accessibilityIdentifier("optimizationFailure")
            }
        }
    }

    @ViewBuilder private var actions: some View {
        switch session.state {
        case .running:
            Button { session.cancel() } label: { Text("중단").frame(maxWidth: .infinity) }
                .appButton().controlSize(.large).disabled(session.isStopping)
        case .finished:
            VStack(spacing: 10) {
                restoreButton
                Button { dismiss() } label: { Text("완료").frame(maxWidth: .infinity) }.appButton(.primary).controlSize(.large)
            }
        case .failed:
            VStack(spacing: 10) {
                restoreButton
                Button { session.start() } label: { Text("다시 시도").frame(maxWidth: .infinity) }
                    .appButton(.primary).controlSize(.large).disabled(activity.isBusy)
            }
        }
    }

    /// Also after a stop or a second run: packs reduced earlier can still go back.
    @ViewBuilder private var restoreButton: some View {
        if !session.packs.isEmpty {
            Button { router.restoreOriginals(session.packs) } label: { Text("원본으로 되돌리기").frame(maxWidth: .infinity) }
                .appButton().controlSize(.large).disabled(activity.isBusy)
        }
    }
}
