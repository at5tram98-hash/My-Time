import Foundation
import XCTest
@testable import MyTimeCore

final class Context107Tests: XCTestCase {
    private let time = DomainTime(timeZone: TimeZone(identifier: "Asia/Tokyo")!)

    func testStopAfterResumeAndRestart() throws {
        let repo = Repository(store: InMemoryStore(), clock: { 10 * HOUR })
        let run = try repo.beginMorning()
        let id = try XCTUnwrap(run.taskID)
        _ = try repo.controlMorning(runID: run.id, action: .pause, at: 11 * HOUR)
        _ = try repo.controlMorning(runID: run.id, action: .resume, at: 12 * HOUR)
        try repo.stopMorning(runID: run.id, remove: false, at: 13 * HOUR)
        XCTAssertNil(repo.morningRoutine().active)
        XCTAssertEqual(repo.morningRoutine().history.first?.cancelledAt, 13 * HOUR)
        XCTAssertNil(repo.morningRoutine().history.first?.finishedAt)
        XCTAssertEqual(repo.task(id)?.status, .notStarted)
        XCTAssertEqual(repo.task(id)?.intervals.count, 0)
        let again = try repo.beginMorning(taskID: id, at: 14 * HOUR)
        XCTAssertThrowsError(try repo.stopMorning(runID: run.id, remove: true))
        XCTAssertEqual(repo.morningRoutine().active?.id, again.id)
        try repo.stopMorning(runID: again.id, remove: true, at: 15 * HOUR)
        XCTAssertNil(repo.task(id))
        XCTAssertNil(repo.morningRoutine().active)
        XCTAssertEqual(repo.morningRoutine().history.count, 2)
    }

    func testSkipOneNightDoesNotCancelNextNight() throws {
        let repo = Repository(store: InMemoryStore(), clock: { 10 * HOUR })
        func place(_ day: EpochMs) throws -> Bool {
            try repo.autoPlaceNight(day: day, startMinute: 1320, weekdays: Set(0...6), minutes: 30, steps: 2, time: time)
        }
        XCTAssertTrue(try place(10 * HOUR))
        let id = try XCTUnwrap(repo.tasks().first?.id)
        try repo.deleteTask(id)
        XCTAssertFalse(try place(10 * HOUR))
        XCTAssertTrue(try place(10 * HOUR + DAY))
        XCTAssertEqual(repo.tasks().count, 1)
    }

    func testNightDeleteUndoRestoresPlacement() throws {
        let day = DomainTime.current.startOfDay(10 * HOUR)
        let repo = Repository(store: InMemoryStore(), clock: { day + HOUR })
        try repo.autoPlaceNight(day: day, startMinute: 1320, weekdays: Set(0...6), minutes: 30, steps: 2)
        let task = try XCTUnwrap(repo.tasks().first)
        try repo.deleteTask(task.id)
        try repo.restoreDeletedTask(task)
        XCTAssertNotNil(repo.task(task.id))
        XCTAssertTrue(try repo.autoPlaceNight(day: day, startMinute: 1340, weekdays: Set(0...6), minutes: 30, steps: 2))
        XCTAssertEqual(repo.task(task.id)?.plannedStart, day + 1340 * MINUTE)
    }

    func testWageMigratesOnlyOnce() throws {
        let repo = Repository(store: InMemoryStore(), clock: { 0 })
        let emp = try repo.saveEmployer(name: "勤務先")
        for wage in [1200, 1800] {
            var e = MTEvent.make(title: "勤務", calendarId: MTCalendar.selfId, start: 0, end: HOUR, now: 0)
            e.employerId = emp.id
            e.extra = .object(["spec": .object(["type": .string("shift"), "details": .object(["hourlyWage": .number(Double(wage))])])])
            let legacy = PayCalculator.shift(event: e, start: 0, end: HOUR, employer: repo.employers().first)
            XCTAssertEqual(legacy?.pay, 1200)
            try repo.saveEvent(e, isNew: true)
            XCTAssertNil(repo.event(e.id)?.extra?["spec"]?["details"]?["hourlyWage"])
            XCTAssertEqual(repo.employers().first?.pay.hourlyWage, 1200)
        }
    }

    func testBreakOverridesAndPremium() throws {
        let start = time.at(day: 0, hour: 20, minute: 0)
        var p = PayProfile()
        p.hourlyWage = 1200
        p.breakRules = [.init(overMinutes: 240, breakMinutes: 30, inclusive: true)]
        p.transportMode = .roundTrip
        p.transportAmount = 210
        p.premiums = [.init(kind: .night, rate: 0.25)]
        func result(_ rest: Int?, _ night: Int?) throws -> ShiftPayResult {
            try XCTUnwrap(PayCalculator.shift(start: start, end: start + 4 * HOUR, profile: p, breakOverride: rest, nightBreak: night, time: time))
        }
        XCTAssertEqual(try result(nil, 30).total, 5070)
        XCTAssertEqual(try result(nil, nil).total, 5145)
        XCTAssertEqual(try result(nil, 0).total, 5220)
        XCTAssertEqual(try result(0, nil).total, 5820)
    }
}
