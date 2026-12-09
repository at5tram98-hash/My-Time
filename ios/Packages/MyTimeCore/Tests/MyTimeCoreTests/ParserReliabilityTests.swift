import Foundation
import XCTest
@testable import MyTimeCore

final class ParserReliabilityTests: XCTestCase {
    private let time = DomainTime(timeZone: TimeZone(identifier: "Asia/Tokyo")!)

    private func at(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, time: DomainTime? = nil) -> EpochMs {
        let clock = time ?? self.time
        return clock.ms(clock.calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!)
    }

    private func candidates(_ text: String, now: EpochMs, time: DomainTime? = nil, events: [EventOccurrence] = []) -> [Candidate] {
        guard case let .create(candidates, _) = parseInput(text, ctx: .init(now: now, events: events, time: time ?? self.time)) else {
            XCTFail("候補を読み取れませんでした")
            return []
        }
        return candidates
    }

    func testExplicitYearsAndNumericDateSeparators() {
        let now = at(2026, 12, 9, 8)
        for notation in ["2027年1月5日", "2027/01/05", "２０２７－０１－０５"] {
            let parsed = candidates("\(notation)の10時に会議", now: now)
            XCTAssertEqual(parsed.first?.start, at(2027, 1, 5, 10), notation)
        }
    }

    func testImpossibleDatesDoNotTurnIntoAnotherDayOrUndatedTask() {
        let now = at(2026, 1, 4)
        for notation in ["2027年2月29日", "2月30日", "13月40日", "2026-04-31"] {
            XCTAssertTrue(candidates("\(notation)の10時に会議", now: now).isEmpty, notation)
        }
        let leap = candidates("2028年2月29日の10時に会議", now: now)
        XCTAssertEqual(leap.first?.start, at(2028, 2, 29, 10))
    }

    func testInvalidClockAndIdenticalStartAndEndDoNotCreateSchedulingCandidates() {
        let now = at(2026, 12, 9)
        for range in ["99:45", "10:75", "100時", "12:123", "24:30", "10時から10時"] {
            XCTAssertTrue(candidates("明日\(range)に会議", now: now).isEmpty, range)
        }
    }

    func testMidnightNoonAndCrossMidnightRangesHaveTheExpectedDates() {
        let now = at(2026, 12, 9)
        XCTAssertEqual(candidates("明日午前12時に会議", now: now).first?.start, at(2026, 12, 10))
        XCTAssertEqual(candidates("明日午後12時に会議", now: now).first?.start, at(2026, 12, 10, 12))
        let end = candidates("明日22:00-翌1:00の勤務", now: now).first?.end
        XCTAssertEqual(end, at(2026, 12, 11, 1))
        XCTAssertEqual(candidates("明日22:00-1:00の勤務", now: now).first?.end, end)
    }

    func testYesterdayAndDayBeforeYesterday() {
        let now = at(2026, 12, 9)
        XCTAssertEqual(candidates("昨日の10時に会議", now: now).first?.start, at(2026, 12, 8, 10))
        XCTAssertEqual(candidates("おとといの10時に会議", now: now).first?.start, at(2026, 12, 7, 10))
    }

    func testSecondExplicitDateBecomesDateForFollowingItem() {
        let now = at(2026, 12, 9)
        let parsed = candidates("明日10時に会議\n明後日11時に会議\n14時に面談", now: now)
        XCTAssertEqual(parsed.map(\.start), [at(2026, 12, 10, 10), at(2026, 12, 11, 11), at(2026, 12, 11, 14)])
    }

    func testVagueTimeWithoutFreeSlotDoesNotProduceOverlappingEvent() {
        let day = at(2026, 12, 9)
        let event = MTEvent.make(title: "予定", calendarId: MTCalendar.selfId,
                                 start: at(2026, 12, 9, 17), end: at(2026, 12, 9, 19), now: day)
        let occurrences = expandAll([event], from: day, to: day + DAY, time: time)
        let result = candidates("夕方に会議", now: day, events: occurrences)
        XCTAssertNil(result.first?.start)
        XCTAssertEqual(result.first?.entity, .task)
    }

    func testDaylightSavingUsesLocalClockAndRejectsNonexistentTime() {
        let time = DomainTime(timeZone: TimeZone(identifier: "America/Los_Angeles")!)
        let now = at(2026, 3, 7, 0, time: time)
        XCTAssertEqual(candidates("明日10時に会議", now: now, time: time).first?.start, at(2026, 3, 8, 10, time: time))
        XCTAssertTrue(candidates("明日午前2時半に会議", now: now, time: time).isEmpty)
    }

    func testZeroDurationIsRejectedAndOtherCandidatesRemain() {
        let now = at(2026, 12, 9)
        let result = candidates("10時の会議 0分\n12時に面談", now: now)
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result.first?.start, at(2026, 12, 9, 12))
    }
}
