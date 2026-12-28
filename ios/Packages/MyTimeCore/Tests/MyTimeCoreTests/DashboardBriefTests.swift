import XCTest
@testable import MyTimeCore

final class DashboardBriefTests: XCTestCase {
    private let time = DomainTime(timeZone: TimeZone(identifier: "Asia/Tokyo")!)
    private var day: EpochMs { time.startOfDay(1_800_000_000_000) }
    private var savedSettings = Departure.settings

    override func setUp() {
        super.setUp()
        savedSettings = Departure.settings
        Departure.settings = DepartureSettings()
        Departure.setDayProvider(time: time, nil)
    }

    override func tearDown() {
        Departure.settings = savedSettings
        Departure.setDayProvider(time: .current, nil)
        super.tearDown()
    }

    private func at(_ h: Int, _ m: Int = 0, offset: Int = 0) -> EpochMs { time.at(day: time.addDays(day, offset), hour: h, minute: m) }

    private func event(_ title: String, _ from: EpochMs, _ to: EpochMs, extra: [String: JSONValue] = [:], notes: String = "") -> EventOccurrence {
        var e = MTEvent.make(title: title, calendarId: MTCalendar.selfId, start: from, end: to, now: day, id: title)
        if !extra.isEmpty { e.extra = .object(extra) }
        e.notes = notes
        return EventOccurrence(id: title, masterId: title, originalStart: nil, event: e, start: from, end: to, title: title)
    }

    private func task(_ title: String, _ from: EpochMs? = nil, _ to: EpochMs? = nil, estimate: Int? = nil, due: EpochMs? = nil, spec: String? = nil) -> MTTask {
        var t = MTTask.make(title: title, now: day, id: title)
        t.plannedStart = from; t.plannedEnd = to; t.estimateMinutes = estimate
        if due != nil || spec != nil {
            var o: [String: JSONValue] = ["type": .string(spec ?? "assignment")]
            if let due { o["details"] = .object(["dueAt": .number(Double(due))]) }
            t.extra = .object(["spec": .object(o)])
        }
        return t
    }

    private func brief(now: EpochMs, offset: Int = 0, events: [EventOccurrence] = [], tasks: [MTTask] = [], belongings: [String] = [], wakes: [EpochMs] = []) -> DashboardBrief {
        DashboardBrief.make(.init(day: time.addDays(day, offset), now: now, events: events, tasks: tasks, belongings: belongings, wakes: wakes), time: time)
    }

    // MARK: いまやること

    func testSuggestsDeadlineTaskWhenFreeUntilNextEvent() {
        let b = brief(now: at(10), events: [event("打ち合わせ", at(13), at(14))],
                      tasks: [task("片づけ", estimate: 30), task("レポート", estimate: 60, due: at(23))])
        XCTAssertEqual(b.focus.kind, .suggest)
        XCTAssertEqual(b.focus.title, "レポート")
        XCTAssertEqual(b.focus.reason, "13:00まで、3時間空いています")
        XCTAssertEqual(b.fits.map(\.title), ["レポート", "片づけ"])
        XCTAssertEqual(b.fits.map(\.start), [at(10), at(11)])
        XCTAssertEqual(b.next?.title, "打ち合わせ")
    }

    func testRunningTaskWinsAndOngoingEventBeatsOldTask() {
        var running = task("作業", at(9), at(11)); running.status = .running; running.actualStart = at(9)
        running.intervals = [WorkInterval(start: at(9), end: nil)]
        XCTAssertEqual(brief(now: at(10), events: [event("予定", at(9, 30), at(11))], tasks: [running]).focus.kind, .running)

        // 予定の前に始めるはずだったタスクは、予定の最中には勧めない
        let b = brief(now: at(10), events: [event("授業", at(9, 30), at(11))], tasks: [task("朝の課題", at(8), at(9))])
        XCTAssertEqual(b.focus.kind, .ongoing)
        XCTAssertEqual(b.focus.title, "授業")
        // 予定の中で始めると決めたものは出す
        XCTAssertEqual(brief(now: at(10), events: [event("授業", at(9, 30), at(11))], tasks: [task("メモ", at(10), at(10, 20))]).focus.kind, .start)
    }

