import XCTest
@testable import MyTimeCore

/// 10.5：「朝の準備」と「持ち物の確認」を朝1つにまとめる・朝の図と大きな数字
final class Morning105Tests: XCTestCase {
    let time = DomainTime(timeZone: TimeZone(identifier: "Asia/Tokyo")!)
    let now: EpochMs = 1_794_793_200_000
    var day: EpochMs { time.startOfDay(now) }
    func at(_ h: Int, _ m: Int = 0) -> EpochMs { time.at(day: day, hour: h, minute: m) }

    func task(_ id: String, _ type: SpecTypeId, _ start: EpochMs?, _ end: EpochMs?, title: String = "朝の準備", auto: EpochMs? = nil) -> MTTask {
        var t = MTTask.make(title: title, now: now, id: id)
        t.plannedStart = start; t.plannedEnd = end
        var extra: [String: JSONValue] = ["spec": .object(["type": type.rawValue.json, "details": .object([:])])]
        if let auto { extra["autoMorning"] = .object(["day": day.json, "anchorStart": auto.json]) }
        t.extra = .object(extra)
        return t
    }
    func plan(start: EpochMs, end: EpochMs, leave: EpochMs, buffer: Int = 0) -> MorningPlan {
        MorningPlan(anchor: MorningAnchor(id: "e", kind: .event, title: "授業", start: leave + 30 * MINUTE, travelMinutes: 30),
                    start: start, end: end, leaveAt: leave, prepMinutes: Int((end - start) / MINUTE), belongingsMinutes: 2, bufferMinutes: buffer)
    }

    // MARK: 1つにまとめる

    func testBagAfterMorningIsPartOfTheMorning() {
        let units = MorningMerge.units([task("m", .morning, at(7), at(7, 40)), task("b", .belongings, at(7, 40), at(7, 50), title: "持ち物チェック")], time: time)
        XCTAssertEqual(units, [.init(morningID: "m", belongingsIDs: ["b"], belongingsEnd: at(7, 50))])
    }

    func testBagWithoutMorningStays() {
        XCTAssertTrue(MorningMerge.units([task("b", .belongings, at(11), at(11, 10))], time: time).isEmpty)
    }

    func testNoonBagOnAMorningDayStays() {
        let tasks = [task("m", .morning, at(7), at(7, 40)), task("b", .belongings, at(12), at(12, 10))]
        XCTAssertTrue(MorningMerge.units(tasks, time: time).isEmpty)
    }

    func testAnchorTimeWidensTheMorning() {
        let tasks = [task("m", .morning, at(7), at(7, 40), auto: at(9, 30)), task("b", .belongings, at(9), at(9, 5))]
        XCTAssertEqual(MorningMerge.units(tasks, time: time).first?.belongingsIDs, ["b"])
    }

    func testRunningCheckOtherDayAndUntimedBagStay() {
        var running = task("r", .belongings, at(7, 40), at(7, 50)); running.status = .running
        let tomorrow = task("t", .belongings, at(7, 40) + DAY, at(7, 50) + DAY)
        var untimed = task("u", .belongings, nil, nil, title: "旅行の持ち物")
        untimed.extra = (untimed.extra ?? .object([:])).merging(.object(["onDay": day.json]))
        XCTAssertTrue(MorningMerge.units([task("m", .morning, at(7), at(7, 40)), running, tomorrow, untimed], time: time).isEmpty)
    }

    func testShownEndIncludesTheCheck() {
        XCTAssertEqual(MorningMerge.shownEnd(plannedEnd: at(7, 40), belongingsEnd: nil, hasBelongings: true), at(7, 42))
        XCTAssertEqual(MorningMerge.shownEnd(plannedEnd: at(7, 40), belongingsEnd: at(7, 50), hasBelongings: true), at(7, 50))
        XCTAssertEqual(MorningMerge.shownEnd(plannedEnd: at(7, 40), belongingsEnd: nil, hasBelongings: false), at(7, 40))
        XCTAssertEqual(MorningMerge.title("朝の準備"), "朝")
        XCTAssertEqual(MorningMerge.title("早出の準備"), "早出の準備")
    }

    // MARK: 図

    func testFlowStationsAndLengths() {
        let f = MorningFlow.make(plan: plan(start: at(7), end: at(7, 40), leave: at(7, 45)), wakeAt: at(7))
        XCTAssertEqual(f.stations.map(\.kind), [.wake, .belongings, .leave])
        XCTAssertEqual(f.gaps, [40 * MINUTE, 5 * MINUTE])
        let early = MorningFlow.make(plan: plan(start: at(7), end: at(7, 40), leave: at(7, 45)), wakeAt: at(6, 45))
        XCTAssertEqual(early.stations.map(\.kind), [.wake, .prepare, .belongings, .leave])
        let none = MorningFlow.make(plan: plan(start: at(7), end: at(7, 40), leave: at(7, 45)))
        XCTAssertEqual(none.stations.first?.kind, .prepare)
    }

