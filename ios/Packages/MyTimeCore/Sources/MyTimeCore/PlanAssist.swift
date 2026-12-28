import Foundation

// Web 版 planner.ts の「計画の支援」部分の移植。
// - 提案は「変更前→変更後」の差分（PlanChange）を返すだけ。保存はユーザーが承認したときに Repository.applyProposal が行う。
// - 時間が決まった予定は動かさない。動かす候補はタスクと作業枠（日時付きサブタスク）だけ。

public struct PlanOptions: Sendable, Equatable {
    public var fromHour: Int
    public var toHour: Int
    public var stepMin: Int
    public init(fromHour: Int = 7, toHour: Int = 23, stepMin: Int = 15) { self.fromHour = fromHour; self.toHour = toHour; self.stepMin = stepMin }
    public static let `default` = PlanOptions()
}

public struct TimeSlot: Sendable, Equatable {
    public var start: EpochMs
    public var end: EpochMs
    public init(start: EpochMs, end: EpochMs) { self.start = start; self.end = end }
}

func overlaps(_ a: (EpochMs, EpochMs), _ b: (EpochMs, EpochMs)) -> Bool { a.0 < b.1 && b.0 < a.1 }

/// 1日の活動時間帯の空き。after より前は使わない
public func freeSlots(day: EpochMs, busy: [TimeSlot], opts: PlanOptions = .default, after: EpochMs = 0, minMinutes: Int = 15, time: DomainTime = .current) -> [TimeSlot] {
    guard (0...23).contains(opts.fromHour), (1...24).contains(opts.toHour), opts.toHour > opts.fromHour,
          (1...1_440).contains(opts.stepMin), (1...1_440).contains(minMinutes) else { return [] }
    let dayStart = time.startOfDay(day)
    let from = max(time.at(day: dayStart, hour: opts.fromHour), after)
    let to = opts.toHour == 24 ? time.addDays(dayStart, 1) : time.at(day: dayStart, hour: opts.toHour)
    guard from < to else { return [] }
    let step = EpochMs(opts.stepMin) * MINUTE
    let minimum = EpochMs(minMinutes) * MINUTE
    func roundedStart(_ at: EpochMs) -> EpochMs {
        dayStart + ((at - dayStart + step - 1) / step) * step
    }
    let spans = busy.filter { $0.end > $0.start && $0.end > from && $0.start < to }.sorted { $0.start < $1.start }
    var free: [TimeSlot] = []
    var cursor = from
    for span in spans {
        let start = roundedStart(cursor)
        if span.start - start >= minimum { free.append(TimeSlot(start: start, end: span.start)) }
        cursor = max(cursor, span.end)
    }
    let start = roundedStart(cursor)
    if to - start >= minimum { free.append(TimeSlot(start: start, end: to)) }
    return free
}

/// 長さ minutes の空き枠を from 以降・until 以前に count 個まで探す（同じ空きに詰め込まず、次の空きへ）
public func findSlots(minutes: Int, busy: [TimeSlot], from: EpochMs, until: EpochMs, count: Int = 1, opts: PlanOptions = .default, time: DomainTime = .current) -> [TimeSlot] {
    guard from < until, count > 0, (1...1_440).contains(minutes) else { return [] }
    var out: [TimeSlot] = []
    let dur = EpochMs(minutes) * MINUTE
    var day = time.startOfDay(from)
    while day < until && out.count < count {
        for s in freeSlots(day: day, busy: busy, opts: opts, after: from, minMinutes: minutes, time: time) {
            if s.start + dur <= s.end && s.start + dur <= until {
                let slot = TimeSlot(start: s.start, end: s.start + dur)
                out.append(slot)
            }
            if out.count >= count { break }
        }
        day = time.addDays(day, 1)
    }
    return out
}

public extension BusyItem { var slot: TimeSlot { TimeSlot(start: start, end: end) } }
public extension Array where Element == BusyItem { var slots: [TimeSlot] { map(\.slot) } }

