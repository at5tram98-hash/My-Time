import Foundation

// MARK: - 1日のダッシュボードの中身
//
// ホームと、日付の長押しで開く「この日」の画面が使う。予定とタスクを並べ直すのではなく、
// 「いま何をするか」「次に出るまでの余裕」「空き時間に入るもの」「忘れそうなこと」「詰まり具合」「次の朝の準備」を1回の計算で出す。
// 画面は1分ごと・データが変わるごとに1回だけ make を呼び、結果を覚えて使う。

public struct DashboardBrief: Equatable, Sendable {
    public enum Phase: String, Sendable { case past, today, future }

    /// 押したときに開くもの
    public enum Ref: Hashable, Sendable {
        case event(String)
        case task(String)
    }

    /// 大きく1つだけ出すこと
    public struct Focus: Equatable, Sendable {
        public enum Kind: String, Sendable {
            /// 実行中のタスク・一時停止中のタスク・始める時刻のタスク
            case running, resume, start
            /// 出発・いま最中の予定
            case leave, ongoing
            /// 空いている時間にできるタスク
            case suggest
            /// 少し先の予定・タスク
            case upcoming
            /// することがない
            case rest
            /// 過ぎた日のまとめ
            case recap
        }
        public var kind: Kind
        public var title: String
        public var detail: String
        /// なぜこれを出しているか（短い1文）
        public var reason: String?
        public var ref: Ref?
        /// 始まる・出発する・終わる時刻
        public var at: EpochMs?
        public init(kind: Kind, title: String, detail: String, reason: String? = nil, ref: Ref? = nil, at: EpochMs? = nil) {
            self.kind = kind; self.title = title; self.detail = detail; self.reason = reason; self.ref = ref; self.at = at
        }
    }

    /// 次の予定と、家を出るまでの余裕
    public struct Next: Equatable, Sendable {
        public var ref: Ref
        public var title: String
        public var start: EpochMs
        public var end: EpochMs
        /// 出発する時刻（場所へ行く予定だけ）
        public var leaveAt: EpochMs?
        public var place: String?
        /// 前の予定の場所からそのまま向かう（家からではない）
        public var chained = false
        /// 間に合わせる時刻（出発があれば出発、なければ開始）
        public var deadline: EpochMs { leaveAt ?? start }
    }

    /// 空き時間に入るもの
    public struct Fit: Equatable, Sendable, Identifiable {
        public enum Kind: String, Sendable { case task, cleaning }
        public var id: String
        public var kind: Kind
        public var title: String
        public var start: EpochMs
        public var minutes: Int
        /// 見積もりが無く、30分として置いたもの
        public var guessed: Bool
        /// 締切など、先にするとよい理由
        public var reason: String?
        public var ref: Ref?
    }

    public struct Reminder: Equatable, Sendable, Identifiable {
        public enum Kind: Int, Sendable { case overlap, belongings, late, deadline, note, unassigned }
        public var id: String
        public var kind: Kind
        public var title: String
        public var detail: String?
        public var ref: Ref?
        /// いくつ分か（持ち物の数・まとめたタスクの数）
        public var count = 1
        /// まとめたタスク（その場で片づけられるように）
        public var refs: [Ref] = []
    }

    /// 1日の詰まり具合
    public struct Load: Equatable, Sendable {
        public enum Level: Int, Sendable, Comparable {
            case free, light, normal, busy, heavy
            public static func < (a: Level, b: Level) -> Bool { a.rawValue < b.rawValue }
            public var label: String {
                switch self {
                case .free: return "予定なし"
                case .light: return "ゆとりあり"
                case .normal: return "ふつう"
                case .busy: return "忙しい"
                case .heavy: return "とても忙しい"
                }
            }
        }
        public var level: Level
        /// 予定・タスク・移動で使う分（重なりは1回だけ数える）
        public var busyMinutes: Int
        /// 休みなし（15分未満の間は休みに数えない）でいちばん長く続く所
        public var longest: TimeSlot?
        /// 最初と最後の間にある、いちばん長い休み（今日はこれから）
        public var rest: TimeSlot?
        /// 使っている時間（重なりをまとめたもの）
        public var spans: [TimeSlot]
        public var message: String
    }

