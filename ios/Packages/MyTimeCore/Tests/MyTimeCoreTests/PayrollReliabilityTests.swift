import Foundation
import XCTest
@testable import MyTimeCore

final class PayrollReliabilityTests: XCTestCase {
    private let time = DomainTime(timeZone: TimeZone(identifier: "Asia/Tokyo")!)

    private func at(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, time: DomainTime? = nil) -> EpochMs {
        let clock = time ?? self.time
        return clock.ms(clock.calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!)
    }

    private func employer(_ id: String, profile: PayProfile) throws -> MTEmployer {
        MTEmployer(json: .object(["id": .string(id), "name": .string(id), "pay": try JSONValue.from(profile)]))
    }

    func testMoneyInputAcceptsCommonJapaneseFormatsAndRejectsMalformedGroups() {
        XCTAssertEqual(parsePayrollAmount("￥１２，３４５円"), 12_345)
        XCTAssertEqual(parsePayrollAmount(" 0 "), 0)
        XCTAssertEqual(parsePayrollAmount("1,200,000"), 1_200_000)
        for input in ["1,,200", "100,20", "-300", "123円45", "10.5", "¥", "１２３，", String(repeating: "9", count: 40)] {
            XCTAssertNil(parsePayrollAmount(input), input)
        }
    }

    func testNightPremiumUsesLocalClockDuringSpringClockChange() {
        let time = DomainTime(timeZone: TimeZone(identifier: "America/Los_Angeles")!)
        let start = at(2026, 3, 8, 0, time: time)
        let end = at(2026, 3, 8, 7, time: time)
        XCTAssertEqual(PayCalculator.nightOverlap(start: start, end: end, from: 0, to: 5 * 60, time: time), 4 * 60)
    }

    func testNightPremiumDoesNotTreatEqualEndpointsAsAllDay() {
        let start = at(2026, 12, 9, 20)
        let end = at(2026, 12, 10, 6)
        XCTAssertEqual(PayCalculator.nightOverlap(start: start, end: end, from: 120, to: 120, time: time), 0)
        XCTAssertEqual(PayCalculator.nightOverlap(start: start, end: end, from: -1, to: 500, time: time), 0)
        XCTAssertEqual(PayCalculator.nightOverlap(start: start, end: end, from: 22 * 60, to: 5 * 60, time: time), 420)
    }

    func testPayCalculatorHandlesInvalidImportedValues() throws {
        let start = at(2026, 12, 9, 8)
        let end = start + HOUR
        var profile = PayProfile()
        profile.hourlyWage = 1200
        profile.transportMode = .roundTrip
        profile.transportAmount = -100
        profile.premiums = [.init(kind: .overtime, rate: .infinity, thresholdMinutes: -20)]
        let result = try XCTUnwrap(PayCalculator.shift(start: start, end: end, profile: profile, time: time))
        XCTAssertEqual(result.pay, 1200)
        XCTAssertEqual(result.transport, 0)
        profile.transportAmount = .max
        XCTAssertNil(PayCalculator.shift(start: start, end: end, profile: profile, time: time))
        profile.transportAmount = 0
        profile.hourlyWage = Double.greatestFiniteMagnitude
        XCTAssertNil(PayCalculator.shift(start: start, end: end, profile: profile, time: time))
    }

    func testPayCalculatorChoosesLongestBreakForSameThreshold() {
        var profile = PayProfile()
        profile.breakRules = [.init(overMinutes: 120, breakMinutes: 10), .init(overMinutes: 120, breakMinutes: 20)]
        let start = at(2026, 12, 9, 8)
        XCTAssertEqual(PayCalculator.shift(start: start, end: start + 3 * HOUR, profile: profile)?.breakMinutes, 20)
    }

    func testPayrollOmitsCancelledAllDayAndDuplicateEntriesButKeepsArchivedShifts() throws {
        let start = at(2026, 12, 9, 8)
        let pay = PayProfile()
        let employer = try employer("shop", profile: pay)
        var archived = MTEvent.make(title: "勤務", calendarId: MTCalendar.selfId, start: start, end: start + HOUR, now: start)
        archived.employerId = employer.id
        archived.extra = .object(["archivedAt": .number(Double(start + DAY))])
        var struck = archived
        struck.id = "struck"
        struck.extra = .object(["struck": .bool(true)])
        var allDay = archived
        allDay.id = "all-day"
        allDay.extra = .object(["allDay": .bool(true)])
        let occurrences = expandAll([archived, archived, struck, allDay], from: start, to: start + DAY, time: time)
        XCTAssertEqual(Payroll.lines(occurrences: occurrences, employers: [employer, employer], time: time).map(\.id), [archived.id])
    }

    func testPayrollExportIncludesFullClosingPeriodAndSelectedEmployersOnly() throws {
        var profile = PayProfile()
        profile.hourlyWage = 1_200
        profile.closingDay = 10
        profile.transportMode = .monthly
        profile.transportAmount = 300
        let shop = try employer("shop", profile: profile)
        let excluded = try employer("excluded", profile: profile)
        let from = at(2026, 12, 1)
        let to = at(2027, 1, 1)
        let shifts = [
            ("nov", shop.id, at(2026, 11, 29, 8)),
            ("dec", shop.id, at(2026, 12, 2, 8)),
            ("other", excluded.id, at(2026, 12, 3, 8)),
        ].map { id, employer, start in
            var event = MTEvent.make(title: id, calendarId: MTCalendar.selfId, start: start, end: start + HOUR, now: from, id: id)
            event.employerId = employer
            return event
        }
        let lines = Payroll.lines(occurrences: expandAll(shifts, from: at(2026, 11, 1), to: to, time: time),
                                  employers: [shop, excluded], time: time)
        let result = PayrollExport.selected(employers: [shop], lines: lines, confirmed: [], from: from, to: to,
                                            now: from, includeShifts: true, time: time)
        XCTAssertEqual(result.shifts.map(\.id), ["dec"])
        XCTAssertEqual(result.periods.map(\.predicted), [2_700])
        XCTAssertTrue(result.periods.allSatisfy { $0.employerId == shop.id })
    }

    func testPayrollExportIncludesLatestConfirmedPeriodWithoutShiftHistory() throws {
        let shop = try employer("shop", profile: PayProfile())
        let start = at(2026, 12, 1)
        let end = at(2027, 1, 1)
        let closing = at(2026, 12, 31)
        let earlier = ConfirmedPay(employerId: shop.id, closing: closing, amount: 1_000, confirmedAt: closing)
        let later = ConfirmedPay(employerId: shop.id, closing: closing, amount: 1_100, confirmedAt: closing + DAY)
        let export = PayrollExport.selected(employers: [shop], lines: [], confirmed: [earlier, later],
                                            from: start, to: end, now: end, includeShifts: false, time: time)
        let period = try XCTUnwrap(export.periods.first)
        XCTAssertEqual(period.confirmedAmount, 1_100)
        XCTAssertEqual(period.payday, at(2027, 1, 25))
        XCTAssertEqual(period.predicted, 0)
        XCTAssertTrue(export.shifts.isEmpty)
    }
}
