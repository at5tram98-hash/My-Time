import XCTest
@testable import MyTimeCore

final class MorningAutoTests: XCTestCase {
    let time = DomainTime(timeZone: TimeZone(identifier: "Asia/Tokyo")!)
    let now: EpochMs = 1_794_793_200_000
    var store: InMemoryStore!
    var repo: Repository!
    var day: EpochMs { time.addDays(time.startOfDay(now), 1) }
    func at(_ hour: Int, _ minute: Int = 0) -> EpochMs { time.at(day: day, hour: hour, minute: minute) }
    override func setUp() {
        store = InMemoryStore(); repo = Repository(store: store, clock: { [unowned self] in now })
        try? repo.ensureDefaults()
    }
    func events() -> [EventOccurrence] { expandAll(repo.events(), from: time.addDays(day, -1), to: time.addDays(day, 1), time: time) }
    @discardableResult func event(_ id: String = "event", start: EpochMs? = nil, travel: Int? = 10) throws -> MTEvent {
        let start = start ?? at(10)
        var event = MTEvent.make(title: "授業", calendarId: MTCalendar.selfId, start: start, end: start + HOUR, now: now, id: id)
        if let travel { event.extra = .object(["place": .object(["name": "大学".json]), "travelMinutes": .number(Double(travel))]) }
        try repo.saveEvent(event, isNew: true); return event
    }
    @discardableResult func task(_ id: String = "task", start: EpochMs? = nil, travel: Int = 10) throws -> MTTask {
        var task = MTTask.make(title: "提出", now: now, id: id)
        task.plannedStart = start ?? at(10); task.plannedEnd = task.plannedStart! + HOUR
        task.extra = .object(["place": .object(["name": "大学".json]), "travelMinutes": .number(Double(travel))])
        try repo.saveTask(task, isNew: true); return task
    }
    func planning(prep: Int = 20, buffer: Int = 3, unknown: Int = 0) -> MorningPlanningResult {
        MorningAuto.planning(day: day, events: events(), tasks: repo.tasks(), prepMinutes: prep,
                             unknownSteps: unknown, bufferMinutes: buffer, time: time)
    }
    func auto() -> MTTask? { repo.tasks().first(where: \.isAutoMorning) }

    func testMR01EventAndTaskUseSameFormulaAndAlarm() throws {
        try event()
        let eventPlan = try XCTUnwrap(planning().plan)
        XCTAssertEqual(eventPlan.start, at(9, 25)); XCTAssertEqual(eventPlan.end, at(9, 45))
        XCTAssertEqual(eventPlan.leaveAt, at(9, 50))
        let alarms = MorningAuto.wakeAlarms(plans: [eventPlan], now: now, time: time)
        XCTAssertEqual(alarms.map(\.at), [at(9, 10), at(9, 25)])
        try repo.deleteEvent("event"); try task()
        let taskPlan = try XCTUnwrap(planning().plan)
        XCTAssertEqual(taskPlan.start, eventPlan.start); XCTAssertEqual(taskPlan.end, eventPlan.end)
        XCTAssertEqual(taskPlan.anchor.kind, .task)
        try repo.autoPlaceMorning(day: day, events: events(), minutes: 20, bufferMinutes: 3, time: time)
        XCTAssertEqual(auto()?.plannedStart, alarms.last?.at)
    }

    func testMR02RecomputeKeepsOneTaskAndChangesAlarmKeys() throws {
        try event()
        try repo.autoPlaceMorning(day: day, events: events(), minutes: 20, bufferMinutes: 3, time: time)
        let oldID = auto()?.id
        let oldKeys = MorningAuto.wakeAlarms(plans: [try XCTUnwrap(planning().plan)], now: now, time: time).map(\.key)
        try repo.moveEvent("event", newStart: at(10, 30))
        try repo.autoPlaceMorning(day: day, events: events(), minutes: 20, bufferMinutes: 3, time: time)
        XCTAssertEqual(auto()?.plannedStart, at(9, 55)); XCTAssertEqual(auto()?.plannedEnd, at(10, 15))
        XCTAssertEqual(auto()?.id, oldID)
        XCTAssertNil(try repo.autoPlaceMorning(day: day, events: events(), minutes: 20, bufferMinutes: 3, time: time))
        XCTAssertEqual(repo.tasks().filter(\.isAutoMorning).count, 1)
        let newKeys = MorningAuto.wakeAlarms(plans: [try XCTUnwrap(planning().plan)], now: now, time: time).map(\.key)
        XCTAssertTrue(Set(oldKeys).isDisjoint(with: newKeys))
    }

