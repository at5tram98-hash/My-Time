import SwiftUI
import MyTimeCore

/// ホームと「この日」の画面が出す中身を1つにまとめたもの。計算は Core の DashboardBrief、ここは材料を集めるだけ
struct DayBoard {
    var brief: DashboardBrief
    var advice: [AIAdvice]
    /// その日の勤務（見込みの額つき）
    var shifts: [ShiftLine]
    /// 今月の給与の見込みと、次の支給
    var monthPay: Int
    var payday: PayrollMath.Payment?
    /// 今日を見ているときの、明日の持ち物の残り
    var tomorrowBelongings: Int
    var tasks: [MTTask]
    var events: [EventOccurrence]
    /// 「今日の流れ」で最初に見せる停留所と、停留所の記号・色
    var route: DashboardBrief.RouteWindow
    var looks: [String: StopLook]
    /// いまの移動（今日だけ）
    var transit: DashboardBrief.Transit?
    /// 次の予定まで（準備・余裕・移動の内訳）
    var leave: DashboardBrief.LeaveTimeline?
    var groups: [DashboardBrief.ReminderGroup]
    var progress: DashboardBrief.Progress
    var night: DashboardBrief.NightBand?
    /// 今月の終わった勤務・これからの勤務・週ごと・次の勤務
    var payDone: Int
    var payPlanned: Int
    var payWeeks: [DashboardBrief.PayWeek]
    var nextShift: ShiftLine?
    /// 移動の途中だけ
    var moving: DashboardBrief.Transit? { transit.flatMap { $0.phase == .moving ? $0 : nil } }
}

/// 停留所の見た目（種類の記号と色）
struct StopLook {
    var symbol: String
    var tint: Color
}

/// ホームだけの好み（この端末だけ）
enum HomePrefs {
    /// カードの順番と、消したカード（HomeLayout）
    static let cards = "pref.home.cards"
    /// 朝の準備の計画が無い外出で、出る前にかける身支度（分）
    static let outPrep = "pref.home.outPrep"
    static let outPrepDefault = 15
    /// 身支度のあとの余裕（分）
    static let outMargin = 5
}

@MainActor
private enum DayBoardMemo {
    struct Key: Equatable { var revision: Int; var minute: EpochMs; var departure: Int; var prep: Int; var trip: Int; var preparing: Bool }
    static var values: [EpochMs: (key: Key, board: DayBoard)] = [:]
}

extension AppModel {
    /// その日の中身。1分ごと・データが変わるごとに1回だけ計算し、同じ間は覚えた分を返す。
    /// active が false（ほかのタブを見ている間）は、覚えた分をそのまま返して計算しない
    func dayBoard(_ anyDay: EpochMs, now: EpochMs, active: Bool = true) -> DayBoard {
        let day = time.startOfDay(anyDay)
        if !active, let last = DayBoardMemo.values[day] { return last.board }
        // 覚えた分を返すときも見張る（変わったら描き直す）
        _ = (tasks, events, subtasks, calendars, settings, belongingsCatalog, employers)
        _ = (departureRevision, specDisplay, wakeRule)
        let key = DayBoardMemo.Key(revision: dataRevision, minute: now / MINUTE, departure: departureRevision, prep: Prefs.int(HomePrefs.outPrep, HomePrefs.outPrepDefault),
                                    trip: TripMarks.shared.revision, preparing: morning.active != nil)
        if let hit = DayBoardMemo.values[day], hit.key == key { return hit.board }
        let board = makeDayBoard(day, now: now)
        if DayBoardMemo.values.count > 12 { DayBoardMemo.values.removeAll() }
        DayBoardMemo.values[day] = (key, board)
        return board
    }

