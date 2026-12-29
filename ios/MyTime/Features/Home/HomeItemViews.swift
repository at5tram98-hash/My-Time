import SwiftUI
import MyTimeCore

// ホームの中の、項目1つの画面と、忘れそうなことの一覧。その場で片づけられるようにする

/// タスクの行：丸で完了、押すとホームの中のそのタスクへ、長押しで操作
struct HomeTaskRow<Trailing: View>: View {
    var task: MTTask
    var day: EpochMs
    var detail: String?
    @ViewBuilder var trailing: Trailing
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(HomeNavigator.self) private var nav

    init(task: MTTask, day: EpochMs, detail: String? = nil, @ViewBuilder trailing: () -> Trailing) {
        self.task = task; self.day = day; self.detail = detail; self.trailing = trailing()
    }

    var body: some View {
        HStack(spacing: 12) {
            Button {
                if task.isDone { nav.go(.item(day, .task(task.id))) } else { withAnimation(Motion.value) { model.completeTask(task.id) } }
            } label: {
                Image(systemName: task.isDone ? "checkmark.circle.fill" : "circle").font(.title2)
                    .foregroundStyle(task.isDone ? Color.green : Color.secondary)
                    .frame(width: 34, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(task.isDone ? "完了ずみ" : "完了にする")
            Button { nav.go(.item(day, .task(task.id))) } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(MorningMerge.title(task.title)).foregroundStyle(task.isDone ? Color.secondary : Color.primary).lineLimit(1)
                    if let line = detail ?? time { Text(line).font(.subheadline).foregroundStyle(.secondary).monospacedDigit().lineLimit(1) }
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            trailing
        }
        .contextMenu { RefMenu(ref: .task(task.id), model: model, router: router) }
    }

    private var time: String? {
        if let c = task.checkAt, task.kind == .check { return model.hm(c) }
        guard let s = task.plannedStart else { return nil }
        return task.plannedEnd.map { "\(model.hm(s))〜\(model.hm($0))" } ?? model.hm(s)
    }
}

extension HomeTaskRow where Trailing == EmptyView {
    init(task: MTTask, day: EpochMs) { self.init(task: task, day: day, detail: nil) { EmptyView() } }
}

/// 行の右の小さなボタン
private struct RowPill: View {
    var title: String
    var tint: Color = .blue
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(tint).lineLimit(1)
                .padding(.horizontal, 12).frame(minHeight: 34)
                .background(tint.opacity(0.13), in: Capsule())
        }
        .buttonStyle(PressableStyle())
        .fixedSize()
    }
}

// MARK: - 忘れそうなこと

struct DayRemindDetail: View {
    var day: EpochMs
    var kind: DashboardBrief.Reminder.Kind?
    var tick = Date.distantPast
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(HomeNavigator.self) private var nav
    @State private var ticks = 0

