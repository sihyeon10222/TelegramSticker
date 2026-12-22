#if targetEnvironment(macCatalyst)
import SwiftUI

/// The popup, its shortcut and the menu bar icon. The status menu changes the same values.
struct MacDesktopSettings: View {
    private var desktop: MacDesktopCoordinator { .shared }

    var body: some View {
        if let settings = desktop.desktopSettings {
            Section {
                Toggle("로그인 시 실행", isOn: Binding(get: { settings.opensAtLogin }, set: { desktop.setLogin($0) }))
                Toggle("메뉴 막대 아이콘 표시", isOn: Binding(get: { settings.showsMenuIcon }, set: { desktop.setMenu($0) }))
                LabeledContent("스티커 팝업 단축키") {
                    Button(settings.shortcut) { desktop.recordShortcut() }
                        .accessibilityLabel("스티커 팝업 단축키 변경, 현재 \(settings.shortcut)")
                }
                Button("스티커 팝업 열기") { desktop.togglePicker() }
                if let problem = settings.problem { Text(problem).foregroundStyle(.orange) }
            } header: { Text("맥 백그라운드") } footer: {
                Text("Dock에 표시하지 않고 기다려요. 단축키를 누르거나 Finder에서 앱을 열어 쓸 수 있어요.")
            }
        } else {
            Section("맥 백그라운드") {
                Text("팝업과 메뉴 막대 기능을 불러오지 못했어요. 앱을 다시 설치해 주세요.").foregroundStyle(.orange)
            }
        }
    }
}
#endif
