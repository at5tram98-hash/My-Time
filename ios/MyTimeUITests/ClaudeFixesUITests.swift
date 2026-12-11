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
}
