import Foundation
import Security

nonisolated struct WorkerConfiguration: Sendable {
    /// The app's own service. It needs no key: WorkerClient gets a short-lived session token by itself.
    static let production = try! WorkerConfiguration(address: "https://stickerbridge.stickerbridge-worker.workers.dev", accessKey: "")

    let origin: URL
    let accessKey: String

    init(address: String, accessKey: String) throws {
        guard let c = URLComponents(string: address.trimmingCharacters(in: .whitespacesAndNewlines)),
              c.scheme == "https", let host = c.host, !host.isEmpty, c.user == nil, c.password == nil,
              c.port == nil, c.query == nil, c.fragment == nil, ["", "/"].contains(c.path),
              let url = c.url, (accessKey.isEmpty || (24...256).contains(accessKey.utf8.count)),
              accessKey.utf8.allSatisfy({ $0 >= 33 && $0 <= 126 }), !accessKey.contains(":") else {
            throw StickerImportError.invalidConfiguration
        }
        origin = url
        self.accessKey = accessKey
    }

    /// Earlier versions kept a personal server address and key in the Keychain.
    static func forgetSavedServer() {
        SecItemDelete([kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "com.sihyeon.TelegramSticker.import",
                       kSecAttrAccount as String: "worker"] as CFDictionary)
    }
}
