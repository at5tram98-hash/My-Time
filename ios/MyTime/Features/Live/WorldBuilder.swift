import SwiftUI
import MyTimeCore

// 今日の中身（DayBoard）を、立体の世界の並びに直す

extension Diorama.Kind {
    init(_ s: DashboardBrief.Stop) {
        var isEvent = false; if case .event = s.ref { isEvent = true }
        switch s.kind {
        case .morning: self = .scene(.morning)
        case .night: self = .scene(.sleep)
        case .meal: self = .scene(.meal)
        default: self = .scene(RunStyle.scene(s.spec, title: s.title, isEvent: isEvent))
        }
    }
}

struct WorldPlan {
    var map = WorldMap()
    /// 台や移動を押したときの行き先
    var refs: [String: DashboardBrief.Ref] = [:]
    var travels: Set<String> = []
    /// 並んでいる順（いまの次から）
    var order: [String] = []
    /// 道の位置（時間軸の一覧と合わせる）
    var places: [String: Double] = [:]
}

extension AppModel {
    /// limit は「いま」のあとに置く台の数。nil は1日ぶん（始まりから）
    func worldPlan(_ board: DayBoard, now: EpochMs, limit: Int?, heroPlate: Bool) -> WorldPlan {
        let day = board.brief.day, today = board.brief.phase == .today
        let trips = DashboardBrief.axisTrips(board.events, day: day, to: time.addDays(day, 1), home: "家", transit: board.transit)
        var segs = DashboardBrief.axis(board.brief.stops, trips: trips, now: today ? now : nil)
        let moving = board.moving
        // いま、として人を置くもの
        let current: DashboardBrief.AxisSegment? = !today ? nil : moving != nil
            ? segs.first { if case .travel = $0.kind { return $0.share(at: now) != nil }; return false }
            : segs.first { $0.stop != nil && $0.stop?.id == board.route.current?.id } ?? segs.first { $0.share(at: now) != nil && $0.kind == .gap }
        if limit != nil, today {
            segs = segs.filter { $0.id == current?.id || $0.start > now || ($0.stop?.state == .current && $0.end > now) }
            if let c = current, let i = segs.firstIndex(where: { $0.id == c.id }) { segs.remove(at: i); segs.insert(c, at: 0) }
        }
        var out = WorldPlan(), at = 0.0, reached: EpochMs = segs.first?.start ?? now, count = 0, times: [(EpochMs, Double)] = []
        let small = 0.64, reach = Diorama.radius * small

        func span(_ id: String, _ kind: WorldMap.Span.Kind, _ length: Double, plate: WorldMap.Plate? = nil, faded: Bool = false) {
            out.map.spans.append(.init(id: id, kind: kind, from: at, to: at + length, plate: plate, faded: faded)); at += length
        }
        func far(_ minutes: Int, _ base: Double, _ per: Double, _ most: Double) -> Double { min(most, base + Double(minutes) * per) }
        func tint(_ s: DashboardBrief.Stop) -> UIColor {
            let c = UIColor(board.looks[s.id]?.tint ?? .blue).resolvedColor(with: UITraitCollection(userInterfaceStyle: .light))
            var h: CGFloat = 0, sat: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            // 灰色の種類（休憩など）は、台が沈んで見えるので少し色を足す
            return c.getHue(&h, saturation: &sat, brightness: &b, alpha: &a) && sat < 0.12 ? Toy.teal : c
        }
        func plate(_ s: DashboardBrief.Stop, small: Bool = false) -> WorldMap.Plate {
            .init(time: stopStart(s, on: day), title: s.title, symbol: board.looks[s.id]?.symbol ?? "circle.fill", tint: tint(s), small: small)
        }
        func leftover(_ g: DashboardBrief.AxisSegment) -> Int { max(0, Int((g.end - max(now, g.start)) / MINUTE)) }

        if today, current == nil {
            // 1日の終わりなど、どこにも入っていないとき
            out.map.stations.append(.init(id: "now", kind: .home, tint: UIColor(Color.blue), s: 0, scale: 1, live: true)); out.places["now"] = 0
            times.append((now, 0)); at = 0
        }
        for g in segs {
            let live = g.id == current?.id, past = today && g.end <= now && !live
            if let limit, count >= limit, !live { break }
            switch g.kind {
            case .gap:
                if live {
                    if limit == nil { at += Diorama.radius }
                    out.map.stations.append(.init(id: g.id, kind: .home, tint: UIColor(Color.blue), s: at, scale: 1, live: true)); out.places[g.id] = at
                    times.append((now, at)); span(g.id, .gap, Diorama.radius + far(leftover(g), 1.3, 0.012, 2.6))
                } else { times.append((g.start, at)); out.places[g.id] = at; span(g.id, .gap, far(g.minutes, 0.8, 0.012, 2.4), faded: past) }
            case .travel(let ref, let to, let mode, let returning):
                out.refs[g.id] = ref; out.travels.insert(g.id)
                if live, let m = moving {
                    let mode = m.mode(at: now)
                    if limit == nil { at += Diorama.radius }
                    out.map.stations.append(.init(id: g.id, kind: .ride(mode), tint: UIColor(Color.blue), s: at, scale: 1, live: true,
                                                  plate: heroPlate ? .init(time: "\(returning ? "帰り道" : "移動中")", title: "\(to)へ", symbol: mode.symbol, tint: UIColor(Color.blue)) : nil))
                    out.places[g.id] = at; times.append((now, at)); span(g.id, .travel(mode), Diorama.radius + far(m.minutesLeft(at: now), 1.2, 0.05, 3.4))
                } else {
                    times.append((g.start, at)); out.places[g.id] = at + 1.2; out.order.append(g.id)
                    span(g.id, .travel(mode), far(g.minutes, 2.4, 0.02, 3.8), plate: .init(time: "", title: "\(mode.label) \(durationLabel(g.minutes))", symbol: mode.symbol, tint: UIColor(Color.blue), small: true), faded: past)
                }
            case .item(let s):
                out.refs[s.id] = s.ref
                let over = past || s.state == .done || s.state == .passed
                if live {
                    if limit == nil { at += Diorama.radius }
                    out.map.stations.append(.init(id: s.id, kind: Diorama.Kind(s), tint: tint(s), s: at, scale: 1, live: true, plate: heroPlate ? plate(s) : nil))
                    out.places[s.id] = at; times.append((now, at)); span(s.id, .item(tint(s)), Diorama.radius + far(leftover(g), 0.25, 0.014, 2.2))
                } else if (g.start < reached && g.end <= reached) || (g.minutes <= 5 && !out.map.stations.isEmpty) {
                    // 同時にするもの・一瞬のものは、道の脇に小さく
                    let where_ = Self.place(g.start, times) ?? at, crowd = Double(out.map.stations.filter { $0.pin && abs($0.s - where_) < 1.2 }.count)
                    out.map.stations.append(.init(id: s.id, kind: Diorama.Kind(s), tint: tint(s), s: where_ + 0.5 + crowd * 1.3, scale: 1, pin: true, plate: plate(s, small: true), faded: over))
                    out.places[s.id] = where_ + 0.5; out.order.append(s.id)
                    reached = max(reached, g.end); continue
                } else {
                    times.append((g.start, at)); out.order.append(s.id)
                    out.map.stations.append(.init(id: s.id, kind: Diorama.Kind(s), tint: tint(s), s: at + reach, scale: small, plate: plate(s), faded: over))
                    out.places[s.id] = at + reach; span(s.id, .item(tint(s)), reach * 2 + far(g.minutes, 0.2, 0.008, 1.2), faded: over); count += 1
                }
            }
            reached = max(reached, g.end); times.append((g.end, at))
        }
        // この先
        let ends = out.places.count, rest = limit == nil ? 0 : max(0, segs.filter { $0.stop != nil && $0.id != current?.id }.count - out.order.filter { !out.travels.contains($0) }.count)
        if limit != nil || ends == 0 {
            let free = board.brief.freeMinutes
            let text = rest > 0 ? "ほか\(rest)件" : board.brief.phase == .past ? "ここまで" : ends <= 1 ? (free > 0 ? "\(durationLabel(free))あいています" : today ? "今日はここまで" : "予定はありません") : "ここまで"
            span("end", .gap, rest > 0 ? 7 : 3.2, plate: nil)
            out.map.spans[out.map.spans.count - 1].plate = .init(time: "", title: text, symbol: rest > 0 ? "ellipsis" : "flag.fill", tint: Toy.steel, small: true)
        }
        out.map.end = at
        // 1時間ごとの目盛り（1日の流れの画面だけ。ホームは札の時刻で足りる）
        if limit == nil, let first = times.first, let last = times.last {
            var h = (first.0 / HOUR + 1) * HOUR
            let begin = time.startOfDay(first.0)
            h = begin + ((first.0 - begin) / HOUR + 1) * HOUR
            while h <= last.0 {
                if let s = Self.place(h, times), out.map.marks.last.map({ s - $0.s > 1.1 }) ?? true, !out.map.stations.contains(where: { !$0.pin && abs($0.s - s) < Diorama.radius * $0.scale * 0.98 }), !out.map.stations.contains(where: { $0.pin && abs($0.s - s) < 0.9 }), !out.map.spans.contains(where: { $0.plate != nil && abs(($0.from + $0.to) / 2 - s) < 1.25 }) {
                    out.map.marks.append(.init(s: s, text: hm(h)))
                }
                h += HOUR
            }
        }
        return out
    }

    /// 時刻を道の位置に
    private static func place(_ t: EpochMs, _ list: [(EpochMs, Double)]) -> Double? {
        guard let first = list.first, t >= first.0 else { return nil }
        for (a, b) in zip(list, list.dropFirst()) where t <= b.0 { return b.0 == a.0 ? b.1 : a.1 + (b.1 - a.1) * Double(t - a.0) / Double(b.0 - a.0) }
        return nil
    }
}
