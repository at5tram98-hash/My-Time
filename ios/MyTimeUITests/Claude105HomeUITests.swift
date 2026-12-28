import XCTest

/// 10.5：ホームのカードと、押した先（深い画面）・食事をその場で入れる・朝・数え下げの帯
final class Claude105HomeUITests: XCTestCase {
    private let app = XCUIApplication()
    override func setUp() { continueAfterFailure = true }
    private func launch(_ args: [String]) {
        app.terminate()
        app.launchArguments = ["-inMemory", "-resetTestPreferences", "-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP"] + args
        app.launch(); XCTAssertTrue(app.wait(for: .runningForeground, timeout: 30)); sleep(4)
    }
    private func any(_ id: String) -> XCUIElement { app.descendants(matching: .any).matching(identifier: id).firstMatch }
    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot()); a.name = name; a.lifetime = .keepAlways; add(a)
    }
    private func drag(_ from: CGFloat, _ to: CGFloat) {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.015, dy: from)).press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.015, dy: to))); usleep(700_000)
    }
    private func reveal(_ e: XCUIElement) { for _ in 0..<9 where !(e.exists && e.isHittable && e.frame.midY < app.frame.height * 0.8) { drag(0.7, 0.4) } }
    private func back() { app.navigationBars.buttons.firstMatch.tap(); sleep(1) }
    /// 押すとホームの中の画面へ進む（タブは変わらない）
    private func visit(_ id: String, _ name: String) {
        let e = any(id); reveal(e)
        guard e.exists else { return XCTFail("\(id) がない") }
        e.tap(); sleep(1); shot(name)
        XCTAssertTrue(app.tabBars.buttons["ホーム"].isSelected || !app.tabBars.firstMatch.exists, "\(id) でホームから離れた")
        back()
    }

    func testHomeCards() {
        launch(["-v4Fixture", "-theme", "light", "-tab", "home"]); shot("h-1")
        for i in 2...4 { drag(0.75, 0.2); shot("h-\(i)") }
    }
    func testHomeCardsBusyDark() {
        launch(["-busyFixture", "-theme", "dark", "-tab", "home"]); shot("hb-1")
        for i in 2...4 { drag(0.75, 0.2); shot("hb-\(i)") }
    }
    func testHomeDetails() {
        launch(["-v4Fixture", "-theme", "light", "-tab", "home"])
        visit("home.route.all", "d-route"); visit("dash.time", "d-time"); visit("home.meals", "d-meals")
        visit("home.prep", "d-prep"); visit("home.items", "d-items")
    }
    func testLeaveAndRemind() {
        launch(["-busyFixture", "-theme", "light", "-tab", "home"])
        visit("dash.event", "d-leave"); visit("home.pay", "d-pay"); app.terminate(); app.launch(); sleep(4)
        let r = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'home.remind.'")).firstMatch
        reveal(r); if r.exists { r.tap(); sleep(1); shot("d-remind"); back() }
        let head = any("home.meals"); reveal(head); head.press(forDuration: 1.1); sleep(1); shot("d-hold")
    }
    func testMorning105() {
        launch(["-v4Fixture", "-theme", "light", "-tab", "tasks", "-route", "morning"]); shot("m-1")
        drag(0.75, 0.2); shot("m-2"); drag(0.75, 0.2); shot("m-3")
    }
    /// 題名に「朝ごはん」と入れると、種類が朝ごはんになる
    func testMealTitle() {
        launch(["-v4Fixture", "-theme", "light", "-tab", "calendar", "-route", "newEvent"])
        let f = app.textFields.firstMatch; XCTAssertTrue(f.waitForExistence(timeout: 5)); f.tap(); f.typeText("朝ごはん"); sleep(2); shot("meal-title")
    }
}
