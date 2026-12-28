import Foundation

/// 朝・持ち物・移動・アラームが参照する同じ基準。
public struct MorningAnchor: Equatable, Sendable {
    public enum Kind: String, Sendable { case event, task }
    public var id: String
    public var kind: Kind
    public var title: String
    public var start: EpochMs
    public var travelMinutes: Int?
    /// 朝の自動配置の基準になるか。出かける予定・授業・勤務だけ。
    /// 家でやるタスクや場所の無い予定に合わせて、勝手に朝の準備や起床アラームを置かない（自分で選べば基準にできる）
    public var startsMorning: Bool
    public init(id: String, kind: Kind, title: String, start: EpochMs, travelMinutes: Int?, startsMorning: Bool = true) {
        self.id = id; self.kind = kind; self.title = title; self.start = start; self.travelMinutes = travelMinutes
        self.startsMorning = startsMorning
    }
}

public struct MorningPlan: Equatable, Sendable {
    public var anchor: MorningAnchor
    public var start: EpochMs
    public var end: EpochMs
    public var leaveAt: EpochMs
    public var prepMinutes: Int
    public var belongingsMinutes: Int
    public var bufferMinutes: Int
    /// 出かける朝か（移動が無い朝では「出発」と言わない）
    public var departs: Bool { (anchor.travelMinutes ?? 0) > 0 }
    public init(anchor: MorningAnchor, start: EpochMs, end: EpochMs, leaveAt: EpochMs, prepMinutes: Int, belongingsMinutes: Int, bufferMinutes: Int) {
        self.anchor = anchor; self.start = start; self.end = end; self.leaveAt = leaveAt
        self.prepMinutes = prepMinutes; self.belongingsMinutes = belongingsMinutes; self.bufferMinutes = bufferMinutes
    }
}

public enum MorningPlanningIssue: String, Equatable, Sendable {
    case noAnchor, unknownPreparation, unknownTravel, tooEarly, conflict, noSteps
    public var message: String {
        switch self {
        case .noAnchor: return "出かける予定・授業・勤務がありません"
        case .unknownPreparation: return "時間が未入力の工程に目安を設定してください"
        case .unknownTravel: return "基準の予定・タスクに移動時間を設定してください"
        case .tooEarly: return "朝の準備に必要な時間を確保できません（4時より前になります）"
        case .conflict: return "準備・持ち物・移動の時間が他の予定と重なっています"
        case .noSteps: return "朝の工程を追加すると自動配置できます"
        }
    }
}

public struct MorningPlanningResult: Equatable, Sendable {
    public var plan: MorningPlan?
    public var issue: MorningPlanningIssue?
}

public enum MorningAuto {
    // 旧設定の読み込み互換用。新しい配置では固定の「2時間前」を使わない。
    nonisolated(unsafe) public static var leadMinutes = 120
    nonisolated(unsafe) public static var wakeMargin = 30
    nonisolated(unsafe) public static var firstAlarmLead = 15
    public static let earliestHour = 4
    public static let belongingsMinutes = 2
    public static let autoLabelPrefix = "自動"

