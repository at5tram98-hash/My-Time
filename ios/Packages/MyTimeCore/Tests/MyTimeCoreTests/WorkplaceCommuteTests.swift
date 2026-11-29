import XCTest
@testable import MyTimeCore

final class WorkplaceCommuteTests: XCTestCase {
    func testLegacyProfileRoundTripsWithoutCommute() throws {
        let original = Data(#"{"hourlyWage":1200,"address":"勤務先"}"#.utf8)
        let profile = try JSONDecoder().decode(PayProfile.self, from: original)
        XCTAssertEqual(profile.hourlyWage, 1200)
        XCTAssertNil(profile.commute)
        XCTAssertEqual(try JSONDecoder().decode(PayProfile.self, from: JSONEncoder().encode(profile)), profile)
    }

    func testCommuteRoundTripsAndCalculatesPreviousDayDeparture() throws {
        var profile = PayProfile()
        profile.commute = WorkplaceCommute(method: .walking, minutes: 20, buffer: 10)
        let saved = try JSONDecoder().decode(PayProfile.self, from: JSONEncoder().encode(profile))
        let route = try XCTUnwrap(saved.commute)
        let start: EpochMs = 24 * HOUR + 15 * MINUTE
        XCTAssertEqual(route.method, .walking)
        XCTAssertEqual(route.arrive(for: start), 24 * HOUR + 5 * MINUTE)
        XCTAssertEqual(route.depart(for: start), 24 * HOUR - 15 * MINUTE)
    }
}
