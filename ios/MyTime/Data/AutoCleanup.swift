import Foundation
import MyTimeCore

struct AutoDeletePrefs: Codable, Equatable {
    var enabled = false
    var days = 7
    var includeUnfinishedTasks = false
    var includeCheckpoints = true
    var purgeArchived = true

    init() {}

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        enabled = (try? container.decode(Bool.self, forKey: .enabled)) ?? false
        days = min(365, max(2, (try? container.decode(Int.self, forKey: .days)) ?? 7))
        includeUnfinishedTasks = (try? container.decode(Bool.self, forKey: .includeUnfinishedTasks)) ?? false
        includeCheckpoints = (try? container.decode(Bool.self, forKey: .includeCheckpoints)) ?? true
        purgeArchived = (try? container.decode(Bool.self, forKey: .purgeArchived)) ?? true
    }
}

@MainActor
enum AutoCleanup {
    struct Plan: Equatable {
        var events: [String] = []
        var tasks: [String] = []
        var checkpoints: [String] = []
        var purgeEvents: [String] = []
        var purgeTasks: [String] = []

        var archiveCount: Int { events.count + tasks.count }
        var purgeCount: Int { purgeEvents.count + purgeTasks.count }
        var isEmpty: Bool { archiveCount + checkpoints.count + purgeCount == 0 }
    }

    static func plan(model: AppModel, prefs: AutoDeletePrefs, now: EpochMs, preview: Bool = false) -> Plan {
        guard prefs.enabled || preview else { return Plan() }
        var plan = Plan()
        plan.events = AutoDeleteRules.expiredEvents(model.events, now: now, days: prefs.days)
        plan.tasks = AutoDeleteRules.expiredTasks(model.tasks, now: now, days: prefs.days, includeUnfinished: prefs.includeUnfinishedTasks)
        if prefs.includeCheckpoints {
            let records = model.settings.raw[AppModel.checkpointsKey]?.arrayValue ?? []
            plan.checkpoints = AutoDeleteRules.expiredCheckpoints(records, now: now, days: prefs.days)
        }
        if prefs.purgeArchived && !preview {
            // 勤務は給与の計算に使うので、保管のまま残す
            let events = model.archivedEvents.filter { $0.employerId == nil && $0.specType != .shift }.compactMap { event in event.extra?["archivedAt"]?.intValue.map { (event.id, $0) } }
            let tasks = model.archivedTasks.compactMap { task in task.extra?["archivedAt"]?.intValue.map { (task.id, $0) } }
            plan.purgeEvents = AutoDeleteRules.purgeable(archivedAt: Dictionary(events, uniquingKeysWith: min), now: now)
            plan.purgeTasks = AutoDeleteRules.purgeable(archivedAt: Dictionary(tasks, uniquingKeysWith: min), now: now)
        }
        return plan
    }

    @discardableResult
    static func run(model: AppModel, requested: Plan? = nil) -> Plan {
        let now = model.now
        let eligible = plan(model: model, prefs: model.autoDeletePrefs, now: now, preview: requested != nil)
        let plan: Plan
        if let requested {
            plan = Plan(events: eligible.events.filter(Set(requested.events).contains),
                        tasks: eligible.tasks.filter(Set(requested.tasks).contains),
                        checkpoints: eligible.checkpoints.filter(Set(requested.checkpoints).contains))
        } else {
            plan = eligible
        }
        guard !plan.isEmpty else { return plan }
        let saved = model.perform {
            try model.repo.applyCleanup(archiveEvents: plan.events, archiveTasks: plan.tasks,
                                        purgeEvents: plan.purgeEvents, purgeTasks: plan.purgeTasks,
                                        removeCheckpoints: plan.checkpoints, at: now)
        }
        Diagnostics.record("cleanup", ok: saved, saved
                           ? "保管 \(plan.archiveCount)件・完全削除 \(plan.purgeCount + plan.checkpoints.count)件"
                           : "片づけを保存できませんでした")
        return saved ? plan : Plan()
    }

    static func restore(model: AppModel, events: [String], tasks: [String]) -> Bool {
        model.perform("保管中の記録を戻しました") {
            try model.repo.restoreArchived(events: events, tasks: tasks)
        }
    }
}
