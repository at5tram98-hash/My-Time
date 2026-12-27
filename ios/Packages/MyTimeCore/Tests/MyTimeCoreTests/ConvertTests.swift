import XCTest
@testable import MyTimeCore

final class ConvertTests: XCTestCase {
    let time = DomainTime(timeZone: TimeZone(identifier: "Asia/Tokyo")!)
    var day: EpochMs { time.startOfDay(1_794_711_600_000) }
    func at(_ h: Int, _ m: Int = 0, _ d: Int = 0) -> EpochMs { time.addDays(day, d) + EpochMs(h) * HOUR + EpochMs(m) * MINUTE }
    var store: InMemoryStore!
    var repo: Repository!

    override func setUp() {
        store = InMemoryStore()
        repo = Repository(store: store, clock: { [unowned self] in at(8) })
        try! repo.ensureDefaults()
    }

    private func makeEvent(id: String = "e", recurring: Bool = false) throws -> MTEvent {
        var e = MTEvent.make(title: "打ち合わせ", calendarId: MTCalendar.selfId, start: at(10), end: at(12), now: at(8), id: id, timeZone: "Asia/Tokyo")
        e.notes = "資料を持っていく"
        e.classInfo = .object(["room": .string("6301")])
        if recurring { e.recurrence = RecurrenceRule(freq: .daily) }
        let items = [SubItem(id: "s1", lane: .event, title: "説明", startMin: 0, endMin: 30, done: true, place: "会議室"),
                     SubItem(id: "s2", lane: .task, title: "質問", startMin: 30, endMin: 60)]
        e.extra = SubSchedule.write(items, into: .object(["place": .object(["name": .string("大学")]), "color": .string("#FF0000"), "notifies": .array([.number(10)])]))
        try repo.saveEvent(e, isNew: true, belongings: [BelongingItem(id: "pen", name: "ペン")])
        return repo.event(id)!
    }

    func testEventRoundTripKeepsEverything() throws {
        _ = try makeEvent()
        let toTask = try repo.convertEventToTask("e", time: time)
        XCTAssertNil(repo.event("e"))
        let t = try XCTUnwrap(repo.task(toTask.id))
        XCTAssertNotEqual(t.id, "e")
        XCTAssertEqual(t.title, "打ち合わせ"); XCTAssertEqual(t.notes, "資料を持っていく")
        XCTAssertEqual(t.plannedStart, at(10)); XCTAssertEqual(t.plannedEnd, at(12))
        XCTAssertEqual(t.location, "大学"); XCTAssertEqual(t.notifyMinutesBefore, 10)
        let subs = repo.subtasks().filter { $0.taskId == t.id }
        XCTAssertEqual(subs.map(\.title), ["説明", "質問"]); XCTAssertEqual(subs.map(\.done), [true, false])
        XCTAssertEqual(try repo.belongingsSnapshot(time: time).selection(for: "task:\(t.id)").map(\.id), ["pen"])

        let toEvent = try repo.convertTaskToEvent(t.id, time: time)
        let e = try XCTUnwrap(repo.event(toEvent.id))
        XCTAssertNil(repo.task(t.id)); XCTAssertTrue(repo.subtasks().isEmpty)
        XCTAssertEqual(e.start, at(10)); XCTAssertEqual(e.end, at(12)); XCTAssertEqual(e.notes, "資料を持っていく")
        XCTAssertEqual(e.classInfo?["room"]?.stringValue, "6301"); XCTAssertEqual(e.colorOverride, "#FF0000"); XCTAssertEqual(e.placeName, "大学")
        let items = SubSchedule.items(e.extra)
        XCTAssertEqual(items.map(\.startMin), [0, 30]); XCTAssertEqual(items.map(\.lane), [.event, .task])
        XCTAssertEqual(items.first?.place, "会議室"); XCTAssertEqual(items.first?.done, true)
        XCTAssertEqual(try repo.belongingsSnapshot(time: time).selection(for: "event:\(e.id)").map(\.id), ["pen"])
        // 控えは入れ子にならない
        XCTAssertNil(e.extra?["convertedFrom"]?["snapshot"]?["extra"]?["convertedFrom"])
    }

    func testTaskRoundTripKeepsTaskOnlyFields() throws {
        var t = MTTask.make(title: "レポート", now: at(8), id: "t", timeZone: "Asia/Tokyo")
        t.plannedStart = at(13); t.plannedEnd = at(14); t.priority = 2; t.flagged = true; t.category = "学校"
        t.assignment = .object(["deadline": .number(Double(at(23)))]); t.extra = .object(["autoStart": .bool(true)])
        try repo.saveTask(t, isNew: true)
        try repo.addSubtask(taskId: "t", title: "下書き")
        try repo.addSubtask(taskId: "t", title: "見直し")
        let e = try repo.convertTaskToEvent("t", time: time)
        let event = try XCTUnwrap(repo.event(e.id))
        XCTAssertNil(event.extra?["autoStart"])
        XCTAssertEqual(SubSchedule.items(event.extra).map(\.startMin), [0, 30])
        try repo.moveEvent(e.id, newStart: at(15))
        let back = try XCTUnwrap(repo.task(try repo.convertEventToTask(e.id, time: time).id))
        XCTAssertEqual(back.priority, 2); XCTAssertTrue(back.flagged); XCTAssertEqual(back.category, "学校")
        XCTAssertEqual(back.deadline, at(23)); XCTAssertTrue(back.isAutoStart); XCTAssertEqual(back.plannedStart, at(15))
        XCTAssertEqual(repo.subtasks().map(\.title), ["下書き", "見直し"])
    }