    /// 朝の準備（今日を見ているときは明日の分、先の日ならその日の分）
    public struct Prep: Equatable, Sendable {
        public var day: EpochMs
        public var wake: EpochMs?
        public var first: Next?
        /// 7時間寝るために、寝ておきたい時刻
        public var bedtime: EpochMs?
        /// 前の晩の終わりから起床までが短い
        public var shortNight: Bool
    }

    public struct Meal: Equatable, Sendable, Identifiable {
        public enum State: Equatable, Sendable {
            case done
            /// 決めてある（at が nil なら時刻は未定）
            case planned(at: EpochMs?)
            /// まだ決めていないが、この時間に食べられる
            case open(TimeSlot)
            /// 食べる時間がとりにくい
            case tight
            /// 時間帯を過ぎた
            case passed
        }
        public var type: SpecTypeId
        public var title: String?
        public var state: State
        public var ref: Ref?
        public var id: String { type.rawValue }
        public var name: String { SPEC_BY_ID[type]?.name ?? "食事" }
    }

    /// 過ぎた日のまとめ
    public struct Recap: Equatable, Sendable {
        public var done: Int
        public var total: Int
        public var workedMinutes: Int
        public var leftIds: [String]
    }

    public var day: EpochMs
    public var phase: Phase
    public var focus: Focus
    public var next: Next?
    /// これから使える空き時間（過ぎた日は空）
    public var slots: [TimeSlot]
    public var freeMinutes: Int
    public var fits: [Fit]
    public var reminders: [Reminder]
    public var load: Load
    public var prep: Prep?
    public var meals: [Meal]
    public var recap: Recap?
    /// その日の予定の数（終日も含む）
    public var eventCount: Int
    public var allDayTitles: [String]
    /// その日の流れ（停留所）。時刻の順
    public var stops: [Stop]

    // MARK: 計算

    public struct Input: Sendable {
        public var day: EpochMs
        public var now: EpochMs
        /// 自分の予定（前の日から、次の次の日の始まりまで）
        public var events: [EventOccurrence]
        public var tasks: [MTTask]
        public var subtasks: [MTSubtask]
        /// その日の、まだ確認していない持ち物
        public var belongings: [String]
        public var cleaning: [CleaningPlan.Entry]
        /// 起床アラームの時刻（その日と次の日）
        public var wakes: [EpochMs]
        public var options: PlanOptions
        public init(day: EpochMs, now: EpochMs, events: [EventOccurrence], tasks: [MTTask], subtasks: [MTSubtask] = [],
                    belongings: [String] = [], cleaning: [CleaningPlan.Entry] = [], wakes: [EpochMs] = [], options: PlanOptions = .default) {
            self.day = day; self.now = now; self.events = events; self.tasks = tasks; self.subtasks = subtasks
            self.belongings = belongings; self.cleaning = cleaning; self.wakes = wakes; self.options = options
        }
    }

