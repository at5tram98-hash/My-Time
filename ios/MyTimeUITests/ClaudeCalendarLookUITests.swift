import XCTest

/// Claude 担当：カレンダー・タスクの画面の見た目を撮る
final class ClaudeCalendarLookUITests: XCTestCase {
    var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = true
        app = XCUIApplication()
        app.launchArguments = ["-inMemory", "-v4Fixture", "-resetTestPreferences", "-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP", "-tab", "calendar"]
    }

    func testCaptureCalendarAndTasks() {
        // 見本データが読み込まれないことがあるので、出るまで起動し直す（最大3回）
        let ev0 = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "予定 ドイツ語基礎")).firstMatch
        for _ in 0..<3 {
            app.launch()
            if ev0.waitForExistence(timeout: 15) { break }
            app.terminate()
        }
        sleep(2)
        shot("cal-1")
        // 予定の詳細
        let ev = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "予定 ドイツ語基礎")).firstMatch
        if !ev.waitForExistence(timeout: 12) {
            print("BUTTONS:", app.buttons.allElementsBoundByIndex.prefix(40).map(\.label))
        }
        if ev.exists { ev.tap(); sleep(2); shot("event-1"); app.swipeUp(); sleep(1); shot("event-2")
            let close = app.buttons["閉じる"].firstMatch
            if close.exists { close.tap() } else { app.swipeDown(velocity: .fast) }
            sleep(2)
        }
        // 月
        let up = app.buttons["週の表示へ"]
        if up.exists { up.tap(); sleep(2); shot("week-1")
            let up2 = app.navigationBars.buttons.firstMatch
            print("NAVBTN2:", app.buttons.allElementsBoundByIndex.prefix(10).map(\.label))
            if up2.exists { up2.tap(); sleep(2); shot("month-1") }
            app.tabBars.buttons["カレンダー"].tap()
        }
        // タスク
        app.tabBars.buttons["タスク"].tap(); sleep(2); shot("task-1")
        app.swipeUp(); sleep(1); shot("task-2")
    }

    /// 新しい予定の入力・検索・タスクの詳細
    func testCaptureEditorSearchTask() {
        let ev0 = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "予定 ドイツ語基礎")).firstMatch
        for _ in 0..<3 {
            app.launch()
            if ev0.waitForExistence(timeout: 15) { break }
            app.terminate()
        }
        sleep(2)
        let add = app.buttons["追加"].firstMatch
        for _ in 0..<3 where !app.staticTexts["新しい予定"].exists { add.tap(); _ = app.staticTexts["新しい予定"].waitForExistence(timeout: 4) }
        sleep(1); shot("editor-1")
        app.swipeUp(); sleep(1); shot("editor-2")
        let cancel = app.buttons.matching(NSPredicate(format: "label IN %@", ["キャンセル", "閉じる"])).firstMatch
        if cancel.exists { cancel.tap(); sleep(1) }
        let discard = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "破棄")).firstMatch
        if discard.waitForExistence(timeout: 2) { discard.tap() }
        sleep(1)
        app.buttons["検索"].firstMatch.tap(); sleep(2)
        let field = app.searchFields.firstMatch.exists ? app.searchFields.firstMatch : app.textFields.firstMatch
        if field.waitForExistence(timeout: 3) { field.tap(); field.typeText("ドイツ") }
        sleep(2); shot("search-1")
        app.terminate()
        app.launchArguments = ["-inMemory", "-v4Fixture", "-resetTestPreferences", "-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP", "-tab", "tasks"]
        app.launch(); sleep(5)
        let todo = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "完了、")).firstMatch
        if todo.waitForExistence(timeout: 5) { todo.tap(); sleep(2); shot("done-1")
            let row = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "レポートの見直し")).firstMatch
            if row.waitForExistence(timeout: 3) { row.tap(); sleep(2); shot("taskdetail-1"); app.swipeUp(); sleep(1); shot("taskdetail-2") }
        }
    }

    /// これからの予定の詳細・タスクの入力・7日の表示
    func testCaptureMore() {
        let ev0 = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "予定 ドイツ語基礎")).firstMatch
        for _ in 0..<3 {
            app.launch()
            if ev0.waitForExistence(timeout: 15) { break }
            app.terminate()
        }
        sleep(1)
        let ev2 = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "予定 グローバル経済")).firstMatch
        if ev2.exists { ev2.tap(); sleep(2); shot("future-1"); app.swipeUp(); sleep(1); shot("future-2")
            app.buttons["閉じる"].firstMatch.tap(); sleep(2)
        }
        let add = app.buttons["追加"].firstMatch
        for _ in 0..<3 where !app.staticTexts["新しい予定"].exists { add.tap(); _ = app.staticTexts["新しい予定"].waitForExistence(timeout: 4) }
        let seg = app.segmentedControls.buttons["タスク"].firstMatch
        if seg.exists { seg.tap() } else { app.buttons.matching(NSPredicate(format: "label == %@", "タスク")).allElementsBoundByIndex.first { $0.frame.minY < 300 }?.tap() }
        sleep(1)
        // キーボードを閉じる（見出しを押す）
        if app.keyboards.firstMatch.exists { app.staticTexts["新しいタスク"].firstMatch.tap() }
        sleep(1); shot("taskeditor-1")
        let sv = app.scrollViews.firstMatch.exists ? app.scrollViews.firstMatch : app.collectionViews.firstMatch
        sv.swipeUp(); sleep(1); shot("taskeditor-2")
        sv.swipeUp(); sleep(1); shot("taskeditor-3")
        app.buttons["キャンセル"].firstMatch.tap(); sleep(1)
        let discard = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "破棄")).firstMatch
        if discard.waitForExistence(timeout: 2) { discard.tap() }
        sleep(1)
        let up = app.buttons["週の表示へ"]
        if up.exists { up.tap(); sleep(2)
            let seven = app.buttons["7日表示にする"]
            if seven.exists { seven.tap(); sleep(2) }
            shot("week7-1")
            print("WEEKBTN:", app.buttons.allElementsBoundByIndex.prefix(10).map(\.label))
            let toMonth = app.buttons.matching(NSPredicate(format: "label ENDSWITH %@", "の表示へ")).firstMatch
            if toMonth.exists { toMonth.tap(); sleep(2); shot("month-x")
                print("MONTHBTN:", app.buttons.allElementsBoundByIndex.prefix(10).map(\.label))
                let toYear = app.buttons.matching(NSPredicate(format: "label ENDSWITH %@", "の表示へ")).firstMatch
                if toYear.exists { toYear.tap(); sleep(2); shot("year-1") }
            }
        }
    }

    /// 見本データなし：タスクの空の状態
    func testCaptureEmptyTasks() {
        app.launchArguments = ["-inMemory", "-resetTestPreferences", "-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP", "-tab", "tasks"]
        app.launch()
        XCTAssertTrue(app.tabBars.buttons["タスク"].waitForExistence(timeout: 20))
        sleep(3)
        shot("empty-1")
    }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot()); a.name = name; a.lifetime = .keepAlways; add(a)
    }
}
