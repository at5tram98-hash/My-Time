import XCTest

/// バージョン10の確認：音の設定・ロックの切り替え・変換・ホーム・日付ごとの朝の工程
final class Claude10UITests: XCTestCase {
    private var app: XCUIApplication!
    override func setUp() { continueAfterFailure = false; app = XCUIApplication() }
    private func launch(_ args: [String]) {
        app.terminate()
        app.launchArguments = ["-inMemory", "-v4Fixture", "-resetTestPreferences"] + args
        app.launch(); XCTAssertTrue(app.wait(for: .runningForeground, timeout: 30)); sleep(3)
    }
    private func any(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }
    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot()); a.name = name; a.lifetime = .keepAlways; add(a)
    }
    private func reveal(_ e: XCUIElement) { for _ in 0..<6 where !(e.exists && e.isHittable) { app.swipeUp(velocity: .slow); usleep(400_000) } }

    func testSounds() {
        launch(["-tab", "more"])
        any("more.notice").exists ? any("more.notice").tap() : app.staticTexts["通知と音"].firstMatch.tap()
        sleep(1); reveal(any("more.sound")); any("more.sound").tap(); sleep(1); shot("v10-sound")
        any("sound.tone.wood").tap(); sleep(1)
        any("sound.tone.synth").tap(); sleep(1); shot("v10-sound-synth")
        reveal(any("sound.scene.class")); any("sound.scene.class").tap(); sleep(1); shot("v10-sound-rows")
    }
    /// 消音モードに従うのが既定で、起床だけ鳴らす設定は従うときだけ出る
    func testSilentSetting() {
        launch(["-tab", "more"])
        any("more.notice").exists ? any("more.notice").tap() : app.staticTexts["通知と音"].firstMatch.tap()
        sleep(1); reveal(any("more.sound")); any("more.sound").tap(); sleep(1); shot("v10-silent")
        let all = app.switches["sound.followsSilent"].firstMatch, wake = app.switches["sound.wakeBreaks"].firstMatch
        XCTAssertEqual(all.value as? String, "1"); XCTAssertEqual(wake.value as? String, "0")
        all.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap(); sleep(2); shot("v10-silent-off")
        XCTAssertEqual(all.value as? String, "0"); XCTAssertFalse(wake.exists)
    }
    func testLockToggle() {
        launch(["-tab", "calendar", "-route", "newEvent"])
        app.buttons["editor.page.alert"].tap(); sleep(2)
        let t = app.switches["editor.deviceControl"].firstMatch
        XCTAssertTrue(t.waitForExistence(timeout: 5))
        t.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap(); sleep(3); shot("v10-lock")
        XCTAssertEqual(t.value as? String, "1", "ロックがオンにならない")
        XCTAssertTrue(any("deviceControlLink").exists)
    }
    func testHomeAndMorningDay() {
        launch(["-tab", "home"]); app.swipeUp(); sleep(1); shot("v10-home-2")
        launch(["-tab", "tasks", "-route", "morning"]); shot("v10-morning")
        let row = app.staticTexts["日付を選んで工程を決める"].firstMatch
        reveal(row); row.tap(); sleep(1); shot("v10-morning-day")
        any("morning.day.1").tap(); sleep(1); shot("v10-morning-day1")
    }
}
