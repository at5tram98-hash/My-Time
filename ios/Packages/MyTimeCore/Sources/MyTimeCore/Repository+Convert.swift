import Foundation

// 予定 ⇄ タスクの変換。
// ・1つのトランザクションで、新しい ID の記録を作って元の記録を消す（消した ID は使い回さない）。
// ・相手に置き場所のない中身は、新しい記録の extra.convertedFrom に控えとして丸ごと残し、
//   もう一度変換したときに戻す（{ entity, snapshot, subtasks }）。
// ・取り消しは undoConversion。変換したあとに変わっていたら、上書きせずに断る。

/// 変換の取り消しに使う控え
public struct ConversionUndo: Sendable {
    /// できた記録
    public var entity: EntityName
    public var id: String
    /// 作った記録（変換した直後の中身）
    var created: [ProposalUndo.Item] = []
    /// 消した記録
    var removed: [ProposalUndo.Item] = []
    /// 書き換えた記録（つながっている準備・繰り返しの親）
    var changed: [ProposalUndo.Item] = []
}

public enum ConversionRule {
    static let key = "convertedFrom"
    /// 予定にだけ意味がある項目（タスクにするときは控えへ回す）
    static let eventOnly = ["struck", "struckFrom", "timeTree", "bringChecked", "allDay", "subSchedule", SubSchedule.doneKey, "shiftPending",
                            "archivedAt", "cleanupRestoredAt", "includeWorkplaceBelongings", "manualRun", MTEvent.actualsKey, key]
    /// タスクにだけ意味がある項目（予定にするときは控えへ回す）
    static let taskOnly = ["onDay", "autoStart", "autoEnd", "alarm", "dependsOn", "cancelled", "archivedAt", "cleanupRestoredAt", "fixed", key]
    /// 変換した相手へ付け替えた印（元に戻す変換で使う）
    static let linkKey = "convertedLink"

    /// このタスクを予定に変えられない理由（変えられるなら nil）
    public static func refusal(_ t: MTTask) -> String? {
        if t.status == .running || t.status == .paused { return "実行中のタスクは、終えてから変えてください" }
        if t.isDone { return "終わったタスクは記録を残すため、予定に変えられません" }
        if t.isAutoMorning || t.isAutoNight || t.specType == .morning || t.specType == .cleaning { return "朝・夜の準備と清掃は、予定に変えられません" }
        if t.isArchived || t.isCancelled { return "中止・片づけたタスクは、予定に変えられません" }
        return nil
    }
    /// この予定をタスクに変えられない理由（変えられるなら nil）
    public static func refusal(_ e: MTEvent, struck: Bool = false) -> String? {
        if e.isArchived { return "片づけた予定は、タスクに変えられません" }
        if struck || e.isStruckAll { return "中止した予定は、タスクに変えられません" }
        return nil
    }

    /// タスクを予定にするときの時刻。決められないとき（日時なし）は nil
    public static func times(_ t: MTTask, time: DomainTime = .current) -> (start: EpochMs, end: EpochMs, allDay: Bool)? {
        if t.kind == .check { return t.checkAt.map { ($0, $0 + 15 * MINUTE, false) } }
        if let s = t.plannedStart {
            let end = t.plannedEnd ?? s + EpochMs(max(5, t.estimateMinutes ?? 30)) * MINUTE
            return (s, max(end, s + 5 * MINUTE), false)
        }
        if let day = t.onDay { let d = time.startOfDay(day); return (d, time.addDays(d, 1), true) }
        return nil
    }
}

public extension Repository {
    // MARK: 予定 → タスク

    /// 予定をタスクに変える。繰り返しの予定では originalStart の回だけを変える（ほかの回はそのまま）
    @discardableResult
    func convertEventToTask(_ id: String, originalStart: EpochMs? = nil, time: DomainTime = .current) throws -> ConversionUndo {
        guard let master = event(id) else { throw RepositoryError("予定が見つかりません") }
        var ev = master
        var start = master.start, end = master.end
        var struck = false
        if master.recurrence != nil {
            guard let original = originalStart else { throw RepositoryError("繰り返しの予定は、変える回を選んでください") }
            let x = master.exceptions.last { $0.originalStart == original }
            guard x?.kind != .cancelled, x?.kind != .archived,
                  let t = occurrenceTimes(master, originalStart: original, exception: x, time: time) else { throw RepositoryError("この回は削除されています") }
            ev = SubSchedule.resolved(master.applyingOccurrence(x), originalStart: original)
            start = t.start; end = t.end
            struck = EventOccurrence(id: "\(id)@\(original)", masterId: id, originalStart: original, event: ev, start: start, end: end, title: ev.title).isStruck
        }
        if let reason = ConversionRule.refusal(ev, struck: struck) { throw RepositoryError(reason) }

        let now = clock()
        let taskID = newId()
        let back = ev.extra?[ConversionRule.key]
        // もとがタスクだったら、タスクだけの項目（優先度・締切・見積など）を控えから戻す
        let kept: MTTask? = back?["entity"]?.stringValue == EntityName.task.rawValue ? back?["snapshot"].map(MTTask.init(json:)) : nil
        let keptSubs = Dictionary((kept == nil ? [] : back?["subtasks"]?.arrayValue ?? []).map(MTSubtask.init(json:)).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })

