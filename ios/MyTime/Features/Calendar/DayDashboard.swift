import SwiftUI
import MyTimeCore

/// その日の Dashboard（日付を長押しで開く）：要点の数字 → 予定・タスク・準備の行。押すとそれぞれの詳細へ進む
struct DayDashboard: View {
    var day: EpochMs
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let d0 = model.time.startOfDay(day), d1 = model.time.addDays(d0, 1)
        let events = model.visibleEvents(from: d0, to: d1).filter { $0.start < d1 && $0.end > d0 }.sorted { ($0.start, $0.id) < ($1.start, $1.id) }
        let tasks = orderHomeTasks(calendarTasksForDay(model.tasks, day: d0, now: model.now, time: model.time), now: model.now)
        let done = tasks.filter(\.isDone).count
        let due = model.tasks.filter { t in !t.isDone && t.deadline.map { $0 >= d0 && $0 < d1 } == true && !tasks.contains { $0.id == t.id } }
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 0) {
                        stat("\(events.count)", "予定", .blue)
                        stat(tasks.isEmpty ? "0" : "\(done)/\(tasks.count)", "タスク", tasks.isEmpty ? .secondary : .green)
                        stat(durationLabel(free(events, tasks, d0)), "空き時間", .orange)
                    }
                    .padding(.vertical, 8)
                }
                let prep = prepRows(events, d0, d1)
                if !prep.isEmpty {
                    Section("準備") {
                        ForEach(prep, id: \.title) { p in
                            if let route = p.route {
                                Button { router.open(route) } label: { row(p) }
                            } else if let tab = p.tab {
                                Button { router.closeAll(); router.openTasks(tab) } label: { row(p) }
                            } else { row(p) }
                        }
                    }
                }
                Section("予定") {
                    if events.isEmpty { Text("予定はありません").foregroundStyle(.secondary) }
                    ForEach(events, id: \.id) { o in
                        Button { router.open(.event(o.id)) } label: { eventRow(o, d0, d1) }
                            .accessibilityIdentifier("dash.event")
                    }
                }
                Section("タスク") {
                    if tasks.isEmpty { Text("タスクはありません").foregroundStyle(.secondary) }
                    ForEach(tasks, id: \.id) { TaskRow(task: $0) }
                }
                if !due.isEmpty {
                    Section("この日が締切") { ForEach(due, id: \.id) { TaskRow(task: $0) } }
                }
            }
            .navigationTitle("Dashboard")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    VStack(spacing: 0) {
                        Text("Dashboard").font(.headline)
                        Text(model.dayTitle(d0)).font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    }
                }
                ToolbarItem(placement: .cancellationAction) { Button("閉じる") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button("予定を追加", systemImage: "calendar.badge.plus") { add(.event, d0) }
                        Button("タスクを追加", systemImage: "checklist") { add(.task, d0) }
                    } label: { Image(systemName: "plus") }
                        .accessibilityLabel("この日に追加")
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private func add(_ kind: EditorSeed.Kind, _ d: EpochMs) {
        let st = model.defaultStart(on: d)
        router.open(.editor(EditorSeed(kind: kind, start: st, end: st + HOUR)))
    }

    private func stat(_ value: String, _ title: String, _ tint: Color) -> some View {
        VStack(spacing: 3) {
            Text(value).font(.title2.weight(.bold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.55).foregroundStyle(tint)
            Text(title).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: 準備（起床・出発・勤務の見込み・集中モード）

    private struct Prep { var title: String; var symbol: String; var tint: Color; var value: String; var route: SheetRoute?; var tab: TasksRoute? }

    private func row(_ p: Prep) -> some View { LayerRow(title: p.title, symbol: p.symbol, tint: p.tint, value: p.value) }

    private func prepRows(_ events: [EventOccurrence], _ d0: EpochMs, _ d1: EpochMs) -> [Prep] {
        var out: [Prep] = []
        let own = model.morning.alarms.filter { $0.enabled && ($0.weekdays.isEmpty || $0.weekdays.contains(model.time.weekday(d0))) }
            .map { d0 + EpochMs($0.hour * 60 + $0.minute) * MINUTE }
        if let w = (own + model.autoWakeAlarms.filter { $0.at >= d0 && $0.at < d1 }.map(\.at)).filter({ $0 >= model.now || !model.time.isSameDay(d0, model.now) }).min() {
            out.append(Prep(title: "起床", symbol: "alarm.fill", tint: .orange, value: model.hm(w), tab: .morning))
        }
        // 今日は、これからの出発だけ
        if let o = events.first(where: { !$0.event.allDay && !model.isOtherPerson($0.event.calendarId) && ($0.departureTime ?? 0) >= max(d0, model.now) }), let leave = o.departureTime {
            out.append(Prep(title: "出発", symbol: "figure.walk", tint: .teal, value: "\(model.hm(leave))・\(o.title)", route: .event(o.id)))
        }
        for f in FocusMode.shared.targets(model: model, from: max(d0, model.now), to: d1).prefix(3) {
            var p = Prep(title: "集中モード", symbol: "lock.fill", tint: .red, value: "\(model.hm(f.since))・\(f.title)")
            switch f.kind {
            case .task(let id): p.route = .task(id)
            case .event(let id): p.route = .event(id)
            case .morning: p.tab = .morning
            case .night: p.tab = .night
            }
            // 同じ名前の行は1つに（いちばん早いもの）
            if !out.contains(where: { $0.title == p.title }) { out.append(p) }
        }
        return out
    }

    private func eventRow(_ o: EventOccurrence, _ d0: EpochMs, _ d1: EpochMs) -> some View {
        let past = o.end <= model.now
        return HStack(spacing: 12) {
            VStack(alignment: .trailing, spacing: 1) {
                if o.event.allDay { Text("終日").font(.subheadline.weight(.medium)) } else {
                    Text(o.start < d0 ? "前日〜" : model.hm(o.start)).font(.subheadline.weight(.semibold))
                    Text(o.end > d1 ? "翌日" : model.hm(o.end)).font(.caption).foregroundStyle(.secondary)
                }
            }
            .monospacedDigit().frame(width: 52, alignment: .trailing)
            Capsule().fill(model.occurrenceColor(o)).frame(width: 4, height: 34)
            VStack(alignment: .leading, spacing: 1) {
                Text(o.title).lineLimit(1)
                if let place = LiveActivityCoordinator.rawRoom(o.event) ?? o.event.placeName, !place.isEmpty {
                    Text(place).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
        }
        .foregroundStyle(past ? Color.secondary : Color.primary)
        .contentShape(Rectangle())
    }

    /// 7時〜23時の、予定もタスクも入っていない時間（今日はいまから先）
    private func free(_ events: [EventOccurrence], _ tasks: [MTTask], _ d0: EpochMs) -> Int {
        let end = d0 + 23 * HOUR
        var cursor = d0 + 7 * HOUR
        if model.time.isSameDay(d0, model.now) { cursor = max(cursor, model.now) }
        let busy = (events.filter { !$0.event.allDay && !model.isOtherPerson($0.event.calendarId) }.map { ($0.departureTime ?? $0.start, $0.end) }
            + tasks.compactMap { t in t.isDone ? nil : t.plannedStart.flatMap { s in t.plannedEnd.map { (s, $0) } } }).sorted { $0.0 < $1.0 }
        var sum: EpochMs = 0
        for b in busy where b.1 > cursor && b.0 < end { sum += max(0, b.0 - cursor); cursor = max(cursor, b.1) }
        return Int((sum + max(0, end - cursor)) / MINUTE)
    }
}

/// 日付のボタン：押すと今までどおり、長押しで Dashboard（長押しのあと、離しても押したことにしない）
struct DayPressButton<Label: View>: View {
    var action: () -> Void
    var onHold: () -> Void
    @ViewBuilder var label: Label
    @State private var held = false
    @State private var buzz = 0

    var body: some View {
        Button { if held { held = false } else { action() } } label: { label }
            // 次に押し始めたときに戻す（長押しのまま長く置いてから離しても、押したことにならない）
            .buttonStyle(PressReset { held = false })
            .simultaneousGesture(LongPressGesture(minimumDuration: 0.4).onEnded { _ in
                held = true; buzz += 1; onHold()
            })
            .sensoryFeedback(.impact(weight: .medium), trigger: buzz)
            .accessibilityAction(named: "Dashboard を開く", onHold)
    }
}

private struct PressReset: ButtonStyle {
    var onPress: () -> Void
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.6 : 1)
            .onChange(of: configuration.isPressed) { _, on in if on { onPress() } }
    }
}
