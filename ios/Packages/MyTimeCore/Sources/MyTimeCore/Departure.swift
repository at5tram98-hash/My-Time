import Foundation

// MARK: - 出発（◆）の決め方
//
// カレンダーの ◆・通知・ロック画面・音声・朝の自動配置・計画は、すべてここの答えだけを使う（ほかの場所で時刻を計算しない）。
//
// どこにいるか：同じ日の予定を順に追い、直前にいた場所から出る。4時間以上空いたら家に帰ったとみなす。
//   ・オンラインの授業や会議は、いる場所を変えない（学校にいれば学校のまま、家なら家のまま）。
//   ・場所の無い予定は、いる場所を変えない。
// 出発しないとき：終日・中止・移動時間 0・家やオンライン・場所が無い・もうそこにいる（続く授業、同じ場所、同じ勤務先）・
//   直前に「移動」の予定が入っている（移動を二重に数えない）。
// 何分かかるか（上が優先）：
//   1. 授業の日の出発時刻（日ごと → 曜日ごと）
//   2. 予定に手で入れた移動時間・移動の段取り
//   3. 直前の場所からの道の時間（手で入れた値・マップで調べた値）
//   4. 授業の移動時間・勤務先への移動時間（自宅からの値）
//   5. いつもの移動時間
//   予定に入っている値が「自宅からの値」の写しのときは、ほかの場所から向かう回では 3 を先に使う。
// 間に合わないとき：前の予定が終わる前には出発しない。終わりにすぐ出て、何分遅れるかを持つ。

/// 出発の時刻（予定ごと）
public struct DepartureLeave: Equatable, Sendable {
    /// 移動時間の出どころ
    public enum Source: Equatable, Sendable { case manual, event, plan, route, shared, standard }
    /// 出発する時刻
    public var at: EpochMs
    /// 移動にかかる分（間に合わないときも、かかる分のまま）
    public var minutes: Int
    /// 手で決めた出発時刻か（授業の日ごと・曜日ごと）
    public var manual: Bool
    /// どこから出るか（既定は自宅）
    public var from: String
    /// どこへ行くか
    public var to: String = ""
    public var source: Source = .event
    /// 家ではなく、前の予定の場所から向かうときの前の予定（回の ID・題名・終わり）
    public var previousId: String?
    public var previousTitle: String?
    public var previousEnd: EpochMs?
    /// すぐ出ても遅れる分（0 なら間に合う）
    public var late: Int = 0
    /// 別の場所からの時間が分からず、自宅からの時間などで代えている
    public var estimated: Bool = false
    /// 着いてから始まるまでの余裕（分かっているときだけ）
    public var buffer: Int = 0
    /// 途中で切り上げることになる予定（場所の無い予定・重なっている予定）
    public var interrupts: String?
    /// 道の時間を覚えるときの名前（出発地・行き先）
    public var routeFrom: String = ""
    public var routeTo: String = ""

    /// 家から出るのではなく、前の予定から向かうか
    public var chained: Bool { previousId != nil }
    /// 着く時刻
    public var arriveAt: EpochMs { at + EpochMs(max(0, minutes - buffer)) * MINUTE }
    /// 前の予定が終わってから出るまでの分
    public var wait: Int { previousEnd.map { Int(max(0, at - $0) / MINUTE) } ?? 0 }
    /// 開始の何分前に出るか（時刻の位置を決めるときに使う。間に合わないときは minutes より短い）
    public func lead(to start: EpochMs) -> Int { Int(max(0, start - at) / MINUTE) }
}

/// 出発しない理由
public enum DepartureReason: Equatable, Sendable {
    case allDay, cancelled, zero, home, online, noPlace, samePlace, unknownTime
    /// もうそこにいる（前の予定の題名）
    case stays(String)
    /// 直前に移動の予定がある（その題名）
    case covered(String)
}

