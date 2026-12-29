import Foundation

/// 詳細スケジュールの中の「経路」の1区間（歩く・乗る）。
/// 時刻は持たず、所要と待ちの分だけを持つ（項目を動かしても、区間の並びがずれないように）
public struct RouteLeg: Identifiable, Equatable, Hashable, Sendable {
    public typealias Mode = TravelLeg.Mode
    public var id: String
    public var mode: Mode
    public var from: String
    public var to: String
    /// 路線・系統（例：市バス46系統・地下鉄烏丸線）
    public var line: String?
    /// 行き先（例：竹田行き → 「竹田」）
    public var headsign: String?
    /// のりば・番線
    public var platform: String?
    /// 降りるまでの駅・停留所の数
    public var stops: Int?
    /// 路線の色（#RRGGBB。無ければ路線の名前から決める）
    public var color: String?
    /// 乗る前に待つ分
    public var wait: Int
    public var minutes: Int

    public init(id: String, mode: Mode, from: String = "", to: String = "", line: String? = nil, headsign: String? = nil, platform: String? = nil,
                stops: Int? = nil, color: String? = nil, wait: Int = 0, minutes: Int) {
        self.id = id; self.mode = mode; self.from = from; self.to = to; self.line = line; self.headsign = headsign; self.platform = platform
        self.stops = stops; self.color = color; self.wait = max(0, wait); self.minutes = max(1, minutes)
    }

    /// 所要の分が読めないものは nil。乗り物の書き方のゆれ（バス・市バス・subway など）はそろえる
    public init?(json: JSONValue, index: Int = 0) {
        guard json.objectValue != nil else { return nil }
        func text(_ keys: String...) -> String? {
            for k in keys {
                if let s = json[k]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty { return s }
            }
            return nil
        }
        func number(_ key: String) -> Int? { json[key]?.doubleValue.flatMap { $0.isFinite && abs($0) < 100_000 ? Int($0.rounded()) : nil } }
        let span = number("departMin").flatMap { d in number("arriveMin").map { $0 - d } }
        guard let minutes = number("minutes") ?? span, (1...1440).contains(minutes) else { return nil }
        let line = text("line")
        guard let mode = Self.mode(text("mode"), line: line) else { return nil }
        self.init(id: text("id") ?? "leg\(index + 1)", mode: mode, from: text("from") ?? "", to: text("to") ?? "", line: line,
                  headsign: text("headsign"), platform: text("platform"), stops: number("stops").flatMap { $0 > 0 ? $0 : nil },
                  color: text("color").flatMap { $0.range(of: "^#[0-9A-Fa-f]{6}$", options: .regularExpression) != nil ? $0 : nil },
                  wait: min(1440, max(0, number("wait") ?? 0)), minutes: minutes)
    }

    public var json: JSONValue {
        var o: [String: JSONValue] = ["id": .string(id), "mode": .string(mode.rawValue), "from": .string(from), "to": .string(to), "minutes": .number(Double(minutes))]
        if let line, !line.isEmpty { o["line"] = .string(line) }
        if let headsign, !headsign.isEmpty { o["headsign"] = .string(headsign) }
        if let platform, !platform.isEmpty { o["platform"] = .string(platform) }
        if let stops { o["stops"] = .number(Double(stops)) }
        if let color { o["color"] = .string(color) }
        if wait > 0 { o["wait"] = .number(Double(wait)) }
        return .object(o)
    }

    /// 乗り物の名前から種類を決める（書いてなければ路線の名前から）
    static func mode(_ raw: String?, line: String?) -> Mode? {
        func guess(_ s: String) -> Mode? {
            let t = s.lowercased()
            if let m = Mode(rawValue: t) { return m }
            if ["徒歩", "歩き", "walk"].contains(where: t.contains) { return .walk }
            if ["バス", "bus", "系統"].contains(where: t.contains) { return .bus }
            if ["地下鉄", "メトロ", "subway", "metro", "烏丸線"].contains(where: t.contains) { return .subway }
            if ["飛行機", "航空", "plane", "flight", "ana", "jal"].contains(where: t.contains) { return .plane }
            if ["フェリー", "船", "ferry", "ship"].contains(where: t.contains) { return .ship }
            if ["自転車", "bike", "bicycle", "cycling"].contains(where: t.contains) { return .bike }
            if ["電車", "新幹線", "鉄道", "train", "rail", "tram", "jr", "阪急", "京阪", "近鉄", "阪神", "南海", "嵐電", "叡", "線"].contains(where: t.contains) { return .train }
            if ["タクシー", "車", "car", "taxi", "driv"].contains(where: t.contains) { return .car }
            return nil
        }
        // 「電車」と書いてあっても、路線が地下鉄なら地下鉄
        if let m = raw.flatMap(guess) { return m == .train && line.flatMap(guess) == .subway ? .subway : m }
        return line.flatMap(guess)
    }

