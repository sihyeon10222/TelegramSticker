import Foundation
import ServiceManagement

@MainActor
final class LoginItem {
    private var error: String?
    private var status: SMAppService.Status { SMAppService.mainApp.status }

    var isEnabled: Bool { status == .enabled || status == .requiresApproval }
    var problems: [String] {
        var messages = [error].compactMap { $0 }
        if status == .requiresApproval {
            messages.append("로그인 실행을 허용하려면 시스템 설정 → 일반 → 로그인 항목에서 StickerBridge를 허용해 주세요.")
        }
        return messages
    }

    func setEnabled(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
            error = nil
        } catch { self.error = "로그인 실행 설정 실패: \(error.localizedDescription)" }
    }
}