    func testFlowWeightsKeepShortPartsVisible() {
        let f = MorningFlow.make(plan: plan(start: at(7), end: at(7, 58), leave: at(8)), wakeAt: at(7))
        let w = f.weights(minimum: 0.25)
        XCTAssertEqual(w.reduce(0, +), 1, accuracy: 0.0001)
        XCTAssertGreaterThanOrEqual(w[1], 0.25)
        XCTAssertGreaterThan(w[0], w[1])
        XCTAssertEqual(f.position(at: at(7), minimum: 0.25) ?? -1, 0, accuracy: 0.0001)
        XCTAssertEqual(f.position(at: at(7, 58), minimum: 0.25) ?? -1, w[0], accuracy: 0.0001)
        XCTAssertEqual(f.position(at: at(8), minimum: 0.25) ?? -1, 1, accuracy: 0.0001)
        XCTAssertNil(f.position(at: at(6), minimum: 0.25))
        XCTAssertNil(f.position(at: at(9), minimum: 0.25))
    }

    func testLateRunNeverMakesNegativeLength() {
        let f = MorningFlow.make(plan: plan(start: at(7), end: at(7, 40), leave: at(7, 45)), startedAt: at(7, 30), readyAt: at(8, 10))
        XCTAssertEqual(f.gaps, [40 * MINUTE, 0])
        XCTAssertEqual(f.weights(minimum: 0.2).reduce(0, +), 1, accuracy: 0.0001)
    }

    // MARK: 大きな数字

    func testHeadline() {
        let p = plan(start: at(7), end: at(7, 40), leave: at(7, 45), buffer: 3)
        func make(_ p: MorningPlan?, running: Bool = false, finished: Bool = false, remaining: Int = 40, unknown: Int = 0, now: EpochMs) -> MorningHeadline {
            .make(plan: p, running: running, finished: finished, remainingMs: EpochMs(remaining) * MINUTE, unknownSteps: unknown, now: now)
        }
        XCTAssertEqual(make(p, now: at(6, 30)), .margin(33))
        XCTAssertEqual(make(p, now: at(7)), .margin(3))
        XCTAssertEqual(make(p, now: at(7, 10)), .margin(-7))
        XCTAssertEqual(make(p, now: at(2)), .startsAt(at(7)))
        XCTAssertEqual(make(p, running: true, remaining: 10, now: at(7, 20)), .margin(13))
        XCTAssertEqual(make(p, running: true, remaining: 10, unknown: 1, now: at(7, 20)), .unknown)
        XCTAssertEqual(make(p, finished: true, remaining: 0, now: at(7, 40)), .untilLeave(5))
        XCTAssertEqual(make(p, now: at(10)), .remaining(40))
        XCTAssertEqual(make(nil, now: at(7)), .remaining(40))
        XCTAssertEqual(make(nil, remaining: 0, unknown: 3, now: at(7)), .unknown)
    }

    // MARK: 配分・記録

    func testSharesAndRecentMornings() {
        var r = MorningRoutine(steps: [MorningStep(id: "a", name: "洗顔", group: "顔", plannedMinutes: 2),
                                       MorningStep(id: "b", name: "髪", group: "髪", plannedMinutes: 3),
                                       MorningStep(id: "c", name: "保湿", group: "顔", plannedMinutes: 4),
                                       MorningStep(id: "d", name: "休み", group: "顔", plannedMinutes: 9, enabled: false)])
        XCTAssertEqual(r.shares().map(\.group), ["顔", "髪"])
        XCTAssertEqual(r.shares().map(\.ms), [6 * MINUTE, 3 * MINUTE])
        XCTAssertEqual(r.shares().map(\.steps), [2, 1])
        func run(_ id: String, _ start: EpochMs, minutes: Int, skipped: Bool = false, cancelled: Bool = false) -> MorningRun {
            var x = MorningRun(id: id, startedAt: start, steps: [r.steps[0]])
            if cancelled { x.cancelledAt = start + MINUTE } else { x.complete(now: start + EpochMs(minutes) * MINUTE, skipped: skipped) }
            return x
        }
        r.history = [run("1", at(7), minutes: 30), run("2", at(7) - DAY, minutes: 40), run("long", at(7) - 2 * DAY, minutes: 600),
                     run("skip", at(7) - 3 * DAY, minutes: 5, skipped: true), run("cancel", at(7) - 4 * DAY, minutes: 1, cancelled: true)]
        XCTAssertEqual(r.recentMornings(limit: 7).map(\.id), ["1", "2"])
        XCTAssertEqual(r.recentMornings(limit: 1).map(\.finishedDuration), [30 * MINUTE])
    }
}