    // MARK: 見せ方

    /// 札に出す短い名前（バスは系統の番号、鉄道は路線名。無ければ乗り物の名前）
    public var badge: String {
        guard mode.isRide, let line, !line.isEmpty else { return mode.label }
        if mode == .bus, let r = line.range(of: "[^\\s\\d]?\\d+(?=\\s*(号系統|系統|番|号|$))", options: .regularExpression) {
            // 「市バス46」の「ス」のような、名前の一部は付けない（特37・快速205の「速」は落とす）
            let hit = String(line[r])
            if let f = hit.first, !f.isNumber, !"特急快臨深夜東西南北".contains(f) { return String(hit.dropFirst()) }
            return hit
        }
        for head in ["京都市営地下鉄", "京都市地下鉄", "市営地下鉄", "地下鉄", "大阪メトロ", "Osaka Metro", "東京メトロ"] where line.hasPrefix(head) {
            let rest = line.dropFirst(head.count).trimmingCharacters(in: CharacterSet(charactersIn: " 　・"))
            if !rest.isEmpty { return rest }
        }
        return line
    }

    /// 札のとなりに出す名前（札の番号だけでは分からないとき。例：市バス）
    public var operatorName: String? {
        guard mode == .bus, let line, badge != line else { return nil }
        let head = line.components(separatedBy: badge).first?.trimmingCharacters(in: CharacterSet(charactersIn: " 　・")) ?? ""
        return head.isEmpty ? nil : head
    }

    /// 線と札の色（#RRGGBB）。歩きは灰色
    public var tint: String {
        if let color { return color }
        switch mode {
        case .walk: return "#8E8E93"
        case .bike: return "#2FA36B"
        case .car: return "#5B6B7F"
        case .plane: return "#2F6FDE"
        case .ship: return "#1D7FA6"
        case .bus, .train, .subway:
            let name = line ?? ""
            let known: [(String, String)] = [
                ("東京メトロ東西線", "#0E9BC9"), ("烏丸線", "#0B8F47"), ("東西線", "#E0601F"),
                ("御堂筋", "#D9202A"), ("谷町", "#6A3FA0"), ("四つ橋", "#0B72B5"), ("千日前", "#D9468A"), ("堺筋", "#8A5026"),
                ("新幹線", "#1C54A8"), ("阪急", "#7A2C3B"), ("京阪", "#1D7B50"), ("近鉄", "#C22A3A"), ("阪神", "#D98A00"), ("南海", "#1D6A8C"),
                ("嵐電", "#7A5198"), ("京福", "#7A5198"), ("叡", "#B4552D"), ("嵯峨野線", "#7D5BA6"), ("奈良線", "#A9813B"), ("JR", "#0A6EBD"),
                ("京都バス", "#A5452F"), ("市バス", "#0F7C9B"),
            ]
            if let hit = known.first(where: { name.contains($0.0) }) { return hit.1 }
            return mode == .bus ? "#0F7C9B" : mode == .subway ? "#0A6EBD" : "#3A5FCD"
        }
    }

    /// 降りるまでの途中の駅（路線の駅の並びが分かっているときだけ。乗る駅・降りる駅は含めない）
    public var between: [String] {
        guard mode.isRide, let stations = KyotoSubway.stations(of: line), let a = KyotoSubway.index(from, in: stations), let b = KyotoSubway.index(to, in: stations), a != b else { return [] }
        return a < b ? Array(stations[(a + 1)..<b]) : Array(stations[(b + 1)..<a].reversed())
    }
}

/// 京都の地下鉄の駅の並び（途中の駅と、駅の数に使う）
public enum KyotoSubway {
    public static let karasuma = ["国際会館", "松ヶ崎", "北山", "北大路", "鞍馬口", "今出川", "丸太町", "烏丸御池", "四条", "五条", "京都", "九条", "十条", "くいな橋", "竹田"]
    public static let tozai = ["六地蔵", "石田", "醍醐", "小野", "椥辻", "東野", "山科", "御陵", "蹴上", "東山", "三条京阪", "京都市役所前", "烏丸御池", "二条城前", "二条", "西大路御池", "太秦天神川"]

    public static func stations(of line: String?) -> [String]? {
        guard let line, !line.contains("東京"), !line.contains("仙台"), !line.contains("JR") else { return nil }
        return line.contains("烏丸線") ? karasuma : line.contains("東西線") ? tozai : nil
    }

    static func index(_ name: String, in stations: [String]) -> Int? {
        let n = name.trimmingCharacters(in: .whitespaces)
        return stations.firstIndex(of: n) ?? (n.hasSuffix("駅") ? stations.firstIndex(of: String(n.dropLast())) : nil)
    }
}

