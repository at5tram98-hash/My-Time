import Foundation

// MARK: - 出発（◆）の決め方
//
// カレンダーの ◆・通知・ロック画面・朝の自動配置が、同じ決まりで「いつ出発するか」を使う。
// 1. 移動時間を 0 にした予定は出発しない。
// 2. 出発する場所と行き先が同じなら出発しない。
// 3. 授業：同じ日の前の授業から 4 時間未満で続くときは出発しない（もう学校にいる）。
//    その日の最初の授業は、日ごと・曜日ごとに手で決めた出発時刻を使う（無ければ自動の目安）。
// 4. 移動時間が空のときは、授業と「場所のある予定」に既定の移動時間を使う（◆ が既定で付く）。
//    場所が無い予定は、移動時間が入っていても出発しない（家でやることに出発を付けない）。
//    授業は学校、勤務先を選んだシフトは勤務先へ行くものとする。
// 5. 授業は1つの授業で入れた移動時間を全授業に、バイトはバイト先ごとの移動時間を全シフトに引き継ぐ。
//    授業で場所が空なら学校（既定：京都産業大学）へ行くものとする。
// 6. 同じ場所の予定が続くとき（間が 4 時間未満）は、もうそこにいるので出発しない。

/// 出発の時刻（予定ごと）
public struct DepartureLeave: Equatable, Sendable {
    /// 出発する時刻
    public var at: EpochMs
    /// 移動にかける分
    public var minutes: Int
    /// 手で決めた出発時刻か（授業の日ごと・曜日ごと）
    public var manual: Bool
    /// どこから出るか（既定は自宅）
    public var from: String
}

/// 出発の決まりの設定（アプリが「設定」から入れる）
public struct DepartureSettings: Equatable, Sendable {
    /// 移動時間が空の授業・場所のある予定に使う既定の移動時間（分）。nil なら既定では付けない
    public var defaultTravelMinutes: Int?
    /// 授業が続くとみなす間隔（これ未満なら次の授業で出発しない）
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

    public init(defaultTravelMinutes: Int? = nil, classGapHours: Int = 4, classWeekday: [Int: Int] = [:],
                classDay: [EpochMs: Int] = [:], home: String = "自宅", classTravelMinutes: Int? = nil,
                classPlace: String = "京都産業大学", employerTravel: [String: Int] = [:]) {
        self.defaultTravelMinutes = defaultTravelMinutes; self.classGapHours = classGapHours
        self.classWeekday = classWeekday; self.classDay = classDay; self.home = home
        self.classTravelMinutes = classTravelMinutes; self.classPlace = classPlace; self.employerTravel = employerTravel
    }

    /// 予定の行き先（授業で場所が空なら学校）
    public func destination(of e: MTEvent) -> String {
        let p = (e.placeName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        // オンラインの授業（会議のリンクだけで場所が無い）は学校へ行かない
        let online = !(e.extra?["meetingUrl"]?.stringValue ?? "").isEmpty
        if p.isEmpty && Departure.isClass(e) && !online { return classPlace }
        return p
    }
}

public enum Departure {
    private static let lock = NSLock()
    private static var _settings = DepartureSettings()
    private static var _time = DomainTime.current
    private static var _provider: ((EpochMs) -> [EventOccurrence]?)?
    private static var cache: [EpochMs: [EventOccurrence]] = [:]

    /// 決まりの設定（変えると覚えていた日の並びを捨てる）
    public static var settings: DepartureSettings {
        get { lock.lock(); defer { lock.unlock() }; return _settings }
        set { lock.lock(); _settings = newValue; cache = [:]; lock.unlock() }
    }

    /// アプリが入れる：その日（0:00）の予定の一覧。授業の並びを見るのに使う
    public static func setDayProvider(time: DomainTime, _ provider: ((EpochMs) -> [EventOccurrence]?)?) {
        lock.lock(); _time = time; _provider = provider; cache = [:]; lock.unlock()
    }

    /// 予定を読み直したら呼ぶ
    public static func invalidate() { lock.lock(); cache = [:]; lock.unlock() }

    /// この回の出発（その日の予定を見て決める）
    public static func leave(for o: EventOccurrence) -> DepartureLeave? {
        lock.lock()
        let time = _time, settings = _settings, provider = _provider
        let day = time.startOfDay(o.start)
        var list = cache[day]
        lock.unlock()
        // 一覧をもらえないとき（画面の外の処理など）は、その予定だけで決める（覚えない）
        if list == nil, let l = provider?(day) {
            lock.lock(); cache[day] = l; lock.unlock()
            list = l
        }
        return resolve(o, among: list ?? [o], settings: settings, time: time)
    }

    /// 予定とその回の開始から（回そのものを持っていない画面用）
    public static func leave(for e: MTEvent, start: EpochMs) -> DepartureLeave? {
        let recurring = e.recurrence != nil
        return leave(for: EventOccurrence(id: recurring ? "\(e.id)@\(start)" : e.id, masterId: e.id, originalStart: recurring ? start : nil,
                                          event: e, start: start, end: start + max(MINUTE, e.end - e.start), title: e.title))
    }

    /// 授業が前の授業から続いているか（続いていれば出発しない）
    public static func continuesClass(_ o: EventOccurrence) -> Bool {
        lock.lock(); let time = _time, settings = _settings, provider = _provider; lock.unlock()
        let list = (provider?(time.startOfDay(o.start)) ?? nil) ?? [o]
        return previousClass(o, among: list, time: time).map { o.start - $0.end < EpochMs(settings.classGapHours) * HOUR } ?? false
    }

