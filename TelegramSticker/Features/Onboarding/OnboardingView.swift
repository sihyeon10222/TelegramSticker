import SwiftUI

struct OnboardingView: View {
    let finish: () -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 32) {
                    VStack(spacing: 16) {
                        Image("BrandSticker").resizable().scaledToFit()
                            .frame(width: 112, height: 112)
                            .shadow(color: .black.opacity(0.18), radius: 10, y: 5)
                            .accessibilityHidden(true)
                        Text("텔레그램 스티커를\n어느 채팅에서나")
                            .font(.largeTitle.bold()).multilineTextAlignment(.center)
                            .accessibilityAddTraits(.isHeader)
                    }
                    .frame(maxWidth: .infinity)
                    VStack(alignment: .leading, spacing: 20) {
                        NumberedStep(number: 1, title: "스티커 팩 받기", detail: "갤러리에서 고르거나 텔레그램 팩 링크를 붙여넣으세요.")
                        #if targetEnvironment(macCatalyst)
                        NumberedStep(number: 2, title: "눌러서 복사", detail: "메뉴 막대 아이콘이나 \(shortcut)로 팝업을 열고 스티커를 클릭하세요.")
                        NumberedStep(number: 3, title: "채팅에 붙여넣기", detail: "보낼 채팅창에서 ⌘V를 누르세요.")
                        #else
                        NumberedStep(number: 2, title: "눌러서 복사", detail: "보내고 싶은 스티커를 누르면 바로 복사돼요.")
                        NumberedStep(number: 3, title: "채팅에 붙여넣기", detail: "입력칸을 길게 누르고 ‘붙여넣기’를 선택하세요. 이미지 붙여넣기를 지원하는 앱이면 돼요.")
                        #endif
                    }
                    #if targetEnvironment(macCatalyst)
                    Text("로그인할 때 자동으로 실행되고 메뉴 막대에 표시돼요. 설정에서 바꿀 수 있어요.")
                        .font(.footnote).foregroundStyle(.secondary)
                    #else
                    NavigationLink { keyboardGuide } label: {
                        HStack(spacing: 14) {
                            Image(systemName: "keyboard").font(.title2).foregroundStyle(.tint).frame(width: 32)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("스티커 키보드도 켜 보세요").font(.headline)
                                Text("채팅 중에 앱을 오가지 않아도 돼요.").font(.subheadline).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                        }
                        .padding(16)
                        .background(Color(uiColor: .secondarySystemGroupedBackground), in: .rect(cornerRadius: 20))
                        .contentShape(.rect(cornerRadius: 20))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("onboardingKeyboard")
                    #endif
                }
                .padding(24)
                .frame(maxWidth: 520).frame(maxWidth: .infinity)
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .safeAreaBar(edge: .bottom) { startButton }
        }
        .interactiveDismissDisabled()
    }

    private var startButton: some View {
        Button(action: finish) { Text("시작하기").frame(maxWidth: .infinity) }
            .appButton(.primary).controlSize(.large)
            .accessibilityIdentifier("finishOnboarding")
            .padding(.horizontal, 24).padding(.vertical, 12)
            .frame(maxWidth: 520)
    }

    #if targetEnvironment(macCatalyst)
    private var shortcut: String { MacDesktopCoordinator.shared.settings["shortcut"] as? String ?? "⌥⇧S" }
    #else
    private var keyboardGuide: some View {
        ScrollView {
            KeyboardSetupGuide().padding(24).frame(maxWidth: 520, alignment: .leading).frame(maxWidth: .infinity)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("키보드 설정").navigationBarTitleDisplayMode(.inline)
    }
    #endif
}