/// Fill the remaining part of one personal draft with unscheduled tasks, without changing the tasks.
public func fillDayDraft(day: EpochMs, now: EpochMs, tasks: [MTTask], booked: [TimeSlot],
                         excluding assignedIDs: Set<String> = [], opts: PlanOptions = .default,
                         time: DomainTime = .current) -> (slots: [(taskID: String, title: String, slot: TimeSlot)], remaining: Int) {
    let dayStart = time.startOfDay(day)
    let dayEnd = time.addDays(dayStart, 1)
    let from = max(dayStart, now)
    let ordered = tasks.filter { task in
        (task.calendarId ?? MTCalendar.selfId) == MTCalendar.selfId && task.kind == .do && task.status == .notStarted &&
            !task.isArchived && !task.isCancelled && task.plannedStart == nil && task.plannedEnd == nil && task.onDay == nil
    }.sorted { task, other in
        (task.deadline ?? .max, task.flagged ? 0 : 1, task.createdAt, task.id) <
            (other.deadline ?? .max, other.flagged ? 0 : 1, other.createdAt, other.id)
    }
    var busy = booked
    var seen = assignedIDs
    var result: [(String, String, TimeSlot)] = []
    var remaining = 0
    for task in ordered where seen.insert(task.id).inserted {
        let minutes = task.estimateMinutes.flatMap { $0 > 0 ? $0 : nil } ?? 30
        let until = min(dayEnd, task.deadline ?? dayEnd)
        guard let slot = findSlots(minutes: minutes, busy: busy, from: from, until: until, opts: opts, time: time).first else {
            remaining += 1
            continue
        }
        result.append((task.id, task.title, slot))
        busy.append(slot)
    }
    return (result, remaining)
}

// MARK: - 変更の提案

public struct PlanChange: Sendable, Equatable, Identifiable {
    public enum Entity: String, Sendable { case task, event, subtask }
    public var entity: Entity
    public var id: String
    public var title: String
    public var before: (start: EpochMs?, end: EpochMs?)
    public var after: (start: EpochMs?, end: EpochMs?)
    var expectedTaskStatus: TaskStatus? = nil
    var expectedCalendar: String? = nil
    public init(entity: Entity, id: String, title: String, before: (start: EpochMs?, end: EpochMs?), after: (start: EpochMs?, end: EpochMs?)) {
        self.entity = entity; self.id = id; self.title = title; self.before = before; self.after = after
    }
    public static func == (a: PlanChange, b: PlanChange) -> Bool {
        a.entity == b.entity && a.id == b.id && a.before.start == b.before.start && a.before.end == b.before.end &&
            a.after.start == b.after.start && a.after.end == b.after.end &&
            a.expectedTaskStatus == b.expectedTaskStatus && a.expectedCalendar == b.expectedCalendar
    }
}

public struct NewSession: Sendable, Equatable {
    public var taskId: String
    public var title: String
    public var start: EpochMs
    public var end: EpochMs
}

public struct Proposal: Sendable, Equatable, Identifiable {
    public var id: String
    public var title: String
    /// なぜこの提案か
    public var reason: String
    public var changes: [PlanChange]
    /// 作業枠（日時付きサブタスク）の追加
    public var sessions: [NewSession] = []
    /// 期限を過ぎる・重なりが残るなどの注意
    public var warnings: [String] = []
    public var alternatives: [Proposal] = []
    public init(id: String, title: String, reason: String, changes: [PlanChange], sessions: [NewSession] = [], warnings: [String] = [], alternatives: [Proposal] = []) {
        self.id = id; self.title = title; self.reason = reason; self.changes = changes; self.sessions = sessions; self.warnings = warnings; self.alternatives = alternatives
    }
}

func taskChange(_ t: MTTask, _ start: EpochMs?, _ end: EpochMs?) -> PlanChange {
    var change = PlanChange(entity: .task, id: t.id, title: t.title, before: (t.plannedStart, t.plannedEnd), after: (start, end))
    change.expectedTaskStatus = t.status
    change.expectedCalendar = t.calendarId ?? MTCalendar.selfId
    return change
}

func md(_ t: EpochMs, _ time: DomainTime = .current) -> String {
    let c = time.calendar.dateComponents([.month, .day], from: time.date(t))
    return "\(c.month ?? 0)/\(c.day ?? 0) \(time.hm(t))"
}

func deadlineWarning(_ t: MTTask, _ end: EpochMs?, _ time: DomainTime) -> [String] {
    guard let dl = t.deadline, let end, end > dl else { return [] }
    return ["「\(t.title)」の期限（\(md(dl, time))）より後になります。期限は変更しません"]
}