        var t = MTTask.make(title: ev.title, now: now, id: taskID, timeZone: ev.timeZone)
        if let kept {
            t = kept
            t.id = taskID; t.title = ev.title; t.timeZone = ev.timeZone; t.createdAt = now
        }
        t.notes = ev.notes
        t.calendarId = ev.calendarId
        if let source = t.sourceEventId, event(source) == nil { t.sourceEventId = nil }
        if let parent = t.eventId, event(parent) == nil { t.eventId = nil }
        if let symbol = ev.specType.flatMap({ SPEC_BY_ID[$0]?.symbol }) { t.icon = symbol }

        var extra = ev.extra?.objectValue ?? [:]
        for k in ConversionRule.eventOnly { extra[k] = nil }
        for k in ConversionRule.taskOnly where k != ConversionRule.key { extra[k] = kept?.extra?[k] }
        t.plannedStart = nil; t.plannedEnd = nil; t.checkAt = nil
        if ev.allDay {
            t.kind = .do
            extra["onDay"] = time.startOfDay(start).json
        } else if t.kind == .check {
            t.checkAt = start
        } else {
            t.plannedStart = start; t.plannedEnd = end
            t.estimateMinutes = nil // 時刻を決めたタスクは、開始〜終了がすべて（見積は持たない）
        }
        if t.plannedStart != nil || t.kind == .check { extra["onDay"] = nil }
        if let place = extra["place"]?["name"]?.stringValue { t.location = place } else { t.location = nil }
        if let leads = chosenNoticeLeads(ev.extra) { t.notifyMinutesBefore = leads.filter { $0 > 0 }.max() ?? (leads.isEmpty ? nil : 0) }
        extra[ConversionRule.key] = snapshot(.event, single(ev, start: start, end: end, master: master), subtasks: [])
        t.extra = .object(extra)

        let book = try belongingsSnapshot(time: time)
        let source = book.eventSource(masterID: id, key: originalStart.map { String($0) })
        var bring = book.selection(for: source)
        if let employer = ev.employerId, ev.extra?["includeWorkplaceBelongings"]?.boolValue != false {
            for item in book.selection(for: "workplace:\(employer)") where !bring.contains(where: { $0.id == item.id }) { bring.append(item) }
        }
        let items = SubSchedule.items(ev.extra)