    public static func candidates(day: EpochMs, events: [EventOccurrence], tasks: [MTTask], time: DomainTime = .current) -> [MorningAnchor] {
        let day = time.startOfDay(day), end = time.addDays(day, 1)
        /// 行き先の無いもの（場所が空・自宅・オンライン）は出かけない
        func goesOut(_ place: String?) -> Bool {
            let p = (place ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return !p.isEmpty && p != Departure.settings.home && !Departure.isStayHome(p)
        }
        var anchors = events.filter {
            !$0.event.allDay && !$0.isStruck && !$0.event.isArchived && $0.event.calendarId != MTCalendar.mioId &&
            $0.event.specType != .morning && $0.event.extra?["excludeMorning"]?.boolValue != true &&
            $0.start >= day && $0.start < end && $0.end > $0.start
        }.map {
            // 出発の決まり（授業の手の時刻・既定の移動時間）があればそれを使う。朝は出発の時刻に間に合うように置く
            let decision = Departure.decision(for: $0), leave = decision.leave
            let out = goesOut($0.event.placeName)
            // 場所だけ分かっていて移動時間が決まらないときは推測しない（nil）
            let unknown = out && decision.reason == .unknownTime
            return MorningAnchor(id: "event:\($0.id)", kind: .event, title: $0.title, start: $0.start,
                                 travelMinutes: unknown ? nil : leave?.lead(to: $0.start) ?? 0,
                                 startsMorning: leave != nil || out || Departure.isClass($0.event) || !($0.event.employerId ?? "").isEmpty)
        }
        anchors += tasks.compactMap { task in
            guard task.kind == .do, !task.isDone, !task.isArchived, !task.isCancelled,
                  task.specType != .morning, !task.isAutoMorning, task.calendarId != MTCalendar.mioId,
                  task.extra?["allDay"]?.boolValue != true, task.extra?["excludeMorning"]?.boolValue != true,
                  let start = task.plannedStart, start >= day, start < end else { return nil }
            let place = task.extra?["place"]?["name"]?.stringValue ?? task.location
            // 場所のあるタスクも、予定と同じ出発の決まりで考える
            let out = goesOut(place)
            let decision = Departure.decision(for: task)
            return MorningAnchor(id: "task:\(task.id)", kind: .task, title: task.title, start: start,
                                 travelMinutes: out && decision.reason == .unknownTime ? nil : decision.leave?.lead(to: start) ?? 0,
                                 startsMorning: out)
        }
        return anchors.sorted { ($0.start, $0.id) < ($1.start, $1.id) }
    }

    /// 旧呼び出し元との互換。新しい画面・予約は candidates/planning を共用する。
    public static func anchor(day: EpochMs, events: [EventOccurrence], time: DomainTime = .current) -> EpochMs? {
        candidates(day: day, events: events, tasks: [], time: time).first(where: \.startsMorning)?.start
    }

    /// 終了 = 基準 − 移動 − 持ち物2分 − 余裕。開始 = 終了 − 準備見込み。
    public static func planning(day: EpochMs, events: [EventOccurrence], tasks: [MTTask], prepMinutes: Int,
                                unknownSteps: Int = 0, bufferMinutes: Int = 0, preferredAnchorID: String? = nil,
                                time: DomainTime = .current) -> MorningPlanningResult {
        let candidates = candidates(day: day, events: events, tasks: tasks, time: time)
        guard let anchor = candidates.first(where: { $0.id == preferredAnchorID }) ?? candidates.first(where: \.startsMorning) else {
            return MorningPlanningResult(plan: nil, issue: .noAnchor)
        }
        guard unknownSteps == 0 else { return MorningPlanningResult(plan: nil, issue: .unknownPreparation) }
        guard prepMinutes > 0 else { return MorningPlanningResult(plan: nil, issue: .noSteps) }
        guard let travel = anchor.travelMinutes else { return MorningPlanningResult(plan: nil, issue: .unknownTravel) }
        let buffer = max(0, bufferMinutes)
        guard let times = scheduleTimes(anchor: anchor.start, travel: travel, prep: prepMinutes, buffer: buffer) else {
            return MorningPlanningResult(plan: nil, issue: .tooEarly)
        }
        let (start, end, leave) = times
        guard start >= time.at(day: day, hour: earliestHour), time.isSameDay(start, day) else {
            return MorningPlanningResult(plan: nil, issue: .tooEarly)
        }
        func overlaps(_ a: EpochMs, _ b: EpochMs) -> Bool { b > a && a < anchor.start && b > start }
        let eventConflict = events.contains {
            "event:\($0.id)" != anchor.id && !$0.event.allDay && !$0.isStruck && !$0.event.isArchived &&
            $0.event.calendarId != MTCalendar.mioId && overlaps($0.start, $0.end)
        }
        let taskConflict = tasks.contains {
            guard "task:\($0.id)" != anchor.id, $0.kind == .do, $0.extra?["allDay"]?.boolValue != true,
                  $0.specType != .morning, !$0.isDone, !$0.isArchived, !$0.isCancelled,
                  $0.calendarId != MTCalendar.mioId, let s = $0.plannedStart, let e = $0.plannedEnd else { return false }
            return overlaps(s, e)
        }
        guard !eventConflict && !taskConflict else { return MorningPlanningResult(plan: nil, issue: .conflict) }
        return MorningPlanningResult(plan: MorningPlan(anchor: anchor, start: start, end: end, leaveAt: leave,
                                                       prepMinutes: prepMinutes, belongingsMinutes: belongingsMinutes, bufferMinutes: buffer), issue: nil)
    }

    public static func slot(anchor: EpochMs, minutes: Int, day: EpochMs, time: DomainTime = .current) -> (start: EpochMs, end: EpochMs)? {
        guard let (start, end, _) = scheduleTimes(anchor: anchor, travel: 0, prep: minutes, buffer: 0) else { return nil }
        guard minutes > 0, start >= time.at(day: day, hour: earliestHour) else { return nil }
        return (start, end)
    }

    static func scheduleTimes(anchor: EpochMs, travel: Int, prep: Int, buffer: Int) -> (start: EpochMs, end: EpochMs, leave: EpochMs)? {
        // A morning can only fit within one local day. Bound each term before doing arithmetic.
        guard (0...1_440).contains(travel), (0...1_440).contains(prep), (0...1_440).contains(buffer) else { return nil }
        let (start, overflow) = anchor.subtractingReportingOverflow(EpochMs(travel + prep + buffer + belongingsMinutes) * MINUTE)
        guard !overflow else { return nil }
        let end = start + EpochMs(prep) * MINUTE
        return (start, end, end + EpochMs(buffer + belongingsMinutes) * MINUTE)
    }

    static func dayKey(_ task: MTTask) -> EpochMs? { task.extra?["autoMorning"]?["day"]?.intValue }
    static func placedAt(_ task: MTTask) -> EpochMs? { task.extra?["autoMorning"]?["placedAt"]?.intValue }
    public static func canReposition(_ task: MTTask) -> Bool {
        task.isAutoMorning && task.status == .notStarted && task.actualStart == nil &&
        task.extra?["autoMorning"]?["fixed"]?.boolValue != true && task.extra?["fixed"]?.boolValue != true &&
        task.plannedStart == placedAt(task) &&
        (task.extra?["autoMorning"]?["placedEnd"]?.intValue.map { $0 == task.plannedEnd } ?? true)
    }
}

public extension MTTask {
    var isAutoMorning: Bool { extra?["autoMorning"].map { !$0.isNull } ?? false }
}

public extension Repository {
    /// 旧版は自動配置の元時刻を保存していなかったため、手動編集か判断できない。
    /// 勝手に削除・移動せず固定として引き継ぐ。
    @discardableResult
    func preserveLegacyAutoMornings(time: DomainTime = .current) throws -> Bool {
        let legacy = tasks().filter { $0.extra?["autoMorning"]?.stringValue != nil && $0.plannedStart != nil }
        guard !legacy.isEmpty else { return false }
        try store.transaction {
            for var task in legacy {
                guard let start = task.plannedStart else { continue }
                task.extra = (task.extra ?? .object([:])).merging(.object(["autoMorning": .object([
                    "day": time.startOfDay(start).json, "placedAt": start.json,
                    "placedEnd": task.plannedEnd.json, "fixed": .bool(true), "version": .number(1),
                ])]))
                store.put(.task, id: task.id, json: task.json)
                record(.task, task.id, op: "put", action: "preserveLegacyMorning")
            }
        }
        return true
    }

