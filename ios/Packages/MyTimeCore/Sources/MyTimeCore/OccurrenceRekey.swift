import Foundation

public extension RecurrenceRule {
    /// 始まりの日を動かしたとき、曜日の指定が前の始まりの曜日1つだけなら、新しい曜日に合わせる（複数の曜日・平日はそのまま）
    func followingStart(from old: Int, to new: Int) -> RecurrenceRule {
        guard freq == .weekly, old != new, let days = byWeekday, Set(days) == [old] else { return self }
        var rule = self
        rule.byWeekday = [new]
        return rule
    }
}

/// 繰り返しの予定の始まり（時刻・日付）を変えたとき、個別に削除・移動・中止した回を新しい回へ結び直す。
/// 回は「規則上の開始」で見分けるので、元の予定の時刻だけを変えると、どの回の変更か分からなくなる。
/// 日付は保ち、時刻だけを新しくする。毎週で曜日が動いたとき・毎月で日が動いたときは、その分の日付も動かす。
public struct OccurrenceRekey: Sendable {
    private let old: MTEvent
    private let new: MTEvent
    private let oldRule: RecurrenceRule
    private let newRule: RecurrenceRule
    private let time: DomainTime

    /// 結び直しがいらないとき（繰り返しでない・始まりが同じ）は nil
    public init?(from old: MTEvent, to new: MTEvent, time: DomainTime = .current) {
        guard let a = old.recurrence, let b = new.recurrence, old.start != new.start else { return nil }
        // 終わる日を縮めたあとの回も、回として見分ける
        var origin = old
        origin.recurrence?.until = nil
        self.old = origin; self.new = new; oldRule = a; newRule = b; self.time = time
    }

    /// 新しい回の開始。前の予定の回でなければ nil（すでに結び付いていない古い記録は動かさない）
    public func key(_ original: EpochMs) -> EpochMs? {
        guard original < .max, ruleStarts(old, from: original, to: original + 1, time: time).contains(original) else { return nil }
        return moved(original)
    }

    /// 個別の変更・「この回以降を中止」・回ごとの「済み」を、新しい回に付け替えた予定
    public func applied(to event: MTEvent) -> MTEvent {
        var e = event
        let pairs = e.exceptions.map { ($0, key($0.originalStart)) }
        let taken = Set(pairs.compactMap(\.1))
        e.exceptions = pairs.compactMap { x, to -> RecurrenceException? in
            // 結び付いていない古い記録が、付け替えた先の回をふさがないように
            guard let to else { return taken.contains(x.originalStart) ? nil : x }
            var y = x
            y.originalStart = to
            // 名前やメモだけ変えた回にも前の時刻が入っている。動かしていない回は、新しい時刻に合わせる
            if let usual = occurrenceTimes(old, originalStart: x.originalStart, exception: nil, time: time),
               x.start == usual.start, x.end == usual.end,
               let next = occurrenceTimes(event, originalStart: to, exception: nil, time: time) {
                y.start = next.start
                y.end = next.end
            }
            return y
        }
        guard var extra = e.extra?.objectValue else { return e }
        if let from = e.struckFrom { extra["struckFrom"] = .number(Double(moved(from))) }
        if let marks = extra[SubSchedule.doneKey]?.objectValue {
            var next: [String: JSONValue] = [:]
            for (k, v) in marks {
                let to = EpochMs(k).flatMap { key($0) }
                next[to.map { String($0) } ?? k] = v
            }
            extra[SubSchedule.doneKey] = .object(next)
        }
        e.extra = .object(extra)
        return e
    }

    /// 日付を求めて、新しい始まりの時刻に合わせる
    private func moved(_ original: EpochMs) -> EpochMs {
        if sameRhythm, newRule.freq == .monthly { return movedMonth(original) }
        let day = time.addDays(time.startOfDay(original), dayShift)
        return time.addDays(new.start, days(from: new.start, to: day))
    }

    private var step: Int { max(1, newRule.interval) }
    /// 単位と間隔が同じか（違えば別の繰り返しなので、日付は動かさない）
    private var sameRhythm: Bool { oldRule.freq == newRule.freq && max(1, oldRule.interval) == step }

    /// 回の日付を動かす日数（1周期より大きい移動は、余りの分だけ）
    private var dayShift: Int {
        guard sameRhythm else { return 0 }
        let start = days(from: old.start, to: new.start)
        switch newRule.freq {
        case .daily: return start % step
        case .monthly: return 0
        case .weekly:
            let a = time.weekday(old.start), b = time.weekday(new.start)
            let from = weekdays(oldRule, start: a), to = weekdays(newRule, start: b)
            if from == [a], to == [b] { return start % (7 * step) }
            guard from == to else { return 0 }
            // 曜日の指定があるときは曜日を保つ。隔週などで週がずれたときだけ週を合わせる
            return (start + a - b) / 7 % step * 7
        }
    }

    private func weekdays(_ rule: RecurrenceRule, start: Int) -> Set<Int> {
        let chosen = Set(rule.byWeekday ?? []).filter { (0..<7).contains($0) }
        return chosen.isEmpty ? [start] : chosen
    }

    private func movedMonth(_ original: EpochMs) -> EpochMs {
        let shift = months(from: old.start, to: new.start) % step
        let amount = months(from: new.start, to: original) + shift
        return time.addMonths(new.start, amount)
    }

    private func days(from a: EpochMs, to b: EpochMs) -> Int {
        let start = time.date(time.startOfDay(a)), end = time.date(time.startOfDay(b))
        return time.calendar.dateComponents([.day], from: start, to: end).day ?? 0
    }

    private func months(from a: EpochMs, to b: EpochMs) -> Int {
        let x = time.calendar.dateComponents([.year, .month], from: time.date(a))
        let y = time.calendar.dateComponents([.year, .month], from: time.date(b))
        return ((y.year ?? 0) - (x.year ?? 0)) * 12 + (y.month ?? 0) - (x.month ?? 0)
    }
}
