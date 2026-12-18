import Foundation

/// 時間の重なり（競合）を1か所で決める。入力の画面・予定の詳細・時間軸で同じ決まりを使う。
/// - 自分の予定（終日・中止は除く）と、時刻を決めたタスク（済み・中止・朝と夜の自動の準備は除く）
/// - 端がちょうど接するだけ（10:00 終わりと 10:00 始まり）は重なりにしない
public struct ScheduleConflict: Equatable, Sendable, Identifiable {
    public var id: String
    public var title: String
    public var start: EpochMs
    public var end: EpochMs
    public var isTask: Bool
}

public enum ScheduleConflicts {
    public static func find(start: EpochMs, end: EpochMs, events: [EventOccurrence], tasks: [MTTask],
                            excludingEvent: String? = nil, excludingTask: String? = nil) -> [ScheduleConflict] {
        guard end > start else { return [] }
        var out: [ScheduleConflict] = []
        for o in events where !o.event.allDay && !o.isStruck && o.masterId != excludingEvent && o.start < end && start < o.end {
            out.append(.init(id: "event:\(o.id)", title: o.title, start: o.start, end: o.end, isTask: false))
        }
        for t in tasks where t.id != excludingTask && !t.isDone && !t.isCancelled && !t.isArchived && !t.isAutoMorning && !t.isAutoNight {
            guard let s = t.plannedStart, let e = t.plannedEnd, s < end, start < e else { continue }
            out.append(.init(id: "task:\(t.id)", title: t.title, start: s, end: e, isTask: true))
        }
        return out.sorted { ($0.start, $0.id) < ($1.start, $1.id) }
    }

    /// 「ドイツ語基礎 9:00〜10:30 と重なり」「ドイツ語基礎ほか2件と重なり」
    public static func summary(_ xs: [ScheduleConflict], time: DomainTime) -> String? {
        guard let f = xs.first else { return nil }
        return xs.count == 1 ? "\(f.title) \(time.hm(f.start))〜\(time.hm(f.end)) と重なり" : "\(f.title)ほか\(xs.count - 1)件と重なり"
    }
}
