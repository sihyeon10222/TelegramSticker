import SwiftUI

struct ImportView: View {
    let model: ImportModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if model.isSinglePack, let item = model.items.first { ImportPackView(model: model, item: item) }
                else { ImportListView(model: model) }
            }
            .safeAreaBar(edge: .bottom) { ImportActionBar(model: model) { dismiss() } }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { SheetCloseButton(accessibilityID: "closeImport") { dismiss() } }
        }
        .appSheetBackground()
        .workNotificationScreen("imports")
    }
}

/// The one button that moves an import forward, and its progress while it runs.
private struct ImportActionBar: View {
    let model: ImportModel
    let close: () -> Void
    @Environment(AppRouter.self) private var router
    private var activity: LibraryActivity { .shared }

    var body: some View {
        VStack(spacing: 10) {
            if let notice = model.notice {
                Text(notice.text).font(.subheadline).multilineTextAlignment(.center)
                    .foregroundStyle(notice.isError ? Color.red : Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("importMessage")
            }
            switch model.stage {
            case .running: progress
            case .finished: finished
            case .editing: start(title: startTitle)
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 12)
        .frame(maxWidth: 560).frame(maxWidth: .infinity)
        .appMotion(model.stage)
        .appMotion(model.notice)
    }

    private var progress: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                ProgressView(value: model.fraction).appMotion(model.fraction)
                Text(model.summary).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                    .contentTransition(.numericText()).appMotion(model.summary)
                Text(BackgroundWork.shared.notice ?? "화면을 닫거나 앱을 나가도 계속 받아요.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Button("중단") { model.cancel() }.appButton().fixedSize().accessibilityIdentifier("cancelImport")
        }
    }

    @ViewBuilder private var finished: some View {
        if model.pending.isEmpty {
            if model.mode != .restore, let suggestion = activity.optimizationSuggestion, !activity.isBusy {
                Button { activity.optimizationSuggestion = nil; router.optimize(suggestion) } label: {
                    Text("받은 스티커 용량 줄이기").frame(maxWidth: .infinity)
                }
                .appButton().controlSize(.large)
            }
            Button(action: close) { Text("완료").frame(maxWidth: .infinity) }
                .appButton(.primary).controlSize(.large)
                .accessibilityIdentifier("finishImport")
        } else { start(title: hasPartialPack ? "남은 스티커 다시 받기" : "다시 시도") }
    }

    private func start(title: String) -> some View {
        Button {
            // A preview that failed to load is looked up again, not installed unseen.
            if let failedPreview { Task { await model.lookUp(failedPreview) } } else { model.start() }
        } label: { Text(title).frame(maxWidth: .infinity) }
            .appButton(.primary).controlSize(.large)
            .disabled(!canStart)
            .accessibilityIdentifier("installPacks")
    }

    private var hasPartialPack: Bool { model.pending.contains { if case .partial = $0.phase { true } else { $0.phase == .stopped } } }
    private var failedPreview: String? {
        guard model.isSinglePack, model.stage == .editing, let item = model.pending.first, item.pack == nil, item.phase.isFailure else { return nil }
        return item.name
    }

    private var canStart: Bool {
        model.client != nil && !activity.isBusy && !model.pending.isEmpty && !model.pending.contains { $0.phase == .lookingUp }
    }

    private var startTitle: String {
        if activity.isBusy { return "다른 작업이 끝나면 시작할 수 있어요" }
        let failed = model.pending.filter { if case .failed = $0.phase { true } else { false } }.count
        let count = model.pending.count - failed
        switch model.mode {
        case .install:
            if failed > 0, count == 0 { return "다시 시도" }
            if count == 0, !model.items.isEmpty { return model.items.contains { $0.phase.isUnavailable } ? "설치할 수 없어요" : "이미 설치했어요" }
            if model.pending.count == 1, case .partial = model.pending[0].phase { return "나머지 받기" }
            return count > 1 ? "\(count)개 팩 받기" : "받기"
        case .update: return "업데이트"
        case .restore: return "원본 다시 받기"
        }
    }
}
