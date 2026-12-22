import XCTest
@testable import MyTimeCore

final class SubScheduleTests: XCTestCase {
    func item(_ id: String, _ lane: SubItem.Lane, _ s: Int, _ e: Int, done: Bool = false) -> SubItem {
        SubItem(id: id, lane: lane, title: id, startMin: s, endMin: e, done: done)
    }

    func testGapsOnlyInTheLaneAndLongEnough() {
        let xs = [item("a", .event, 0, 30), item("b", .event, 40, 60), item("c", .event, 90, 100), item("t", .task, 30, 90)]
        let g = SubSchedule.gaps(xs, lane: .event, total: 120)
        XCTAssertEqual(g.map(\.startMin), [60, 100], "10分の空きは出さない。タスクのレーンは関係ない")
        XCTAssertEqual(g.map(\.endMin), [90, 120])
        XCTAssertEqual(SubSchedule.gaps([], lane: .task, total: 60).map(\.endMin), [60], "何もなければ全体が空き")
        // 重なった札があっても、空きは重なりの終わりから
        let ov = [item("a", .event, 0, 50), item("b", .event, 10, 20)]
        XCTAssertEqual(SubSchedule.gaps(ov, lane: .event, total: 80).map(\.startMin), [50])
    }

    func testCopyFitsThisOccurrenceAndResetsDone() {
        var n = 0
        let src = [item("a", .event, 0, 30, done: true), item("b", .task, 50, 80), item("c", .event, 70, 90)]
        let out = SubSchedule.copy(src, total: 60) { n += 1; return "new\(n)" }
        XCTAssertEqual(out.map(\.title), ["a", "b"], "はみ出す札は外す")
        XCTAssertEqual(out.map(\.endMin), [30, 60], "途中で切れる札は終わりにそろえる")
        XCTAssertTrue(out.allSatisfy { !$0.done })
        XCTAssertEqual(Set(out.map(\.id)), ["new1", "new2"])
    }

    func testSnapshotCopyClipsBothEndsAndAllocatesIDsOnlyForKeptRows() {
        let source = [item("before", .event, -20, -1), item("crossing", .event, -1, 10, done: true),
                      item("after", .task, 14, 18)]
        var ids = 0
        let copied = SubSchedule.copy(source, total: 12) { ids += 1; return "id\(ids)" }
        XCTAssertEqual(copied.map(\.id), ["id1"])
        XCTAssertEqual(copied.map(\.startMin), [0])
        XCTAssertEqual(copied.map(\.endMin), [10])
        XCTAssertEqual(copied.map(\.done), [false])
        XCTAssertEqual(source[1].startMin, -1)
    }

    func testClampHandlesInvalidAndShortParentDurations() {
        XCTAssertEqual(SubSchedule.clamp(.min, .max, total: 0).0, 0)
        XCTAssertEqual(SubSchedule.clamp(.min, .max, total: -1).1, 0)
        XCTAssertEqual(SubSchedule.clamp(2, 3, total: 4).0, 0)
        XCTAssertEqual(SubSchedule.clamp(2, 3, total: 4).1, 4)
        XCTAssertEqual(SubSchedule.clamp(0, .max, total: .max).1, .max)
    }

    func testEqualSubSchedulePositionsUseStableColumnsAndOmitInvalidRows() {
        let a = item("a", .event, 0, 10)
        let b = item("b", .event, 0, 10)
        let invalid = item("invalid", .event, 5, 4)
        let first = SubSchedule.columns([b, invalid, a])
        let second = SubSchedule.columns([a, b, invalid])
        XCTAssertEqual(first["a"]?.col, 0)
        XCTAssertEqual(second["a"]?.col, 0)
        XCTAssertEqual(first["b"]?.of, 2)
        XCTAssertEqual(second["b"]?.of, 2)
        XCTAssertNil(first["invalid"])
    }

    func testDoneBelongsToOneOccurrenceOfARecurringEvent() {
        let time = DomainTime.current
        let d0 = time.startOfDay(1_790_000_000_000)
        var e = MTEvent.make(title: "授業", calendarId: MTCalendar.selfId, start: d0 + 9 * HOUR, end: d0 + 10 * HOUR, now: d0)
        e.recurrence = .init(freq: .daily)
        // 以前の、全部の回に付いていた「済み」は使わない
        e.extra = SubSchedule.write([item("a", .task, 0, 10, done: true), item("b", .task, 10, 20)], into: nil)
        let first = d0 + 9 * HOUR, second = time.addDays(d0, 1) + 9 * HOUR
        XCTAssertEqual(SubSchedule.items(of: e, originalStart: first).map(\.done), [false, false])
        var xs = SubSchedule.items(of: e, originalStart: first)
        xs[1].done = true
        e.extra = SubSchedule.write(xs, to: e, originalStart: first)
        XCTAssertEqual(SubSchedule.items(of: e, originalStart: first).map(\.done), [false, true])
        XCTAssertEqual(SubSchedule.items(of: e, originalStart: second).map(\.done), [false, false])
        // 展開した回の extra をそのまま読んでも同じ
        let days = expandEvent(e, from: d0, to: time.addDays(d0, 2), time: time)
        XCTAssertEqual(days.map { SubSchedule.items($0.event.extra).map(\.done) }, [[false, true], [false, false]])
        // 外した項目の印は残らない
        e.extra = SubSchedule.write([item("a", .task, 0, 10)], to: e, originalStart: second)
        XCTAssertNil(e.extra?["subScheduleDone"])
    }

    func testDoneStaysOnTheItemForASingleEvent() {
        var e = MTEvent.make(title: "会議", calendarId: MTCalendar.selfId, start: 0, end: HOUR, now: 0)
        e.extra = SubSchedule.write([item("a", .task, 0, 10, done: true)], to: e, originalStart: nil)
        XCTAssertEqual(SubSchedule.items(e.extra).map(\.done), [true])
        XCTAssertNil(e.extra?["subScheduleDone"])
    }

    func testDuplicateDropsStateThatBelongsToTheOriginal() {
        var e = MTEvent.make(title: "会議", calendarId: MTCalendar.selfId, start: 0, end: HOUR, now: 0)
        let base: JSONValue = .object(["struck": .bool(true), "struckFrom": .number(1), "timeTree": .object([:]), "bringChecked": .object([:]),
                                       "archivedAt": .number(1), "cleanupRestoredAt": .number(1),
                                       "subScheduleDone": .object([:]), "color": .string("#FF3B30")])
        e.extra = SubSchedule.write([item("a", .task, 0, 10, done: true)], into: base)
        let copy = e.extraForCopy(total: 60) { "new" }
        XCTAssertEqual((copy?.objectValue ?? [:]).keys.sorted(), ["color", "subSchedule"])
        XCTAssertEqual(SubSchedule.items(copy).map(\.id), ["new"])
        XCTAssertEqual(SubSchedule.items(copy).map(\.done), [false])
    }
}
