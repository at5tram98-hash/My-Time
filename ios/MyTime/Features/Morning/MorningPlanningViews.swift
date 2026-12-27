import SwiftUI
import MyTimeCore

/// 日付を選んで、その朝に行う工程を決める。今日ならそのまま始められる。
/// 選んだ工程はその日だけに使い、準備の見込み・起床アラームもその工程から計算し直す
struct MorningStepSelectionView: View {
    /// はじめに開く日（nil は今日）
    var day: EpochMs?
    var onStart: () -> Void = {}
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var current: EpochMs = 0
    @State private var selection = Set<String>()
    @State private var loaded = false

    var body: some View {
        let routine = model.morning
        let steps = routine.enabledSteps
        let all = Set(steps.map(\.id))
        let chosen = steps.filter { selection.contains($0.id) }
        let estimate = routine.estimate(steps: chosen)
        let usual = routine.estimate()
        let groups = steps.map(\.group).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        let isToday = model.time.isSameDay(current, model.now)
        NavigationStack {
            List {
                Section {
                    dayStrip.listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
                }
                Section {
                    VStack(spacing: 10) {
                        LayerHero(value: chosen.isEmpty ? "—" : estimate.unknown == 0 ? "約\(estimate.minutes)分" : "\(estimate.minutes)分＋",
                                  caption: caption(chosen: chosen.count, total: steps.count, minutes: estimate.minutes, usual: usual.minutes, unknown: estimate.unknown),
                                  tint: .orange)
                        Button(selection == all ? "すべて外す" : "すべて選ぶ") { set(selection == all ? [] : all) }
                            .font(.subheadline.weight(.semibold)).buttonStyle(.bordered).buttonBorderShape(.capsule).tint(.orange)
                            .disabled(steps.isEmpty)
                    }
                    .frame(maxWidth: .infinity)
                }
                .listRowBackground(Color.clear)
                ForEach(groups, id: \.self) { group in
                    let rows = steps.filter { $0.group == group }
                    let ids = Set(rows.map(\.id))
                    Section {
                        ForEach(rows) { step in
                            Toggle(isOn: Binding(get: { selection.contains(step.id) }, set: { on in
                                set(on ? selection.union([step.id]) : selection.subtracting([step.id]))
                            })) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(step.name)
                                    Text(routine.estimatedDuration(of: step).map(formatSeconds) ?? "時間は未入力")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            .tint(.orange)
                            .accessibilityIdentifier("morning.choose.\(step.id)")
                        }
                    } header: {
                        HStack {
                            Text(group.isEmpty ? "その他" : group)
                            Spacer()
                            if rows.count > 1 {
                                Button(ids.isSubset(of: selection) ? "外す" : "選ぶ") {
                                    set(ids.isSubset(of: selection) ? selection.subtracting(ids) : selection.union(ids))
                                }
                                .font(.caption.weight(.semibold)).textCase(nil)
                            }
                        }
                    }
                }
                if steps.isEmpty { ContentUnavailableView("使える工程がありません", systemImage: "list.bullet") }
            }
            .animation(Motion.pop, value: selection)
            .sensoryFeedback(.selection, trigger: current)
            .safeAreaInset(edge: .bottom) {
                if isToday && model.morning.active == nil {
                    Button {
                        guard commit(), model.startMorning(stepIDs: selection) else { return }
                        dismiss(); onStart()
                    } label: {
                        Label("この工程で始める", systemImage: "play.fill").font(.headline)
                            .frame(maxWidth: .infinity, minHeight: 50).foregroundStyle(.white)
                            .background(Color.orangeFill.gradient, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(PressableStyle())
                    .opacity(chosen.isEmpty ? 0.45 : 1)
                    .disabled(chosen.isEmpty || selection != Set(chosen.map(\.id)))
                    .accessibilityIdentifier("morning.startSelected")
                    .padding(.horizontal).padding(.vertical, 8)
                    .background(.bar)
                }
            }
            .navigationTitle(isToday ? "今朝の工程を選ぶ" : "\(model.time.dayLabel(current))の工程")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("キャンセル") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { if commit() { dismiss() } }
                        .fontWeight(.semibold).disabled(chosen.isEmpty)
                        .accessibilityIdentifier("morning.saveSelected")
                }
            }
        }
        .onAppear {
            guard !loaded else { return }
            loaded = true
            load(model.time.startOfDay(day ?? model.now))
        }
        .onChange(of: all) { _, ids in selection.formIntersection(ids) }
    }

