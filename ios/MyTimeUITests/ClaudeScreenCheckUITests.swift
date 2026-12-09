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
        // 予定の枠だけを探す（持ち物の案内など、同じ名前を含むほかの部品を押さない）
        let event = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "予定 ドイツ語基礎")).firstMatch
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

    /// UI-076：検索の結果は、まだ終わっていないものが先（済んだものは下）。見本データは時刻で変わるので、結果の並びそのもので確かめる
    func testSearchPutsUnfinishedFirst() throws {
        app.launchArguments += ["-tab", "tasks"]
        app.launch()
        let field = app.textFields["タスクを検索"]
        XCTAssertTrue(field.waitForExistence(timeout: 20))
        for _ in 0..<3 where app.keyboards.count == 0 { field.tap(); _ = app.keyboards.firstMatch.waitForExistence(timeout: 3) }
        field.typeText("の")
        sleep(1)
        capture("search-results")
        // 結果の行：済んだものは「未完了に戻す」の操作を持つ。行の上下の位置で、済んだ行が未完了の行より上に無いこと
        let rows = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "の")).allElementsBoundByIndex.filter { $0.frame.minY > 200 && $0.frame.height > 10 && $0.frame.maxY < field.frame.minY }
        let undo = app.buttons.matching(NSPredicate(format: "label == %@", "未完了に戻す")).allElementsBoundByIndex.map(\.frame.midY)
        let done = rows.filter { r in undo.contains { abs($0 - r.frame.midY) < 30 } }
        let open = rows.filter { r in !undo.contains { abs($0 - r.frame.midY) < 30 } }
        guard let firstDone = done.map(\.frame.minY).min(), let lastOpen = open.map(\.frame.minY).max() else {
            throw XCTSkip("見本データに、未完了と済んだものの両方に当たるタスクが今の時刻では無い")
        }
        XCTAssertLessThan(lastOpen, firstDone, "済んだタスクが未完了のタスクより上にある")
    }

    /// UI-081：選んでいる途中で絞り込みを変えたら、見出しの数は見えているものだけになる（見えないものをまとめて操作しない）
    func testSelectionDropsHiddenTasks() throws {
        app.launchArguments += ["-tab", "tasks"]
        app.launch()
        tap(app.buttons["並びとまとめ方"], timeout: 20)
        tap(app.buttons["選択"])
        tap(chip("今日"))
        tap(app.buttons["すべて選ぶ"])
        let n = selectedCount()
        guard n > 0 else { throw XCTSkip("今の時刻の見本データでは「今日」のタスクが無い") }
        capture("selection-today-all")
        tap(chip("未完了"))
        sleep(1)
        let m = chipCount("未完了")
        capture("selection-after-filter")
        XCTAssertLessThanOrEqual(selectedCount(), m, "見えていないタスクが選択の数に残っている")
    }

    private func selectedCount() -> Int {
        let t = app.staticTexts.matching(NSPredicate(format: "label ENDSWITH %@", "件を選択")).firstMatch
        guard t.waitForExistence(timeout: 3) else { return 0 }
        return Int(t.label.replacingOccurrences(of: "件を選択", with: "")) ?? 0
    }

    private func chipCount(_ name: String) -> Int {
        let label = chip(name).label
        return Int(label.components(separatedBy: CharacterSet.decimalDigits.inverted).joined()) ?? 0
    }

    // MARK: - 補助

    private func tap(_ e: XCUIElement, timeout: TimeInterval = 8, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(e.waitForExistence(timeout: timeout), "見つからない：\(e)", file: file, line: line)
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