    func testUndoRestoresOriginals() throws {
        let original = try makeEvent()
        var prep = MTTask.make(title: "資料の印刷", now: at(8), id: "prep"); prep.sourceEventId = "e"
        try repo.saveTask(prep, isNew: true)
        let undo = try repo.convertEventToTask("e", time: time)
        XCTAssertNil(repo.task("prep")?.sourceEventId)
        XCTAssertEqual(repo.task(undo.id)?.extra?["dependsOn"]?.arrayValue, [.string("prep")])
        try repo.undoConversion(undo)
        XCTAssertEqual(repo.event("e")?.json, original.json)
        XCTAssertEqual(repo.task("prep")?.sourceEventId, "e")
        XCTAssertNil(repo.task(undo.id)); XCTAssertTrue(repo.subtasks().isEmpty)
    }

    func testPrepFollowsRoundTrip() throws {
        _ = try makeEvent()
        var prep = MTTask.make(title: "資料の印刷", now: at(8), id: "prep"); prep.sourceEventId = "e"
        try repo.saveTask(prep, isNew: true)
        let t = try repo.convertEventToTask("e", time: time)
        let e = try repo.convertTaskToEvent(t.id, time: time)
        XCTAssertEqual(repo.task("prep")?.sourceEventId, e.id)
        XCTAssertNil(repo.task("prep")?.extra?["convertedLink"])
    }

    func testUndoRefusesAfterChange() throws {
        _ = try makeEvent()
        let undo = try repo.convertEventToTask("e", time: time)
        var t = try XCTUnwrap(repo.task(undo.id)); t.title = "変えた"
        try repo.saveTask(t, isNew: false)
        XCTAssertThrowsError(try repo.undoConversion(undo))
        XCTAssertEqual(repo.task(undo.id)?.title, "変えた")
        XCTAssertNil(repo.event("e"))
    }

    func testRecurringConvertsOnlyOneOccurrence() throws {
        let master = try makeEvent(recurring: true)
        XCTAssertThrowsError(try repo.convertEventToTask("e", time: time))
        let undo = try repo.convertEventToTask("e", originalStart: at(10, 0, 1), time: time)
        XCTAssertEqual(repo.task(undo.id)?.plannedStart, at(10, 0, 1))
        let left = expandEvent(try XCTUnwrap(repo.event("e")), from: at(0), to: at(0, 0, 3), time: time)
        XCTAssertEqual(left.map(\.start), [at(10), at(10, 0, 2)])
        XCTAssertThrowsError(try repo.convertEventToTask("e", originalStart: at(10, 0, 1), time: time))
        try repo.undoConversion(undo)
        XCTAssertEqual(repo.event("e")?.json, master.json)
    }

    func testAllDayAndCheckTimes() throws {
        var e = MTEvent.make(title: "休み", calendarId: MTCalendar.selfId, start: at(0), end: at(0, 0, 1), now: at(8), id: "all", timeZone: "Asia/Tokyo")
        e.extra = .object(["allDay": .bool(true)])
        try repo.saveEvent(e, isNew: true)
        let t = try XCTUnwrap(repo.task(try repo.convertEventToTask("all", time: time).id))
        XCTAssertEqual(t.onDay, at(0)); XCTAssertNil(t.plannedStart)
        let back = try XCTUnwrap(repo.event(try repo.convertTaskToEvent(t.id, time: time).id))
        XCTAssertTrue(back.allDay); XCTAssertEqual(back.start, at(0)); XCTAssertEqual(back.end, at(0, 0, 1))

        var check = MTTask.make(title: "薬", kind: .check, now: at(8), id: "c"); check.checkAt = at(9)
        try repo.saveTask(check, isNew: true)
        let made = try XCTUnwrap(repo.event(try repo.convertTaskToEvent("c", time: time).id))
        XCTAssertEqual(made.end - made.start, 15 * MINUTE)
    }

    func testRefusals() throws {
        var t = MTTask.make(title: "作業", now: at(8), id: "t")
        try repo.saveTask(t, isNew: true)
        XCTAssertThrowsError(try repo.convertTaskToEvent("t", time: time)) // 日時がない
        try repo.taskAction("t", .start)
        XCTAssertThrowsError(try repo.convertTaskToEvent("t", start: at(9), end: at(10), time: time)) // 実行中
        t = MTTask.make(title: "朝", now: at(8), id: "m"); t.plannedStart = at(9); t.plannedEnd = at(10)
        t.extra = .object(["spec": .object(["type": .string("morning")])])
        try repo.saveTask(t, isNew: true)
        XCTAssertThrowsError(try repo.convertTaskToEvent("m", time: time))
        _ = try makeEvent()
        try repo.setStruck(eventId: "e", originalStart: nil, struck: true)
        XCTAssertThrowsError(try repo.convertEventToTask("e", time: time))
        XCTAssertNotNil(repo.event("e"))
    }

    /// 同期へ、作った記録と消した記録の両方が並ぶ
    func testOutboxHasBothSides() throws {
        _ = try makeEvent()
        let before = store.outbox().count
        let undo = try repo.convertEventToTask("e", time: time)
        let ops = store.outbox().dropFirst(before).map { "\($0["entity"]?.stringValue ?? ""):\($0["entityId"]?.stringValue ?? ""):\($0["op"]?.stringValue ?? "")" }
        XCTAssertTrue(ops.contains("task:\(undo.id):put")); XCTAssertTrue(ops.contains("event:e:delete"))
    }
}
