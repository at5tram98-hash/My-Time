import XCTest

final class MyTimeBetaUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-inMemory", "-resetTestPreferences", "-betaFixture", "-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP"]
    }

    func testBetaOptInAndPersistence() {
        app.launch()
        let strip = app.buttons["beta.calendar.morning"]
        XCTAssertFalse(strip.exists)
        XCTAssertFalse(app.tabBars.buttons["生活"].exists)
        openSettings()
        let toggle = app.switches["settings.beta"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        XCTAssertEqual(toggle.value as? String, "0")
        flip(toggle)
        XCTAssertEqual(toggle.value as? String, "1")
        capture("beta-setting-on")
        app.tabBars.buttons["カレンダー"].tap()
        XCTAssertTrue(strip.waitForExistence(timeout: 5))
        XCTAssertFalse(app.tabBars.buttons["生活"].exists)
        for name in ["カレンダー", "タスク", "その他"] { XCTAssertTrue(app.tabBars.buttons[name].exists) }

        app.terminate()
        app.launchArguments.removeAll { $0 == "-resetTestPreferences" }
        app.launch()
        XCTAssertTrue(strip.waitForExistence(timeout: 5))
        openSettings()
        XCTAssertEqual(toggle.value as? String, "1")
        flip(toggle)
        XCTAssertEqual(toggle.value as? String, "0")
        app.tabBars.buttons["カレンダー"].tap()
        XCTAssertFalse(strip.exists)
    }

    func testCleaningEditorAndHistory() {
        startWithBeta()
        app.tabBars.buttons["タスク"].tap()
        let cleaning = app.buttons["tasks.life.bubbles.and.sparkles.fill"]
        XCTAssertTrue(cleaning.waitForExistence(timeout: 5))
        cleaning.tap()
        let edit = app.buttons["beta.cleaning.edit"]
        reveal(edit)
        capture("beta-cleaning-map")
        edit.tap()
        let title = app.navigationBars["間取りを編集"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        let room = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "beta.cleaning.room.")).firstMatch
        XCTAssertTrue(room.waitForExistence(timeout: 5))
        room.tap()
        capture("beta-cleaning-selected")
        let undo = app.buttons["beta.cleaning.tool.arrow.uturn.backward"]
        let redo = app.buttons["beta.cleaning.tool.arrow.uturn.forward"]
        let zoom = app.buttons["beta.cleaning.tool.plus.magnifyingglass"]
        XCTAssertFalse(undo.isEnabled)
        let center = room.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let nearby = center.withOffset(CGVector(dx: 39, dy: 7))
        center.press(forDuration: 0.34, thenDragTo: nearby)
        capture("beta-cleaning-after-drag")
        XCTAssertTrue(title.exists, "部屋をドラッグしても画面から戻りません")
        XCTAssertTrue(undo.isEnabled, "部屋をドラッグすると履歴に追加されます")
        undo.tap()
        zoom.tap()
        XCTAssertTrue(app.staticTexts["150%"].exists)
        let dimensions = app.buttons["間取りと廊下の寸法"]
        reveal(dimensions)
        dimensions.tap()
        let stepper = app.steppers.firstMatch
        reveal(stepper)
        let increment = stepper.buttons.element(boundBy: 1)
        XCTAssertTrue(increment.exists)
        increment.tap()
        reveal(undo, down: false)
        XCTAssertTrue(undo.isEnabled)
        undo.tap()
        XCTAssertTrue(redo.isEnabled)
        redo.tap()
        capture("beta-cleaning-editor")
    }

    func testMorningStagesAndJump() {
        startWithBeta()
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: Date())!
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ja_JP")
        formatter.dateFormat = "M月d日(EEE)"
        let nextDay = app.buttons[formatter.string(from: tomorrow)]
        if nextDay.exists {
            nextDay.tap()
        } else {
            let today = app.buttons[formatter.string(from: Date())]
            XCTAssertTrue(today.exists)
            today.swipeLeft(velocity: .fast)
            XCTAssertTrue(nextDay.waitForExistence(timeout: 5))
            nextDay.tap()
        }
        let strip = app.buttons["beta.calendar.morning"]
        XCTAssertTrue(strip.waitForExistence(timeout: 5))
        capture("beta-calendar-day")
        strip.tap()
        let prep = app.buttons["beta.calendar.stage.prep"]
        XCTAssertTrue(prep.waitForExistence(timeout: 5))
        prep.tap()
        let jump = app.buttons["beta.calendar.jump"]
        reveal(jump)
        capture("beta-morning-plan")
        jump.tap()
        XCTAssertTrue(strip.waitForExistence(timeout: 5))
        XCTAssertFalse(app.navigationBars["朝"].exists)
    }

    func testWorkCommutePreviewAndSave() {
        startWithBeta()
        app.tabBars.buttons["その他"].tap()
        let employers = app.staticTexts["勤務先と給与"].firstMatch
        reveal(employers)
        employers.tap()
        let workplace = app.buttons["workplace.beta-test-employer"].firstMatch
        XCTAssertTrue(workplace.waitForExistence(timeout: 5))
        workplace.tap()
        let open = app.buttons["beta.work.open"]
        reveal(open)
        open.tap()
        let toggle = app.switches["beta.work.toggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        XCTAssertEqual(toggle.value as? String, "0")
        flip(toggle)
        XCTAssertEqual(toggle.value as? String, "1")
        let preset = app.buttons["beta.work.preset.20"]
        reveal(preset)
        preset.tap()
        let preview = app.descendants(matching: .any)["beta.work.preview"].firstMatch
        reveal(preview)
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "8:30")).firstMatch.exists)
        capture("beta-work-commute")
        app.navigationBars["勤務先への移動"].buttons.firstMatch.tap()
        app.navigationBars.buttons["保存"].tap()
        XCTAssertTrue(workplace.waitForExistence(timeout: 5))
        workplace.tap()
        reveal(open)
        open.tap()
        XCTAssertEqual(toggle.value as? String, "1")
    }

    func testCalendarDateControlCyclesAndKeepsSelectedDay() {
        startWithBeta()
        let control = app.buttons["beta.calendar.dateControl"]
        XCTAssertTrue(control.exists)
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: Date())!
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ja_JP")
        formatter.dateFormat = "M月d日(EEE)"
        let next = app.buttons[formatter.string(from: tomorrow)]
        XCTAssertTrue(next.exists)
        next.tap()
        let dayLabel = control.label
        XCTAssertNotEqual(dayLabel, "今日")
        capture("compact-calendar-day")
        for expected in ["週の表示", "月の表示", "日の表示"] {
            control.tap()
            XCTAssertEqual(control.value as? String, expected)
        }
        XCTAssertEqual(control.label, dayLabel)
        XCTAssertFalse(app.buttons["表示とカレンダー"].exists)
        control.tap()
        control.tap()
        let firstMonth = control.label
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.52, dy: 0.78))
        let to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.52, dy: 0.34))
        for _ in 0..<5 where control.label == firstMonth {
            from.press(forDuration: 0.08, thenDragTo: to)
        }
        XCTAssertNotEqual(control.label, firstMonth, "月を送るとナビゲーションの日付も変わります")
        capture("compact-calendar-month")
        app.tabBars.buttons["その他"].tap()
        let settings = app.staticTexts["カレンダー設定"].firstMatch
        reveal(settings)
        settings.tap()
        XCTAssertTrue(app.navigationBars["カレンダー設定"].waitForExistence(timeout: 5))
        let list = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "予定一覧")).firstMatch
        XCTAssertTrue(list.waitForExistence(timeout: 5))
        list.tap()
        XCTAssertEqual(control.value as? String, "一覧表示")
    }

    func testMorningWakeSettingsAndBelongingsCenter() {
        startWithBeta()
        app.tabBars.buttons["タスク"].tap()
        let morning = app.buttons["tasks.life.sunrise.fill"]
        XCTAssertTrue(morning.waitForExistence(timeout: 6))
        morning.tap()
        let wake = app.buttons["beta.morning.wake"]
        reveal(wake)
        capture("morning-overview")
        wake.tap()
        let skip = app.switches["beta.wake.skip"]
        reveal(skip)
        XCTAssertEqual(skip.value as? String, "0")
        flip(skip)
        XCTAssertEqual(skip.value as? String, "1")
        let preview = app.descendants(matching: .any)["beta.wake.preview"].firstMatch
        reveal(preview)
        preview.tap()
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "自動を休止")).firstMatch.exists)
        capture("wake-preview")
        app.navigationBars["起床アラーム"].buttons.element(boundBy: 0).tap()
        app.navigationBars["朝"].buttons.element(boundBy: 0).tap()
        let belongings = app.buttons["tasks.life.bag.fill"]
        XCTAssertTrue(belongings.waitForExistence(timeout: 5))
        belongings.tap()
        let first = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "beta.belongings.item.")).firstMatch
        reveal(first)
        XCTAssertEqual(first.value as? String, "未確認")
        first.tap()
        XCTAssertEqual(first.value as? String, "確認済み")
        let undo = app.buttons["beta.belongings.undo"]
        reveal(undo)
        undo.tap()
        XCTAssertEqual(first.value as? String, "未確認")
        let settings = app.buttons["beta.belongings.settings"]
        reveal(settings)
        settings.tap()
        XCTAssertTrue(app.navigationBars["持ち物の設定"].waitForExistence(timeout: 5))
        capture("belongings-settings")
    }

    func testMorningRunPausesAndContinuesIntoBelongings() {
        startWithBeta()
        app.tabBars.buttons["タスク"].tap()
        let morning = app.buttons["tasks.life.sunrise.fill"]
        XCTAssertTrue(morning.waitForExistence(timeout: 6))
        morning.tap()
        let start = app.buttons["morning.start"]
        reveal(start)
        start.tap()
        XCTAssertTrue(app.buttons["morning.completeStep"].waitForExistence(timeout: 6))
        let pause = app.buttons["一時停止"]
        XCTAssertTrue(pause.isHittable)
        pause.tap()
        let resume = app.buttons["再開"]
        XCTAssertTrue(resume.waitForExistence(timeout: 5))
        capture("morning-paused")
        resume.tap()
        let next = app.buttons["morning.completeStep"]
        for _ in 0..<3 {
            XCTAssertTrue(next.waitForExistence(timeout: 5))
            next.tap()
        }
        XCTAssertTrue(app.navigationBars["持ち物チェック"].waitForExistence(timeout: 6))
        capture("belongings-after-morning")
    }

    private func startWithBeta() {
        app.launchArguments += ["-mytime.experimentalUI.v1", "YES"]
        app.launch()
        XCTAssertTrue(app.buttons["beta.calendar.morning"].waitForExistence(timeout: 5))
    }

    private func flip(_ toggle: XCUIElement) {
        if toggle.frame.width > 100 {
            toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.89, dy: 0.5)).tap()
        } else {
            toggle.tap()
        }
    }

    private func openSettings() {
        app.tabBars.buttons["その他"].tap()
        let settings = app.navigationBars.buttons["設定"]
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        settings.tap()
    }

    private func reveal(_ item: XCUIElement, down: Bool = true, file: StaticString = #filePath, line: UInt = #line) {
        for _ in 0..<7 where !item.isHittable {
            if down { app.swipeUp(velocity: .slow) }
            else { app.swipeDown(velocity: .slow) }
        }
        XCTAssertTrue(item.isHittable, item.debugDescription, file: file, line: line)
    }

    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