        var undo = ConversionUndo(entity: .task, id: taskID)
        try store.transaction {
            // つながっている準備・予定の中のタスクは、新しいタスクへ付け替える（繰り返しの予定では、親に残る）
            var needs = t.extra?["dependsOn"]?.arrayValue ?? []
            if master.recurrence == nil {
                for var linked in tasks() where linked.sourceEventId == id || linked.eventId == id {
                    let before = linked.json
                    let prep = linked.sourceEventId == id
                    if prep { linked.sourceEventId = nil }
                    if linked.eventId == id { linked.eventId = nil }
                    var o = linked.extra?.objectValue ?? [:]
                    o[ConversionRule.linkKey] = .object(["task": taskID.json, "as": (prep ? "prep" : "inside").json])
                    linked.extra = .object(o); linked.updatedAt = now
                    store.put(.task, id: linked.id, json: linked.json)
                    record(.task, linked.id, op: "put", action: "relink", detail: ["snapshot": before])
                    undo.changed.append(.init(entity: .task, id: linked.id, before: before, after: linked.json))
                    if prep, !needs.contains(linked.id.json) { needs.append(linked.id.json) }
                }
            }
            if !needs.isEmpty { t.extra = (t.extra ?? .object([:])).merging(.object(["dependsOn": .array(needs)])) }

            // 詳細スケジュールは、サブタスクになる（済みも移す）。時刻は item に残し、戻すときに使う
            let holdsSubtasks = t.kind == .do && !items.isEmpty
            if holdsSubtasks { t.eventId = nil }
            try saveTask(t, isNew: true, belongings: bring)
            if holdsSubtasks {
                for (i, item) in items.enumerated() {
                    let old = keptSubs[item.id]
                    var sub = old ?? MTSubtask.make(taskId: taskID, title: item.title, order: Int64(i), now: now, id: "")
                    sub.id = newId(); sub.taskId = taskID; sub.title = item.title; sub.order = Int64(i)
                    if sub.done != item.done { sub.completedAt = item.done ? now : nil }
                    sub.done = item.done; sub.createdAt = now
                    if old?.plannedStart != nil {
                        sub.plannedStart = start + EpochMs(item.startMin) * MINUTE; sub.plannedEnd = start + EpochMs(item.endMin) * MINUTE
                    }
                    if old == nil || old?.raw[SubSchedule.itemKey] != nil { sub.raw = sub.raw.merging(.object([SubSchedule.itemKey: item.json])) }
                    try saveSubtask(sub)
                    undo.created.append(.init(entity: .subtask, id: sub.id, before: .null, after: store.get(.subtask, id: sub.id) ?? .null))
                }
            }
            undo.created.append(.init(entity: .task, id: taskID, before: .null, after: store.get(.task, id: taskID) ?? .null))

            if let original = originalStart, master.recurrence != nil {
                try cancelOccurrence(masterId: id, originalStart: original)
                undo.changed.append(.init(entity: .event, id: id, before: master.json, after: store.get(.event, id: id) ?? .null))
            } else {
                undo.removed.append(.init(entity: .event, id: id, before: store.get(.event, id: id) ?? master.json, after: .null))
                try deleteEvent(id)
            }
        }
        return undo
    }

    // MARK: タスク → 予定

    /// タスクを予定に変える。時刻を渡さないときは、タスクの時刻・チェックの時刻・日付から決める
    @discardableResult
    func convertTaskToEvent(_ id: String, start: EpochMs? = nil, end: EpochMs? = nil, time: DomainTime = .current) throws -> ConversionUndo {
        guard let t = task(id) else { throw RepositoryError("タスクが見つかりません") }
        if let reason = ConversionRule.refusal(t) { throw RepositoryError(reason) }
        let times: (start: EpochMs, end: EpochMs, allDay: Bool)
        if let start, let end { times = (start, end, false) }
        else if let own = ConversionRule.times(t, time: time) { times = own }
        else { throw RepositoryError("予定にする日時を選んでください") }
        guard times.end > times.start else { throw RepositoryError("終了は開始より後にしてください") }

        let now = clock()
        let eventID = newId()
        let subs = subtasks().filter { $0.taskId == id }
        let back = t.extra?[ConversionRule.key]
        let kept: MTEvent? = back?["entity"]?.stringValue == EntityName.event.rawValue ? back?["snapshot"].map(MTEvent.init(json:)) : nil

        var ev = MTEvent.make(title: t.title, calendarId: t.calendarId ?? MTCalendar.selfId, start: times.start, end: times.end, now: now, id: eventID, timeZone: t.timeZone)
        if let kept {
            ev = kept
            ev.id = eventID; ev.title = t.title; ev.calendarId = t.calendarId ?? kept.calendarId; ev.timeZone = t.timeZone
            ev.start = times.start; ev.end = times.end; ev.createdAt = now
            if let employer = ev.employerId, store.get(.employer, id: employer) == nil { ev.employerId = nil }
        }
        // 1回だけの予定にする（繰り返しは控えにも残していない）
        ev.recurrence = nil; ev.exceptions = []
        ev.notes = t.notes

        var extra = t.extra?.objectValue ?? [:]
        for k in ConversionRule.taskOnly { extra[k] = nil }
        extra[ConversionRule.linkKey] = nil
        for k in ConversionRule.eventOnly where !["allDay", "subSchedule", SubSchedule.doneKey, ConversionRule.key].contains(k) { extra[k] = kept?.extra?[k] }
        if times.allDay { extra["allDay"] = .bool(true) }
        if extra["place"] == nil || extra["place"]?.isNull == true, let place = t.location, !place.isEmpty { extra["place"] = .object(["name": place.json]) }
        if extra["notifies"] == nil, let lead = t.notifyMinutesBefore { extra["notifies"] = .array([.number(Double(lead))]) }
        let items = SubSchedule.items(from: subs, start: times.start, end: times.end)
        extra["subSchedule"] = items.isEmpty ? nil : .array(items.map(\.json))
        extra[ConversionRule.key] = snapshot(.task, t.json, subtasks: subs.map(\.json))
        ev.extra = .object(extra)
        let bring = try belongingsSnapshot(time: time).selection(for: "task:\(id)")

        var undo = ConversionUndo(entity: .event, id: eventID)
        try store.transaction {
            try saveEvent(ev, isNew: true, belongings: bring)
            undo.created.append(.init(entity: .event, id: eventID, before: .null, after: store.get(.event, id: eventID) ?? .null))
            // 前に付け替えた準備を、新しい予定へ戻す
            for var linked in tasks() where linked.extra?[ConversionRule.linkKey]?["task"]?.stringValue == id {
                let before = linked.json
                if linked.extra?[ConversionRule.linkKey]?["as"]?.stringValue == "inside" { linked.eventId = eventID } else { linked.sourceEventId = eventID }
                var o = linked.extra?.objectValue ?? [:]
                o[ConversionRule.linkKey] = nil
                linked.extra = .object(o); linked.updatedAt = now
                store.put(.task, id: linked.id, json: linked.json)
                record(.task, linked.id, op: "put", action: "relink", detail: ["snapshot": before])
                undo.changed.append(.init(entity: .task, id: linked.id, before: before, after: linked.json))
            }
            for sub in subs { undo.removed.append(.init(entity: .subtask, id: sub.id, before: sub.json, after: .null)) }
            undo.removed.append(.init(entity: .task, id: id, before: store.get(.task, id: id) ?? t.json, after: .null))
            try deleteTask(id, byUser: false)
        }
        return undo
    }

    // MARK: 取り消し

    /// 変換を取り消して、元の記録を元の ID で戻す
    func undoConversion(_ undo: ConversionUndo) throws {
        for x in undo.created + undo.changed {
            guard store.get(x.entity, id: x.id) == x.after else { throw RepositoryError("このあとに変更があるため、元に戻せません") }
        }
        // 変換したあとに足したサブタスクも、消さずに断る
        if undo.entity == .task {
            let made = Set(undo.created.filter { $0.entity == .subtask }.map(\.id))
            guard subtasks().allSatisfy({ $0.taskId != undo.id || made.contains($0.id) }) else { throw RepositoryError("このあとに変更があるため、元に戻せません") }
        }
        for x in undo.removed where store.get(x.entity, id: x.id) != nil { throw RepositoryError("同じIDの記録があるため、元に戻せません") }
        try store.transaction {
            for x in undo.created {
                store.delete(x.entity, id: x.id)
                record(x.entity, x.id, op: "delete", action: "undoConvert", detail: ["snapshot": x.after])
            }
            for x in undo.changed + undo.removed {
                store.put(x.entity, id: x.id, json: x.before)
                record(x.entity, x.id, op: "put", action: "undoConvert")
            }
        }
    }

    // MARK: 控え

    /// 控えの中に、前の控えを入れ子にしない
    private func snapshot(_ entity: EntityName, _ json: JSONValue, subtasks: [JSONValue]) -> JSONValue {
        var o = json.objectValue ?? [:]
        if var extra = o["extra"]?.objectValue { extra[ConversionRule.key] = nil; o["extra"] = .object(extra) }
        var out: [String: JSONValue] = ["entity": entity.rawValue.json, "snapshot": .object(o)]
        if !subtasks.isEmpty { out["subtasks"] = .array(subtasks) }
        return .object(out)
    }

    /// 繰り返しの1回を、その回だけの予定として控える（親の例外を全部は持ち込まない）
    private func single(_ ev: MTEvent, start: EpochMs, end: EpochMs, master: MTEvent) -> JSONValue {
        guard master.recurrence != nil else { return ev.json }
        var e = ev
        e.start = start; e.end = end; e.recurrence = nil; e.exceptions = []
        return e.json
    }
}