    /// 今日から14日分。工程を選んである日は下に点
    private var dayStrip: some View {
        let today = model.time.startOfDay(model.now)
        let choices = model.morningDaySteps
        return ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(0..<14, id: \.self) { i in
                        let d = model.time.addDays(today, i)
                        let on = d == current
                        let weekday = model.time.weekday(d)
                        Button { move(to: d) } label: {
                            VStack(spacing: 4) {
                                Text(i == 0 ? "今日" : DomainTime.weekdayJa[weekday]).font(.caption2.weight(.semibold))
                                    .foregroundStyle(on ? Color.white : weekday == 0 ? .red : weekday == 6 ? .blue : .secondary)
                                Text("\(model.time.calendar.component(.day, from: model.time.date(d)))").font(.title3.weight(.semibold)).monospacedDigit()
                                    .foregroundStyle(on ? Color.white : .primary)
                                Circle().fill(on ? Color.white : .orange).frame(width: 5, height: 5)
                                    .opacity(choices.ids(on: d, time: model.time) == nil ? 0 : 1)
                            }
                            .frame(width: 50, height: 66)
                            .background(on ? AnyShapeStyle(Color.orangeFill.gradient) : AnyShapeStyle(Color(.secondarySystemGroupedBackground)),
                                        in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .buttonStyle(PressableStyle())
                        .id(d)
                        .accessibilityIdentifier("morning.day.\(i)")
                    }
                }
                .padding(.vertical, 2)
            }
            .onChange(of: current) { _, d in withAnimation(Motion.pop) { proxy.scrollTo(d, anchor: .center) } }
        }
    }

    private func caption(chosen: Int, total: Int, minutes: Int, usual: Int, unknown: Int) -> String {
        if chosen == 0 { return "工程を選んでください" }
        var parts = [chosen == total ? "いつもの\(total)工程" : "\(total)工程のうち\(chosen)工程"]
        if usual > minutes { parts.append("いつもより\(usual - minutes)分短い") }
        if unknown > 0 { parts.append("\(unknown)工程は時間が未入力") }
        return parts.joined(separator: "・")
    }

    private func set(_ ids: Set<String>) { selection = ids }

    private func load(_ d: EpochMs) {
        current = d
        selection = Set(model.morning(on: d).steps.filter(\.enabled).map(\.id))
    }

    /// 日を移るときは、選んだ分を先に残す（1つも選んでいない日は変えない）
    private func move(to d: EpochMs) {
        guard d != current else { return }
        if !selection.isEmpty { guard commit() else { return } }
        withAnimation(Motion.pop) { load(d) }
    }

    private func commit() -> Bool {
        if selection == Set(model.morning(on: current).steps.filter(\.enabled).map(\.id)) { return true }
        return model.setMorningSteps(selection, on: current)
    }
}

struct MorningWeekView: View {
    @Environment(AppModel.self) private var model
    @AppStorage(AppModel.autoWakeKey) private var autoWake = true
    @State private var editingDay: Day?
    @State private var steppingDay: Day?
    @State private var offset = 0

    private struct Day: Identifiable {
        let id: EpochMs
    }

    var body: some View {
        let weekStart = model.time.addDays(model.time.startOfDay(model.now), offset)
        let days = (0..<7).map { model.time.addDays(weekStart, $0) }
        let plans = model.morningPlanning(for: days)
        let applied = model.autoWakeAlarms
        let editDays = Set(model.autoWakeAlarmsComputed.map(\.day))
        List {
            Section {
                Picker("表示する日", selection: $offset) {
                    Text("今日から").tag(0)
                    Text("明日から").tag(1)
                }.pickerStyle(.segmented)
            }
            ForEach(0..<7, id: \.self) { i in
                let day = days[i]
                let result = plans[day]
                let wakes = applied.filter { $0.day == day }.sorted { $0.at < $1.at }
                Section {
                    if let plan = result?.plan {
                        LabeledContent("準備", value: "\(model.hm(plan.start))〜\(model.hm(plan.end))")
                        if plan.departs { LabeledContent("出発", value: model.hm(plan.leaveAt)) }
                        LabeledContent(plan.anchor.title, value: model.hm(plan.anchor.start))
                    } else if let issue = result?.issue {
                        Label(issue.message, systemImage: issue == .noAnchor ? "calendar" : "exclamationmark.circle")
                            .foregroundStyle(.secondary)
                    }
                    if !autoWake {
                        Label("自動の起床アラームはオフ", systemImage: "alarm").foregroundStyle(.secondary)
                    } else if !model.wakeRule.allows(day, time: model.time) {
                        Label("この日の自動アラームは停止中", systemImage: "moon.zzz").foregroundStyle(.secondary)
                    } else if !wakes.isEmpty {
                        LabeledContent("自動の起床アラーム", value: wakes.map { model.hm($0.at) + ($0.adjusted ? "（調整済み）" : "") }.joined(separator: "・"))
                    } else if i + offset < 7 {
                        Label("これから鳴る自動アラームはありません", systemImage: "moon.zzz").foregroundStyle(.secondary)
                    }
                    if result?.plan != nil || model.morningDaySteps.ids(on: day, time: model.time) != nil {
                        let routine = model.morning(on: day)
                        Button { steppingDay = Day(id: day) } label: {
                            LayerRow(title: "この日の工程", symbol: "checklist", tint: .orange,
                                     value: model.morningDaySteps.ids(on: day, time: model.time) == nil ? "いつもどおり" : "\(routine.enabledSteps.count)工程")
                        }
                    }
                    if editDays.contains(day) {
                        Button("この日の起床を調整", systemImage: "alarm") { editingDay = Day(id: day) }
                    }
                } header: { Text(model.time.dayLabel(day)) }
            }
        }
        .navigationTitle("今後の朝")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editingDay) { day in WakeDayEditor(day: day.id) }
        .sheet(item: $steppingDay) { day in MorningStepSelectionView(day: day.id) }
    }
}

