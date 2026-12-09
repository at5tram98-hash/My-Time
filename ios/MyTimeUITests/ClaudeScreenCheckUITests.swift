import XCTest

/// Claude 担当分の画面確認（カレンダー・タスク・編集）。見本データだけで動かす
final class ClaudeScreenCheckUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-inMemory", "-resetTestPreferences", "-v4Fixture", "-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP"]
    }

    /// UI-072/073：終わる日を決めると、最後の回に印が付き、一覧の説明が「・M/dまで」になる
    func testRepeatUntilShowsLastOccurrenceAndDate() {
        app.launchArguments += ["-tab", "calendar"]
        app.launch()
        let event = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "ドイツ語基礎")).firstMatch
        XCTAssertTrue(event.waitForExistence(timeout: 20)); event.tap()
        tap(app.buttons["編集"])
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "繰り返し")).firstMatch)
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "毎月")).firstMatch)
        XCTAssertTrue(app.staticTexts["次の回"].waitForExistence(timeout: 5))
        let toggle = app.switches["終わる日を決める"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        for _ in 0..<4 where !toggle.isHittable { app.swipeUp() }
        flip(toggle)
        if toggle.value as? String != "1" { toggle.switches.firstMatch.exists ? toggle.switches.firstMatch.tap() : toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap() }
        if toggle.value as? String != "1" { toggle.swipeRight() }
        capture("repeat-toggle")
        XCTAssertEqual(toggle.value as? String, "1", "スイッチの枠：\(toggle.frame)")
        for _ in 0..<4 where !app.staticTexts["最後の回"].exists { app.swipeDown() }
        XCTAssertTrue(app.staticTexts["最後の回"].waitForExistence(timeout: 5))
        capture("repeat-until-last")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        let summary = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", "毎月・", "まで")).firstMatch
        XCTAssertTrue(summary.waitForExistence(timeout: 5), "繰り返しの説明に終わる日が出ていない")
        XCTAssertFalse(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "期限あり")).firstMatch.exists)
        capture("repeat-until-summary")
    }

    /// UI-076：検索の結果は、まだ終わっていないものが先（済んだものは下）
    func testSearchPutsUnfinishedFirst() {
        app.launchArguments += ["-tab", "tasks"]
        app.launch()
        let field = app.textFields["タスクを検索"]
        XCTAssertTrue(field.waitForExistence(timeout: 8)); field.tap()
        field.typeText("の")
        let open = app.buttons["朝の準備"].firstMatch
        let done = app.buttons["レポートの見直し"].firstMatch
        XCTAssertTrue(open.waitForExistence(timeout: 5))
        XCTAssertTrue(done.waitForExistence(timeout: 5))
        capture("search-unfinished-first")
        XCTAssertLessThan(open.frame.minY, done.frame.minY, "未完了の「朝の準備」が済んだものより下にある")
    }

    /// UI-081：選んでいる途中で絞り込みを変えたら、見えなくなったものは選択から外れる
    func testSelectionDropsHiddenTasks() {
        app.launchArguments += ["-tab", "tasks"]
        app.launch()
        tap(app.buttons["並びとまとめ方"])
        tap(app.buttons["選択"])
        tap(chip("今日"))
        tap(app.buttons["すべて選ぶ"])
        XCTAssertTrue(title("2件を選択").waitForExistence(timeout: 5))
        capture("selection-today-all")
        tap(chip("未完了"))
        let gone = NSPredicate(format: "exists == false")
        expectation(for: gone, evaluatedWith: title("2件を選択"))
        waitForExpectations(timeout: 5)
        XCTAssertTrue(title("1件を選択").exists || title("項目を選択").exists)
        capture("selection-after-filter")
    }

    // MARK: - 補助

    private func tap(_ e: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(e.waitForExistence(timeout: 5), "見つからない：\(e)", file: file, line: line)
        e.tap()
    }

    private func chip(_ name: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@ AND NOT (label BEGINSWITH %@) AND NOT (label BEGINSWITH %@)", name, name + "に", name + "へ")).firstMatch
    }

    private func title(_ text: String) -> XCUIElement {
        app.navigationBars.staticTexts[text].exists ? app.navigationBars.staticTexts[text] : app.staticTexts[text]
    }

    private func flip(_ toggle: XCUIElement) {
        if toggle.frame.width > 100 {
            toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.89, dy: 0.5)).tap()
        } else {
            toggle.tap()
        }
    }

    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