    var body: some View {
        let board = model.dayBoard(day, now: model.now)
        let groups = board.groups.filter { kind == nil || $0.kind == kind }
        let ids = Set(groups.flatMap(\.taskIds))
        let tasks = Dictionary(model.tasks.filter { ids.contains($0.id) }.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        // 持ち物は、最後の1つを確認したあとも一覧を残す（押し間違いをすぐ戻せる）
        let packing = kind == .belongings || groups.contains { $0.kind == .belongings }
        List {
            ForEach(groups.filter { $0.kind != .belongings }) { g in
                Section {
                    content(g, tasks, board)
                    if g.kind == .late, g.count > 1 {
                        Button("すべて今日へ移す") { withAnimation(Motion.value) { model.moveToToday(g.taskIds) } }
                    }
                } header: { header(g.kind, g.count) }
            }
            if packing { belongings(board.brief.day) }
        }
        .overlay {
            if groups.isEmpty && !packing { ContentUnavailableView("片づきました", systemImage: "checkmark.circle") }
        }
        .sensoryFeedback(.selection, trigger: ticks)
        .navigationTitle(kind?.label ?? "忘れそうなこと")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func header(_ k: DashboardBrief.Reminder.Kind, _ count: Int?) -> some View {
        HStack(spacing: 6) {
            Image(systemName: k.symbol).foregroundStyle(k.tint)
            Text(k.label)
            if let count { Text("\(count)").monospacedDigit() }
        }
        .font(.subheadline.weight(.semibold))
    }

    @ViewBuilder
    private func content(_ g: DashboardBrief.ReminderGroup, _ tasks: [String: MTTask], _ board: DayBoard) -> some View {
        let day = board.brief.day
        switch g.kind {
        case .late:
            ForEach(g.taskIds, id: \.self) { id in
                if let t = tasks[id] {
                    HomeTaskRow(task: t, day: day, detail: t.plannedEnd.map { "\(model.relativeDayLabel($0)) \(model.hm($0)) まで" }) {
                        RowPill(title: "今日へ") { withAnimation(Motion.value) { model.moveToToday([id]) } }
                    }
                }
            }
        case .deadline:
            ForEach(g.items) { r in
                if case .task(let id)? = r.ref, let t = tasks[id] {
                    HomeTaskRow(task: t, day: day, detail: r.detail) {
                        if t.plannedStart == nil, t.kind == .do, board.brief.phase != .past {
                            RowPill(title: "空きへ") { withAnimation(Motion.value) { model.placeTask(id, in: board.brief.slots) } }
                        }
                    }
                }
            }
        case .unassigned:
            ForEach(g.taskIds, id: \.self) { id in
                if let t = tasks[id] {
                    HomeTaskRow(task: t, day: day, detail: t.estimateMinutes.map(durationLabel)) {
                        RowPill(title: "空きへ") { withAnimation(Motion.value) { model.placeTask(id, in: board.brief.slots) } }
                    }
                }
            }
        case .overlap:
            ForEach(g.items) { r in overlap(r, tasks, board) }
        case .note:
            ForEach(g.items) { r in
                if let ref = r.ref {
                    Button { nav.go(.item(day, ref)) } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            if let d = r.detail { Text(d).foregroundStyle(Color.primary).lineLimit(3) }
                            Text(r.title).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                        }
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        case .belongings: EmptyView()
        }
    }

    /// 重なっている2つ。どちらかをずらす
    private func overlap(_ r: DashboardBrief.Reminder, _ tasks: [String: MTTask], _ board: DayBoard) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let d = r.detail { Text(d).font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(.red) }
            ForEach(r.refs, id: \.self) { ref in
                HStack(spacing: 12) {
                    Button { nav.go(.item(board.brief.day, ref)) } label: {
                        HStack(spacing: 10) {
                            Capsule().fill(color(ref, board)).frame(width: 4, height: 28)
                            Text(title(ref, tasks, board)).foregroundStyle(Color.primary).lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .frame(minHeight: 40).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    RowPill(title: "ずらす") {
                        switch ref {
                        case .task(let id): router.open(.shift(.task(id)))
                        case .event(let id): router.open(.shift(.event(id)))
                        }
                    }
                }
            }
        }
        .padding(.vertical, 4)
    }

    private func title(_ ref: DashboardBrief.Ref, _ tasks: [String: MTTask], _ board: DayBoard) -> String {
        switch ref {
        case .task(let id): return tasks[id]?.title ?? "タスク"
        case .event(let id): return board.events.first { $0.id == id }?.title ?? "予定"
        }
    }

    private func color(_ ref: DashboardBrief.Ref, _ board: DayBoard) -> Color {
        guard case .event(let id) = ref, let o = board.events.first(where: { $0.id == id }) else { return .teal }
        return model.occurrenceColor(o)
    }

    @ViewBuilder
    private func belongings(_ day: EpochMs) -> some View {
        let context = model.belongingsContext(for: day)
        let items = model.belongingsItems(for: context)
        Section {
            ForEach(items) { item in
                Button {
                    if model.checkBelongings([item.id], on: !item.done, context: context) { ticks += 1 }
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: item.done ? "checkmark.circle.fill" : "circle").font(.title2)
                            .foregroundStyle(item.done ? Color.green : Color.secondary)
                        Text(item.name).foregroundStyle(item.done ? Color.secondary : Color.primary)
                        Spacer(minLength: 0)
                    }
                    .frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            if items.isEmpty { Text("持ち物はありません").foregroundStyle(.secondary) }
            Button("持ち物の画面を開く") { router.closeAll(); router.openTasks(.belongings) }
        } header: {
            let left = items.filter { !$0.done }.count
            header(.belongings, left > 0 ? left : nil)
        }
    }
}

// MARK: - 項目1つ

/// 停留所を押して進む、予定・タスク1つの画面。大きな時刻と、よく使う操作だけ。全部の項目は「すべて見る」から
struct DayItemDetail: View {
    var day: EpochMs
    var ref: DashboardBrief.Ref
    var tick = Date.distantPast
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(HomeNavigator.self) private var nav

    var body: some View {
        let now = model.now
        List {
            switch ref {
            case .event(let id):
                if let o = model.boardEvent(id, on: day) { event(o, now) } else { missing }
            case .task(let id):
                if let t = model.tasks.first(where: { $0.id == id }) { task(t, now) } else { missing }
            }
        }
        .navigationTitle(isEvent ? "予定" : "タスク")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if exists { ToolbarItem(placement: .primaryAction) {
                Menu {
                    RefMenu(ref: ref, model: model, router: router)
                    if let at = startAt {
                        Section { Button("カレンダーで見る", systemImage: "calendar") { router.openCalendar(at: at, model: model) } }
                    }
                } label: { Image(systemName: "ellipsis.circle") }
                    .accessibilityLabel("この項目の操作")
            } }
        }
    }

    private var isEvent: Bool { if case .event = ref { return true }; return false }

    /// 消した項目には、操作を出さない
    private var exists: Bool {
        switch ref {
        case .event(let id): return model.boardEvent(id, on: day) != nil
        case .task(let id): return model.tasks.contains { $0.id == id }
        }
    }

    private var startAt: EpochMs? {
        switch ref {
        case .event(let id): return model.boardEvent(id, on: day)?.start
        case .task(let id): return model.tasks.first { $0.id == id }.flatMap { $0.checkAt ?? $0.plannedStart }
        }
    }

    private var missing: some View {
        ContentUnavailableView("この項目は見つかりません", systemImage: "questionmark.circle").listRowBackground(Color.clear)
    }

    /// 大きな標識と時刻。最中なら、残りの輪
    private func hero(title: String, symbol: String, tint: Color, start: EpochMs?, end: EpochMs?, live: Bool, faded: Bool, now: EpochMs) -> some View {
        VStack(spacing: 8) {
            if live, let start, let end, end > now, end > start {
                RingGauge(value: Double(end - now) / Double(end - start), tint: tint, size: 124, line: 12) {
                    RingTime(minutes: Int((end - now + MINUTE - 1) / MINUTE), size: 124)
                }
            } else {
                StopPuck(symbol: symbol, tint: tint, size: 104, faded: faded)
            }
            Text(title).font(.title2.weight(.bold)).multilineTextAlignment(.center).lineLimit(3)
            if let start {
                // 別の日のもの（やり残し・動かした予定）は、日付も出す
                Text((model.time.isSameDay(start, day) ? "" : model.relativeDayLabel(start) + " ") + (end.map { "\(model.hm(start))〜\(model.hm($0))" } ?? model.hm(start)))
                    .font(.system(.title3, design: .rounded).weight(.medium)).monospacedDigit().foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
    }

    /// 横に並ぶ、よく使う操作
    private struct Act: Identifiable { var title: String; var symbol: String; var tint: Color; var run: () -> Void; var id: String { title } }

    private func acts(_ xs: [Act]) -> some View {
        HStack(spacing: 10) {
            ForEach(xs) { a in
                Button(action: a.run) {
                    VStack(spacing: 5) {
                        Image(systemName: a.symbol).font(.title3.weight(.semibold)).frame(height: 24)
                        Text(a.title).font(.footnote.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
                    }
                    .foregroundStyle(a.tint.deepened)
                    .frame(maxWidth: .infinity, minHeight: 64)
                    .card(radius: 16)
                }
                .buttonStyle(PressableStyle())
            }
        }
        .listRowInsets(EdgeInsets())
        .listRowBackground(Color.clear)
    }

    @ViewBuilder
    private func event(_ o: EventOccurrence, _ now: EpochMs) -> some View {
        let next = DashboardBrief.nextOf(o)
        let day0 = model.time.startOfDay(day)
        Section {
            hero(title: o.title, symbol: o.event.specType.map { model.specSymbol($0) } ?? "calendar", tint: model.occurrenceColor(o),
                 start: o.event.allDay ? nil : o.start, end: o.event.allDay ? nil : o.end,
                 live: !o.event.allDay && o.start <= now && o.end > now, faded: o.end <= now, now: now)
        }
        Section {
            acts(eventActs(o))
        }
        let trip = model.dayBoard(day0, now: now).transit.flatMap { $0.ref == ref && !$0.returning ? $0 : nil }
        if let trip, trip.phase == .moving {
            Section {
                Button { nav.go(.leave(day0, ref)) } label: { TripGauge(trip: trip, now: now, height: 140).padding(.vertical, 8).contentShape(Rectangle()) }.buttonStyle(.plain)
            }
        } else if trip == nil, next.leaveAt != nil, o.start > now {
            Section {
                Button { nav.go(.leave(day0, ref)) } label: {
                    LeaveGauge(timeline: model.leaveTimeline(for: next, on: day0, now: now), today: model.time.isSameDay(day0, now), now: now, height: 130)
                        .padding(.vertical, 8).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        Section {
            if let p = next.place, !p.isEmpty { LayerRow(title: "場所", symbol: "mappin.and.ellipse", tint: .red, value: p) }
            let notes = o.event.notes.trimmingCharacters(in: .whitespacesAndNewlines)
            if !notes.isEmpty { Text(notes).lineLimit(6) }
            Button("すべて見る") { router.open(.event(o.id)) }
        }
    }

    @ViewBuilder
    private func task(_ t: MTTask, _ now: EpochMs) -> some View {
        let start = t.kind == .check ? t.checkAt : t.plannedStart
        let spec = t.specType
        let symbol = spec.map { model.specSymbol($0) } ?? IconMap.symbol(t.icon)
        Section {
            hero(title: MorningMerge.title(t.title), symbol: t.isDone ? "checkmark" : symbol == "circle" ? "checklist" : symbol, tint: spec.map { model.specTint($0) } ?? .teal,
                 start: start, end: t.plannedEnd, live: t.status == .running, faded: t.isDone, now: now)
        }
        if !t.isDone { Section { acts(taskActs(t)) } }
        Section {
            // 丸で完了・未完了、長押しして横になぞると実績（タスクの一覧と同じ行）
            TaskRow(task: t)
            if let d = t.deadline, !t.isDone {
                LayerRow(title: "締切", symbol: "flag.fill", tint: .red, value: "\(model.relativeDayLabel(d)) \(model.hm(d))", valueTint: d < now ? .red : nil)
            }
            let notes = t.notes.trimmingCharacters(in: .whitespacesAndNewlines)
            if !notes.isEmpty { Text(notes).lineLimit(6) }
            Button("すべて見る") { router.open(.task(t.id)) }
        }
    }

    private func eventActs(_ o: EventOccurrence) -> [Act] {
        var out: [Act] = [Act(title: "ずらす", symbol: "clock.arrow.2.circlepath", tint: .blue) { router.open(.shift(.event(o.id))) }]
        if let place = AppleMaps.place(of: o.event) {
            out.append(Act(title: "経路", symbol: "map.fill", tint: .green) { Task { await AppleMaps.openDirections(to: place) } })
        }
        out.append(Act(title: "編集", symbol: "pencil", tint: .orange) { router.open(.editor(EditorSeed(kind: .event, eventId: o.masterId))) })
        return out
    }

    private func taskActs(_ t: MTTask) -> [Act] {
        var out: [Act] = []
        guard !t.isDone, !t.isCancelled, !t.followsClock else { return out }
        if t.usesRoutineScreen {
            return [Act(title: "準備を開く", symbol: "list.bullet", tint: .blue) { router.open(.task(t.id)) }]
        }
        if t.kind == .do, t.status == .notStarted || t.status == .paused {
            out.append(Act(title: t.status == .paused ? "再開" : "開始", symbol: "play.fill", tint: .blue) { model.startTask(t, router: router) })
        }
        out.append(Act(title: t.kind == .check ? t.checkActionTitle : "完了", symbol: "checkmark", tint: .green) { withAnimation(Motion.value) { model.completeTask(t.id) } })
        if t.status == .notStarted, t.plannedStart != nil, t.plannedEnd != nil {
            out.append(Act(title: "10分あと", symbol: "goforward.10", tint: .orange) { withAnimation(Motion.value) { model.delayTask(t.id, minutes: 10) } })
        } else if t.status == .notStarted, t.kind == .do {
            out.append(Act(title: "空きへ", symbol: "calendar.badge.plus", tint: .orange) {
                withAnimation(Motion.value) { model.placeTask(t.id, in: model.dayBoard(day, now: model.now).brief.slots) }
            })
        }
        return out
    }
}
