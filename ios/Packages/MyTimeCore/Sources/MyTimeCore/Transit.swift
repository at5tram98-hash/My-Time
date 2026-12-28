import Foundation

// 移動中（10.5）：家（または前の場所）を出てから着くまで。
// 位置は調べず、出発の時刻と移動時間から計算する。違うときは、人が押して直す（出発した・まだ出ていない・着いた）。

/// 人が押した印（予定の回ごと）
public struct TripMark: Codable, Equatable, Sendable {
    /// 「出発した」を押した時刻
    public var left: EpochMs?
    /// 「着いた」を押した時刻
    public var arrived: EpochMs?
    /// 「まだ出ていない」
    public var held: Bool
    public init(left: EpochMs? = nil, arrived: EpochMs? = nil, held: Bool = false) { self.left = left; self.arrived = arrived; self.held = held }
}

extension DashboardBrief {
    public struct Transit: Equatable, Sendable {
        public enum Phase: String, Sendable { case moving, arrived }
        /// 区間（時刻は実際に出た時刻に合わせてずらしたもの）
        public struct Leg: Equatable, Sendable, Identifiable {
            public var id: String
            public var mode: TravelLeg.Mode
            public var from: String
            public var to: String
            public var line: String?
            public var start: EpochMs
            public var end: EpochMs
        }
        public var phase: Phase
        /// 印を覚えるときの名前（帰りは予定と別）
        public var key: String
        public var ref: Ref
        /// 予定の題名
        public var title: String
        public var from: String
        public var to: String
        public var leftAt: EpochMs
        public var arriveAt: EpochMs
        /// 予定の開始（帰りは着く時刻）
        public var start: EpochMs
        /// 帰り道
        public var returning: Bool
        public var legs: [Leg]

        /// 進んだ割合（0〜1）
        public func share(at now: EpochMs) -> Double {
            guard arriveAt > leftAt else { return 1 }
            return min(1, max(0, Double(now - leftAt) / Double(arriveAt - leftAt)))
        }
        public func minutesLeft(at now: EpochMs) -> Int { max(0, Int((arriveAt - now + MINUTE - 1) / MINUTE)) }
        /// いまの区間。乗り換えの待ちの間は、次に乗る区間
        public func leg(at now: EpochMs) -> Leg? { legs.first { now < $0.end } ?? legs.last }
        /// いまの移動手段。段取りが無いときは、短ければ徒歩、長ければ電車として描く
        public func mode(at now: EpochMs) -> TravelLeg.Mode { leg(at: now)?.mode ?? (arriveAt - leftAt <= 20 * MINUTE ? .walk : .train) }
        /// 予定に遅れる分
        public var late: Int { returning ? 0 : max(0, Int((arriveAt - start) / MINUTE)) }
    }

    public static func returnKey(_ id: String) -> String { "back:" + id }

    /// 予定1つへの移動。まだ出ていない・終わったときは nil
    public static func transit(to o: EventOccurrence, leave: DepartureLeave, legs: [TravelLeg], mark: TripMark?, now: EpochMs) -> Transit? {
        guard now < o.end else { return nil }
        let left: EpochMs
        if let m = mark?.left { left = m } else if mark?.held == true { return nil } else { left = leave.at }
        guard left <= now else { return nil }
        let shift = left - leave.at
        var t = Transit(phase: .moving, key: o.id, ref: .event(o.id), title: o.title, from: leave.from,
                        to: nextOf(o).place ?? (leave.to.isEmpty ? o.title : leave.to),
                        leftAt: left, arriveAt: max(left + MINUTE, leave.arriveAt + shift), start: o.start, returning: false,
                        legs: legs.map { .init(id: $0.id, mode: $0.mode, from: $0.from, to: $0.to, line: $0.line,
                                               start: o.start + EpochMs($0.departMin) * MINUTE + shift, end: o.start + EpochMs($0.arriveMin) * MINUTE + shift) })
        if mark?.arrived != nil || now >= t.arriveAt {
            guard now < o.start else { return nil }
            t.phase = .arrived
        }
        return t
    }

    /// 帰り道。着いたあと・「まだ帰らない」のときは nil
    public static func transit(back trip: ReturnTrip, after o: EventOccurrence, home: String, mark: TripMark?, now: EpochMs) -> Transit? {
        guard mark?.arrived == nil, !(mark?.held == true && mark?.left == nil) else { return nil }
        let left = mark?.left ?? trip.at, arrive = left + EpochMs(max(1, trip.minutes)) * MINUTE
        guard left <= now, now < arrive else { return nil }
        return Transit(phase: .moving, key: returnKey(o.id), ref: .event(o.id), title: o.title, from: trip.from, to: home,
                       leftAt: left, arriveAt: arrive, start: arrive, returning: true, legs: [])
    }

    /// いまの移動を1つ選ぶ。行きの途中 → 着いて待っている → 帰り道
    public static func transit(among events: [EventOccurrence], marks: [String: TripMark], home: String, now: EpochMs) -> Transit? {
        let real = events.filter { !$0.event.allDay && !$0.isStruck && !$0.event.isArchived }.sorted { ($0.start, $0.id) < ($1.start, $1.id) }
        let out = real.compactMap { o -> Transit? in
            guard o.end > now, let leave = Departure.leave(for: o) else { return nil }
            return transit(to: o, leave: leave, legs: Departure.legs(for: o, leave: leave), mark: marks[o.id], now: now)
        }
        if let t = out.first(where: { $0.phase == .moving }) ?? out.first { return t }
        guard !real.contains(where: { $0.start <= now && $0.end > now }) else { return nil }
        return real.reversed().lazy.filter { $0.end <= now }.compactMap { o in
            Departure.returnTrip(after: o).flatMap { transit(back: $0, after: o, home: home, mark: marks[returnKey(o.id)], now: now) }
        }.first
    }

    /// 流れの一番手前に置く、移動中の1つ
    public static func tripStop(_ t: Transit) -> Stop {
        Stop(id: "trip:\(t.key)", kind: .travel, title: "\(t.to)へ", at: t.leftAt, end: t.arriveAt, place: t.to, state: .current, ref: t.ref)
    }

    /// 移動中なら、それを「いま」にして、いまだったものは次へ送る
    public static func routeWindow(_ stops: [Stop], phase: Phase, transit: Transit?, limit: Int = 4) -> RouteWindow {
        var w = routeWindow(stops, phase: phase, limit: limit)
        guard phase == .today, let t = transit, t.phase == .moving else { return w }
        if let old = w.current {
            w.stops.insert(old, at: 0)
            if w.stops.count > limit { w.stops.removeLast(); w.rest += 1 }
        }
        w.current = tripStop(t)
        return w
    }
}
