import XCTest
@testable import MyTimeCore

final class WakeScheduleRuleTests: XCTestCase {
    private let time = DomainTime(timeZone: TimeZone(identifier: "Asia/Tokyo")!)

    func testWeekdaysAndOneDaySuppressionAreIndependent() {
        let monday = time.ms(time.calendar.date(from: DateComponents(year: 2026, month: 12, day: 7, hour: 10))!)
        let tuesday = time.addDays(monday, 1)
        let wednesday = time.addDays(monday, 2)
        let sunday = time.addDays(monday, 6)
        let rule = WakeScheduleRule(weekdays: 62, leadMinutes: 0, quietDay: tuesday, awakeAt: monday)
        XCTAssertFalse(rule.allows(monday, time: time))
        XCTAssertFalse(rule.allows(tuesday, time: time))
        XCTAssertTrue(rule.allows(wednesday, time: time))
        XCTAssertFalse(rule.allows(sunday, time: time))
        XCTAssertEqual(rule.leadMinutes, 0)
    }

    func testDefaultAndAllOffRulesHavePredictableBounds() {
        let day = time.startOfDay(10 * DAY)
        XCTAssertTrue(WakeScheduleRule().allows(day, time: time))
        XCTAssertFalse(WakeScheduleRule(weekdays: 0).allows(day, time: time))
        XCTAssertNil(WakeScheduleRule(leadMinutes: -1).leadMinutes)
        XCTAssertEqual(WakeScheduleRule(leadMinutes: Int.max).leadMinutes, 120)
    }
}

final class MorningWakePreferenceTests: XCTestCase {
    func testLeadCanBeDisabledOrCustomizedWithoutMovingPreparation() {
        let time = DomainTime(timeZone: TimeZone(secondsFromGMT: 0)!)
        let day = time.startOfDay(3 * DAY)
        let preparation = day + 7 * HOUR
        let anchor = MorningAnchor(id: "appointment", kind: .event, title: "勤務",
                                   start: day + 9 * HOUR, travelMinutes: 30)
        let plan = MorningPlan(anchor: anchor, start: preparation, end: preparation + 20 * MINUTE,
                               leaveAt: day + 8 * HOUR + 30 * MINUTE, prepMinutes: 20,
                               belongingsMinutes: 2, bufferMinutes: 10)
        let once = MorningAuto.wakeAlarms(plans: [plan], now: day, time: time, leadMinutes: 0)
        XCTAssertEqual(once.map(\.at), [preparation])
        let twice = MorningAuto.wakeAlarms(plans: [plan], now: day, time: time, leadMinutes: 10)
        XCTAssertEqual(twice.map(\.at), [preparation - 10 * MINUTE, preparation])
        XCTAssertTrue(twice.first?.first == true)
    }
}