    private func makeDayBoard(_ day: EpochMs, now: EpochMs) -> DayBoard {
        let next = time.addDays(day, 1)
        let isToday = time.isSameDay(day, now)
        let own = myEvents(from: time.addDays(day, -1), to: time.addDays(day, 2))
        let brief = DashboardBrief.make(.init(
            // 実際の時間を記録した予定は、その時間で「いま」と「次」を決める
            day: day, now: now, events: own.map { $0.shown(now: now) }, tasks: listTasks, subtasks: subtasks,
            belongings: day >= time.startOfDay(now) ? leftBelongings(on: day, events: own, now: now) : [],
            cleaning: isToday ? CleaningPlan.dueItems(in: cleaning, at: now, time: time) : [],
            wakes: wakeTimes(on: day) + wakeTimes(on: next),
            options: planOptions), time: time)
        let pay = employers.isEmpty ? nil : PayrollMath.summary(model: self)
        let dayEvents = own.filter { $0.start < next && $0.end > day }
        let dayTasks = calendarTasksForDay(listTasks, day: day, now: now, time: time)
        var weeks: [DashboardBrief.PayWeek] = []
        if !employers.isEmpty, let m = time.calendar.dateInterval(of: .month, for: time.date(now)) {
            let lines = PayrollMath.lines(model: self, from: time.ms(m.start), to: time.ms(m.end))
            // 月ごとの定額の交通費は、勤務先ごとに最初の勤務へ足す（棒の合計を「今月の見込み」とそろえる）
            var fare: [String: Int] = [:]
            for e in employers where e.pay.transportMode == .monthly {
                if let first = lines.filter({ $0.employerId == e.id }).min(by: { $0.end < $1.end }) { fare[first.id] = max(0, e.pay.transportAmount) }
            }
            weeks = DashboardBrief.payWeeks(lines.map { (start: $0.start, end: $0.end, yen: $0.planned.total + (fare[$0.id] ?? 0)) }, monthOf: now, time: time)
        }
        let trip = isToday ? transit(among: own, now: now) : nil
        var looks = stopLooks(brief.stops, events: dayEvents)
        if let trip { looks[DashboardBrief.tripStop(trip).id] = StopLook(symbol: trip.mode(at: now).symbol, tint: .blue) }
        // 着いたあとは、出発までではなく、始まるまで
        var ahead = brief.next
        if let trip, trip.phase == .arrived, ahead?.ref == trip.ref { ahead?.leaveAt = nil }
        return DayBoard(
            brief: brief,
            advice: AIAdvice.active(settings, on: day, now: now, time: time),
            shifts: employers.isEmpty ? [] : PayrollMath.lines(model: self, from: day, to: next),
            monthPay: pay?.total ?? 0, payday: pay?.payday,
            tomorrowBelongings: isToday ? leftBelongings(on: next, events: own, now: now).count : 0,
            tasks: orderHomeTasks(dayTasks, now: now),
            events: dayEvents,
            route: DashboardBrief.routeWindow(brief.stops, phase: brief.phase, transit: trip),
            looks: looks,
            transit: trip,
            leave: ahead.map { leaveTimeline(for: $0, on: day, now: now) },
            groups: DashboardBrief.groups(brief.reminders),
            progress: DashboardBrief.progress(tasks: dayTasks, events: dayEvents, now: now),
            night: brief.prep.flatMap(DashboardBrief.nightBand),
            payDone: pay?.done ?? 0, payPlanned: pay?.planned ?? 0, payWeeks: weeks, nextShift: pay?.next)
    }

    /// 予定の回。この日に無ければ（日付が変わってすぐの予定・別の日へ動かした予定）、元の予定から探す
    func boardEvent(_ id: String, on day: EpochMs) -> EventOccurrence? {
        if let o = dayBoard(day, now: now).events.first(where: { $0.id == id }) { return o }
        let parsed = parseOccurrenceId(id)
        guard let e = events.first(where: { $0.id == parsed?.masterId ?? id }) else { return nil }
        let moved = parsed.flatMap { p in e.exceptions.first { $0.originalStart == p.originalStart } }
        let start = moved?.start ?? parsed?.originalStart ?? e.start
        return myEvents(from: start, to: moved?.end ?? start + max(MINUTE, e.end - e.start)).first { $0.id == id }
    }

