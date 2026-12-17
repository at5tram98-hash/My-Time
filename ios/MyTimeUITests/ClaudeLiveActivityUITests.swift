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
        let preview = app.buttons["表示の見本（9種類）"]
        for i in 0..<16 where !(preview.exists && preview.isHittable) { app.swipeUp(velocity: i < 8 ? .default : .slow) }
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

    /// 本物の照合：見本データの授業中に、Live Activity の中身へ「次の授業」と教室の短い表示が入る
    func testReconcileFillsNextClassAndRoom() {
        app.launchArguments += ["-v4Fixture"]
        app.launch()
        XCTAssertTrue(app.tabBars.buttons["その他"].waitForExistence(timeout: 20))
        app.tabBars.buttons["その他"].tap()
        let row = any("ロック画面の表示")
        for _ in 0..<10 where !(row.exists && row.isHittable) { app.swipeUp() }
        XCTAssertTrue(row.waitForExistence(timeout: 5)); row.tap()
        // 2.5：授業は始まるまで。見本の授業は15分前に始まっているので、まず出ていないこと
        let cls0 = any("授業：ドイツ語基礎")
        reconcileOnce()
        capture("la-class-started-hidden")
        XCTAssertFalse(cls0.exists, "始まった授業が出たまま")
        // 「授業中・勤務中も出す」でこのカレンダーをオンにすると、終わるまで出る
        let section = any("授業中・勤務中も出す")
        for _ in 0..<10 where !(section.exists && section.isHittable) { edgeScroll(up: true) }
        let toggles = app.switches.allElementsBoundByIndex.filter { $0.frame.minY > section.frame.maxY }
        XCTAssertFalse(toggles.isEmpty, "カレンダーの切り替えが無い")
        toggles.first?.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        sleep(1)
        let reconcile = any("いま照合する")
        for _ in 0..<8 where !(reconcile.exists && reconcile.isHittable) { edgeScroll(up: true) }
        sleep(2)
        let cls = any("授業：ドイツ語基礎")
        // 設定の保存を待って、出るまで照合を押し直す（最大3回）
        for _ in 0..<3 where !cls.exists {
            for _ in 0..<8 where !(reconcile.exists && reconcile.isHittable) { edgeScroll(up: true) }
            tap(reconcile)
            sleep(2)
            for _ in 0..<6 where !cls.waitForExistence(timeout: 1) { edgeScroll(up: false) }
        }
        XCTAssertTrue(cls.waitForExistence(timeout: 10), "授業の Live Activity が出ていない")
        capture("la-reconcile")
        XCTAssertTrue(cls.label.contains("次:グローバル経済"), "次の授業が入っていない：\(cls.label)")
        XCTAssertTrue(cls.label.contains("左:12410"), "教室の短い表示が入っていない：\(cls.label)")
    }

    /// 朝の工程を1つスキップすると、Live Activity にスキップの数が入る
    func testMorningSkipCountReachesActivity() {
        app.launchArguments += ["-v4Fixture", "-route", "morning"]
        app.launch()
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "朝の準備を始める")).firstMatch, timeout: 20)
        tap(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "スキップ")).firstMatch)
        sleep(1)
        capture("la-morning-skip-app")
        openLiveSettings()
        let item = any("朝の準備：")
        reconcileUntil(item)
        capture("la-morning-skip")
        XCTAssertTrue(item.label.contains("スキップ:1"), item.label)
    }

    private func openLiveSettings() {
        for _ in 0..<3 where !app.tabBars.buttons["その他"].isHittable { app.navigationBars.buttons.firstMatch.tap() }
        tap(app.tabBars.buttons["その他"])
        let row = any("ロック画面の表示")
        for _ in 0..<10 where !(row.exists && row.isHittable) { app.swipeUp() }
        tap(row)
    }

    private func reconcileOnce() {
        let reconcile = any("いま照合する")
        for _ in 0..<8 where !(reconcile.exists && reconcile.isHittable) { edgeScroll(up: true) }
        if reconcile.exists { reconcile.tap() }
        sleep(2)
    }

    private func reconcileUntil(_ item: XCUIElement) {
        let reconcile = any("いま照合する")
        for _ in 0..<3 where !item.exists {
            for _ in 0..<8 where !(reconcile.exists && reconcile.isHittable) { edgeScroll(up: true) }
            if reconcile.exists { reconcile.tap() }
            sleep(2)
            for _ in 0..<6 where !item.waitForExistence(timeout: 1) { edgeScroll(up: false) }
        }
        XCTAssertTrue(item.exists, "Live Activity が出ていない")
    }

    /// 左の端をなぞってスクロール（スライダーに触れない）
    private func edgeScroll(up: Bool) {
        let a = app.coordinate(withNormalizedOffset: CGVector(dx: 0.03, dy: up ? 0.8 : 0.3))
        let b = app.coordinate(withNormalizedOffset: CGVector(dx: 0.03, dy: up ? 0.3 : 0.8))
        a.press(forDuration: 0.05, thenDragTo: b)
    }

    private func any(_ text: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    private func tap(_ e: XCUIElement, timeout: TimeInterval = 8, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(e.waitForExistence(timeout: timeout), "見つからない：\(e)", file: file, line: line)
        e.tap()
    }

    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
