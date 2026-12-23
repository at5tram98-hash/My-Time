import XCTest
@testable import MyTimeCore

/// 2026-12-24 に直した分：押し忘れの記録・履歴の読み方・消したサブタスク・締切
final class ReliabilityBatchTests: XCTestCase {
    private func run(_ id: String, minutes: EpochMs) -> MorningRun {
        var r = MorningRun(id: id, startedAt: 0, steps: [MorningStep(id: "a", name: "洗顔", group: "顔")])
        r.complete(now: minutes * MINUTE)
        return r
    }

    func testForgottenStepIsNotAveraged() {
        var routine = MorningRoutine.template()
        routine.steps = [MorningStep(id: "a", name: "洗顔", group: "顔", plannedMinutes: 5)]
        routine.history = [run("x", minutes: 4), run("y", minutes: 6), run("z", minutes: 600)]
        XCTAssertEqual(routine.average(stepId: "a")?.count, 2)
        XCTAssertEqual(routine.average(stepId: "a")?.ms, 5 * MINUTE)
        // 目安が極端でもあふれない
        XCTAssertEqual(MorningRoutine.plausibleLimit(planned: .max), 1_440 * MINUTE)
        XCTAssertEqual(MorningRoutine.plausibleLimit(planned: .min), 180 * MINUTE)
    }

    func testRecentLogsAreNewestFirst() {
        let store = InMemoryStore()
        for i in 0..<5 { store.appendLog(.object(["id": .string("\(i)")])) }
        XCTAssertEqual(store.recentLogs(limit: 2).compactMap { $0["id"]?.stringValue }, ["4", "3"])
        XCTAssertEqual(store.recentLogs(limit: 0).count, 0)
    }

    func testDeletedSubtaskComesBack() throws {
        let repo = Repository(store: InMemoryStore())
        try repo.saveTask(MTTask.make(title: "レポート", now: 0, id: "t"), isNew: true)
        try repo.addSubtask(taskId: "t", title: "資料を読む")
        let s = try XCTUnwrap(repo.subtasks().first)
        try repo.deleteSubtask(s.id)
        XCTAssertTrue(repo.subtasks().isEmpty)
        try repo.restoreSubtask(s)
        XCTAssertEqual(repo.subtasks().first?.json, s.json)
        XCTAssertThrowsError(try repo.restoreSubtask(s))
    }
}

/// 文章の読み取り・通知・片づけ・書き出し（2026-12-24）
final class ReadingBatchTests: XCTestCase {
    let time = DomainTime(timeZone: TimeZone(identifier: "Asia/Tokyo")!)
    var day: EpochMs { time.startOfDay(1_794_711_600_000) }
    private func first(_ s: String) -> Candidate? {
        guard case .create(let cs, _) = parseInput(s, ctx: ParseContext(now: day + 10 * HOUR, time: time)) else { return nil }
        return cs.first
    }

    func testNightHours() {
        XCTAssertEqual(first("今夜8時から映画")?.start, day + 20 * HOUR)
        XCTAssertEqual(first("今夜8時から映画")?.title, "映画")
        XCTAssertEqual(first("明日の夜12時に電話")?.start, day + 48 * HOUR)
        XCTAssertEqual(first("明日の夜1時に電話")?.start, day + 49 * HOUR)
        XCTAssertEqual(first("明日の夜7時に電話")?.start, day + 43 * HOUR)
        XCTAssertEqual(first("明日の夜11時から1時まで通話").map { $0.end! - $0.start! }, 2 * HOUR)
    }

    func testSleepPastMidnight() {
        let c = first("今日の夜12時から7時まで睡眠")
        XCTAssertEqual(c?.start, day + 24 * HOUR); XCTAssertEqual(c?.end, day + 31 * HOUR)
    }

    func testTitleKeepsFirstLetter() {
        XCTAssertEqual(first("明日18時に塾")?.title, "塾")
        XCTAssertNotEqual(first("明日18時！")?.title, "！")
        XCTAssertEqual(first("はがきを出す")?.title, "はがきを出す")
        XCTAssertEqual(first("明日はがきを出す")?.title.hasSuffix("がきを出す"), true)
        XCTAssertEqual(first("もちを買う")?.title, "もちを買う")
        XCTAssertEqual(first("明日の10時に歯医者")?.title, "歯医者")
    }

    func testAlarmTaskKeepsEarlyNotice() {
        var t = MTTask.make(title: "面接", now: 0, id: "t")
        t.plannedStart = day + 15 * HOUR; t.plannedEnd = day + 16 * HOUR
        t.extra = .object(["alarm": .bool(true), "notifies": .array([.number(30), .number(0)])])
        let xs = taskStartReminders([t], now: day, leadMinutes: 5)
        XCTAssertEqual(xs.map(\.at), [day + 14 * HOUR + 30 * MINUTE])
    }

    func testCleanupWaitsForDeadline() {
        var t = MTTask.make(title: "レポート", now: 0, id: "t")
        t.plannedEnd = day; t.assignment = .object(["deadline": .number(Double(day + 40 * DAY))])
        XCTAssertEqual(AutoDeleteRules.taskEnd(t), day + 40 * DAY)
    }
}
