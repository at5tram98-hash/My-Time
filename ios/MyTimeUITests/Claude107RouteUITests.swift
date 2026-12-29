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
        let route = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "北大路へ")).firstMatch
        XCTAssertTrue(route.waitForExistence(timeout: 10)); shot("\(theme)-1-card")
        XCTAssertFalse(text("で降りる").exists)
        route.tap()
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
    func testSingleRide() {
        for (route, destination) in [("ride107", "四条河原町へ"), ("arrival107", "四条河原町で降りる")] {
            app.launchArguments = ["-inMemory", "-resetTestPreferences", "-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP", "-theme", "light", "-route", route]
            app.launch()
            let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", destination))
            XCTAssertTrue(row.firstMatch.waitForExistence(timeout: 12))
            // 半分の高さのシートの背後にあるカレンダーの予定は集計しない。
            let visible = row.allElementsBoundByIndex.filter { $0.isHittable }
            shot(route)
            XCTAssertEqual(visible.count, 1, visible.map { $0.debugDescription }.joined(separator: "\n"))
            for title in ["出発した", "着いた", "実行中の画面"] { XCTAssertFalse(app.buttons[title].exists) }
            if route == "ride107" {
                XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "で降りる")).firstMatch.exists)
            }
            app.terminate()
        }
    }

    func testLookLight() { look("light") }
    func testLookDark() { look("dark") }

    /// ほかの画面：予定の詳細の流れ・実行中の画面
    func testOtherScreens() {
        launch("subRoute", "light")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "北大路へ")).firstMatch.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["実行中の画面"].exists)
        shot("other-1-flow")
        app.staticTexts["四条で買い物"].firstMatch.press(forDuration: 0.8)
        XCTAssertTrue(app.buttons["runningDetail"].waitForExistence(timeout: 5))
        shot("other-2-running")
        app.swipeUp(); sleep(1); shot("other-3-running")
    }

    /// 何も無い所から：経路 → バスを足す → 地下鉄を足す → 追加 → 詳細スケジュールに出る
    func testAddRoute() {
        launch("subRouteNew", "light")
        let more = app.buttons["その他の操作"].firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: 10)); more.tap()
        app.buttons["項目を追加"].firstMatch.tap()
        app.buttons["詳細スケジュール"].firstMatch.tap()
        let add = app.buttons["経路を追加"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 5)); shot("add-0-empty")
        add.tap()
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

    func testMorningStop() { stop("morningRun107", choice: "中止して未着手に戻す") }
    func testRepeatedNightIntent() {
        launch("intent107", "dark")
        XCTAssertTrue(text("一時停止中").waitForExistence(timeout: 20))
        shot("nightIntent")
    }
    func testNightRemove() { stop("nightRun107", choice: "今回だけ外す") }

    private func stop(_ route: String, choice: String) {
        launch(route, "light")
        let menu = app.buttons["準備の操作"].firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 15))
        shot(route)
        menu.tap()
        let button = app.buttons[choice].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 5))
        shot(route + "-options")
        button.tap()
        XCTAssertTrue(menu.waitForNonExistence(timeout: 8))
        shot(route + "-stopped")
    }

    func testCashAndWallet() {
        launch("cash107", "light")
        XCTAssertTrue(text("持っていく現金").waitForExistence(timeout: 15))
        XCTAssertTrue(text("1,500").exists)
        shot("cash-wallet")
    }
}
