import Foundation
import Testing
@testable import TelegramSticker

@MainActor
struct WorkNotificationsTests {
    private let front = NSObject(), back = NSObject(), closed = NSObject()
    private var open: Set<ObjectIdentifier> { [ObjectIdentifier(front), ObjectIdentifier(back)] }

    private func answers(_ window: NSObject, target: NSObject?) -> Bool {
        WorkNotifications.Opened(destination: .updates, window: target.map(ObjectIdentifier.init)).isMeant(for: ObjectIdentifier(window), among: open)
    }

    @Test func onlyTheWindowInFrontAnswers() {
        #expect(answers(front, target: front))
        #expect(!answers(back, target: front))
    }

    @Test func anyWindowAnswersWithoutATarget() {
        #expect(answers(back, target: nil))
        #expect(answers(back, target: closed))
    }
}
