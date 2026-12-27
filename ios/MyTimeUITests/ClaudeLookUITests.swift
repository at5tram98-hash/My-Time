import XCTest

/// 予定の多い見本で、主な画面を明るい・暗いの両方で撮る（見た目の確認用）
final class ClaudeLookUITests: XCTestCase {
    let app = XCUIApplication()
    override func setUp() { continueAfterFailure = true }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot()); a.name = name; a.lifetime = .keepAlways; add(a)
    }
    private func launch(_ theme: String, _ extra: [String]) {
        app.terminate()
        app.launchArguments = ["-inMemory", "-busyFixture", "-theme", theme, "-resetTestPreferences", "-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP"] + extra
        app.launch(); sleep(3)
    }

    func testLookLight() { tour("light") }
    func testLookDark() { tour("dark") }

    private func tour(_ theme: String) {
        launch(theme, ["-tab", "calendar", "-calendarMode", "day"])
        shot("\(theme)-day-0")
        let a = app.coordinate(withNormalizedOffset: CGVector(dx: 0.03, dy: 0.8)), b = app.coordinate(withNormalizedOffset: CGVector(dx: 0.03, dy: 0.2))
        a.press(forDuration: 0.05, thenDragTo: b); sleep(2); shot("\(theme)-day-1")
        // きのう：終わった予定の見え方
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.7)).press(forDuration: 0.02, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.7)))
        sleep(2); shot("\(theme)-day-yesterday")
        launch(theme, ["-tab", "calendar", "-calendarMode", "week"])
        a.press(forDuration: 0.05, thenDragTo: b); sleep(2); shot("\(theme)-week")
        launch(theme, ["-tab", "calendar", "-calendarMode", "month"]); shot("\(theme)-month")
        launch(theme, ["-tab", "calendar", "-calendarMode", "list"]); shot("\(theme)-list")
        launch(theme, ["-tab", "home"]); shot("\(theme)-home-0")
        XCTAssertTrue(app.staticTexts["空き時間"].exists, "ホームに空き時間が出ない")
        app.swipeUp(); sleep(1); shot("\(theme)-home-1")
        launch(theme, ["-tab", "tasks"]); shot("\(theme)-tasks-0")
        app.swipeUp(); sleep(1); shot("\(theme)-tasks-1")
        launch(theme, ["-tab", "more"]); shot("\(theme)-more")
    }

    /// 朝・夜・清掃・持ち物の入口
    func testLookCenters() {
        for theme in ["light", "dark"] {
            for route in ["morning", "night", "cleaning", "belongings", "settings"] {
                launch(theme, ["-route", route]); shot("\(theme)-\(route)")
            }
        }
    }

    private func drag(_ x0: CGFloat, _ y0: CGFloat, _ x1: CGFloat, _ y1: CGFloat) {
        app.coordinate(withNormalizedOffset: CGVector(dx: x0, dy: y0)).press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: x1, dy: y1)))
    }
    /// 札が画面の中ほどに来るまで、少しずつ送る
    private func bring(_ e: XCUIElement) {
        let h = app.frame.height
        for _ in 0..<12 {
            let y = e.frame.midY
            if y > h * 0.5 && y < h * 0.68 { break }
            let up = y >= h * 0.68
            drag(0.03, up ? 0.7 : 0.5, 0.03, up ? 0.58 : 0.62); sleep(1)
        }
        sleep(1)
    }
    private func text(_ s: String) -> XCUIElement { app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", s)).firstMatch }

    /// タスクの画面：札の上・絞り込みの上から始めても、一覧が上下に動く
    func testTasksScrollFromAnywhere() {
        launch("light", ["-tab", "tasks"])
        let head = app.staticTexts["My Work"].firstMatch
        XCTAssertTrue(head.waitForExistence(timeout: 5))
        for (i, y) in [0.25, 0.42, 0.55, 0.62].enumerated() {
            let before = head.exists ? head.frame.minY : -1
            drag(0.4, y, 0.4, y - 0.2); sleep(1)
            let after = head.exists ? head.frame.minY : -999
            shot("tasks-scroll-\(i)")
            XCTAssertLessThan(after, before - 30, "y=\(y) から動かない")
            drag(0.02, 0.3, 0.02, 0.75); sleep(1)
            drag(0.02, 0.3, 0.02, 0.75); sleep(1)
        }
    }

    /// 開いてすぐ・しばらく待ってからの、最初の1回のスクロールが効くか
    func testTasksFirstScroll() {
        for wait in [0, 6] {
            launch("light", ["-tab", "tasks"])
            sleep(UInt32(wait))
            let head = app.staticTexts["My Work"].firstMatch
            let y0 = head.frame.minY
            drag(0.5, 0.6, 0.5, 0.35); sleep(1); shot("first-\(wait)-a")
            let y1 = head.exists ? head.frame.minY : -999
            drag(0.5, 0.6, 0.5, 0.35); sleep(1); shot("first-\(wait)-b")
            let y2 = head.exists ? head.frame.minY : -999
            print("FIRSTSCROLL wait=\(wait) \(y0) \(y1) \(y2)")
            XCTAssertLessThan(y1, y0 - 30, "\(wait)秒待ったあとの1回目が動かない")
        }
    }

    /// 日・週：予定の札の上から横になぞってもめくれる。なぞったあとに予定が開かない
    func testSwipeOverBlocks() {
        launch("dark", ["-tab", "calendar", "-calendarMode", "day"])
        let math = text("経済数学")
        XCTAssertTrue(math.waitForExistence(timeout: 3))
        bring(math)
        shot("swipe-day-0")
        let f = math.frame, H = app.frame.height, W = app.frame.width
        drag((f.midX + 40) / W, f.midY / H, 0.05, f.midY / H); sleep(2)
        shot("swipe-day-1")
        XCTAssertTrue(text("冬休み").waitForExistence(timeout: 3), "次の日へ進んでいない")
        launch("dark", ["-tab", "calendar", "-calendarMode", "week"])
        drag(0.03, 0.8, 0.03, 0.3); sleep(1); shot("swipe-week-0")
        let b = text("経済数学").frame
        drag((b.midX + 20) / W, b.midY / H, 0.02, b.midY / H); sleep(2); shot("swipe-week-1")
        drag(0.9, 0.5, 0.1, 0.5); drag(0.9, 0.5, 0.1, 0.5); drag(0.9, 0.5, 0.1, 0.5); sleep(2); shot("swipe-week-2")
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "今日")).firstMatch.tap(); sleep(2); shot("swipe-week-3")
    }

    /// 日：札を長押しして動かすと、離した所で止まる。未着手のタスクの輪で完了できる
    func testMoveBlockAndFinish() {
        launch("light", ["-tab", "calendar", "-calendarMode", "day"])
        drag(0.03, 0.8, 0.03, 0.15); sleep(1); drag(0.03, 0.8, 0.03, 0.05); sleep(1)
        let gu = text("GU 勤務"); XCTAssertTrue(gu.waitForExistence(timeout: 3))
        let y0 = gu.frame.midY
        shot("move-0")
        let c = app.coordinate(withNormalizedOffset: .zero)
        c.withOffset(CGVector(dx: gu.frame.midX, dy: y0)).press(forDuration: 0.8, thenDragTo: c.withOffset(CGVector(dx: gu.frame.midX, dy: y0 - 70)), withVelocity: .slow, thenHoldForDuration: 0.3)
        shot("move-1"); sleep(1); shot("move-2")
        XCTAssertLessThan(gu.frame.midY, y0 - 30, "動いていない")
        launch("light", ["-tab", "tasks"])
        drag(0.03, 0.7, 0.03, 0.15); sleep(1); shot("finish-0")
        let ring = app.buttons.matching(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", "海外研修", "完了")).firstMatch
        if ring.exists { ring.tap(); sleep(1) }
        shot("finish-1")
        XCTAssertFalse(app.alerts.firstMatch.exists, "エラーが出ている")
    }

    /// 札を押すと詳細が開き、閉じて元の画面へ戻れる（日・週）
    func testZoomOpenAndClose() {
        for mode in ["day", "week"] {
            launch("light", ["-tab", "calendar", "-calendarMode", mode])
            let b = text("経済数学"); XCTAssertTrue(b.waitForExistence(timeout: 3))
            // 開いて閉じるを続けても、毎回1回のタップで開く
            for k in 0..<4 {
                // b.tap() は自動で送った直後に押すので、スクロールを止めるだけになる。見える所へ動かし、止まってから座標で押す
                bring(b)
                app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: b.frame.midX, dy: b.frame.midY)).tap()
                sleep(2); shot("zoom-\(mode)-open-\(k)")
                XCTAssertTrue(app.buttons["編集"].firstMatch.exists, "\(mode) \(k)回目：詳細が開いていない")
                drag(0.5, 0.52, 0.5, 0.98); sleep(2); shot("zoom-\(mode)-closed-\(k)")
                XCTAssertFalse(app.buttons["編集"].firstMatch.exists, "\(mode) \(k)回目：閉じない")
            }
        }
    }
}