    func testDepartureMarginOnlyWithPlace() {
        let place: [String: JSONValue] = ["place": .object(["name": .string("駅前")]), "travelMinutes": .number(40)]
        let b = brief(now: at(8), events: [event("待ち合わせ", at(12), at(13), extra: place)])
        XCTAssertEqual(b.next?.leaveAt, at(11, 20))
        XCTAssertEqual(b.next?.deadline, at(11, 20))
        XCTAssertNil(brief(now: at(8), events: [event("家の用事", at(12), at(13))]).next?.leaveAt)
    }

    func testEmptyDayStillHelps() {
        let b = brief(now: at(20))
        XCTAssertEqual(b.focus.kind, .rest)
        XCTAssertEqual(b.load.level, .free)
        XCTAssertEqual(b.freeMinutes, 180)
        XCTAssertEqual(b.meals.map(\.state), [.passed, .passed, .open(TimeSlot(start: at(20), end: at(20, 40)))])
    }

    // MARK: 空き・重なり・負担

    func testFreeTimeExcludesBusyAndPast() {
        let b = brief(now: at(12), events: [event("A", at(9), at(10)), event("B", at(15), at(17))])
        XCTAssertEqual(b.slots, [TimeSlot(start: at(12), end: at(15)), TimeSlot(start: at(17), end: at(23))])
        XCTAssertEqual(b.freeMinutes, 9 * 60)
    }

    func testRemindersOrderAndContent() {
        let events = [event("A", at(13), at(15)), event("B", at(14), at(16), notes: "\n学生証を見せる\n2階")]
        let b = brief(now: at(10), events: events, tasks: [task("昨日の分", at(9, offset: -1), at(10, offset: -1)), task("提出", due: at(9, offset: 1))],
                      belongings: ["財布", "鍵", "傘", "PC"])
        XCTAssertEqual(b.reminders.map(\.kind), [.overlap, .belongings, .late, .deadline, .note, .unassigned])
        XCTAssertEqual(b.reminders[0].detail, "14:00〜15:00")
        XCTAssertEqual(b.reminders[1].detail, "財布・鍵・傘 ほか")
        XCTAssertEqual(b.reminders[3].detail, "明日 9:00締切")
        XCTAssertEqual(b.reminders[4].detail, "学生証を見せる")
        // もう終わった重なりは出さない
        XCTAssertFalse(brief(now: at(17), events: events).reminders.contains { $0.kind == .overlap })
        // 端が接するだけなら重なりではない
        XCTAssertFalse(brief(now: at(8), events: [event("A", at(9), at(10)), event("B", at(10), at(11))]).reminders.contains { $0.kind == .overlap })
    }

    func testLoadCountsOverlapOnceAndFindsRest() {
        let b = brief(now: at(6), events: [event("A", at(9), at(12)), event("B", at(11), at(13)), event("C", at(14), at(18))])
        XCTAssertEqual(b.load.busyMinutes, 8 * 60)
        XCTAssertEqual(b.load.level, .busy)
        XCTAssertEqual(b.load.rest, TimeSlot(start: at(13), end: at(14)))
        XCTAssertEqual(b.load.spans.count, 2)
        // 10分の間は休みに数えない
        let c = brief(now: at(6), events: [event("A", at(9), at(12)), event("B", at(12, 10), at(15))])
        XCTAssertEqual(c.load.longest, TimeSlot(start: at(9), end: at(15)))
        XCTAssertNil(c.load.rest)
    }

    // MARK: 食事・朝の準備

    func testMealsUsePlanThenFreeWindow() {
        let b = brief(now: at(7), events: [event("授業", at(11), at(12, 45))], tasks: [task("カレー", at(19), at(19, 40), spec: "dinner")])
        XCTAssertEqual(b.meals.map(\.type), [.breakfast, .lunch, .dinner])
        XCTAssertEqual(b.meals[1].state, .open(TimeSlot(start: at(12, 45), end: at(13, 15))))
        XCTAssertEqual(b.meals[2].state, .planned(at: at(19)))
        XCTAssertEqual(b.meals[2].title, "カレー")
        XCTAssertEqual(brief(now: at(7), events: [event("勤務", at(10), at(15))]).meals[1].state, .tight)
    }

    func testPrepLooksAtTomorrowToday() {
        let events = [event("夜勤", at(18), at(23, 30)), event("授業", at(9, offset: 1), at(10, offset: 1))]
        let b = brief(now: at(17), events: events, wakes: [at(6, 30), at(7, offset: 1)])
        XCTAssertEqual(b.prep?.wake, at(7, offset: 1))
        XCTAssertEqual(b.prep?.first?.title, "授業")
        XCTAssertEqual(b.prep?.bedtime, at(0, offset: 1))
        XCTAssertEqual(b.prep?.shortNight, true)
        XCTAssertEqual(b.eventCount, 1)
    }

