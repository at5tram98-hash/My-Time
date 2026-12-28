import Foundation

// MARK: - ホームの図のための計算（10.5）
//
// 「今日の流れ」の停留所、「家を出るまで」の内訳、食事をその場で入れる、夜から朝の帯、週ごとの給料、カードの並び。
// どれも画面に依存しない純粋な計算。画面は DayBoard に覚えた結果だけを読む。

extension DashboardBrief {
    // MARK: 停留所

    /// 1日の流れの1つ（予定・タスク・出発・食事・朝・夜）
    public struct Stop: Equatable, Sendable, Identifiable {
        public enum Kind: String, Sendable { case departure, travel, morning, event, meal, task, night }
        public enum State: String, Sendable {
            /// 時間が過ぎた・終えた・いま・終わっていないまま過ぎた・これから
            case passed, done, current, late, ahead
        }
        public var id: String
        public var kind: Kind
        public var title: String
        public var at: EpochMs
        public var end: EpochMs?
        public var place: String?
        public var spec: SpecTypeId?
        public var state: State
        /// 実行中のタスク
        public var running: Bool
        public var ref: Ref
        public init(id: String, kind: Kind, title: String, at: EpochMs, end: EpochMs? = nil, place: String? = nil,
                    spec: SpecTypeId? = nil, state: State, running: Bool = false, ref: Ref) {
            self.id = id; self.kind = kind; self.title = title; self.at = at; self.end = end; self.place = place
            self.spec = spec; self.state = state; self.running = running; self.ref = ref
        }
    }

    /// その日の停留所（時刻の順）。events は時刻のある、その日にかかる予定。later は次の日の予定（前の晩のうちに出るものの、出発だけを置く）。tasks は取り消し・片づけを除いた自分のもの
    static func stopsOf(day d0: EpochMs, to d1: EpochMs, events: [EventOccurrence], later: [EventOccurrence] = [], tasks: [MTTask], now: EpochMs) -> [Stop] {
        var out: [Stop] = []
        for o in events + later {
            let next = nextOf(o)
            if let leave = next.leaveAt, leave >= d0, leave < min(o.start, d1) {
                out.append(Stop(id: "leave:\(o.id)", kind: .departure, title: "出発", at: leave, end: o.start, place: next.place ?? o.title,
                                state: leave <= now ? .passed : .ahead, ref: .event(o.id)))
            }
            guard o.start < d1 else { continue }
            // 実際の時間を記録してあれば、その時間で
            let span = shownSpan(o, now: now)
            let waiting = o.event.isManualRun && !span.actual && span.start <= now && span.end > now
            out.append(Stop(id: "event:\(o.id)", kind: o.event.specType == .meal ? .meal : .event, title: o.title, at: span.start, end: span.end, place: next.place,
                            spec: o.event.specType, state: span.end <= now ? .passed : waiting ? .late : span.start <= now ? .current : .ahead, ref: .event(o.id)))
        }
        for t in tasks {
            let running = t.status == .running
            // 始めたものは、実際の時間で
            let span = shownSpan(t, now: now)
            guard let at = t.kind == .check ? t.checkAt : span?.start ?? t.plannedStart ?? (running ? t.actualStart : nil) else { continue }
            let end = t.kind == .check ? nil : (span?.end ?? t.plannedEnd).flatMap { $0 > at ? $0 : nil }
            // 前の日からの続きは、いま実行中のものだけ
            guard at < d1, at >= d0 || (running && now >= d0 && now < d1) else { continue }
            let routine = t.specType == .morning || t.isAutoMorning || t.isAutoNight
            let state: Stop.State
            if t.isDone { state = .done } else if running { state = .current } else if at > now { state = .ahead }
            else if let end, end > now { state = .current } else { state = routine ? .passed : .late }
            let kind: Stop.Kind = t.isAutoNight ? .night : t.specType == .morning || t.isAutoMorning ? .morning
                : t.specType?.isMeal == true || t.specType == .meal ? .meal : .task
            out.append(Stop(id: "task:\(t.id)", kind: kind, title: MorningMerge.title(t.title), at: at, end: end, spec: t.specType, state: state, running: running, ref: .task(t.id)))
        }
        func rank(_ k: Stop.Kind) -> Int { k == .departure ? 0 : k == .night ? 2 : 1 }
        return out.sorted { ($0.at, rank($0.kind), $0.id) < ($1.at, rank($1.kind), $1.id) }
    }

