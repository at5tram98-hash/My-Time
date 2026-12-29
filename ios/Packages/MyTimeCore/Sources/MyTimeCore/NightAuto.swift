import Foundation

/// 夜の準備の自動配置：曜日と始める時刻から、その日のカレンダーに「夜の準備」を置く（朝と同じく本物のタスク）
public extension MTTask {
    var isAutoNight: Bool { extra?["autoNight"].map { !$0.isNull } ?? false }
}

public enum NightAuto {
    static func dayKey(_ t: MTTask) -> EpochMs? { t.extra?["autoNight"]?["day"]?.intValue }
    static func placedAt(_ t: MTTask) -> EpochMs? { t.extra?["autoNight"]?["placedAt"]?.intValue }
    /// 夜の準備を始めた時刻から、その夜のタスクを探す（0時をまたいで終えても、始めた日の分を選ぶ）
    public static func task(in tasks: [MTTask], startedAt: EpochMs, time: DomainTime = .current) -> MTTask? {
        let day = time.startOfDay(startedAt)
        let mine = tasks.filter { t in
            guard t.isAutoNight else { return false }
            if dayKey(t) == day { return true }
            return t.plannedStart.map { time.startOfDay($0) == day } ?? false
        }
        // 進めている途中の分を先に。無ければ、その日の分（手で別の日へ動かした分より優先）
        return mine.first { $0.status == .running || $0.status == .paused }
            ?? mine.first { dayKey($0) == day } ?? mine.first
    }
    /// 自動で置いたまま（始めていない・時刻を手で動かしていない）なら置き直してよい
    public static func canReposition(_ t: MTTask) -> Bool {
        t.isAutoNight && t.status == .notStarted && t.actualStart == nil && t.plannedStart == placedAt(t)
    }
}

public extension Repository {
    func skipAutoNight(day: EpochMs, time: DomainTime = .current) {
        let day = time.startOfDay(day)
        updateSettings { settings in
            var days = (settings.raw["autoNightSkip"]?.arrayValue ?? []).compactMap(\.intValue).filter { $0 >= day - 30 * DAY }
            if !days.contains(day) { days.append(day) }
            settings.raw = settings.raw.merging(.object(["autoNightSkip": .array(days.map(\.json))]))
        }
    }

    /// その日の夜を置く・動かす・外す。startMinute が nil か、その曜日が対象外なら外す。
    /// 始めた・済んだ・手で動かした分はそのまま残す
    @discardableResult
    func autoPlaceNight(day: EpochMs, startMinute: Int?, weekdays: Set<Int>, minutes: Int, steps: Int,
                        time: DomainTime = .current, tasks known: [MTTask]? = nil) throws -> Bool {
        let day = time.startOfDay(day)
        let mine = (known ?? tasks()).filter { $0.isAutoNight && NightAuto.dayKey($0) == day }.sorted { $0.id < $1.id }
        let editable = mine.filter(NightAuto.canReposition)
        let protected = mine.count != editable.count
        let wanted: (EpochMs, EpochMs)? = {
            guard settings().raw["autoNightSkip"]?.arrayValue?.contains(where: { $0.intValue == day }) != true,
                  let m = startMinute, weekdays.contains(time.weekday(day)), !protected else { return nil }
            let s = day + EpochMs(m) * MINUTE
            return (s, s + EpochMs(max(5, minutes)) * MINUTE)
        }()
        var changed = false
        try store.transaction {
            let keep = wanted != nil ? editable.first : nil
            for t in editable where t.id != keep?.id {
                store.delete(.task, id: t.id)
                record(.task, t.id, op: "delete", action: "reconcileNight", detail: ["snapshot": t.json])
                changed = true
            }
            guard let (s, e) = wanted else { return }
            var task = keep ?? MTTask.make(title: "夜の準備", now: clock(), id: "auto-night-\(day)", timeZone: time.calendar.timeZone.identifier)
            if keep == nil, self.task(task.id) != nil { task.id = newId() }
            let meta: JSONValue = .object(["day": day.json, "placedAt": s.json, "steps": .number(Double(steps))])
            if task.plannedStart == s, task.plannedEnd == e, task.extra?["autoNight"] == meta { return }
            task.icon = "moon"
            task.plannedStart = s; task.plannedEnd = e
            var extra = task.extra?.objectValue ?? [:]
            extra["autoNight"] = meta
            task.extra = .object(extra)
            task.updatedAt = clock()
            store.put(.task, id: task.id, json: task.json)
            record(.task, task.id, op: "put", action: keep == nil ? "create" : "reconcileNight")
            changed = true
        }
        return changed
    }

    /// 過ぎた日の、始めなかった自動の夜を片付ける（期限切れとして残り続けないように）。始めた・手で動かした分は残す
    @discardableResult
    func pruneStaleNights(before today: EpochMs, time: DomainTime = .current) throws -> Bool {
        let today = time.startOfDay(today)
        let stale = tasks().filter { t in NightAuto.canReposition(t) && (NightAuto.dayKey(t) ?? today) < today }
        guard !stale.isEmpty else { return false }
        try store.transaction {
            for t in stale {
                store.delete(.task, id: t.id)
                record(.task, t.id, op: "delete", action: "pruneNight", detail: ["snapshot": t.json])
            }
        }
        return true
    }
}
