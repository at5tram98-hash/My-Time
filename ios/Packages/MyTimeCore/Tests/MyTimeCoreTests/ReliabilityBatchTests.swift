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
