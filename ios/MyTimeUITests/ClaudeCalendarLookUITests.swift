import XCTest

/// Claude 担当：カレンダー・タスクの画面の見た目を撮る
final class ClaudeCalendarLookUITests: XCTestCase {
    func testCaptureCalendarAndTasks() {
        let app = XCUIApplication()
        app.launchArguments = ["-inMemory", "-v4Fixture", "-resetTestPreferences", "-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP", "-tab", "calendar"]
        app.launch()
        XCTAssertTrue(app.tabBars.buttons["カレンダー"].waitForExistence(timeout: 20))
        sleep(3)
        shot(app, "cal-1")
        app.swipeUp(); sleep(1); shot(app, "cal-2")
        app.tabBars.buttons["タスク"].tap(); sleep(2); shot(app, "task-1")
        app.swipeUp(); sleep(1); shot(app, "task-2")
    }

    private func shot(_ app: XCUIApplication, _ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot()); a.name = name; a.lifetime = .keepAlways; add(a)
    }
}