    func skipAutoMorning(day: EpochMs, time: DomainTime = .current) {
        let day = time.startOfDay(day)
        updateSettings { settings in
            var days = (settings.raw["autoMorningSkip"]?.arrayValue ?? []).compactMap(\.intValue).filter { $0 >= day - 30 * DAY }
            if !days.contains(day) { days.append(day) }
            settings.raw = settings.raw.merging(.object(["autoMorningSkip": .array(days.map(\.json))]))
        }
    }

    func isAutoMorningSkipped(day: EpochMs, time: DomainTime = .current) -> Bool {
        let day = time.startOfDay(day)
        return (settings().raw["autoMorningSkip"]?.arrayValue ?? []).contains { $0.intValue == day }
    }

    /// 出発の時刻を変えたとき：その日の、まだ始めていない自動の朝（手で動かしたものも）を、
    /// 自動で置き直せる状態に戻す（このあと autoPlaceMorning が新しい出発に合わせて置く）。戻したら true
    @discardableResult
    public func releaseAutoMorning(day: EpochMs, time: DomainTime = .current) throws -> Bool {
        let day = time.startOfDay(day)
        var changed = false
        try store.transaction {
            for var t in tasks() where t.isAutoMorning && t.status == .notStarted && t.actualStart == nil && !t.isArchived
                && (MorningAuto.dayKey(t) == day || t.plannedStart.map { time.isSameDay($0, day) } == true) {
                guard !MorningAuto.canReposition(t), var meta = t.extra?["autoMorning"]?.objectValue, var extra = t.extra?.objectValue else { continue }
                meta["placedAt"] = t.plannedStart.json
                meta["placedEnd"] = t.plannedEnd.json
                meta["fixed"] = nil
                extra["autoMorning"] = .object(meta)
                extra["fixed"] = nil
                t.extra = .object(extra)
                t.updatedAt = clock()
                store.put(.task, id: t.id, json: t.json)
                record(.task, t.id, op: "put", action: "releaseMorning")
                changed = true
            }
        }
        return changed
    }

