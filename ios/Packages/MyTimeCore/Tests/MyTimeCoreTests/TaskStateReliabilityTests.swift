import XCTest
@testable import MyTimeCore

final class TaskStateReliabilityTests: XCTestCase {
    private let start: EpochMs = 1_796_774_400_000

    func testOverlappingWorkIntervalsCountOnceAndIgnoreFutureEnd() {
        var task = MTTask.make(title: "作業", now: start)
        task.intervals = [
            .init(start: start - 30 * MINUTE, end: start + 15 * MINUTE),
            .init(start: start, end: start + 60 * MINUTE),
        ]
        XCTAssertEqual(workedMs(task, at: start + 30 * MINUTE), 60 * MINUTE)
    }

    func testCancelledTasksHaveNoWorkActionsOrDelayDisplay() {
        var task = MTTask.make(title: "中止", now: start)
        task.extra = .object(["cancelled": .bool(true)])
        task.plannedEnd = start + MINUTE
        XCTAssertTrue(availableActions(task).isEmpty)
        XCTAssertFalse(canScrubProgress(task, subtasks: []))
        XCTAssertFalse(delayInfo(task, now: start + HOUR).delayed)
        XCTAssertThrowsError(try applyTaskAction(task, .start, at: start))
        XCTAssertThrowsError(try recordManualProgress(task, subtasks: [], value: 0.5, at: start))
    }

    func testCancelledCheckTaskCannotBeToggled() {
        var task = MTTask.make(title: "中止", kind: .check, now: start)
        task.extra = .object(["cancelled": .bool(true)])
        XCTAssertThrowsError(try toggleCheck(task, at: start))
    }

    func testClockMovingBackwardDoesNotCreateNegativeOrOverlappingWorkTimes() throws {
        var task = MTTask.make(title: "作業", now: start)
        task = try applyTaskAction(task, .start, at: start + HOUR).task
        task = try applyTaskAction(task, .pause, at: start + HOUR + MINUTE).task
        task = try applyTaskAction(task, .resume, at: start).task
        XCTAssertEqual(task.intervals.last?.start, start + HOUR + MINUTE)
        task = try applyTaskAction(task, .finish, at: start).task
        XCTAssertEqual(task.actualEnd, start + HOUR + MINUTE)
        XCTAssertEqual(workedMs(task, at: start + 2 * HOUR), MINUTE)
    }

    func testFutureOrExtremelySmallProgressCannotPredictUnrepresentableFinish() throws {
        var task = MTTask.make(title: "作業", now: start)
        task = try applyTaskAction(task, .start, at: start).task
        let now = start + HOUR
        task.manualProgress = .init(value: 0.000_000_000_000_000_000_000_01, at: now, workedMsAtSample: Double(HOUR))
        XCTAssertEqual(estimateEnd(task, subtasks: [], now: now), .unavailable("算出中"))
        task.manualProgress = .init(value: 0.5, at: now + MINUTE, workedMsAtSample: Double(HOUR))
        XCTAssertEqual(estimateEnd(task, subtasks: [], now: now), .unavailable("未算出"))
        XCTAssertThrowsError(try recordManualProgress(task, subtasks: [], value: .infinity, at: now))
    }

    func testDeletionUndoWithConflictingChildLeavesBothRecordsIntact() throws {
        let repo = Repository(store: InMemoryStore(), clock: { self.start })
        let task = MTTask.make(title: "作業", now: start)
        try repo.saveTask(task, isNew: true)
        let snapshot = try XCTUnwrap(repo.task(task.id))
        let child = MTSubtask.make(taskId: task.id, title: "作業1", order: 0, now: start)
        repo.store.put(.subtask, id: child.id, json: child.json)
        try repo.deleteTask(task.id)
        let other = MTSubtask.make(taskId: "other", title: "別の作業", order: 0, now: start, id: child.id)
        repo.store.put(.subtask, id: other.id, json: other.json)
        XCTAssertThrowsError(try repo.restoreDeletedTask(snapshot))
        XCTAssertNil(repo.task(task.id))
        XCTAssertEqual(repo.store.get(.subtask, id: other.id), other.json)
    }
}
