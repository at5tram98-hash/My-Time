import XCTest

/// MyTime 2.5 の確認（iPhone 15 Pro シミュレーター）
final class Claude25UITests: XCTestCase {
    let app = XCUIApplication()

    override func setUp() {
        continueAfterFailure = true
        app.launchArguments = ["-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP", "-tab", "more"]
    }

    /// 時刻のバー（なぞると時間が変わる）を避けて、画面の下の方から上へなぞる
    private func scrollUp() {
        // キーボードが出ている間は、その上の見えている所をなぞる（送るとキーボードは閉じる）
        if app.keyboards.firstMatch.exists {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.5)).press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.25))); sleep(1)
            return
        }
        let a = app.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: 0.86))
        a.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: 0.3)))
        sleep(1)
    }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot()); a.name = name; a.lifetime = .keepAlways; add(a)
    }

    /// 通知を許可して、ホーム画面に戻る（このあと外から通知を送り、押して落ちないことを確かめる）
    func testGrantNotifications() {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        app.launch(); sleep(3)
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@ OR identifier CONTAINS %@", "設定", "gearshape")).firstMatch.tap()
        sleep(2)
        let t = app.switches["通知"].firstMatch
        if t.waitForExistence(timeout: 5) {
            if (t.value as? String) != "1" { t.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap() }
        }
        let allow = springboard.buttons["許可"]
        if allow.waitForExistence(timeout: 5) { allow.tap() }
        sleep(2); shot("notify-on")
        XCUIDevice.shared.press(.home); sleep(1)
    }

    /// 通知を押してアプリが落ちないこと（外から simctl push で「テスト」の通知を送る）
    func testTapNotificationDoesNotCrash() {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        app.launch(); sleep(3)
        XCUIDevice.shared.press(.home); sleep(1)
        let banner = springboard.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "押すとアプリを開きます")).firstMatch
        XCTAssertTrue(banner.waitForExistence(timeout: 60))
        banner.tap()
        sleep(4)
        shot("after-tap")
        XCTAssertEqual(app.state, .runningForeground)
        sleep(3)
        XCTAssertEqual(app.state, .runningForeground)
    }

    /// 保存の速さを測るための操作：予定を「中止にする」「中止をやめる」を6回（時間は app の記録 mytime.perf で見る）
    func testSaveTimingStrikeToggle() {
        app.launchArguments = ["-inMemory", "-v4Fixture", "-resetTestPreferences", "-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP", "-tab", "calendar"]
        var ev = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "予定 ドイツ語基礎")).firstMatch
        for _ in 0..<3 {
            app.launch()
            if ev.waitForExistence(timeout: 15) { break }
            app.terminate()
            ev = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "予定 ドイツ語基礎")).firstMatch
        }
        ev.tap(); sleep(2)
        for k in 0..<6 {
            app.buttons["その他の操作"].firstMatch.tap(); sleep(1)
            let b = app.buttons[k % 2 == 0 ? "中止にする" : "中止をやめる"].firstMatch
            if b.waitForExistence(timeout: 3) { b.tap() }
            sleep(2)
        }
        shot("strike-done")
    }

    /// 日の表示のスクロール：見出しが畳まれ、上に戻ると開く。あわせてスクロールの引っかかり（hitch）を測る
    func testDayScrollSmooth() {
        app.launchArguments = ["-inMemory", "-v4Fixture", "-resetTestPreferences", "-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP", "-tab", "calendar"]
        app.launch(); sleep(4)
        // 週の帯ではなく、時間軸の上でなぞる
        let mid = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7))
        let up = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3))
        shot("scroll-0")
        _ = (mid, up)
        let lane = app.descendants(matching: .any)["時間軸の空き"].firstMatch
        let sv = app.scrollViews.containing(.any, identifier: "時間軸の空き").firstMatch
        let target = sv.exists ? sv : lane
        target.swipeUp(); sleep(1); shot("scroll-folded")
        for _ in 0..<4 { target.swipeDown(velocity: .fast); usleep(300_000) }
        sleep(1); shot("scroll-top")
    }

    /// 夜がカレンダーに出て、押すと夜の詳細→始めると夜の準備の画面
    func testNightOnCalendar() {
        app.launchArguments = ["-inMemory", "-autoPlace", "-v4Fixture", "-resetTestPreferences", "-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP", "-tab", "calendar"]
        app.launch(); sleep(4)
        let block = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "夜の準備")).firstMatch
        for _ in 0..<6 where !block.isHittable { app.swipeUp(); usleep(400_000) }
        sleep(1); shot("night-cal")
        if block.exists { block.tap(); sleep(2); shot("night-detail") }
        let start = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "夜の準備を始める")).firstMatch
        if start.waitForExistence(timeout: 3) { start.tap(); sleep(3); shot("night-run") }
    }

    /// 授業の詳細：場所が空の授業は京都産業大学、出発は授業の移動時間
    func testClassPlaceDefaultsToKSU() {
        app.launchArguments = ["-inMemory", "-v4Fixture", "-resetTestPreferences", "-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP", "-tab", "calendar"]
        var ev = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "予定 グローバル経済")).firstMatch
        for _ in 0..<3 {
            app.launch()
            if ev.waitForExistence(timeout: 15) { break }
            app.terminate()
            ev = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "予定 グローバル経済")).firstMatch
        }
        ev.tap(); sleep(2)
        shot("class-0")
        app.swipeUp(); sleep(1); shot("class-1")
    }

    /// 朝の実行：一時停止→大きな「再開する」、スキップ→「取り消す」
    func testMorningPauseSkipUI() {
        app.launchArguments = ["-inMemory", "-v4Fixture", "-resetTestPreferences", "-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP", "-route", "morning"]
        app.launch(); sleep(4)
        let start = app.buttons["morning.start"]
        if start.waitForExistence(timeout: 6) { start.tap(); sleep(2) }
        shot("run-0")
        let pause = app.buttons["一時停止"]
        if pause.waitForExistence(timeout: 5) { pause.tap(); sleep(3); shot("run-paused") }
        XCTAssertTrue(app.buttons["再開する"].waitForExistence(timeout: 3))
        app.buttons["再開する"].tap(); sleep(1)
        app.buttons["スキップ"].tap(); usleep(600_000); shot("run-skipped")
        XCTAssertTrue(app.buttons["取り消す"].waitForExistence(timeout: 2))
        app.buttons["取り消す"].tap(); sleep(1); shot("run-undo")
    }

    /// 通知の既定：オン・「5分前と開始時刻」
    func testNotifyDefaults() {
        app.launchArguments = ["-inMemory", "-v4Fixture", "-resetTestPreferences", "-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP", "-autoPlace", "-tab", "tasks"]
        app.launch(); sleep(4)
        shot("tasks-list")
        app.buttons["その他"].firstMatch.tap(); sleep(2)
        // 通知は「その他 › 通知」の1か所（f59f706 から）
        app.buttons["more.notice"].tap(); sleep(1)
        let s = app.buttons["more.notify"]
        for _ in 0..<4 where !s.isHittable { app.swipeUp(); usleep(400_000) }
        shot("more"); s.tap(); sleep(2)
        let t = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "5分前")).firstMatch
        for _ in 0..<5 where !t.exists { app.swipeUp(); usleep(500_000) }
        shot("notify")
        XCTAssertTrue(t.exists)
    }

    /// My Clock：画面の下には何も出さない（数え下げはダイナミックアイランド）
    func testMyClock() {
        app.launchArguments = ["-inMemory", "-v4Fixture", "-resetTestPreferences", "-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP", "-tab", "calendar", "-myClockDemo"]
        app.launch(); sleep(15)
        shot("clock-none")
        XCTAssertFalse(app.buttons["myclock.small"].exists)
        XCTAssertFalse(app.buttons["myclock.action"].exists)
    }

    /// 新しいタスク：自動で開始のスイッチ
    func testAutoStartToggle() {
        app.launchArguments = ["-inMemory", "-v4Fixture", "-resetTestPreferences", "-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP", "-route", "newTask"]
        app.launch(); sleep(4)
        let close = app.buttons["editor.closeKeyboard"]
        if close.waitForExistence(timeout: 2) { close.tap(); sleep(1) }
        let sw = app.descendants(matching: .any)["editor.autoStart"]
        for _ in 0..<4 where !sw.isHittable { scrollUp() }
        shot("autostart-off")
        XCTAssertTrue(sw.exists)
        sw.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        sleep(1); shot("autostart-on")
    }

    /// Morning Assistant：始めると声で案内する（ログで確かめる）・設定に出る
    func testMorningAssistant() {
        app.launchArguments = ["-inMemory", "-v4Fixture", "-resetTestPreferences", "-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP", "-route", "morning"]
        app.launch(); sleep(4)
        let start = app.buttons["morning.start"]
        if start.waitForExistence(timeout: 6) { start.tap() }
        sleep(4); shot("assist-run")
    }

    /// 新しい予定・タスクの「場所と移動」：検索の画面と、場所を選んだ後の画面
    func testPlaceTravelScreens() {
        for kind in ["newEvent", "newTask"] {
            app.launchArguments = ["-inMemory", "-v4Fixture", "-resetTestPreferences", "-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP", "-route", kind]
            app.launch(); sleep(4)
            shot("\(kind)-0")
            let close = app.buttons["editor.closeKeyboard"]
            if close.waitForExistence(timeout: 2) { close.tap(); sleep(1); shot("\(kind)-kbclosed") }
            let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "場所と移動")).firstMatch
            for _ in 0..<5 where !row.isHittable { app.swipeUp(); usleep(400_000) }
            guard row.exists else { shot("\(kind)-norow"); app.terminate(); continue }
            row.tap(); sleep(2); shot("\(kind)-search")
            let ksu = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "京都産業大学")).firstMatch
            if ksu.waitForExistence(timeout: 3) { ksu.tap() } else {
                app.textFields.firstMatch.typeText("京都産業大学\n")
            }
            sleep(3); shot("\(kind)-chosen")
            app.swipeUp(); sleep(1); shot("\(kind)-chosen2")
            app.terminate()
        }
    }

    /// 種類を選ぶ画面：まとめた種類が消え、新しい種類が並ぶ。授業の「内容」
    func testTypePicker() {
        app.launchArguments = ["-inMemory", "-v4Fixture", "-resetTestPreferences", "-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP", "-route", "newEvent"]
        app.launch(); sleep(4)
        let close = app.buttons["editor.closeKeyboard"]
        if close.waitForExistence(timeout: 2) { close.tap(); sleep(1) }
        app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "種類")).firstMatch.tap(); sleep(2)
        shot("types-0")
        for k in 1...3 { app.swipeUp(); usleep(600_000); shot("types-\(k)") }
        let cls = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "大学の授業")).firstMatch
        for _ in 0..<6 where !cls.isHittable { app.swipeDown(); usleep(400_000) }
        cls.tap(); sleep(2)
        let special = app.buttons["専用"].firstMatch
        if special.waitForExistence(timeout: 3) { special.tap(); sleep(2) }
        shot("class-special")
    }

    /// 新しい予定の時刻のバー：ほかの予定の時間が線で出る（重なりはオレンジ）。月の表示に朝・夜が出ない
    func testSliderBusyAndMonth() {
        app.launchArguments = ["-inMemory", "-autoPlace", "-v4Fixture", "-resetTestPreferences", "-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP", "-route", "newEvent"]
        app.launch(); sleep(4)
        let close = app.buttons["editor.closeKeyboard"]
        if close.waitForExistence(timeout: 2) { close.tap(); sleep(1) }
        shot("slider-busy")
        app.terminate()
        app.launchArguments = ["-inMemory", "-autoPlace", "-v4Fixture", "-resetTestPreferences", "-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP", "-tab", "calendar", "-calendarMode", "month"]
        app.launch(); sleep(5)
        shot("month")
        XCTAssertFalse(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "夜の準備")).firstMatch.exists)
    }

    /// 月の表示のピンチ：広げると今日の週が高くなり、指の下（画面の中）に残る。縮めると低くなる
    func testMonthPinch() {
        app.launchArguments = ["-inMemory", "-v4Fixture", "-resetTestPreferences", "-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP", "-tab", "calendar", "-calendarMode", "month"]
        app.launch(); sleep(5)
        let today = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "、今日")).firstMatch
        XCTAssertTrue(today.waitForExistence(timeout: 5))
        let h0 = today.frame.height
        let scroll = app.scrollViews.firstMatch
        scroll.pinch(withScale: 2.2, velocity: 1.5); sleep(2)
        shot("month-pinch-out")
        let h1 = today.frame.height
        XCTAssertGreaterThan(h1, h0 + 20, "広げると行が高くなる")
        XCTAssertTrue(app.windows.firstMatch.frame.intersects(today.frame), "今日の週は画面に残る")
        scroll.pinch(withScale: 0.3, velocity: -1.5); sleep(2)
        shot("month-pinch-in")
        XCTAssertLessThan(today.frame.height, h1 - 20, "縮めると行が低くなる")
    }

    /// 公開の準備：「このアプリについて」にデータの扱いと許可。アカウントに準備中のログインが無い
    func testAboutAndAccount() {
        app.launchArguments = ["-inMemory", "-v4Fixture", "-resetTestPreferences", "-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP", "-tab", "more"]
        app.launch(); sleep(4)
        let about = app.buttons["more.about"]
        for _ in 0..<8 where !about.isHittable { app.swipeUp(); sleep(1) }
        about.tap(); sleep(2)
        shot("about-top")
        XCTAssertTrue(app.staticTexts["データの扱い"].exists || app.staticTexts["データはこの iPhone の中に"].exists)
        app.swipeUp(); sleep(1)
        shot("about-bottom")
        app.navigationBars.buttons.firstMatch.tap(); sleep(1)
        for _ in 0..<10 { app.swipeDown() }
        app.buttons["アカウント"].firstMatch.tap(); sleep(2)
        shot("account")
        XCTAssertFalse(app.buttons["Google でログイン"].exists, "準備中のログインは出さない")
    }

    /// 新しいタスク：時刻ありでは「見積時間」が無く、時刻を外すと「かかる時間」
    func testNoEstimate() {
        app.launchArguments = ["-inMemory", "-v4Fixture", "-resetTestPreferences", "-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP", "-route", "newTask"]
        app.launch(); sleep(4)
        let close = app.buttons["editor.closeKeyboard"]
        if close.waitForExistence(timeout: 2) { close.tap(); sleep(1) }
        app.swipeUp(); sleep(1); shot("task-time")
        XCTAssertFalse(app.staticTexts["見積時間"].exists)
        for _ in 0..<3 { app.swipeDown(); usleep(400_000) }
        let t = app.switches.matching(NSPredicate(format: "label CONTAINS %@", "時刻")).firstMatch
        shot("before-toggle")
        _ = t
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.83, dy: 537.0 / 760.0)).tap()
        sleep(1)
        app.swipeUp(); sleep(1); shot("task-notime")
        XCTAssertTrue(app.staticTexts["かかる時間"].exists)
    }

    /// 繰り返しの予定の中止：「この回以降を中止」
    func testStrikeFrom() {
        app.launchArguments = ["-inMemory", "-v4Fixture", "-resetTestPreferences", "-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP", "-route", "recurEvent"]
        app.launch(); sleep(4)
        shot("recur-0")
        app.buttons["その他の操作"].firstMatch.tap(); sleep(1)
        app.buttons["中止にする"].firstMatch.tap(); sleep(1)
        shot("recur-dialog")
        let from = app.buttons["この回以降を中止"].firstMatch
        XCTAssertTrue(from.waitForExistence(timeout: 3))
        from.tap(); sleep(2)
        shot("recur-struck")
    }

    /// 持ち物センター：いつもの／今回だけ、今回だけの追加、持ち物の管理（毎日・勤務先・授業ごと）、カレンダーの朝 → 持ち物チェック
    func testBelongingsCenter25() {
        app.launchArguments = ["-inMemory", "-autoPlace", "-v4Fixture", "-resetTestPreferences", "-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP", "-route", "belongings"]
        app.launch(); sleep(4)
        shot("bag-0")
        let add = app.textFields["belongings.addOnce"]
        XCTAssertTrue(app.descendants(matching: .any)["belongings.center"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.staticTexts["ドイツ語基礎"].exists, "今日の授業のまとまり")
        XCTAssertTrue(app.staticTexts["ノート"].exists || { app.swipeUp(); return app.staticTexts["ノート"].exists }(), "授業の持ち物")
        for _ in 0..<4 where !add.isHittable { app.swipeUp(); sleep(1) }
        shot("bag-scrolled")
        XCTAssertTrue(add.waitForExistence(timeout: 4))
        add.tap(); add.typeText("折りたたみ傘\n"); sleep(1)
        shot("bag-once")
        XCTAssertTrue(app.staticTexts["折りたたみ傘"].exists)
        add.typeText("\n"); sleep(1)
        let first = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "belongings.item.")).firstMatch
        first.tap(); sleep(1); shot("bag-checked")
        app.swipeUp(); app.swipeUp(); sleep(1)
        shot("bag-bottom")
        let manage = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "いつもの持ち物")).firstMatch
        XCTAssertTrue(manage.waitForExistence(timeout: 3))
        manage.tap(); sleep(2); shot("bag-settings")
        XCTAssertTrue(app.staticTexts["授業すべて"].exists)
        app.terminate()
        app.launchArguments = ["-inMemory", "-autoPlace", "-v4Fixture", "-resetTestPreferences", "-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP", "-tab", "calendar"]
        app.launch(); sleep(5)
        shot("bag-calendar")
        let m = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "持ち物チェック")).firstMatch
        XCTAssertTrue(m.exists, "カレンダーの朝の札に「→ 持ち物チェック」")
    }

    /// カレンダー：朝の準備をしたら、予定の朝と実際の朝が二重にならない（実際の1枚だけ）
    func testMorningNotDoubled() {
        app.launchArguments = ["-inMemory", "-v4Fixture", "-morningDoneFixture", "-resetTestPreferences", "-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP", "-tab", "calendar"]
        app.launch(); sleep(5)
        // 朝を終えると持ち物チェックが開く。閉じてからカレンダーを見る
        let close = app.buttons["閉じる"].firstMatch
        if close.waitForExistence(timeout: 3) { close.tap(); sleep(1) }
        for _ in 0..<3 { app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55)).press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9))); sleep(1) }
        shot("morning-once")
        let lines = app.debugDescription.split(separator: "\n").filter { $0.contains("朝の準備") && $0.contains("Button,") }
        print("MORNING BLOCKS:", lines)
        XCTAssertEqual(lines.count, 1, "朝の札は1枚：\(lines)")
    }

    /// 階層：カレンダーの札を長押し → 小さなカード → 持ち物を確認（さらに詳しく）。持ち物センターの見出しを長押し → メニュー
    func testQuickLookHierarchy() {
        app.launchArguments = ["-inMemory", "-v4Fixture", "-resetTestPreferences", "-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP", "-tab", "calendar"]
        app.launch(); sleep(5)
        let block = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "ドイツ語基礎")).firstMatch
        XCTAssertTrue(block.waitForExistence(timeout: 5))
        block.press(forDuration: 0.9); sleep(2)
        shot("ql-card")
        XCTAssertTrue(app.buttons["詳しく見る"].waitForExistence(timeout: 3), "長押しのカード")
        let bag = app.buttons["持ち物を確認"].firstMatch
        XCTAssertTrue(bag.exists)
        bag.tap(); sleep(2); shot("ql-bag")
        XCTAssertTrue(app.staticTexts["ノート"].exists, "カードからさらに詳しく：この授業の持ち物")
        app.terminate()
        app.launchArguments = ["-inMemory", "-v4Fixture", "-resetTestPreferences", "-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP", "-route", "belongings"]
        app.launch(); sleep(4)
        let head = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "ドイツ語基礎")).firstMatch
        for _ in 0..<3 where !head.isHittable { scrollUp() }
        head.press(forDuration: 1.0); sleep(2)
        shot("ql-group-menu")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "予定を開く")).firstMatch.exists, "見出しの長押しメニュー")
    }

    /// ふつうの予定もダイナミックアイランドに：10分後のランチが「表示」に入る
    func testLiveEventShows() {
        app.launchArguments = ["-inMemory", "-liveEventFixture", "-resetTestPreferences", "-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP", "-tab", "more"]
        app.launch(); sleep(4)
        app.buttons["more.notice"].tap(); sleep(1)
        let live = app.staticTexts["ロック画面の表示"].firstMatch
        for _ in 0..<8 where !live.isHittable { app.swipeUp(); sleep(1) }
        live.tap(); sleep(2)
        app.buttons["live.status"].tap(); sleep(1)
        let reconcile = app.buttons["live.reconcile"]
        for _ in 0..<10 where !reconcile.isHittable { app.swipeUp(); sleep(1) }
        reconcile.tap(); sleep(3)
        shot("live-state")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "表示 1件")).firstMatch.exists, "ふつうの予定が表示に入る")
        XCUIDevice.shared.press(.home); sleep(3)
        shot("live-home")
    }

    /// 同じ機能を1か所に：持ち物の管理・通知・移動と通学
    func testOneHomePerFeature() {
        app.launchArguments = ["-inMemory", "-v4Fixture", "-resetTestPreferences", "-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP", "-route", "belongings"]
        app.launch(); sleep(4)
        let center = app.descendants(matching: .any)["belongings.center"]
        XCTAssertTrue(center.waitForExistence(timeout: 5))
        let manage = app.descendants(matching: .any)["belongings.manage"]
        for _ in 0..<6 where !manage.isHittable { center.swipeUp(); sleep(1) }
        shot("one-center")
        manage.tap(); sleep(2)
        XCTAssertTrue(app.navigationBars["持ち物の管理"].waitForExistence(timeout: 3))
        shot("one-manage")
        app.staticTexts["毎日"].firstMatch.tap(); sleep(2)
        XCTAssertTrue(app.switches["出発の確認に毎回入れる"].waitForExistence(timeout: 3), "毎日の持ち物も同じ画面")
        shot("one-everyday")

        app.terminate()
        app.launchArguments = ["-inMemory", "-v4Fixture", "-resetTestPreferences", "-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP", "-tab", "more"]
        app.launch(); sleep(4)
        app.buttons["more.notice"].tap(); sleep(1)
        let notify = app.buttons["more.notify"]
        for _ in 0..<8 where !notify.isHittable { app.swipeUp(); sleep(1) }
        notify.tap(); sleep(2)
        XCTAssertTrue(app.navigationBars["通知"].waitForExistence(timeout: 3))
        shot("one-notify")
        let chime = app.switches["チャイムの音で鳴らす"]
        for _ in 0..<8 where !chime.exists { app.swipeUp(); sleep(1) }
        XCTAssertTrue(chime.exists, "通知の音も通知の画面に")
        shot("one-notify-2")
        for _ in 0..<2 { app.navigationBars.buttons.element(boundBy: 0).tap(); sleep(1) }
        app.staticTexts["場所と移動"].firstMatch.tap(); sleep(1)
        let travel = app.staticTexts["移動と通学"].firstMatch
        for _ in 0..<8 where !travel.isHittable { app.swipeDown(); sleep(1) }
        travel.tap(); sleep(2)
        let usual = app.staticTexts["いつもの移動時間"]
        for _ in 0..<8 where !usual.exists { app.swipeUp(); sleep(1) }
        XCTAssertTrue(usual.exists, "移動時間は移動と通学に")
        shot("one-travel")
    }

    /// タスク：My Work（朝・夜・清掃・持ち物のタイル）。長押しで始める・設定のメニュー
    func testMyWorkTiles() {
        app.launchArguments = ["-inMemory", "-v4Fixture", "-resetTestPreferences", "-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP", "-tab", "tasks"]
        app.launch(); sleep(4)
        shot("mywork-0")
        XCTAssertTrue(app.staticTexts["My Work"].exists)
        let morning = app.buttons["tasks.life.sunrise.fill"]
        XCTAssertTrue(morning.waitForExistence(timeout: 3))
        morning.press(forDuration: 1.0); sleep(2)
        shot("mywork-menu")
        XCTAssertTrue(app.buttons["朝の準備を始める"].exists, "長押しのメニュー")
    }

    /// その他：「AI連携」の表記
    func testAIRename() {
        app.launchArguments = ["-inMemory", "-v4Fixture", "-resetTestPreferences", "-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP", "-tab", "more"]
        app.launch(); sleep(4)
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "AI連携")).firstMatch
        for _ in 0..<4 where !row.exists { app.swipeUp(); usleep(500_000) }
        shot("ai-more")
        XCTAssertTrue(row.exists)
        XCTAssertFalse(app.staticTexts["ChatGPT"].exists)
        row.tap(); sleep(2)
        shot("ai-connect")
    }
    /// 新しいタスク・新しい予定の画面（全体を上から下まで撮る）
    func testEditorLook() {
        for (route, tag) in [("newTask", "task"), ("newEvent", "event")] {
            app.launchArguments = ["-inMemory", "-autoPlace", "-v4Fixture", "-resetTestPreferences", "-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP", "-route", route]
            app.launch(); sleep(4)
            let close = app.buttons["editor.closeKeyboard"]
            if close.waitForExistence(timeout: 2) { close.tap(); sleep(1) }
            shot("\(tag)-1")
            scrollUp(); shot("\(tag)-2")
            scrollUp(); shot("\(tag)-3")
            let opt = app.buttons["オプション"].firstMatch
            if opt.exists { opt.tap(); sleep(1); shot("\(tag)-opt") ; scrollUp(); shot("\(tag)-opt2") }
            app.terminate()
        }
    }

    /// 新しいシフト・授業：場所と移動が最初から入る。持ち物の欄・その場で追加
    func testShiftClassDefaults() {
        for route in ["newShift", "newClass"] {
            app.launchArguments = ["-inMemory", "-autoPlace", "-v4Fixture", "-resetTestPreferences", "-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP", "-route", route]
            app.launch(); sleep(5)
            let close = app.buttons["editor.closeKeyboard"]
            if close.waitForExistence(timeout: 2) { close.tap(); sleep(1) }
            shot("\(route)-1")
            // 持ち物は1行。中身は進んだ先（キーボードの上の見えている所をなぞって送る）
            let bring = app.buttons["editor.belongings"]
            func up() { app.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.55)).press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.2))); sleep(1) }
            up(); shot("\(route)-2")
            for _ in 0..<6 where !bring.exists || bring.frame.midY > app.frame.height * 0.55 { up() }
            bring.tap(); sleep(1)
            let add = app.textFields["editor.addBelonging"]
            XCTAssertTrue(add.waitForExistence(timeout: 3))
            if add.exists {
                add.tap(); add.typeText("充電器\n"); sleep(1)
                if close.exists { close.tap(); sleep(1) }
                shot("\(route)-bring")
                XCTAssertTrue(app.staticTexts["充電器"].exists)
                app.navigationBars.buttons.element(boundBy: 0).tap(); sleep(1); shot("\(route)-bring-row")
                XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "充電器")).firstMatch.exists, "戻ったとき1行に出ない")
            }
            if route == "newShift" {
                XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "移動25分")).firstMatch.exists, "シフトの移動時間が最初から入る")
            }
            app.terminate()
        }
    }

    /// その他 › 移動と通学
    func testSchoolCommute() {
        app.launchArguments = ["-inMemory", "-v4Fixture", "-resetTestPreferences", "-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP", "-tab", "more"]
        app.launch(); sleep(4)
        app.staticTexts["場所と移動"].firstMatch.tap(); sleep(1)
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "移動と通学")).firstMatch
        for _ in 0..<4 where !row.isHittable { app.swipeUp(); usleep(500_000) }
        shot("school-more")
        XCTAssertTrue(row.exists)
        row.tap(); sleep(3)
        shot("school-1")
    }

    /// アシスタント：カレンダーの ✦ から開き、書いて送る→カードの「追加する」→続けて話せる
    func testAssistant() {
        app.launchArguments = ["-inMemory", "-v4Fixture", "-resetTestPreferences", "-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP", "-tab", "calendar"]
        app.launch(); sleep(4)
        app.buttons["calendar.assistant"].firstMatch.tap(); sleep(2)
        shot("assistant-0")
        let input = app.textFields["assistant.input"].firstMatch
        XCTAssertTrue(input.waitForExistence(timeout: 3))
        input.tap(); input.typeText("明日は課題2つと買い物\n"); sleep(2)
        shot("assistant-1")
        let add = app.buttons["assistant.add"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 3))
        add.tap(); sleep(2)
        XCTAssertTrue(app.staticTexts["入れておきました。"].waitForExistence(timeout: 3))
        shot("assistant-2")
        input.tap(); input.typeText("課題を探して\n"); sleep(2)
        shot("assistant-3")
        input.tap(); input.typeText("今日の課題を明日に移して\n"); sleep(2)
        shot("assistant-4")
    }
}
