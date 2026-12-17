import XCTest
@testable import MyTimeCore

final class MorningRunTimingTests: XCTestCase {
    private func makeRun() -> MorningRun {
        MorningRun(id: "r", startedAt: 0, steps: [MorningStep(id: "a", name: "洗顔", group: "顔"), MorningStep(id: "b", name: "着替え", group: "服")])
    }

    func testPauseIsNotCounted() {
        var r = makeRun()
        r.pause(now: 60_000)          // 1分で一時停止
        r.resume(now: 360_000)        // 5分止めて再開
        r.complete(now: 420_000)      // さらに1分
        XCTAssertEqual(r.records.first?.ms, 120_000)
        XCTAssertEqual(r.elapsed(now: 420_000), 120_000)
    }

    func testCompleteWhilePausedCountsUntilPause() {
        var r = makeRun()
        r.pause(now: 90_000)
        r.complete(now: 600_000)
        XCTAssertEqual(r.records.first?.ms, 90_000)
        XCTAssertFalse(r.isPaused)
    }

    func testBackContinuesFromMeasuredTime() {
        var r = makeRun()
        r.complete(now: 120_000)      // 洗顔 2分
        r.back(now: 150_000)          // 30秒後に戻る
        XCTAssertEqual(r.index, 0)
        XCTAssertEqual(r.stepElapsed(now: 150_000), 120_000)
        r.complete(now: 180_000)      // さらに30秒 → 2分30秒
        XCTAssertEqual(r.records.first { $0.stepId == "a" }?.ms, 150_000)
    }

    func testSkipRecordsZeroAndKeepsTotal() {
        var r = makeRun()
        r.complete(now: 30_000, skipped: true)
        XCTAssertEqual(r.records.first?.skipped, true)
        XCTAssertEqual(r.records.first?.ms, 30_000)   // 経過は残す（平均には入らない）
        r.complete(now: 90_000)
        XCTAssertEqual(r.records.last?.ms, 60_000)
        XCTAssertNotNil(r.finishedAt)
    }

    func testUndoSkipRestoresElapsed() {
        var r = makeRun()
        r.complete(now: 45_000, skipped: true)
        r.back(now: 50_000)
        XCTAssertEqual(r.stepElapsed(now: 50_000), 45_000)
        XCTAssertTrue(r.records.isEmpty)
    }
}