    public static func make(_ input: Input, time: DomainTime = .current) -> DashboardBrief {
        let now = input.now
        let d0 = time.startOfDay(input.day), d1 = time.addDays(d0, 1), d2 = time.addDays(d0, 2)
        let today = time.startOfDay(now)
        let phase: Phase = d0 < today ? .past : d0 == today ? .today : .future

        let events = input.events.filter { !$0.isStruck && !$0.event.isArchived && $0.end > $0.start }
        let timed = events.filter { !$0.event.allDay }.sorted { ($0.start, $0.id) < ($1.start, $1.id) }
        let tasks = input.tasks.filter { !$0.isArchived && !$0.isCancelled && ($0.calendarId ?? MTCalendar.selfId) == MTCalendar.selfId }
        let dayEvents = timed.filter { $0.start < d1 && $0.end > d0 }
        let allDay = events.filter { $0.event.allDay && $0.start < d1 && $0.end > d0 }

        let busy = busyItems(events: timed, tasks: tasks, subtasks: input.subtasks)
        let dayBusy = merged(busy.slots, from: d0, to: d1)
        // 5分刻みで数える（15分刻みだと、短いすき間が合計から消える）
        let options = PlanOptions(fromHour: input.options.fromHour, toHour: input.options.toHour, stepMin: 5)
        let slots = phase == .past ? [] : freeSlots(day: d0, busy: busy.slots, opts: options, after: phase == .today ? now : 0, minMinutes: 15, time: time)
        let freeMinutes = slots.reduce(0) { $0 + minutes($1) }
        let fits = phase == .past ? [] : fitting(slot: slots.first { minutes($0) >= 20 }, tasks: tasks, cleaning: phase == .today ? input.cleaning : [],
                                                 day: d0, now: now, time: time)
        let later = timed.filter { $0.start >= d1 }
        // 今日の残りに予定が無くても、日付が変わってすぐの予定へ今夜のうちに出るなら、それを次にする
        let next = phase == .past ? nil : dayEvents.first { $0.start > (phase == .today ? now : d0 - 1) }.map { nextOf($0) }
            ?? (phase == .today ? later.lazy.map { nextOf($0) }.first { ($0.leaveAt ?? .max) < d1 } : nil)
        let load = loadOf(dayBusy, phase: phase, now: now, time: time)
        let recap = phase == .past ? recapOf(tasks: input.tasks, day: d0, to: d1, now: now, time: time) : nil

        let focus: Focus
        switch phase {
        case .today:
            focus = todayFocus(events: timed.filter { $0.end > d0 }, tasks: tasks, fits: fits, slots: slots, now: now, dayEnd: d1, time: time)
        case .future:
            focus = futureFocus(next: next, tasks: tasks, fits: fits, day: d0, to: d1, time: time)
        case .past:
            let r = recap ?? Recap(done: 0, total: 0, workedMinutes: 0, leftIds: [])
            let detail = [dayEvents.isEmpty ? nil : "予定 \(dayEvents.count)件",
                          r.workedMinutes > 0 ? "作業 \(formatDuration(EpochMs(r.workedMinutes) * MINUTE))" : nil].compactMap { $0 }.joined(separator: "・")
            focus = Focus(kind: .recap, title: r.total == 0 ? "タスクはありませんでした" : r.leftIds.isEmpty ? "\(r.done)件をすべて終えました" : "\(r.total)件中 \(r.done)件を終えました",
                          detail: detail.isEmpty ? "予定もありませんでした" : detail,
                          reason: r.leftIds.isEmpty ? nil : "残りの\(r.leftIds.count)件は、今日へ移せます")
        }

        let prepDay = phase == .today ? d1 : d0
        let prepEnd = phase == .today ? d2 : d1
        let prep = phase == .past ? nil : prepOf(day: prepDay, to: prepEnd, events: timed, wakes: input.wakes, time: time)

        return DashboardBrief(
            day: d0, phase: phase, focus: focus, next: next, slots: slots, freeMinutes: freeMinutes, fits: fits,
            reminders: phase == .past ? [] : remindersOf(input, phase: phase, dayEvents: dayEvents, tasks: tasks, d0: d0, d1: d1, time: time),
            load: load, prep: prep,
            meals: phase == .past ? [] : mealsOf(day: d0, to: d1, events: dayEvents, tasks: input.tasks, busy: busy.slots,
                                                 wake: input.wakes.filter { $0 >= d0 && $0 < d1 }.min(), phase: phase, now: now, time: time),
            recap: recap, eventCount: dayEvents.count + allDay.count, allDayTitles: allDay.map(\.title),
            stops: stopsOf(day: d0, to: d1, events: dayEvents, later: later, tasks: tasks, now: now))
    }

    // MARK: 部品

    static func minutes(_ s: TimeSlot) -> Int { Int((s.end - s.start) / MINUTE) }

    /// 重なりとつながりを1つにまとめる
    static func merged(_ slots: [TimeSlot], from: EpochMs, to: EpochMs, joining gap: EpochMs = 0) -> [TimeSlot] {
        var out: [TimeSlot] = []
        for s in slots.map({ TimeSlot(start: max(from, $0.start), end: min(to, $0.end)) }).filter({ $0.end > $0.start }).sorted(by: { $0.start < $1.start }) {
            if let last = out.last, s.start - last.end <= gap { out[out.count - 1].end = max(last.end, s.end) } else { out.append(s) }
        }
        return out
    }