/// 経路（区間の並び）
public struct SubRoute: Equatable, Hashable, Sendable {
    public var legs: [RouteLeg]
    /// 運賃（円）
    public var fare: Int?

    public init(legs: [RouteLeg], fare: Int? = nil) { self.legs = legs; self.fare = fare }

    /// { legs: [...], fare } か、区間の配列だけでも読む。読めない区間があれば nil（一部だけ欠けた経路を見せない）
    public init?(json: JSONValue?) {
        guard let json, let raw = json.arrayValue ?? json["legs"]?.arrayValue, !raw.isEmpty, raw.count <= 30 else { return nil }
        let legs = raw.enumerated().compactMap { RouteLeg(json: $0.element, index: $0.offset) }
        guard legs.count == raw.count else { return nil }
        self.legs = legs
        fare = json["fare"]?.doubleValue.flatMap { $0 > 0 && $0 < 1_000_000 ? Int($0.rounded()) : nil }
    }

    public var json: JSONValue {
        var o: [String: JSONValue] = ["legs": .array(legs.map(\.json))]
        if let fare { o["fare"] = .number(Double(fare)) }
        return .object(o)
    }

    // MARK: 計算

    public var minutes: Int { legs.reduce(0) { $0 + $1.wait + $1.minutes } }
    public var from: String { legs.first?.from ?? "" }
    public var to: String { legs.last?.to ?? "" }
    public var walkMinutes: Int { legs.filter { $0.mode == .walk }.reduce(0) { $0 + $1.minutes } }
    /// 乗り換えの回数
    public var transfers: Int { max(0, legs.filter(\.mode.isRide).count - 1) }

    /// 何も入れなかったときの名前
    public var title: String { to.isEmpty ? "移動" : "\(to)へ" }

    /// 文字だけの要約（徒歩5分 → 46 18分 → 烏丸線 6分）
    public var summary: String { legs.map { "\($0.badge) \($0.minutes)分" }.joined(separator: " → ") }

    /// 区間ごとの出発と到着（start は経路の始まり。分）
    public func times(start: Int = 0) -> [(depart: Int, arrive: Int)] {
        var t = start
        return legs.map { l in
            let d = t + l.wait
            t = d + l.minutes
            return (d, t)
        }
    }

    public enum Position: Equatable, Sendable { case before, waiting(Int), moving(Int), arrived }

    /// 経路の始まりから minute 分のときの居場所
    public func position(minute: Int) -> Position {
        guard minute >= 0 else { return .before }
        for (i, t) in times().enumerated() {
            if minute < t.depart { return .waiting(i) }
            if minute < t.arrive { return .moving(i) }
        }
        return .arrived
    }

    /// 今すること（「北大路で烏丸線に乗る」「四条で降りる」など）。着いたあとは nil
    public func guide(minute: Int) -> (text: String, leg: RouteLeg, at: Int)? {
        let t = times()
        func board(_ i: Int) -> (String, RouteLeg, Int) {
            let l = legs[i]
            return ((l.from.isEmpty ? "" : "\(l.from)で") + (l.mode.isRide ? "\(l.badge)に乗る" : "\(l.mode.label)で出発"), l, t[i].depart)
        }
        switch position(minute: minute) {
        case .arrived: return nil
        case .before: return legs.isEmpty ? nil : board(0)
        case .waiting(let i): return board(i)
        case .moving(let i):
            let l = legs[i]
            if l.mode.isRide, t[i].arrive - minute > 3 {
                let destination = l.to.isEmpty ? "乗車中" : "\(l.to)へ"
                return ("\(l.badge)・\(destination)", l, t[i].arrive)
            }
            if l.mode.isRide { return ((l.to.isEmpty ? "" : "\(l.to)で") + "降りる", l, t[i].arrive) }
            if i + 1 < legs.count, legs[i + 1].mode.isRide { return board(i + 1) }
            return (l.to.isEmpty ? "\(l.mode.label)で移動中" : "\(l.to)まで\(l.mode.label)", l, t[i].arrive)
        }
    }

    /// 帰り道：区間を逆に並べ、乗る所と降りる所を入れ替える（行き先・のりばは変わるので消す）
    public func reversed() -> SubRoute {
        SubRoute(legs: legs.reversed().map { l in
            var x = l
            x.from = l.to; x.to = l.from; x.headsign = nil; x.platform = nil
            return x
        }, fare: fare)
    }

