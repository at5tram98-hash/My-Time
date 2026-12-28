import XCTest
@testable import MyTimeCore

final class TaskExperienceTests: XCTestCase {
    private let base: EpochMs = 1_800_000_000_000

    func testPlanned1220Actual1224To1249Keeps25Minutes() throws {
        var task = MTTask.make(title: "課題", now: base, id: "task")
        task.plannedStart = base; task.plannedEnd = base + 20 * MINUTE
        task = try applyTaskAction(task, .start, at: base + 4 * MINUTE).task
        task = try applyTaskAction(task, .finish, at: base + 29 * MINUTE).task
        let spans = taskTimeSpans(task, now: base + HOUR)
        XCTAssertEqual(spans[0].start, base)
        XCTAssertEqual(spans[0].end, base + 20 * MINUTE)
        XCTAssertEqual(spans[1].start, base + 4 * MINUTE)
        XCTAssertEqual(spans[1].end - spans[1].start, 25 * MINUTE)
        XCTAssertEqual(workedMs(task, at: base + HOUR), 25 * MINUTE)
    }

    func testUnstartedOverdueTaskDoesNotGainActualTime() {
        var task = MTTask.make(title: "未着手", now: base)
        task.plannedStart = base; task.plannedEnd = base + 10 * MINUTE
        let spans = taskTimeSpans(task, now: base + 2 * HOUR)
        XCTAssertEqual(spans.count, 1)
        XCTAssertEqual(spans[0].end, base + 10 * MINUTE)
    }

    func testRunningWithoutPlanAndPausedAcrossMidnightUseRecordedTime() throws {
        var task = MTTask.make(title: "計画なし", now: base)
        task = try applyTaskAction(task, .start, at: base).task
        XCTAssertEqual(taskTimeSpans(task, now: base + 30 * HOUR).first?.end, base + 30 * HOUR)
        task = try applyTaskAction(task, .pause, at: base + 30 * HOUR).task
        XCTAssertEqual(taskTimeSpans(task, now: base + 40 * HOUR).first?.end, base + 30 * HOUR)
        XCTAssertNil(task.actualEnd)
    }

    func testCorrectActualStartPersistsAndPreservesPlannedTimesAndPauses() throws {
        let store = InMemoryStore()
        let repo = Repository(store: store, clock: { self.base + HOUR })
        var task = MTTask.make(title: "課題", now: base, id: "task")
        task.plannedStart = base; task.plannedEnd = base + 20 * MINUTE
        task = try applyTaskAction(task, .start, at: base + 10 * MINUTE).task
        task = try applyTaskAction(task, .pause, at: base + 15 * MINUTE).task
        task = try applyTaskAction(task, .resume, at: base + 18 * MINUTE).task
        try repo.saveTask(task, isNew: true)
        try repo.recordActualTaskStart(task.id, at: base + 4 * MINUTE)
        let reloaded = try XCTUnwrap(Repository(store: store).task(task.id))
        XCTAssertEqual(reloaded.actualStart, base + 4 * MINUTE)
        XCTAssertEqual(reloaded.intervals[0].end, base + 15 * MINUTE)
        XCTAssertEqual(reloaded.intervals[1].start, base + 18 * MINUTE)
        XCTAssertEqual(reloaded.plannedEnd, task.plannedEnd)
        XCTAssertThrowsError(try repo.recordActualTaskStart(task.id, at: base + 16 * MINUTE))
        XCTAssertThrowsError(try repo.recordActualTaskStart(task.id, at: base + 2 * HOUR))
        XCTAssertEqual(repo.task(task.id), reloaded)
    }

    func testAlreadyStartedRequiresExplicitTimestampAndWorksWithoutPlannedTime() throws {
        let store = InMemoryStore()
        let repo = Repository(store: store, clock: { self.base + HOUR })
        let task = MTTask.make(title: "作業", now: base, id: "task")
        try repo.saveTask(task, isNew: true)
        try repo.recordActualTaskStart(task.id, at: base + 5 * MINUTE)
        XCTAssertEqual(repo.task(task.id)?.actualStart, base + 5 * MINUTE)
        XCTAssertEqual(repo.task(task.id)?.status, .running)
        XCTAssertNil(repo.task(task.id)?.plannedStart)
    }

    func testRemindersHaveStableBoundedIdsAndCancelOnStartOrReschedule() throws {
        var task = MTTask.make(title: "課題", now: base, id: "task")
        task.plannedStart = base + HOUR
        let first = taskStartReminders([task], now: base, leadMinutes: 5)
        XCTAssertEqual(first.count, 3)   // 5分前・開始ちょうど・始めていなければ5分後
        XCTAssertEqual(first.map(\.at), [base + HOUR - 5 * MINUTE, base + HOUR, base + HOUR + 5 * MINUTE])
        XCTAssertEqual(first, taskStartReminders([task], now: base + MINUTE, leadMinutes: 5))
        task.plannedStart = base + 2 * HOUR
        XCTAssertTrue(Set(first.map(\.id)).isDisjoint(with: taskStartReminders([task], now: base, leadMinutes: 5).map(\.id)))
        task = try applyTaskAction(task, .start, at: base).task
        XCTAssertTrue(taskStartReminders([task], now: base, leadMinutes: 5).isEmpty)
    }

