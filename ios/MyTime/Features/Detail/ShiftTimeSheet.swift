import SwiftUI
import MyTimeCore

/// 時間をずらす相手（予定の回・タスク）
struct ShiftTarget: Hashable {
    enum Kind: Hashable { case event, task }
    var kind: Kind
    /// 予定は `予定ID` または `予定ID@元の開始`、タスクはタスク ID
    var id: String
    static func event(_ id: String) -> ShiftTarget { ShiftTarget(kind: .event, id: id) }
    static func task(_ id: String) -> ShiftTarget { ShiftTarget(kind: .task, id: id) }
}

/// 時間をずらす：上に「変更前 → 変更後」、下にボタンと時刻のホイール。
/// 押すたびに変更後の時刻が変わり、右上の「移す」で一度に保存する（振ると元に戻せる）。
struct ShiftTimeSheet: View {
    var target: ShiftTarget
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var source: Source?
    /// 変更後の開始（長さは変えない）
    @State private var start: EpochMs = 0
    @State private var conflict: String?
    @State private var noSlot = false
    @State private var taps = 0
    @State private var saved = 0

    /// 開いたときの内容
    private struct Source {
        var title: String
        var start: EpochMs
        var end: EpochMs
        var tint: Color
        var allDay = false
        var isCheck = false
        var canUnplan = false
        /// 繰り返しの1回だけを動かす
        var occurrence: (masterId: String, originalStart: EpochMs)?
        var masterId: String?
        /// 一緒に動く準備の数
        var prep = 0
        var length: EpochMs { end - start }
    }

