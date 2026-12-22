#if !targetEnvironment(macCatalyst)
import SwiftUI

/// Replaces the alerts that used to interrupt copying and installing: neither needs the keyboard.
struct KeyboardTip: View {
    @AppStorage("library.keyboardTip.dismissed") private var dismissed = false
    @Environment(AppRouter.self) private var router
    private var access: KeyboardAccessMonitor { .shared }

    var body: some View {
        if !dismissed, access.status != .allowed {
            Section {
                ButtonRow {
                    HStack(spacing: 14) {
                        Image(systemName: "keyboard").font(.title2).foregroundStyle(.tint).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(access.status == .denied ? "키보드의 전체 접근을 켜 주세요" : "스티커 키보드를 켜 보세요").font(.headline)
                            Text("채팅 중에 앱을 오가지 않아도 돼요.").font(.subheadline).foregroundStyle(.secondary)
                        }
                        .contentTransition(.identity)
                    }
                } action: {
                    // Not a sheet of this row: following the guide removes the row and would close the guide with it.
                    Button("설정") { router.sheet = .keyboardSetup }.appButton().controlSize(.small)
                }
                .padding(.vertical, 4)
                .swipeActions { Button("숨기기", action: hide) }
                .contextMenu { Button("이 안내 숨기기", systemImage: "eye.slash", action: hide) }
            }
        }
    }

    private func hide() { AppMotion.perform { dismissed = true } }
}

struct KeyboardSetupSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView { KeyboardSetupGuide().padding(24).frame(maxWidth: 520, alignment: .leading).frame(maxWidth: .infinity) }
                .navigationTitle("키보드 설정").navigationBarTitleDisplayMode(.inline)
                .toolbar { SheetCloseButton { dismiss() } }
        }
        .presentationDetents([.medium, .large])
    }
}
#endif