    /// 予定1つの、出発と場所
    public static func nextOf(_ o: EventOccurrence) -> Next {
        let room = o.event.classInfo?["room"]?.stringValue.flatMap { $0.isEmpty ? nil : compactRoom($0) }
        let place = o.event.placeName.flatMap { $0.isEmpty ? nil : $0 }
        return Next(ref: .event(o.id), title: o.title, start: o.start, end: o.end, leaveAt: o.departureTime, place: room ?? place, chained: Departure.leave(for: o)?.chained ?? false)
    }

    /// 空き時間のあとに何があるか（「15:00まで」「この後は空いています」）
    private static func slotReason(_ slot: TimeSlot, now: EpochMs, time: DomainTime) -> String {
        "\(time.hm(slot.end))まで、\(formatDuration(slot.end - max(now, slot.start)))空いています"
    }

    private static func todayFocus(events: [EventOccurrence], tasks: [MTTask], fits: [Fit], slots: [TimeSlot],
                                   now: EpochMs, dayEnd: EpochMs, time: DomainTime) -> Focus {
        // 時間を過ぎた朝・夜の準備は、いまからすることに出さない
        let live = tasks.filter { t in
            guard t.specType == .morning || t.isAutoNight else { return true }
            return t.status == .running || t.status == .paused || (t.plannedEnd ?? t.plannedStart ?? now) >= now
        }
        let base = nextAction(events: events, tasks: live, now: now, time: time)
        let ongoing = events.filter { $0.start <= now && $0.end > now }.min { ($0.start, $0.id) < ($1.start, $1.id) }
        let current = ongoing.map { o in
            Focus(kind: .ongoing, title: o.title, detail: "\(time.hm(o.end))まで", ref: .event(o.id), at: o.end)
        }
        func ref(_ a: NextAction) -> Ref? { a.taskId.map { .task($0) } ?? a.eventId.map { .event($0) } }
        let soon = now + 30 * MINUTE

        switch base.kind {
        case .continue:
            let t = live.first { $0.id == base.taskId }
            let over = t?.plannedEnd.map { $0 < now } ?? false
            return Focus(kind: .running, title: MorningMerge.title(base.title), detail: t?.plannedEnd.map { over ? "\(time.hm($0))に終わる予定でした" : "\(time.hm($0))までの予定" } ?? "実行中",
                         ref: ref(base), at: t?.plannedEnd)
        case .leave:
            return Focus(kind: .leave, title: MorningMerge.title(base.title), detail: base.detail, ref: ref(base), at: base.at)
        case .start where base.at == nil:
            // 授業や勤務の最中に、止めてあるタスクを勧めない
            if let current { return current }
            return Focus(kind: .resume, title: MorningMerge.title(base.title), detail: "一時停止中", ref: ref(base))
        case .start where (base.at ?? .max) <= soon:
            // 予定より前に始めるはずだったタスクは、予定が終わるまで待つ
            if let current, let o = ongoing, let at = base.at, at < o.start { return current }
            let at = base.at ?? now
            return Focus(kind: .start, title: MorningMerge.title(base.title), detail: at <= now ? "\(time.hm(at))に始める予定でした" : "\(time.hm(at))から",
                         ref: ref(base), at: at)
        case .event where ongoing != nil:
            if let current { return current }
        default: break
        }

        // 次まで時間がある：いま始められるタスクを1つ勧める
        if let slot = slots.first(where: { minutes($0) >= 20 }), slot.start <= now + 10 * MINUTE, let f = fits.first(where: { $0.kind == .task }) {
            let detail = [f.reason, "約\(f.minutes)分" + (f.guessed ? "（見積もりなし）" : "")].compactMap { $0 }.joined(separator: "・")
            return Focus(kind: .suggest, title: f.title, detail: detail, reason: slotReason(slot, now: now, time: time), ref: f.ref)
        }
        if let at = base.at, at < dayEnd, base.kind == .event || base.kind == .start {
            return Focus(kind: .upcoming, title: MorningMerge.title(base.title), detail: "\(time.hm(at))から", ref: ref(base), at: at)
        }
        return Focus(kind: .rest, title: "この後の予定はありません", detail: "ゆっくり過ごせます")
    }

