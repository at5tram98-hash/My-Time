import XCTest

final class MyTimeDailyCentersUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-inMemory", "-v4Fixture", "-resetTestPreferences",
                               "-tab", "tasks", "-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP"]
        app.launch()
    }

    func testBelongingsChangesDayAndFiltersCheckedItems() {
        open("持ち物センター")
        let checked = app.segmentedControls.buttons["確認済み"]
        XCTAssertTrue(checked.waitForExistence(timeout: 12))
        checked.tap()
        XCTAssertTrue(app.staticTexts["確認済みの持ち物はありません"].waitForExistence(timeout: 5))
        app.buttons["明日"].tap()
        XCTAssertTrue(app.staticTexts["明日の持ち物"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["確認済みの持ち物はありません"].exists)
        app.navigationBars.buttons["日付を指定"].tap()
        XCTAssertTrue(app.navigationBars["確認する日"].waitForExistence(timeout: 5))
        app.navigationBars.buttons["キャンセル"].tap()
        XCTAssertTrue(app.staticTexts["明日の持ち物"].waitForExistence(timeout: 5))
    }

    func testFiveMinutePlanStartsOneCleaningItem() {
        open("清掃")
        let plan = app.buttons["cleaning.plan"]
        XCTAssertTrue(plan.waitForExistence(timeout: 6))
        plan.tap()
        let five = app.segmentedControls.buttons["5分"]
        XCTAssertTrue(five.waitForExistence(timeout: 5))
        five.tap()
        XCTAssertTrue(app.staticTexts["1箇所・約5分"].waitForExistence(timeout: 5))
        app.navigationBars.buttons["開始"].tap()
        XCTAssertTrue(app.navigationBars["清掃中"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["0 / 1 箇所"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["途中で保存"].exists)
    }

    func testMorningChoiceStartsOneStepWithoutEditingTheTemplate() {
        open("朝")
        let choose = app.buttons["morning.chooseSteps"]
        XCTAssertTrue(choose.waitForExistence(timeout: 6))
        choose.tap()
        XCTAssertTrue(app.navigationBars["今朝の工程を選ぶ"].waitForExistence(timeout: 5))
        app.buttons["すべて外す"].tap()
        let start = app.buttons["morning.startSelected"]
        XCTAssertFalse(start.isEnabled)
        let first = app.switches.matching(NSPredicate(format: "identifier BEGINSWITH %@", "morning.choose.")).firstMatch
        XCTAssertTrue(first.isHittable)
        let offset = first.frame.width > 150 ? 0.85 : 0.5
        first.coordinate(withNormalizedOffset: CGVector(dx: offset, dy: 0.5)).tap()
        XCTAssertTrue(start.isEnabled)
        start.tap()
        XCTAssertTrue(app.navigationBars["朝の準備"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["全1工程中 1工程目"].waitForExistence(timeout: 5))
    }

    func testBelongingsUndoRestoresTheLatestItemStatus() {
        open("持ち物センター")
        let item = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "belongings.item.")).firstMatch
        scrollTo(item)
        let identifier = item.identifier
        item.tap()
        let same = app.buttons[identifier]
        XCTAssertTrue((same.value as? String)?.contains("確認済み") == true)
        let undo = app.buttons["belongings.undo"]
        scrollTo(undo)
        undo.tap()
        scrollUpTo(same)
        XCTAssertEqual(same.value as? String, "まだ")
        XCTAssertFalse(undo.exists)
    }

    func testMorningShowsMoreDaysAndOpensWakePreferences() {
        open("朝")
        let week = app.staticTexts["今後の朝を確認"].firstMatch
        scrollTo(week)
        week.tap()
        XCTAssertTrue(app.navigationBars["今後の朝"].waitForExistence(timeout: 5))
        let tomorrow = app.segmentedControls.buttons["明日から"]
        tomorrow.tap()
        XCTAssertTrue(tomorrow.isSelected)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        let wake = app.staticTexts["起床アラーム"].firstMatch
        scrollTo(wake)
        wake.tap()
        let options = app.descendants(matching: .any)["morning.wake.options"].firstMatch
        scrollTo(options)
        options.tap()
        XCTAssertTrue(app.navigationBars["自動アラームの曜日と予告"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["morning.wake.save"].isEnabled)
    }

    func testLiveActivityPresetsChangeOnlyTheSelectedKinds() {
        openLiveSettings()
        let presets = app.buttons["live.kindPresets"]
        scrollTo(presets)
        presets.tap()
        app.buttons["実行中の作業"].tap()
        let count = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "4 / 8")).firstMatch
        XCTAssertTrue(count.waitForExistence(timeout: 5))
        presets.tap()
        app.buttons["すべての種類"].tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "8 / 8")).firstMatch.waitForExistence(timeout: 5))
    }

    func testPublicModeReplacesAReservedClassTitle() {
        openLiveSettings()
        reconcileActivities()
        let before = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "グローバル経済（予約）")).firstMatch
        scrollLive(to: before, towardTop: true)
        XCTAssertTrue(before.exists)

        let privacy = app.switches["人前モード"]
        scrollLive(to: privacy)
        let offset = privacy.frame.width > 150 ? 0.94 : 0.5
        privacy.coordinate(withNormalizedOffset: CGVector(dx: offset, dy: 0.5)).tap()
        let enabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "1"), object: privacy)
        XCTAssertEqual(XCTWaiter.wait(for: [enabled], timeout: 6), .completed)
        reconcileActivities()
        let masked = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "授業：授業（予約）")).firstMatch
        scrollLive(to: masked, towardTop: true)
        XCTAssertTrue(masked.exists)
        XCTAssertFalse(before.exists)
    }

    func testLiveActivityPausePersistsUntilManuallyResumed() {
        openLiveSettings()
        let pause = app.buttons["live.pause"]
        scrollLive(to: pause)
        pause.tap()
        app.buttons["15分間"].tap()
        let resume = app.buttons["表示を再開"]
        XCTAssertTrue(resume.waitForExistence(timeout: 8))
        app.navigationBars["ロック画面の表示"].buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["その他"].waitForExistence(timeout: 8))
        let settings = app.staticTexts["ロック画面の表示"].firstMatch
        for _ in 0..<4 where !settings.isHittable { app.swipeDown(velocity: .fast) }
        scrollTo(settings)
        settings.tap()
        scrollLive(to: resume)
        XCTAssertTrue(app.staticTexts["再開の目安"].exists)
        resume.tap()
        XCTAssertTrue(pause.waitForExistence(timeout: 8))
    }

    private func openLiveSettings() {
        app.tabBars.buttons["その他"].tap()
        let settings = app.staticTexts["ロック画面の表示"].firstMatch
        scrollTo(settings)
        settings.tap()
    }

    private func reconcileActivities() {
        let reconcile = app.buttons["live.reconcile"]
        scrollLive(to: reconcile)
        reconcile.tap()
        XCTAssertTrue(reconcile.waitForExistence(timeout: 12))
    }

    private func scrollLive(to element: XCUIElement, towardTop: Bool = false) {
        let first = app.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: towardTop ? 0.23 : 0.76))
        let last = app.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: towardTop ? 0.76 : 0.23))
        for _ in 0..<10 where !element.isHittable { first.press(forDuration: 0.06, thenDragTo: last) }
        XCTAssertTrue(element.isHittable)
    }

    private func open(_ name: String) {
        let row = app.staticTexts[name].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        row.tap()
    }

    private func scrollTo(_ element: XCUIElement) {
        for _ in 0..<7 where !element.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(element.isHittable)
    }

    private func scrollUpTo(_ element: XCUIElement) {
        for _ in 0..<7 where !element.isHittable { app.swipeDown(velocity: .slow) }
        XCTAssertTrue(element.isHittable)
    }
}

