import XCTest

/// 公開前の見直し：主な画面を順に撮る（見た目の確認用。押す場所は画面の文字で探す）
final class ClaudeTourUITests: XCTestCase {
    let app = XCUIApplication()
    override func setUp() { continueAfterFailure = true }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot()); a.name = name; a.lifetime = .keepAlways; add(a)
    }
    private func launch(_ extra: [String], dark: Bool = false) {
        app.terminate()
        app.launchArguments = ["-inMemory", "-v4Fixture", "-resetTestPreferences", "-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP"] + extra
        app.launch(); sleep(4)
    }

    func testTourCalendar() {
        for mode in ["day", "week", "month", "list"] {
            launch(["-tab", "calendar", "-calendarMode", mode]); shot("cal-\(mode)")
        }
        launch(["-tab", "tasks"]); shot("tasks")
        app.swipeUp(); sleep(1); shot("tasks-2")
        launch(["-tab", "more"]); shot("more")
        app.swipeUp(); sleep(1); shot("more-2")
    }

    func testTourDetails() {
        launch(["-tab", "calendar", "-calendarMode", "day"])
        // いちばん上の予定の札を開く
        let chip = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "ドイツ語")).firstMatch
        if chip.waitForExistence(timeout: 3) { chip.tap(); sleep(2); shot("event-detail"); app.swipeUp(); sleep(1); shot("event-detail-2") }
        launch(["-route", "newEvent"]); shot("new-event")
        app.swipeUp(); sleep(1); shot("new-event-2")
        launch(["-route", "newTask"]); shot("new-task")
        launch(["-route", "morning"]); shot("morning")
        launch(["-route", "belongings"]); shot("belongings")
    }

    /// 予定の詳細 → 詳細スケジュール（入っている予定で、プレビュー → 開く → ライト／ダーク）
    func testTourSubSchedule() {
        for dark in [false, true] {
            let tag = dark ? "dark" : "light"
            app.terminate()
            app.launchArguments = ["-inMemory", "-v4Fixture", "-resetTestPreferences", "-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP", "-route", "subSchedule"] + (dark ? ["-AppleInterfaceStyle", "Dark"] : [])
            app.launch(); sleep(4)
            shot("sub-\(tag)-0-detail")
            let preview = app.buttons.matching(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", "研究発表会", "から")).firstMatch
            guard preview.waitForExistence(timeout: 3) else { shot("no-preview"); continue }
            preview.tap(); sleep(2); shot("sub-\(tag)-1-open")
            app.swipeUp(); sleep(1); shot("sub-\(tag)-2-scrolled")
        }
    }
}
