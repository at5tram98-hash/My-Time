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

    func testFindsTheNightThatWasStartedEvenAfterMidnight() {
        let time = DomainTime.current
        let day = time.startOfDay(1_790_000_000_000), next = time.addDays(day, 1)
        func night(_ id: String, _ d: EpochMs, at: EpochMs) -> MTTask {
            var t = MTTask.make(title: "夜の準備", now: day, id: id)
            t.plannedStart = at; t.plannedEnd = at + HOUR
            t.extra = .object(["autoNight": .object(["day": .number(Double(d))])])
            return t
        }
        var tonight = night("a", day, at: day + 23 * HOUR)
        let tomorrow = night("b", next, at: next + 23 * HOUR)
        let startedAt = day + 23 * HOUR + 30 * MINUTE
        XCTAssertEqual(NightAuto.task(in: [tomorrow, tonight], startedAt: startedAt, time: time)?.id, "a")
        // 次の日の分を手で今日へ動かしていても、進めている方を選ぶ
        tonight.status = .running
        let pulled = night("c", next, at: day + 21 * HOUR)
        XCTAssertEqual(NightAuto.task(in: [pulled, tonight], startedAt: startedAt, time: time)?.id, "a")
        XCTAssertNil(NightAuto.task(in: [tomorrow], startedAt: startedAt, time: time))
    }

    /// 新しい端末が自動で夜を置いたあとでも、移行ファイルを読み込める
    func testTransferReplacesAutoPlacedNight() throws {
        let time = DomainTime.current, day = time.startOfDay(1_790_000_000_000), wd = time.weekday(day)
        let old = InMemoryStore(), new = InMemoryStore()
        for (store, at) in [(old, day), (new, day + HOUR)] {
            let repo = Repository(store: store, clock: { at })
            XCTAssertTrue(try repo.autoPlaceNight(day: day, startMinute: 22 * 60, weekdays: [wd], minutes: 48, steps: 7, time: time))
        }
        old.putSettings(.object(["key": .string("app"), "mark": .string("旧")]))
        let file = try DeviceTransfer.read(DeviceTransfer.export(store: old, now: day))
        XCTAssertGreaterThan(try DeviceTransfer.importAddOnly(file, into: new, now: day + 2 * HOUR), 0)
        XCTAssertEqual(new.settings()?["mark"]?.stringValue, "旧")
    }
}