/// できなかったタスクを別の枠へ（期限は動かさない）。候補を複数返す
public func postponeOptions(_ task: MTTask, busy: [BusyItem], now: EpochMs, opts: PlanOptions = .default, time: DomainTime = .current) -> [Proposal] {
    guard task.kind == .do, task.status == .notStarted, !task.isCancelled, !task.isArchived else { return [] }
    let minutes = planningMinutes(task)
    let others = busy.filter { $0.calendarID == (task.calendarId ?? MTCalendar.selfId) && !($0.kind == .task && $0.refId == task.id) }.slots
    var out: [Proposal] = []
    let today0 = time.startOfDay(now)
    if let later = findSlots(minutes: minutes, busy: others, from: now, until: time.addDays(today0, 1), opts: opts, time: time).first {
        out.append(Proposal(id: "postpone:\(task.id):later", title: "今日の\(time.hm(later.start))から", reason: "今日の空き時間のうち、いちばん早い\(minutes)分の枠です", changes: [taskChange(task, later.start, later.end)], warnings: deadlineWarning(task, later.end, time)))
    }
    let tomorrow = time.addDays(today0, 1)
    var sameTime: TimeSlot?
    if let ps = task.plannedStart {
        let clock = time.calendar.dateComponents([.hour, .minute], from: time.date(ps))
        let s = time.at(day: tomorrow, hour: clock.hour ?? 0, minute: clock.minute ?? 0)
        sameTime = TimeSlot(start: s, end: s + EpochMs(minutes) * MINUTE)
    }
    var tmr: TimeSlot?
    var tmrSame = false
    if let slot = sameTime,
       freeSlots(day: tomorrow, busy: others, opts: opts, after: tomorrow, minMinutes: minutes, time: time)
        .contains(where: { $0.start <= slot.start && slot.end <= $0.end }) {
        tmr = slot
        tmrSame = true
    } else {
        tmr = findSlots(minutes: minutes, busy: others, from: tomorrow, until: time.addDays(tomorrow, 1), opts: opts, time: time).first
    }
    if let tmr {
        out.append(Proposal(id: "postpone:\(task.id):tomorrow", title: "明日の\(time.hm(tmr.start))から", reason: tmrSame ? "明日の同じ時刻が空いています" : "明日の空き時間のうち、いちばん早い枠です", changes: [taskChange(task, tmr.start, tmr.end)], warnings: deadlineWarning(task, tmr.end, time)))
    }
    out.append(Proposal(id: "postpone:\(task.id):inbox", title: "日時を外して「未割当」へ", reason: "いつやるかを後で決めます（期限はそのまま）", changes: [taskChange(task, nil, nil)]))
    return out
}

private func planningMinutes(_ task: MTTask) -> Int {
    if let start = task.plannedStart, let end = task.plannedEnd, end > start {
        return Int((end - start + MINUTE - 1) / MINUTE)
    }
    return max(1, task.estimateMinutes ?? 30)
}

/// 作業時間を複数の作業枠（日時付きサブタスク）に分けて、期限までの空きに置く
public func sessionsProposal(_ task: MTTask, totalMinutes: Int, sessionMinutes: Int, busy: [BusyItem], now: EpochMs, until: EpochMs?, opts: PlanOptions = .default, time: DomainTime = .current) -> Proposal? {
    guard totalMinutes > 0, sessionMinutes > 0 else { return nil }
    let n = max(1, Int(ceil(Double(totalMinutes) / Double(sessionMinutes))))
    let limit = until ?? time.addDays(time.startOfDay(now), 14)
    let per = Int(ceil(Double(totalMinutes) / Double(n) / 15)) * 15
    let ownBusy = busy.filter { $0.calendarID == (task.calendarId ?? MTCalendar.selfId) }
    let slots = findSlots(minutes: per, busy: ownBusy.slots, from: now, until: limit, count: n, opts: opts, time: time)
    guard !slots.isEmpty else { return nil }
    let names = sessionNames(slots.count)
    return Proposal(
        id: "sessions:\(task.id)", title: "\(per)分×\(slots.count)回に分けて置く",
        reason: "残り\(totalMinutes)分を\(until.map { "期限（\(md($0, time))）までの" } ?? "2週間以内の")空き時間に、間を空けて置きます",
        changes: [],
        sessions: slots.enumerated().map { NewSession(taskId: task.id, title: names[safe: $0.offset] ?? "作業\($0.offset + 1)", start: $0.element.start, end: $0.element.end) },
        warnings: slots.count < n ? ["期限までに置けた作業枠は\(slots.count)/\(n)回です。残りは手動で決めてください"] : []
    )
}

func sessionNames(_ n: Int) -> [String] {
    n == 1 ? ["作業"] : (0..<n).map { $0 == 0 ? "着手" : $0 == n - 1 ? "見直し" : "続き\($0)" }
}

extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}

