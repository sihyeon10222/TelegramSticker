import XCTest

/// Needs a simulator with the StickerBridge keyboard added and its hardware keyboard disconnected.
/// Tests that copy also need Full Access. They are skipped, not failed, without these.
final class KeyboardUITests: UITestCase {
    func testCopiedStickerBecomesRecentAndTheHistoryCanBeCleared() throws {
        try openKeyboard()
        openPack(packA)
        // From the second row, so that its move to the first place shows.
        let copied = sticker(9, in: packA)
        tap(copied)
        XCTAssertTrue(status.waitForExistence(timeout: 5))
        try XCTSkipIf(status.label.contains("전체 접근"), "Allow Full Access for the StickerBridge keyboard first.")
        select("recent")
        XCTAssertTrue(waitUntil { copied.exists && copied.frame.minY < self.grid.frame.minY + 5 })
        choose("최근 사용 내역 비우기")
        XCTAssertTrue(copied.waitForNonExistence(timeout: 5))
        XCTAssertEqual(grid.cells.count, 0)
    }

    func testDraggedPackOrderSurvivesARelaunchAndCanBeReset() throws {
        try openKeyboard()
        let a = packTab(packA), b = packTab(packB)
        choose("앱의 팩 순서로 되돌리기")
        XCTAssertTrue(waitUntil { a.exists && b.exists && a.frame.minX < b.frame.minX })
        a.press(forDuration: 0.6, thenDragTo: b)
        XCTAssertTrue(waitUntil { a.exists && b.exists && b.frame.minX < a.frame.minX })
        launch()
        try showKeyboard()
        XCTAssertTrue(waitUntil { a.exists && b.exists && b.frame.minX < a.frame.minX })
        choose("앱의 팩 순서로 되돌리기")
        XCTAssertTrue(waitUntil { a.exists && b.exists && a.frame.minX < b.frame.minX })
    }

    func testReturningFromTheSystemKeyboardKeepsSelectionAndLayout() throws {
        try skipOnPad()
        try openKeyboard()
        openPack(packA)
        for round in 0..<3 {
            if round > 0 {
                globe.tap()
                XCTAssertTrue(manage.waitForNonExistence(timeout: 5))
                try switchToStickerKeyboard()
            }
            expectSelected(packA)
            XCTAssertTrue(grid.waitForExistence(timeout: 5))
            // iOS already leaves space above the keyboard in portrait, so it adds none itself.
            let surface = app.otherElements["keyboardSurface"].firstMatch
            XCTAssertEqual(app.scrollViews["keyboardPackStrip"].frame.minY, surface.frame.minY, accuracy: 1)
            XCTAssertEqual(grid.frame.maxY, surface.frame.maxY, accuracy: 1)
        }
    }

    func testSlantedDragsScrollWithoutCopyingOrChangingPacks() throws {
        try openKeyboard()
        for pack in [packA, packB] {
            openPack(pack)
            let marker = sticker(15, in: pack)
            for sideways in [-40.0, 40] {
                let start = marker.frame.minY
                drag(by: CGVector(dx: sideways, dy: -100))
                let scrolled = marker.frame.minY
                XCTAssertLessThan(scrolled, start - 20)
                drag(by: CGVector(dx: -sideways, dy: 100))
                XCTAssertGreaterThan(marker.frame.minY, scrolled + 20)
            }
            XCTAssertTrue(packTab(pack).isSelected)
            XCTAssertFalse(status.exists)
        }
    }

    func testHorizontalSwipesOpenNeighbouringPacksOnly() throws {
        try openKeyboard()
        choose("앱의 팩 순서로 되돌리기")
        // Its message must not be mistaken for a copy.
        XCTAssertTrue(status.waitForNonExistence(timeout: 10))
        openPack(packA)
        drag(by: CGVector(dx: -220, dy: 0))
        expectSelected(packB)
        drag(by: CGVector(dx: 220, dy: 0))
        expectSelected(packA)
        select("all")
        // Nothing comes before the first list, and a short drag settles back.
        drag(by: CGVector(dx: 220, dy: 0))
        expectSelected("all")
        drag(by: CGVector(dx: -50, dy: 0))
        expectSelected("all")
        drag(by: CGVector(dx: -220, dy: 0))
        expectSelected("recent")
        XCTAssertFalse(status.exists)
    }

    func testTransparentStickerCornerTakesTaps() throws {
        try openKeyboard()
        openPack(packA)
        let corner = sticker(15, in: packA)
        XCTAssertTrue(corner.waitForExistence(timeout: 5))
        corner.coordinate(withNormalizedOffset: CGVector(dx: 0.06, dy: 0.06)).tap()
        // Shown for a copy and for missing Full Access alike.
        XCTAssertTrue(status.waitForExistence(timeout: 5))
    }

