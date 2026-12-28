import XCTest

/// 10.6：ホームの立体の世界（台を押す・長押し・1日の流れ・横に払う・終える）
final class Claude106WorldUITests: XCTestCase {
    private let app = XCUIApplication()
    private func any(_ id: String) -> XCUIElement { app.descendants(matching: .any).matching(identifier: id).firstMatch }
    private func shot(_ name: String) { let a = XCTAttachment(screenshot: app.screenshot()); a.name = name; a.lifetime = .keepAlways; add(a) }
    private func launch(_ scene: String, _ theme: String = "light") {
        app.launchArguments = ["-inMemory", "-resetTestPreferences", "-dayFixture", "-scene", scene, "-theme", theme, "-tab", "home", "-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP"]
        app.launch(); sleep(6)
    }

    func testWorld() {
        continueAfterFailure = true
        launch("nap")
        // 休憩は押さなくても始まっている
        XCTAssertTrue(app.buttons["休憩を終える"].waitForExistence(timeout: 5)); shot("w-home")
        XCTAssertTrue(any("home.stop.0").exists)
        // 横に払うと回って、離すと戻る
        let at = any("home.stop.0").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        at.press(forDuration: 0.05, thenDragTo: at.withOffset(CGVector(dx: -150, dy: 0)), withVelocity: .slow, thenHoldForDuration: 0.4); shot("w-turned"); sleep(1)
        // 長押し
        any("home.stop.1").press(forDuration: 1.0); sleep(1); shot("w-menu")
        XCTAssertTrue(app.buttons["編集"].exists); app.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.17)).tap(); sleep(2)
        // 縦のスクロールは、立体の上からでも動く
        let y = any("home.route.all").frame.minY
        at.press(forDuration: 0.02, thenDragTo: at.withOffset(CGVector(dx: 0, dy: -200))); sleep(1)
        XCTAssertLessThan(any("home.route.all").frame.minY, y - 40); shot("w-scrolled"); app.swipeDown(); sleep(1)
        // 台を押すと、その予定
        any("home.stop.1").tap(); sleep(2); shot("w-item")
        app.navigationBars.buttons.firstMatch.tap(); sleep(1)
        any("home.route.all").tap(); sleep(4); shot("w-day")
        app.swipeUp(velocity: .slow); sleep(2); shot("w-day2"); app.swipeUp(velocity: .slow); sleep(2); shot("w-day3")
        app.navigationBars.buttons.firstMatch.tap(); sleep(2)
        // 終えると、次の台へ進む
        app.buttons["休憩を終える"].tap(); sleep(1); shot("w-next1"); sleep(3); shot("w-next2")
        XCTAssertFalse(app.buttons["休憩を終える"].exists)
    }

    /// 押して開くと、実行中の画面でも同じ立体が動く
    func testRunning() {
        launch("assignment")
        any("home.stop.0").tap(); sleep(4); shot("wr-run")
        XCTAssertTrue(any("runningComplete").exists)
        any("runningMinimize").tap(); sleep(2); shot("wr-bar")
    }

    func testDark() { launch("assignment", "dark"); shot("wd-home"); any("home.route.all").tap(); sleep(4); shot("wd-day") }
}