public enum DepartureDecision: Equatable, Sendable {
    case none(DepartureReason)
    case leave(DepartureLeave)
    public var leave: DepartureLeave? { if case .leave(let l) = self { return l }; return nil }
    public var reason: DepartureReason? { if case .none(let r) = self { return r }; return nil }
}

/// 帰り（その日の最後の外の予定のあと）
public struct ReturnTrip: Equatable, Sendable {
    public var from: String
    public var at: EpochMs
    public var minutes: Int
    public var arriveAt: EpochMs { at + EpochMs(minutes) * MINUTE }
}

/// 出発の決まりの設定（アプリが「設定」から入れる）
public struct DepartureSettings: Equatable, Sendable {
    /// 移動時間が空の授業・場所のある予定に使う既定の移動時間（分）。nil なら既定では付けない
    public var defaultTravelMinutes: Int?
    /// 続けてそこにいるとみなす間隔（これ未満なら家に帰っていない）
    public var classGapHours: Int
    /// 授業の日の出発時刻（曜日ごと。0=日曜 … 6=土曜 → その日の 0:00 からの分）
    public var classWeekday: [Int: Int]
    /// 授業の日の出発時刻（日ごと。その日の 0:00 → 分）。曜日ごとより優先
    public var classDay: [EpochMs: Int]
    /// 既定の出発場所
    public var home: String
    /// 授業の移動時間（どれか1つの授業で入れた値を、すべての授業に引き継ぐ）。nil なら既定の移動時間
    public var classTravelMinutes: Int?
    /// 授業の場所が空のときに使う学校（例：京都産業大学）
    public var classPlace: String
    /// バイト先ごとの移動時間（勤務先 ID → 分）。そのバイト先のシフトすべてに引き継ぐ
    public var employerTravel: [String: Int]
    /// バイト先ごとの、着いてからの余裕（分。移動時間に含まれている分）
    public var employerBuffer: [String: Int]
    /// バイト先の名前（場所の無いシフトの行き先に出す）
    public var employerPlaces: [String: String]
    /// 場所から場所への移動時間（routeKey → 分）。逆向きも同じ時間とみなす
    public var routes: [String: Int]

    public init(defaultTravelMinutes: Int? = nil, classGapHours: Int = 4, classWeekday: [Int: Int] = [:],
                classDay: [EpochMs: Int] = [:], home: String = "自宅", classTravelMinutes: Int? = nil,
                classPlace: String = "京都産業大学", employerTravel: [String: Int] = [:],
                employerBuffer: [String: Int] = [:], employerPlaces: [String: String] = [:], routes: [String: Int] = [:]) {
        self.defaultTravelMinutes = defaultTravelMinutes; self.classGapHours = classGapHours
        self.classWeekday = classWeekday; self.classDay = classDay; self.home = home
        self.classTravelMinutes = classTravelMinutes; self.classPlace = classPlace; self.employerTravel = employerTravel
        self.employerBuffer = employerBuffer; self.employerPlaces = employerPlaces; self.routes = routes
    }

    /// 予定の行き先（授業で場所が空なら学校）
    public func destination(of e: MTEvent) -> String {
        let p = (e.placeName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        // オンラインの授業（会議のリンクだけで場所が無い）は学校へ行かない
        if p.isEmpty && Departure.isClass(e) && !Departure.hasMeetingLink(e) { return classPlace }
        return p
    }

    /// 道の時間の鍵
    public static func routeKey(from: String, to: String) -> String { "\(Departure.normalized(from))→\(Departure.normalized(to))" }
    /// 道の時間（逆向きしか無ければそれを使う）
    public func route(from: String, to: String) -> Int? {
        (routes[Self.routeKey(from: from, to: to)] ?? routes[Self.routeKey(from: to, to: from)]).flatMap { (1...1_440).contains($0) ? $0 : nil }
    }
}

public enum Departure {
    private static let lock = NSLock()
    private static var _settings = DepartureSettings()
    private static var _time = DomainTime.current
    private static var _provider: ((EpochMs) -> [EventOccurrence]?)?
    private static var cache: [EpochMs: [DayStop]] = [:]

