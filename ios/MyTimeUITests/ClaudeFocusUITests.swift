import XCTest

/// Device Control（集中モード）・My Work・Dashboard・30分の目盛り
final class ClaudeFocusUITests: XCTestCase {
    let app = XCUIApplication()
    override func setUp() { continueAfterFailure = true }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); a.name = name; a.lifetime = .keepAlways; add(a)
    }
    private func launch(_ extra: [String], reset: Bool = true, theme: String = "light") {
        app.terminate()
        app.launchArguments = ["-inMemory", "-busyFixture", "-theme", theme] + (reset ? ["-resetTestPreferences"] : []) + ["-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP"] + extra
        app.launch(); sleep(3)
    }
    private func any(_ id: String) -> XCUIElement { app.descendants(matching: .any).matching(identifier: id).firstMatch }

    /// 開始の時刻を過ぎて開く → 集中モードの画面 → 小さくする・戻す → 作業完了 → 記録
    func testFocusFlow() {
        launch(["-tab", "tasks", "-focusFixture"])
        let done = app.buttons["focusComplete"]
        XCTAssertTrue(done.waitForExistence(timeout: 25), "集中モードが始まらない"); sleep(1); shot("focus-cover")
        for word in ["緊急", "あとで", "やめる"] {
            XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", word)).firstMatch.exists, "解除のボタンがある：\(word)")
        }
        app.buttons["focusMinimize"].tap(); sleep(2); shot("focus-bar")
        XCTAssertTrue(any("focusBar").exists, "小さくしても続いていることが分からない")
        any("focusBar").tap(); sleep(2)
        done.tap(); sleep(1); shot("focus-confirm")
        app.buttons["完了して制限を解除"].firstMatch.tap(); sleep(3); shot("focus-after")
        XCTAssertFalse(done.exists); XCTAssertFalse(any("focusBar").exists)
    }
    /// 途中でアプリを終えても、開き直すと続きから
    func testFocusRestores() {
        launch(["-tab", "tasks", "-focusFixture"])
        XCTAssertTrue(app.buttons["focusComplete"].waitForExistence(timeout: 25))
        launch(["-tab", "tasks", "-focusFixture"], reset: false)
        XCTAssertTrue(app.buttons["focusComplete"].waitForExistence(timeout: 25), "開き直したら消えた"); shot("focus-restored")
        app.buttons["focusComplete"].tap(); app.buttons["完了して制限を解除"].firstMatch.tap(); sleep(2)
        launch(["-tab", "tasks", "-route", "deviceControl"], reset: false)
        shot("device-control")
        for _ in 0..<5 where !any("focusRecords").isHittable { app.swipeUp(velocity: .slow); usleep(400_000) }
        any("focusRecords").tap(); sleep(1); shot("focus-records")
    }
    func testDeviceControlSettings() {
        launch(["-tab", "more"], theme: "dark")
        any("more.deviceControl").tap(); sleep(1); shot("device-dark")
        if any("focusPick").exists { any("focusPick").tap(); sleep(5); shot("device-pick") }
    }
    func testMyWork() {
        launch(["-tab", "tasks"]); shot("mywork-light")
        XCTAssertTrue(app.staticTexts["My Work"].exists)
        any("flow.next").tap(); sleep(2); shot("mywork-next")
        launch(["-tab", "tasks"], theme: "dark"); shot("mywork-dark")
    }
    /// 日付の長押しで Dashboard（1日・3日）。ふつうに押したときは今までどおり
    func testDashboard() {
        launch(["-tab", "calendar", "-calendarMode", "day"]); shot("day-0")
        let today = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "今日")).firstMatch
        let strip = app.buttons.matching(NSPredicate(format: "label ENDSWITH %@", "、今日")).firstMatch
        (strip.exists ? strip : today).press(forDuration: 0.8); sleep(2); shot("dash-day")
        XCTAssertTrue(app.staticTexts["空き時間"].exists, "Dashboard が開かない")
        // 遅れたタスク・実行中があるときは、予定ではなくそれが一番上に出る
        let head = any("dash.event").exists ? any("dash.event") : any("dash.focus")
        head.tap(); sleep(2); shot("dash-event")
        launch(["-tab", "calendar", "-calendarMode", "week"]); shot("week-0")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.55, dy: 0.155)).press(forDuration: 0.8); sleep(2); shot("dash-week")
        XCTAssertTrue(app.staticTexts["空き時間"].exists, "3日表示で開かない")
    }
    func testHalfHours() {
        launch(["-tab", "calendar", "-calendarMode", "day"])
        app.pinch(withScale: 1.7, velocity: 1.2); sleep(1); shot("half-day")
        launch(["-tab", "calendar", "-calendarMode", "week"])
        app.pinch(withScale: 1.7, velocity: 1.2); sleep(1); shot("half-week")
    }
    /// 作成画面：オンにすると「制限するアプリ」が出て、設定へ進んで戻れる
    func testEditorToggle() {
        launch(["-tab", "calendar", "-route", "newEvent"])
        app.buttons["editor.page.alert"].tap(); sleep(1)
        let t = app.switches["editor.deviceControl"].firstMatch
        for _ in 0..<6 where !t.exists || t.frame.midY > app.frame.height * 0.7 { app.swipeUp(velocity: .slow); usleep(400_000) }
        XCTAssertTrue(t.exists); t.switches.firstMatch.exists ? t.switches.firstMatch.tap() : t.tap()
        sleep(3); shot("editor-on")
        let sb = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for _ in 0..<2 { let ok = sb.buttons.matching(NSPredicate(format: "label IN %@", ["許可", "Allow", "続ける", "Continue"])).firstMatch; if ok.exists { ok.tap(); sleep(3); shot("editor-allow") } }
        any("deviceControlLink").tap(); sleep(2); shot("editor-link")
    }
    /// 自分で朝を始めたときは、あとから集中モードの画面で止めない
    func testManualMorningIsNotBlocked() {
        launch(["-tab", "tasks", "-route", "morning"])
        let b = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "始める")).firstMatch
        XCTAssertTrue(b.waitForExistence(timeout: 8)); b.tap(); sleep(3); shot("morning-manual")
        XCTAssertFalse(app.buttons["focusComplete"].exists)
    }
    /// 夜の準備の集中モード：始める時刻（既定 22:00）を過ぎていれば出て、「工程を進める」で夜の実行へ。制限は続く
    func testNightFocus() throws {
        guard Calendar.current.component(.hour, from: Date()) >= 22 else { throw XCTSkip("22時より前は始まらない") }
        launch(["-tab", "tasks", "-route", "deviceControl", "-focus.activatedAt", "1"])
        let t = app.switches.matching(NSPredicate(format: "label CONTAINS %@", "夜の準備")).firstMatch
        XCTAssertTrue(t.waitForExistence(timeout: 8))
        t.switches.firstMatch.exists ? t.switches.firstMatch.tap() : t.tap()
        let steps = app.buttons["focusSteps"]
        XCTAssertTrue(steps.waitForExistence(timeout: 30), "夜の集中モードが始まらない"); sleep(1); shot("night-cover")
        steps.tap(); sleep(3); shot("night-run")
        XCTAssertTrue(any("focusBar").exists, "工程へ進んだら制限が消えた")
    }
    /// 集中しているタスクを一覧で完了しても、集中モードが残らない
    func testFinishedElsewhere() {
        launch(["-tab", "tasks", "-focusFixture"])
        XCTAssertTrue(app.buttons["focusMinimize"].waitForExistence(timeout: 25)); app.buttons["focusMinimize"].tap(); sleep(2)
        // 帯・集中のタイルではなく、一覧の行（題名だけの文字で、上の帯より下）
        let same = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "ゼミの発表資料を仕上げる"))
        func rowY() -> CGFloat? { same.allElementsBoundByIndex.map(\.frame).first { $0.minY > 200 && $0.midY < app.frame.height * 0.72 }?.midY }
        for _ in 0..<8 where rowY() == nil { app.swipeUp(velocity: .slow); usleep(600_000) }
        let y = rowY() ?? 0
        shot("elsewhere-0")
        XCTAssertGreaterThan(y, 0, "一覧に行がない")
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 41, dy: y)).tap()
        usleep(600_000); shot("elsewhere-1"); sleep(3); shot("elsewhere-2")
        XCTAssertFalse(any("focusBar").exists, "完了したのに集中モードが残った")
    }
    /// 開いている間に開始の時刻が来る：アラームが鳴り、集中モードが自動で始まる
    func testAlarmAndAutoStart() {
        launch(["-tab", "more", "-focusSoon"])
        any("more.deviceControl").tap(); sleep(1)
        let sb = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        if app.buttons["許可する"].exists { app.buttons["許可する"].tap(); sleep(2); shot("alarm-ask") }
        let ok = sb.buttons.matching(NSPredicate(format: "label IN %@", ["許可", "Allow"])).firstMatch
        if ok.exists { ok.tap(); sleep(2) }
        // 前に断ってあると設定アプリが開く。そこで「アラーム」をオンに
        let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
        if settings.wait(for: .runningForeground, timeout: 2) {
            sleep(4); shot("alarm-settings")
            let t = settings.switches.matching(NSPredicate(format: "label CONTAINS %@", "アラーム")).firstMatch
            if t.exists && (t.value as? String) == "0" { (t.switches.firstMatch.exists ? t.switches.firstMatch : t).tap(); sleep(1); shot("alarm-settings-on") }
            app.activate(); sleep(3)
        }
        shot("alarm-ready")
        XCUIDevice.shared.press(.home); sleep(2)
        for i in 0..<9 { sleep(10); if sb.buttons["開く"].exists || i == 8 { break } }
        shot("alarm-ring")
        if sb.buttons["開く"].exists { sb.buttons["開く"].tap() } else { app.activate() }
        XCTAssertTrue(app.buttons["focusComplete"].waitForExistence(timeout: 30), "時刻になっても始まらない"); shot("alarm-cover")
    }
    /// My Work：カードの中で工程を進める・今週のふり返り・並び順の設定を1回で通す
    func testMyWorkFlowAndReview() {
        launch(["-tab", "tasks", "-route", "night"])
        let start = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "始める")).firstMatch
        XCTAssertTrue(start.waitForExistence(timeout: 8)); start.tap(); sleep(2)
        // 夜の実行画面から一覧へ戻る
        for _ in 0..<2 where !any("flow.review").exists { app.navigationBars.buttons.firstMatch.tap(); sleep(1) }
        shot("w-run")
        let done = any("flow.complete")
        if done.exists { done.tap(); sleep(1); shot("w-step") } else { XCTFail("カードに完了がない") }
        any("flow.review").tap(); sleep(2); shot("w-review")
        any("review.prev").tap(); sleep(1); shot("w-review-prev")
        app.navigationBars.buttons.firstMatch.tap(); sleep(1)
        app.navigationBars.buttons.element(boundBy: 1).tap(); sleep(1); app.swipeUp(); sleep(1); shot("w-settings")
    }

    /// カードだけで夜を最後まで終え、ふり返りの丸からその日の記録を開く
    func testReviewDay() {
        launch(["-tab", "tasks", "-route", "night"])
        let start = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "始める")).firstMatch
        XCTAssertTrue(start.waitForExistence(timeout: 8)); start.tap(); sleep(2)
        for _ in 0..<2 where !any("flow.review").exists { app.navigationBars.buttons.firstMatch.tap(); sleep(1) }
        for _ in 0..<12 { let b = any("flow.complete"); if !b.exists { break }; b.tap(); usleep(500_000) }
        sleep(1); shot("r-done")
        any("flow.review").tap(); sleep(1); shot("r-week")
        let day = Calendar.current.component(.weekday, from: Date().addingTimeInterval(-6 * 3600)) - 1
        any("review.night.\(day)").tap(); sleep(2); shot("r-day")
        app.staticTexts["夜"].firstMatch.exists ? () : XCTFail("夜の記録がない")
    }

    /// 月の表示で過去の月へ移動し、一覧で未開始のタスクを完了する
    func testPastMonthAndListComplete() {
        launch(["-tab", "calendar", "-calendarMode", "month"])
        let c = Calendar(identifier: .gregorian), past = c.date(byAdding: .month, value: -1, to: Date())!
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.436, dy: 0.095)).tap(); sleep(1); shot("m-menu")
        let jump = app.buttons["日付を指定して移動"].firstMatch
        if jump.waitForExistence(timeout: 3) {
            jump.tap(); sleep(1)
            app.datePickers.firstMatch.swipeRight()
            sleep(1)
            let day = app.datePickers.staticTexts["15"].firstMatch
            day.exists ? day.tap() : app.datePickers.buttons.matching(NSPredicate(format: "label CONTAINS %@", "15日")).firstMatch.tap()
            app.buttons["移動"].firstMatch.tap(); sleep(2); shot("m-past")
            print("移動先", c.component(.month, from: past))
        } else { XCTFail("移動がない") }
        launch(["-tab", "calendar", "-calendarMode", "list"]); shot("l-0")
        let row = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "ドイツ語の課題")).firstMatch
        if row.waitForExistence(timeout: 3) { row.swipeRight(velocity: .fast); sleep(1)
            let done = app.buttons["完了"].firstMatch; if done.exists { done.tap() }; sleep(1); shot("l-done") }
        XCTAssertFalse(app.alerts.firstMatch.exists)
    }

    /// 今日の流れ：「次」でない丸を押しても、準備は始まらず画面だけが開く
    func testFlowCircleOnlyOpens() {
        launch(["-tab", "tasks"])
        XCTAssertTrue(any("flow.night").waitForExistence(timeout: 5)); shot("f-0")
        // 時刻によって「次」が変わるので、始めるボタンに出ていない方を押す
        let id = app.buttons["flow.next"].label.contains("夜") ? "flow.morning" : "flow.night"
        any(id).tap(); sleep(2); shot("f-open")
        app.navigationBars.buttons.firstMatch.tap(); sleep(1); shot("f-back")
        XCTAssertFalse(app.staticTexts["進行中"].exists, "押しただけで始まっている")
    }

    /// 夜の準備を最後まで終えても、最後の工程へ戻れる
    func testNightReturnsToLastStep() {
        launch(["-tab", "tasks"])
        let start = app.buttons["flow.next"].firstMatch
        guard start.waitForExistence(timeout: 5), start.label.contains("夜") else { return }
        start.tap(); sleep(1)
        let back = app.buttons["最後の工程に戻る"].firstMatch
        let finish = app.buttons["夜の準備を完了"].firstMatch
        for _ in 0..<10 where !finish.exists { app.buttons["完了"].firstMatch.tap(); usleep(900_000) }
        finish.tap()
        XCTAssertTrue(back.waitForExistence(timeout: 3)); shot("n-end")
        back.tap(); sleep(1); shot("n-back")
        XCTAssertTrue(finish.exists)
    }

    /// なめらかさの目安：同じ操作をくり返したときにアプリが使う CPU 時間（少ないほど低電力モードでも引っかかりにくい）
    private func measureCPU(_ extra: [String], _ work: () -> Void) {
        launch(extra); sleep(3)
        let o = XCTMeasureOptions(); o.iterationCount = 3
        measure(metrics: [XCTCPUMetric(application: app)], options: o) { work() }
    }
    func testSmoothDay() { measureCPU(["-tab", "calendar", "-calendarMode", "day"]) {
        for _ in 0..<2 { app.swipeUp(velocity: .fast); app.swipeDown(velocity: .fast); app.swipeLeft(velocity: .fast); app.swipeRight(velocity: .fast) }
    } }
    func testSmoothMonth() { measureCPU(["-tab", "calendar", "-calendarMode", "month"]) {
        for _ in 0..<2 { app.swipeUp(velocity: .fast); app.swipeUp(velocity: .fast); app.swipeDown(velocity: .fast); app.swipeDown(velocity: .fast) }
    } }
    func testSmoothMyWork() { measureCPU(["-tab", "tasks"]) {
        for _ in 0..<2 { app.swipeUp(velocity: .fast); app.swipeUp(velocity: .fast); app.swipeDown(velocity: .fast); app.swipeDown(velocity: .fast) }
    } }
}
