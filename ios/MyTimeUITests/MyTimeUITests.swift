import XCTest

/// 主要な画面の通り道の自動テスト。端末のデータには触れない（起動引数 -inMemory でメモリ上の空のデータ）。
final class MyTimeUITests: XCTestCase {
    var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-inMemory", "-resetTestPreferences", "-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP"]
        app.launch()
    }

    /// 今日はカレンダーへ統合され、3つのタブに移動できる。
    func testAllTabsReachable() {
        XCTAssertFalse(app.tabBars.buttons["今日"].exists)
        for (tab, title) in [("カレンダー", nil), ("タスク", "タスク"), ("その他", "その他")] as [(String, String?)] {
            let b = app.tabBars.buttons[tab]
            XCTAssertTrue(b.waitForExistence(timeout: 5), "\(tab) のタブ")
            b.tap()
            if let title { XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 3), "\(title) の画面") }
        }
    }

    func testV4CalendarCleaningAndAudioScreens() {
        app.terminate()
        app.launchArguments.append("-v4Fixture")
        app.launch()
        XCTAssertTrue(app.tabBars.buttons["カレンダー"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["今日の行動"].waitForExistence(timeout: 5))
        capture("v4-native-calendar")

        app.tabBars.buttons["タスク"].tap()
        let cleaning = app.staticTexts["清掃"].firstMatch
        XCTAssertTrue(cleaning.waitForExistence(timeout: 5)); cleaning.tap()
        XCTAssertTrue(app.descendants(matching: .any)["cleaning.floorPlan"].waitForExistence(timeout: 5))
        capture("v4-native-cleaning-map")

        app.tabBars.buttons["その他"].tap()
        let audio = app.staticTexts["Audio Center"].firstMatch
        var attempts = 0
        while !audio.isHittable && attempts < 12 { app.swipeUp(velocity: .slow); attempts += 1 }
        XCTAssertTrue(audio.isHittable); audio.tap()
        XCTAssertTrue(app.navigationBars["Audio Center"].waitForExistence(timeout: 5))
        let enabled = app.switches["audio.enabled"]
        XCTAssertTrue(enabled.waitForExistence(timeout: 5)); enabled.tap()
        capture("v4-native-audio-disconnected")
        app.tabBars.buttons["カレンダー"].tap()
        let control = app.buttons["MyTimeコントロールセンターを開く"]
        XCTAssertTrue(control.waitForExistence(timeout: 5)); control.tap()
        XCTAssertTrue(app.navigationBars["コントロールセンター"].waitForExistence(timeout: 5))
        capture("v4-native-control-center")
        app.navigationBars.buttons["閉じる"].tap()
        XCTAssertTrue(app.tabBars.buttons["カレンダー"].isSelected)
    }

    func testV4MorningCompletionOpensBelongings() {
        app.terminate(); app.launchArguments.append("-v4Fixture"); app.launch()
        app.tabBars.buttons["タスク"].tap()
        let morning = app.staticTexts["朝"].firstMatch
        XCTAssertTrue(morning.waitForExistence(timeout: 5)); morning.tap()
        let start = app.buttons["morning.start"]
        XCTAssertTrue(start.waitForExistence(timeout: 5)); start.tap()
        let next = app.buttons["morning.completeStep"]
        XCTAssertTrue(next.waitForExistence(timeout: 5))
        capture("v4-native-morning-forecast")
        for _ in 0..<3 {
            XCTAssertTrue(next.waitForExistence(timeout: 5)); next.tap()
        }
        XCTAssertTrue(app.descendants(matching: .any)["belongings.center"].waitForExistence(timeout: 8))
        capture("v4-native-morning-belongings")
    }

    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
    }

    /// タスクの一覧の下の入力欄から追加でき、一覧に出る
    func testQuickAddTask() {
        app.tabBars.buttons["タスク"].tap()
        let field = app.textFields["新しいタスク（改行で追加）"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("UIテストのタスク\n")
        let row = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "UIテストのタスク")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 3))
    }

    /// 新規入力で文字を入れてからキャンセルすると、破棄の確認が出る（入力が黙って消えない）
    func testEditorAsksBeforeDiscarding() {
        app.tabBars.buttons["タスク"].tap()
        let add = app.navigationBars.buttons["追加"]
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        add.tap()
        let title = app.textFields["タスクのタイトル"]
        XCTAssertTrue(title.waitForExistence(timeout: 3))
        title.tap()
        title.typeText("破棄のテスト")
        app.navigationBars.buttons["キャンセル"].tap()
        let discard = app.buttons["破棄して閉じる"]
        XCTAssertTrue(discard.waitForExistence(timeout: 3), "破棄の確認")
        discard.tap()
        XCTAssertFalse(app.staticTexts["破棄のテスト"].waitForExistence(timeout: 1))
    }

    /// その他 › 自動削除・診断・ロック画面の表示 に2タップ以内で行ける
    func testSettingsReachable() {
        app.tabBars.buttons["その他"].tap()
        for name in ["自動削除", "ロック画面の表示", "種類ごとの設定"] {
            let cell = app.staticTexts[name]
            var tries = 0
            // 前の項目から戻ると一覧が下にずれているので、まず一番上へ戻してから下へ探す
            for _ in 0..<3 where !cell.isHittable { app.swipeDown(velocity: .fast) }
            while !cell.isHittable && tries < 10 { app.swipeUp(velocity: .slow); tries += 1 }
            XCTAssertTrue(cell.isHittable, name)
            cell.tap()
            XCTAssertTrue(app.navigationBars[name].waitForExistence(timeout: 3), name)
            app.navigationBars.buttons.element(boundBy: 0).tap()
        }
    }

    func testCalendarExportStartsWithOnlyPersonalCalendarAndGuardsEmptyOutput() {
        openTestRoute("settings")
        let export = app.staticTexts["カレンダー（.ics）に書き出す"]
        for _ in 0..<6 where !export.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(export.isHittable)
        export.tap()
        XCTAssertTrue(app.navigationBars["カレンダーを書き出す"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.switches["自分"].value as? String, "1")
        XCTAssertEqual(app.switches["みお"].value as? String, "0")
        let save = app.buttons["ファイルに書き出す"]
        for _ in 0..<3 where !save.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(save.exists)
        XCTAssertFalse(save.isEnabled)
        capture("calendar-export")
    }

    func testReviewChangesPeriodAndReturnsToCurrentDates() {
        app.tabBars.buttons["その他"].tap()
        let entry = app.staticTexts["くわしい振り返り"]
        for _ in 0..<5 where !entry.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(entry.isHittable)
        entry.tap()
        XCTAssertTrue(app.navigationBars["振り返り"].waitForExistence(timeout: 5))
        let month = app.buttons["30日"]
        XCTAssertTrue(month.exists)
        month.tap()
        XCTAssertTrue(month.isSelected)
        let previous = app.buttons["前の期間"]
        XCTAssertTrue(previous.exists)
        previous.tap()
        let reset = app.buttons["今日を含む期間に戻る"]
        XCTAssertTrue(reset.waitForExistence(timeout: 3))
        reset.tap()
        XCTAssertFalse(reset.exists)
        XCTAssertFalse(app.buttons["次の期間"].isEnabled)
        capture("time-review")
    }

    func testPlanningSwitchesRangeAndDay() {
        openTestRoute("planAssist")
        XCTAssertTrue(app.navigationBars["計画の支援"].waitForExistence(timeout: 8))
        let horizon = app.segmentedControls.buttons["14日間"]
        XCTAssertTrue(horizon.exists)
        horizon.tap()
        XCTAssertTrue(horizon.isSelected)
        let tomorrow = app.segmentedControls.buttons["明日"]
        tomorrow.tap()
        XCTAssertTrue(tomorrow.isSelected)
        capture("planning-options")
    }

    func testNotificationQuietHoursEnableSave() {
        openTestRoute("settings")
        let entry = app.staticTexts["通知の種類と時間帯"]
        scrollTo(entry)
        entry.tap()
        XCTAssertTrue(app.navigationBars["通知の種類と時間帯"].waitForExistence(timeout: 5))
        let save = app.navigationBars.buttons["保存"]
        XCTAssertFalse(save.isEnabled)
        let quiet = app.switches["通常通知を休む時間帯"]
        scrollTo(quiet)
        XCTAssertEqual(quiet.value as? String, "0")
        // SwiftUI exposes the label and switch as a row-wide element. Tap the trailing switch.
        quiet.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5)).tap()
        XCTAssertEqual(quiet.value as? String, "1")
        XCTAssertTrue(save.isEnabled)
        capture("notification-policy")
        save.tap()
        XCTAssertTrue(app.navigationBars["設定"].waitForExistence(timeout: 5))
    }

    func testAutoCleanupShowsEmptyArchiveAndDisablesEmptyCleanup() {
        app.tabBars.buttons["その他"].tap()
        let entry = app.staticTexts["自動削除"]
        scrollTo(entry)
        entry.tap()
        XCTAssertTrue(app.navigationBars["自動削除"].waitForExistence(timeout: 5))
        let preview = app.buttons["対象を確認して片づける"]
        scrollTo(preview)
        XCTAssertFalse(preview.isEnabled)
        let archive = app.staticTexts["保管中の予定とタスク"]
        scrollTo(archive)
        archive.tap()
        XCTAssertTrue(app.navigationBars["保管中"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["表示できる保管中の記録はありません"].exists)
        capture("archive-empty")
    }

    func testPayrollChangesMonthAndReturnsToCurrentMonth() {
        app.tabBars.buttons["その他"].tap()
        let employers = app.staticTexts["勤務先と給与"]
        scrollTo(employers)
        employers.tap()
        let payroll = app.staticTexts["給与の見込み"]
        scrollTo(payroll)
        payroll.tap()
        XCTAssertTrue(app.navigationBars["給与の見込み"].waitForExistence(timeout: 5))
        let previous = app.buttons["前の月"]
        XCTAssertTrue(previous.isHittable)
        previous.tap()
        let reset = app.buttons["今月に戻る"]
        XCTAssertTrue(reset.waitForExistence(timeout: 3))
        capture("payroll-month")
        reset.tap()
        XCTAssertFalse(reset.exists)
    }

    private func openTestRoute(_ route: String) {
        app.terminate()
        app.launchArguments += ["-route", route]
        app.launch()
    }

    private func scrollTo(_ element: XCUIElement) {
        for _ in 0..<8 where !element.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(element.isHittable, "対象の行が表示される")
    }

    /// ロック画面の表示の見本（9種類）に行ける
    func testLivePreviewReachable() {
        app.tabBars.buttons["その他"].tap()
        let cell = app.staticTexts["ロック画面の表示"]
        var tries = 0
        // 振り返りのグラフで一覧が長くなったので、見えるまでゆっくり送る
        while !cell.isHittable && tries < 12 { app.swipeUp(velocity: .slow); tries += 1 }
        cell.tap()
        let preview = app.buttons["表示の見本（9種類）"]
        tries = 0
        // 一番下の行は浮いたタブバーに隠れることがあるので、少しずつ上へ送る
        while !(preview.exists && preview.isHittable) && tries < 16 { app.swipeUp(velocity: tries < 8 ? .default : .slow); tries += 1 }
        XCTAssertTrue(preview.exists)
        preview.tap()
        XCTAssertTrue(app.navigationBars["表示の見本"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["5302教室"].exists || app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "5302")).firstMatch.exists)
        // 移動の段取りの見本：バス停の名前が出る
        let stop = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "丸太町智恵光院")).firstMatch
        tries = 0
        while !stop.isHittable && tries < 12 { app.swipeUp(); tries += 1 }
        XCTAssertTrue(stop.exists)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "transit-legs"
        shot.lifetime = .keepAlways
        add(shot)
    }
}