    // MARK: ほかの日

    func testFutureDayShowsFirstThing() {
        let b = brief(now: at(10), offset: 1, events: [event("授業", at(9, offset: 1), at(10, offset: 1))], wakes: [at(7, offset: 1)])
        XCTAssertEqual(b.phase, .future)
        XCTAssertEqual(b.focus.kind, .upcoming)
        XCTAssertEqual(b.focus.title, "授業")
        XCTAssertEqual(b.prep?.day, at(0, offset: 1))
        XCTAssertEqual(b.prep?.wake, at(7, offset: 1))
        // 1日ぶんの空きを、時刻の途中からにしない
        XCTAssertEqual(b.slots.first?.start, at(7, offset: 1))
    }

    func testPastDayIsRecap() {
        var done = task("A", at(9, offset: -1), at(10, offset: -1)); done.status = .done
        done.intervals = [WorkInterval(start: at(9, offset: -1), end: at(9, 45, offset: -1))]
        let left = task("B", at(11, offset: -1), at(12, offset: -1))
        let b = brief(now: at(10), offset: -1, events: [event("予定", at(13, offset: -1), at(14, offset: -1))], tasks: [done, left])
        XCTAssertEqual(b.phase, .past)
        XCTAssertEqual(b.recap, DashboardBrief.Recap(done: 1, total: 2, workedMinutes: 45, leftIds: ["B"]))
        XCTAssertEqual(b.focus.kind, .recap)
        XCTAssertTrue(b.slots.isEmpty && b.fits.isEmpty && b.meals.isEmpty && b.reminders.isEmpty)
        XCTAssertNil(b.prep)
        XCTAssertNil(b.next)
    }

    // MARK: 10.5 今日の流れ（停留所）

    private let place: [String: JSONValue] = ["place": .object(["name": .string("駅前")]), "travelMinutes": .number(40)]

    func testStopsAreInOrderWithDepartureAndState() {
        var done = task("洗濯", at(8), at(8, 30)); done.status = .done
        let b = brief(now: at(10), events: [event("授業", at(9), at(10, 30)), event("待ち合わせ", at(13), at(14), extra: place)],
                      tasks: [done, task("昼", at(12), at(12, 30), spec: "lunch"), task("返却", at(9), at(9, 30))])
        XCTAssertEqual(b.stops.map(\.title), ["洗濯", "授業", "返却", "昼", "出発", "待ち合わせ"])
        XCTAssertEqual(b.stops.map(\.state), [.done, .current, .late, .ahead, .ahead, .ahead])
        XCTAssertEqual(b.stops.map(\.kind), [.task, .event, .task, .meal, .departure, .event])
        XCTAssertEqual(b.stops[4].at, at(12, 20))
        XCTAssertEqual(b.stops[4].place, "駅前")
        let w = DashboardBrief.routeWindow(b.stops, phase: .today, limit: 2)
        XCTAssertEqual(w.current?.title, "授業")
        XCTAssertEqual(w.stops.map(\.title), ["昼", "出発"])
        XCTAssertEqual(w.rest, 1)
    }

    func testRunningTaskIsTheCurrentStop() {
        var run = task("作業", at(9, 30), at(11)); run.status = .running
        let b = brief(now: at(10), events: [event("予定", at(9), at(12))], tasks: [run, task("取り消し", at(15), at(16))])
        let w = DashboardBrief.routeWindow(b.stops, phase: .today)
        XCTAssertEqual(w.current?.title, "作業")
        XCTAssertEqual(w.stops.map(\.title), ["予定", "取り消し"])
        XCTAssertTrue(brief(now: at(10)).stops.isEmpty)
        // ほかの日は始まりから
        XCTAssertNil(DashboardBrief.routeWindow(b.stops, phase: .future).current)
    }

