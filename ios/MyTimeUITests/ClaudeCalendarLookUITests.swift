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
        app.launch()
        XCTAssertTrue(app.tabBars.buttons["カレンダー"].waitForExistence(timeout: 20))
        sleep(3)
        shot("cal-1")
        // 予定の詳細
        let ev = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "予定 ドイツ語基礎")).firstMatch
        if !ev.waitForExistence(timeout: 12) {
            print("BUTTONS:", app.buttons.allElementsBoundByIndex.prefix(40).map(\.label))
        }
        if ev.exists { ev.tap(); sleep(2); shot("event-1"); app.swipeUp(); sleep(1); shot("event-2")
            let close = app.buttons["閉じる"].firstMatch
            if close.exists { close.tap() } else { app.swipeDown(velocity: .fast) }
            sleep(1)
        }
        // 月
        let month = app.buttons.matching(NSPredicate(format: "label MATCHES %@", "[0-9]+月")).allElementsBoundByIndex.first { $0.isHittable }
        if let month { month.tap(); sleep(2); shot("month-1"); app.swipeUp(); sleep(1); shot("month-2") }
        // タスク
        app.tabBars.buttons["タスク"].tap(); sleep(2); shot("task-1")
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "朝の準備")).element(boundBy: 1)
        if row.exists { row.tap(); sleep(2); shot("taskdetail-1") }
    }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot()); a.name = name; a.lifetime = .keepAlways; add(a)
    }
}