    func testMR03ManualStartAndEndEditsArePreserved() throws {
        try event()
        try repo.autoPlaceMorning(day: day, events: events(), minutes: 20, bufferMinutes: 3, time: time)
        var fixed = try XCTUnwrap(auto()); fixed.plannedEnd = at(9, 44)
        try repo.saveTask(fixed, isNew: false)
        try repo.moveEvent("event", newStart: at(11))
        try repo.autoPlaceMorning(day: day, events: events(), minutes: 20, bufferMinutes: 3, time: time)
        XCTAssertEqual(auto()?.plannedEnd, at(9, 44)); XCTAssertEqual(auto()?.plannedStart, at(9, 25))
        try repo.deleteEvent("event")
        try repo.autoPlaceMorning(day: day, events: [], minutes: 20, bufferMinutes: 3, time: time)
        XCTAssertEqual(auto()?.id, fixed.id, "基準が消えても本人が調整した朝は消さない")
    }

    func testDeletedAnchorRemovesOnlyEditableGeneratedMorningAndUserDeleteSkipsDay() throws {
        try event(); try repo.autoPlaceMorning(day: day, events: events(), minutes: 20, time: time)
        try repo.deleteEvent("event")
        try repo.autoPlaceMorning(day: day, events: [], minutes: 20, time: time)
        XCTAssertNil(auto())
        try task(); try repo.autoPlaceMorning(day: day, events: [], minutes: 20, time: time)
        try repo.deleteTask(try XCTUnwrap(auto()).id)
        try repo.autoPlaceMorning(day: day, events: [], minutes: 20, time: time)
        XCTAssertNil(auto())
    }

    func testTaskAnchorsIgnoreCompletedUntimedAllDayAndMorning() throws {
        var done = try task("done", start: at(7)); done.status = .done; try repo.saveTask(done, isNew: false)
        var allDay = try task("all-day", start: at(8)); allDay.extra = .object(["allDay": .bool(true)]); try repo.saveTask(allDay, isNew: false)
        var morning = try task("morning", start: at(6)); morning.extra = .object(["spec": .object(["type": "morning".json])]); try repo.saveTask(morning, isNew: false)
        try repo.saveTask(MTTask.make(title: "未割当", now: now, id: "untimed"), isNew: true)
        try task("eligible", start: at(10))
        XCTAssertEqual(planning().plan?.anchor.id, "task:eligible")
    }

    func testStableAnchorTiesDoNotDependOnStorageOrder() throws {
        try task("b"); try task("a")
        let tasks = repo.tasks()
        let first = MorningAuto.candidates(day: day, events: [], tasks: tasks, time: time)
        let reversed = MorningAuto.candidates(day: day, events: [], tasks: Array(tasks.reversed()), time: time)
        XCTAssertEqual(first, reversed); XCTAssertEqual(first.first?.id, "task:a")
    }

    func testUnknownTimesAndPreviousDayConflictDoNotPretendToReserve() throws {
        var first = try event(travel: nil)
        first.extra = .object(["place": .object(["name": "大学".json])]); try repo.saveEvent(first, isNew: false)
        XCTAssertEqual(planning().issue, .unknownTravel)
        first.extra = .object(["place": .object(["name": "大学".json]), "travelMinutes": .number(10)]); try repo.saveEvent(first, isNew: false)
        XCTAssertEqual(planning(unknown: 1).issue, .unknownPreparation)
        let overnight = MTEvent.make(title: "夜間勤務", calendarId: MTCalendar.selfId,
                                    start: time.at(day: time.addDays(day, -1), hour: 23), end: at(9, 30), now: now, id: "overnight")
        try repo.saveEvent(overnight, isNew: true)
        XCTAssertEqual(planning().issue, .conflict)
        XCTAssertNil(try repo.autoPlaceMorning(day: day, events: events(), minutes: 20, bufferMinutes: 3, time: time))
    }