    /// 日付が変わってすぐの予定へ、今夜のうちに出る
    func testLeavingTonightForAnEventAfterMidnight() {
        let events = [event("夜行バス", at(0, 30, offset: 1), at(6, offset: 1), extra: place), event("授業", at(9, offset: 1), at(10, offset: 1))]
        let b = brief(now: at(21), events: events)
        XCTAssertEqual(b.stops.map(\.kind), [.departure])
        XCTAssertEqual(b.stops.first?.at, at(23, 50))
        XCTAssertEqual(b.next?.title, "夜行バス")
        XCTAssertEqual(b.next?.leaveAt, at(23, 50))
        XCTAssertEqual(b.eventCount, 0)
        // 次の日に出る予定は、今日の流れにも「次」にも出さない
        let later = brief(now: at(21), events: [events[1]])
        XCTAssertTrue(later.stops.isEmpty)
        XCTAssertNil(later.next)
    }

    /// 0時すぎに「食べた」を記録しても、その日の食事になる
    func testEatenSlotStaysInTheDay() {
        XCTAssertEqual(DashboardBrief.eatenSlot(.breakfast, day: day, now: at(0, 10), time: time), TimeSlot(start: at(0), end: at(0, 10)))
        XCTAssertEqual(DashboardBrief.eatenSlot(.breakfast, day: day, now: at(0), time: time), TimeSlot(start: at(0), end: at(0, 1)))
    }

    func testReminderGroupsCountEveryItem() {
        let b = brief(now: at(10), tasks: [task("昨日1", at(9, offset: -1), at(10, offset: -1)), task("昨日2", at(9, offset: -1), at(10, offset: -1)), task("未定")],
                      belongings: ["財布", "鍵", "傘", "PC"])
        let g = DashboardBrief.groups(b.reminders)
        XCTAssertEqual(g.map(\.kind), [.belongings, .late, .unassigned])
        XCTAssertEqual(g.map(\.count), [4, 2, 1])
        XCTAssertEqual(Set(g[1].items[0].refs), [.task("昨日1"), .task("昨日2")])
    }

    // MARK: 10.5 家を出るまで

    func testLeaveTimelineFillsUntilArrival() {
        let t = DashboardBrief.leaveTimeline(from: at(8), leaveAt: at(11), arriveAt: at(11, 40), prep: TimeSlot(start: at(10, 30), end: at(10, 50)))
        XCTAssertEqual(t.segments.map(\.part), [.free, .prep, .margin, .travel])
        XCTAssertEqual(t.segments.map(\.minutes), [150, 20, 10, 40])
        XCTAssertTrue(t.departs)
        XCTAssertEqual(t.shares(minimum: 0.1).reduce(0, +), 1, accuracy: 0.0001)
        XCTAssertTrue(t.shares(minimum: 0.1).allSatisfy { $0 >= 0.1 - 0.0001 })
    }

    func testLeaveTimelineWhenPreparingLateOrStaying() {
        // 準備の途中：自由な時間は無く、準備は残りの分だけ
        let t = DashboardBrief.leaveTimeline(from: at(10, 40), leaveAt: at(11), arriveAt: at(11, 40), prep: TimeSlot(start: at(10, 30), end: at(10, 50)))
        XCTAssertEqual(t.segments.map(\.minutes), [10, 10, 40])
        // 出発を過ぎた：移動の残りだけ
        XCTAssertEqual(DashboardBrief.leaveTimeline(from: at(11, 10), leaveAt: at(11), arriveAt: at(11, 40), prep: nil).segments.map(\.minutes), [30])
        // 家での予定：準備も移動も出さない
        let home = DashboardBrief.leaveTimeline(from: at(8), leaveAt: nil, arriveAt: at(9), prep: TimeSlot(start: at(8, 30), end: at(8, 40)))
        XCTAssertFalse(home.departs)
        XCTAssertEqual(home.segments.map(\.part), [.free])
        // もう始まっている
        XCTAssertTrue(DashboardBrief.leaveTimeline(from: at(12), leaveAt: at(11), arriveAt: at(11, 40), prep: nil).segments.isEmpty)
        XCTAssertTrue(DashboardBrief.leaveTimeline(from: at(12), leaveAt: at(11), arriveAt: at(11, 40), prep: nil).shares().isEmpty)
    }

    // MARK: 10.5 食事・夜・給料・並び