    /// 決まりの設定（変えると覚えていた日の並びを捨てる）
    public static var settings: DepartureSettings {
        get { lock.lock(); defer { lock.unlock() }; return _settings }
        set { lock.lock(); _settings = newValue; cache = [:]; lock.unlock() }
    }

    /// アプリが入れる：その日（0:00）の予定の一覧。1日の並びを見るのに使う（前の日から続く予定・中止した回も含める）
    public static func setDayProvider(time: DomainTime, _ provider: ((EpochMs) -> [EventOccurrence]?)?) {
        lock.lock(); _time = time; _provider = provider; cache = [:]; lock.unlock()
    }

    /// 予定を読み直したら呼ぶ
    public static func invalidate() { lock.lock(); cache = [:]; lock.unlock() }

    /// その日の並び。一覧をもらえないとき（画面の外の処理など）は、その予定だけで決める（覚えない）
    private static func context(_ o: EventOccurrence) -> (stops: [DayStop], settings: DepartureSettings, time: DomainTime) {
        lock.lock()
        let time = _time, settings = _settings, provider = _provider
        let day = time.startOfDay(o.start)
        let known = cache[day]
        lock.unlock()
        if let known { return (known, settings, time) }
        guard let list = provider?(day) else { return ([], settings, time) }
        let made = stops(list, settings: settings)
        lock.lock(); cache[day] = made; lock.unlock()
        return (made, settings, time)
    }

    // MARK: 答え

    /// この回の出発（その日の予定を見て決める）。出発しないときは理由
    public static func decision(for o: EventOccurrence) -> DepartureDecision {
        let c = context(o)
        return decide(o, stops: c.stops, settings: c.settings, time: c.time)
    }
    public static func leave(for o: EventOccurrence) -> DepartureLeave? { decision(for: o).leave }

    /// 予定とその回の開始から（回そのものを持っていない画面用）
    public static func leave(for e: MTEvent, start: EpochMs) -> DepartureLeave? { leave(for: occurrence(of: e, start: start)) }
    public static func occurrence(of e: MTEvent, start: EpochMs) -> EventOccurrence {
        let recurring = e.recurrence != nil
        return EventOccurrence(id: recurring ? "\(e.id)@\(start)" : e.id, masterId: e.id, originalStart: recurring ? start : nil,
                               event: e, start: start, end: start + max(MINUTE, e.end - e.start), title: e.title)
    }

    /// タスクの出発。予定と同じ決まり（場所の無いタスク・家でするタスクは出発しない）
    public static func decision(for t: MTTask, start: EpochMs? = nil) -> DepartureDecision {
        guard let start = start ?? t.plannedStart else { return .none(.noPlace) }
        if t.specType == .transit && t.travelMinutes == nil { return .none(.zero) }
        var x = t.extra?.objectValue ?? [:]
        if x["place"]?["name"]?.stringValue == nil { x["place"] = t.location.map { .object(["name": .string($0)]) } }
        // タスクの種類（授業の課題など）は「授業」とは数えない
        x["spec"] = nil
        var e = MTEvent.make(title: t.title, calendarId: t.calendarId ?? MTCalendar.selfId, start: start,
                             end: max(start + MINUTE, t.plannedEnd ?? start + 30 * MINUTE), now: t.updatedAt, id: "task:\(t.id)")
        e.extra = .object(x)
        return decision(for: occurrence(of: e, start: start))
    }
    public static func leave(for t: MTTask, start: EpochMs? = nil) -> DepartureLeave? { decision(for: t, start: start).leave }

    /// 授業が前の授業から続いているか（続いていれば出発しない）
    public static func continuesClass(_ o: EventOccurrence) -> Bool {
        guard isClass(o.event), case .none(.stays) = decision(for: o) else { return false }
        return true
    }

    /// 帰り：このあと4時間以内に外の予定が無ければ、終わってから家に着く目安
    public static func returnTrip(after o: EventOccurrence) -> ReturnTrip? {
        let c = context(o)
        return returnTrip(after: o, stops: c.stops, settings: c.settings, time: c.time)
    }