    /// 生成分だけを再配置し、同日に重複した未編集の生成分も1件へまとめる。
    /// 手動固定・開始済み・完了済みは保つ。入力が無効になった生成分だけを除く。
    @discardableResult
    func autoPlaceMorning(day: EpochMs, events: [EventOccurrence], minutes: Int, unknownSteps: Int = 0,
                          bufferMinutes: Int = 0, time: DomainTime = .current, tasks known: [MTTask]? = nil) throws -> MTTask? {
        let day = time.startOfDay(day), dayEnd = time.addDays(day, 1)
        let all = known ?? tasks()
        let generated = all.filter {
            $0.isAutoMorning && (MorningAuto.dayKey($0) == day ||
                $0.extra?["autoMorning"]?["anchorStart"]?.intValue.map { time.isSameDay($0, day) } == true)
        }.sorted { $0.id < $1.id }
        let protected = generated.contains { !MorningAuto.canReposition($0) }
        let manual = all.contains {
            $0.specType == .morning && !$0.isAutoMorning && !$0.isArchived &&
            ($0.plannedStart.map { $0 >= day && $0 < dayEnd } ?? $0.actualStart.map { $0 >= day && $0 < dayEnd } ?? false)
        }
        let plan = manual || protected || isAutoMorningSkipped(day: day, time: time) ? nil :
            MorningAuto.planning(day: day, events: events, tasks: all, prepMinutes: minutes,
                                 unknownSteps: unknownSteps, bufferMinutes: bufferMinutes, time: time).plan
        let editable = generated.filter(MorningAuto.canReposition)
        var result: MTTask?
        try store.transaction {
            let keep = plan != nil ? editable.first : nil
            for duplicate in editable where duplicate.id != keep?.id {
                store.delete(.task, id: duplicate.id)
                record(.task, duplicate.id, op: "delete", action: "reconcileMorning", detail: ["snapshot": duplicate.json])
                result = duplicate
            }
            guard let plan else { return }
            var task = keep ?? MTTask.make(title: "朝の準備", now: clock(), id: "auto-morning-\(day)", timeZone: time.calendar.timeZone.identifier)
            // 万一同名IDが手動データに使われていたら、そのデータを上書きしない。
            if keep == nil, self.task(task.id) != nil { task.id = newId() }
            let metadata: JSONValue = .object(["day": day.json, "placedAt": plan.start.json, "placedEnd": plan.end.json,
                                               "anchorID": plan.anchor.id.json, "anchorStart": plan.anchor.start.json,
                                               "version": .number(2)])
            if task.plannedStart == plan.start, task.plannedEnd == plan.end, task.extra?["autoMorning"] == metadata { return }
            task.icon = "sun"
            task.plannedStart = plan.start; task.plannedEnd = plan.end
            task.estimateMinutes = minutes
            var extra = task.extra?.objectValue ?? [:]
            if extra["spec"] == nil { extra["spec"] = .object(["type": "morning".json, "details": .object([:])]) }
            extra["autoMorning"] = metadata
            task.extra = .object(extra)
            task.updatedAt = clock()
            store.put(.task, id: task.id, json: task.json)
            record(.task, task.id, op: "put", action: keep == nil ? "create" : "reconcileMorning")
            result = task
        }
        return result
    }
}

public struct WakeAlarm: Equatable, Hashable, Sendable {
    /// 予約用のキー（時刻を含む。再計算で変わる）
    public var key: String
    public var at: EpochMs
    public var label: String
    public var day: EpochMs
    public var first: Bool
    /// 基準の予定・タスクの回（手動の補正を結び付ける）
    public var anchorID: String = ""
    /// 自動で計算した時刻（手動で補正しても残す）
    public var autoAt: EpochMs? = nil
    /// 手動で補正した回か
    public var adjusted = false
    /// 補正を結び付ける、再計算しても変わらない識別子（基準の回＋対象日＋役割）
    public var stableKey: String { "\(anchorID)#\(day)#\(first ? "first" : "wake")" }
    public init(key: String, at: EpochMs, label: String, day: EpochMs, first: Bool, anchorID: String = "", autoAt: EpochMs? = nil) {
        self.key = key; self.at = at; self.label = label; self.day = day; self.first = first; self.anchorID = anchorID; self.autoAt = autoAt ?? at
    }
}

public struct WakeScheduleRule: Equatable, Sendable {
    public let weekdays: Int
    public let leadMinutes: Int?
    public let quietDay: EpochMs?
    public let awakeAt: EpochMs?

