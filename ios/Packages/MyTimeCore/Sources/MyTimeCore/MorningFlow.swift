import Foundation

// MARK: - 朝の図（起きる → 準備 → 持ち物 → 出発）と、いちばん上の数字
//
// 画面に出す前の計算だけ。時刻の決まり（出発・準備の開始）は MorningAuto / Departure の結果をそのまま使う。

public struct MorningFlow: Equatable, Sendable {
    public enum Kind: String, Sendable { case wake, prepare, belongings, leave }
    public struct Station: Equatable, Sendable, Identifiable {
        public var kind: Kind
        public var at: EpochMs
        public var id: String { kind.rawValue }
        public init(kind: Kind, at: EpochMs) { self.kind = kind; self.at = at }
    }
    /// 左から順に。同じ時刻に起きて始める朝は「起きる」1つにまとめる
    public var stations: [Station]

    public init(stations: [Station]) { self.stations = stations }

    /// 予定の朝。startedAt・readyAt を渡すと、実際の開始と、準備の終わり（見込みか実績）に置き換える
    public static func make(plan: MorningPlan, wakeAt: EpochMs? = nil, startedAt: EpochMs? = nil, readyAt: EpochMs? = nil) -> MorningFlow {
        let start = startedAt ?? plan.start
        let ready = max(start, readyAt ?? plan.end)
        var stations: [Station] = []
        if let wakeAt, wakeAt < start {
            stations.append(.init(kind: .wake, at: wakeAt))
            stations.append(.init(kind: .prepare, at: start))
        } else {
            stations.append(.init(kind: startedAt == nil && wakeAt == start ? .wake : .prepare, at: start))
        }
        stations.append(.init(kind: .belongings, at: ready))
        stations.append(.init(kind: .leave, at: plan.leaveAt))
        return MorningFlow(stations: stations)
    }

    /// 駅と駅の間の長さ（遅れて前後が入れ替わったところは 0）
    public var gaps: [EpochMs] { zip(stations, stations.dropFirst()).map { max(0, $1.at - $0.at) } }

    /// 図での各区間の長さの割合（合計1）。短い区間も見えるように、最低の割合を先に取る
    public func weights(minimum: Double) -> [Double] {
        let gaps = gaps
        guard !gaps.isEmpty else { return [] }
        let floor = min(max(0, minimum), 1 / Double(gaps.count))
        let rest = 1 - floor * Double(gaps.count)
        let total = gaps.reduce(0, +)
        return gaps.map { floor + rest * (total > 0 ? Double($0) / Double(total) : 1 / Double(gaps.count)) }
    }

    /// その時刻が図のどこか（0〜1）。朝の外なら nil
    public func position(at t: EpochMs, minimum: Double) -> Double? {
        guard let first = stations.first?.at, let last = stations.last?.at, t >= first, t <= last else { return nil }
        var x = 0.0
        for (i, w) in weights(minimum: minimum).enumerated() {
            let a = stations[i].at, b = stations[i + 1].at
            if b > a, t < b { return x + w * Double(max(0, t - a)) / Double(b - a) }
            x += w
        }
        return 1
    }
}

/// 朝の画面のいちばん上の大きな数字（1つだけ）
public enum MorningHeadline: Equatable, Sendable {
    /// 出発までに、準備と持ち物を終えても残る分（負は遅れ）
    case margin(Int)
    /// まだ先の朝：準備を始める時刻
    case startsAt(EpochMs)
    /// 準備は済んだ：出発までの分
    case untilLeave(Int)
    /// 出発が決まらない朝：残りの見込みの分
    case remaining(Int)
    /// 時間の分からない工程がある・工程が無い
    case unknown

    /// 余裕を分で言うのは、始まる3時間前から（それより前は始める時刻のほうが役に立つ）
    static let near: EpochMs = 3 * HOUR

    public static func make(plan: MorningPlan?, running: Bool, finished: Bool, remainingMs: EpochMs, unknownSteps: Int, now: EpochMs) -> MorningHeadline {
        func minutes(_ ms: EpochMs) -> Int { Int((Double(ms) / Double(MINUTE)).rounded(.down)) }
        guard let plan else { return remainingMs > 0 && unknownSteps == 0 ? .remaining(Int((remainingMs + MINUTE - 1) / MINUTE)) : .unknown }
        if finished { return .untilLeave(max(0, minutes(plan.leaveAt - now))) }
        if !running, now < plan.start - near { return .startsAt(plan.start) }
        // 時間の分からない工程があるときに、余裕があるように見せない
        guard unknownSteps == 0 else { return running ? .unknown : .startsAt(plan.start) }
        // 出発を大きく過ぎて始めていない朝は「何時間おくれ」と言わない
        if !running, now > plan.leaveAt { return remainingMs > 0 ? .remaining(Int((remainingMs + MINUTE - 1) / MINUTE)) : .unknown }
        return .margin(minutes(plan.leaveAt - now - remainingMs - EpochMs(plan.belongingsMinutes) * MINUTE))
    }
}

public extension MorningRoutine {
    /// まとまり（顔・髪…）ごとの配分
    struct Share: Equatable, Sendable, Identifiable {
        public var group: String
        public var ms: EpochMs
        public var steps: Int
        public var id: String { group }
    }

    /// 使う工程の時間を、まとまりごとに足す（出てきた順。時間の分からない工程は長さ0で数だけ入る）
    func shares(steps selected: [MorningStep]? = nil) -> [Share] {
        var out: [Share] = []
        for s in selected ?? enabledSteps {
            let ms = estimatedDuration(of: s) ?? 0
            let group = s.group.isEmpty ? "その他" : s.group
            if let i = out.firstIndex(where: { $0.group == group }) { out[i].ms += ms; out[i].steps += 1 }
            else { out.append(Share(group: group, ms: ms, steps: 1)) }
        }
        return out
    }

    /// 最近の朝のうち、最後まで終えて長さが確かなもの（新しい順）。押し忘れで何時間にもなった分・計らずに完了した分は除く
    func recentMornings(limit: Int) -> [MorningRun] {
        Array(history.filter { run in
            guard run.cancelledAt == nil, let end = run.finishedAt, run.measuredCount > 0 else { return false }
            let ms = run.elapsed(now: end)
            return ms > 0 && ms <= 6 * HOUR
        }.sorted { ($0.startedAt, $0.id) > ($1.startedAt, $1.id) }.prefix(max(0, limit)))
    }
}

public extension MorningRun {
    /// 終えた朝にかかった時間（一時停止を除く）
    var finishedDuration: EpochMs { elapsed(now: finishedAt ?? cancelledAt ?? startedAt) }
}