    private static func futureFocus(next: Next?, tasks: [MTTask], fits: [Fit], day d0: EpochMs, to d1: EpochMs, time: DomainTime) -> Focus {
        let first = tasks.filter { !$0.isDone && !$0.isAutoMorning && !$0.isAutoNight && ($0.plannedStart.map { $0 >= d0 && $0 < d1 } ?? false) }
            .min { ($0.plannedStart ?? 0, $0.id) < ($1.plannedStart ?? 0, $1.id) }
        if let first, let at = first.plannedStart, at < (next?.start ?? .max) {
            return Focus(kind: .upcoming, title: MorningMerge.title(first.title), detail: "\(time.hm(at))から", ref: .task(first.id), at: at)
        }
        if let next {
            let detail = "\(time.hm(next.start))から" + (next.place.map { "・\($0)" } ?? "")
            return Focus(kind: .upcoming, title: next.title, detail: detail, reason: next.leaveAt.map { "\(time.hm($0))に出発" }, ref: next.ref, at: next.start)
        }
        if let f = fits.first(where: { $0.kind == .task }) {
            return Focus(kind: .suggest, title: f.title, detail: [f.reason, "約\(f.minutes)分"].compactMap { $0 }.joined(separator: "・"),
                         reason: "予定のない日です。ここに入れられます", ref: f.ref)
        }
        return Focus(kind: .rest, title: "まだ何も入っていません", detail: "休む日にも、やりたいことをする日にもできます")
    }

    /// 締切・日付の決まったものから順に、1つの空き時間へ入るだけ並べる（3つまで）
    private static func fitting(slot: TimeSlot?, tasks: [MTTask], cleaning: [CleaningPlan.Entry], day d0: EpochMs, now: EpochMs, time: DomainTime) -> [Fit] {
        guard let slot else { return [] }
        let d1 = time.addDays(d0, 1)
        let skip: Set<SpecTypeId> = [.morning, .cleaning, .belongings, .medicine, .bath, .breakfast, .lunch, .dinner, .payday]
        let open = tasks.filter { t in
            guard t.kind == .do, !t.isDone, t.status == .notStarted, t.plannedStart == nil, !t.isAutoNight else { return false }
            if let s = t.specType, skip.contains(s) { return false }
            // ほかの日に決めたものは入れない（過ぎた日のものは入れる）
            return t.onDay.map { $0 < d1 } ?? true
        }.sorted { a, b in
            let x = a.deadline ?? .max, y = b.deadline ?? .max
            if x != y { return x < y }
            let p = a.onDay != nil, q = b.onDay != nil
            if p != q { return p }
            if a.flagged != b.flagged { return a.flagged }
            return a.priority != b.priority ? a.priority > b.priority : (a.createdAt, a.id) < (b.createdAt, b.id)
        }
        var out: [Fit] = []
        var cursor = slot.start
        for t in open where out.count < 3 {
            // 0分や負の見積もりでも、少なくとも5分は使う
            let m = max(5, t.estimateMinutes ?? 30)
            guard cursor + EpochMs(m) * MINUTE <= slot.end else { continue }
            out.append(Fit(id: "task:\(t.id)", kind: .task, title: t.title, start: cursor, minutes: m, guessed: t.estimateMinutes == nil,
                           reason: t.deadline.map { deadlineText($0, now: now, time: time) } ?? (t.onDay != nil ? "この日にすると決めたもの" : t.flagged ? "フラグあり" : nil), ref: .task(t.id)))
            cursor += EpochMs(m) * MINUTE
        }
        if out.count < 3, let c = CleaningPlan.fitting(cleaning, minutes: min(30, Int((slot.end - cursor) / MINUTE))).entries.first {
            out.append(Fit(id: "cleaning:\(c.id)", kind: .cleaning, title: "\(c.areaName)の\(c.item.name)", start: cursor, minutes: c.item.planningMinutes,
                           guessed: false, reason: c.timing.label, ref: nil))
        }
        return out
    }