    func testCalendarIncludesUnplannedActualAndCrossMidnightWithoutDuplicates() throws {
        let time = DomainTime(timeZone: TimeZone(secondsFromGMT: 0)!)
        let day = time.startOfDay(base)
        var task = MTTask.make(title: "夜の作業", now: day, id: "overnight")
        task = try applyTaskAction(task, .start, at: day + 23 * HOUR).task
        XCTAssertEqual(calendarTasksForDay([task], day: day + DAY, now: day + 26 * HOUR, time: time).map(\.id), [task.id])
        task.plannedStart = day + DAY; task.plannedEnd = day + 26 * HOUR
        XCTAssertEqual(calendarTasksForDay([task], day: day + DAY, now: day + 26 * HOUR, time: time).count, 1)
    }

    func testNextActionKeepsMissedStartVisibleAndTiesStable() {
        let time = DomainTime(timeZone: TimeZone(secondsFromGMT: 0)!)
        let day = time.startOfDay(base)
        var a = MTTask.make(title: "A", now: day, id: "a")
        a.plannedStart = day + 9 * HOUR; a.plannedEnd = day + 10 * HOUR
        var b = a; b.id = "b"; b.title = "B"
        let first = nextAction(events: [], tasks: [b, a], now: day + 11 * HOUR, time: time)
        let reordered = nextAction(events: [], tasks: [a, b], now: day + 11 * HOUR, time: time)
        XCTAssertEqual(first, reordered)
        XCTAssertEqual(first.taskId, "a")
        XCTAssertEqual(first.kind, .start)
        XCTAssertNil(a.actualStart)
    }

    /// 自動開始：開始の時刻を過ぎたら開始の時刻で始まる。印のないもの・終わりを過ぎたものは始めない。「開始がまだ」は知らせない
    func testAutoStartTasks() throws {
        var now = base
        let repo = Repository(store: InMemoryStore(), clock: { now })
        var a = MTTask.make(title: "自動", now: base, id: "a")
        a.plannedStart = base + 10 * MINUTE; a.plannedEnd = base + 40 * MINUTE; a.extra = .object(["autoStart": .bool(true)])
        var b = MTTask.make(title: "手動", now: base, id: "b")
        b.plannedStart = base + 10 * MINUTE; b.plannedEnd = base + 40 * MINUTE
        var c = MTTask.make(title: "過ぎた", now: base, id: "c")
        c.plannedStart = base - 2 * HOUR; c.plannedEnd = base - HOUR; c.extra = .object(["autoStart": .bool(true)])
        for t in [a, b, c] { try repo.saveTask(t, isNew: true) }
        XCTAssertEqual(try repo.autoRunTasks(now: now).started, [])
        now = base + 15 * MINUTE
        XCTAssertEqual(try repo.autoRunTasks(now: now).started, ["a"])
        XCTAssertEqual(repo.task("a")?.status, .running)
        XCTAssertEqual(repo.task("a")?.actualStart, base + 10 * MINUTE)
        XCTAssertEqual(repo.task("b")?.status, .notStarted)
        XCTAssertEqual(repo.task("c")?.status, .notStarted)
        XCTAssertEqual(try repo.autoRunTasks(now: now).started, [])
        let kinds = taskStartReminders([a], now: base, leadMinutes: 5).map(\.kind)
        XCTAssertEqual(kinds, [.upcoming, .atStart])
    }

    func testChosenNoticesOverrideTheDefault() {
        var task = MTTask.make(title: "課題", now: base, id: "task")
        let start = base + 3 * DAY
        task.plannedStart = start
        // いくつ選んでも、選んだ分だけ届く（1日前も2時間前に縮めない）
        task.extra = .object(["notifies": .array([.number(0), .number(10), .number(1440), .number(10)])])
        let all = taskStartReminders([task], now: base, leadMinutes: 5)
        XCTAssertEqual(all.map(\.at), [start - DAY, start - 10 * MINUTE, start, start + 5 * MINUTE])
        XCTAssertEqual(all.map(\.kind), [.upcoming, .upcoming, .atStart, .missingStart])
        XCTAssertEqual(Set(all.map(\.id)).count, 4)
        // 「ちょうど」を外したら、開始の時刻には知らせない
        task.extra = .object(["notifies": .array([.number(10)])])
        XCTAssertEqual(taskStartReminders([task], now: base, leadMinutes: 5).map(\.kind), [.upcoming, .missingStart])
        // 「通知なし」
        task.extra = .object(["notifies": .array([])])
        XCTAssertTrue(taskStartReminders([task], now: base, leadMinutes: 5).isEmpty)
    }
}
