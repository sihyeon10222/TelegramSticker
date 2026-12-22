import XCTest

/// These tests install, optimize and delete packs in the app's real library, so they only run in the Simulator.
@MainActor
class UITestCase: XCTestCase {
    enum Fixture: String {
        /// Installs packs A (60 still stickers) and B (45 animated ones).
        case packs = "--keyboard-ui-fixture"
        /// One sticker of ui_partial_fixture arrives damaged.
        case partialImport = "--partial-import-ui-fixture"
    }

    let packA = "keyboard-ui-a", packB = "keyboard-ui-b"
    private(set) lazy var app = XCUIApplication()

    override func setUp() async throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("Changes installed packs, recent stickers and pack order. Run it in the Simulator.")
        #else
        continueAfterFailure = false
        // The first import or optimization asks for notification permission.
        addUIInterruptionMonitor(withDescription: "Notification permission") { alert in
            let decline = alert.buttons.matching(NSPredicate(format: "label IN %@", ["허용 안 함", "Don’t Allow", "Don't Allow"])).firstMatch
            guard decline.exists else { return false }
            decline.tap()
            return true
        }
        #endif
    }

    // MARK: Launching

    /// Starts in the library. The import fixture keeps every request on the device.
    func launch(_ fixtures: Fixture...) {
        XCUIDevice.shared.orientation = .portrait
        app.launchArguments = ["-hasCompletedOnboarding", "YES", "--import-ui-fixture"] + fixtures.map(\.rawValue)
        app.launch()
        XCTAssertTrue(app.buttons["addPack"].waitForExistence(timeout: 20))
    }

    func launchWithPacks() {
        addTeardownBlock { @MainActor in self.deletePacks([self.packA, self.packB]) }
        launch(.packs)
        find(packRow(packB), swipes: 12)
    }

    /// Also clears what an interrupted run left behind.
    func deletePacksNowAndAfterTest(_ ids: String...) {
        addTeardownBlock { @MainActor in self.deletePacks(ids) }
        deletePacks(ids)
    }

    private func deletePacks(_ ids: [String]) {
        launch()
        let rows = ids.map(packRow).filter { $0.waitForExistence(timeout: 3) }
        guard !rows.isEmpty else { return }
        tap(selectionButton("편집"))
        rows.forEach { $0.tap() }
        tap(app.buttons["deleteSelectedPacks"])
        tap(app.alerts.buttons["삭제"])
        for row in rows { XCTAssertTrue(row.waitForNonExistence(timeout: 20)) }
    }

    // MARK: Elements

    func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    func packRow(_ id: String) -> XCUIElement { element("pack." + id) }

    func installedSticker(_ id: String, in pack: String) -> XCUIElement { element("installedCopy.\(pack).\(id)") }

    /// The list, a pack and the gallery each have one; its label tells them apart.
    func selectionButton(_ label: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "identifier == %@ AND label == %@", "selectionToggle", label)).firstMatch
    }

    // MARK: Actions

    func tap(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: 10), "Missing \(element)", file: file, line: line)
        element.tap()
    }

    /// Lists create rows only near the screen.
    func find(_ element: XCUIElement, swipes: Int = 3, file: StaticString = #filePath, line: UInt = #line) {
        for _ in 0..<swipes where !element.waitForExistence(timeout: 5) { app.swipeUp() }
        XCTAssertTrue(element.exists, "Missing \(element)", file: file, line: line)
    }

    func waitUntil(timeout: TimeInterval = 5, _ condition: @escaping @MainActor () -> Bool) -> Bool {
        let predicate = NSPredicate { _, _ in MainActor.assumeIsolated(condition) }
        return XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: predicate, object: nil)], timeout: timeout) == .completed
    }
}
