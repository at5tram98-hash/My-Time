import XCTest
@testable import MyTimeCore

final class Run106Tests: XCTestCase {
    let t0: EpochMs = 1_798_430_400_000 // 0分ちょうどの時刻
    private func task(_ spec: SpecTypeId? = nil, id: String = "t", from: Int = 0, to: Int = 60, extra: [String: JSONValue] = [:]) -> MTTask {
        var t = MTTask.make(title: "作業", now: t0 - DAY, id: id)
        t.plannedStart = t0 + EpochMs(from) * MINUTE; t.plannedEnd = t0 + EpochMs(to) * MINUTE
        var x = extra
        if let spec { x["spec"] = .object(["type": .string(spec.rawValue)]) }
        t.extra = x.isEmpty ? nil : .object(x)
        return t
    }
    private func repo(_ tasks: [MTTask], now: EpochMs) throws -> Repository {
        let r = Repository(store: InMemoryStore(), clock: { now })
        for t in tasks { try r.saveTask(t, isNew: true) }
        return r
    }

    func testEveryTypeHasAStyle() {
        for d in SPEC_DEFS {
            let s = RunStyle.of(d.id, isEvent: d.isEvent)
            XCTAssertFalse(s.doing.isEmpty || s.begin.isEmpty || s.finish.isEmpty, d.name)
            if d.isEvent { XCTAssertTrue(s.autoStart && s.autoEnd, "\(d.name)は時刻どおり") }
        }
        for s in [SpecTypeId.nap, .leisure, .breakfast, .lunch, .dinner, .bath] {
            XCTAssertEqual(RunStyle.of(s).clock, .quiet); XCTAssertTrue(task(s).isAutoStart && task(s).isAutoEnd)
        }
        for s in [SpecTypeId.assignment, .work, .workout, .chores] { XCTAssertFalse(task(s).isAutoStart || task(s).isAutoEnd) }
        XCTAssertEqual(RunStyle.scene(.nap, title: "仮眠", isEvent: false), .sleep)
        XCTAssertEqual(RunStyle.scene(.nap, title: "休憩", isEvent: false), .rest)
        XCTAssertEqual(RunStyle.scene(nil, title: "休憩", isEvent: false), .rest)
    }

    func testOwnChoiceWinsAndLockNeedsTheButton() {
        XCTAssertFalse(task(.nap, extra: ["autoStart": .bool(false)]).isAutoStart)
        XCTAssertTrue(task(.assignment, extra: ["autoEnd": .bool(true)]).isAutoEnd)
        XCTAssertFalse(task(.nap, extra: ["lockPhone": .bool(true)]).isAutoEnd)
        XCTAssertFalse(task(.morning).isAutoStart)
    }

    func testRestStartsAndEndsByItself() throws {
        var now = t0 + 10 * MINUTE
        let r = Repository(store: InMemoryStore(), clock: { now })
        try r.saveTask(task(.nap, to: 30), isNew: true)
        XCTAssertEqual(try r.autoRunTasks(now: now).started, ["t"])
        XCTAssertEqual(r.task("t")?.status, .running); XCTAssertEqual(r.task("t")?.actualStart, t0)
        now = t0 + 45 * MINUTE
        XCTAssertEqual(try r.autoRunTasks(now: now).finished, ["t"])
        XCTAssertEqual(r.task("t")?.actualEnd, t0 + 30 * MINUTE)
        XCTAssertTrue(try r.autoRunTasks(now: now).isEmpty)
    }

    func testMissedAutoTasksAreFilledOnlyForTwoDays() throws {
        let r = try repo([task(.lunch, id: "a"), task(.lunch, id: "old", from: -4 * 24 * 60, to: -4 * 24 * 60 + 30), task(.assignment, id: "m")], now: t0 + 5 * HOUR)
        let run = try r.autoRunTasks(now: t0 + 5 * HOUR)
        XCTAssertEqual(run, .init(started: [], finished: ["a"]))
        XCTAssertEqual(r.task("old")?.status, .notStarted); XCTAssertEqual(r.task("m")?.status, .notStarted)
    }

    func testAutoEndDoesNotCutATaskStartedAfterItsEnd() throws {
        let r = try repo([task(.assignment, extra: ["autoEnd": .bool(true)])], now: t0 + 2 * HOUR)
        try r.taskAction("t", .start, at: t0 + 90 * MINUTE)
        XCTAssertTrue(try r.autoRunTasks(now: t0 + 2 * HOUR).isEmpty)
        XCTAssertEqual(r.task("t")?.status, .running)
    }