/// 1日の再計画。終わっていない・過ぎた・重なったタスクを、今より後の空きに順番に置き直す（予定は固定）
public func replanDay(_ day: EpochMs, events: [EventOccurrence], tasks: [MTTask], subtasks: [MTSubtask], now: EpochMs, filter: ((MTTask) -> Bool)? = nil, opts: PlanOptions = .default, time: DomainTime = .current) -> Proposal {
    let d0 = time.startOfDay(day), d1 = time.addDays(d0, 1)
    let candidates = tasks.compactMap { task -> (task: MTTask, start: EpochMs, end: EpochMs)? in
        guard task.kind == .do, task.status == .notStarted, !task.isArchived, !task.isCancelled, !task.isAutoMorning, task.eventId == nil,
              task.extra?["fixed"]?.boolValue != true, filter?(task) ?? true, let start = task.plannedStart,
              let end = task.plannedEnd, end > start, start < d1, end > d0 else { return nil }
        return (task, start, end)
    }.sorted { ($0.start, $0.task.id) < ($1.start, $1.task.id) }
    let busy = busyItems(events: events, tasks: tasks, subtasks: subtasks)
    var reserved = busy.filter { $0.fixed || $0.kind != .task }
    let candidateIDs = Set(candidates.map { $0.task.id })
    reserved += busy.filter { !$0.fixed && $0.kind == .task && !candidateIDs.contains($0.refId) }
    var moving: [MTTask] = []
    for entry in candidates {
        let conflict = reserved.contains { item in
            item.calendarID == (entry.task.calendarId ?? MTCalendar.selfId) && item.refId != entry.task.id && overlaps((item.start, item.end), (entry.start, entry.end))
        }
        if entry.start < now || conflict || filter != nil {
            moving.append(entry.task)
        } else if let item = busy.first(where: { $0.kind == .task && $0.refId == entry.task.id }) {
            reserved.append(item)
        }
    }
    let tomorrowEnd = time.addDays(d1, 1)
    let movingIDs = Set(moving.map(\.id))
    let existing = reserved + busy.filter { $0.kind == .task && movingIDs.contains($0.refId) }

    func suggestions(from start: EpochMs, includeTomorrow: Bool) -> (changes: [PlanChange], warnings: [String]) {
        var schedule = existing
        var changes: [PlanChange] = []
        var warnings: [String] = []
        for task in moving {
            let minutes = planningMinutes(task)
            let calendarID = task.calendarId ?? MTCalendar.selfId
            let slots = schedule.filter { $0.calendarID == calendarID && !($0.kind == .task && $0.refId == task.id) }.slots
            let limit = includeTomorrow ? d1 : tomorrowEnd
            let proposal = findSlots(minutes: minutes, busy: slots, from: start, until: limit, opts: opts, time: time).first
            let tomorrow = includeTomorrow
                ? findSlots(minutes: minutes, busy: slots, from: max(now, d1), until: tomorrowEnd, opts: opts, time: time).first
                : nil
            guard let slot = proposal ?? tomorrow else {
                warnings.append("「\(task.title)」を置ける空きがありません")
                continue
            }
            schedule.removeAll { $0.kind == .task && $0.refId == task.id }
            schedule.append(BusyItem(id: "task:\(task.id)", title: task.title, start: slot.start, end: slot.end,
                                     fixed: false, kind: .task, refId: task.id, calendarID: calendarID))
            changes.append(taskChange(task, slot.start, slot.end))
            warnings += deadlineWarning(task, slot.end, time)
        }
        return (changes, warnings)
    }

    let (changes, warnings) = suggestions(from: max(now, d0), includeTomorrow: true)
    let alternate = moving.isEmpty ? ([], []) : suggestions(from: max(now, d1), includeTomorrow: false)
    let isToday = time.isSameDay(d0, now)
    let fromLabel = isToday ? "今日" : time.dayLabel(d0)
    let alternateLabel = isToday ? "明日" : time.dayLabel(d1)
    let alts = alternate.0.isEmpty || alternate.0 == changes ? [] : [
        Proposal(id: "replan:\(d0):tomorrow", title: "\(alternateLabel)に回す",
                 reason: "\(fromLabel)の時間を空け、\(alternateLabel)の空きに置きます", changes: alternate.0, warnings: alternate.1),
    ]
    return Proposal(id: "replan:\(d0)", title: changes.isEmpty ? "置き直すタスクはありません" : "\(changes.count)件を空き時間に置き直す",
                    reason: "時間の決まった予定は動かさず、終わっていないタスクを今より後の空きに順番に置きます", changes: changes, warnings: warnings, alternatives: alts)
}

