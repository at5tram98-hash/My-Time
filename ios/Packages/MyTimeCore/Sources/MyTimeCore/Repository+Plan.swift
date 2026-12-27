import Foundation

// 文章からの追加・計画の支援の保存（Web 版 repo.applyPlan / quickadd の保存と同じ考え方）。
// ユーザーが確認画面で承認したものだけを保存する。1回の承認＝1トランザクション。

public extension Repository {
    /// 確認画面で選んだ候補を保存する。予定の準備はタスク（sourceEventId でつながる）、作業枠は日時付きサブタスクとして作る。
    /// 戻り値は作った件数
    @discardableResult
    func createFromCandidates(_ cands: [Candidate]) throws -> Int {
        let now = clock()
        var made = 0
        try store.transaction {
            for c in cands {
                guard !c.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    throw RepositoryError("タイトルを入力してください")
                }
                if let start = c.start, let end = c.end, end <= start {
                    throw RepositoryError("「\(c.title)」の終了は開始より後にしてください")
                }
                let specJSON: JSONValue? = c.spec.map { s in
                    var details = c.details
                    if let due = c.due { details["dueAt"] = due.json }
                    return .object(["type": s.rawValue.json, "details": .object(details)])
                }
                switch c.entity {
                case .event:
                    guard let s = c.start, let e = c.end else { throw RepositoryError("「\(c.title)」の日時がありません") }
                    let cal = MTCalendar.selfId // カレンダーは「自分」。授業・勤務は種類で見分ける
                    var ev = MTEvent.make(title: c.title, calendarId: cal, start: s, end: e, now: now, id: newId())
                    var extra: [String: JSONValue] = [:]
                    if let specJSON { extra["spec"] = specJSON }
                    if c.allDay { extra["allDay"] = .bool(true) }
                    if !extra.isEmpty { ev.extra = .object(extra) }
                    ev.employerId = c.employerId
                    store.put(.event, id: ev.id, json: ev.json)
                    record(.event, ev.id, op: "put", action: "create", detail: ["via": "text".json])
                    made += 1
                    made += try addPrep(c.prep, eventId: ev.id).count
                case .task:
                    let kind: TaskKind = c.spec.map { SPEC_BY_ID[$0]!.taskKind } ?? .do
                    var t = MTTask.make(title: c.title, kind: kind, now: now, id: newId())
                    if kind == .check { t.checkAt = c.start ?? c.due } else { t.plannedStart = c.start; t.plannedEnd = c.end }
                    t.estimateMinutes = c.estimateMinutes
                    // 種類の決まらないタスクでも、読み取った締切を落とさない
                    if specJSON == nil, let due = c.due { t.assignment = .object(["deadline": due.json]) }
                    if let specJSON { t.extra = .object(["spec": specJSON]) }
                    if let sym = c.spec.flatMap({ SPEC_BY_ID[$0]?.symbol }) { t.icon = sym }
                    t = TaskStartDefaults.applied(to: t, now: now)
                    store.put(.task, id: t.id, json: t.json)
                    record(.task, t.id, op: "put", action: "create", detail: ["via": "text".json])
                    made += 1
                    try addSessions(c.sessions, taskId: t.id)
                }
            }
        }
        return made
    }

    /// 読み取った準備を、その予定につながるタスクとして作る（shift：予定の時刻を動かした分だけ準備もずらす）。作った ID を返す
    @discardableResult
    func addPrep(_ prep: [CandidateChild], eventId: String, shift: EpochMs = 0) throws -> [String] {
        let now = clock()
        var ids: [String] = []
        try store.transaction {
            for p in prep {
                guard p.end > p.start else { throw RepositoryError("準備の終了は開始より後にしてください") }
                var t = MTTask.make(title: p.title, now: now, id: newId())
                t.plannedStart = p.start + shift; t.plannedEnd = p.end + shift; t.sourceEventId = eventId
                t = TaskStartDefaults.applied(to: t, now: now)
                store.put(.task, id: t.id, json: t.json)
                record(.task, t.id, op: "put", action: "create", detail: ["via": "text".json, "prepFor": eventId.json])
                ids.append(t.id)
            }
        }
        return ids
    }

    /// 読み取った作業枠を、そのタスクのサブタスクとして作る
    func addSessions(_ sessions: [CandidateChild], taskId: String) throws {
        let now = clock()
        try store.transaction {
            for (i, s) in sessions.enumerated() {
                guard s.end > s.start else { throw RepositoryError("作業枠の終了は開始より後にしてください") }
                var sub = MTSubtask.make(taskId: taskId, title: s.title, order: Int64(i), now: now, id: newId())
                sub.plannedStart = s.start; sub.plannedEnd = s.end; sub.estimateMinutes = Int((s.end - s.start) / MINUTE)
                store.put(.subtask, id: sub.id, json: sub.json)
                record(.subtask, sub.id, op: "put", action: "create", detail: ["taskId": taskId.json, "via": "text".json])
            }
        }
    }

    /// 承認した提案を保存する（タスク・サブタスクの日時の変更と、作業枠の追加）。予定の変更は「ずらす」のときだけ
    @discardableResult
    func applyProposal(_ p: Proposal) throws -> ProposalUndo {
        let now = clock()
        var undo = ProposalUndo()
        try store.transaction {
            var changesByEntity: [EntityName: Set<String>] = [:]
            for change in p.changes {
                let entity: EntityName = change.entity == .task ? .task : change.entity == .event ? .event : .subtask
                guard changesByEntity[entity, default: []].insert(change.id).inserted else {
                    throw RepositoryError("「\(change.title)」への変更が重複しています")
                }
                guard let before = store.get(entity, id: change.id) else {
                    throw RepositoryError("「\(change.title)」が見つかりません")
                }
                let startKey = entity == .event ? "start" : "plannedStart"
                let endKey = entity == .event ? "end" : "plannedEnd"
                guard before[startKey]?.intValue == change.before.start, before[endKey]?.intValue == change.before.end else {
                    throw RepositoryError("「\(change.title)」の日時が変わっています。変更案を作り直してください")
                }
                if entity == .task {
                    let task = MTTask(json: before)
                    if let expected = change.expectedTaskStatus, task.status != expected {
                        throw RepositoryError("「\(change.title)」の状態が変わっています。変更案を作り直してください")
                    }
                    if let calendar = change.expectedCalendar, calendar != (task.calendarId ?? MTCalendar.selfId) {
                        throw RepositoryError("「\(change.title)」のカレンダーが変わっています。変更案を作り直してください")
                    }
                }
                switch (change.after.start, change.after.end) {
                case let (start?, end?) where start < end: break
                case (nil, nil) where entity != .event: break
                default: throw RepositoryError("「\(change.title)」の終了は開始より後にしてください")
                }
                undo.items.append(.init(entity: entity, id: change.id, before: before, after: .null))
            }
            for c in p.changes {
                switch c.entity {
                case .task:
                    guard var t = task(c.id), !t.isArchived, !t.isCancelled else { throw RepositoryError("「\(c.title)」が見つかりません") }
                    let prev = t.json
                    t.plannedStart = c.after.start; t.plannedEnd = c.after.end; t.updatedAt = now
                    store.put(.task, id: t.id, json: t.json)
                    record(.task, t.id, op: "put", action: "plan", detail: ["proposal": p.id.json, "snapshot": prev])
                case .event:
                    guard var e = event(c.id), !e.isArchived, !e.isStruckAll, let s = c.after.start, let en = c.after.end else { throw RepositoryError("「\(c.title)」が見つかりません") }
                    let prev = e.json
                    e.start = s; e.end = en; e.updatedAt = now
                    store.put(.event, id: e.id, json: e.json)
                    record(.event, e.id, op: "put", action: "plan", detail: ["proposal": p.id.json, "snapshot": prev])
                case .subtask:
                    guard var s = store.get(.subtask, id: c.id).map(MTSubtask.init) else { throw RepositoryError("「\(c.title)」が見つかりません") }
                    s.plannedStart = c.after.start; s.plannedEnd = c.after.end; s.updatedAt = now
                    store.put(.subtask, id: s.id, json: s.json)
                    record(.subtask, s.id, op: "put", action: "plan", detail: ["proposal": p.id.json])
                }
            }
            var lastOrderByTask: [String: Int64] = [:]
            for subtask in subtasks() {
                lastOrderByTask[subtask.taskId] = max(lastOrderByTask[subtask.taskId] ?? -1, subtask.order)
            }
            for session in p.sessions {
                guard let task = task(session.taskId), task.kind == .do, !task.isDone, !task.isArchived, !task.isCancelled else {
                    throw RepositoryError("作業枠を追加するタスクが見つかりません")
                }
                guard session.end > session.start else {
                    throw RepositoryError("「\(session.title)」の終了は開始より後にしてください")
                }
                let order = (lastOrderByTask[session.taskId] ?? -1) + 1
                lastOrderByTask[session.taskId] = order
                var subtask = MTSubtask.make(taskId: session.taskId, title: session.title, order: order, now: now, id: newId())
                subtask.plannedStart = session.start
                subtask.plannedEnd = session.end
                subtask.estimateMinutes = Int((session.end - session.start + MINUTE - 1) / MINUTE)
                let recordValue = subtask.json
                store.put(.subtask, id: subtask.id, json: recordValue)
                record(.subtask, subtask.id, op: "put", action: "create", detail: ["taskId": session.taskId.json, "proposal": p.id.json])
                undo.created.append(subtask.id)
                undo.createdSnapshots[subtask.id] = recordValue
            }
            // 適用したあとの姿を覚える（取り消すとき、後から変えたものは戻さない）
            for i in undo.items.indices { undo.items[i].after = store.get(undo.items[i].entity, id: undo.items[i].id) ?? .null }
        }
        return undo
    }

    /// 変更案の適用を取り消す：この変更案で動かした物と作った作業枠だけを、適用前へ戻す。
    /// 適用のあとで別に変えた物があれば、何も戻さずに理由を返す（半分だけ戻さない）
    func undoProposal(_ u: ProposalUndo) throws {
        try store.transaction {
            for it in u.items where store.get(it.entity, id: it.id) != it.after {
                throw RepositoryError("このあとに変更があるため、変更案を元に戻せません")
            }
            for (id, expected) in u.createdSnapshots where store.get(.subtask, id: id) != expected {
                throw RepositoryError("追加した作業枠にこのあとの変更があるため、変更案を元に戻せません")
            }
            for it in u.items {
                store.put(it.entity, id: it.id, json: it.before)
                record(it.entity, it.id, op: "put", action: "undo", detail: ["undo": "proposal".json])
            }
            for id in u.created where store.get(.subtask, id: id) != nil {
                store.delete(.subtask, id: id)
                record(.subtask, id, op: "delete", action: "undo", detail: ["undo": "proposal".json])
            }
        }
    }

    /// 操作履歴（新しい順）
    func history(limit: Int = 200) -> [JSONValue] {
        store.recentLogs(limit: limit)
    }
}

/// 変更案を元に戻すための控え（適用前と適用後の姿、作った作業枠）
public struct ProposalUndo: Sendable {
    public struct Item: Sendable { public var entity: EntityName; public var id: String; public var before: JSONValue; public var after: JSONValue }
    public var items: [Item] = []
    public var created: [String] = []
    var createdSnapshots: [String: JSONValue] = [:]
    public init() {}
}