    public init(weekdays: Int = 127, leadMinutes: Int? = nil, quietDay: EpochMs? = nil, awakeAt: EpochMs? = nil) {
        self.weekdays = weekdays & 127
        self.leadMinutes = leadMinutes.flatMap { $0 < 0 ? nil : min(120, $0) }
        self.quietDay = quietDay
        self.awakeAt = awakeAt
    }

    public func allows(_ day: EpochMs, time: DomainTime) -> Bool {
        weekdays & (1 << time.weekday(day)) != 0 &&
            quietDay.map { !time.isSameDay($0, day) } != false &&
            awakeAt.map { !time.isSameDay($0, day) } != false
    }
}

public struct WakeAlarmOverride: Codable, Equatable, Sendable {
    public enum Mode: String, Codable, Sendable { case time, off }
    public var mode: Mode
    public var at: EpochMs?
    public var autoAtWhenSet: EpochMs?
    public var day: EpochMs

    public init(mode: Mode, at: EpochMs?, autoAtWhenSet: EpochMs?, day: EpochMs) {
        self.mode = mode
        self.at = at
        self.autoAtWhenSet = autoAtWhenSet
        self.day = day
    }

    public static func apply(_ overrides: [String: Self], to alarms: [WakeAlarm], now: EpochMs,
                             time: DomainTime = .current) -> [WakeAlarm] {
        alarms.compactMap { alarm -> WakeAlarm? in
            guard let value = overrides[alarm.stableKey], value.day == alarm.day else {
                return alarm.at > now ? alarm : nil
            }
            guard value.mode == .time, let at = value.at, at > now, time.isSameDay(at, alarm.day) else { return nil }
            var adjusted = alarm
            adjusted.at = at
            adjusted.adjusted = true
            adjusted.key = (alarm.first ? "wake1m@" : "wake2m@") + "\(at)"
            return adjusted
        }.sorted { ($0.at, $0.stableKey) < ($1.at, $1.stableKey) }
    }
}

public extension MorningAuto {
    /// 起床は準備の開始と同じ式。5分単位の切り捨てや別の余裕の二重加算はしない。
    static func wakeMinute(firstStart: EpochMs, travelMinutes: Int?, prepMinutes: Int, day: EpochMs,
                           bufferMinutes: Int = 0, time: DomainTime = .current) -> Int? {
        guard let (wake, _, _) = scheduleTimes(anchor: firstStart, travel: max(0, travelMinutes ?? 0),
                                                prep: prepMinutes, buffer: max(0, bufferMinutes)) else { return nil }
        guard prepMinutes > 0, time.isSameDay(wake, day), wake >= time.at(day: day, hour: earliestHour) else { return nil }
        let hour = time.calendar.component(.hour, from: time.date(wake))
        let minute = time.calendar.component(.minute, from: time.date(wake))
        return hour * 60 + minute
    }