    func testHomeTaskDoesNotInventTravelAndPreparationIsNotTruncated() throws {
        // 家でやるタスクだけの日は、朝の準備も起床アラームも勝手に置かない
        var home = MTTask.make(title: "洗濯", now: now, id: "home")
        home.plannedStart = at(8); home.plannedEnd = at(9)
        home.extra = .object(["travelMinutes": .number(30)])
        try repo.saveTask(home, isNew: true)
        XCTAssertEqual(planning().issue, .noAnchor)
        XCTAssertEqual(MorningAuto.candidates(day: day, events: [], tasks: repo.tasks(), time: time).first?.travelMinutes, 0)
        try repo.deleteTask("home")
        try task(travel: 0)
        XCTAssertEqual(planning().plan?.start, at(9, 35))
        XCTAssertEqual(planning(prep: 300, buffer: 0).plan?.start, at(4, 58))
        try repo.moveTask("task", newStart: at(5))
        XCTAssertEqual(planning(prep: 60).issue, .tooEarly)
    }

    func testUneditedDuplicatesAreReconciledButManualMorningIsNotOverwritten() throws {
        try event(); try repo.autoPlaceMorning(day: day, events: events(), minutes: 20, time: time)
        var duplicate = try XCTUnwrap(auto()); duplicate.id = "duplicate"; try repo.saveTask(duplicate, isNew: true)
        try repo.autoPlaceMorning(day: day, events: events(), minutes: 20, time: time)
        XCTAssertEqual(repo.tasks().filter(\.isAutoMorning).count, 1)
        var manual = MTTask.make(title: "身支度", now: now, id: "manual")
        manual.plannedStart = at(8); manual.plannedEnd = at(9)
        manual.extra = .object(["spec": .object(["type": "morning".json])])
        try repo.saveTask(manual, isNew: true)
        try repo.autoPlaceMorning(day: day, events: events(), minutes: 20, time: time)
        XCTAssertNil(auto()); XCTAssertEqual(repo.task("manual")?.plannedStart, at(8))
    }

    func testLegacyAutoMigrationPreservesPossiblyManualPosition() throws {
        var legacy = MTTask.make(title: "朝", now: now, id: "legacy")
        legacy.plannedStart = at(7); legacy.plannedEnd = at(8)
        legacy.extra = .object(["autoMorning": "2026-11-17".json, "spec": .object(["type": "morning".json])])
        try repo.saveTask(legacy, isNew: true); try event()
        XCTAssertTrue(try repo.preserveLegacyAutoMornings(time: time))
        try repo.autoPlaceMorning(day: day, events: events(), minutes: 20, time: time)
        XCTAssertEqual(repo.task("legacy")?.plannedStart, at(7)); XCTAssertEqual(repo.tasks().filter(\.isAutoMorning).count, 1)
        XCTAssertFalse(try repo.preserveLegacyAutoMornings(time: time))
    }