/// 指定した分だけずらす差分と、つながっている準備タスク・重なりの影響
public func shiftProposal(entity: PlanChange.Entity, id: String, title: String, start: EpochMs, end: EpochMs, deltaMin: Int, tasks: [MTTask], busy: [BusyItem]) -> Proposal {
    let (d, invalidDelta) = EpochMs(deltaMin).multipliedReportingOverflow(by: MINUTE)
    func shifted(_ time: EpochMs) -> EpochMs? {
        let (value, invalidTime) = time.addingReportingOverflow(d)
        return invalidTime ? nil : value
    }
    func invalid() -> Proposal {
        Proposal(id: "shift:\(id):invalid", title: "移動できません", reason: "変更する時刻が範囲を超えています", changes: [])
    }
    guard !invalidDelta, let newStart = shifted(start), let newEnd = shifted(end), newEnd > newStart else { return invalid() }
    let source = entity == .task ? tasks.first { $0.id == id } : nil
    var initial = PlanChange(entity: entity, id: id, title: title, before: (start, end), after: (newStart, newEnd))
    initial.expectedTaskStatus = source?.status
    initial.expectedCalendar = source.map { $0.calendarId ?? MTCalendar.selfId }
    var changes = [initial]
    if entity == .event {
        for task in tasks where task.sourceEventId == id && task.status == .notStarted && !task.isCancelled && !task.isArchived {
            guard let start = task.plannedStart, let end = task.plannedEnd, end > start else { continue }
            guard let newStart = shifted(start), let newEnd = shifted(end) else { return invalid() }
            changes.append(taskChange(task, newStart, newEnd))
        }
    }
    let moved = Set(changes.map(\.id))
    var hits: [String] = []
    for c in changes {
        for b in busy where !moved.contains(b.refId) && b.kind != .buffer && overlaps((b.start, b.end), (c.after.start!, c.after.end!)) && !hits.contains(b.title) { hits.append(b.title) }
    }
    return Proposal(id: "shift:\(id):\(deltaMin)", title: deltaMin > 0 ? "\(deltaMin)分遅らせる" : "\(-deltaMin)分早める",
                    reason: changes.count > 1 ? "つながっている準備\(changes.count - 1)件も同じだけ動かします" : "対象だけを動かします", changes: changes,
                    warnings: hits.map { "「\($0)」と重なります" })
}

/// 予定の前に並べる準備：開始（移動を引いた時刻）の直前から逆に並べる
public func prepBefore(eventStart: EpochMs, travelMinutes: Int?, items: [(title: String, minutes: Int)]) -> [(title: String, start: EpochMs, end: EpochMs)] {
    var end = eventStart - EpochMs(travelMinutes ?? 0) * MINUTE
    var out: [(title: String, start: EpochMs, end: EpochMs)] = []
    for it in items.reversed() {
        let start = end - EpochMs(it.minutes) * MINUTE
        out.insert((it.title, start, end), at: 0)
        end = start
    }
    return out
}

// MARK: - 問題の検知

public struct PlanIssue: Sendable, Equatable, Identifiable {
    public enum Kind: String, Sendable { case overlap, duplicate, travel, lateRisk, deadline, unplanned, overload, dependency }
    public enum Severity: Int, Sendable, Comparable { case alert = 0, warn = 1, info = 2
        public static func < (a: Severity, b: Severity) -> Bool { a.rawValue < b.rawValue }
    }
    public var id: String
    public var kind: Kind
    public var severity: Severity
    public var title: String
    public var reason: String
    /// 根拠が確かか（移動時間が未入力などは false）
    public var confident: Bool
    public var taskIds: [String]
    public var eventIds: [String]
    public var proposals: [Proposal]
}

