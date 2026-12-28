import Foundation

// 1日を1本につなぐ時間軸（10.6）：予定・タスク・移動・空きが、すき間なく続く。

extension DashboardBrief {
    public struct AxisSegment: Equatable, Sendable, Identifiable {
        public enum Kind: Equatable, Sendable {
            /// 予定・タスク・食事など
            case item(Stop)
            /// 移動。mode はいちばん長く乗るもの
            case travel(ref: Ref, to: String, mode: TravelLeg.Mode, returning: Bool)
            /// 空いている時間
            case gap
        }
        public var id: String
        public var kind: Kind
        public var start: EpochMs
        public var end: EpochMs
        /// 前のものが終わる前に始まる（同時に進む）
        public var overlaps: Bool
        public var minutes: Int { max(0, Int((end - start) / MINUTE)) }
        public var stop: Stop? { if case .item(let s) = kind { return s }; return nil }
        /// いまの位置（0〜1）。始まる前・終わったあとは nil
        public func share(at now: EpochMs) -> Double? {
            guard now >= start, now < end else { return nil }
            return Double(now - start) / Double(max(1, end - start))
        }
        public init(id: String, kind: Kind, start: EpochMs, end: EpochMs, overlaps: Bool = false) {
            self.id = id; self.kind = kind; self.start = start; self.end = end; self.overlaps = overlaps
        }
    }

    /// 移動1つ（時間軸に入れるもの）
    public struct AxisTrip: Equatable, Sendable {
        public var id: String
        public var ref: Ref
        public var start: EpochMs
        public var end: EpochMs
        public var to: String
        public var mode: TravelLeg.Mode
        public var returning: Bool
        public init(id: String, ref: Ref, start: EpochMs, end: EpochMs, to: String, mode: TravelLeg.Mode, returning: Bool = false) {
            self.id = id; self.ref = ref; self.start = start; self.end = end; self.to = to; self.mode = mode; self.returning = returning
        }
    }

    /// 停留所と移動を、時刻の順につなぐ。間は「空き」で埋める（5分未満のすき間は、そのまま続いているとみなす）
    public static func axis(_ stops: [Stop], trips: [AxisTrip], now: EpochMs? = nil) -> [AxisSegment] {
        var parts: [AxisSegment] = stops.filter { $0.kind != .departure && $0.kind != .travel }.map {
            AxisSegment(id: $0.id, kind: .item($0), start: $0.at, end: max($0.at, $0.end ?? $0.at))
        }
        parts += trips.map { AxisSegment(id: "trip:\($0.id)", kind: .travel(ref: $0.ref, to: $0.to, mode: $0.mode, returning: $0.returning), start: $0.start, end: $0.end) }
        func rank(_ s: AxisSegment) -> Int { if case .travel = s.kind { return 0 }; return 1 }
        parts.sort { ($0.start, rank($0), $0.end, $0.id) < ($1.start, rank($1), $1.end, $1.id) }
        var out: [AxisSegment] = [], reached: EpochMs?
        for var p in parts {
            if let r = reached {
                if p.start - r >= 5 * MINUTE { out.append(AxisSegment(id: "gap:\(r)", kind: .gap, start: r, end: p.start)) }
                p.overlaps = p.start < r
            }
            out.append(p)
            reached = max(reached ?? p.end, p.end)
        }
        // いまが、どこにも入っていない（最初の前・最後の後）ときも、線をいままで伸ばす
        if let now {
            if let first = out.first, now < first.start { out.insert(AxisSegment(id: "gap:head", kind: .gap, start: now, end: first.start), at: 0) }
            else if let r = reached, now > r + 5 * MINUTE { out.append(AxisSegment(id: "gap:tail", kind: .gap, start: r, end: now)) }
        }
        return out
    }

    /// その日の移動（行きと帰り）。marks は「出発した」などの印
    public static func axisTrips(_ events: [EventOccurrence], day d0: EpochMs, to d1: EpochMs, home: String, transit: Transit?) -> [AxisTrip] {
        var out: [AxisTrip] = []
        for o in events where !o.event.allDay && !o.isStruck && !o.event.isArchived {
            if let leave = Departure.leave(for: o), leave.at < o.start, leave.at >= d0, leave.at < d1 {
                let legs = Departure.legs(for: o, leave: leave)
                let main = legs.max { $0.arriveMin - $0.departMin < $1.arriveMin - $1.departMin }?.mode ?? (leave.minutes <= 20 ? .walk : .train)
                var trip = AxisTrip(id: o.id, ref: .event(o.id), start: leave.at, end: min(o.start, max(leave.at + MINUTE, leave.arriveAt)),
                                    to: nextOf(o).place ?? (leave.to.isEmpty ? o.title : leave.to), mode: main)
                // 実際に出た時刻
                if let t = transit, !t.returning, t.key == o.id { trip.start = t.leftAt; trip.end = max(t.leftAt + MINUTE, min(t.arriveAt, max(o.start, t.arriveAt))) }
                out.append(trip)
            }
            if let back = Departure.returnTrip(after: o), back.at >= d0, back.at < d1 {
                var trip = AxisTrip(id: returnKey(o.id), ref: .event(o.id), start: back.at, end: back.arriveAt, to: home, mode: back.minutes <= 20 ? .walk : .train, returning: true)
                if let t = transit, t.returning, t.key == returnKey(o.id) { trip.start = t.leftAt; trip.end = t.arriveAt }
                out.append(trip)
            }
        }
        return out
    }
}
