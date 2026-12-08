import XCTest
@testable import MyTimeCore

final class CleanupReliabilityTests: XCTestCase {
    func testCleanupProtectsRunningPausedRepeatingAndFlaggedOpenTasks() {
        let now = 90 * DAY
        let elapsed = now - 8 * DAY
        var open = MTTask.make(title: "未着手", now: elapsed, id: "open")
        open.plannedEnd = elapsed
        var running = open
        running.id = "running"
        running.status = .running
        var paused = open
        paused.id = "paused"
        paused.status = .paused
        var repeatTask = open
        repeatTask.id = "repeat"
        repeatTask.repeatRule = .object(["freq": .string("daily")])
        var flagged = open
        flagged.id = "flag"
        flagged.flagged = true
        XCTAssertEqual(AutoDeleteRules.expiredTasks([open, running, paused, repeatTask, flagged], now: now,
                                                   days: 7, includeUnfinished: true), [open.id])
    }

    func testRestoredRecordsAreProtectedForSevenDays() throws {
        let now = 100 * DAY
        let older = now - 60 * DAY
        let repo = Repository(store: InMemoryStore(), clock: { now })
        var archivedEvent = MTEvent.make(title: "予定", calendarId: MTCalendar.selfId, start: older, end: older + HOUR,
                                         now: older, id: "event")
        archivedEvent.extra = .object(["archivedAt": .number(Double(older))])
        var archivedTask = MTTask.make(title: "タスク", now: older, id: "task")
        archivedTask.status = .done
        archivedTask.actualEnd = older
        archivedTask.extra = .object(["archivedAt": .number(Double(older))])
        try repo.saveEvent(archivedEvent, isNew: true)
        try repo.saveTask(archivedTask, isNew: true)
        try repo.restoreArchived(events: [archivedEvent.id], tasks: [archivedTask.id])
        XCTAssertFalse(try XCTUnwrap(repo.event("event")).isArchived)
        XCTAssertEqual(AutoDeleteRules.expiredEvents(repo.events(), now: now + 7 * DAY, days: 2), [])
        XCTAssertEqual(AutoDeleteRules.expiredTasks(repo.tasks(), now: now + 7 * DAY, days: 2, includeUnfinished: false), [])
        XCTAssertEqual(AutoDeleteRules.expiredEvents(repo.events(), now: now + 7 * DAY + 1, days: 2), ["event"])
        XCTAssertEqual(AutoDeleteRules.expiredTasks(repo.tasks(), now: now + 7 * DAY + 1, days: 2, includeUnfinished: false), ["task"])
    }

    func testRestoringActiveRecordsDoesNotWriteHistory() throws {
        let repo = Repository(store: InMemoryStore(), clock: { 4 })
        let event = MTEvent.make(title: "予定", calendarId: MTCalendar.selfId, start: 0, end: HOUR, now: 0, id: "event")
        try repo.saveEvent(event, isNew: true)
        let originalLogCount = repo.history().count
        let originalUpdatedAt = repo.event(event.id)?.updatedAt
        try repo.restoreArchived(events: [event.id], tasks: [])
        XCTAssertEqual(repo.history().count, originalLogCount)
        XCTAssertEqual(repo.event(event.id)?.updatedAt, originalUpdatedAt)
    }

    func testCheckpointCleanupKeepsRecurringPointsAndIsAtomicWithArchive() throws {
        let now = 90 * DAY
        let old: JSONValue = .object(["id": .string("old"), "at": .number(Double(now - 8 * DAY)), "repeat": .null])
        let repeatPoint = old.merging(.object(["id": .string("repeat"), "repeat": .string("daily")]))
        let future = old.merging(.object(["id": .string("future"), "at": .number(Double(now + DAY))]))
        XCTAssertEqual(AutoDeleteRules.expiredCheckpoints([old, repeatPoint, future], now: now, days: 7), ["old"])
        let store = InMemoryStore()
        let repo = Repository(store: store, clock: { now })
        repo.updateSettings { settings in
            settings.raw = settings.raw.merging(.object([ChatGPTTransfer.checkpointsKey: .array([old, repeatPoint, future])]))
        }
        XCTAssertThrowsError(try repo.applyCleanup(archiveEvents: ["missing"], archiveTasks: [], purgeEvents: [],
                                                   purgeTasks: [], removeCheckpoints: ["old", "repeat"], at: now))
        XCTAssertEqual(repo.settings().raw[ChatGPTTransfer.checkpointsKey]?.arrayValue, [old, repeatPoint, future])
        try repo.applyCleanup(archiveEvents: [], archiveTasks: [], purgeEvents: [], purgeTasks: [],
                              removeCheckpoints: ["old", "repeat"], at: now)
        XCTAssertEqual(repo.settings().raw[ChatGPTTransfer.checkpointsKey]?.arrayValue, [repeatPoint, future])
    }

    func testPurgeDoesNotKeepNewFullCopyOfDeletedScheduleInHistory() throws {
        let repo = Repository(store: InMemoryStore(), clock: { 50 * DAY })
        let event = MTEvent.make(title: "予定", calendarId: MTCalendar.selfId, start: 0, end: HOUR, now: 0, id: "event")
        try repo.saveEvent(event, isNew: true)
        try repo.applyCleanup(archiveEvents: [], archiveTasks: [], purgeEvents: [event.id], purgeTasks: [], at: 50 * DAY)
        XCTAssertNil(repo.event(event.id))
        let log = try XCTUnwrap(repo.history().first)
        XCTAssertEqual(log["action"]?.stringValue, "purge")
        XCTAssertNil(log["detail"]?["snapshot"])
    }
}