    /// 乗り場・降り場のつながり、駅の数、行き先の書き方をそろえる（手で入れても AI が入れても同じ見た目になるように）
    public func tidied() -> SubRoute {
        var xs: [RouteLeg] = []
        for var l in legs {
            func clean(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines) }
            l.from = clean(l.from); l.to = clean(l.to)
            l.line = l.line.map(clean).flatMap { $0.isEmpty ? nil : $0 }
            l.platform = l.platform.map(clean).flatMap { $0.isEmpty ? nil : $0 }
            l.headsign = l.headsign.map(clean).map { h in ["行き", "ゆき", "方面", "行"].first(where: h.hasSuffix).map { String(h.dropLast($0.count)) } ?? h }.flatMap { $0.isEmpty ? nil : $0 }
            if !l.mode.isRide { l.line = nil; l.headsign = nil; l.platform = nil; l.stops = nil; l.color = nil }
            // 続いた歩きは1つに
            if l.mode == .walk, let last = xs.last, last.mode == .walk, last.to.isEmpty || l.from.isEmpty || last.to == l.from {
                xs[xs.count - 1].minutes += l.wait + l.minutes
                xs[xs.count - 1].to = l.to
                continue
            }
            xs.append(l)
        }
        for i in xs.indices {
            if xs[i].from.isEmpty, i > 0 { xs[i].from = xs[i - 1].to }
            if xs[i].to.isEmpty, i + 1 < xs.count { xs[i].to = xs[i + 1].from }
            let n = xs[i].between.count
            if n > 0 || (KyotoSubway.stations(of: xs[i].line).map { s in KyotoSubway.index(xs[i].from, in: s) != nil && KyotoSubway.index(xs[i].to, in: s) != nil && xs[i].from != xs[i].to } ?? false) { xs[i].stops = n + 1 }
        }
        // 同じ印があると画面で取り違えるので、かぶったものだけ付け直す
        var seen = Set<String>()
        for i in xs.indices where !seen.insert(xs[i].id).inserted {
            var n = i + 1
            while !seen.insert("leg\(n)").inserted { n += 1 }
            xs[i].id = "leg\(n)"
        }
        return SubRoute(legs: xs, fare: fare)
    }
}

public extension SubRoute {
    /// 予定に行くまでの段取りも、同じ見た目で出す
    init(travel: [TravelLeg]) {
        var last: Int?
        legs = travel.map { l in
            defer { last = l.arriveMin }
            return RouteLeg(id: l.id, mode: l.mode, from: l.from, to: l.to, line: l.line, wait: max(0, l.departMin - (last ?? l.departMin)), minutes: max(1, l.minutes))
        }
        fare = nil
    }
}

public extension SubItem {
    /// 経路を入れる：長さは経路の分に、名前は空なら行き先に合わせる。予定の終わり（total）より後にははみ出させない
    func routed(_ route: SubRoute, startMin: Int? = nil, total: Int? = nil) -> SubItem {
        var x = self
        let r = route.tidied()
        x.lane = .event
        x.route = r
        x.startMin = max(0, startMin ?? self.startMin)
        if let total { x.startMin = min(x.startMin, max(0, total - 1)) }
        x.endMin = x.startMin + max(1, r.minutes)
        if let total { x.endMin = max(x.startMin + 1, min(total, x.endMin)) }
        if x.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { x.title = r.title }
        return x
    }

    /// 予定の終わりをはみ出す経路の分（0 ならちょうど収まる）
    func overflow(total: Int) -> Int { max(0, startMin + (route?.minutes ?? minutes) - total) }
}

public extension SubSchedule {
    /// AI から届いた並びを、手で入れたときと同じ形に整える。
    /// 印（id）が無ければ付け、経路は長さ・名前・つながりをそろえる。直しようのないものは、そのまま返して確認で断る
    static func tidied(_ raw: JSONValue) -> JSONValue {
        guard let list = raw.arrayValue else { return raw }
        // 印は何度整えても同じになるようにする（確認の画面と、反映したあとで変わらないように）
        var used = Set(list.compactMap { $0["id"]?.stringValue })
        return .array(list.enumerated().map { index, v in
            guard var o = v.objectValue else { return v }
            if (o["id"]?.stringValue ?? "").isEmpty {
                var n = index + 1
                while !used.insert("item\(n)").inserted { n += 1 }
                o["id"] = .string("item\(n)")
            }
            guard let given = o["route"], !given.isNull else { o["route"] = nil; return .object(o) }
            guard let route = SubRoute(json: given), let start = o["startMin"]?.intValue, (0...100_000).contains(start) else { return .object(o) }
            if o["endMin"]?.intValue.map({ $0 > start }) != true { o["endMin"] = .number(Double(start) + Double(max(1, route.minutes))) }
            guard let item = SubItem(json: .object(o)) else { return .object(o) }
            return item.routed(route).json
        })
    }

    /// 経路が付いているのに読めないものがあるか（AI に理由を返す）
    static func brokenRoute(_ raw: JSONValue) -> Bool {
        (raw.arrayValue ?? []).contains { v in v["route"].map { !$0.isNull && SubRoute(json: $0) == nil } ?? false }
    }
}
