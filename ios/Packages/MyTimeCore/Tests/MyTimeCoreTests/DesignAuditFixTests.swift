import XCTest
@testable import MyTimeCore

/// 2026-11-30 のデザイン監査で直した不具合の確認（B02・B06・B07・B10・B12）
final class DesignAuditFixTests: XCTestCase {
    let time = DomainTime(timeZone: TimeZone(identifier: "Asia/Tokyo")!)
    var now: EpochMs = 1_794_793_200_000 // 2026-11-16 10:40 JST
    var store: InMemoryStore!
    var repo: Repository!

    override func setUp() {
        store = InMemoryStore()
        repo = Repository(store: store, clock: { [unowned self] in now })
    }

    /// B06：開始→一時停止→再開→取り消しで、一時停止へ戻り、再開前の実績は同じ
    func testUndoResumeKeepsEarlierWork() throws {
        var t = MTTask.make(title: "作業", now: now)
        t.plannedStart = now; t.plannedEnd = now + 2 * HOUR
        try repo.saveTask(t, isNew: true)
        try repo.taskAction(t.id, .start)
        now += 20 * MINUTE
        try repo.taskAction(t.id, .pause)
        let worked = workedMs(repo.task(t.id)!, at: now)
        now += 5 * MINUTE
        try repo.taskAction(t.id, .resume)
        XCTAssertFalse(availableActions(repo.task(t.id)!).contains(.undoStart))
        XCTAssertTrue(availableActions(repo.task(t.id)!).contains(.undoResume))
        now += 1 * MINUTE
        try repo.taskAction(t.id, .undoResume)
        let back = repo.task(t.id)!
        XCTAssertEqual(back.status, .paused)
        XCTAssertEqual(workedMs(back, at: now), worked)
        XCTAssertEqual(back.intervals.count, 1)
    }

    /// B10：合計30秒未満の正の実測でも「工程なし（0分）」にしない
    func testShortMeasuredStepsAreNotZeroMinutes() {
        let steps = (0..<3).map { MorningStep(id: "s\($0)", name: "工程\($0)", group: "") }
        var routine = MorningRoutine(steps: steps)
        var run = MorningRun(startedAt: 0, steps: steps)
        run.finishedAt = 15_000
        run.records = steps.map { MorningStepRecord(stepId: $0.id, name: $0.name, ms: 5_000, skipped: false) }
        routine.history = [run]
        XCTAssertEqual(routine.estimate().minutes, 1)
        XCTAssertEqual(MorningRoutine(steps: []).estimate().minutes, 0)
    }

    /// B02：3時間より先でも今日この後に予定があれば「空いています」にしない
    func testNextActionDoesNotSayFreeWhenLaterEventExists() {
        let day = time.startOfDay(now)
        let s = day + 13 * HOUR + 15 * MINUTE
        let e = MTEvent.make(title: "日本経済史B", calendarId: "c", start: s, end: s + 90 * MINUTE, now: now, id: "ev")
        let o = EventOccurrence(id: e.id, masterId: e.id, originalStart: nil, event: e, start: s, end: e.end, title: e.title)
        let early = day + 1 * HOUR + 30 * MINUTE
        let a = nextAction(events: [o], tasks: [], now: early, time: time)
        XCTAssertEqual(a.kind, .event)
        XCTAssertEqual(a.eventId, "ev")
        let late = s + 2 * HOUR
        XCTAssertEqual(nextAction(events: [o], tasks: [], now: late, time: time).kind, .free)
    }

    /// B07：取り消したタスクは、開始忘れ・開始前の通知の候補に入れない
    func testCancelledTasksAreNotReminded() {
        var t = MTTask.make(title: "取り消した", now: now)
        t.plannedStart = now + HOUR; t.plannedEnd = now + 2 * HOUR
        XCTAssertFalse(taskStartReminders([t], now: now, leadMinutes: 10).isEmpty)
        t.extra = .object(["cancelled": .bool(true)])
        XCTAssertTrue(t.isCancelled)
        XCTAssertTrue(taskStartReminders([t], now: now, leadMinutes: 10).isEmpty)
    }

    /// B12：変更案の取り消しは、その変更だけを戻し、後から変えた物があれば何も戻さない
    func testUndoProposalRestoresOnlyItsChanges() throws {
        var t = MTTask.make(title: "レポート", now: now)
        t.plannedStart = now; t.plannedEnd = now + HOUR
        try repo.saveTask(t, isNew: true)
        let p = Proposal(id: "p", title: "移動", reason: "", changes: [taskChange(t, now + 3 * HOUR, now + 4 * HOUR)])
        let u = try repo.applyProposal(p)
        XCTAssertEqual(repo.task(t.id)?.plannedStart, now + 3 * HOUR)
        try repo.undoProposal(u)
        XCTAssertEqual(repo.task(t.id)?.plannedStart, now)
        // 適用→別の変更→取り消し は拒む（後の変更を消さない）
        let u2 = try repo.applyProposal(p)
        var later = repo.task(t.id)!; later.title = "レポート（改）"
        try repo.saveTask(later, isNew: false)
        XCTAssertThrowsError(try repo.undoProposal(u2))
        XCTAssertEqual(repo.task(t.id)?.title, "レポート（改）")
    }
}
