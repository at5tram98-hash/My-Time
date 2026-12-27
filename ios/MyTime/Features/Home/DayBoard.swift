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
}

@MainActor
private enum DayBoardMemo {
    struct Key: Equatable { var revision: Int; var minute: EpochMs; var departure: Int }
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
        let key = DayBoardMemo.Key(revision: dataRevision, minute: now / MINUTE, departure: departureRevision)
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
            day: day, now: now, events: own, tasks: tasks, subtasks: subtasks,
            belongings: day >= time.startOfDay(now) ? leftBelongings(on: day, events: own, now: now) : [],
            cleaning: isToday ? CleaningPlan.dueItems(in: cleaning, at: now, time: time) : [],
            wakes: wakeTimes(on: day) + wakeTimes(on: next),
            options: planOptions), time: time)
        let pay = employers.isEmpty ? nil : PayrollMath.summary(model: self)
        return DayBoard(
            brief: brief,
            advice: AIAdvice.active(settings, on: day, now: now, time: time),
            shifts: employers.isEmpty ? [] : PayrollMath.lines(model: self, from: day, to: next),
            monthPay: pay?.total ?? 0, payday: pay?.payday,
            tomorrowBelongings: isToday ? leftBelongings(on: next, events: own, now: now).count : 0,
            tasks: orderHomeTasks(calendarTasksForDay(tasks, day: day, now: now, time: time), now: now),
            events: own.filter { $0.start < next && $0.end > day })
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
}
