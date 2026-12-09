import Foundation
import MyTimeCore

/// 翌日計画。前の日に下書きし、「承認」すると本当の予定・タスクになる。
/// 承認した時点の計画は残し、当日の今日の画面の右端に灰色の「計画」として出す（実際と見比べる）。
/// 保存は設定の iosDayPlans（Web 版は知らない項目を無視する）：{ "2026-11-17": { status, approvedAt, items: [...] } }
struct PlanItem: Identifiable, Equatable, Hashable {
    enum Kind: String { case task, event }
    var id: String
    var kind: Kind
    var title: String
    var start: EpochMs
    var end: EpochMs
    /// 予定のときのカレンダー
    var calendarId: String?
    /// 承認で作った予定・タスクの ID
    var refId: String?
    /// 前の計画から写した元の項目。もう一度写しても同じ行を増やさない。
    var copiedFrom: String?

    init(id: String, kind: Kind, title: String, start: EpochMs, end: EpochMs, calendarId: String? = nil,
         refId: String? = nil, copiedFrom: String? = nil) {
        self.id = id; self.kind = kind; self.title = title; self.start = start; self.end = end; self.calendarId = calendarId; self.refId = refId
        self.copiedFrom = copiedFrom
    }

    init?(_ v: JSONValue) {
        guard let id = v["id"]?.stringValue, let s = v["start"]?.intValue, let e = v["end"]?.intValue else { return nil }
        self.id = id
        kind = Kind(rawValue: v["kind"]?.stringValue ?? "task") ?? .task
        title = v["title"]?.stringValue ?? ""
        start = s; end = e
        calendarId = v["calendarId"]?.stringValue
        refId = v["refId"]?.stringValue
        copiedFrom = v["copiedFrom"]?.stringValue
    }

    var json: JSONValue {
        .object(["id": .string(id), "kind": .string(kind.rawValue), "title": .string(title), "start": .number(Double(start)), "end": .number(Double(end)),
                 "calendarId": calendarId.map { .string($0) } ?? .null, "refId": refId.map { .string($0) } ?? .null,
                 "copiedFrom": copiedFrom.map { .string($0) } ?? .null])
    }
}

struct DayPlan: Equatable {
    var items: [PlanItem] = []
    /// draft（下書き）/ approved（承認済み）
    var status = "draft"
    var approvedAt: EpochMs?
    /// その日の目標（ひとこと）
    var goal: String = ""

    var isApproved: Bool { status == "approved" }
    var isEmpty: Bool { items.isEmpty && goal.isEmpty && !isApproved }

    init(items: [PlanItem] = [], status: String = "draft", approvedAt: EpochMs? = nil) { self.items = items; self.status = status; self.approvedAt = approvedAt }

    init(_ v: JSONValue?) {
        items = (v?["items"]?.arrayValue ?? []).compactMap(PlanItem.init).sorted { ($0.start, $0.id) < ($1.start, $1.id) }
        status = v?["status"]?.stringValue ?? "draft"
        approvedAt = v?["approvedAt"]?.intValue
        goal = v?["goal"]?.stringValue ?? ""
    }

    var json: JSONValue {
        .object(["status": .string(status), "approvedAt": approvedAt.map { .number(Double($0)) } ?? .null, "items": .array(items.map(\.json)), "goal": .string(goal)])
    }
}

extension AppModel {
    static let plansKey = "iosDayPlans"