    /// 最初に見せる停留所。今日は「いま」とこの先だけ、ほかの日は始まりから
    public struct RouteWindow: Equatable, Sendable {
        public var current: Stop?
        public var stops: [Stop]
        /// ここに出していない、この先の数
        public var rest: Int
    }

    public static func routeWindow(_ stops: [Stop], phase: Phase, limit: Int = 4) -> RouteWindow {
        guard phase == .today else {
            return RouteWindow(current: nil, stops: Array(stops.prefix(limit)), rest: max(0, stops.count - limit))
        }
        let live = stops.filter { $0.state == .current }
        // 実行中のタスク → いまの予定 → 始める時刻のもの
        let current = live.first(where: \.running) ?? live.first { $0.kind == .event || $0.kind == .meal } ?? live.first
        let ahead = live.filter { $0.id != current?.id } + stops.filter { $0.state == .ahead }
        return RouteWindow(current: current, stops: Array(ahead.prefix(limit)), rest: max(0, ahead.count - limit))
    }

    // MARK: 進み具合

    public struct Progress: Equatable, Sendable {
        public var tasksDone = 0
        public var tasksTotal = 0
        public var eventsDone = 0
        public var eventsTotal = 0
        public init(tasksDone: Int = 0, tasksTotal: Int = 0, eventsDone: Int = 0, eventsTotal: Int = 0) {
            self.tasksDone = tasksDone; self.tasksTotal = tasksTotal; self.eventsDone = eventsDone; self.eventsTotal = eventsTotal
        }
        public var taskShare: Double { tasksTotal == 0 ? 0 : Double(tasksDone) / Double(tasksTotal) }
        public var eventShare: Double { eventsTotal == 0 ? 0 : Double(eventsDone) / Double(eventsTotal) }
    }

    /// その日のタスク（朝・夜の自動の準備と、取り消したものは数えない）と予定の、終わった割合
    public static func progress(tasks: [MTTask], events: [EventOccurrence], now: EpochMs) -> Progress {
        let mine = tasks.filter { !$0.isCancelled && !$0.isArchived && !$0.isAutoMorning && !$0.isAutoNight }
        let real = events.filter { !$0.isStruck && !$0.event.isArchived }
        return Progress(tasksDone: mine.filter(\.isDone).count, tasksTotal: mine.count,
                        eventsDone: real.filter { $0.end <= now }.count, eventsTotal: real.count)
    }

    // MARK: 忘れそうなことのまとまり

    public struct ReminderGroup: Equatable, Sendable, Identifiable {
        public var kind: Reminder.Kind
        public var count: Int
        public var items: [Reminder]
        public var id: Int { kind.rawValue }
    }

    /// 種類ごとの数（並びは大事な順のまま）
    public static func groups(_ reminders: [Reminder]) -> [ReminderGroup] {
        var out: [ReminderGroup] = []
        for r in reminders {
            if let i = out.firstIndex(where: { $0.kind == r.kind }) {
                out[i].count += r.count; out[i].items.append(r)
            } else { out.append(ReminderGroup(kind: r.kind, count: r.count, items: [r])) }
        }
        return out
    }

    // MARK: 家を出るまで

    /// いまから着くまでの内訳（自由な時間 → 準備 → 余裕 → 移動）。すき間なく並ぶ
    public struct LeaveTimeline: Equatable, Sendable {
        public enum Part: String, Sendable, CaseIterable { case free, prep, margin, travel }
        public struct Segment: Equatable, Sendable, Identifiable {
            public var part: Part
            public var start: EpochMs
            public var end: EpochMs
            public var id: String { part.rawValue }
            public var minutes: Int { Int((end - start) / MINUTE) }
        }
        public var from: EpochMs
        public var leaveAt: EpochMs
        public var arriveAt: EpochMs
        /// 移動がある（家を出る）か。無ければ開始までの時間だけ
        public var departs: Bool
        public var segments: [Segment]

        public func minutes(_ part: Part) -> Int { segments.first { $0.part == part }?.minutes ?? 0 }
        public func start(_ part: Part) -> EpochMs? { segments.first { $0.part == part }?.start }

