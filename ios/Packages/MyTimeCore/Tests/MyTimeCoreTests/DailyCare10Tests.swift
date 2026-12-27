import XCTest
@testable import MyTimeCore

final class DailyCare10Tests: XCTestCase {
    let time = DomainTime(timeZone: TimeZone(identifier: "Asia/Tokyo")!)
    let now: EpochMs = 1_794_793_200_000
    var repo: Repository!
    var today: EpochMs { time.startOfDay(now) }
    override func setUp() {
        repo = Repository(store: InMemoryStore(), clock: { [now] in now })
        try? repo.ensureDefaults()
    }

    func testDayStepsApplyOnlyToThatDay() throws {
        let tomorrow = time.addDays(today, 1)
        try repo.setMorningSteps(["face-1", "face-0"], on: tomorrow, time: time)
        let routine = repo.morningRoutine(), choices = repo.morningDaySteps()
        XCTAssertEqual(routine.steps(on: tomorrow + 7 * HOUR, choices: choices, time: time).map(\.id), ["face-0", "face-1"])
        XCTAssertEqual(routine.steps(on: today, choices: choices, time: time).count, routine.enabledSteps.count)
        let run = try repo.beginMorning(at: tomorrow + 7 * HOUR, time: time)
        XCTAssertEqual(run.steps.map(\.id), ["face-0", "face-1"])
        XCTAssertEqual(repo.morningRoutine().enabledSteps.count, routine.enabledSteps.count)
    }

    func testDeletedStepsFallBackToAll() throws {
        try repo.setMorningSteps(["hair-0"], on: today, time: time)
        var routine = repo.morningRoutine()
        routine.steps.removeAll { $0.id == "hair-0" }
        try repo.saveMorningConfiguration(routine)
        XCTAssertEqual(try repo.beginMorning(at: now, time: time).steps.count, routine.enabledSteps.count)
    }

    func testClearingAndEmptyAndOldDays() throws {
        try repo.setMorningSteps(["face-0"], on: time.addDays(today, -20), time: time)
        XCTAssertTrue(repo.morningDaySteps().days.isEmpty)
        try repo.setMorningSteps(["face-0"], on: today, time: time)
        XCTAssertThrowsError(try repo.setMorningSteps([], on: today, time: time))
        XCTAssertEqual(repo.morningDaySteps().days.count, 1)
        try repo.setMorningSteps(nil, on: today, time: time)
        XCTAssertTrue(repo.morningDaySteps().days.isEmpty)
        XCTAssertTrue(MorningDaySteps(.string("壊れた値")).days.isEmpty)
    }

    func testWakeChecksFollowMainAlarmOnly() {
        let first = WakeAlarm(key: "a", at: now - 20 * MINUTE, label: "", day: today, first: true, anchorID: "x")
        let main = WakeAlarm(key: "b", at: now - 6 * MINUTE, label: "", day: today, first: false, anchorID: "x")
        let left = WakeCheck.alarms(wakes: [first, main], now: now)
        XCTAssertEqual(left.map(\.at), [now + 4 * MINUTE])
        XCTAssertTrue(WakeCheck.alarms(wakes: left, now: now).isEmpty)
        XCTAssertEqual(WakeCheck.alarms(wakes: [main], now: main.at).count, 2)
    }

    func testCleaningGuideAndOldData() throws {
        let old = try JSONValue.parse(#"{"id":"bath-1","name":"床"}"#).decode(CleaningItem.self)
        XCTAssertNil(old.steps)
        XCTAssertTrue(CleaningGuide.of(old, areaName: "浴室")!.tools.contains("ブラシ"))
        XCTAssertTrue(CleaningGuide.of(old, areaName: "部屋")!.tools.contains("掃除機"))
        var own = old; own.steps = ["自分のやり方"]
        XCTAssertEqual(CleaningGuide.of(own, areaName: "浴室"), CleaningGuide(steps: ["自分のやり方"], tools: [], isSample: false))
        XCTAssertNil(CleaningGuide.of(CleaningItem(name: "車"), areaName: "外"))
    }
}