    static func deadlineText(_ at: EpochMs, now: EpochMs, time: DomainTime) -> String {
        if at < now { return "締切を過ぎています" }
        let d0 = time.startOfDay(now)
        if at < time.addDays(d0, 1) { return "今日 \(time.hm(at))締切" }
        if at < time.addDays(d0, 2) { return "明日 \(time.hm(at))締切" }
        return "\(time.dayLabel(at))締切"
    }

    private static func remindersOf(_ input: Input, phase: Phase, dayEvents: [EventOccurrence], tasks: [MTTask], d0: EpochMs, d1: EpochMs, time: DomainTime) -> [Reminder] {
        let now = input.now
        var out: [Reminder] = []

        // 重なり（これからの分だけ。朝・夜の自動の準備は除く。決まりは ScheduleConflicts と同じ）
        let from = phase == .today ? now : d0
        var items: [(ref: Ref, title: String, start: EpochMs, end: EpochMs)] = dayEvents.map { (ref: Ref.event($0.id), title: $0.title, start: $0.start, end: $0.end) }
        for t in tasks where !t.isDone && !t.isAutoMorning && !t.isAutoNight {
            if let s = t.plannedStart, let e = t.plannedEnd, e > s, s < d1, e > d0 { items.append((ref: Ref.task(t.id), title: t.title, start: s, end: e)) }
        }
        items = items.filter { $0.end > from }.sorted { ($0.start, $0.end, $0.title) < ($1.start, $1.end, $1.title) }
        for (i, a) in items.enumerated() where out.count < 9 {
            // 始まりの順なので、最初に重ならなくなったらその先も重ならない
            for b in items.dropFirst(i + 1).prefix(while: { $0.start < a.end }) where out.count < 9 {
                out.append(Reminder(id: "overlap:\(a.ref)-\(b.ref)", kind: .overlap, title: "\(a.title)と\(b.title)が重なっています",
                                    detail: "\(time.hm(b.start))〜\(time.hm(min(a.end, b.end)))", ref: b.ref, refs: [a.ref, b.ref]))
            }
        }

        if !input.belongings.isEmpty {
            let names = input.belongings.prefix(3).joined(separator: "・")
            out.append(Reminder(id: "belongings", kind: .belongings, title: "持ち物の確認が\(input.belongings.count)個残っています",
                                detail: input.belongings.count > 3 ? "\(names) ほか" : names, count: input.belongings.count))
        }

        if phase == .today {
            // 前の日までに終わらなかったもの（1週間まで）と、今日の時間を過ぎたもの
            let late = tasks.filter { t in
                guard t.kind == .do, !t.isDone, t.status != .running, t.specType != .morning, !t.isAutoNight else { return false }
                if let e = t.plannedEnd { return e < now && e > now - 7 * DAY }
                return t.onDay.map { $0 < d0 && $0 > d0 - 7 * DAY } ?? false
            }.sorted { ($0.plannedEnd ?? $0.onDay ?? 0, $0.id) > ($1.plannedEnd ?? $1.onDay ?? 0, $1.id) }
            if let f = late.first {
                out.append(Reminder(id: "late", kind: .late, title: late.count == 1 ? "「\(f.title)」がまだ終わっていません" : "終わっていないタスクが\(late.count)件あります",
                                    detail: late.count == 1 ? nil : late.prefix(2).map(\.title).joined(separator: "・"), ref: late.count == 1 ? .task(f.id) : nil,
                                    count: late.count, refs: late.map { .task($0.id) }))
            }
        }

        // 締切：今日は48時間以内（過ぎたものも1週間まで）、ほかの日はその日のもの
        let lo = phase == .today ? now - 7 * DAY : d0, hi = phase == .today ? now + 48 * HOUR : d1
        let due = tasks.filter { t in !t.isDone && (t.deadline.map { $0 >= lo && $0 < hi } ?? false) }
            .sorted { ($0.deadline ?? 0, $0.id) < ($1.deadline ?? 0, $1.id) }
        for t in due.prefix(12) {
            out.append(Reminder(id: "due:\(t.id)", kind: .deadline, title: t.title, detail: deadlineText(t.deadline ?? now, now: now, time: time), ref: .task(t.id)))
        }

        // 予定に書いておいたメモ（まだ終わっていない最初の2件）
        for o in dayEvents.filter({ $0.end > from && !$0.event.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }).prefix(2) {
            let line = o.event.notes.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty } ?? ""
            out.append(Reminder(id: "note:\(o.id)", kind: .note, title: "\(o.title)のメモ", detail: line, ref: .event(o.id)))
        }