    /// 授業の日の出発時刻の自動の目安（手で決める画面の初めの値）
    public static func suggestedClassLeave(_ o: EventOccurrence) -> EpochMs {
        let travel = o.event.travelMinutes ?? settings.defaultTravelMinutes ?? 30
        return o.start - EpochMs(max(0, travel)) * MINUTE
    }

    /// 決まりそのもの（画面に依存しない。テストでも使う）
    public static func resolve(_ o: EventOccurrence, among list: [EventOccurrence], settings: DepartureSettings, time: DomainTime) -> DepartureLeave? {
        guard !o.event.allDay, !o.isStruck, o.end > o.start else { return nil }
        let explicit = o.event.travelMinutes
        if explicit == 0 { return nil }
        let place = settings.destination(of: o.event)
        let from = (o.event.extra?["departFrom"]?["name"]?.stringValue ?? o.event.extra?["departFrom"]?.stringValue ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let origin = from.isEmpty ? settings.home : from
        if !place.isEmpty, place == origin { return nil }
        // 場所が無ければ出発しない（前に入れた移動時間が残っていても）。勤務先を選んだシフトは勤務先へ行く
        let hasEmployer = !(o.event.employerId ?? "").isEmpty
        if place.isEmpty, !hasEmployer { return nil }
        // オンラインや家での予定
        if isStayHome(place) { return nil }

        if isClass(o.event) {
            let prev = previousClass(o, among: list, time: time)
            if let prev, o.start - prev.end < EpochMs(settings.classGapHours) * HOUR { return nil }
            // 手で決めた出発時刻（日ごと → 曜日ごと）。前の授業が終わった後で、この授業より前のときに使う
            let day = time.startOfDay(o.start)
            if let m = settings.classDay[day] ?? settings.classWeekday[time.weekday(day)] {
                let at = day + EpochMs(m) * MINUTE
                if at < o.start, o.start - at <= 8 * HOUR, prev.map({ at >= $0.end }) ?? true {
                    return DepartureLeave(at: at, minutes: Int((o.start - at) / MINUTE), manual: true, from: origin)
                }
            }
            // 授業の移動時間は、1つの授業で入れた値をすべての授業に引き継ぐ
            guard let travel = explicit ?? settings.classTravelMinutes ?? settings.defaultTravelMinutes, travel > 0 else { return nil }
            return DepartureLeave(at: o.start - EpochMs(travel) * MINUTE, minutes: travel, manual: false, from: origin)
        }
        // 同じ場所の予定が続くときは、もうそこにいる
        if staysAtSamePlace(o, place: place, among: list, settings: settings, time: time) { return nil }
        // バイト：そのバイト先で決めた移動時間をすべてのシフトに引き継ぐ
        if explicit == nil, let id = o.event.employerId, let m = settings.employerTravel[id] {
            guard m > 0 else { return nil }
            return DepartureLeave(at: o.start - EpochMs(m) * MINUTE, minutes: m, manual: false, from: origin)
        }
        let travel = explicit ?? (place.isEmpty || place == settings.home ? nil : settings.defaultTravelMinutes)
        guard let travel, travel > 0 else { return nil }
        let (duration, overflow) = EpochMs(travel).multipliedReportingOverflow(by: MINUTE)
        guard !overflow else { return nil }
        return DepartureLeave(at: o.start - duration, minutes: travel, manual: false, from: origin)
    }

    /// 家やオンラインを表す場所の名前（出かけない）
    static func isStayHome(_ place: String) -> Bool {
        let p = place.precomposedStringWithCompatibilityMapping.lowercased()
        return ["自宅", "家", "自室", "うち", "オンライン", "リモート", "在宅", "online", "zoom", "teams", "google meet"].contains(p)
    }

    /// 同じ場所（または同じ勤務先）の予定が、続きとみなす間隔のうちに終わっているか
    static func staysAtSamePlace(_ o: EventOccurrence, place: String, among list: [EventOccurrence], settings: DepartureSettings, time: DomainTime) -> Bool {
        list.contains {
            guard $0.id != o.id, $0.event.calendarId == o.event.calendarId, !$0.isStruck, !$0.event.allDay, $0.end > $0.start, time.isSameDay($0.start, o.start),
                  $0.start < o.start || ($0.start == o.start && $0.id < o.id),
                  o.start - $0.end < EpochMs(settings.classGapHours) * HOUR else { return false }
            if !place.isEmpty { return settings.destination(of: $0.event) == place }
            return $0.event.employerId != nil && $0.event.employerId == o.event.employerId
        }
    }

    /// 授業か（種類が「大学の授業」か、時間割から入れた授業）
    public static func isClass(_ e: MTEvent) -> Bool {
        let c = e.classInfo; let hasInfo: Bool = { if case .null = c ?? .null { return false }; return c != nil }()
        return e.specType == .class || e.specType == .seminar || hasInfo
    }

    /// 同じ日の、この授業より前に始まる授業のうち、一番遅く終わるもの。
    /// 時間が重なる授業・同じ授業が二重に入っているときも「続き」とみなす（同じ時刻なら1つだけが出発する）
    static func previousClass(_ o: EventOccurrence, among list: [EventOccurrence], time: DomainTime) -> EventOccurrence? {
        list.filter {
            $0.id != o.id && $0.event.calendarId == o.event.calendarId && isClass($0.event) && !$0.isStruck && !$0.event.allDay &&
            ($0.start < o.start || ($0.start == o.start && $0.id < o.id)) && time.addDays(time.startOfDay($0.start), 1) >= time.startOfDay(o.start)
        }.max { $0.end < $1.end }
    }
}