    private func stopLooks(_ stops: [DashboardBrief.Stop], events: [EventOccurrence]) -> [String: StopLook] {
        let byId = Dictionary(events.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var out: [String: StopLook] = [:]
        for s in stops {
            switch (s.kind, s.ref) {
            case (.departure, _): out[s.id] = StopLook(symbol: "figure.walk", tint: .orange)
            case (.morning, _): out[s.id] = StopLook(symbol: "sunrise.fill", tint: .orange)
            case (.night, _): out[s.id] = StopLook(symbol: "moon.stars.fill", tint: .indigo)
            case (_, .event(let id)):
                out[s.id] = StopLook(symbol: s.spec.map { specSymbol($0) } ?? "calendar", tint: byId[id].map { occurrenceColor($0) } ?? .blue)
            case (_, .task(let id)):
                let task = tasks.first { $0.id == id }, symbol = s.spec.map { specSymbol($0) } ?? IconMap.symbol(task?.icon)
                // 自分で付けた色があれば、それを使う（カレンダー・実行中の画面と同じ）
                let own = task?.extra?["color"]?.stringValue.map { Color(hex: $0) }
                out[s.id] = StopLook(symbol: symbol == "circle" ? "checklist" : symbol, tint: own ?? s.spec.map { specTint($0) } ?? .teal)
            }
        }
        return out
    }

    /// 予定1つの「家を出るまで」。今日はいまから、ほかの日は起きる時刻（無ければ準備の始まり）から
    func leaveTimeline(for next: DashboardBrief.Next, on day: EpochMs, now: EpochMs) -> DashboardBrief.LeaveTimeline {
        let prep = outingPrep(for: next, on: day)
        var from = now
        if !time.isSameDay(day, now) {
            let start = min(prep?.start ?? next.deadline, next.deadline)
            from = min(wakeTimes(on: day).min() ?? start, start)
        }
        return DashboardBrief.leaveTimeline(from: from, leaveAt: next.leaveAt, arriveAt: next.start, prep: prep)
    }

    /// 出る前の準備：朝の準備の計画がその予定に合わせてあればその時刻、無ければ決めてある身支度の長さ。朝の準備を終えていれば nil
    private func outingPrep(for next: DashboardBrief.Next, on day: EpochMs) -> TimeSlot? {
        guard let leave = next.leaveAt, case .event(let id) = next.ref else { return nil }
        if let plan = scheduledMorningPlan(on: day), plan.start < leave, plan.end <= leave,
           plan.anchor.id == "event:\(id)" || plan.anchor.id.hasPrefix("manual:") {
            let finished = morningTask(on: day)?.isDone == true
                || morning.history.contains { $0.cancelledAt == nil && time.isSameDay($0.startedAt, day) }
            return finished ? nil : TimeSlot(start: plan.start, end: plan.end)
        }
        // 前の予定からそのまま向かうときは、家での身支度は無い
        let minutes = next.chained ? 0 : Prefs.int(HomePrefs.outPrep, HomePrefs.outPrepDefault)
        guard minutes > 0 else { return nil }
        let end = leave - EpochMs(HomePrefs.outMargin) * MINUTE
        return TimeSlot(start: end - EpochMs(minutes) * MINUTE, end: end)
    }

    /// まだ確認していない持ち物。これから出かけないなら、いつもの持ち物は数えない（家にいる日に催促しない）
    private func leftBelongings(on day: EpochMs, events: [EventOccurrence], now: EpochMs) -> [String] {
        let end = time.addDays(day, 1)
        let ahead = events.filter { $0.start >= max(day, now) && $0.start < end }
        guard !ahead.isEmpty else { return [] }
        let goesOut = ahead.contains { ($0.departureTime ?? 0) > now }
        return belongingsItems(for: belongingsContext(for: day)).filter { !$0.done && (goesOut || !$0.regular) }.map(\.name)
    }

    /// その日に鳴る起床アラーム（自分で決めたものと、自動のもの）
    private func wakeTimes(on day: EpochMs) -> [EpochMs] {
        let next = time.addDays(day, 1), weekday = time.weekday(day)
        let manual = morning.alarms.filter { $0.enabled && ($0.weekdays.isEmpty || $0.weekdays.contains(weekday)) }
            .map { time.at(day: day, hour: $0.hour, minute: $0.minute) }
        return manual + autoWakeAlarms.map(\.at).filter { $0 >= day && $0 < next }
    }
}

// MARK: - 押したときの動き

extension DashboardBrief.Ref {
    var route: SheetRoute {
        switch self {
        case .event(let id): return .event(id)
        case .task(let id): return .task(id)
        }
    }
}

@MainActor
extension AppModel {
    /// 空き時間に入れる（時刻を決める。振ると元に戻せる）
    func putInSlot(_ fit: DashboardBrief.Fit) {
        guard case .task(let id)? = fit.ref, let before = tasks.first(where: { $0.id == id }) else { return }
        var t = before
        t.plannedStart = fit.start
        t.plannedEnd = fit.start + EpochMs(fit.minutes) * MINUTE
        perform("\(hm(fit.start))に入れました", undo: { try self.repo.saveTask(before, isNew: false) }) { try repo.saveTask(t, isNew: false) }
    }