        /// 図の中の割合。短い所も見えるよう、最低の幅を決めて残りを分ける（合計は1）
        public func shares(minimum: Double = 0.08) -> [Double] {
            let lengths = segments.map { Double($0.end - $0.start) }
            let total = lengths.reduce(0, +)
            guard total > 0, !lengths.isEmpty else { return [] }
            let low = min(max(0, minimum), 1 / Double(lengths.count))
            var fixed = Set<Int>()
            // 最低に届かない所を固定し、残りを長さで分ける。分けて新しく届かなくなった所も固定する
            while true {
                let open = lengths.indices.filter { !fixed.contains($0) }
                let room = 1 - low * Double(fixed.count), sum = open.reduce(0) { $0 + lengths[$1] }
                guard sum > 0 else { return lengths.map { _ in 1 / Double(lengths.count) } }
                let short = open.filter { lengths[$0] / sum * room < low - 1e-9 }
                if short.isEmpty { return lengths.indices.map { fixed.contains($0) ? low : lengths[$0] / sum * room } }
                fixed.formUnion(short)
            }
        }
    }

    /// prep：準備にかける時間（朝の準備の計画があればその開始と終わり）。済んでいれば nil
    public static func leaveTimeline(from: EpochMs, leaveAt: EpochMs?, arriveAt: EpochMs, prep: TimeSlot?) -> LeaveTimeline {
        let leave = min(leaveAt ?? arriveAt, arriveAt), start = min(from, arriveAt)
        var marks: [(LeaveTimeline.Part, EpochMs, EpochMs)] = []
        if leaveAt != nil, let prep, prep.start < leave {
            let a = prep.start, b = min(max(prep.end, a), leave)
            marks = [(.free, start, a), (.prep, a, b), (.margin, b, leave), (.travel, leave, arriveAt)]
        } else {
            marks = [(.free, start, leave), (.travel, leave, arriveAt)]
        }
        let segments = marks.compactMap { part, s, e -> LeaveTimeline.Segment? in
            let s = max(s, start)
            return e - s >= MINUTE ? LeaveTimeline.Segment(part: part, start: s, end: e) : nil
        }
        return LeaveTimeline(from: start, leaveAt: leave, arriveAt: arriveAt, departs: leaveAt != nil && leave < arriveAt, segments: segments)
    }

    // MARK: 食事をその場で入れる

    /// 食事の長さの目安（分）
    public static func mealMinutes(_ type: SpecTypeId) -> Int { type == .breakfast ? 20 : type == .dinner ? 40 : 30 }

    /// 1回押して入れるときの時間。空いている所 → 無ければいつもの時刻（今日はいまより後）。もう決めてある・過ぎたときは nil
    public static func quickSlot(_ meal: Meal, day: EpochMs, now: EpochMs, time: DomainTime = .current) -> TimeSlot? {
        switch meal.state {
        case .open(let slot): return slot
        case .tight:
            let five = 5 * MINUTE
            var start = usualTime(meal.type, day: day, time: time)
            if time.isSameDay(day, now), start < now { start = (now + five - 1) / five * five }
            return TimeSlot(start: start, end: start + EpochMs(mealMinutes(meal.type)) * MINUTE)
        case .done, .planned, .passed: return nil
        }
    }

    /// 「食べた」を記録する時間（いつもの時刻。まだ来ていなければ、いま食べ終わったことにする）
    public static func eatenSlot(_ type: SpecTypeId, day: EpochMs, now: EpochMs, time: DomainTime = .current) -> TimeSlot {
        let length = EpochMs(mealMinutes(type)) * MINUTE
        let d0 = time.startOfDay(day)
        // 0時すぎに記録しても、前の日の食事にしない
        let end = max(min(usualTime(type, day: day, time: time) + length, now), d0 + MINUTE)
        return TimeSlot(start: max(d0, end - length), end: end)
    }

    static func usualTime(_ type: SpecTypeId, day: EpochMs, time: DomainTime) -> EpochMs {
        time.at(day: time.startOfDay(day), hour: type == .breakfast ? 8 : type == .dinner ? 19 : 12)
    }

    /// 食事のタスク。menu は献立（あれば）
    public static func mealTask(_ type: SpecTypeId, slot: TimeSlot, menu: String? = nil, icon: String? = nil, now: EpochMs, id: String) -> MTTask {
        var t = MTTask.make(title: SPEC_BY_ID[type]?.name ?? "食事", now: now, id: id)
        t.plannedStart = slot.start; t.plannedEnd = slot.end
        if let icon = icon ?? SPEC_BY_ID[type]?.symbol { t.icon = icon }
        var details: [String: JSONValue] = [:]
        if let menu = menu?.trimmingCharacters(in: .whitespacesAndNewlines), !menu.isEmpty { details["menu"] = .string(menu) }
        t.extra = .object(["spec": .object(["type": .string(type.rawValue), "details": .object(details)])])
        return TaskStartDefaults.applied(to: t, now: now)
    }

    // MARK: 夜から朝の帯

