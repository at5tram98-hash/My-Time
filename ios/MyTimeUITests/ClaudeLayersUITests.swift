import XCTest

/// 階層の確認：最初の画面は要点だけ、押すと詳しい画面へ進める
final class ClaudeLayersUITests: XCTestCase {
    let app = XCUIApplication()
    override func setUp() { continueAfterFailure = true }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot()); a.name = name; a.lifetime = .keepAlways; add(a)
    }
    private func launch(_ extra: [String], fixture: String = "-busyFixture") {
        app.terminate()
        app.launchArguments = ["-inMemory", fixture, "-theme", "light", "-resetTestPreferences", "-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP"] + extra
        app.launch(); sleep(3)
    }
    private func drag(_ y0: CGFloat, _ y1: CGFloat) {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: y0)).press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: y1))); sleep(1)
    }
    private func text(_ s: String) -> XCUIElement { app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", s)).firstMatch }

    private func open(_ s: String) {
        let e = text(s)
        for _ in 0..<8 where !e.exists || !e.isHittable || e.frame.midY > app.frame.height * 0.75 { drag(0.7, 0.5) }
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: e.frame.midX, dy: e.frame.midY)).tap(); sleep(2)
    }
    /// 1行を押して進み、撮って、戻る
    private func into(_ row: String, _ name: String, expects: [String] = [], back: Bool = true) {
        let e = app.staticTexts[row].firstMatch
        for _ in 0..<5 where !e.isHittable || e.frame.midY > app.frame.height * 0.82 { drag(0.75, 0.5) }
        guard e.exists else { return XCTFail("\(row) の行がない") }
        e.tap(); sleep(1); shot(name)
        for x in expects { XCTAssertTrue(text(x).waitForExistence(timeout: 3), "\(row) の先に \(x) がない") }
        if back { app.navigationBars.buttons.element(boundBy: 0).tap(); sleep(1) }
    }

    /// 予定の詳細：要点だけ → 給与・出発・場所・準備・メモへ進む
    func testShiftLayers() {
        launch(["-tab", "calendar", "-calendarMode", "list"])
        open("GU 勤務"); shot("shift-0")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.52)).press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1))); sleep(1)
        drag(0.8, 0.4); shot("shift-1")
        // 1300円×3時間30分＝4550円、往復の交通費480円
        into("給与", "shift-pay", expects: ["5,030円", "4,550円", "480円"])
        into("出発", "shift-departure", expects: ["に出発"])
        into("場所", "shift-place")
        into("確認する", "shift-bring")
        into("準備", "shift-prep", expects: ["制服を洗う"])
        // メモは中身が見え、押すとその場の小さなシートで直せる
        XCTAssertTrue(text("裏口").exists, "メモの中身が出ていない")
        into("メモ", "shift-notes", back: false)
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 3), "メモのシートが開かない")
    }
    func testClassLayers() {
        launch(["-tab", "calendar", "-calendarMode", "list"])
        open("経済数学"); drag(0.8, 0.2); shot("class-0")
        into("授業", "class-type", expects: ["この回に小テストを付ける"], back: false)
        app.buttons["classQuizToggle"].tap(); sleep(1); shot("class-quiz")
        XCTAssertTrue(text("この回は小テストあり").exists)
        app.navigationBars.buttons.element(boundBy: 0).tap(); sleep(1); shot("class-1")
        XCTAssertTrue(text("6301・小テスト").exists, "戻ったとき、1行の値が変わっていない")
        into("繰り返し", "class-repeat", expects: ["この後の回"])
    }
    /// 所得：今月の合計 → 勤務の一覧 → 1回の内訳 → 時給の条件
    func testPayrollLayers() {
        launch(["-tab", "more"])
        into("勤務先と給与", "pay-0", back: false)
        into("給与の見込み", "pay-1", back: false)
        into("勤務", "pay-2", back: false)
        text("円").tap(); sleep(1); shot("pay-3")
        XCTAssertTrue(text("基本給").exists)
        into("時給と条件", "pay-4", back: false)
        into("時給", "pay-5", back: false)
        let f = app.textFields.firstMatch; f.tap(); sleep(1); f.typeText("13000"); sleep(1); shot("pay-5b")
        app.navigationBars.buttons.element(boundBy: 0).tap(); sleep(1); shot("pay-6")
        for n in ["交通費", "休憩", "割増", "締めと支給"] { into(n, "pay-\(n)") }
        app.navigationBars.buttons.element(boundBy: 0).tap(); sleep(1); shot("pay-7")
        let _ = text("13,000円 ×").waitForExistence(timeout: 3)
        drag(0.3, 0.8); shot("pay-8")
        XCTAssertTrue(text("13,000円 ×").exists, "時給を変えても内訳が変わらない")
    }
    /// タスク：要点だけ → 締切・進み具合へ
    func testTaskLayers() {
        launch(["-tab", "tasks"])
        open("ドイツ語の課題"); drag(0.6, 0.1); shot("task-0")
        into("進み具合", "task-progress", back: false)
        app.sliders.firstMatch.adjust(toNormalizedSliderPosition: 0.5); sleep(1); shot("task-progress-50")
        app.navigationBars.buttons.element(boundBy: 0).tap(); sleep(1); shot("task-1")
        XCTAssertFalse(app.staticTexts["0%"].exists, "進み具合が1段目に戻らない")
        into("締切", "task-time", expects: ["見積"])
    }
    /// その他：1段目は要点だけ。設定は2タップ以内で届く
    func testMoreLayers() {
        launch(["-tab", "more"]); shot("more-0")
        into("続けて記録", "more-review")
        into("場所と移動", "more-places")
        into("通知と音", "more-notice", expects: ["ロック画面の表示"])
        into("表示と種類", "more-look", expects: ["種類ごとの設定"])
        into("データと診断", "more-data", expects: ["自動削除"], back: false)
        into("移行と書き出し", "more-settings", expects: ["活動する時間"])
    }
    /// 朝・夜・清掃：進んだ先まで
    func testCenterLayers() {
        launch(["-tab", "tasks", "-route", "morning"]); shot("c-morning")
        into("工程の計画", "c-morning-steps", expects: ["コンタクト", "工程を追加"])
        into("起床アラーム", "c-morning-alarm")
        launch(["-tab", "tasks", "-route", "night"]); shot("c-night")
        into("始める時刻", "c-night-time", expects: ["始める時刻に知らせる"])
        into("工程の計画", "c-night-steps", expects: ["お風呂"])
        launch(["-tab", "tasks", "-route", "cleaning"]); shot("c-clean")
        into("長く清掃していない場所", "c-clean-list", expects: ["浴室"])
    }
    /// 通知・ロック画面：変えた値が1段目に出て、戻っても残る
    func testNoticeLayers() {
        launch(["-tab", "more"])
        into("通知と音", "n-0", back: false); app.buttons["more.notify"].tap(); sleep(1); shot("n-notify")
        into("知らせる種類", "n-kinds", back: false)
        let sw = app.switches["予定の開始"].firstMatch
        sw.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap(); sleep(1)
        app.navigationBars.buttons.element(boundBy: 0).tap(); sleep(1); shot("n-notify-2")
        XCTAssertFalse(text("9/9").exists, "数が変わらない")
        into("休む時間帯", "n-quiet"); into("予約のようす", "n-status")
        app.navigationBars.buttons.element(boundBy: 0).tap(); sleep(1); app.buttons["more.notify"].tap(); sleep(1); shot("n-notify-3")
        XCTAssertFalse(text("9/9").exists, "戻ると変更が消えた")
        app.navigationBars.buttons.element(boundBy: 0).tap(); sleep(1)
        into("ロック画面の表示", "n-live", back: false)
        into("出す種類", "n-live-kinds", back: false)
        app.switches["清掃"].firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap(); sleep(1)
        for _ in 0..<2 { app.navigationBars.buttons.element(boundBy: 0).tap(); sleep(1) }
        app.staticTexts["ロック画面の表示"].firstMatch.tap(); sleep(1); shot("n-live-2")
        XCTAssertTrue(text("8/9").exists, "進んだ先で変えた種類が保存されていない")
        into("出し始める時刻", "n-live-time"); into("授業中・勤務中も出す", "n-live-during"); into("いまの表示", "n-live-now")
    }
    /// 作成画面：送ると下の行まで見え、その後は進んだ先から戻ってもキーボードが出直さない
    func testEditorKeyboard() {
        launch(["-tab", "calendar"])
        app.buttons["追加"].firstMatch.tap(); sleep(2)
        XCTAssertTrue(app.keyboards.firstMatch.exists)
        drag(0.5, 0.25); shot("k-scroll")
        XCTAssertFalse(app.keyboards.firstMatch.exists, "送ってもキーボードが閉じない")
        app.buttons["editor.page.place"].tap(); sleep(1)
        into("場所と移動", "k-place")
        shot("k-end")
        XCTAssertFalse(app.keyboards.firstMatch.exists, "戻るとキーボードが出直す")
    }
    /// 残りの画面の情報の量を見る（撮るだけ）
    func testSurveyMore() {
        launch(["-tab", "more"])
        into("データと診断", "v", back: false); into("診断", "v-diag", back: false)
        into("予約のようす", "v-diag-1"); into("最近の記録", "v-diag-2"); into("このビルド", "v-diag-3", expects: ["バージョン"])
        launch(["-tab", "more"])
        into("通知と音", "v", back: false); into("音声案内", "v-audio-0", back: false); drag(0.8, 0.2); shot("v-audio-1"); drag(0.8, 0.2); shot("v-audio-2")
        launch(["-tab", "more"])
        into("場所と移動", "v", back: false); into("移動と通学", "v-school-0", back: false); into("自宅", "v-school-1", expects: ["出発点"]); into("学校", "v-school-2"); into("通学", "v-school-3", expects: ["授業の移動時間"])
    }
    func testSurveyEditor() {
        launch(["-tab", "calendar"])
        app.buttons["追加"].firstMatch.tap(); sleep(2)
        shot("e-0")
        for n in 1...4 { drag(0.55, 0.12); shot("e-\(n)") }
        launch(["-tab", "tasks", "-route", "belongings"]); shot("e-bel-0"); drag(0.8, 0.2); shot("e-bel-1")
        launch(["-tab", "tasks"]); drag(0.8, 0.2); shot("e-task-1"); drag(0.8, 0.2); shot("e-task-2")
    }
}
