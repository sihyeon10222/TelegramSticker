#if !targetEnvironment(macCatalyst)
import SwiftUI

/// What the keyboard last reported. iOS gives an app no way to ask about Full Access directly.
struct KeyboardSettingsSection: View {
    @Environment(\.scenePhase) private var scenePhase
    private var access: KeyboardAccessMonitor { .shared }

    var body: some View {
        Section {
            HStack(spacing: 14) {
                Image(systemName: symbol.name).font(.title2).foregroundStyle(symbol.color)
                    .contentTransition(.symbolEffect(.replace))
                    .frame(minWidth: 30)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline)
                    Text(detail).font(.subheadline).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .contentTransition(.identity)
            }
            .padding(.vertical, 4)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("keyboardStatus")
            .appMotion(access.status)
            NavigationLink("키보드 설정 방법") {
                ScrollView {
                    KeyboardSetupGuide().padding(20).frame(maxWidth: 560, alignment: .leading).frame(maxWidth: .infinity)
                }
                .navigationTitle("키보드 설정")
                .navigationBarTitleDisplayMode(.inline)
            }
            .accessibilityIdentifier("keyboardSetup")
        } header: { Text("키보드") } footer: {
            if access.status != .unknown { Text("설정에서 바꾼 내용은 스티커 키보드를 다시 열면 여기에 반영돼요.") }
        }
        .onChange(of: scenePhase, initial: true) { _, phase in if phase == .active { access.refresh() } }
    }

    private var symbol: (name: String, color: Color) {
        switch access.status {
        case .allowed: ("checkmark.circle.fill", .green)
        case .denied: ("exclamationmark.triangle.fill", .orange)
        case .unknown: ("keyboard", .accentColor)
        }
    }
    private var title: String {
        switch access.status {
        case .allowed: "키보드를 쓸 준비가 됐어요"
        case .denied: "전체 접근이 꺼져 있어요"
        case .unknown: "스티커 키보드를 추가해 보세요"
        }
    }
    private var detail: String {
        switch access.status {
        case .allowed: "채팅에서 지구본을 길게 눌러 StickerBridge를 선택하세요."
        case .denied: "켜야 키보드에서 스티커를 복사할 수 있어요."
        case .unknown: "채팅 중에 앱을 오가지 않고 스티커를 꺼낼 수 있어요."
        }
    }
}
#endif