public extension SubSchedule {
    /// サブタスクに残した、もとの詳細スケジュールの項目（時刻・場所・色）
    static let itemKey = "subItem"

    /// 予定から変わったサブタスクの、もとの時刻（予定の開始からの分）
    static func item(of sub: MTSubtask) -> SubItem? { sub.raw[itemKey].flatMap(SubItem.init(json:)) }

    /// サブタスクを、予定の長さの中に並べる。時刻のある物はその時刻、無い物は残りを順に等しく分ける
    static func items(from subs: [MTSubtask], start: EpochMs, end: EpochMs) -> [SubItem] {
        let total = Int((end - start) / MINUTE)
        guard total > 0, !subs.isEmpty else { return [] }
        let share = max(step, total / subs.count / step * step)
        return subs.enumerated().map { i, sub in
            var range = clamp(min(i * share, max(0, total - step)), min((i + 1) * share, total), total: total)
            var out = SubItem(id: sub.id, lane: .task, title: sub.title, startMin: 0, endMin: step, done: sub.done)
            if let kept = item(of: sub) {
                out.lane = kept.lane; out.place = kept.place; out.color = kept.color
                if kept.startMin < total { range = clamp(kept.startMin, min(kept.endMin, total), total: total) }
            }
            if let s = sub.plannedStart, let e = sub.plannedEnd, s >= start, s < end, e > s {
                range = clamp(Int((s - start) / MINUTE), min(total, Int((e - start) / MINUTE)), total: total)
            }
            out.startMin = range.0; out.endMin = max(range.0 + 1, range.1)
            return out
        }
    }
}
