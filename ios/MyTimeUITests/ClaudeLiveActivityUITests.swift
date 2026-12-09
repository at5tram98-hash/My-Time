import XCTest

/// Claude 担当：Live Activity・ダイナミックアイランドの表示の見本で、表示を確かめる（本物の Live Activity は始めない）
final class ClaudeLiveActivityUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-inMemory", "-resetTestPreferences", "-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP", "-tab", "more"]
    }

    func testPreviewShowsStagesAndNewLines() {
        app.launch()
        XCTAssertTrue(app.tabBars.buttons["その他"].waitForExistence(timeout: 20))
        app.tabBars.buttons["その他"].tap()
        let row = any("ロック画面の表示")
        for _ in 0..<10 where !(row.exists && row.isHittable) { app.swipeUp() }
        XCTAssertTrue(row.waitForExistence(timeout: 5), "ロック画面の表示が無い"); row.tap()
        let preview = any("表示の見本")
        for _ in 0..<8 where !(preview.exists && preview.isHittable) { app.swipeUp() }
        XCTAssertTrue(preview.waitForExistence(timeout: 5)); preview.tap()

        // 開始前：開いたダイナミックアイランドの見本と、授業の「次の授業」
        XCTAssertTrue(any("開いたダイナミックアイランドの見本").waitForExistence(timeout: 5))
        XCTAssertTrue(any("統計学 13:15・4104").waitForExistence(timeout: 5), "次の授業の行が無い")
        XCTAssertTrue(any("小テストあり").exists, "小テストの札が無い")
        capture("la-before-top")
        // 朝：スキップの数
        for _ in 0..<4 where !any("スキップ1").exists { app.swipeUp() }
        XCTAssertTrue(any("スキップ1").exists, "朝のスキップの数が無い")
        capture("la-before-morning")

        // 終了：終わった時刻
        for _ in 0..<6 { app.swipeDown() }
        tap(app.buttons["終了"])
        XCTAssertTrue(any("に終わりました").waitForExistence(timeout: 5), "終わった時刻が無い")
        XCTAssertFalse(any("小テストあり").exists, "終わった後も小テストの札が出ている")
        XCTAssertFalse(any("統計学 13:15・4104").exists, "終わった後も次の授業が出ている")
        capture("la-ended-top")

        // 進行中
        tap(app.buttons["進行中"])
        sleep(1)
        capture("la-active-top")
    }

    private func any(_ text: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    private func tap(_ e: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(e.waitForExistence(timeout: 8), "見つからない：\(e)", file: file, line: line)
        e.tap()
    }

    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
