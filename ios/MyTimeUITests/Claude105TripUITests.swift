import XCTest

/// 10.5：移動中の表示（ホーム・全部の停留所・詳しい画面）と、着いた・まだ出ていないの操作
final class Claude105TripUITests: XCTestCase {
    private let app = XCUIApplication()
    private func any(_ id: String) -> XCUIElement { app.descendants(matching: .any).matching(identifier: id).firstMatch }
    private func shot(_ name: String) { let a = XCTAttachment(screenshot: app.screenshot()); a.name = name; a.lifetime = .keepAlways; add(a) }
    private func launch(_ theme: String) {
        app.launchArguments = ["-inMemory", "-resetTestPreferences", "-tripFixture", "-theme", theme, "-tab", "home", "-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP"]
        app.launch(); sleep(4)
    }
    private func drag(_ from: CGFloat, _ to: CGFloat) {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.015, dy: from)).press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.015, dy: to))); sleep(2)
    }

    func testTrip() {
        continueAfterFailure = true
        launch("light"); shot("t-1")
        XCTAssertTrue(any("home.trip").exists); XCTAssertTrue(any("dash.trip").exists)
        drag(0.75, 0.25); shot("t-2"); drag(0.25, 0.8)
        any("home.route.all").tap(); sleep(2); shot("t-route")
        any("route.trip").tap(); sleep(2); shot("t-detail")
        any("trip.held").tap(); sleep(2); shot("t-held")
        XCTAssertTrue(any("trip.left").exists, "まだ出ていないに戻る")
        any("trip.left").tap(); sleep(2)
        XCTAssertTrue(any("trip.arrived").exists, "押した時刻から移動中になる"); shot("t-left")
        any("trip.arrived").tap(); sleep(2); shot("t-arrived")
        app.navigationBars.buttons.firstMatch.tap(); sleep(1); app.navigationBars.buttons.firstMatch.tap(); sleep(2); shot("t-home-arrived")
        XCTAssertFalse(any("home.trip").exists)
    }
    func testTripDark() { launch("dark"); shot("td-1"); drag(0.75, 0.25); shot("td-2") }
}
