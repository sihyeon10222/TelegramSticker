import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct ContentView: View {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @AppStorage("hasCompletedOnboarding") private var hasCompletedOnboarding = false
    @State private var router = AppRouter()
    @State private var onboarding = false
    private var notifications: WorkNotifications { .shared }

    var body: some View {
        TabView(selection: tabSelection) {
            Tab("내 스티커", systemImage: "square.stack", value: AppTab.library) { tab { LibraryView() } }
            Tab("갤러리", systemImage: "sparkles.rectangle.stack", value: AppTab.gallery) { tab { GalleryView() } }
            Tab("설정", systemImage: "gearshape", value: AppTab.settings) { tab { SettingsView() } }
        }
        .tabViewBottomAccessory(isEnabled: BackgroundWork.shared.hasWork) { WorkAccessory() }
        // Keeps the tab bar at the bottom on iPad and Mac. Each tab gets the real size class back.
        .environment(\.horizontalSizeClass, .compact)
        .environment(router)
        .sheet(item: $router.sheet) { sheet in
            switch sheet {
            case .importing(let model): ImportView(model: model).environment(router)
            case .updates(let request): PackUpdatesView(request: request).environment(router)
            case .optimization(let session): OptimizationView(session: session).environment(router)
            }
        }
        .sheet(isPresented: $onboarding) { OnboardingView { hasCompletedOnboarding = true } }
        .alert("문제가 생겼어요", isPresented: Binding(get: { router.problem != nil }, set: { if !$0 { router.problem = nil } }),
               presenting: router.problem) { _ in Button("확인", role: .cancel) {} } message: { Text($0) }
        .fileImporter(isPresented: $router.choosesLinkFile, allowedContentTypes: [.stickerBridgeLinks, .plainText]) { result in
            if case .success(let url) = result { Task { await router.openLinkFile(url) } }
        }
        .onOpenURL { url in Task { await router.openLinkFile(url) } }
        // Every open window follows, including one that did not show the final button.
        .onChange(of: hasCompletedOnboarding, initial: true) { onboarding = !hasCompletedOnboarding }
        .task(id: notifications.opened) { await openNotification() }
        .modifier(LibrarySync())
        #if targetEnvironment(macCatalyst)
        .focusedSceneValue(\.appRouter, router)
        .onReceive(NotificationCenter.default.publisher(for: .macOpenManagement)) { _ in router.tab = .settings }
        .onAppear {
            guard MacDesktopCoordinator.shared.managementPending else { return }
            MacDesktopCoordinator.shared.managementPending = false
            router.tab = .settings
        }
        .task(id: hasCompletedOnboarding) {
            if hasCompletedOnboarding, !LibraryActivity.shared.isBusy { await ImportModel.resumeInterrupted() }
        }
        #endif
    }

    private func tab(@ViewBuilder _ content: () -> some View) -> some View {
        content().environment(\.horizontalSizeClass, horizontalSizeClass)
    }

    private var tabSelection: Binding<AppTab> {
        Binding(get: { router.tab }, set: { tab in
            if tab == .library, router.tab == .library { router.openLibraryHome() } else { router.tab = tab }
        })
    }

    private func openNotification() async {
        guard notifications.opened != nil else { return }
        // Our own sheet can be replaced. Onboarding, an alert or a share sheet has to close first.
        while onboarding || UIApplication.shared.applicationState != .active || (router.sheet == nil && Self.isPresenting) {
            do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
        }
        guard let destination = notifications.opened else { return }
        notifications.opened = nil
        switch destination {
        case .updates:
            router.openLibraryHome()
            router.sheet = .updates(PackUpdatesRequest())
        case .optimization(let id):
            if let session = OptimizationCenter.shared.current, session.id.uuidString == id { router.sheet = .optimization(session) }
            else { router.problem = "지난 최적화 결과를 더는 볼 수 없어요. 팩의 현재 용량은 팩 화면에서 볼 수 있어요." }
        }
    }
}

extension ContentView {
    private static var isPresenting: Bool {
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow?.rootViewController?.presentedViewController }.isEmpty == false
    }
}

/// Runs only in builds signed for CloudKit.
private struct LibrarySync: ViewModifier {
    @Environment(\.scenePhase) private var scenePhase
    func body(content: Content) -> some View {
        if LibraryChangeJournal.cloudKitConfigured {
            content
                .task(id: scenePhase) {
                    guard scenePhase == .active else { return }
                    // Foreground refresh also covers systems where CloudKit pushes are unavailable.
                    while !Task.isCancelled {
                        await LibrarySyncService.shared.synchronize()
                        SyncDownloadCoordinator.shared.reconcile()
                        do { try await Task.sleep(for: .seconds(60)) } catch { return }
                    }
                }
                .task {
                    for await _ in NotificationCenter.default.notifications(named: LibraryChangeJournal.notification).map({ _ in () }) {
                        await LibrarySyncService.shared.synchronize()
                    }
                }
                .onChange(of: LibrarySyncService.shared.changeID) { SyncDownloadCoordinator.shared.reconcile() }
        } else { content }
    }
}

#Preview { ContentView() }
