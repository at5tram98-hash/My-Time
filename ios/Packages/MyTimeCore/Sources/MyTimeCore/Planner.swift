import Foundation

// Web 版 planner.ts の一部（次の行動・空き時間・余白）。提案と検知の全体は段階的に移植する。

public struct BusyItem: Sendable, Equatable {
    public enum Kind: String, Sendable { case event, task, session, buffer }
    public var id: String
    public var title: String
    public var start: EpochMs
    public var end: EpochMs
    /// 固定（予定）か、動かせる（タスク・作業枠）か
    public var fixed: Bool
    public var kind: Kind
    /// 元の予定・タスク・サブタスクの ID
    public var refId: String
    public var calendarID: String
    public init(id: String, title: String, start: EpochMs, end: EpochMs, fixed: Bool,
                kind: Kind = .event, refId: String = "", calendarID: String = MTCalendar.selfId) {
        self.id = id; self.title = title; self.start = start; self.end = end
        self.fixed = fixed; self.kind = kind; self.refId = refId; self.calendarID = calendarID
    }
}

/// 時間を使うもの（予定・時刻のあるタスク・作業枠・移動のバッファ）。完了したタスクは含めない
public func busyItems(events: [EventOccurrence], tasks: [MTTask], subtasks: [MTSubtask] = []) -> [BusyItem] {
    var out: [BusyItem] = []
    for e in events where !e.event.allDay && !e.isStruck && !e.event.isArchived && e.end > e.start {
        out.append(BusyItem(id: "event:\(e.id)", title: e.title, start: e.start, end: e.end, fixed: true, kind: .event, refId: e.id, calendarID: e.event.calendarId))
        if let tm = e.event.travelMinutes, tm > 0 { out.append(BusyItem(id: "buffer:\(e.id)", title: "\(e.title)への移動", start: e.start - EpochMs(tm) * MINUTE, end: e.start, fixed: true, kind: .buffer, refId: e.id, calendarID: e.event.calendarId)) }
    }
    let open = tasks.filter { $0.kind == .do && !$0.isDone && !$0.isArchived && !$0.isCancelled }
    for t in open {
        if let s = t.plannedStart, let e = t.plannedEnd, e > s { out.append(BusyItem(id: "task:\(t.id)", title: t.title, start: s, end: e, fixed: false, kind: .task, refId: t.id, calendarID: t.calendarId ?? MTCalendar.selfId)) }
    }
    let parentCalendars = Dictionary(open.map { ($0.id, $0.calendarId ?? MTCalendar.selfId) }, uniquingKeysWith: { first, _ in first })
    for subtask in subtasks where !subtask.done {
        if let calendarID = parentCalendars[subtask.taskId], let start = subtask.plannedStart, let end = subtask.plannedEnd, end > start {
            out.append(BusyItem(id: "session:\(subtask.id)", title: subtask.title, start: start, end: end,
                                fixed: false, kind: .session, refId: subtask.id, calendarID: calendarID))
        }
    }
    return out.sorted { ($0.start, $0.end, $0.id) < ($1.start, $1.end, $1.id) }
}

/// 区間の和（重なりを二重に数えない）。分で返す
public func unionMinutes(_ items: [BusyItem], from: EpochMs, to: EpochMs) -> Int {
    Int(unionMilliseconds(items.map { ($0.start, $0.end) }, from: from, to: to) / MINUTE)
}

func unionMilliseconds(_ intervals: [(EpochMs, EpochMs)], from: EpochMs, to: EpochMs) -> EpochMs {
    let xs = intervals.map { (max(from, $0.0), min(to, $0.1)) }.filter { $0.1 > $0.0 }.sorted { $0.0 < $1.0 }
    var total: EpochMs = 0
    var cur: (EpochMs, EpochMs)?
    for x in xs {
        if let c = cur, x.0 <= c.1 { cur = (c.0, max(c.1, x.1)) } else { if let c = cur { total += c.1 - c.0 }; cur = x }
    }
    if let c = cur { total += c.1 - c.0 }
    return total
}

/// 活動時間帯（既定7〜23時）の余白
public func freeRatio(day: EpochMs, busy: [BusyItem], fromHour: Int = 7, toHour: Int = 23, time: DomainTime = .current) -> Double {
    guard (0...23).contains(fromHour), (1...24).contains(toHour), toHour > fromHour else { return 0 }
    let start = time.at(day: day, hour: fromHour)
    let end = time.at(day: day, hour: toHour)
    let total = Int((end - start) / MINUTE)
    guard total > 0 else { return 0 }
    return Double(total - unionMinutes(busy, from: start, to: end)) / Double(total)
}

public struct NextAction: Equatable, Sendable {
    public enum Kind: String, Sendable { case `continue`, start, leave, event, plan, free }
    public var kind: Kind
    public var title: String
    public var detail: String
    public var taskId: String?
    public var eventId: String?
    public var at: EpochMs?
}

