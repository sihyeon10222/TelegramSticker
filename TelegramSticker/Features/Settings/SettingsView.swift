import SwiftUI

struct SettingsView: View {
    @State private var usage = StorageUsage()
    private var activity: LibraryActivity { .shared }

    var body: some View {
        NavigationStack {
            Form {
                #if targetEnvironment(macCatalyst)
                MacDesktopSettings()
                #else
                KeyboardSettingsSection()
                #endif
                // Only builds signed for CloudKit can sync; a permanently disabled switch explains nothing.
                if LibraryChangeJournal.cloudKitConfigured { SyncSettingsView() }
                StorageSettingsView(usage: usage)
                Section("앱 정보") {
                    LabeledContent("앱 버전", value: info("CFBundleShortVersionString"))
                        .accessibilityIdentifier("settingsAppVersion")
                    LabeledContent("빌드 번호", value: info("CFBundleVersion"))
                        .accessibilityIdentifier("settingsAppBuild")
                    NavigationLink("다운로드 기록") { DownloadLogsView() }
                    NavigationLink("오픈소스 라이선스") { LicensesView() }
                }
                Section { AppResetButton() }
            }
            .navigationTitle("설정")
            // Measuring walks every installed file. Repeat it only while work changes the sizes.
            .task(id: "\(activity.libraryChangeID)-\(activity.isBusy)") {
                repeat {
                    if let measured = await StorageUsage.measure(jobs: ImportJobCache.defaultRoot), !Task.isCancelled { usage = measured }
                    do { try await Task.sleep(for: .seconds(5)) } catch { return }
                } while activity.isBusy
            }
        }
    }

    private func info(_ key: String) -> String {
        Bundle.main.object(forInfoDictionaryKey: key) as? String ?? "—"
    }
}
