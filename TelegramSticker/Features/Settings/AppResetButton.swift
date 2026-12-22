import SwiftUI

struct AppResetButton: View {
    @State private var confirm = false
    @State private var finalConfirm = false
    @State private var resetting = false
    @State private var error: String?
    var body: some View {
        Button("앱 초기화", role: .destructive) { confirm = true }
            .disabled(resetting || LibraryActivity.shared.isBusy)
            .alert("앱을 처음 상태로 되돌릴까요?", isPresented: $confirm) {
                Button("계속", role: .destructive) { finalConfirm = true }
                Button("취소", role: .cancel) {}
            } message: { Text("이 기기의 팩, 다운로드 기록, 캐시와 앱 설정을 모두 지워요.") }
            .alert("모든 앱 데이터를 삭제할까요?", isPresented: $finalConfirm) {
                Button("모두 삭제하고 초기화", role: .destructive) { reset() }
                Button("취소", role: .cancel) {}
            } message: { Text("되돌릴 수 없어요. 키보드와 알림 권한은 iOS 설정에 그대로 남아요.") }
            .alert("초기화 확인 필요", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("확인", role: .cancel) {}
            } message: { Text(error ?? "") }
        if resetting { ProgressView("초기화 중") }
    }
    private func reset() {
        // Holding the library blocks every other entry point until deletion completes.
        guard let lease = LibraryActivity.shared.begin(.maintaining) else { return }
        resetting = true
        Task {
            defer { resetting = false; lease.end() }
            do {
                await LibrarySyncService.shared.stopForReset()
                try await PackUpdateService.shared.reset()
                WorkNotifications.shared.opened = nil
                SyncDownloadCoordinator.shared.reconcile()
                guard let writer = LibraryWriter.shared else { throw LibraryError.unavailable }
                OptimizationCenter.shared.forget(); LibraryActivity.shared.optimizationSuggestion = nil
                try await ImportJobCache.shared.reset(root: ImportJobCache.defaultRoot, writer: writer)
                WorkerConfiguration.forgetSavedServer()
                await WorkerClient.resetServiceSession()
                GalleryCatalogStore.shared.reset()
                DownloadDiagnostics.shared.clear()
                if let bundle = Bundle.main.bundleIdentifier { UserDefaults.standard.removePersistentDomain(forName: bundle) }
                let group = UserDefaults(suiteName: LibraryReader.appGroup)
                group?.removePersistentDomain(forName: LibraryReader.appGroup)
                group?.set(UUID().uuidString, forKey: "appResetEpoch")
                #if targetEnvironment(macCatalyst)
                MacDesktopCoordinator.shared.resetPreferences()
                #endif
                LibraryActivity.shared.libraryChanged()
                UserDefaults.standard.set(false, forKey: LibraryChangeJournal.enabledKey)
                UserDefaults.standard.set(false, forKey: "hasCompletedOnboarding")
            } catch { self.error = error.localizedDescription; LibraryActivity.shared.libraryChanged() }
        }
    }
}
