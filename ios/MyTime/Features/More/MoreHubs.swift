import SwiftUI
import MyTimeCore

/// 「その他」の2段目。似た設定・記録を1か所に集め、1段目の行を減らす

/// 振り返り：グラフと、くわしい振り返り・履歴
struct ReviewHub: View {
    var minutes: [Int]
    var body: some View {
        List {
            Section { ReviewDashboard(minutes: minutes) }
            Section {
                NavigationLink { ReviewScreen(embedded: true) } label: { LayerRow(title: "くわしい振り返り", symbol: "chart.bar.fill", tint: .blue) }
            }
            Section("履歴") {
                NavigationLink { HistoryView() } label: { LayerRow(title: "操作", symbol: "clock.arrow.circlepath", tint: .gray) }
                NavigationLink { CleaningHistoryView() } label: { LayerRow(title: "清掃", symbol: "bubbles.and.sparkles.fill", tint: .teal) }
                NavigationLink { BelongingsHistoryView() } label: { LayerRow(title: "持ち物の確認", symbol: "bag.fill", tint: .brown) }
            }
        }
        .navigationTitle("振り返り")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// 場所と移動
struct PlacesHub: View {
    @AppStorage(Prefs.classTravel) private var classTravel = 0
    var body: some View {
        List {
            NavigationLink { SchoolCommuteView() } label: {
                LayerRow(title: "移動と通学", symbol: "tram.fill", tint: .teal, value: classTravel > 0 ? durationLabel(classTravel) : "未設定")
            }
            NavigationLink { FavoritePlacesView() } label: {
                LayerRow(title: "お気に入りの場所", symbol: "star.fill", tint: .yellow, value: "\(FavoritePlaces.all.count)か所")
            }
        }
        .navigationTitle("場所と移動")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// 通知と音：通知・ロック画面・音声案内
struct NoticeHub: View {
    @Environment(AppModel.self) private var model
    @Environment(AudioCenter.self) private var audio
    var body: some View {
        List {
            NavigationLink { NotificationPolicyView() } label: {
                LayerRow(title: "通知", symbol: "bell.badge.fill", tint: .red,
                         value: !model.notificationsEnabled ? "オフ" : model.notifyMinutesBefore == 0 ? "開始時刻" : "\(model.notifyMinutesBefore)分前")
            }
            .accessibilityIdentifier("more.notify")
            NavigationLink { SoundSettingsView() } label: {
                LayerRow(title: "音", symbol: "music.note", tint: .pink, value: SoundBox.choice.enabled ? SoundBox.choice.tone.label : "標準")
            }
            .accessibilityIdentifier("more.sound")
            NavigationLink { LiveActivitySettingsView() } label: { LayerRow(title: "ロック画面の表示", symbol: "platter.filled.top.iphone", tint: .indigo) }
            NavigationLink { AudioControlCenterView(audio: audio) } label: {
                LayerRow(title: "音声案内", symbol: "headphones", tint: .green)
            }
        }
        .navigationTitle("通知と音")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// 表示と種類：外観・秒・動き・カレンダー・種類
struct AppearanceHub: View {
    @Environment(\.myTimeBeta) private var beta
    @Environment(AppModel.self) private var model
    @AppStorage("clock.showSeconds") private var showSeconds = true
    var body: some View {
        List {
            Section {
                Picker(selection: Binding(get: { model.settings.theme }, set: { v in model.updateSettings { $0.theme = v } })) {
                    Text("自動").tag("system")
                    Text("ライト").tag("light")
                    Text("ダーク").tag("dark")
                } label: { LayerRow(title: "外観", symbol: "circle.lefthalf.filled", tint: .indigo) }
                Toggle(isOn: $showSeconds.animation(Motion.pop)) { LayerRow(title: "秒を表示", symbol: "clock.fill", tint: .gray) }
                NavigationLink { DisplayPrefsView() } label: { LayerRow(title: "表示と動き", symbol: "slider.horizontal.3", tint: .blue) }
                if beta {
                    NavigationLink { BetaCalendarSettings() } label: { LayerRow(title: "カレンダー設定", symbol: "calendar", tint: .red) }
                }
            }
            Section("種類") {
                NavigationLink { SpecSettingsListView() } label: { LayerRow(title: "種類ごとの設定", symbol: "square.stack.3d.up.fill", tint: .blue) }
                NavigationLink { StudioListView() } label: {
                    let n = model.studioTypes.filter { $0.status != "hidden" }.count
                    LayerRow(title: "種類をつくる", symbol: "plus.square.fill.on.square.fill", tint: .purple, value: n == 0 ? nil : "\(n)個")
                }
            }
        }
        .navigationTitle("表示と種類")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// データと診断：自動削除・移行・診断
struct DataHub: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        List {
            Section {
                NavigationLink { AutoDeleteView() } label: {
                    LayerRow(title: "自動削除", symbol: "trash.slash.fill", tint: .red, value: model.autoDeletePrefs.enabled ? "\(model.autoDeletePrefs.days)日後" : "オフ")
                }
                NavigationLink { SettingsView(embedded: true) } label: { LayerRow(title: "移行と書き出し", symbol: "arrow.up.arrow.down", tint: .blue) }
                NavigationLink { DiagnosticsView() } label: { LayerRow(title: "診断", symbol: "stethoscope", tint: .gray) }
            } footer: { Text("データはこの iPhone の中に保存されます。") }
        }
        .navigationTitle("データと診断")
        .navigationBarTitleDisplayMode(.inline)
    }
}
