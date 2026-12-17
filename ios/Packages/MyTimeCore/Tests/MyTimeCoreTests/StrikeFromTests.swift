import XCTest
@testable import MyTimeCore

/// 繰り返しの予定の「この回以降を中止」
final class StrikeFromTests: XCTestCase {
    func testStrikeFromAndUndo() throws {
        let time = DomainTime.current
        let d0 = time.startOfDay(time.ms(Date()))
        let repo = Repository(store: InMemoryStore(), clock: { d0 })
        var e = MTEvent.make(title: "ゼミ", calendarId: MTCalendar.selfId, start: d0 + 9 * HOUR, end: d0 + 10 * HOUR, now: d0)
        e.recurrence = .init(freq: .daily)
        try repo.saveEvent(e, isNew: true)
        func struck() -> [Bool] {
            expandAll([repo.event(e.id)!], from: d0, to: time.addDays(d0, 5), time: time).sorted { $0.start < $1.start }.map(\.isStruck)
        }
        XCTAssertEqual(struck(), [false, false, false, false, false])
        try repo.setStruckFrom(eventId: e.id, from: time.addDays(d0, 2) + 9 * HOUR)
        XCTAssertEqual(struck(), [false, false, true, true, true])
        // この回だけ中止をやめる（以降のほかの回は中止のまま）
        try repo.setStruck(eventId: e.id, originalStart: time.addDays(d0, 3) + 9 * HOUR, struck: false)
        XCTAssertEqual(struck(), [false, false, true, false, true])
        try repo.setStruckFrom(eventId: e.id, from: nil)
        XCTAssertEqual(struck(), [false, false, false, false, false])
    }
}
