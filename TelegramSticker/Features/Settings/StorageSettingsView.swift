import SwiftUI

struct StorageSettingsView: View {
    @Environment(AppRouter.self) private var router
    let usage: StorageUsage
    @State private var working = false
    @State private var message: String?
    @State private var confirmsDeletion = false
    private var activity: LibraryActivity { .shared }

    var body: some View {
        Section {
            size("설치한 팩", usage.installed)
            size("캐시", usage.disposable)
            Button("용량 최적화") { router.optimize(OptimizationRequest()) }
                .disabled((activity.isBusy && !(activity.session is OptimizationSession)) || usage.installed == 0)
                .accessibilityIdentifier("optimizeStorage")
            Button("캐시 비우기") { clearCache() }
                .disabled(activity.isBusy || usage.disposable == 0)
                .accessibilityIdentifier("clearCache")
            Button("설치한 팩 모두 삭제", role: .destructive) { confirmsDeletion = true }
                .disabled(activity.isBusy || usage.installed == 0)
                .accessibilityIdentifier("deleteInstalledData")
                .alert("설치한 스티커 팩을 모두 삭제할까요?", isPresented: $confirmsDeletion) {
                    Button("모두 삭제", role: .destructive) { deleteInstalledData() }
                    Button("취소", role: .cancel) {}
                } message: { Text("앱과 키보드에서 모든 팩이 사라져요. 앱 설정은 그대로 남아요.") }
        } header: { Text("저장 공간") } footer: {
            if let message { Text(message) }
        }
    }

    private func size(_ title: String, _ bytes: Int64) -> some View {
        LabeledContent(title) {
            Text(bytes, format: .byteCount(style: .file)).monospacedDigit()
                .contentTransition(.numericText(value: Double(bytes))).appMotion(bytes)
        }
    }

    private func clearCache() {
        run("캐시를 비웠어요.") { writer in
            try await ImportJobCache.shared.clear(root: ImportJobCache.defaultRoot, writer: writer)
        }
    }

    private func deleteInstalledData() {
        run("설치한 팩을 모두 삭제했어요.") { writer in
            try await ImportJobCache.shared.deleteInstalledData(root: ImportJobCache.defaultRoot, writer: writer)
            activity.optimizationSuggestion = nil
        }
    }

    private func run(_ success: String, _ work: @escaping (LibraryWriter) async throws -> Void) {
        guard let lease = activity.begin(.maintaining) else { return }
        OptimizationCenter.shared.forget()
        message = nil
        Task {
            defer { lease.end() }
            do {
                guard let writer = LibraryWriter.shared else { throw LibraryError.unavailable }
                try await work(writer)
                message = success
            } catch { message = error.localizedDescription }
            activity.libraryChanged()
        }
    }
}