    /// 寝る前から、朝の最初の予定まで
    public struct NightBand: Equatable, Sendable {
        public var from: EpochMs
        public var to: EpochMs
        public var bed: EpochMs?
        public var wake: EpochMs?
        public var leave: EpochMs?
        public var first: EpochMs?
        public func position(_ t: EpochMs) -> Double { to <= from ? 0 : min(1, max(0, Double(t - from) / Double(to - from))) }
    }

    public static func nightBand(_ prep: Prep) -> NightBand? {
        guard let morning = prep.wake ?? prep.first?.deadline else { return nil }
        let from = (prep.bedtime ?? morning - 9 * HOUR) - HOUR
        let last = max(prep.first?.start ?? morning, prep.wake.map { $0 + HOUR } ?? morning)
        // 午後からの予定のときは、帯が朝の分でつぶれないように起きてから4時間までにする
        let to = min(last, morning + 4 * HOUR) + 30 * MINUTE
        func inside(_ t: EpochMs?) -> EpochMs? { t.flatMap { $0 <= to ? $0 : nil } }
        return NightBand(from: from, to: to, bed: prep.bedtime, wake: prep.wake, leave: inside(prep.first?.leaveAt), first: inside(prep.first?.start))
    }

    // MARK: 週ごとの給料

    public struct PayWeek: Equatable, Sendable, Identifiable {
        /// その週の最初の日（月の外なら1日）
        public var start: EpochMs
        public var done: Int
        public var planned: Int
        public var id: EpochMs { start }
        public var total: Int { done + planned }
    }

    /// 月の中を日曜始まりの週に分けて、終わった勤務とこれからの勤務を足す（勤務が無い週も出す）
    public static func payWeeks(_ shifts: [(start: EpochMs, end: EpochMs, yen: Int)], monthOf now: EpochMs, time: DomainTime = .current) -> [PayWeek] {
        guard let m = time.calendar.dateInterval(of: .month, for: time.date(now)) else { return [] }
        let from = time.ms(m.start), to = time.ms(m.end)
        var weeks: [PayWeek] = []
        var day = from
        while day < to {
            weeks.append(PayWeek(start: day, done: 0, planned: 0))
            day = time.addDays(day, 7 - time.weekday(day))
        }
        for s in shifts where s.start >= from && s.start < to {
            guard let i = weeks.lastIndex(where: { $0.start <= s.start }) else { continue }
            if s.end <= now { weeks[i].done += s.yen } else { weeks[i].planned += s.yen }
        }
        return weeks
    }
}

// MARK: - カードの並び

/// ホームのカードの順番と、消したカード。知らないカードは無視し、後から増えたカードは元の並びの所に入れる
public struct HomeLayout: Codable, Equatable, Sendable {
    public var order: [String]
    public var hidden: [String]
    public init(order: [String] = [], hidden: [String] = []) { self.order = order; self.hidden = hidden }

    /// 保存した文字から（読めなければ元の並び）
    public init(raw: String) {
        self = raw.data(using: .utf8).flatMap { try? JSONDecoder().decode(HomeLayout.self, from: $0) } ?? HomeLayout()
    }
    public var raw: String { (try? JSONEncoder().encode(self)).flatMap { String(data: $0, encoding: .utf8) } ?? "" }

    public func arranged(_ defaults: [String]) -> [String] {
        var seen = Set<String>()
        var out = order.filter { defaults.contains($0) && seen.insert($0).inserted }
        for (i, id) in defaults.enumerated() where !seen.contains(id) {
            let before = defaults[..<i].reversed().first { seen.contains($0) }
            out.insert(id, at: before.flatMap { out.firstIndex(of: $0) }.map { $0 + 1 } ?? 0)
            seen.insert(id)
        }
        return out
    }

    public func visible(_ defaults: [String], available: Set<String>) -> [String] {
        arranged(defaults).filter { available.contains($0) && !hidden.contains($0) }
    }

    /// 見えているカードの中で1つ上（-1）・下（+1）へ
    public mutating func move(_ id: String, by step: Int, shown: [String], defaults: [String]) {
        guard let i = shown.firstIndex(of: id), shown.indices.contains(i + step) else { return }
        var all = arranged(defaults)
        all.removeAll { $0 == id }
        guard let target = all.firstIndex(of: shown[i + step]) else { return }
        all.insert(id, at: step > 0 ? target + 1 : target)
        order = all
    }

    public mutating func setHidden(_ id: String, _ on: Bool) {
        hidden.removeAll { $0 == id }
        if on { hidden.append(id) }
    }
}