    var body: some View {
        NavigationStack {
            Group {
                if let source { content(source) } else {
                    ContentUnavailableView("動かせる時刻がありません", systemImage: "clock.badge.questionmark", description: Text("先に編集で日時を決めてください。"))
                }
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("時間をずらす")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("キャンセル") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("移す", action: save).fontWeight(.semibold).disabled(source == nil || start == source?.start)
                }
            }
        }
        .onAppear { if source == nil, let s = load() { source = s; start = s.start; refresh() } }
        .onChange(of: start) { refresh() }
        .sensoryFeedback(.selection, trigger: taps)
        .sensoryFeedback(.success, trigger: saved)
        .presentationDetents([.fraction(0.86), .large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(28)
    }

    private func content(_ s: Source) -> some View {
        ScrollView {
            VStack(spacing: 16) {
                comparison(s)
                buttons(s)
                wheel(s)
                if s.canUnplan {
                    Button("時間を外して未割当へ", systemImage: "tray") { unplan() }
                        .font(.subheadline).tint(.secondary).frame(minHeight: 40)
                }
            }
            .padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 24)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    // MARK: 変更前 → 変更後

    private func comparison(_ s: Source) -> some View {
        let changed = start != s.start
        return VStack(spacing: 12) {
            HStack(spacing: 8) {
                Circle().fill(s.tint).frame(width: 9, height: 9)
                Text(s.title).font(.subheadline.weight(.semibold)).lineLimit(1)
            }
            HStack(alignment: .center, spacing: 10) {
                side("変更前", at: s.start, s, tint: .secondary)
                Image(systemName: "arrow.right").font(.headline.weight(.semibold))
                    .foregroundStyle(changed ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.tertiary))
                side("変更後", at: start, s, tint: changed ? .accentColor : .primary)
            }
            if let note = note(s) {
                Label(note.text, systemImage: note.symbol).labelStyle(CompactLabel())
                    .font(.footnote.weight(.medium)).foregroundStyle(note.color).multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 16).padding(.horizontal, 12)
        .card()
        .animation(Motion.value, value: start)
        .animation(Motion.value, value: conflict)
    }

    private func side(_ label: String, at: EpochMs, _ s: Source, tint: Color) -> some View {
        VStack(spacing: 3) {
            Text(label).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            Text(s.allDay ? model.time.dayLabel(at) : model.hm(at))
                .font(.system(size: s.allDay ? 22 : 38, weight: .bold, design: .rounded)).monospacedDigit()
                .foregroundStyle(tint).lineLimit(1).minimumScaleFactor(0.6)
                .contentTransition(.numericText())
            if s.allDay {
                Text("終日").font(.caption).foregroundStyle(.secondary)
            } else {
                Text(s.isCheck ? model.time.dayLabel(at) : "〜\(model.hm(at + s.length))・\(model.time.dayLabel(at))")
                    .font(.caption).foregroundStyle(.secondary).monospacedDigit().lineLimit(1).minimumScaleFactor(0.75)
                    .contentTransition(.numericText())
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func note(_ s: Source) -> (text: String, symbol: String, color: Color)? {
        if noSlot { return ("2週間のうちに空きがありません", "calendar.badge.exclamationmark", .orange) }
        if start != s.start {
            if let conflict { return (conflict, "exclamationmark.triangle.fill", .orange) }
            if !s.allDay && start + s.length <= model.now { return ("今より前の時刻です", "clock.arrow.circlepath", .orange) }
            if s.prep > 0 { return ("準備\(s.prep)件も同じだけ動きます", "checklist", .secondary) }
        }
        return s.occurrence != nil ? ("この回だけを動かします", "repeat.1", .secondary) : nil
    }

    // MARK: ボタン

    @ViewBuilder
    private func buttons(_ s: Source) -> some View {
        let tomorrow = model.time.addDays(model.time.startOfDay(model.now), 1)
        let later = start >= tomorrow
        VStack(spacing: 8) {
            if s.allDay {
                HStack(spacing: 8) {
                    key("前の日") { model.time.addDays(start, -1) }
                    key("次の日") { model.time.addDays(start, 1) }
                    key("1週間後") { model.time.addDays(start, 7) }
                }
            } else {
                HStack(spacing: 8) {
                    key("−15分") { start - 15 * MINUTE }
                    key("−5分") { start - 5 * MINUTE }
                    key("+5分") { start + 5 * MINUTE }
                    key("+15分") { start + 15 * MINUTE }
                }
                HStack(spacing: 8) {
                    key("+30分") { start + 30 * MINUTE }
                    key("+1時間") { start + HOUR }
                    key("今から", symbol: "play.fill") { (model.now + 5 * MINUTE - 1) / (5 * MINUTE) * (5 * MINUTE) }
                }
                HStack(spacing: 8) {
                    key("次の空き", symbol: "calendar.badge.clock") { nextFree(s) }
                    key(later ? "次の日" : "明日", symbol: "sunrise") {
                        later ? model.time.addDays(start, 1) : tomorrow + EpochMs(model.time.minutesOfDay(start)) * MINUTE
                    }
                }
            }
        }
        .buttonRepeatBehavior(.enabled)
    }

    private func key(_ title: String, symbol: String? = nil, to next: @escaping () -> EpochMs?) -> some View {
        Button {
            taps += 1
            let value = next()
            withAnimation(Motion.pop) {
                noSlot = value == nil
                if let value { start = value }
            }
        } label: {
            HStack(spacing: 5) {
                if let symbol { Image(systemName: symbol).imageScale(.small).foregroundStyle(Color.accentColor) }
                Text(title).lineLimit(1).minimumScaleFactor(0.8)
            }
            .font(.subheadline.weight(.semibold)).monospacedDigit()
            .foregroundStyle(Color.primary)
            .frame(maxWidth: .infinity, minHeight: 46)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        }
        .buttonStyle(PressableStyle())
    }

    private func wheel(_ s: Source) -> some View {
        VStack(spacing: 0) {
            DatePicker("日付", selection: picked, displayedComponents: .date)
                .padding(.horizontal, 16).padding(.vertical, 8)
            if !s.allDay {
                Divider().padding(.leading, 16)
                DatePicker("時刻", selection: picked, displayedComponents: .hourAndMinute)
                    .datePickerStyle(.wheel).labelsHidden()
                    .frame(maxWidth: .infinity).frame(height: 160).clipped()
            }
        }
        .card()
    }

    private var picked: Binding<Date> {
        Binding(get: { model.time.date(start) }, set: { noSlot = false; start = model.time.ms($0) / MINUTE * MINUTE })
    }

    /// 今の選び方より後で、この長さが入るいちばん早い空き（押すたびに次の空きへ）
    private func nextFree(_ s: Source) -> EpochMs? {
        let minutes = max(5, Int(s.length / MINUTE))
        let from = max(model.now, start + MINUTE)
        let until = from + 14 * DAY
        let busy = busyItems(events: model.myEvents(from: from - DAY, to: until), tasks: model.tasks).filter { b in
            if target.kind == .task { return b.refId != target.id }
            return (parseOccurrenceId(b.refId)?.masterId ?? b.refId) != s.masterId || (s.occurrence != nil && b.refId != target.id)
        }
        .filter { $0.calendarID == MTCalendar.selfId }
        .map { TimeSlot(start: $0.start, end: $0.end) }
        return findSlots(minutes: minutes, busy: busy, from: from, until: until, opts: model.planOptions, time: model.time).first?.start
    }

    // MARK: 読み込み・保存

    private func load() -> Source? {
        switch target.kind {
        case .task:
            guard let t = model.tasks.first(where: { $0.id == target.id }) else { return nil }
            let tint = t.extra?["color"]?.stringValue.map { Color(hex: $0) } ?? (t.kind == .check ? .checkTask : .doTask)
            if t.kind == .check {
                guard let at = t.checkAt else { return nil }
                return Source(title: t.title, start: at, end: at + 5 * MINUTE, tint: tint, isCheck: true)
            }
            guard let s = t.plannedStart, let e = t.plannedEnd, e > s else { return nil }
            return Source(title: t.title, start: s, end: e, tint: tint, canUnplan: t.status == .notStarted && !t.isAutoMorning && !t.isAutoNight)
        case .event:
            let parsed = parseOccurrenceId(target.id)
            let id = parsed?.masterId ?? target.id
            guard let ev = model.events.first(where: { $0.id == id }) else { return nil }
            let repeats = ev.recurrence != nil
            let original = repeats ? parsed?.originalStart ?? ev.start : nil
            let ex = original.flatMap { o in ev.exceptions.first { $0.originalStart == o && $0.kind == .override } }
            let shown = ev.applyingOccurrence(ex)
            let s = ex?.start ?? original ?? ev.start
            let e = ex?.end ?? s + (ev.end - ev.start)
            let prep = repeats ? 0 : model.tasks.filter { $0.sourceEventId == id && $0.status == .notStarted && !$0.isCancelled && !$0.isArchived && $0.plannedStart != nil && $0.plannedEnd != nil }.count
            return Source(title: shown.title, start: s, end: e, tint: Color(hex: model.eventColor(shown)), allDay: shown.allDay,
                          occurrence: original.map { (id, $0) }, masterId: id, prep: prep)
        }
    }

    private func refresh() {
        guard let s = source, start != s.start, !s.allDay, !s.isCheck else { conflict = nil; return }
        conflict = ScheduleConflicts.summary(model.conflicts(start: start, end: start + s.length, excludingEvent: s.masterId,
                                                             excludingTask: target.kind == .task ? target.id : nil), time: model.time)
    }

    private func save() {
        guard let s = source, start != s.start else { return }
        let ok = model.shiftTime(target, from: s.start, end: s.end, to: start, occurrence: s.occurrence, isCheck: s.isCheck, allDay: s.allDay)
        if ok { saved += 1; dismiss() }
    }

    private func unplan() {
        guard let t = model.repo.task(target.id) else { return }
        if model.unplanTask(t) { dismiss() }
    }
}

extension AppModel {
    /// 予定・タスクを、長さを変えずに動かす（準備も一緒に動く。繰り返しの予定はその回だけ）。振ると元に戻せる
    @discardableResult
    func shiftTime(_ target: ShiftTarget, from start: EpochMs, end: EpochMs, to new: EpochMs,
                   occurrence: (masterId: String, originalStart: EpochMs)?, isCheck: Bool = false, allDay: Bool = false) -> Bool {
        guard new != start else { return false }
        let message = allDay ? "\(time.dayLabel(new))に移しました"
            : time.isSameDay(new, now) ? "\(hm(new))に移しました" : "\(time.dayLabel(new)) \(hm(new))に移しました"
        if isCheck {
            guard let before = repo.task(target.id) else { return false }
            var t = before
            t.checkAt = new
            return perform(message, undo: { try self.repo.saveTask(before, isNew: false) }) { try repo.saveTask(t, isNew: false) }
        }
        if let o = occurrence {
            guard let before = repo.event(o.masterId) else { return false }
            let mornings = handPlacedMornings(on: [start, new])
            return perform(message, undo: {
                try self.repo.saveEvent(before, isNew: false)
                try self.restoreMornings(mornings)
            }) {
                try repo.store.transaction {
                    try repo.editOccurrence(masterId: o.masterId, originalStart: o.originalStart, start: new, end: new + (end - start))
                    if !allDay { for day in Set([start, new].map(time.startOfDay)) { try repo.releaseAutoMorning(day: day, time: time) } }
                }
            }
        }
        let title = target.kind == .task ? repo.task(target.id)?.title : repo.event(target.id)?.title
        let plan = shiftProposal(entity: target.kind == .task ? .task : .event, id: target.id, title: title ?? "", start: start, end: end,
                                 deltaMin: Int((new - start) / MINUTE), tasks: tasks, busy: [])
        let mornings = target.kind == .event ? handPlacedMornings(on: [start, new]) : []
        var undo: ProposalUndo?
        return perform(message, undo: {
            if let undo { try self.repo.undoProposal(undo) }
            try self.restoreMornings(mornings)
        }) {
            try repo.store.transaction {
                undo = try repo.applyProposal(plan)
                // 予定が動いたら、まだ始めていない自動の朝を新しい出発に合わせ直す
                if target.kind == .event && !allDay { for day in Set([start, new].map(time.startOfDay)) { try repo.releaseAutoMorning(day: day, time: time) } }
            }
        }
    }

    /// 手で動かしてあった朝の準備（取り消したときに元の時刻へ戻すための控え）
    func handPlacedMornings(on days: [EpochMs]) -> [MTTask] {
        repo.tasks().filter { t in
            guard t.isAutoMorning, t.status == .notStarted, !MorningAuto.canReposition(t), let s = t.plannedStart else { return false }
            return days.contains { time.isSameDay($0, s) }
        }
    }
    func restoreMornings(_ list: [MTTask]) throws {
        for m in list where repo.task(m.id)?.status == .notStarted { try repo.saveTask(m, isNew: false) }
    }

    /// 時刻を外して未割当へ
    @discardableResult
    func unplanTask(_ task: MTTask) -> Bool {
        var c = task
        c.plannedStart = nil; c.plannedEnd = nil
        // 前に決めた日付だけの指定も外す（残すと未割当ではなくその日に戻る）
        if c.extra?["onDay"] != nil { c.extra = (c.extra ?? .object([:])).merging(.object(["onDay": .null])) }
        return perform("未割当へ移しました", undo: { try self.repo.saveTask(task, isNew: false) }) { try repo.saveTask(c, isNew: false) }
    }
}
