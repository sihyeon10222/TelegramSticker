#if !targetEnvironment(macCatalyst)
import SwiftUI

/// The three steps that make the sticker keyboard usable, shared by onboarding and Settings.
struct KeyboardSetupGuide: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            step(1, "키보드 추가하기", detail: "일반 → 키보드 → 키보드 → 새로운 키보드 추가에서 StickerBridge를 선택하세요.") {
                OpenSettingsButton(destination: .keyboards)
            }
            step(2, "전체 접근 허용하기", detail: "키보드 → 전체 접근 허용을 켜세요. 스티커를 복사할 때만 쓰고, 입력한 내용은 읽지 않아요.") {
                OpenSettingsButton(destination: .app)
            }
            step(3, "채팅에서 꺼내기", detail: "지구본을 길게 눌러 StickerBridge를 선택하세요.") { EmptyView() }
        }
    }

    private func step(_ number: Int, _ title: String, detail: String,
                      @ViewBuilder action: () -> some View) -> some View {
        NumberedStep(number: number, title: title, detail: detail) { action() }
    }
}

/// Settings opens at different depths depending on what the system allows a normal app to request.
struct OpenSettingsButton: View {
    enum Destination { case keyboards, app }
    let destination: Destination
    @State private var failedToOpen = false

    var body: some View {
        Button("설정 열기") {
            // Apps may only link to their own page. "App-prefs:" is unofficial: it opens the top of
            // Settings today and may stop working with any iOS version.
            let address = destination == .keyboards ? "App-prefs:" : UIApplication.openSettingsURLString
            Task {
                guard let url = URL(string: address), await UIApplication.shared.open(url) else { failedToOpen = true; return }
            }
        }
        .appButton().controlSize(.small)
        .accessibilityLabel(destination == .keyboards ? "키보드를 추가할 설정 열기" : "전체 접근을 허용할 설정 열기")
        .alert("설정 앱을 직접 열어 주세요", isPresented: $failedToOpen) {
            Button("확인", role: .cancel) {}
        } message: {
            Text(destination == .keyboards
                ? "설정 → 일반 → 키보드 → 키보드 → 새로운 키보드 추가에서 StickerBridge를 선택하세요."
                : "설정 → 앱 → StickerBridge → 키보드에서 전체 접근 허용을 켜 주세요.")
        }
    }
}
#endif