    /// 移動の段取り（区間）を、実際の出発の時刻に合わせて返す。
    /// 段取りを作ったあとで移動時間を変えたときも、段取りと出発の時刻が食い違わない（入りきらなければ段取りは使わない）
    public static func legs(for o: EventOccurrence, leave: DepartureLeave) -> [TravelLeg] {
        var legs = TravelPlan.legs(o.event.extra)
        guard let first = legs.first, let last = legs.last else { return [] }
        let delta = -leave.lead(to: o.start) - first.departMin
        guard delta != 0 else { return legs }
        guard last.arriveMin + delta <= max(0, leave.late) else { return [] }
        for i in legs.indices { legs[i].departMin += delta; legs[i].arriveMin += delta }
        return legs
    }
    public static func legs(for o: EventOccurrence) -> [TravelLeg] { leave(for: o).map { legs(for: o, leave: $0) } ?? [] }

    /// 手で決めた出発時刻を使う範囲（授業の何分前まで）。毎週の時刻は、最初の授業が無い週に何時間も早く出さないよう短くする
    public static func manualLimit(weekly: Bool) -> Int { weekly ? 180 : 480 }

    /// 授業の日の出発時刻の自動の目安（手で決める画面の初めの値）
    public static func suggestedClassLeave(_ o: EventOccurrence) -> EpochMs {
        let s = settings
        let travel = o.event.travelMinutes ?? s.classTravelMinutes ?? s.defaultTravelMinutes ?? 30
        return o.start - EpochMs(min(1_440, max(0, travel))) * MINUTE
    }

    // MARK: 決まりそのもの（画面に依存しない。テストでも使う）

    public static func resolve(_ o: EventOccurrence, among list: [EventOccurrence], settings: DepartureSettings, time: DomainTime) -> DepartureLeave? {
        decide(o, among: list, settings: settings, time: time).leave
    }
    public static func decide(_ o: EventOccurrence, among list: [EventOccurrence], settings: DepartureSettings, time: DomainTime) -> DepartureDecision {
        decide(o, stops: stops(list, settings: settings), settings: settings, time: time)
    }
    public static func returnTrip(after o: EventOccurrence, among list: [EventOccurrence], settings: DepartureSettings, time: DomainTime) -> ReturnTrip? {
        returnTrip(after: o, stops: stops(list, settings: settings), settings: settings, time: time)
    }

    /// 場所（同じ場所かどうかを比べるための形）
    struct Spot: Equatable {
        var label: String
        /// 道の時間を引くときの名前（授業の教室は、学校の名前にそろえる）
        var key: String
        var isClass: Bool
        /// 場所が空で、勤務先だけ分かっているシフト
        var employerId: String?
        var named: Bool
    }
    /// その予定の間、どこにいるか
    enum Whereabouts: Equatable { case spot(Spot), home, online, nowhere }

    /// 1日の並びの1つ（1日に1回だけ作る）
    struct DayStop {
        var o: EventOccurrence
        var place: Whereabouts
        var struck: Bool
        /// 途中で抜けられないもの（場所のある予定・授業・勤務・オンラインの予定）
        var fixed: Bool
        var isTransit: Bool
        var isClass: Bool
    }

    static func stops(_ list: [EventOccurrence], settings: DepartureSettings) -> [DayStop] {
        list.filter { !$0.event.allDay && !$0.event.isArchived && $0.end > $0.start }
            .sorted { ($0.start, $0.end, $0.id) < ($1.start, $1.end, $1.id) }
            .map { o in
                let place = whereabouts(o.event, settings: settings), klass = isClass(o.event)
                let fixed: Bool = {
                    switch place {
                    case .spot, .online: return true
                    case .home, .nowhere: return klass || !(o.event.employerId ?? "").isEmpty
                    }
                }()
                return DayStop(o: o, place: place, struck: o.isStruck, fixed: fixed, isTransit: o.event.specType == .transit, isClass: klass)
            }
    }