    func planKey(_ day: EpochMs) -> String {
        let c = time.calendar.dateComponents([.year, .month, .day], from: time.date(day))
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// その日の計画（なければ nil）
    func dayPlan(_ day: EpochMs) -> DayPlan? {
        guard let v = settings.raw[Self.plansKey]?[planKey(day)] else { return nil }
        let p = DayPlan(v)
        return p.isEmpty ? nil : p
    }

    func personalPlanBookings(on day: EpochMs, excluding refs: Set<String> = []) -> [BusyItem] {
        let events = expandAll(self.events, from: day, to: time.addDays(day, 2), time: time)
            .filter { $0.event.calendarId == MTCalendar.selfId && !refs.contains($0.masterId) }
        let tasks = self.tasks.filter { ($0.calendarId ?? MTCalendar.selfId) == MTCalendar.selfId }
        return busyItems(events: events, tasks: tasks, subtasks: subtasks).filter { !refs.contains($0.refId) }
    }

    @discardableResult
    func saveDayPlan(_ day: EpochMs, _ plan: DayPlan?) -> Bool {
        let key = planKey(day)
        let cutoff = planKey(time.addDays(time.startOfDay(now), -30))
        do {
            try repo.store.transaction {
                guard !DayPlan(repo.settings().raw[Self.plansKey]?[key]).isApproved else {
                    throw RepositoryError("承認済みの計画は変更できません")
                }
                repo.updateSettings { s in
                    var all = s.raw[Self.plansKey]?.objectValue ?? [:]
                    all[key] = plan?.json
                    for k in all.keys where k < cutoff { all[k] = nil }
                    s.raw = s.raw.merging(.object([Self.plansKey: .object(all)]))
                }
            }
            reload()
            return true
        } catch {
            errorMessage = (error as? CustomStringConvertible)?.description ?? error.localizedDescription
            reload()
            return false
        }
    }

    /// 承認：計画を本当の予定・タスクにする（計画そのものは灰色の「計画」として残す）。取り消しは iPhone を振る
    @discardableResult
    func approveDayPlan(_ day: EpochMs) -> Int {
        guard var plan = dayPlan(day), !plan.isApproved, !plan.items.isEmpty else { return 0 }
        let key = planKey(day)
        let at = now
        let before = plan
        var created: [(entity: EntityName, id: String, after: JSONValue)] = []
        var scheduled: [(previous: MTTask, after: JSONValue)] = []
        var approved: DayPlan?
        let ok = perform("計画を承認しました（\(plan.items.count)件）", undo: { [weak self] in
            guard let self, let approved else { return }
            try self.repo.store.transaction {
                guard DayPlan(self.repo.settings().raw[Self.plansKey]?[key]) == approved,
                      created.allSatisfy({ self.repo.store.get($0.entity, id: $0.id) == $0.after }),
                      scheduled.allSatisfy({ self.repo.store.get(.task, id: $0.previous.id) == $0.after }) else {
                    throw RepositoryError("承認のあとに変更があるため、計画を元に戻せません")
                }
                let eventIDs = Set(created.filter { $0.entity == .event }.map { $0.id })
                let taskIDs = Set(created.filter { $0.entity == .task }.map { $0.id })
                let hasLinkedTasks = self.repo.store.all(.task).map(MTTask.init).contains { task in
                    task.eventId.map(eventIDs.contains) == true || task.sourceEventId.map(eventIDs.contains) == true
                }
                let hasSubtasks = self.repo.subtasks().contains { taskIDs.contains($0.taskId) }
                guard !hasLinkedTasks, !hasSubtasks else {
                    throw RepositoryError("承認した項目に準備かサブタスクが追加されているため、元に戻せません")
                }
                for item in created {
                    if item.entity == .event { try self.repo.deleteEvent(item.id) }
                    else { try self.repo.deleteTask(item.id, byUser: false) }
                }
                for task in scheduled { try self.repo.saveTask(task.previous, isNew: false) }
                self.writePlan(before, key: key)
            }
        }) {
            try repo.store.transaction {
                guard DayPlan(repo.settings().raw[Self.plansKey]?[key]) == before else {
                    throw RepositoryError("計画が変更されています。表示を開き直してください")
                }
                let availableCalendars = Set(repo.calendars().map(\.id))
                let fallbackCalendar = calendars.first?.id ?? MTCalendar.selfId
                for i in plan.items.indices {
                    let it = plan.items[i]
                    let name = it.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "（無題）" : it.title
                    if it.kind == .event {
                        let calendarID = it.calendarId ?? fallbackCalendar
                        guard availableCalendars.contains(calendarID) else { throw RepositoryError("「\(name)」のカレンダーを選び直してください") }
                        let event = MTEvent.make(title: name, calendarId: calendarID, start: it.start, end: it.end, now: at, id: repo.newId())
                        try repo.saveEvent(event, isNew: true)
                        guard let saved = repo.store.get(.event, id: event.id) else { throw RepositoryError("「\(name)」を保存できませんでした") }
                        plan.items[i].refId = event.id
                        created.append((.event, event.id, saved))
                    } else if let id = it.refId {
                        guard var task = repo.task(id), task.kind == .do, task.status == .notStarted,
                              (task.calendarId ?? MTCalendar.selfId) == MTCalendar.selfId,
                              !task.isArchived, !task.isCancelled, task.onDay == nil,
                              task.plannedStart == nil, task.plannedEnd == nil else {
                            throw RepositoryError("「\(name)」は変更済みです。下書きから外して計画を入れ直してください")
                        }
                        let previous = task
                        task.plannedStart = it.start
                        task.plannedEnd = it.end
                        try repo.saveTask(task, isNew: false)
                        guard let saved = repo.store.get(.task, id: task.id) else { throw RepositoryError("「\(name)」を保存できませんでした") }
                        scheduled.append((previous, saved))
                    } else {
                        var task = MTTask.make(title: name, now: at, id: repo.newId())
                        task.plannedStart = it.start
                        task.plannedEnd = it.end
                        try repo.saveTask(task, isNew: true)
                        guard let saved = repo.store.get(.task, id: task.id) else { throw RepositoryError("「\(name)」を保存できませんでした") }
                        plan.items[i].refId = task.id
                        created.append((.task, task.id, saved))
                    }
                }
                plan.status = "approved"
                plan.approvedAt = at
                writePlan(plan, key: key)
                approved = plan
            }
        }
        return ok ? plan.items.count : 0
    }

    private func writePlan(_ plan: DayPlan, key: String) {
        repo.updateSettings { settings in
            var plans = settings.raw[Self.plansKey]?.objectValue ?? [:]
            plans[key] = plan.json
            settings.raw = settings.raw.merging(.object([Self.plansKey: .object(plans)]))
        }
    }
}