    /// 全日分を確定した同じ plan からアラームを作る。キーに時刻を含め、移動時に旧予約を除ける。
    static func wakeAlarms(plans: [MorningPlan], now: EpochMs, time: DomainTime = .current,
                           leadMinutes: Int? = nil) -> [WakeAlarm] {
        let lead = min(120, max(0, leadMinutes ?? firstAlarmLead))
        return plans.sorted { ($0.start, $0.anchor.id) < ($1.start, $1.anchor.id) }.flatMap { plan -> [WakeAlarm] in
            let day = time.startOfDay(plan.anchor.start)
            let (early, overflow) = plan.start.subtractingReportingOverflow(EpochMs(lead) * MINUTE)
            var result: [WakeAlarm] = []
            if !overflow, early > now, early < plan.start { result.append(WakeAlarm(key: "wake1@\(early)", at: early, label: "起床（1つ目）", day: day, first: true, anchorID: plan.anchor.id)) }
            if plan.start > now { result.append(WakeAlarm(key: "wake2@\(plan.start)", at: plan.start, label: "起床", day: day, first: false, anchorID: plan.anchor.id)) }
            return result
        }
    }

    static func wakeAlarms(days: Int = 7, now: EpochMs, prepMinutes: Int, bufferMinutes: Int = 0, time: DomainTime = .current,
                           firstOf: (EpochMs) -> (start: EpochMs, travel: Int?)?) -> [WakeAlarm] {
        (0..<max(0, days)).flatMap { offset -> [WakeAlarm] in
            let day = time.addDays(time.startOfDay(now), offset)
            guard let first = firstOf(day), let minute = wakeMinute(firstStart: first.start, travelMinutes: first.travel, prepMinutes: prepMinutes,
                                                                   day: day, bufferMinutes: bufferMinutes, time: time) else { return [] }
            let start = time.at(day: day, hour: minute / 60, minute: minute % 60)
            let anchor = MorningAnchor(id: "legacy:\(day)", kind: .event, title: "", start: first.start, travelMinutes: first.travel)
            return wakeAlarms(plans: [MorningPlan(anchor: anchor, start: start, end: start + EpochMs(prepMinutes) * MINUTE,
                                                  leaveAt: first.start - EpochMs(first.travel ?? 0) * MINUTE, prepMinutes: prepMinutes,
                                                  belongingsMinutes: belongingsMinutes, bufferMinutes: bufferMinutes)], now: now, time: time)
        }
    }

    /// 旧曜日アラームの互換。自分で設定したアラームを自動配置が削除しない。
    static func applyWakeAlarms(_ routine: MorningRoutine, wakeMinute: Int?, weekday: Int) -> MorningRoutine {
        var routine = routine
        let manual = routine.alarms.filter { !$0.id.hasPrefix("auto-wake-") }
        var autos: [MorningAlarm] = []
        if let minute = wakeMinute {
            let early = max(0, minute - max(0, firstAlarmLead))
            autos = [MorningAlarm(id: "auto-wake-1", hour: early / 60, minute: early % 60, weekdays: [weekday], label: "自動・1つ目"),
                     MorningAlarm(id: "auto-wake-2", hour: minute / 60, minute: minute % 60, weekdays: [weekday], label: "自動・起きる時刻")]
            for index in autos.indices {
                if let old = routine.alarms.first(where: { $0.id == autos[index].id }) {
                    autos[index].sound = old.sound; autos[index].enabled = old.enabled
                }
            }
        }
        routine.alarms = manual + autos.prefix(max(0, MorningRoutine.maxAlarms - manual.count))
        return routine
    }

    static func turnOffManualAlarms(_ routine: MorningRoutine) -> MorningRoutine {
        var routine = routine
        for index in routine.alarms.indices where !routine.alarms[index].id.hasPrefix("auto-wake-") { routine.alarms[index].enabled = false }
        return routine
    }

    static func removeLegacyAutoAlarms(_ routine: MorningRoutine) -> MorningRoutine {
        var routine = routine
        routine.alarms.removeAll { $0.id.hasPrefix("auto-wake-") }
        return routine
    }
}
