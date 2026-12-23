import XCTest

/// Claude 担当：不具合の直しを確かめる
final class ClaudeFixesUITests: XCTestCase {
    var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-inMemory", "-v4Fixture", "-resetTestPreferences", "-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP", "-tab", "calendar"]
    }

    /// 日の表示・週の表示で、一番下までスクロールすると 23時台がタブバーに隠れずに見える
    func testLateHoursVisibleAboveTabBar() {
        app.launch()
        let bar = app.tabBars.firstMatch
        XCTAssertTrue(bar.waitForExistence(timeout: 20))
        sleep(2)
        checkBottom("day")
        let up = app.buttons["週の表示へ"]
        if up.waitForExistence(timeout: 3) {
            up.tap(); sleep(2)
            checkBottom("week")
        }
    }

    private func checkBottom(_ name: String) {
        for _ in 0..<8 { app.swipeUp(velocity: .fast) }
        sleep(2)
        // 時刻の欄は読み上げの対象外なので、画面を撮って目で確かめる
        let a = XCTAttachment(screenshot: app.screenshot()); a.name = "bottom-\(name)"; a.lifetime = .keepAlways; add(a)
    }

    /// 予定の詳細の「出発」：授業は出発の時刻を手で決められる
    func testClassDepartureSection() {
        var ev = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "予定 ドイツ語基礎")).firstMatch
        for _ in 0..<3 {
            app.launch()
            if ev.waitForExistence(timeout: 15) { break }
            app.terminate()
            ev = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "予定 ドイツ語基礎")).firstMatch
        }
        shot("cal-diamond")
        ev.tap()
        let title = app.staticTexts["出発"].firstMatch
        let list = app.collectionViews.firstMatch
        for _ in 0..<6 where !title.isHittable { list.swipeUp(velocity: .slow); sleep(1) }
        list.swipeUp(velocity: .slow); sleep(1)
        shot("detail-departure")
        let row = list.buttons.matching(NSPredicate(format: "label CONTAINS %@", "に出発")).firstMatch
        if row.waitForExistence(timeout: 3) {
            row.tap(); sleep(2); shot("departure-sheet")
            // 毎週の出発を 8:05 などに決めて保存 → 詳細が「手動」になる
            let save = app.buttons["保存"]
            if save.waitForExistence(timeout: 3) {
                let wheels = app.pickerWheels
                if wheels.count >= 2 { wheels.element(boundBy: 1).adjust(toPickerWheelValue: "00") }
                save.tap(); sleep(2); shot("detail-manual")
            }
        }
    }

    /// 授業の詳細の「小テスト」：1回押すと付き、範囲を書け、カレンダーの札に橙の「小テスト」が出る
    func testClassQuizToggle() {
        var ev = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "予定 ドイツ語基礎")).firstMatch
        for _ in 0..<3 {
            app.launch()
            if ev.waitForExistence(timeout: 15) { break }
            app.terminate()
            ev = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "予定 ドイツ語基礎")).firstMatch
        }
        ev.tap()
        let list = app.collectionViews.firstMatch
        let type = app.staticTexts["授業"].firstMatch
        for _ in 0..<4 where !type.isHittable { list.swipeUp(velocity: .slow); sleep(1) }
        type.tap(); sleep(1)
        let toggle = app.buttons["classQuizToggle"]
        for _ in 0..<6 where !(toggle.exists && toggle.isHittable) { list.swipeUp(velocity: .slow); sleep(1) }
        shot("quiz-off")
        toggle.tap(); sleep(1)
        let field = app.textFields.matching(NSPredicate(format: "placeholderValue BEGINSWITH %@", "範囲")).firstMatch
        if field.waitForExistence(timeout: 3) { field.tap(); field.typeText("第5回\n"); sleep(1) }
        shot("quiz-on")
        app.navigationBars.buttons.element(boundBy: 0).tap(); sleep(1)
        app.buttons["閉じる"].firstMatch.tap()
        sleep(2)
        shot("quiz-calendar")
    }

    /// 種類を選ぶ画面：計画・立案／作業が増え、グループ課題・発表は課題にまとまっている
    func testSpecPickerHasNewTypes() {
        app.launch()
        sleep(3)
        let add = app.buttons["追加"].firstMatch
        for _ in 0..<3 where !app.staticTexts["新しい予定"].exists { add.tap(); _ = app.staticTexts["新しい予定"].waitForExistence(timeout: 4) }
        if app.keyboards.firstMatch.exists { app.staticTexts["新しい予定"].firstMatch.tap() }
        let kind = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "種類")).firstMatch
        XCTAssertTrue(kind.waitForExistence(timeout: 10))
        kind.tap(); sleep(2)
        shot("spec-1")
        app.swipeUp(velocity: .slow); sleep(1); shot("spec-2")
        app.swipeUp(velocity: .slow); sleep(1); shot("spec-3")
    }

    /// 生活の「夜」：ホーム → 始める → 1つ進める → 最後まで
    func testNightRoutine() {
        app.launchArguments = ["-inMemory", "-resetTestPreferences", "-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP", "-tab", "tasks"]
        app.launch()
        sleep(4)
        shot("night-row")
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "工程・約")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap(); sleep(2)
        shot("night-home")
        app.swipeUp(velocity: .slow); sleep(1); shot("night-home-2")
        app.swipeDown(velocity: .slow); sleep(1)
        app.buttons["夜の準備を始める"].firstMatch.tap(); sleep(2)
        shot("night-run")
        app.buttons["完了"].firstMatch.tap(); sleep(1)
        shot("night-run-2")
        for _ in 0..<8 {
            let b = app.buttons.matching(NSPredicate(format: "label == %@ OR label == %@", "完了", "夜の準備を完了")).firstMatch
            guard b.exists else { break }
            b.tap(); usleep(400_000)
        }
        sleep(1)
        shot("night-done")
    }

    /// スマホをロックする（夜）：始める時刻を過ぎて始めていないと、全面の画面が出て、「始める」で夜の実行へ
    func testNightPhoneLock() {
        app.launchArguments = ["-inMemory", "-resetTestPreferences", "-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP", "-tab", "tasks", "-route", "night"]
        app.launch()
        let lock = app.switches.matching(NSPredicate(format: "label CONTAINS %@", "スマホをロックする")).firstMatch
        XCTAssertTrue(lock.waitForExistence(timeout: 15))
        // 始める時刻を今の少し前に（ホイールで時を合わせる代わりに、今の時が 22時台〜0時台なら既定の22:00のまま）
        lock.switches.firstMatch.exists ? lock.switches.firstMatch.tap() : lock.tap()
        XCUIDevice.shared.press(.home); sleep(2)
        app.activate()
        let action = app.buttons["lockAction"]
        let shown = action.waitForExistence(timeout: 30)
        shot("lock-cover")
        if shown { action.tap(); sleep(2); shot("lock-after") }
    }

    /// 朝の画面（夜とそろえるため）
    func testCaptureMorning() {
        app.launchArguments = ["-inMemory", "-resetTestPreferences", "-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP", "-tab", "tasks", "-route", "morning"]
        app.launch(); sleep(6)
        shot("m-home")
        app.swipeUp(velocity: .slow); sleep(1); shot("m-home-2")
        app.swipeUp(velocity: .slow); sleep(1); shot("m-home-3")
        app.swipeDown(velocity: .fast); app.swipeDown(velocity: .fast); sleep(1)
        let start = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "始める")).firstMatch
        if start.waitForExistence(timeout: 3) { start.tap(); sleep(2); shot("m-run") }
        let b = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "始める")).firstMatch
        if b.exists { b.tap(); sleep(2); shot("m-run-2") }
    }

    /// 予定の詳細・タスクの詳細を上から下まで撮る（情報の量を見直すため）
    func testCaptureDetails() {
        var ev = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "予定 ドイツ語基礎")).firstMatch
        for _ in 0..<3 {
            app.launch()
            if ev.waitForExistence(timeout: 15) { break }
            app.terminate()
            ev = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "予定 ドイツ語基礎")).firstMatch
        }
        ev.tap(); sleep(2)
        let list = app.collectionViews.firstMatch
        for k in 0..<3 { shot("ed-\(k)"); list.swipeUp(velocity: .slow); sleep(1) }
        app.buttons["その他の操作"].firstMatch.tap(); sleep(1); shot("ed-menu")
        app.terminate()
        app.launchArguments = ["-inMemory", "-v4Fixture", "-resetTestPreferences", "-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP", "-tab", "tasks"]
        app.launch(); sleep(5)
        let todo = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "完了、")).firstMatch
        if todo.waitForExistence(timeout: 5) { todo.tap(); sleep(2) }
        let row = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "レポートの見直し")).firstMatch
        if row.waitForExistence(timeout: 5) { row.tap(); sleep(2) }
        let l2 = app.collectionViews.firstMatch
        for k in 0..<2 { shot("td-\(k)"); l2.swipeUp(velocity: .slow); sleep(1) }
        app.buttons["その他の操作"].firstMatch.tap(); sleep(1); shot("td-menu")
    }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot()); a.name = name; a.lifetime = .keepAlways; add(a)
    }
}
