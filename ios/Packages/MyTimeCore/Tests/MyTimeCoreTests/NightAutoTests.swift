import XCTest
@testable import MyTimeCore

final class NightAutoTests: XCTestCase {
    func testPlacesMovesAndRemovesNight() throws {
        let repo = Repository(store: InMemoryStore(), clock: { EpochMs(Date().timeIntervalSince1970 * 1000) })
        let time = DomainTime.current
        let day = time.startOfDay(time.ms(Date()))
        let wd = time.weekday(day)
        XCTAssertTrue(try repo.autoPlaceNight(day: day, startMinute: 22 * 60, weekdays: [wd], minutes: 48, steps: 7, time: time))
        var t = try XCTUnwrap(repo.tasks().first { $0.isAutoNight })
        XCTAssertEqual(t.plannedStart, day + 22 * HOUR)
        XCTAssertEqual(t.plannedEnd, day + 22 * HOUR + 48 * MINUTE)
        // 同じ入力なら何も変えない
        XCTAssertFalse(try repo.autoPlaceNight(day: day, startMinute: 22 * 60, weekdays: [wd], minutes: 48, steps: 7, time: time))
        // 時刻を変えると動く（1件のまま）
        try repo.autoPlaceNight(day: day, startMinute: 21 * 60 + 30, weekdays: [wd], minutes: 48, steps: 7, time: time)
        XCTAssertEqual(repo.tasks().filter(\.isAutoNight).count, 1)
        t = try XCTUnwrap(repo.tasks().first { $0.isAutoNight })
        XCTAssertEqual(t.plannedStart, day + 21 * HOUR + 30 * MINUTE)
        // 曜日から外すと消える
        try repo.autoPlaceNight(day: day, startMinute: 22 * 60, weekdays: [], minutes: 48, steps: 7, time: time)
        XCTAssertEqual(repo.tasks().filter(\.isAutoNight).count, 0)
    }

    func testKeepsMovedNight() throws {
        let repo = Repository(store: InMemoryStore(), clock: { EpochMs(Date().timeIntervalSince1970 * 1000) })
        let time = DomainTime.current
        let day = time.startOfDay(time.ms(Date()))
        let wd = time.weekday(day)
        try repo.autoPlaceNight(day: day, startMinute: 22 * 60, weekdays: [wd], minutes: 30, steps: 3, time: time)
        var t = try XCTUnwrap(repo.tasks().first { $0.isAutoNight })
        t.plannedStart = day + 23 * HOUR; t.plannedEnd = day + 23 * HOUR + 30 * MINUTE
        try repo.saveTask(t, isNew: false)
        // 手で動かした分は置き直さない・消さない
        try repo.autoPlaceNight(day: day, startMinute: 21 * 60, weekdays: [], minutes: 30, steps: 3, time: time)
        XCTAssertEqual(repo.tasks().first { $0.isAutoNight }?.plannedStart, day + 23 * HOUR)
    }

    func testPrunesStaleUntouchedNights() throws {
        let time = DomainTime.current
        let repo = Repository(store: InMemoryStore(), clock: { 0 })
        let today = time.startOfDay(time.ms(Date()))
        let yesterday = time.addDays(today, -1)
        try repo.autoPlaceNight(day: yesterday, startMinute: 22 * 60, weekdays: Set(0...6), minutes: 30, steps: 3, time: time)
        try repo.autoPlaceNight(day: today, startMinute: 22 * 60, weekdays: Set(0...6), minutes: 30, steps: 3, time: time)
        XCTAssertTrue(try repo.pruneStaleNights(before: today, time: time))
        XCTAssertEqual(repo.tasks().filter(\.isAutoNight).count, 1)
        XCTAssertFalse(try repo.pruneStaleNights(before: today, time: time))
    }
}
