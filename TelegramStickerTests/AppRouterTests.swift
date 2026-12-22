import Foundation
import Testing
@testable import TelegramSticker

/// Models without a client: links are kept, and nothing is looked up.
@MainActor
struct AppRouterTests {
    private func open(_ text: String, with router: AppRouter) async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".stickerlinks")
        defer { try? FileManager.default.removeItem(at: file) }
        try Data(text.utf8).write(to: file)
        await router.openLinkFile(file)
    }

    @Test func aLinkFileAddsToTheOpenForm() async throws {
        let router = AppRouter(), form = ImportModel(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        form.add(names: ["first_pack"])
        form.show(ImportNotice(text: "이전 오류", isError: true))
        router.sheet = .importing(form)
        try await open("https://t.me/addstickers/second_pack", with: router)
        #expect(router.sheet?.id == form.id && form.items.map(\.name) == ["first_pack", "second_pack"])
        #expect(form.notice == nil)
        router.addPacks()
        #expect(router.sheet?.id == form.id && form.items.count == 2)
    }

    /// An alert rather than the form's own message, which is out of sight while one of its packs is open.
    @Test func anUnreadableLinkFileIsReportedAndKeepsTheOpenForm() async throws {
        let router = AppRouter()
        try await open("hello", with: router)
        #expect(router.problem != nil && router.sheet == nil)
        router.problem = nil
        let form = ImportModel(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        form.add(names: ["first_pack"])
        router.sheet = .importing(form)
        try await open("hello", with: router)
        #expect(router.problem != nil && router.sheet?.id == form.id && form.items.count == 1)
    }
}