    static func whereabouts(_ e: MTEvent, settings: DepartureSettings) -> Whereabouts {
        let place = (e.placeName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let klass = isClass(e), employer = e.employerId.flatMap { $0.isEmpty ? nil : $0 }
        if !place.isEmpty {
            if isOnline(place) { return .online }
            if isStayHome(place) || normalized(place) == normalized(settings.home) { return .home }
            let campus = klass && (isCampus(place) || same(place, settings.classPlace))
            return .spot(Spot(label: place, key: campus ? settings.classPlace : place, isClass: klass, employerId: employer, named: true))
        }
        if klass {
            if hasMeetingLink(e) { return .online }
            return .spot(Spot(label: settings.classPlace, key: settings.classPlace, isClass: true, employerId: employer, named: true))
        }
        if let employer {
            let name = settings.employerPlaces[employer].flatMap { $0.isEmpty ? nil : $0 } ?? "勤務先"
            return .spot(Spot(label: name, key: name == "勤務先" ? "employer:\(employer)" : name, isClass: false, employerId: employer, named: false))
        }
        // 手で作った移動の段取りがあれば、その行き先へ行く
        if let to = TravelPlan.legs(e.extra).last?.to.trimmingCharacters(in: .whitespacesAndNewlines), !to.isEmpty {
            return .spot(Spot(label: to, key: to, isClass: false, employerId: nil, named: true))
        }
        return hasMeetingLink(e) ? .online : .nowhere
    }

    static func same(_ a: Spot, _ b: Spot) -> Bool {
        if a.isClass && b.isClass { return true }
        if (!a.named || !b.named), let x = a.employerId, x == b.employerId { return true }
        // 学食・図書館・◯号館など、学校の中の場所
        if a.isClass && isCampus(b.label) || b.isClass && isCampus(a.label) { return true }
        return same(a.key, b.key) || same(a.label, b.label)
    }

    /// 直前にいた場所（nil なら自宅）と、その予定
    private static func position(_ prior: [DayStop], at start: EpochMs, gap: EpochMs) -> (spot: Spot, stop: DayStop, until: EpochMs)? {
        var here: (spot: Spot, stop: DayStop, until: EpochMs)?
        for s in prior {
            if let h = here, s.o.start - h.until >= gap { here = nil }
            switch s.place {
            case .spot(let spot):
                // 重なっているときは、遅く終わるほうにいる
                if let h = here, h.until > s.o.end { continue }
                here = (spot, s, s.o.end)
            case .home:
                if let h = here, h.until > s.o.end { continue }
                here = nil
            case .online:
                if let h = here { here?.until = max(h.until, s.o.end) }
            case .nowhere: break
            }
        }
        if let h = here, start - h.until >= gap { return nil }
        return here
    }

    private struct Travel { var from: String; var key: String; var minutes: Int; var source: DepartureLeave.Source; var fromHome: Bool; var estimated: Bool }

    static func decide(_ o: EventOccurrence, stops: [DayStop], settings: DepartureSettings, time: DomainTime) -> DepartureDecision {
        guard !o.event.allDay else { return .none(.allDay) }
        guard !o.isStruck, !o.event.isArchived, o.end > o.start else { return .none(.cancelled) }
        let explicit = o.event.travelMinutes
        if explicit == 0 { return .none(.zero) }
        // 予定そのものが移動なら、出発前に同じ移動を自動でもう一度足さない。
        if explicit == nil && o.event.startsWithTravel && TravelPlan.legs(o.event.extra).isEmpty {
            return .none(.zero)
        }
        let dest: Spot
        switch whereabouts(o.event, settings: settings) {
        case .spot(let s): dest = s
        case .home: return .none(.home)
        case .online: return .none(.online)
        case .nowhere: return .none(.noPlace)
        }
        let klass = isClass(o.event), gap = EpochMs(settings.classGapHours) * HOUR
        let legs = TravelPlan.legs(o.event.extra)
        let chosen = chosenOrigin(o.event)
        let planned = legs.first.map { $0.from.trimmingCharacters(in: .whitespacesAndNewlines) }.flatMap { $0.isEmpty ? nil : $0 }
        if let chosen, same(chosen, dest.key) || same(chosen, dest.label) { return .none(.samePlace) }

        // 自宅からの時間（授業・勤務先で共通の値）と、予定に入っている値がその写しかどうか
        let homeTime = klass ? settings.classTravelMinutes : o.event.employerId.flatMap { settings.employerTravel[$0] }
        let auto = o.event.extra?["travelAuto"]
        let copied: Bool = {
            guard let explicit, legs.isEmpty else { return false }
            if explicit == homeTime { return true }
            guard let kept = auto?["minutes"]?.intValue, Int(kept) == explicit else { return false }
            guard let from = auto?["from"]?.stringValue else { return true }
            return same(from, settings.home)
        }()

        func travel(_ here: (spot: Spot, stop: DayStop, until: EpochMs)?) -> Travel? {
            let from = chosen ?? planned ?? here?.spot.label ?? settings.home
            let fromKey = chosen ?? planned ?? here?.spot.key ?? settings.home
            let home = same(from, settings.home)
            let measured = settings.route(from: fromKey, to: dest.key)
            func made(_ m: Int, _ s: DepartureLeave.Source) -> Travel {
                Travel(from: from, key: fromKey, minutes: m, source: s, fromHome: home,
                       estimated: !home && s != .route && s != .plan && !(s == .event && chosen != nil))
            }
            if let explicit, home || !copied || measured == nil { return made(explicit, legs.isEmpty ? .event : .plan) }
            if !home, let measured { return made(measured, .route) }
            if let homeTime { return made(homeTime, .shared) }
            if let measured { return made(measured, .route) }
            return settings.defaultTravelMinutes.map { made($0, .standard) }
        }

        var prior = stops.filter { !$0.struck && isBefore($0.o, o) }
        var here = position(prior, at: o.start, gap: gap)
        var plan: Travel?
        while true {
            if let here {
                // 授業が続くときは、出発する場所を選んでいても出発しない。ほかは「自宅から」と選んであれば従う
                if klass && here.spot.isClass || same(here.spot, dest) && chosen == nil { return .none(.stays(here.stop.o.title)) }
            }
            plan = travel(here)
            // 出発より後に始まって、この予定に重なっているものは、まだ始まっていないので外して考える
            let natural = o.start - EpochMs(min(1_440, max(0, plan?.minutes ?? 0))) * MINUTE
            guard let i = prior.lastIndex(where: { $0.fixed && $0.o.end > o.start && $0.o.start >= natural }) else { break }
            prior.remove(at: i)
            here = position(prior, at: o.start, gap: gap)
        }
        // 直前に「移動」の予定があれば、移動はそこで済んでいる
        if explicit == nil || copied, let last = prior.filter({ $0.o.end <= o.start }).max(by: { $0.o.end < $1.o.end }),
           last.isTransit, o.start - last.o.end < HOUR { return .none(.covered(last.o.title)) }

        let busyUntil = prior.filter { $0.fixed && $0.o.end <= o.start }.map(\.o.end).max()
        func made(_ at: EpochMs, _ minutes: Int, _ source: DepartureLeave.Source, late: Int = 0, estimated: Bool = false) -> DepartureDecision {
            var l = DepartureLeave(at: at, minutes: minutes, manual: source == .manual, from: plan?.from ?? chosen ?? here?.spot.label ?? settings.home)
            l.routeFrom = plan?.key ?? l.from; l.routeTo = dest.key
            l.to = dest.label; l.source = source; l.late = late; l.estimated = estimated
            if let here, chosen == nil, planned == nil {
                l.previousId = here.stop.o.id; l.previousTitle = here.stop.o.title; l.previousEnd = here.stop.o.end
            }
            if late == 0, source != .manual { l.buffer = buffer(o, minutes: minutes, source: source, legs: legs, auto: auto, settings: settings) }
            l.interrupts = prior.last { $0.o.start < at && at < $0.o.end }?.o.title
            return .leave(l)
        }

        // 手で決めた出発時刻（日ごと → 曜日ごと）。前の予定が終わった後で、この授業より前のときに使う
        if klass {
            let day = time.startOfDay(o.start)
            func usable(_ m: Int, weekly: Bool, after end: EpochMs?) -> EpochMs? {
                let at = day + EpochMs(m) * MINUTE
                return at < o.start && o.start - at <= EpochMs(manualLimit(weekly: weekly)) * MINUTE && end.map({ at >= $0 }) ?? true ? at : nil
            }
            // この日だけの時刻は、家でのオンライン授業の途中でも、決めたとおりに出る
            let outside = prior.filter { s in
                guard s.o.end <= o.start, case .spot = s.place else { return false }
                return true
            }.map(\.o.end).max()
            if let m = settings.classDay[day], let at = usable(m, weekly: false, after: outside) { return made(at, Int((o.start - at) / MINUTE), .manual) }
            if settings.classDay[day] == nil, let m = settings.classWeekday[time.weekday(day)], let at = usable(m, weekly: true, after: busyUntil) {
                // 毎週の時刻は、いつもの最初の授業に合わせたもの。その授業が中止の日は使わない（何時間も早く出さない）
                let first = stops.contains { $0.struck && $0.isClass && time.isSameDay($0.o.start, o.start) && at < $0.o.start && $0.o.start < o.start
                    && $0.o.event.calendarId == o.event.calendarId }
                if !first { return made(at, Int((o.start - at) / MINUTE), .manual) }
            }
        }

        guard let plan else { return .none(.unknownTime) }
        guard plan.minutes > 0 else { return .none(.zero) }
        guard plan.minutes <= 1_440 else { return .none(.unknownTime) }
        let natural = o.start - EpochMs(plan.minutes) * MINUTE
        // 前の予定が終わる前には出発しない
        if let end = busyUntil, end > natural {
            return made(end, plan.minutes, plan.source, late: Int((end - natural) / MINUTE), estimated: plan.estimated)
        }
        return made(natural, plan.minutes, plan.source, estimated: plan.estimated)
    }

    private static func buffer(_ o: EventOccurrence, minutes: Int, source: DepartureLeave.Source, legs: [TravelLeg], auto: JSONValue?, settings: DepartureSettings) -> Int {
        let b: Int = {
            if let last = legs.last { return -last.arriveMin }
            if source == .route || source == .standard { return 0 }
            if let kept = auto?["minutes"]?.intValue, Int(kept) == minutes, let b = auto?["buffer"]?.intValue { return Int(b) }
            if let id = o.event.employerId, settings.employerTravel[id] == minutes { return settings.employerBuffer[id] ?? 0 }
            return 0
        }()
        return min(minutes, max(0, b))
    }

    static func returnTrip(after o: EventOccurrence, stops: [DayStop], settings: DepartureSettings, time: DomainTime) -> ReturnTrip? {
        guard !o.event.allDay, !o.isStruck, !o.event.isArchived, o.end > o.start, case .spot(let spot) = whereabouts(o.event, settings: settings) else { return nil }
        let gap = EpochMs(settings.classGapHours) * HOUR
        // このあとも外にいるなら、まだ帰らない
        let goesOn = stops.contains {
            guard !$0.struck, !isSame($0.o, o), $0.o.event.calendarId == o.event.calendarId, case .spot = $0.place else { return false }
            if $0.o.end > o.end { return $0.o.start - o.end < gap }
            return $0.o.end == o.end && isBefore(o, $0.o)
        }
        if goesOn { return nil }
        let leave = decide(o, stops: stops, settings: settings, time: time).leave
        let fromHome = leave.map { !$0.manual && !$0.chained && same($0.from, settings.home) } ?? false
        let shared = isClass(o.event) ? settings.classTravelMinutes : o.event.employerId.flatMap { settings.employerTravel[$0] }
        let minutes = settings.route(from: spot.key, to: settings.home)
            ?? (fromHome ? leave.map { $0.minutes - $0.buffer } : nil) ?? shared ?? o.event.travelMinutes ?? settings.defaultTravelMinutes
        guard let minutes, (1...1_440).contains(minutes) else { return nil }
        return ReturnTrip(from: spot.label, at: o.end, minutes: minutes)
    }

    // MARK: 小さな決まり

    private static func isSame(_ a: EventOccurrence, _ b: EventOccurrence) -> Bool { a.id == b.id || a.masterId == b.masterId && a.start == b.start }
    /// 同じ人の、この予定より前に始まる予定か（同じ時刻なら ID の順。同じ時刻の2つのうち1つだけが先になる）
    private static func isBefore(_ a: EventOccurrence, _ o: EventOccurrence) -> Bool {
        !isSame(a, o) && a.event.calendarId == o.event.calendarId && (a.start < o.start || a.start == o.start && a.id < o.id) && o.start - a.start <= 2 * DAY
    }

    /// 予定で選んだ「出発する場所」
    public static func chosenOrigin(_ e: MTEvent) -> String? {
        let from = (e.extra?["departFrom"]?["name"]?.stringValue ?? e.extra?["departFrom"]?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return from.isEmpty ? nil : from
    }

    static func hasMeetingLink(_ e: MTEvent) -> Bool { !(e.extra?["meetingUrl"]?.stringValue ?? "").isEmpty }

    static func normalized(_ s: String) -> String {
        s.precomposedStringWithCompatibilityMapping.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
    }
    /// 同じ場所の名前か（全角・大文字の違いは無視。「京都産業大学 14号館」は「京都産業大学」と同じ）
    static func same(_ a: String, _ b: String) -> Bool {
        let x = normalized(a), y = normalized(b)
        if x == y { return true }
        guard !x.isEmpty, !y.isEmpty else { return false }
        let (short, long) = x.count < y.count ? (x, y) : (y, x)
        guard long.hasPrefix(short) else { return false }
        return long.dropFirst(short.count).first.map { " ・(（/-".contains($0) } ?? false
    }
    /// 学校の中の場所
    static func isCampus(_ place: String) -> Bool {
        let p = normalized(place)
        // 「料理教室」「◯◯食堂」「オープンキャンパス」など、町の中の場所を学校とみなさない
        if ["食堂", "生協", "教室", "キャンパス"].contains(p) { return true }
        if ["学食", "学生食堂", "大学食堂", "大学生協", "号館", "講義室", "演習室", "大教室", "小教室", "大学図書館"].contains(where: { p.contains($0) }) { return true }
        if p.hasSuffix("キャンパス") { return !p.contains("オープンキャンパス") }
        return p.range(of: "[0-9]教室", options: .regularExpression) != nil
    }

    /// オンラインを表す場所の名前（いる場所は変わらない）
    static func isOnline(_ place: String) -> Bool {
        let p = normalized(place)
        // 「オンライン授業」「オンライン（Zoom）」「オンデマンド」も
        return p.hasPrefix("オンライン") || p.hasPrefix("オンデマンド") || ["リモート", "online", "zoom", "teams", "google meet"].contains(p)
    }
    /// 家やオンラインを表す場所の名前（出かけない）
    static func isStayHome(_ place: String) -> Bool {
        isOnline(place) || ["自宅", "家", "自室", "うち", "在宅"].contains(normalized(place))
    }

    /// 授業か（種類が「大学の授業」か、時間割から入れた授業）
    public static func isClass(_ e: MTEvent) -> Bool {
        let c = e.classInfo; let hasInfo: Bool = { if case .null = c ?? .null { return false }; return c != nil }()
        return e.specType == .class || e.specType == .seminar || hasInfo
    }
}

public extension MTEvent {
    var startsWithTravel: Bool {
        specType == .transit || SubSchedule.items(extra).contains { $0.startMin == 0 && $0.route != nil }
    }
}
