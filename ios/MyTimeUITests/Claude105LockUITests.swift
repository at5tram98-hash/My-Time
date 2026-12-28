import XCTest

/// バージョン10.5の確認：カレンダーのロック（ロック中は動かない・作られない。詳細は開ける。解除すると元どおり）
final class Claude105LockUITests: XCTestCase {
    private var app: XCUIApplication!
    override func setUp() { continueAfterFailure = false; app = XCUIApplication() }
    private func launch(_ mode: String) {
        app.terminate()
        app.launchArguments = ["-inMemory", "-v4Fixture", "-resetTestPreferences", "-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP",
                               "-tab", "calendar", "-calendarMode", mode]
        app.launch(); XCTAssertTrue(app.wait(for: .runningForeground, timeout: 30)); sleep(3)
    }
    private var lock: XCUIElement { app.buttons["calendar.lock"].firstMatch }
    /// 時刻は札の読み上げに入っている（「予定 グローバル経済、10:30〜12:00」）
    private var event: XCUIElement { app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "予定 グローバル経済")).firstMatch }
    private var editor: XCUIElement { app.staticTexts.matching(NSPredicate(format: "label IN %@", ["新しい予定", "新しいタスク"])).firstMatch }
    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot()); a.name = name; a.lifetime = .keepAlways; add(a)
    }
    private func dragEvent() {
        let c = event.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        c.press(forDuration: 0.9, thenDragTo: c.withOffset(CGVector(dx: 0, dy: 70)), withVelocity: .slow, thenHoldForDuration: 0.3)
        sleep(2)
    }

    /// ロック中に札を長押しして動かしても、時刻は変わらない。押せば詳細は開く。解除すると動かせる
    func testLockedBlockDoesNotMove() {
        launch("day")
        XCTAssertTrue(event.waitForExistence(timeout: 10)); XCTAssertTrue(lock.exists)
        XCTAssertEqual(lock.value as? String, "オフ"); shot("v105-lock-off")
        let before = event.label
        lock.tap(); sleep(1); shot("v105-lock-on")
        XCTAssertEqual(lock.value as? String, "オン")
        dragEvent(); shot("v105-lock-dragged")
        XCTAssertEqual(event.label, before, "ロック中に時刻が変わった")
        event.tap()
        let close = app.buttons["閉じる"].firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 5), "ロック中に詳細が開かない")
        close.tap(); sleep(2)
        lock.tap(); sleep(1)
        XCTAssertEqual(lock.value as? String, "オフ")
        dragEvent(); shot("v105-lock-released")
        XCTAssertNotEqual(event.label, before, "解除しても動かせない")
    }

    /// ロック中は、日でも週でも、空いている所の長押しで作成画面が出ない
    func testLockedEmptyPressDoesNotCreate() {
        for mode in ["day", "week"] {
            launch(mode)
            XCTAssertTrue(lock.waitForExistence(timeout: 10))
            let empty = app.coordinate(withNormalizedOffset: CGVector(dx: 0.82, dy: 0.75))
            lock.tap(); sleep(1)
            empty.press(forDuration: 1.2); sleep(2); shot("v105-lock-empty-\(mode)")
            XCTAssertFalse(editor.exists, "ロック中に作成画面が出た（\(mode)）")
            lock.tap(); sleep(1)
            empty.press(forDuration: 1.2); sleep(2); shot("v105-unlock-empty-\(mode)")
            XCTAssertTrue(editor.waitForExistence(timeout: 5), "解除しても作成できない（\(mode)）")
        }
    }
}
