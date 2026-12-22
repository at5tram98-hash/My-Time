import XCTest
@testable import MyTimeCore

/// 繰り返しの予定の始まりを変えても、個別に変えた回が保たれるか
final class OccurrenceRekeyTests: XCTestCase {
    let time = DomainTime(timeZone: TimeZone(identifier: "Asia/Tokyo")!)
    /// 2026-10-05（月）
    var monday: EpochMs { day(2026, 10, 5) }

    func day(_ y: Int, _ m: Int, _ d: Int) -> EpochMs {
        time.ms(time.calendar.date(from: DateComponents(year: y, month: m, day: d))!)
    }
    func event(_ start: EpochMs, _ rule: RecurrenceRule) -> MTEvent {
        var e = MTEvent.make(title: "ゼミ", calendarId: MTCalendar.selfId, start: start, end: start + HOUR, now: monday, id: "e")
        e.recurrence = rule
        return e
    }
    func moved(_ old: MTEvent, to start: EpochMs, rule: RecurrenceRule? = nil) throws -> (OccurrenceRekey, MTEvent) {
        var new = old
        new.start = start; new.end = start + HOUR
        if let rule { new.recurrence = rule }
        let rekey = try XCTUnwrap(OccurrenceRekey(from: old, to: new, time: time))
        return (rekey, rekey.applied(to: new))
    }

    func testTimeChangeKeepsDeletedMovedAndStruckOccurrences() throws {
        var old = event(monday + 9 * HOUR, .init(freq: .weekly, byWeekday: [1, 3]))
        let wed = day(2026, 10, 7), nextMon = day(2026, 10, 12), nextWed = day(2026, 10, 14)
        var struck = RecurrenceException(originalStart: nextWed + 9 * HOUR, kind: .override)
        struck.raw = .object(["struck": .bool(true)])
        let movedTo = nextMon + 15 * HOUR
        old.exceptions = [.init(originalStart: wed + 9 * HOUR, kind: .cancelled),
                          .init(originalStart: nextMon + 9 * HOUR, kind: .override, start: movedTo, end: movedTo + HOUR), struck]
        let (_, new) = try moved(old, to: monday + 10 * HOUR + 30 * MINUTE)
        let out = expandEvent(new, from: monday, to: day(2026, 10, 15), time: time)
        XCTAssertEqual(out.map(\.start), [monday + 10 * HOUR + 30 * MINUTE, movedTo, nextWed + 10 * HOUR + 30 * MINUTE], "削除した回は戻らず、移動した回は移動先のまま")
        XCTAssertEqual(out.map(\.isStruck), [false, false, true])
    }

    /// 名前だけ変えた回（時刻は元のまま入っている）は新しい時刻へ。長さを変えた回はそのまま
    func testOccurrenceWithOnlyANewTitleFollowsTheTime() throws {
        var old = event(monday + 9 * HOUR, .init(freq: .daily))
        let tue = day(2026, 10, 6) + 9 * HOUR, wed = day(2026, 10, 7) + 9 * HOUR
        old.exceptions = [.init(originalStart: tue, kind: .override, start: tue, end: tue + HOUR, title: "発表"),
                          .init(originalStart: wed, kind: .override, start: wed, end: wed + 2 * HOUR)]
        let (_, new) = try moved(old, to: monday + 13 * HOUR)
        let out = expandEvent(new, from: monday, to: day(2026, 10, 8), time: time)
        XCTAssertEqual(out.map(\.start), [monday + 13 * HOUR, tue + 4 * HOUR, wed].sorted())
        let renamed = try XCTUnwrap(out.first { $0.title == "発表" })
        XCTAssertEqual(renamed.start, tue + 4 * HOUR)
        XCTAssertEqual(renamed.end, tue + 5 * HOUR)
    }

    func testSingleWeekdayFollowsTheNewDay() throws {
        var old = event(monday + 23 * HOUR, .init(freq: .weekly, byWeekday: [1]))
        old.exceptions = [.init(originalStart: day(2026, 10, 12) + 23 * HOUR, kind: .cancelled)]
        // 月曜23時 → 火曜0時30分（日付をまたぐ）
        let (rekey, new) = try moved(old, to: day(2026, 10, 6) + 30 * MINUTE, rule: .init(freq: .weekly, byWeekday: [2]))
        XCTAssertEqual(new.exceptions.map(\.originalStart), [day(2026, 10, 13) + 30 * MINUTE])
        XCTAssertEqual(expandEvent(new, from: monday, to: day(2026, 10, 21), time: time).map(\.start), [day(2026, 10, 6) + 30 * MINUTE, day(2026, 10, 20) + 30 * MINUTE])
        // 逆向きで元に戻る（取り消し）
        let back = try XCTUnwrap(OccurrenceRekey(from: new, to: old, time: time))
        XCTAssertEqual(rekey.key(day(2026, 10, 12) + 23 * HOUR).flatMap { back.key($0) }, day(2026, 10, 12) + 23 * HOUR)
    }

    func testSeveralWeekdaysKeepTheDate() throws {
        var old = event(monday + 9 * HOUR, .init(freq: .weekly, byWeekday: [1, 3]))
        old.exceptions = [.init(originalStart: day(2026, 10, 14) + 9 * HOUR, kind: .cancelled)]
        // 始まりだけ水曜へ。曜日の指定は同じなので、日付は動かさない
        let (_, new) = try moved(old, to: day(2026, 10, 7) + 11 * HOUR)
        XCTAssertEqual(new.exceptions.map(\.originalStart), [day(2026, 10, 14) + 11 * HOUR])
    }