final class MyTimeDayPlanUITests: XCTestCase {
    private func openPlan(stale: Bool = false) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-inMemory", "-v4Fixture", "-dayPlanFixture", "-resetTestPreferences",
                               "-tab", "more", "-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP"]
        if stale { app.launchArguments.append("-staleDayPlan") }
        app.launch()
        let plan = app.staticTexts["翌日計画"].firstMatch
        XCTAssertTrue(plan.waitForExistence(timeout: 12))
        plan.tap()
        XCTAssertTrue(app.buttons["計画の道具"].waitForExistence(timeout: 10))
        return app
    }

    private func approve(_ app: XCUIApplication) {
        let slider = app.buttons["dayplan.approve"]
        XCTAssertTrue(slider.waitForExistence(timeout: 8))
        let start = slider.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: 0.5))
        let end = slider.coordinate(withNormalizedOffset: CGVector(dx: 0.96, dy: 0.5))
        start.press(forDuration: 0.12, thenDragTo: end)
    }

    func testAutofillAndApprovePersonalTask() {
        let app = openPlan()
        app.buttons["計画の道具"].tap()
        app.buttons["未割当を空き時間に入れる"].tap()
        XCTAssertTrue(app.staticTexts["下書きに追加 1件"].waitForExistence(timeout: 10))
        approve(app)
        XCTAssertTrue(app.staticTexts["承認済み"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["dayplan.approve"].exists)
    }

    func testStaleTaskKeepsDraftUnapproved() {
        let app = openPlan(stale: true)
        approve(app)
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 12))
        let message = alert.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "変更済み")).firstMatch
        XCTAssertTrue(message.exists)
        XCTAssertFalse(app.staticTexts["承認済み"].exists)
    }

    func testAvailableTimeOpensAnEditorWithTheChosenDuration() {
        let app = openPlan()
        app.buttons["計画の道具"].tap()
        app.buttons["空き時間を選んで追加"].tap()
        let fifteen = app.segmentedControls.buttons["15分"]
        XCTAssertTrue(fifteen.waitForExistence(timeout: 10))
        fifteen.tap()
        let slot = app.buttons.matching(identifier: "dayplan.slot").firstMatch
        XCTAssertTrue(slot.waitForExistence(timeout: 8))
        let range = slot.label
        slot.tap()
        XCTAssertTrue(app.navigationBars["計画を追加"].waitForExistence(timeout: 10))
        let time = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", range)).firstMatch
        XCTAssertTrue(time.exists)
        let title = app.textFields["やること・予定の名前"]
        XCTAssertTrue(title.exists)
        XCTAssertTrue(app.buttons["追加"].exists)
    }
}
