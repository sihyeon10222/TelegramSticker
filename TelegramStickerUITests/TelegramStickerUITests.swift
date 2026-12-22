import XCTest

final class TelegramStickerUITests: UITestCase {
    func testOnboardingDoesNotReturnAfterItIsFinished() {
        app.launchArguments = ["-hasCompletedOnboarding", "NO"]
        app.launch()
        let finish = app.buttons["finishOnboarding"]
        tap(finish)
        // The argument hides the stored value during that launch, so only the next one shows it.
        app.launchArguments = []
        app.launch()
        XCTAssertTrue(app.buttons["addPack"].waitForExistence(timeout: 20))
        XCTAssertFalse(finish.waitForExistence(timeout: 2))
    }

    func testTappingAStickerCopiesItWithoutAnError() {
        launchWithPacks()
        packRow(packA).tap()
        tap(installedSticker("item-1", in: packA))
        // Success has no lasting sign on screen; a failure opens an alert.
        XCTAssertFalse(app.alerts.firstMatch.waitForExistence(timeout: 3))
        XCTAssertTrue(selectionButton("선택").exists)
    }

    func testCancellingStickerDeletionKeepsStickersAndSelection() {
        launchWithPacks()
        packRow(packA).tap()
        let stickers = ["item-1", "item-2"].map { installedSticker($0, in: packA) }
        tap(selectionButton("선택"))
        for sticker in stickers {
            tap(sticker)
            XCTAssertTrue(sticker.wait(for: \.isSelected, toEqual: true, timeout: 5))
        }
        tap(app.buttons["deleteSelectedStickers"])
        let alert = app.alerts["스티커 2개를 삭제할까요?"]
        tap(alert.buttons["취소"])
        XCTAssertTrue(alert.waitForNonExistence(timeout: 5))
        XCTAssertTrue(stickers.allSatisfy(\.isSelected))
        tap(selectionButton("완료"))
        XCTAssertTrue(selectionButton("선택").waitForExistence(timeout: 5))
    }

    func testEditingSelectsPacksForTheBottomBar() {
        launchWithPacks()
        tap(selectionButton("편집"))
        let delete = app.buttons["deleteSelectedPacks"]
        XCTAssertTrue(delete.waitForExistence(timeout: 5))
        XCTAssertFalse(delete.isEnabled)
        for pack in [packA, packB] {
            tap(packRow(pack))
            XCTAssertTrue(packRow(pack).wait(for: \.isSelected, toEqual: true, timeout: 5))
        }
        XCTAssertTrue(app.buttons["optimizeSelectedPacks"].isEnabled)
        // The fixture packs have no Telegram link.
        XCTAssertFalse(app.buttons["shareSelectedPacks"].isEnabled)
        delete.tap()
        tap(app.alerts["팩 2개를 삭제할까요?"].buttons["취소"])
        XCTAssertTrue(packRow(packA).isSelected)
        tap(selectionButton("완료"))
        XCTAssertTrue(delete.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 5))
    }

    func testPackAddedFromALinkIsInstalledAndCanBeDeleted() {
        let pack = "telegram-ui_fixture"
        deletePacksNowAndAfterTest(pack)
        addPack(link: "https://t.me/addstickers/ui_fixture")
        app.buttons["installPacks"].tap()
        finishImport()
        find(packRow(pack), swipes: 12)
        packRow(pack).tap()
        XCTAssertTrue(installedSticker(intact, in: pack).waitForExistence(timeout: 10))
        tap(app.buttons["packOptions"])
        tap(app.buttons["팩 삭제"])
        tap(app.alerts["이 팩을 삭제할까요?"].buttons["삭제"])
        // Deleting the open pack returns to the list.
        XCTAssertTrue(app.buttons["addPack"].waitForExistence(timeout: 20))
        XCTAssertTrue(packRow(pack).waitForNonExistence(timeout: 5))
    }

    func testPartialInstallOffersARetryThatCompletesThePack() {
        let pack = "telegram-ui_partial_fixture"
        deletePacksNowAndAfterTest(pack)
        launch(.partialImport)
        addPack(link: "https://t.me/addstickers/ui_partial_fixture")
        app.buttons["installPacks"].tap()
        XCTAssertTrue(app.buttons["남은 스티커 다시 받기"].waitForExistence(timeout: 60))
        app.buttons["closeImport"].tap()

        // The missing sticker downloads correctly from here on.
        launch()
        find(packRow(pack), swipes: 12)
        packRow(pack).tap()
        XCTAssertTrue(installedSticker(intact, in: pack).waitForExistence(timeout: 10))
        XCTAssertFalse(installedSticker(damaged, in: pack).exists)
        let retry = app.buttons["다시 받기"]
        tap(retry)
        finishImport()
        XCTAssertTrue(installedSticker(damaged, in: pack).waitForExistence(timeout: 10))
        XCTAssertFalse(retry.exists)
    }

    func testOptimizingEverythingFromSettingsReachesAResult() {
        launchWithPacks()
        app.tabBars.buttons["설정"].tap()
        let optimize = app.buttons["optimizeStorage"]
        find(optimize)
        // Disabled until the installed size is known.
        XCTAssertTrue(optimize.wait(for: \.isEnabled, toEqual: true, timeout: 20))
        optimize.tap()
        // A frozen app and a failed run both end here.
        let result = app.staticTexts["optimizationResult"]
        XCTAssertTrue(result.waitForExistence(timeout: 180))
        XCTAssertFalse(app.buttons["다시 시도"].exists, result.label)
        tap(app.buttons["완료"])
        XCTAssertTrue(result.waitForNonExistence(timeout: 5))
        app.tabBars.buttons["내 스티커"].tap()
        XCTAssertTrue(app.buttons["addPack"].waitForExistence(timeout: 10))
    }

    /// The gallery is left out: it has no fixture and would contact the service.
    func testMainScreensPassTheAccessibilityAudit() throws {
        launchWithPacks()
        // Report the problems of every screen, not only the first.
        continueAfterFailure = true
        try audit("Library")
        app.buttons["addPack"].tap()
        XCTAssertTrue(app.textFields["packLink"].waitForExistence(timeout: 10))
        try audit("Add packs")
        app.buttons["closeImport"].tap()
        tap(packRow(packA))
        XCTAssertTrue(installedSticker("item-1", in: packA).waitForExistence(timeout: 10))
        try audit("Pack")
        app.tabBars.buttons["설정"].tap()
        XCTAssertTrue(element("keyboardStatus").waitForExistence(timeout: 10))
        try audit("Settings")
    }
}

private extension TelegramStickerUITests {
    /// Sticker IDs of the import fixtures. The second one is damaged in a partial import.
    var intact: String { String(repeating: "a", count: 64) }
    var damaged: String { String(repeating: "b", count: 64) }

    func addPack(link: String) {
        tap(app.buttons["addPack"])
        let field = app.textFields["packLink"]
        tap(field)
        field.typeText(link)
        tap(app.buttons["addPackLink"])
        XCTAssertTrue(app.buttons["installPacks"].wait(for: \.isEnabled, toEqual: true, timeout: 20))
    }

    /// The button appears only when nothing is left to download.
    func finishImport() {
        let finish = app.buttons["finishImport"]
        XCTAssertTrue(finish.waitForExistence(timeout: 60))
        finish.tap()
        XCTAssertTrue(finish.waitForNonExistence(timeout: 5))
    }

    func audit(_ screen: String) throws {
        try XCTContext.runActivity(named: "Audit: " + screen) { _ in
            try app.performAccessibilityAudit(for: [.sufficientElementDescription, .trait, .hitRegion])
        }
    }
}