        if phase == .today {
            let inbox = tasks.filter { $0.kind == .do && !$0.isDone && $0.plannedStart == nil && $0.onDay == nil }
            if !inbox.isEmpty {
                out.append(Reminder(id: "unassigned", kind: .unassigned, title: "いつするか決めていないタスクが\(inbox.count)件あります",
                                    count: inbox.count, refs: inbox.map { .task($0.id) }))
            }
        }
        return out.enumerated().sorted { ($0.element.kind.rawValue, $0.offset) < ($1.element.kind.rawValue, $1.offset) }.map(\.element)
    }

    private static func loadOf(_ spans: [TimeSlot], phase: Phase, now: EpochMs, time: DomainTime) -> Load {
        let busy = spans.reduce(0) { $0 + minutes($1) }
        let runs = merged(spans, from: .min, to: .max, joining: 14 * MINUTE)
        let longest = runs.max { ($0.end - $0.start, -$0.start) < ($1.end - $1.start, -$1.start) }
        let gaps = zip(runs, runs.dropFirst()).map { TimeSlot(start: $0.end, end: $1.start) }
            .compactMap { g -> TimeSlot? in
                guard phase == .today else { return g }
                let s = max(g.start, now)
                return g.end - s >= 15 * MINUTE ? TimeSlot(start: s, end: g.end) : nil
            }
        let rest = gaps.max { ($0.end - $0.start, -$0.start) < ($1.end - $1.start, -$1.start) }
        let long = longest.map(minutes) ?? 0
        var level: Load.Level = busy == 0 ? .free : busy < 4 * 60 ? .light : busy < 7 * 60 ? .normal : busy < 10 * 60 ? .busy : .heavy
        // 合計が少なくても、休みなしが長ければ1段上げる
        if long >= 5 * 60, level < .heavy { level = Load.Level(rawValue: level.rawValue + 1) ?? level }

        let message: String
        if phase == .past {
            message = busy == 0 ? "予定のない1日でした" : "合わせて\(formatDuration(EpochMs(busy) * MINUTE))使いました"
        } else if busy == 0 {
            message = "体を休めるのにちょうどよい日です"
        } else if let l = longest, long >= 180, phase == .future || l.end > now {
            message = "\(time.hm(l.start))から\(formatDuration(l.end - l.start))続きます" + (rest.map { "。休めるのは\(time.hm($0.start))から\(minutes($0))分です" } ?? "。前後で休みましょう")
        } else if let r = rest {
            message = "\(time.hm(r.start))から\(formatDuration(r.end - r.start))休めます"
        } else if phase == .today, let last = runs.last, last.end <= now {
            message = "今日の予定は終わりました"
        } else {
            message = "\(time.hm(runs.last?.end ?? now))には終わります"
        }
        return Load(level: level, busyMinutes: busy, longest: longest, rest: rest, spans: spans, message: message)
    }

    private static func prepOf(day: EpochMs, to end: EpochMs, events: [EventOccurrence], wakes: [EpochMs], time: DomainTime) -> Prep {
        let wake = wakes.filter { $0 >= day && $0 < end }.min()
        let first = events.first { $0.start >= day && $0.start < end }.map { nextOf($0) }
        let lastEnd = events.filter { $0.start < day && $0.end > day - 6 * HOUR }.map(\.end).max()
        let target = wake ?? first.map { $0.deadline - HOUR }
        return Prep(day: day, wake: wake, first: first, bedtime: wake.map { $0 - 7 * HOUR },
                    shortNight: target.flatMap { t in lastEnd.map { t - $0 < 8 * HOUR } } ?? false)
    }

    private static func mealsOf(day d0: EpochMs, to d1: EpochMs, events: [EventOccurrence], tasks: [MTTask], busy: [TimeSlot], wake: EpochMs?,
                                phase: Phase, now: EpochMs, time: DomainTime) -> [Meal] {
        let windows: [(type: SpecTypeId, from: EpochMs, to: EpochMs, minutes: Int)] = [
            (.breakfast, max(time.at(day: d0, hour: 6), wake ?? 0), time.at(day: d0, hour: 10), 20),
            (.lunch, time.at(day: d0, hour: 11), time.at(day: d0, hour: 14, minute: 30), 30),
            (.dinner, time.at(day: d0, hour: 17, minute: 30), time.at(day: d0, hour: 21, minute: 30), 40),
        ]
        let edge10 = time.at(day: d0, hour: 10, minute: 30), edge16 = time.at(day: d0, hour: 16)
        func kind(at t: EpochMs) -> SpecTypeId { t < edge10 ? .breakfast : t < edge16 ? .lunch : .dinner }
        return windows.map { w in
            let mine = tasks.filter { t in
                guard t.specType == w.type, !t.isArchived, !t.isCancelled, let at = t.plannedStart ?? t.onDay else { return false }
                return at >= d0 && at < d1
            }.sorted { ($0.plannedStart ?? .max, $0.id) < ($1.plannedStart ?? .max, $1.id) }
            let task = mine.first { !$0.isDone } ?? mine.first
            if let task {
                return Meal(type: w.type, title: (MealPlan.details(task)?.objectValue).flatMap(MealPlan.menu) ?? task.title, state: task.isDone ? .done : .planned(at: task.plannedStart), ref: .task(task.id))
            }
            if let o = events.first(where: { $0.event.specType == .meal && $0.start >= d0 && kind(at: $0.start) == w.type }) {
                return Meal(type: w.type, title: o.title, state: o.end <= now ? .done : .planned(at: o.start), ref: .event(o.id))
            }
            let from = phase == .today ? max(w.from, now) : w.from
            guard w.to - from >= EpochMs(w.minutes) * MINUTE else { return Meal(type: w.type, title: nil, state: phase == .today ? .passed : .tight, ref: nil) }
            // 食べる時間帯の中で、最初に入る所
            var cursor = (from + 5 * MINUTE - 1) / (5 * MINUTE) * (5 * MINUTE)
            for b in merged(busy, from: from, to: w.to) {
                if b.start - cursor >= EpochMs(w.minutes) * MINUTE { break }
                cursor = max(cursor, b.end)
            }
            let end = cursor + EpochMs(w.minutes) * MINUTE
            return Meal(type: w.type, title: nil, state: end <= w.to ? .open(TimeSlot(start: cursor, end: end)) : .tight, ref: nil)
        }
    }

    private static func recapOf(tasks: [MTTask], day d0: EpochMs, to d1: EpochMs, now: EpochMs, time: DomainTime) -> Recap {
        var done = 0, total = 0, worked: EpochMs = 0
        var left: [(at: EpochMs, id: String)] = []
        for t in tasks where !t.isCancelled {
            for iv in t.intervals { worked += max(0, min(iv.end ?? now, d1) - max(iv.start, d0)) }
            guard let at = taskAnchor(t) ?? t.onDay, at >= d0, at < d1 else { continue }
            if t.isDone { done += 1; total += 1; continue }
            // 自動で置いた朝・夜や、確認しなかったものは「残り」に数えない
            guard t.kind == .do, !t.isAutoMorning, !t.isAutoNight, t.specType != .morning, !t.isArchived else { continue }
            total += 1
            left.append((at, t.id))
        }
        return Recap(done: done, total: total, workedMinutes: Int(worked / MINUTE), leftIds: left.sorted { ($0.at, $0.id) < ($1.at, $1.id) }.map(\.id))
    }
}
