#if !targetEnvironment(macCatalyst)
import SwiftUI

/// Replaces the alerts that used to interrupt copying and installing: neither needs the keyboard.
struct KeyboardTip: View {
    @AppStorage("library.keyboardTip.dismissed") private var dismissed = false
    @State private var showsGuide = false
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
                    }
                } action: {
                    Button("설정") { showsGuide = true }.appButton().controlSize(.small)
                }
                .padding(.vertical, 4)
                .swipeActions { Button("숨기기") { dismissed = true } }
                .contextMenu { Button("이 안내 숨기기", systemImage: "eye.slash") { dismissed = true } }
            }
            .sheet(isPresented: $showsGuide) {
                NavigationStack {
                    ScrollView { KeyboardSetupGuide().padding(24).frame(maxWidth: 520, alignment: .leading).frame(maxWidth: .infinity) }
                        .navigationTitle("키보드 설정").navigationBarTitleDisplayMode(.inline)
                        .toolbar { SheetCloseButton { showsGuide = false } }
                }
                .presentationDetents([.medium, .large])
            }
        }
    }
}
#endif
