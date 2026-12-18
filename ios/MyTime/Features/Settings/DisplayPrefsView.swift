import SwiftUI
import MyTimeCore

/// 表示と動き：画面の見え方・押したときの反応・朝とアラームの決まりを、自分に合わせて選ぶ
struct DisplayPrefsView: View {
    @Environment(AppModel.self) private var model
    @AppStorage(Prefs.tapSpeed) private var tapSpeed = 1
    @AppStorage(Prefs.tabMinimize) private var tabMinimize = true
    @AppStorage(Prefs.tickerOn) private var tickerOn = true
    @AppStorage("calendar.showTodayFocus") private var showTodayCard = true
    @AppStorage("today.showTomorrow") private var showPlanLane = false
    @AppStorage(Prefs.tickerSeconds) private var tickerSeconds = 5
    @AppStorage(Prefs.otherPeople) private var otherPeople = "faint"
    @AppStorage(Prefs.weekFromToday) private var weekFromToday = true
    @AppStorage("calendar.monthRowHeight2") private var monthRow: Double = 128
    @State private var changed = 0

    var body: some View {
        Form {
            Section {
                Picker(selection: $tapSpeed) {
                    Text("はやい").tag(0); Text("ふつう").tag(1); Text("ゆっくり").tag(2)
                } label: { row("押して開く速さ", "hand.tap.fill", .blue) }
                .pickerStyle(.segmented)
                .listRowSeparator(.hidden)
                Text(["軽く触れるだけで開きます", "少し押してから離すと開きます（おすすめ）", "しっかり押したときだけ開きます（誤って開きにくい）"][tapSpeed])
                    .font(.caption).foregroundStyle(.secondary)
                Toggle(isOn: $tabMinimize) { row("下へ送るとタブバーを隠す", "rectangle.bottomthird.inset.filled", .gray) }
            } header: { Text("操作") } footer: { Text("タブバーの変更は、アプリを開き直すと反映されます。") }

            Section {
                Picker(selection: $otherPeople) {
                    Text("うすく").tag("faint"); Text("小さく").tag("mini"); Text("ふつう").tag("normal"); Text("出さない").tag("hidden")
                } label: { row("ほかの人の予定", "person.2.fill", .pink) }
                Picker(selection: $monthRow) {
                    Text("コンパクト").tag(56.0); Text("スタック").tag(96.0); Text("詳細").tag(128.0)
                } label: { row("月の表示", "calendar", .red) }
                Toggle(isOn: $weekFromToday) { row("週の表示は今日から", "calendar.badge.clock", .orange) }
                // 日の表示（カレンダーの「…」から移した）
                Toggle(isOn: $showTodayCard) { row("Smart HDR（今日のようす）", "rectangle.on.rectangle", .blue) }
                Toggle(isOn: $showPlanLane) { row("計画のレーン", "list.clipboard", .indigo) }
                Picker(selection: Binding(get: { model.settings.laneFocus }, set: { v in model.updateSettings { $0.laneFocus = v } })) {
                    Text("予定を広く").tag("main"); Text("同じ幅").tag("both"); Text("タスクを広く").tag("detail")
                } label: { row("日の表示のレーン", "rectangle.split.2x1", .teal) }
            } header: { Text("カレンダー") } footer: { Text(weekFromToday ? "週の表示を開くと、今日が一番左に来ます。" : "週の表示を開くと、その週の日曜が一番左に来ます。") }

            Section {
                Toggle(isOn: $tickerOn.animation()) { row("お知らせの行", "text.line.first.and.arrowtriangle.forward", .teal) }
                if tickerOn {
                    Picker(selection: $tickerSeconds) {
                        Text("5秒").tag(5); Text("8秒").tag(8); Text("15秒").tag(15)
                    } label: { Text("切り替わる間隔") }
                }
            } header: { Text("カレンダーの今日") } footer: { Text("今日の行動カードに、出発・遅れ・このあとの予定などを順に出します。") }

            Section {
                Text("朝の準備・起床アラーム・スマホのロックは「朝」の画面、移動時間は「その他 › 移動と通学」で決めます。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("表示と動き")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: otherPeople) { _, _ in model.reload(); changed += 1 }
        .sensoryFeedback(.selection, trigger: changed)
    }

    private func row(_ title: String, _ symbol: String, _ tint: Color) -> some View {
        HStack(spacing: 12) {
            RowIcon(symbol: symbol, tint: tint)
            Text(title)
        }
    }
}