    func testAutomaticAlarmsDoNotRemoveManualAlarmsNamedAutomatic() {
        var routine = MorningRoutine.template()
        routine.alarms = [MorningAlarm(id: "user", hour: 6, minute: 0, label: "自動車の出発"),
                          MorningAlarm(id: "auto-wake-1", hour: 5, minute: 0, label: "自動・1つ目")]
        XCTAssertEqual(MorningAuto.removeLegacyAutoAlarms(routine).alarms.map(\.id), ["user"])
        let applied = MorningAuto.applyWakeAlarms(routine, wakeMinute: 8 * 60, weekday: 2)
        XCTAssertEqual(applied.alarms.first?.id, "user")
        XCTAssertEqual(applied.alarms.first?.enabled, true)
    }
    /// 出発を変えたら、手で動かした自動の朝も、新しい出発に合わせて置き直す
    func testReleaseAutoMorningFollowsNewDeparture() throws {
        var e = try event(travel: 10)
        let placed = try XCTUnwrap(repo.autoPlaceMorning(day: day, events: events(), minutes: 30, time: time))
        // 手で15分早める
        var moved = placed; moved.plannedStart = placed.plannedStart! - 15 * MINUTE; moved.plannedEnd = placed.plannedEnd! - 15 * MINUTE
        try repo.saveTask(moved, isNew: false)
        // 出発を早める（移動40分）
        e.extra = .object(["place": .object(["name": "大学".json]), "travelMinutes": .number(40)]); try repo.saveEvent(e, isNew: false)
        _ = try repo.autoPlaceMorning(day: day, events: events(), minutes: 30, time: time)
        XCTAssertEqual(repo.task(placed.id)?.plannedStart, moved.plannedStart, "手で動かしたものは、そのまま")
        XCTAssertTrue(try repo.releaseAutoMorning(day: day, time: time))
        let again = try XCTUnwrap(repo.autoPlaceMorning(day: day, events: events(), minutes: 30, time: time))
        // 10:00 − 移動40 − 持ち物 − 準備30
        XCTAssertEqual(again.plannedEnd, at(10) - EpochMs(40 + MorningAuto.belongingsMinutes) * MINUTE)
    }
}

final class MorningForecastTests: XCTestCase {
    func testPausedAndOverrunningForecastsUseRemainingWork() {
        let steps = [MorningStep(id: "a", name: "洗顔", group: "", plannedMinutes: 4), MorningStep(id: "b", name: "着替え", group: "", plannedMinutes: 5)]
        let routine = MorningRoutine(steps: steps)
        var run = MorningRun(startedAt: 0, steps: steps)
        XCTAssertEqual(routine.forecast(run: run, now: 2 * MINUTE).estimatedFinishAt, 9 * MINUTE)
        XCTAssertEqual(routine.forecast(run: run, now: 6 * MINUTE).estimatedFinishAt, 11 * MINUTE, "超過した現在工程を負の残り時間にしない")
        run.pause(now: 2 * MINUTE)
        let paused = routine.forecast(run: run, now: 10 * MINUTE)
        XCTAssertEqual(paused.remainingMs, 7 * MINUTE); XCTAssertNil(paused.estimatedFinishAt)
        run.resume(now: 12 * MINUTE)
        XCTAssertEqual(routine.forecast(run: run, now: 12 * MINUTE).estimatedFinishAt, 19 * MINUTE)
    }

    func testUnknownZeroAndDayBoundaryForecasts() {
        let step = MorningStep(id: "a", name: "準備", group: "", plannedMinutes: 20)
        let routine = MorningRoutine(steps: [step])
        XCTAssertEqual(routine.forecast(now: 0, plannedStart: DAY - 10 * MINUTE).estimatedFinishAt, DAY + 10 * MINUTE)
        XCTAssertEqual(MorningRoutine(steps: []).forecast(now: 42).remainingMs, 0)
        XCTAssertNil(MorningRoutine.template().forecast(now: 0).estimatedFinishAt)
    }

    func testStaleRunNeverGetsAnInventedFinishTimestamp() {
        var routine = MorningRoutine(steps: [MorningStep(id: "a", name: "準備", group: "", plannedMinutes: 20)])
        routine.active = MorningRun(id: "run", startedAt: 0, steps: routine.steps)
        XCTAssertTrue(routine.active!.needsReview(now: 25 * HOUR))
        XCTAssertFalse(routine.closeStale(now: 25 * HOUR))
        XCTAssertNil(routine.active?.finishedAt); XCTAssertTrue(routine.history.isEmpty)
    }
}