    /// 終わらなかったタスクを今日へ（日付だけ。時刻は決め直す）
    func moveToToday(_ ids: [String]) {
        let before = tasks.filter { ids.contains($0.id) && !$0.isDone }
        guard !before.isEmpty else { return }
        let today = time.startOfDay(now)
        perform("\(before.count)件を今日へ移しました", undo: {
            try self.repo.store.transaction { for t in before { try self.repo.saveTask(t, isNew: false) } }
        }) {
            try repo.store.transaction {
                for var t in before {
                    t.plannedStart = nil; t.plannedEnd = nil
                    t.extra = (t.extra ?? .object([:])).merging(.object(["onDay": .number(Double(today))]))
                    try repo.saveTask(t, isNew: false)
                }
            }
        }
    }

    func finishTask(_ id: String) {
        perform("完了しました", undo: { try self.repo.taskAction(id, .undoFinish) }) { try repo.taskAction(id, .finish) }
    }

    /// 完了にする。まだ始めていないタスクは、始めてから終える（一覧の丸と同じ）。確認のタスクは確認済みに
    func completeTask(_ id: String) {
        guard let before = repo.task(id), !before.isDone else { return }
        if before.kind == .check {
            perform("確認しました", undo: { try self.repo.toggleCheck(id) }) { try repo.toggleCheck(id) }
            return
        }
        guard before.status == .notStarted, before.specType != .morning else { finishTask(id); return }
        perform("完了しました", undo: { try self.repo.saveTask(before, isNew: false) }) {
            try repo.store.transaction {
                try repo.taskAction(id, .start)
                try repo.taskAction(id, .finish)
            }
        }
    }

    /// 時刻を決めたタスクを、その分だけ後へ
    func delayTask(_ id: String, minutes: Int) {
        guard let before = repo.task(id), before.status == .notStarted, let start = before.plannedStart, before.plannedEnd != nil else { return }
        perform("\(minutes)分あとへずらしました", undo: { try self.repo.saveTask(before, isNew: false) }) {
            try repo.moveTask(id, newStart: start + EpochMs(minutes) * MINUTE)
        }
    }

    /// 入る長さの、いちばん早い空きへ入れる
    func placeTask(_ id: String, in slots: [TimeSlot]) {
        guard let before = repo.task(id) else { return }
        let length = EpochMs(max(5, before.estimateMinutes ?? 30)) * MINUTE
        guard let slot = slots.first(where: { $0.end - $0.start >= length }) else {
            errorMessage = "\(length / MINUTE)分入る空き時間がありません"
            return
        }
        var t = before
        t.plannedStart = slot.start; t.plannedEnd = slot.start + length
        let placed = t
        perform("\(hm(slot.start))に入れました", undo: { try self.repo.saveTask(before, isNew: false) }) { try repo.saveTask(placed, isNew: false) }
    }

    // MARK: 食事

    /// 食事を1回で入れる。入れたタスクの ID を返す
    func addMeal(_ meal: DashboardBrief.Meal, on day: EpochMs, menu: String? = nil) -> String? {
        guard let slot = DashboardBrief.quickSlot(meal, day: day, now: now, time: time) else { return nil }
        let id = repo.newId()
        let t = DashboardBrief.mealTask(meal.type, slot: slot, menu: menu, icon: specSymbol(meal.type), now: now, id: id)
        let ok = perform("\(meal.name)を\(hm(slot.start))に入れました", undo: { try self.repo.deleteTask(id) }) { try repo.saveTask(t, isNew: true) }
        return ok ? id : nil
    }

    /// 食べた：決めてあれば完了、無ければ食べた記録を足す
    func eatMeal(_ meal: DashboardBrief.Meal, on day: EpochMs) {
        if case .task(let id)? = meal.ref { completeTask(id); return }
        let slot = DashboardBrief.eatenSlot(meal.type, day: day, now: now, time: time)
        let id = repo.newId()
        let t = DashboardBrief.mealTask(meal.type, slot: slot, icon: specSymbol(meal.type), now: now, id: id)
        perform("\(meal.name)を記録しました", undo: { try self.repo.deleteTask(id) }) {
            let started = try applyTaskAction(t, .start, at: slot.start).task
            try repo.saveTask(applyTaskAction(started, .finish, at: slot.end).task, isNew: true)
        }
    }

    func removeTask(_ id: String) {
        guard let before = repo.task(id) else { return }
        perform("外しました", undo: { try self.repo.restoreDeletedTask(before) }) { try repo.deleteTask(id) }
    }
}