public func detectIssues(events: [EventOccurrence], tasks: [MTTask], subtasks: [MTSubtask], now: EpochMs, from: EpochMs, to: EpochMs, opts: PlanOptions = .default, time: DomainTime = .current) -> [PlanIssue] {
    var out: [PlanIssue] = []
    guard from < to else { return [] }
    let tasks = tasks.filter { !$0.isCancelled && !$0.isArchived }
    let busy = busyItems(events: events, tasks: tasks, subtasks: subtasks)
    let orderedEvents = events.filter { !$0.event.allDay && !$0.isStruck && !$0.event.isArchived && $0.end > $0.start
        && ($0.departureTime ?? $0.start) < to && $0.end > now - 6 * HOUR }
        .sorted { ($0.start, $0.end, $0.id) < ($1.start, $1.end, $1.id) }
    let evs = orderedEvents.filter { $0.end > from && $0.start < to }
    let byId = Dictionary(tasks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

    func movable(_ task: MTTask) -> Bool {
        task.status == .notStarted && !task.isAutoMorning && task.eventId == nil && task.extra?["fixed"]?.boolValue != true
    }

    func moveOptions(_ task: MTTask, id: String) -> [Proposal] {
        guard movable(task), let start = task.plannedStart else { return [] }
        let calendar = task.calendarId ?? MTCalendar.selfId
        let others = busy.filter { $0.calendarID == calendar && !($0.kind == .task && $0.refId == task.id) }.slots
        let day = time.startOfDay(start)
        let slots = findSlots(minutes: planningMinutes(task), busy: others, from: max(now, day), until: time.addDays(day, 2),
                             count: 2, opts: opts, time: time)
        return slots.enumerated().map { index, slot in
            Proposal(id: "\(id):\(index)", title: "\(md(slot.start, time))〜\(time.hm(slot.end))へ移す",
                     reason: index == 0 ? "重ならない最初の空きです" : "別の候補です",
                     changes: [taskChange(task, slot.start, slot.end)], warnings: deadlineWarning(task, slot.end, time))
        }
    }

    // 二重登録
    var dupKeys = Set<String>()
    for i in evs.indices {
        for j in (i + 1)..<evs.count {
            let a = evs[i], b = evs[j]
            if b.start > a.end { break }
            guard a.id != b.id, a.event.calendarId == b.event.calendarId else { continue }
            let sameTime = a.start == b.start && a.end == b.end
            let shiftA = a.event.specType == .shift, shiftB = b.event.specType == .shift
            let wp = { (e: EventOccurrence) in e.event.employerId ?? e.event.extra?["spec"]?["details"]?["workplace"]?.stringValue }
            let sameShift = shiftA && shiftB && overlaps((a.start, a.end), (b.start, b.end)) && wp(a).map { !$0.isEmpty && $0 == wp(b) } == true
            if (sameTime && a.title.trimmingCharacters(in: .whitespaces) == b.title.trimmingCharacters(in: .whitespaces)) || sameShift {
                let k = [a.id, b.id].sorted().joined(separator: "|")
                if dupKeys.contains(k) { continue }
                dupKeys.insert(k)
                out.append(PlanIssue(id: "dup:\(k)", kind: .duplicate, severity: .warn, title: "「\(a.title)」が二重に登録されている可能性",
                                     reason: sameShift ? "同じ勤務先の勤務が同じ時間に2件あります（給与の見込みは1回分だけ数えます）" : "同じタイトル・同じ時間の予定が2件あります",
                                     confident: true, taskIds: [], eventIds: [a.id, b.id], proposals: []))
            }
        }
    }
    // 予定どうしの重なり（自動では動かさない）
    for i in evs.indices {
        for j in (i + 1)..<evs.count {
            let a = evs[i], b = evs[j]
            if b.start >= a.end { break }
            // 終わった重なり（昨日・さっきまで）は知らせない
            guard a.id != b.id, a.event.calendarId == b.event.calendarId, min(a.end, b.end) > now else { continue }
            let k = [a.id, b.id].sorted().joined(separator: "|")
            if dupKeys.contains(k) { continue }
            out.append(PlanIssue(id: "ovl:\(k)", kind: .overlap, severity: .warn, title: "「\(a.title)」と「\(b.title)」が重なっています",
                                 reason: "\(time.hm(b.start))〜\(time.hm(min(a.end, b.end)))が重なります。時間の決まった予定は自動で動かしません",
                                 confident: true, taskIds: [], eventIds: [a.id, b.id], proposals: []))
        }
    }
    // タスクと予定の重なり → タスクだけを空きへ動かす提案
    for t in tasks where t.kind == .do && t.status == .notStarted {
        guard let s = t.plannedStart, let e = t.plannedEnd, e > s, e > now, s < to, e > from else { continue }
        guard let hit = orderedEvents.first(where: {
            $0.end > from && $0.id != t.eventId && $0.masterId != t.eventId && $0.event.calendarId == (t.calendarId ?? MTCalendar.selfId)
                && overlaps(($0.departureTime ?? $0.start, $0.end), (s, e))
        }) else { continue }
        let id = "tovl:\(t.id)"
        let timing = overlaps((hit.start, hit.end), (s, e)) ? "「\(hit.title)」の時間" : "「\(hit.title)」への移動時間"
        out.append(PlanIssue(id: id, kind: .overlap, severity: .warn, title: "「\(t.title)」が\(timing)と重なっています",
                             reason: "\(time.hm(s))〜\(time.hm(e))にタスクが入っています", confident: true,
                             taskIds: [t.id], eventIds: [hit.id], proposals: moveOptions(t, id: id)))
    }
    let timedTasks = busy.filter { $0.kind == .task && $0.start < to && $0.end > max(now, from) }
    for i in timedTasks.indices {
        for j in (i + 1)..<timedTasks.count {
            let a = timedTasks[i], b = timedTasks[j]
            if b.start >= a.end { break }
            guard a.calendarID == b.calendarID, a.refId != b.refId else { continue }
            let id = "task-overlap:\(a.refId):\(b.refId)"
            let candidate = [byId[b.refId], byId[a.refId]].compactMap { $0 }.first(where: movable)
            out.append(PlanIssue(id: id, kind: .overlap, severity: .warn,
                                 title: "「\(a.title)」と「\(b.title)」が重なっています",
                                 reason: "\(time.hm(b.start))〜\(time.hm(min(a.end, b.end)))に2つの作業が入っています",
                                 confident: true, taskIds: [a.refId, b.refId], eventIds: [],
                                 proposals: candidate.map { moveOptions($0, id: id) } ?? []))
        }
    }
    // 移動時間の不足
    var latestByCalendar: [String: EventOccurrence] = [:]
    for next in orderedEvents {
        let id = next.event.calendarId
        let prior = latestByCalendar[id]
        if prior.map({ next.end > $0.end }) ?? true { latestByCalendar[id] = next }
        guard let prev = prior, next.start >= from, next.start < to, next.start > now, next.start >= prev.end else { continue }
        let gap = Int((next.start - prev.end) / MINUTE)
        let pa = prev.event.placeName ?? "", pb = next.event.placeName ?? ""
        let decision = Departure.decision(for: next)
        if let leave = decision.leave, leave.late > 0 || leave.at < prev.end {
            // 場所どうしの時間が分からず、自宅からの時間で代えているときは、言い切らない
            out.append(PlanIssue(id: "travel:\(prev.id):\(next.id)", kind: .travel, severity: leave.estimated ? .warn : .alert, title: "「\(next.title)」に間に合わない恐れ",
                                 reason: "「\(prev.title)」の終了から\(gap)分しかありません（移動に\(leave.estimated ? "およそ" : "")\(leave.minutes)分）", confident: !leave.estimated, taskIds: [], eventIds: [prev.id, next.id], proposals: []))
        } else if decision.reason == .unknownTime, !pa.isEmpty, !pb.isEmpty, pa != pb, gap < 60 {
            out.append(PlanIssue(id: "travel?:\(prev.id):\(next.id)", kind: .travel, severity: .info, title: "「\(next.title)」までの移動時間が未入力",
                                 reason: "場所が「\(pa)」から「\(pb)」に変わり、間が\(gap)分です。経路が分からないため確かではありません", confident: false, taskIds: [], eventIds: [next.id], proposals: []))
        }
    }
    // 遅れているタスクが次の予定にかかる
    for t in tasks where t.kind == .do && t.status == .running {
        let subs = subtasks.filter { $0.taskId == t.id }
        let eta = estimateEnd(t, subtasks: subs, now: now)
        var end: EpochMs?
        if case .estimate(let at) = eta { end = at } else if delayInfo(t, now: now).delayed { end = now }
        guard let end else { continue }
        if let next = orderedEvents.first(where: { $0.end > from && $0.event.calendarId == (t.calendarId ?? MTCalendar.selfId) && $0.start > now
            && ($0.departureTime ?? $0.start) < end }) {
            let isEst: Bool = { if case .estimate = eta { return true }; return false }()
            out.append(PlanIssue(id: "late:\(t.id):\(next.id)", kind: .lateRisk, severity: .warn, title: "「\(t.title)」が「\(next.title)」にかかりそう",
                                 reason: isEst ? "実績から見た終了の見込みは\(time.hm(end))です" : "予定の終了を過ぎて続いています", confident: isEst, taskIds: [t.id], eventIds: [next.id], proposals: []))
        }
    }
    // 期限に対して時間が足りない・まだ作業時間を決めていない
    for t in tasks where t.kind == .do && !t.isDone {
        guard let dl = t.deadline, dl > now, dl >= from, dl < to, let est = t.estimateMinutes else { continue }
        let rem = max(0, est - Int(workedMs(t, at: now) / MINUTE))
        if rem == 0 { continue }
        var scheduled: [(EpochMs, EpochMs)] = []
        if let start = t.plannedStart, let end = t.plannedEnd { scheduled.append((start, end)) }
        for subtask in subtasks where subtask.taskId == t.id && !subtask.done {
            if let start = subtask.plannedStart, let end = subtask.plannedEnd { scheduled.append((start, end)) }
        }
        let planned = Int(unionMilliseconds(scheduled, from: now, to: dl) / MINUTE)
        let d0 = time.startOfDay(now)
        let lastDay = time.startOfDay(dl - 1)
        let distance = time.calendar.dateComponents([.day], from: time.date(d0), to: time.date(lastDay)).day ?? 0
        let ownBusy = busy.filter { $0.calendarID == (t.calendarId ?? MTCalendar.selfId) }.slots
        let free = (0...max(0, distance)).flatMap {
            freeSlots(day: time.addDays(d0, $0), busy: ownBusy, opts: opts, after: now, minMinutes: 1, time: time)
        }.reduce(0) { minutes, slot in
            minutes + Int(max(0, min(slot.end, dl) - slot.start) / MINUTE)
        }
        let needMore = rem - planned
        if needMore <= 0 { continue }
        let p = sessionsProposal(t, totalMinutes: needMore, sessionMinutes: min(60, needMore), busy: busy, now: now, until: dl, opts: opts, time: time)
        if free + planned < rem {
            out.append(PlanIssue(id: "dl:\(t.id)", kind: .deadline, severity: .alert, title: "「\(t.title)」は期限までに時間が足りない見込み",
                                 reason: "残りの作業\(rem)分（見込み）に対し、期限までの空きは約\(free)分です。期限は変えません", confident: false, taskIds: [t.id], eventIds: [], proposals: p.map { [$0] } ?? []))
        } else if dl - now < 3 * DAY {
            out.append(PlanIssue(id: "plan:\(t.id)", kind: .unplanned, severity: .warn, title: "「\(t.title)」の作業時間がまだ決まっていません",
                                 reason: "期限（\(md(dl, time))）まで\(Int(ceil(Double(dl - now) / Double(DAY))))日、残り\(needMore)分（見込み）を空き時間に置けます", confident: true, taskIds: [t.id], eventIds: [], proposals: p.map { [$0] } ?? []))
        }
    }
    // 前のタスクが終わっていない
    for t in tasks where !t.isDone {
        var seen = Set([t.id])
        let deps = (t.extra?["dependsOn"]?.arrayValue ?? []).compactMap(\.stringValue)
            .filter { seen.insert($0).inserted }.compactMap { byId[$0] }
            .filter { !$0.isDone && ($0.calendarId ?? MTCalendar.selfId) == (t.calendarId ?? MTCalendar.selfId) }
        guard !deps.isEmpty, let s = t.plannedStart, s < to, s >= from else { continue }
        out.append(PlanIssue(id: "dep:\(t.id)", kind: .dependency, severity: .info, title: "「\(t.title)」の前に終えるタスクがあります",
                             reason: deps.map { "「\($0.title)」" }.joined(separator: "、") + "が未完了です", confident: true, taskIds: [t.id] + deps.map(\.id), eventIds: [], proposals: []))
    }
    // 詰め込み（活動時間の85%超）
    let calendarBookings = Dictionary(grouping: busy, by: \.calendarID)
    let valid = (0...23).contains(opts.fromHour) && (1...24).contains(opts.toHour) && opts.toHour > opts.fromHour
    var d = time.startOfDay(from)
    while d < to {
        for (calendar, bookings) in calendarBookings.sorted(by: { $0.key < $1.key }) where valid {
            let filled = 1 - freeRatio(day: d, busy: bookings, fromHour: opts.fromHour, toHour: opts.toHour, time: time)
            guard filled > 0.85 else { continue }
            let c = time.calendar.dateComponents([.month, .day], from: time.date(d))
            out.append(PlanIssue(id: "load:\(d):\(calendar)", kind: .overload, severity: .info, title: "\(c.month ?? 0)/\(c.day ?? 0)は予定が詰まっています",
                                 reason: "\(opts.fromHour)〜\(opts.toHour)時の\(Int((filled * 100).rounded()))%が埋まっています。休む時間も残しましょう", confident: true, taskIds: [], eventIds: [], proposals: []))
        }
        d = time.addDays(d, 1)
    }
    return out.enumerated().sorted { ($0.element.severity, $0.offset) < ($1.element.severity, $1.offset) }.map(\.element)
}
