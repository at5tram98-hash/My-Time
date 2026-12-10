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