struct MorningRecordView: View {
    let run: MorningRun
    var night = false
    @Environment(AppModel.self) private var model

    var body: some View {
        List {
            Section {
                LabeledContent("開始", value: "\(model.time.dayLabel(run.startedAt)) \(model.hm(run.startedAt))")
                if let end = run.finishedAt ?? run.cancelledAt {
                    LabeledContent(run.cancelledAt == nil ? "完了" : "中断", value: "\(model.time.dayLabel(end)) \(model.hm(end))")
                }
                LabeledContent("実際の準備時間", value: formatSeconds(run.elapsed(now: run.finishedAt ?? run.cancelledAt ?? run.startedAt)))
                if run.pausedTotal > 0 { LabeledContent("一時停止の合計", value: formatSeconds(run.pausedTotal)) }
                LabeledContent("記録した工程", value: "\(run.measuredCount) / \(run.steps.count)")
                if run.skippedCount > 0 { LabeledContent("スキップした工程", value: "\(run.skippedCount)") }
            }
            Section("工程の記録") {
                if run.records.isEmpty { Text("計った工程はありません").foregroundStyle(.secondary) }
                ForEach(Array(run.records.enumerated()), id: \.offset) { row in
                    LabeledContent(row.element.name, value: row.element.skipped ? "スキップ" : formatSeconds(row.element.ms))
                }
            }
            if !night, let end = run.finishedAt {
                Section {
                    NavigationLink {
                        BelongingsView(checkContext: .morning(runID: run.id, finishedAt: end))
                    } label: { Label("この回の持ち物を確認", systemImage: "bag") }
                }
            }
        }
        .navigationTitle(night ? "夜の記録" : "朝の記録")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct MorningWakeOptionsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @AppStorage(SmartWakeSettings.regularDaysKey) private var storedDays = 127
    @AppStorage(SmartWakeSettings.regularLeadKey) private var storedLead = -1
    @AppStorage(SmartWakeSettings.regularQuietDayKey) private var storedQuietDay: Double = 0
    /// 「既定」の予告（何分前にも鳴らすか）。以前は表示の設定にあった値
    @AppStorage(Prefs.wakeLead) private var defaultLead = 15
    @State private var days = 127
    @State private var lead = -1
    @State private var skipTomorrow = false
    @State private var loaded = false

    var body: some View {
        let tomorrow = model.time.startOfDay(model.time.addDays(model.now, 1))
        Form {
            Section("自動アラームを使う日") {
                Picker("曜日のまとめ", selection: $days) {
                    Text("毎日").tag(127)
                    Text("平日").tag(62)
                    Text("土日").tag(65)
                    if ![127, 62, 65].contains(days) { Text("曜日を指定").tag(days) }
                }
                WeekdayChips(selection: Binding(get: {
                    (0...6).filter { days & (1 << $0) != 0 }
                }, set: { values in
                    days = values.reduce(0) { $0 | (1 << $1) }
                }))
                if days == 0 {
                    Label("自動で鳴る曜日がありません", systemImage: "moon.zzz").foregroundStyle(.secondary)
                }
                Toggle("\(model.time.dayLabel(tomorrow))だけ自動アラームを休む", isOn: $skipTomorrow)
            }
            Section {
                Picker("最初のアラーム", selection: $lead) {
                    Text("既定（\(defaultLead)分前にも鳴らす）").tag(-1)
                    Text("1回だけ鳴らす").tag(0)
                    ForEach([5, 10, 15, 20, 30], id: \.self) { Text("\($0)分前にも鳴らす").tag($0) }
                }
                if lead == -1 {
                    Picker("既定の予告", selection: $defaultLead) {
                        ForEach([10, 15, 20, 30], id: \.self) { Text("\($0)分前").tag($0) }
                    }
                    .onChange(of: defaultLead) { _, _ in Prefs.apply(); model.autoPlaceMornings(); model.scheduleNotifications() }
                }
            } footer: {
                Text("手動で設定したアラームの曜日や時刻は、起床アラームの一覧で設定できます。")
            }
        }
        .navigationTitle("自動アラームの曜日と予告")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("保存") {
                    storedDays = days
                    storedLead = lead
                    // 明日の分を外したときだけ消す（0時を過ぎて「今日」になった休みは残す）
                    if skipTomorrow { storedQuietDay = Double(tomorrow) }
                    else if storedQuietDay == Double(tomorrow) { storedQuietDay = 0 }
                    model.refreshWakeOptions()
                    dismiss()
                }
                .disabled(!loaded || (days == storedDays && lead == storedLead && skipTomorrow == (storedQuietDay == Double(tomorrow))))
                .accessibilityIdentifier("morning.wake.save")
            }
        }
        .onAppear {
            guard !loaded else { return }
            days = max(0, storedDays) & 127
            lead = [-1, 0, 5, 10, 15, 20, 30].contains(storedLead) ? storedLead : -1
            skipTomorrow = storedQuietDay == Double(tomorrow)
            loaded = true
        }
    }
}
