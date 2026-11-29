import SwiftUI
import MyTimeCore

struct BetaWakeSettings: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(AppModel.autoWakeKey) private var autoWake = true
    @AppStorage(SmartWakeSettings.daysKey) private var days = 127
    @AppStorage(SmartWakeSettings.leadKey) private var lead = -1
    @AppStorage(SmartWakeSettings.quietDayKey) private var quiet: Double = 0
    @State private var expanded = false
    @State private var customDaysExpanded = false
    @State private var editing: MorningAlarm?
    @State private var authorization: Bool?
    @State private var woke = false

    var body: some View {
        let tomorrow = model.time.addDays(model.time.startOfDay(model.now), 1)
        let manual = model.morning.alarms
        let preview = model.autoWakeAlarms
        Form {
            Section {
                Toggle(isOn: $autoWake) {
                    DailyRow(title: "予定に合わせる", icon: "alarm.waves.left.and.right", detail: "朝の工程と移動時間から自動で計算", tint: .orange)
                }
                .accessibilityIdentifier("beta.wake.auto")
                .tint(.orange)
                if autoWake {
                    Picker("自動で鳴らす曜日", selection: $days) {
                        Text("毎日").tag(127)
                        Text("平日").tag(62)
                        Text("土日").tag(65)
                        if ![127, 62, 65].contains(days) { Text("カスタム").tag(days) }
                    }
                    .accessibilityIdentifier("beta.wake.days")
                    DisclosureGroup("曜日を選ぶ", isExpanded: $customDaysExpanded) {
                        WeekdayChips(selection: Binding(get: {
                            (0...6).filter { days & (1 << $0) != 0 }
                        }, set: { selected in
                            days = selected.reduce(0) { $0 | (1 << $1) }
                        }))
                    }
                    .betaAnimation(value: customDaysExpanded)
                    Picker("早めのお知らせ", selection: $lead) {
                        Text("既定").tag(-1)
                        Text("なし").tag(0)
                        ForEach([5, 10, 15, 20, 30], id: \.self) { Text("\($0)分前").tag($0) }
                    }
                    .accessibilityIdentifier("beta.wake.lead")
                    Toggle("明日だけ自動を休む", isOn: Binding(get: { EpochMs(quiet) == tomorrow }, set: { quiet = $0 ? Double(tomorrow) : 0 }))
                        .accessibilityIdentifier("beta.wake.skip")
                        .tint(.orange)
                }
            } header: { Text("自動") }
            .betaAnimation(value: autoWake)
            .betaAnimation(value: days)
            .betaAnimation(value: lead)
            .betaAnimation(value: quiet)
            if autoWake {
                Section {
                    DisclosureGroup(isExpanded: $expanded) {
                        ForEach(0..<7, id: \.self) { offset in
                            let day = model.time.addDays(model.time.startOfDay(model.now), offset)
                            let matches = preview.filter { $0.day == day }
                            let rule = SmartWakeSettings.read()
                            DailyRow(title: model.time.dayLabel(day), icon: matches.isEmpty ? "moon.zzz" : "alarm",
                                     detail: !rule.allows(day, time: model.time) ? "自動を休止" : nil,
                                     value: matches.isEmpty ? "予約予定なし" : matches.map { model.hm($0.at) }.joined(separator: "・"), tint: .orange)
                        }
                    } label: {
                        DailyRow(title: "今後7日の見通し", icon: "calendar", value: preview.first.map { model.hm($0.at) }, tint: .orange)
                    }
                    .accessibilityIdentifier("beta.wake.preview")
                    .betaAnimation(value: expanded)
                    .betaAnimation(value: preview.map(\.key))
                }
                .transition(.betaReveal)
            }
            Section("手動") {
                ForEach(manual) { alarm in
                    Button { editing = alarm } label: {
                        DailyRow(title: alarm.label.isEmpty ? "起床" : alarm.label, icon: alarm.enabled ? "alarm.fill" : "alarm",
                                 detail: alarm.weekdays.isEmpty ? "毎日" : alarm.weekdays.sorted().filter { (0...6).contains($0) }.map { DomainTime.weekdayJa[$0] }.joined(separator: "・"),
                                 value: String(format: "%d:%02d", alarm.hour, alarm.minute), tint: alarm.enabled ? .orange : .secondary, arrow: true)
                    }.buttonStyle(.plain)
                }
                if manual.count < MorningRoutine.maxAlarms {
                    Button {
                        editing = MorningAlarm(hour: 7, minute: 0, label: "起床")
                    } label: { DailyRow(title: "手動アラームを追加", icon: "plus", tint: .orange) }
                    .buttonStyle(.plain)
                }
            }
            .betaAnimation(value: manual)
            Section {
                if !TaskAlarms.systemAlarmsActive && authorization != true {
                    Button {
                        Task {
                            authorization = await TaskAlarms.requestAuthorization()
                            if authorization != true { _ = await NotificationScheduler.requestAuthorization() }
                            model.scheduleNotifications()
                        }
                    } label: { DailyRow(title: "アラームの許可を確認", icon: "bell", tint: .orange) }
                    .buttonStyle(.plain)
                }
                DailyAction(title: woke ? "今日の自動アラームは停止中" : "今日の自動アラームを止める", symbol: "sun.max", tint: .orange) {
                    UserDefaults.standard.set(Double(model.now), forKey: SmartWakeSettings.awakeDayKey)
                    woke = true
                    model.scheduleNotifications()
                }.disabled(woke)
            }
            .betaAnimation(value: authorization)
        }
        .navigationTitle("起床アラーム")
        .navigationBarTitleDisplayMode(.inline)
        .contentMargins(.bottom, 54, for: .scrollContent)
        .sheet(item: $editing) { MorningAlarmEditor(alarm: $0) }
        .onChange(of: autoWake) { model.scheduleNotifications() }
        .onChange(of: days) { model.scheduleNotifications() }
        .onChange(of: lead) { model.scheduleNotifications() }
        .onChange(of: quiet) { model.scheduleNotifications() }
        .onAppear {
            let previous = UserDefaults.standard.double(forKey: SmartWakeSettings.awakeDayKey)
            woke = previous > 0 && model.time.isSameDay(EpochMs(previous), model.now)
        }
        .sensoryFeedback(.selection, trigger: days)
    }
}
