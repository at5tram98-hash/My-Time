import XCTest
@testable import MyTimeCore

/// 10.5：移動中（出発から到着まで）の計算
final class Transit105Tests: XCTestCase {
    let time = DomainTime(timeZone: TimeZone(identifier: "Asia/Tokyo")!)
    var day: EpochMs { time.startOfDay(1_794_793_200_000) }
    func at(_ h: Int, _ m: Int = 0) -> EpochMs { day + EpochMs(h * 60 + m) * MINUTE }
    func occ(_ id: String, _ a: EpochMs, _ b: EpochMs) -> EventOccurrence {
        let e = MTEvent.make(title: id, calendarId: MTCalendar.selfId, start: a, end: b, now: day, id: id)
        return EventOccurrence(id: id, masterId: id, originalStart: nil, event: e, start: a, end: b, title: id)
    }
    lazy var o = occ("面談", at(10), at(11))
    func leave(buffer: Int = 10) -> DepartureLeave { DepartureLeave(at: at(9, 20), minutes: 40, manual: false, from: "自宅", to: "大学", buffer: buffer) }
    let legs = [TravelLeg(id: "a", mode: .walk, from: "自宅", to: "駅", departMin: -40, arriveMin: -30),
                TravelLeg(id: "b", mode: .bus, from: "駅", to: "大学", departMin: -25, arriveMin: -10)]
    func trip(_ now: EpochMs, _ mark: TripMark? = nil, buffer: Int = 10) -> DashboardBrief.Transit? {
        DashboardBrief.transit(to: o, leave: leave(buffer: buffer), legs: legs, mark: mark, now: now)
    }

    func testMovesFromLeaveToArrival() throws {
        XCTAssertNil(trip(at(9, 19)))
        let t = try XCTUnwrap(trip(at(9, 35)))
        XCTAssertEqual(t.phase, .moving); XCTAssertEqual(t.share(at: at(9, 35)), 0.5, accuracy: 0.001); XCTAssertEqual(t.minutesLeft(at: at(9, 35)), 15)
        XCTAssertEqual(trip(at(9, 50))?.phase, .arrived)
        XCTAssertNil(trip(at(10)))
    }
    func testModeFollowsLegsAndWaits() throws {
        let t = try XCTUnwrap(trip(at(9, 22)))
        XCTAssertEqual(t.mode(at: at(9, 22)), .walk)
        XCTAssertEqual(t.mode(at: at(9, 32)), .bus, "乗り換えの待ちは、次に乗るもの")
    }
    func testMarks() throws {
        XCTAssertNil(trip(at(9, 40), TripMark(held: true)))
        let late = try XCTUnwrap(trip(at(10, 5), TripMark(left: at(9, 40), held: true), buffer: 0))
        XCTAssertEqual(late.phase, .moving); XCTAssertEqual(late.late, 20); XCTAssertEqual(late.arriveAt, at(10, 20))
        XCTAssertEqual(late.legs[0].start, at(9, 40), "区間も出た時刻に合わせる")
        XCTAssertEqual(trip(at(9, 10), TripMark(left: at(9)))?.arriveAt, at(9, 30), "早く出た")
        XCTAssertEqual(trip(at(9, 40), TripMark(arrived: at(9, 40)))?.phase, .arrived)
    }
    func testReturn() {
        let back = ReturnTrip(from: "大学", at: at(11), minutes: 30)
        func t(_ now: EpochMs, _ m: TripMark? = nil) -> DashboardBrief.Transit? { DashboardBrief.transit(back: back, after: o, home: "自宅", mark: m, now: now) }
        XCTAssertEqual(t(at(11, 10))?.to, "自宅"); XCTAssertNil(t(at(11, 30))); XCTAssertNil(t(at(11, 10), TripMark(held: true)))
        XCTAssertNil(t(at(11, 10), TripMark(arrived: at(11, 9))))
    }
    func testWindowPutsTripFirst() throws {
        let stops = (0..<6).map { DashboardBrief.Stop(id: "\($0)", kind: .task, title: "\($0)", at: at(9 + $0), state: $0 == 0 ? .current : .ahead, ref: .task("\($0)")) }
        let w = DashboardBrief.routeWindow(stops, phase: .today, transit: trip(at(9, 30)))
        XCTAssertEqual(w.current?.kind, .travel); XCTAssertEqual(w.stops.map(\.id), ["0", "1", "2", "3"]); XCTAssertEqual(w.rest, 2)
        XCTAssertEqual(DashboardBrief.routeWindow(stops, phase: .today, transit: trip(at(9, 55))).current?.id, "0", "着いたあとは、いつもの並び")
    }
}
