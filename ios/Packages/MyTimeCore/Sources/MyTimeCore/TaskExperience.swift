import Foundation

/// A calendar projection only. Planned, predicted, and recorded times are never copied into one another.
public struct TaskTimeSpan: Equatable, Sendable, Identifiable {
    public enum Source: String, Sendable { case planned, actual }
    public var taskID: String
    public var source: Source
    public var start: EpochMs
    public var end: EpochMs
    public var running: Bool
    public var id: String { "\(taskID):\(source.rawValue)" }
}

public func taskTimeSpans(_ task: MTTask, now: EpochMs) -> [TaskTimeSpan] {
    guard task.kind == .do else { return [] }
    var result: [TaskTimeSpan] = []
    if let start = task.plannedStart, let end = task.plannedEnd, end > start {
        result.append(TaskTimeSpan(taskID: task.id, source: .planned, start: start, end: end, running: false))
    }
    guard task.status != .notStarted,
          let start = task.actualStart ?? task.intervals.map(\.start).min() else { return result }
    let end: EpochMs
    switch task.status {
    case .running: end = max(start, now)
    case .paused: end = max(start, task.intervals.compactMap(\.end).max() ?? start)
    case .done:
        // Legacy imported tasks may have intervals but no actualEnd. Never use their planned end.
        end = max(start, task.actualEnd ?? task.intervals.compactMap(\.end).max() ?? start)
    case .notStarted: return result
    }
    result.append(TaskTimeSpan(taskID: task.id, source: .actual, start: start, end: end, running: task.status == .running))
    return result
}

public func calendarTasksForDay(_ tasks: [MTTask], day: EpochMs, now: EpochMs, time: DomainTime = .current) -> [MTTask] {
    let from = time.startOfDay(day), to = time.addDays(from, 1)
    return tasks.filter { task in
        guard !task.isArchived else { return false }
        if task.kind == .check { return task.checkAt.map { $0 >= from && $0 < to } ?? false }
        if let onDay = task.onDay, onDay >= from && onDay < to { return true }
        return taskTimeSpans(task, now: now).contains { $0.start < to && max($0.end, $0.start + MINUTE) > from }
    }
}

public struct TaskStartReminder: Equatable, Sendable, Identifiable {
    public enum Kind: String, Sendable { case upcoming, atStart, missingStart }
    public var taskID: String
    public var scheduledStart: EpochMs
    public var at: EpochMs
    public var kind: Kind
    /// 前もっての通知を複数選んだとき、2つ目以降の分（ID が重ならないように入れる）
    public var extraLead: Int? = nil
    public var id: String { "task-reminder:\(taskID)@\(scheduledStart).\(kind.rawValue)" + (extraLead.map { "-\($0)" } ?? "") }
}

/// The chosen advance notices, one start notice and one missing-start notice per planned occurrence.
/// Stable IDs and absolute dates prevent foreground refreshes from creating a repeating nag.
/// 予定・タスクごとに選んだ通知（extra.notifies。何分前か、0は「ちょうど」）。早い順・重複なし。
/// 選んでいなければ nil（既定に従う）、空なら「通知なし」
public func chosenNoticeLeads(_ extra: JSONValue?) -> [Int]? {
    guard let values = extra?["notifies"]?.arrayValue else { return nil }
    let minutes = values.compactMap { $0.intValue }.filter { $0 >= 0 && $0 <= 40_320 }.map(Int.init)
    return Set(minutes).sorted(by: >)
}

public func taskStartReminders(_ tasks: [MTTask], now: EpochMs, leadMinutes: Int) -> [TaskStartReminder] {
    tasks.filter { $0.kind == .do && $0.status == .notStarted && !$0.isArchived && !$0.isCancelled }
        .flatMap { task -> [TaskStartReminder] in
            guard let start = task.plannedStart else { return [] }
            // アラームを付けたタスクは、開始の時刻はアラームに任せ、前もっての通知だけを出す
            let alarm = task.extra?["alarm"]?.boolValue == true
            // 自分で選んだ通知を優先し、無ければ前もって（既定5分前）と開始ちょうど。「通知なし」なら何も作らない
            let standard = max(0, min(1_440, task.notifyMinutesBefore ?? leadMinutes))
            let leads = chosenNoticeLeads(task.extra) ?? (standard > 0 ? [standard, 0] : [0])
            guard !leads.isEmpty else { return [] }
            var out: [TaskStartReminder] = []
            for (i, lead) in leads.filter({ $0 > 0 }).enumerated() {
                out.append(TaskStartReminder(taskID: task.id, scheduledStart: start, at: start - EpochMs(lead) * MINUTE,
                                             kind: .upcoming, extraLead: i == 0 ? nil : lead))
            }
            if leads.contains(0) && !alarm {
                out.append(TaskStartReminder(taskID: task.id, scheduledStart: start, at: start, kind: .atStart))
            }
            // 始めていなければ5分後（自動で開始するタスクは「開始がまだ」を知らせない）
            if !task.isAutoStart && !alarm {
                out.append(TaskStartReminder(taskID: task.id, scheduledStart: start, at: start + 5 * MINUTE, kind: .missingStart))
            }
            return out.filter { $0.at > now }
        }
        .sorted { ($0.at, $0.id) < ($1.at, $1.id) }
}

