import XCTest

/// 10.5：予定の「出発」の先（線の図・地図・移動時間・出発地）
final class Claude105TravelUITests: XCTestCase {
    let app = XCUIApplication()
    override func setUp() { continueAfterFailure = true }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot()); a.name = name; a.lifetime = .keepAlways; add(a)
    }
    private func drag(_ y0: CGFloat, _ y1: CGFloat) {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: y0)).press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: y1))); sleep(1)
    }
    private func element(_ id: String) -> XCUIElement { app.descendants(matching: .any).matching(identifier: id).firstMatch }

    func testDepartureScreen() {
        app.launchArguments = ["-inMemory", "-busyFixture", "-theme", "light", "-resetTestPreferences", "-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP", "-tab", "calendar", "-calendarMode", "list"]
        app.launch(); sleep(3)
        let shift = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "GU 勤務")).firstMatch
        for _ in 0..<8 where !shift.exists || !shift.isHittable || shift.frame.midY > app.frame.height * 0.75 { drag(0.7, 0.5) }
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: shift.frame.midX, dy: shift.frame.midY)).tap(); sleep(2)
        let row = app.staticTexts["出発"].firstMatch
        for _ in 0..<5 where !row.isHittable || row.frame.midY > app.frame.height * 0.82 { drag(0.75, 0.5) }
        guard row.exists else { return XCTFail("出発の札がない") }
        row.tap(); sleep(2); shot("departure-0")
        XCTAssertTrue(element("departure.flow").waitForExistence(timeout: 3), "線の図が出ていない")
        sleep(4); shot("departure-map")
        drag(0.8, 0.4); shot("departure-1")
        XCTAssertTrue(element("departure.minutes").exists); XCTAssertTrue(element("departure.origin").exists)
        element("departure.minutes").tap(); sleep(1); shot("departure-menu")
        app.buttons["45分"].firstMatch.tap(); sleep(1)
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "45分")).firstMatch.exists, "選んだ移動時間が出ていない")
        shot("departure-2")
    }
}