    /// 13:00〜14:00 を 13:30 に始めた → 13:30〜14:30
    func testCalendarShowsTheRealTime() throws {
        var t = task(.assignment)
        XCTAssertEqual(shownSpan(t, now: t0 + 30 * MINUTE), ShownSpan(start: t0, end: t0 + HOUR, actual: false))
        t = try applyTaskAction(t, .start, at: t0 + 30 * MINUTE).task
        XCTAssertEqual(shownSpan(t, now: t0 + 40 * MINUTE), ShownSpan(start: t0 + 30 * MINUTE, end: t0 + 90 * MINUTE, actual: true))
        XCTAssertEqual(shownSpan(t, now: t0 + 100 * MINUTE)?.end, t0 + 100 * MINUTE, "過ぎたら、いままで伸びる")
        let paused = try applyTaskAction(t, .pause, at: t0 + 50 * MINUTE).task
        XCTAssertEqual(shownSpan(paused, now: t0 + 9 * HOUR)?.end, t0 + 90 * MINUTE)
        let done = try applyTaskAction(t, .finish, at: t0 + 85 * MINUTE).task
        XCTAssertEqual(shownSpan(done, now: t0 + 9 * HOUR), ShownSpan(start: t0 + 30 * MINUTE, end: t0 + 85 * MINUTE, actual: true))
    }

    func testAutomaticAndTickedTasksKeepThePlan() throws {
        let rest = try applyTaskAction(task(.nap), .start, at: t0 + 5 * MINUTE).task
        XCTAssertEqual(shownSpan(rest, now: t0 + 10 * MINUTE)?.actual, false)
        let ticked = try applyTaskAction(try applyTaskAction(task(), .start, at: t0 + 3 * HOUR).task, .finish, at: t0 + 3 * HOUR).task
        XCTAssertEqual(shownSpan(ticked, now: t0 + 4 * HOUR), ShownSpan(start: t0, end: t0 + HOUR, actual: false))
        let endsOnTime = try applyTaskAction(task(.assignment, extra: ["autoEnd": .bool(true)]), .start, at: t0 + 30 * MINUTE).task
        XCTAssertEqual(shownSpan(endsOnTime, now: t0 + 40 * MINUTE)?.end, t0 + HOUR)
    }

    func testEventActualKeepsThePlanAndOtherOccurrences() throws {
        let r = try repo([], now: t0)
        var e = MTEvent.make(title: "勉強会", calendarId: MTCalendar.selfId, start: t0, end: t0 + HOUR, now: t0, id: "e")
        e.extra = .object(["color": .string("#112233")])
        try r.saveEvent(e, isNew: true)
        try r.setEventActual(masterId: "e", originalStart: nil, EventActual(start: t0 + 30 * MINUTE))
        var saved = try XCTUnwrap(r.event("e"))
        XCTAssertEqual(saved.start, t0); XCTAssertEqual(saved.extra?["color"]?.stringValue, "#112233")
        let o = Departure.occurrence(of: saved, start: t0)
        XCTAssertEqual(shownSpan(o, now: t0 + 5 * HOUR), ShownSpan(start: t0 + 30 * MINUTE, end: t0 + 90 * MINUTE, actual: true))
        saved.setActual(EventActual(start: t0 + 30 * MINUTE, end: t0 + 70 * MINUTE), originalStart: 5)
        XCTAssertNotNil(saved.actual(originalStart: 5)); XCTAssertNil(saved.actual(originalStart: 6))
        saved.setActual(nil, originalStart: 5); saved.setActual(nil, originalStart: nil)
        XCTAssertNil(saved.extra?[MTEvent.actualsKey])
        XCTAssertThrowsError(try r.setEventActual(masterId: "e", originalStart: nil, EventActual(start: t0 + HOUR, end: t0)))
    }

    func testAxisIsUnbroken() {
        func stop(_ id: String, _ a: Int, _ b: Int?) -> DashboardBrief.Stop {
            .init(id: id, kind: .task, title: id, at: t0 + EpochMs(a) * MINUTE, end: b.map { t0 + EpochMs($0) * MINUTE }, state: .ahead, ref: .task(id))
        }
        let trip = DashboardBrief.AxisTrip(id: "x", ref: .event("x"), start: t0 + 100 * MINUTE, end: t0 + 140 * MINUTE, to: "駅", mode: .train)
        let a = DashboardBrief.axis([stop("a", 0, 60), stop("b", 30, 50), stop("c", 62, 90), stop("d", 140, 200), stop("e", 230, nil)], trips: [trip], now: t0 - 20 * MINUTE)
        XCTAssertEqual(a.map(\.id), ["gap:head", "a", "b", "c", "gap:\(t0 + 90 * MINUTE)", "trip:x", "d", "gap:\(t0 + 200 * MINUTE)", "e"])
        XCTAssertEqual(a.filter(\.overlaps).map(\.id), ["b"])
        for (x, y) in zip(a, a.dropFirst()) where !y.overlaps && !x.overlaps { XCTAssertLessThan(y.start - x.end, 5 * MINUTE) }
        XCTAssertEqual(a[1].share(at: t0 + 15 * MINUTE), 0.25)
        XCTAssertTrue(DashboardBrief.axis([], trips: []).isEmpty)
    }

    func testRestGetsNoAlarmByDefault() {
        TaskStartDefaults.settings = TaskStartSettings(alarm: true, lock: true)
        defer { TaskStartDefaults.settings = TaskStartSettings() }
        XCTAssertEqual(TaskStartDefaults.values(kind: .do, spec: .nap), TaskStartSettings())
    }
}