    func testQuickMealSlotAndTask() {
        let free = brief(now: at(7)).meals
        XCTAssertEqual(DashboardBrief.quickSlot(free[1], day: day, now: at(7), time: time), TimeSlot(start: at(11), end: at(11, 30)))
        let tight = brief(now: at(12, 2), events: [event("勤務", at(10), at(15))]).meals[1]
        XCTAssertEqual(DashboardBrief.quickSlot(tight, day: day, now: at(12, 2), time: time), TimeSlot(start: at(12, 5), end: at(12, 35)))
        XCTAssertNil(DashboardBrief.quickSlot(brief(now: at(20)).meals[0], day: day, now: at(20), time: time))
        let t = DashboardBrief.mealTask(.lunch, slot: TimeSlot(start: at(12), end: at(12, 30)), menu: " うどん ", now: at(7), id: "m")
        XCTAssertEqual(t.specType, .lunch)
        XCTAssertEqual(brief(now: at(7), tasks: [t]).meals[1].state, .planned(at: at(12)))
        XCTAssertEqual(brief(now: at(7), tasks: [t]).meals[1].title, "うどん")
        // 食べた記録は、いまより後に終わらない
        XCTAssertEqual(DashboardBrief.eatenSlot(.dinner, day: day, now: at(18), time: time), TimeSlot(start: at(17, 20), end: at(18)))
        XCTAssertEqual(DashboardBrief.eatenSlot(.breakfast, day: day, now: at(18), time: time), TimeSlot(start: at(8), end: at(8, 20)))
    }

    func testNightBand() {
        let b = brief(now: at(17), events: [event("授業", at(9, offset: 1), at(10, offset: 1), extra: place)], wakes: [at(7, offset: 1)])
        let band = b.prep.flatMap(DashboardBrief.nightBand)
        XCTAssertEqual(band?.from, at(23))
        XCTAssertEqual(band?.to, at(9, 30, offset: 1))
        XCTAssertEqual(band?.leave, at(8, 20, offset: 1))
        XCTAssertEqual(band?.position(at(23)), 0)
        XCTAssertNil(brief(now: at(17)).prep.flatMap(DashboardBrief.nightBand))
    }

    func testPayWeeksCoverTheMonth() {
        let now = time.at(day: day, hour: 12)
        let weeks = DashboardBrief.payWeeks([(start: now - 5 * HOUR, end: now - HOUR, yen: 4_000), (start: now + HOUR, end: now + 3 * HOUR, yen: 2_000),
                                            (start: now + 60 * DAY, end: now + 60 * DAY + HOUR, yen: 9_999)], monthOf: now, time: time)
        XCTAssertTrue((4...6).contains(weeks.count))
        XCTAssertEqual(weeks.map(\.done).reduce(0, +), 4_000)
        XCTAssertEqual(weeks.map(\.planned).reduce(0, +), 2_000)
        XCTAssertTrue(weeks.dropFirst().allSatisfy { time.weekday($0.start) == 0 })
    }

    func testProgressSkipsCancelledAndCountsEvents() {
        var done = task("A"); done.status = .done
        var off = task("B"); off.extra = .object(["cancelled": .bool(true)])
        let p = DashboardBrief.progress(tasks: [done, off, task("C")], events: [event("前", at(8), at(9)), event("後", at(12), at(13))], now: at(10))
        XCTAssertEqual(p, DashboardBrief.Progress(tasksDone: 1, tasksTotal: 2, eventsDone: 1, eventsTotal: 2))
        XCTAssertEqual(DashboardBrief.Progress().taskShare, 0)
    }

    func testHomeLayoutKeepsNewCardsAndMoves() {
        let all = ["a", "b", "c", "d"]
        XCTAssertEqual(HomeLayout().arranged(all), all)
        // 知らないカードと重なりは捨てる。a は手前が無いので先頭へ、c は b のすぐ後へ
        XCTAssertEqual(HomeLayout(order: ["d", "b", "old", "b"]).arranged(all), ["a", "d", "b", "c"])
        var l = HomeLayout(raw: "こわれた値")
        XCTAssertEqual(l, HomeLayout())
        // 見えていない b をとばして、c を a の上へ
        l.setHidden("b", true)
        l.move("c", by: -1, shown: ["a", "c", "d"], defaults: all)
        XCTAssertEqual(l.visible(all, available: Set(all)), ["c", "a", "d"])
        l.move("c", by: -1, shown: ["c", "a", "d"], defaults: all)
        XCTAssertEqual(l.arranged(all).first, "c")
        XCTAssertEqual(HomeLayout(raw: l.raw), l)
        l.setHidden("b", false)
        XCTAssertTrue(l.visible(all, available: Set(all)).contains("b"))
    }
}