    func testBiweeklyAndIntervalDays() throws {
        var weekly = event(monday + 9 * HOUR, .init(freq: .weekly, interval: 2, byWeekday: [1]))
        weekly.exceptions = [.init(originalStart: day(2026, 10, 19) + 9 * HOUR, kind: .cancelled)]
        // 1週ずらすと、隔週の回も1週ずれる
        XCTAssertEqual(try moved(weekly, to: day(2026, 10, 12) + 9 * HOUR).1.exceptions.map(\.originalStart), [day(2026, 10, 26) + 9 * HOUR])
        var daily = event(monday + 9 * HOUR, .init(freq: .daily, interval: 3))
        daily.exceptions = [.init(originalStart: day(2026, 10, 8) + 9 * HOUR, kind: .cancelled)]
        XCTAssertEqual(try moved(daily, to: day(2026, 10, 6) + 8 * HOUR).1.exceptions.map(\.originalStart), [day(2026, 10, 9) + 8 * HOUR])
    }

    func testMonthlyKeepsTheMonth() throws {
        var old = event(day(2026, 1, 10) + 9 * HOUR, .init(freq: .monthly))
        old.exceptions = [.init(originalStart: day(2026, 3, 10) + 9 * HOUR, kind: .cancelled)]
        let (_, new) = try moved(old, to: day(2026, 1, 31) + 10 * HOUR)
        XCTAssertEqual(new.exceptions.map(\.originalStart), [day(2026, 3, 31) + 10 * HOUR])
    }

    func testStruckFromAndDoneFollowAndOrphansStay() throws {
        var old = event(monday + 9 * HOUR, .init(freq: .daily))
        let from = day(2026, 10, 8) + 9 * HOUR, orphan = day(2026, 10, 9) + 7 * HOUR
        old.exceptions = [.init(originalStart: orphan, kind: .cancelled)]
        old.extra = .object(["struckFrom": .number(Double(from)), "subScheduleDone": .object([String(from): .array([.string("a")])])])
        let (rekey, new) = try moved(old, to: monday + 10 * HOUR)
        XCTAssertEqual(new.struckFrom, from + HOUR)
        XCTAssertNotNil(new.extra?["subScheduleDone"]?[String(from + HOUR)])
        XCTAssertNil(new.extra?["subScheduleDone"]?[String(from)])
        XCTAssertNil(rekey.key(orphan))
        XCTAssertEqual(new.exceptions.map(\.originalStart), [orphan], "結び付いていない古い記録は動かさない")
    }

    func testNothingToDoWhenStartIsTheSame() {
        let e = event(monday + 9 * HOUR, .init(freq: .daily))
        XCTAssertNil(OccurrenceRekey(from: e, to: e, time: time))
        var single = e
        single.recurrence = nil; single.start += HOUR; single.end += HOUR
        XCTAssertNil(OccurrenceRekey(from: e, to: single, time: time))
    }

    func testBelongingChecksMoveWithTheOccurrence() throws {
        let now = monday
        let repo = Repository(store: InMemoryStore(), clock: { now })
        let old = event(monday + 9 * HOUR, .init(freq: .daily))
        let item = BelongingItem(id: "i", name: "ノート")
        try repo.saveEvent(old, isNew: true, belongings: [item])
        let keys = [monday + 9 * HOUR, day(2026, 10, 6) + 9 * HOUR]
        var book = try repo.belongingsSnapshot(time: time)
        for (n, k) in keys.enumerated() {
            book.setChecked(["i"], on: true, context: .event(masterID: "e", key: String(k), at: k, title: "ゼミ"), at: now + EpochMs(n))
        }
        book.links["once:event:e:\(keys[0])"] = ["i"]
        var s = repo.settings()
        s.raw = s.raw.merging(.object([BelongingsBook.settingsKey: try JSONValue.from(book)]))
        repo.store.putSettings(s.json)

        let (rekey, _) = try moved(old, to: monday + 10 * HOUR)
        try repo.moveOccurrenceBelongings(eventId: "e", by: rekey)
        let after = try repo.belongingsSnapshot(time: time)
        XCTAssertEqual(Set(after.checks.keys), Set(keys.map { "event:e:\($0 + HOUR)" }))
        let first = try XCTUnwrap(after.checks["event:e:\(keys[0] + HOUR)"])
        XCTAssertEqual(first.context.occurrenceKey, String(keys[0] + HOUR))
        XCTAssertEqual(first.context.at, keys[0] + HOUR)
        XCTAssertEqual(first.updatedAt, now)
        XCTAssertEqual(after.links["once:event:e:\(keys[0] + HOUR)"], ["i"])
        XCTAssertNil(after.links["once:event:e:\(keys[0])"])
    }

    func testWeekdayFollowsTheStartOnlyWhenItWasTheSingleChoice() {
        let wed = RecurrenceRule(freq: .weekly, interval: 2, byWeekday: [3])
        XCTAssertEqual(wed.followingStart(from: 3, to: 4), RecurrenceRule(freq: .weekly, interval: 2, byWeekday: [4]))
        XCTAssertEqual(wed.followingStart(from: 2, to: 4), wed, "始まりと違う曜日を選んでいるときは変えない")
        let weekdays = RecurrenceRule(freq: .weekly, byWeekday: [1, 2, 3, 4, 5])
        XCTAssertEqual(weekdays.followingStart(from: 3, to: 6), weekdays)
        XCTAssertEqual(RecurrenceRule(freq: .daily).followingStart(from: 3, to: 4), RecurrenceRule(freq: .daily))
    }
}
