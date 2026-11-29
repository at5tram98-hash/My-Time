import SwiftUI
import MyTimeCore

struct BetaCalendarSettings: View {
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @AppStorage("calendar.monthRowHeight2") private var density: Double = 128
    @AppStorage("calendar.showTodayFocus") private var showActions = true
    @AppStorage("today.showTomorrow") private var planLane = false
    @State private var calendars = false

    var body: some View {
        Form {
            Section {
                Button {
                    router.calendarAgendaRequest += 1
                    router.tab = .calendar
                } label: {
                    DailyRow(title: "予定一覧", icon: "list.bullet.rectangle", detail: "30日分をまとめて見る", arrow: true)
                }
                .buttonStyle(.plain)
                Button { calendars = true } label: {
                    DailyRow(title: "表示するカレンダー", icon: "person.2.crop.square.stack", arrow: true)
                }
                .buttonStyle(.plain)
                Button { router.open(.inbox) } label: {
                    DailyRow(title: "未割当", icon: "tray", value: "\(model.inbox.count)件", tint: .indigo, arrow: true)
                }
                .buttonStyle(.plain)
            }
            Section("日") {
                Toggle(isOn: $showActions) { DailyRow(title: "日の操作を表示", icon: "list.bullet") }
                Toggle(isOn: $planLane) { DailyRow(title: "計画のレーン", icon: "rectangle.split.3x1") }
                if planLane {
                    Text("時間軸の右側に計画のレーンを表示します。")
                        .font(.footnote).foregroundStyle(.secondary).transition(.betaReveal)
                }
                Picker("時間軸の幅", selection: Binding(get: { model.settings.laneFocus }, set: { choice in model.updateSettings { $0.laneFocus = choice } })) {
                    Text("予定を広く").tag("main")
                    Text("同じ幅").tag("both")
                    Text("タスクを広く").tag("detail")
                }
            }
            .betaAnimation(value: planLane)
            Section("月") {
                Picker("表示の密度", selection: $density) {
                    Text("コンパクト").tag(56.0)
                    Text("スタック").tag(96.0)
                    Text("詳細").tag(128.0)
                    if ![56.0, 96.0, 128.0].contains(density) { Text("カスタム").tag(density) }
                }
            }
        }
        .navigationTitle("カレンダー設定")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $calendars) { CalendarsSheet() }
        .sensoryFeedback(.selection, trigger: density)
    }
}
