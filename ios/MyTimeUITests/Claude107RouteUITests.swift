import XCTest

/// 詳細スケジュールの経路：見る・直す・新しく入れる
final class Claude107RouteUITests: XCTestCase {
    let app = XCUIApplication()
    override func setUp() { continueAfterFailure = false }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot()); a.name = name; a.lifetime = .keepAlways; add(a)
    }
    private func launch(_ route: String, _ theme: String) {
        app.launchArguments = ["-inMemory", "-v4Fixture", "-resetTestPreferences", "-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP", "-theme", theme, "-route", route]
        app.launch()
    }
    private func text(_ s: String) -> XCUIElement { app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", s)).firstMatch }

    private func look(_ theme: String) {
        launch("subRoute", theme)
        let title = text("四条へ移動")
        XCTAssertTrue(title.waitForExistence(timeout: 10)); shot("\(theme)-1-card")
        app.staticTexts.matching(NSPredicate(format: "label == %@", "四条へ移動")).allElementsBoundByIndex.last?.tap()
        XCTAssertTrue(app.buttons["編集"].waitForExistence(timeout: 5)); sleep(5); shot("\(theme)-2-detail")
        app.swipeUp(); sleep(1); shot("\(theme)-3-detail")
        app.buttons["編集"].tap()
        XCTAssertTrue(app.buttons["route.swap"].waitForExistence(timeout: 5)); sleep(3); shot("\(theme)-4-edit")
        let badges = app.staticTexts.matching(NSPredicate(format: "label == %@", "竹田行き")).allElementsBoundByIndex
        if badges.last?.isHittable != true { app.swipeUp(); sleep(1) }
        app.staticTexts.matching(NSPredicate(format: "label == %@", "竹田行き")).allElementsBoundByIndex.last?.tap()
        XCTAssertTrue(app.buttons["完了"].waitForExistence(timeout: 5)); sleep(1); shot("\(theme)-5-leg")
        app.buttons["完了"].tap()
        XCTAssertTrue(app.buttons["保存"].waitForExistence(timeout: 5))
        app.buttons["保存"].tap()
        XCTAssertTrue(app.buttons["閉じる"].waitForExistence(timeout: 5))
        app.buttons["閉じる"].tap(); sleep(1)
        app.staticTexts["詳細スケジュール"].firstMatch.tap(); sleep(2); shot("\(theme)-6-grid")
    }
    func testLookLight() { look("light") }
    func testLookDark() { look("dark") }

    /// ほかの画面：予定の詳細の流れ・実行中の画面
    func testOtherScreens() {
        launch("subRoute", "light")
        XCTAssertTrue(text("四条へ移動").waitForExistence(timeout: 10))
        app.swipeUp(); sleep(1); shot("other-1-flow")
        app.swipeDown(); sleep(1)
        if !app.buttons["実行中の画面"].firstMatch.isHittable { app.swipeDown(); sleep(1) }
        app.buttons["実行中の画面"].firstMatch.tap(); sleep(3); shot("other-2-running")
        app.swipeUp(); sleep(1); shot("other-3-running")
    }

    /// 何も無い所から：経路 → バスを足す → 地下鉄を足す → 追加 → 詳細スケジュールに出る
    func testAddRoute() {
        launch("subRouteNew", "light")
        let tile = app.staticTexts["詳細スケジュール"].firstMatch
        XCTAssertTrue(tile.waitForExistence(timeout: 10))
        if !tile.isHittable { app.swipeUp() }
        tile.tap()
        XCTAssertTrue(app.buttons["sub.addRoute"].waitForExistence(timeout: 5)); shot("add-0-empty")
        app.buttons["sub.addRoute"].tap()
        XCTAssertTrue(app.buttons["route.add.bus"].waitForExistence(timeout: 5)); sleep(1); shot("add-1-new")
        app.buttons["route.add.bus"].tap()
        let line = app.textFields["系統（例：市バス46系統）"]
        XCTAssertTrue(line.waitForExistence(timeout: 5)); line.tap(); line.typeText("205"); shot("add-2-bus")
        app.buttons["完了"].tap()
        XCTAssertTrue(app.buttons["route.add.subway"].waitForExistence(timeout: 5)); sleep(1)
        app.buttons["route.add.subway"].tap()
        XCTAssertTrue(app.buttons["地下鉄烏丸線"].waitForExistence(timeout: 5)); app.buttons["地下鉄烏丸線"].tap(); sleep(1)
        app.buttons["国際会館"].firstMatch.tap(); shot("add-3-subway")
        app.buttons["完了"].tap(); sleep(1); shot("add-4-both")
        XCTAssertTrue(app.staticTexts["国際会館"].firstMatch.exists)
        app.navigationBars["経路を追加"].buttons["追加"].tap(); sleep(2); shot("add-5-grid")
        XCTAssertTrue(text("移動").exists)
    }
}