extension Repository {
    /// The explicit Undo path restores the original child records and linked preparation atomically.
    /// It never changes an unrelated task which happens to have reused the identifier.
    public func restoreDeletedTask(_ snapshot: MTTask) throws {
        guard task(snapshot.id) == nil else { throw RepositoryError("同じIDのタスクがあるため、削除を取り消せません") }
        // 取り消しは直後に行うので、まず新しい記録だけを見る
        let isDeletion: (JSONValue) -> Bool = { $0["action"]?.stringValue == "delete" && $0["entity"]?.stringValue == EntityName.task.rawValue && $0["entityId"]?.stringValue == snapshot.id }
        let deletion = store.recentLogs(limit: 100).first(where: isDeletion) ?? store.logs().last(where: isDeletion)
        guard let deleted = deletion?["detail"]?["snapshot"], MTTask(json: deleted).json == snapshot.json else {
            throw RepositoryError("削除したときの記録が変わっているため、元に戻せません")
        }
        let children = deletion?["detail"]?["subtasksSnapshot"]?.arrayValue ?? []
        try store.transaction {
            try saveTask(snapshot, isNew: true)
            for value in children {
                guard let id = value["id"]?.stringValue, value["taskId"]?.stringValue == snapshot.id else { continue }
                guard store.get(.subtask, id: id) == nil else {
                    throw RepositoryError("同じIDのサブタスクがあるため、削除を取り消せません")
                }
                store.put(.subtask, id: id, json: value)
                record(.subtask, id, op: "put", action: "undoDelete")
            }
            if let day = NightAuto.dayKey(snapshot) {
                updateSettings { settings in
                    let skipped = settings.raw["autoNightSkip"]?.arrayValue ?? []
                    settings.raw = settings.raw.merging(.object(["autoNightSkip": .array(skipped.filter { $0.intValue != day })]))
                }
            }
            if snapshot.isAutoMorning, let day = MorningAuto.dayKey(snapshot) {
                updateSettings { settings in
                    let skipped = settings.raw["autoMorningSkip"]?.arrayValue ?? []
                    settings.raw = settings.raw.merging(.object(["autoMorningSkip": .array(skipped.filter { $0.intValue != day })]))
                }
            }
            if snapshot.specType == .morning { _ = try restoreMorningAfterTaskUndo(id: snapshot.id) }
        }
    }

    /// The user explicitly supplies the real start. Only the first interval is corrected; pauses remain intact.
    public func recordActualTaskStart(_ id: String, at start: EpochMs) throws {
        guard var task = task(id), task.kind == .do, !task.isCancelled, !task.isArchived else {
            throw RepositoryError("開始時刻を変更できるタスクが見つかりません")
        }
        let now = clock()
        guard start <= now else { throw RepositoryError("実際の開始時刻に未来は指定できません") }
        guard task.specType != .morning && task.specType != .cleaning else {
            throw RepositoryError("朝と清掃の開始は、それぞれの実行画面で記録してください")
        }
        let before = task.json
        if task.status == .notStarted {
            task = try applyTaskAction(task, .start, at: start).task
        } else {
            if let end = task.actualEnd, start > end { throw RepositoryError("開始は実際の終了以前にしてください") }
            if let first = task.intervals.first {
                if let end = first.end, start > end { throw RepositoryError("開始は最初の一時停止以前にしてください") }
                if task.intervals.count > 1, start > task.intervals[1].start {
                    throw RepositoryError("開始は再開の時刻以前にしてください")
                }
                task.intervals[0].start = start
            } else {
                let end = task.status == .running ? nil : task.actualEnd
                guard task.status == .running || end != nil else {
                    throw RepositoryError("作業記録がないため、開始時刻だけを変更できません")
                }
                task.intervals = [WorkInterval(start: start, end: end)]
            }
            task.actualStart = start
        }
        task.updatedAt = now
        // Planned times, end estimates, progress history, and unrelated extra keys survive unchanged.
        try store.transaction {
            store.put(.task, id: id, json: task.json)
            record(.task, id, op: "put", action: "correctActualStart", detail: ["snapshot": before, "actualStart": start.json])
        }
    }
}