/// 今やること（Web 版 nextAction と同じ優先順位）
public func nextAction(events: [EventOccurrence], tasks: [MTTask], now: EpochMs, time: DomainTime = .current) -> NextAction {
    let tasks = tasks.filter { !$0.isArchived && !$0.isCancelled }
    let events = events.filter { !$0.isStruck && !$0.event.isArchived && !$0.event.allDay && $0.end > $0.start }
    if let r = tasks.filter({ $0.kind == .do && $0.status == .running }).min(by: {
        ($0.actualStart ?? $0.createdAt, $0.id) < ($1.actualStart ?? $1.createdAt, $1.id)
    }) {
        return NextAction(kind: .continue, title: r.title, detail: "実行中", taskId: r.id)
    }
    let today = time.startOfDay(now)
    let due = tasks.filter { t in
        guard t.kind == .do, t.status == .notStarted, let start = t.plannedStart else { return false }
        return start <= now + 30 * MINUTE && (start >= today || (t.plannedEnd ?? start) > today)
    }.min { ($0.plannedStart ?? .max, $0.id) < ($1.plannedStart ?? .max, $1.id) }
    let departures: [(event: EventOccurrence, minutes: Int, at: EpochMs)] = events.compactMap { event in
        guard event.start > now, let minutes = event.event.travelMinutes, minutes > 0 else { return nil }
        let departure = event.start - EpochMs(minutes) * MINUTE
        guard departure <= now + 30 * MINUTE else { return nil }
        return (event, minutes, departure)
    }
    if let first = departures.min(by: { ($0.at, $0.event.start, $0.event.id) < ($1.at, $1.event.start, $1.event.id) }),
       first.at <= (due?.plannedStart ?? .max) {
        let detail = first.at <= now ? "出発の時刻です" : "\(time.hm(first.at))に出発（移動\(first.minutes)分）"
        return NextAction(kind: .leave, title: first.event.title, detail: detail, eventId: first.event.id, at: first.at)
    }
    if let due, let start = due.plannedStart {
        let detail = start <= now ? "\(time.hm(start))開始の予定" : "\(time.hm(start))から"
        return NextAction(kind: .start, title: due.title, detail: detail, taskId: due.id, at: start)
    }
    if let paused = tasks.filter({ $0.kind == .do && $0.status == .paused }).min(by: { ($0.actualStart ?? $0.createdAt, $0.id) < ($1.actualStart ?? $1.createdAt, $1.id) }) {
        return NextAction(kind: .start, title: paused.title, detail: "一時停止中・再開できます", taskId: paused.id)
    }
    if let cur = events.filter({ $0.start <= now && $0.end > now }).min(by: { ($0.start, $0.id) < ($1.start, $1.id) }) {
        return NextAction(kind: .event, title: cur.title, detail: "\(time.hm(cur.end))まで", eventId: cur.id, at: cur.end)
    }
    let dayEnd = time.addDays(time.startOfDay(now), 1)
    let upTask = tasks.filter { $0.kind == .do && $0.status == .notStarted && ($0.plannedStart ?? 0) > now && ($0.plannedStart ?? .max) < dayEnd }.min { ($0.plannedStart!, $0.id) < ($1.plannedStart!, $1.id) }
    var cands: [NextAction] = []
    if let upTask { cands.append(NextAction(kind: .start, title: upTask.title, detail: "\(time.hm(upTask.plannedStart!))から", taskId: upTask.id, at: upTask.plannedStart)) }
    // 3時間より先でも、今日この後に予定があれば「空いています」にしない（その予定を次として出す）
    let horizon = max(dayEnd, now + 3 * HOUR)
    let laterEv = events.filter { $0.start > now && $0.start < horizon }.min { ($0.start, $0.id) < ($1.start, $1.id) }
    if let ev = laterEv { cands.append(NextAction(kind: .event, title: ev.title, detail: "\(time.hm(ev.start))から", eventId: ev.id, at: ev.start)) }
    let firstCandidate = cands.min { (a: NextAction, b: NextAction) -> Bool in
        let leftTime: EpochMs = a.at ?? 0
        let rightTime: EpochMs = b.at ?? 0
        if leftTime != rightTime { return leftTime < rightTime }
        let leftID: String = a.taskId ?? a.eventId ?? ""
        let rightID: String = b.taskId ?? b.eventId ?? ""
        return leftID < rightID
    }
    if let firstCandidate { return firstCandidate }
    if let inbox = tasks.filter({ !$0.isDone && $0.kind == .do && $0.plannedStart == nil }).min(by: { ($0.deadline ?? .max, $0.id) < ($1.deadline ?? .max, $1.id) }) {
        return NextAction(kind: .plan, title: inbox.title, detail: inbox.deadline.map { "期限 \(time.dayLabel($0))・時間を決めましょう" } ?? "いつやるか決めていません", taskId: inbox.id)
    }
    return NextAction(kind: .free, title: "この後の予定はありません", detail: "自由に過ごせる時間です")
}