    func testPortraitGridShowsFourFullRowsOfSeven() throws {
        try skipOnPad()
        try openKeyboard()
        openPack(packA)
        let first = sticker(1, in: packA), eighth = sticker(8, in: packA), last = sticker(28, in: packA)
        XCTAssertEqual(sticker(7, in: packA).frame.minY, first.frame.minY, accuracy: 1)
        XCTAssertGreaterThanOrEqual(eighth.frame.minY, first.frame.maxY)
        XCTAssertEqual(last.frame.maxY, grid.frame.maxY, accuracy: 2)
        XCTAssertGreaterThanOrEqual(first.frame.height, 44)
    }

    func testLandscapeGridKeepsTouchableStickers() throws {
        try skipOnPad()
        try openKeyboard()
        openPack(packA)
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(waitUntil(timeout: 10) { self.app.frame.width > self.app.frame.height })
        XCTAssertTrue(manage.waitForExistence(timeout: 10))
        let cell = grid.cells.firstMatch
        XCTAssertGreaterThan(grid.frame.height, 80)
        XCTAssertGreaterThanOrEqual(cell.frame.height, 44)
        XCTAssertGreaterThanOrEqual(cell.frame.width, 44)
        XCTAssertLessThan(cell.frame.width, 80)
    }
}

private extension KeyboardUITests {
    var manage: XCUIElement { app.buttons["keyboardManage"] }
    var grid: XCUIElement { app.collectionViews["stickerGrid"] }
    var status: XCUIElement { app.staticTexts["keyboardCopyStatus"] }
    /// The system's key; its label follows the simulator's language.
    var globe: XCUIElement {
        app.buttons.matching(NSPredicate(format: "label IN %@", ["Next keyboard", "다음 키보드"])).firstMatch
    }
    func packTab(_ id: String) -> XCUIElement { app.buttons["packTab." + id] }
    func sticker(_ number: Int, in pack: String) -> XCUIElement { grid.cells["keyboardSticker.\(pack).item-\(number)"] }

    func skipOnPad() throws {
        try XCTSkipIf(UIDevice.current.userInterfaceIdiom == .pad, "iPad uses other columns and spacing.")
    }

    // MARK: Opening

    func openKeyboard() throws {
        launchWithPacks()
        // Later tests type links with the system keyboard.
        addTeardownBlock { @MainActor in if self.manage.exists, self.globe.exists { self.globe.tap() } }
        try showKeyboard()
    }

    /// The pack link is the app's only text field.
    func showKeyboard() throws {
        tap(app.buttons["addPack"])
        tap(app.textFields["packLink"])
        try switchToStickerKeyboard()
    }

    func switchToStickerKeyboard() throws {
        if manage.waitForExistence(timeout: 2) { return }
        // Automation slows the extension's first start so much that iOS may put the system
        // keyboard back. The second attempt finds the process running.
        for _ in 0..<2 {
            try XCTSkipUnless(globe.waitForExistence(timeout: 5), "Add a second keyboard and disconnect the hardware keyboard first.")
            globe.press(forDuration: 0.8)
            let named = NSPredicate(format: "label CONTAINS %@", "StickerBridge")
            let button = app.buttons.matching(named).firstMatch, text = app.staticTexts.matching(named).firstMatch
            let choice = button.waitForExistence(timeout: 3) ? button : text
            try XCTSkipUnless(choice.waitForExistence(timeout: 2), "Add the StickerBridge keyboard in the simulator's Settings first.")
            choice.tap()
            if manage.waitForExistence(timeout: 8) { return }
        }
        XCTFail("The StickerBridge keyboard did not stay on screen.")
    }

    // MARK: Using

    func select(_ list: String) {
        tap(packTab(list))
        expectSelected(list)
    }

    /// Returns once the pack's page has replaced the previous one.
    func openPack(_ pack: String) {
        select(pack)
        let stickers = grid.cells.matching(NSPredicate(format: "identifier BEGINSWITH %@", "keyboardSticker.\(pack)."))
        XCTAssertTrue(stickers.firstMatch.waitForExistence(timeout: 5))
    }

    func expectSelected(_ id: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(packTab(id).wait(for: \.isSelected, toEqual: true, timeout: 5), "\(id) is not selected", file: file, line: line)
    }

    /// Picks an action from the keyboard's menu.
    func choose(_ action: String) {
        tap(manage)
        tap(app.buttons[action])
    }

    /// Drags across the middle of the grid and stops before letting go, so no momentum is left.
    func drag(by distance: CGVector) {
        let center = grid.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        center.withOffset(CGVector(dx: -distance.dx / 2, dy: -distance.dy / 2))
            .press(forDuration: 0.02, thenDragTo: center.withOffset(CGVector(dx: distance.dx / 2, dy: distance.dy / 2)),
                   withVelocity: XCUIGestureVelocity(rawValue: 300), thenHoldForDuration: 0.2)
    }
}
