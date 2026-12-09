import XCTest

final class MyTimeDailyCentersUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-inMemory", "-v4Fixture", "-resetTestPreferences",
                               "-tab", "tasks", "-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP"]
        app.launch()
    }

    func testBelongingsChangesDayAndFiltersCheckedItems() {
        open("持ち物センター")
        XCTAssertTrue(app.navigationBars["持ち物センター"].waitForExistence(timeout: 6))
        let checked = app.segmentedControls.buttons["確認済み"]
        XCTAssertTrue(checked.waitForExistence(timeout: 6))
        checked.tap()
        XCTAssertTrue(app.staticTexts["確認済みの持ち物はありません"].waitForExistence(timeout: 5))
        app.buttons["明日"].tap()
        XCTAssertTrue(app.staticTexts["明日の持ち物"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.segmentedControls.buttons["すべて"].isSelected)
        app.navigationBars.buttons["日付を指定"].tap()
        XCTAssertTrue(app.navigationBars["確認する日"].waitForExistence(timeout: 5))
        app.navigationBars.buttons["キャンセル"].tap()
        XCTAssertTrue(app.staticTexts["明日の持ち物"].waitForExistence(timeout: 5))
    }

    func testFiveMinutePlanStartsOneCleaningItem() {
        open("清掃")
        let plan = app.buttons["cleaning.plan"]
        XCTAssertTrue(plan.waitForExistence(timeout: 6))
        plan.tap()
        let five = app.segmentedControls.buttons["5分"]
        XCTAssertTrue(five.waitForExistence(timeout: 5))
        five.tap()
        XCTAssertTrue(five.isSelected)
        XCTAssertTrue(app.staticTexts["1箇所・約5分"].waitForExistence(timeout: 5))
        app.navigationBars.buttons["開始"].tap()
        XCTAssertTrue(app.navigationBars["清掃中"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["0 / 1 箇所"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["途中で保存"].exists)
    }

    func testMorningChoiceStartsOneStepWithoutEditingTheTemplate() {
        open("朝")
        let choose = app.buttons["morning.chooseSteps"]
        XCTAssertTrue(choose.waitForExistence(timeout: 6))
        choose.tap()
        XCTAssertTrue(app.navigationBars["今朝の工程を選ぶ"].waitForExistence(timeout: 5))
        app.buttons["すべて外す"].tap()
        let start = app.buttons["morning.startSelected"]
        XCTAssertFalse(start.isEnabled)
        let first = app.switches.matching(NSPredicate(format: "identifier BEGINSWITH %@", "morning.choose.")).firstMatch
        XCTAssertTrue(first.isHittable)
        let offset = first.frame.width > 150 ? 0.85 : 0.5
        first.coordinate(withNormalizedOffset: CGVector(dx: offset, dy: 0.5)).tap()
        XCTAssertTrue(start.isEnabled)
        start.tap()
        XCTAssertTrue(app.navigationBars["朝の準備"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["全1工程中 1工程目"].waitForExistence(timeout: 5))
    }

    private func open(_ name: String) {
        let row = app.staticTexts[name].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        row.tap()
    }
}
