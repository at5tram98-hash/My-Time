import XCTest
@testable import MyTimeCore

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
