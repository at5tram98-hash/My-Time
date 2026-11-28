import XCTest
@testable import MyTimeCore

final class BelongingsAndCleaningV4Tests: XCTestCase {
    private let time = DomainTime(timeZone: TimeZone(identifier: "Asia/Tokyo")!)
    private func event(_ id: String, name: String = "授業", items: [String] = []) -> MTEvent {
        var e = MTEvent.make(title: name, calendarId: "self", start: 10 * HOUR, end: 11 * HOUR, now: 0, id: id)
        e.extra = .object(["bring": .array(items.map(\.json)), "unrelated": "keep".json]); return e
    }

    func testMigrationIsNonDestructiveIdempotentAndDoesNotMergeNames() throws {
        let store = InMemoryStore()
        let r = Repository(store: store, clock: { 20 * HOUR })
        try r.saveEvent(event("one", items: ["鍵", "鍵"]), isNew: true)
        try r.saveEvent(event("two", items: ["鍵"]), isNew: true)
        let before = r.events().map(\.json).sorted { ($0["id"]?.stringValue ?? "") < ($1["id"]?.stringValue ?? "") }
        try r.migrateBelongings(time: time)
        let first = store.settings()
        try r.migrateBelongings(time: time)
        XCTAssertEqual(first, store.settings())
        XCTAssertEqual(before, r.events().map(\.json).sorted { ($0["id"]?.stringValue ?? "") < ($1["id"]?.stringValue ?? "") })
        let book = try r.belongingsSnapshot(time: time)
        let ids = book.combinedIDs(sources: ["event:one", "event:two"])
        XCTAssertEqual(ids.count, 3, "Equal names do not establish identity across old list slots or sources")
        XCTAssertEqual(Set(ids).count, 3)
    }

    func testSharedIdentityRenameAndRemovalPreserveOtherSourcesAndHistory() throws {
        let repo = Repository(store: InMemoryStore(), clock: { 10 * HOUR })
        let item = BelongingItem(id: "shared-student-id", name: "学生証")
        try repo.saveEvent(event("a"), isNew: true, belongings: [item])
        try repo.saveEvent(event("b"), isNew: true, belongings: [item])
        let context = BelongingsCheckContext.event(masterID: "a", key: "one", at: 10 * HOUR, title: "授業")
        try repo.setBelongingsChecked([item.id], on: true, context: context)
        try repo.renameBelonging(item.id, to: "大学の学生証")
        XCTAssertEqual(repo.event("a")?.extra?["bring"]?.arrayValue?.first?.stringValue, "大学の学生証")
        XCTAssertEqual(repo.event("b")?.extra?["bring"]?.arrayValue?.first?.stringValue, "大学の学生証")
        try repo.saveEvent(repo.event("a")!, isNew: false, belongings: [])
        let book = try repo.belongingsSnapshot()
        XCTAssertEqual(book.links["event:a"], [])
        XCTAssertEqual(book.links["event:b"], [item.id])
        XCTAssertEqual(book.checks[context.id]?.names[item.id], "学生証", "Recorded names are historical snapshots")
        XCTAssertTrue(book.checks[context.id]?.checkedIDs.contains(item.id) == true)
        try repo.archiveBelonging(item.id)
        XCTAssertEqual(try repo.belongingsSnapshot().links["event:b"], [item.id])
        try repo.setBelongingArchived(item.id, archived: false)
        XCTAssertNil(try repo.belongingsSnapshot().item(item.id)?.archivedAt)
    }

    func testOutingAndDayChecksDoNotLeak() throws {
        let repo = Repository(store: InMemoryStore(), clock: { 100 })
        let item = BelongingItem(id: "wallet", name: "財布")
        try repo.saveEverydayBelongings([item], enabled: true)
        let a = BelongingsCheckContext.morning(runID: "run-a", finishedAt: 100)
        let b = BelongingsCheckContext.morning(runID: "run-b", finishedAt: 200)
        try repo.setBelongingsChecked([item.id], on: true, context: a)
        try repo.completeBelongings(context: a, requiredIDs: [item.id])
        let book = try repo.belongingsSnapshot()
        XCTAssertEqual(book.checks[a.id]?.completedAt, 100)
        XCTAssertNil(book.checks[b.id])
        XCTAssertThrowsError(try repo.completeBelongings(context: b, requiredIDs: [item.id]))
        XCTAssertNil(book.checks[BelongingsCheckContext.day("2026-12-01", at: DAY).id])
    }

    func testLegacyTaskChecksAreImportedOnlyOnceAndNeverCopiedToTomorrow() throws {
        var now: EpochMs = 10 * HOUR
        let repo = Repository(store: InMemoryStore(), clock: { now })
        var task = MTTask.make(title: "持ち物", now: now, id: "list")
        task.extra = .object(["spec": .object(["type": "belongings".json, "details": .object(["items": .array([.object(["id": "wallet".json, "name": "財布".json, "done": .bool(true)])])])])])
        try repo.saveTask(task, isNew: true); try repo.migrateBelongings(time: time)
        let first = try repo.belongingsSnapshot(time: time).checks
        XCTAssertEqual(first.count, 1)
        now += DAY
        try repo.migrateBelongings(time: time)
        XCTAssertEqual(try repo.belongingsSnapshot(time: time).checks, first)
    }

    func testCancelledDraftHasNoPersistedAssociationAndFailureRollsBackBothWrites() throws {
        let store = FailingBelongingsStore()
        let r = Repository(store: store, clock: { 100 })
        try r.saveEvent(event("e"), isNew: true)
        let beforeEvent = r.event("e")?.json, beforeSettings = store.settings()
        var draft = try r.belongingsSnapshot()
        try draft.setSelection([.init(id: "draft-item", name: "名札")], for: "event:e")
        XCTAssertNil(try r.belongingsSnapshot().item("draft-item"))
        store.fail = true
        XCTAssertThrowsError(try r.saveEvent(event("e"), isNew: false, belongings: [.init(id: "draft-item", name: "名札")]))
        XCTAssertEqual(r.event("e")?.json, beforeEvent)
        XCTAssertEqual(store.settings(), beforeSettings)
    }

    func testCorruptCatalogIsNotSilentlyReplaced() throws {
        let store = InMemoryStore()
        let r = Repository(store: store)
        store.putSettings(.object([BelongingsBook.settingsKey: "invalid".json, "other": "preserved".json]))
        let before = store.settings()
        XCTAssertThrowsError(try r.saveEvent(event("e"), isNew: true, belongings: [.init(name: "財布")]))
        XCTAssertNil(r.event("e")); XCTAssertEqual(store.settings(), before)
    }

    func testDedicatedBelongingsCompletionUsesActualTimeAndDoesNotCompleteOtherTasks() throws {
        var now: EpochMs = 100
        let r = Repository(store: InMemoryStore(), clock: { now })
        let item = BelongingItem(id: "shared", name: "財布")
        var work = MTTask.make(title: "持ち物確認", now: 0, id: "work")
        work.plannedStart = 10; work.plannedEnd = 20
        work.extra = .object(["spec": .object(["type": "belongings".json])])
        var check = MTTask.make(title: "出発前に確認", kind: .check, now: 0, id: "check")
        check.extra = work.extra
        let general = MTTask.make(title: "授業の準備", now: 0, id: "general")
        try r.saveTask(work, isNew: true, belongings: [item])
        try r.saveTask(check, isNew: true, belongings: [item])
        try r.saveTask(general, isNew: true, belongings: [item])
        let outing = BelongingsCheckContext.morning(runID: "morning", finishedAt: 90)
        try r.setBelongingsChecked([item.id], on: true, context: outing)
        try r.completeBelongings(context: outing, requiredIDs: [item.id])
        XCTAssertEqual(r.task("work")?.status, .notStarted)
        XCTAssertEqual(r.task("check")?.checked, false)
        for id in ["work", "check", "general"] {
            let context = BelongingsCheckContext.task(id: id, day: "day", at: 100, title: id)
            try r.setBelongingsChecked([item.id], on: true, context: context)
            try r.completeBelongings(context: context, requiredIDs: [item.id])
        }
        XCTAssertEqual(r.task("work")?.actualStart, 100, "Never substitute the planned start for an unobserved actual start")
        XCTAssertEqual(r.task("work")?.actualEnd, 100)
        XCTAssertEqual(r.task("check")?.checkedAt, 100)
        XCTAssertEqual(r.task("check")?.status, .done)
        XCTAssertEqual(r.task("general")?.status, .notStarted)
        XCTAssertNil(r.task("general")?.actualEnd)
        now = 200
        let context = BelongingsCheckContext.task(id: "work", day: "day", at: 100, title: "work")
        try r.setBelongingsChecked([item.id], on: true, context: context)
        try r.completeBelongings(context: context, requiredIDs: [item.id])
        XCTAssertEqual(r.task("work")?.actualEnd, 100, "Repeated checks and completion do not rewrite actual times")
        XCTAssertEqual(try r.belongingsSnapshot().checks[context.id]?.completedAt, 100)
        try r.setBelongingsChecked([item.id], on: false, context: context)
        XCTAssertEqual(r.task("work")?.status, .paused)
        XCTAssertNil(r.task("work")?.actualEnd)
        XCTAssertNil(try r.belongingsSnapshot().checks[context.id]?.completedAt)
    }

    func testBelongingsCompletionFailureRollsBackTaskAndCheckTogether() throws {
        let store = FailingBelongingsStore()
        let r = Repository(store: store, clock: { 100 })
        let item = BelongingItem(id: "shared", name: "学生証")
        var task = MTTask.make(title: "持ち物", kind: .check, now: 0, id: "task")
        task.extra = .object(["spec": .object(["type": "belongings".json])])
        try r.saveTask(task, isNew: true, belongings: [item])
        let context = BelongingsCheckContext.task(id: task.id, day: "day", at: 100, title: task.title)
        try r.setBelongingsChecked([item.id], on: true, context: context)
        let beforeTask = r.task(task.id)?.json, beforeSettings = store.settings()
        store.fail = true
        XCTAssertThrowsError(try r.completeBelongings(context: context, requiredIDs: [item.id]))
        XCTAssertEqual(r.task(task.id)?.json, beforeTask)
        XCTAssertEqual(store.settings(), beforeSettings)
    }

    func testSampleLayoutIsConnectedAndInvalidEditsAreRejected() {
        let areas = CleaningBook.template().areas
        let layout = CleaningLayout.sample(for: areas)
        XCTAssertTrue(layout.isSample)
        XCTAssertNil(layout.validationMessage(areas: areas))
        var disconnected = layout; disconnected.rooms[0].rect.x += 1
        XCTAssertNotNil(disconnected.validationMessage(areas: areas))
        var wrongDoor = layout; wrongDoor.rooms[0].door = .top
        XCTAssertNotNil(wrongDoor.validationMessage(areas: areas))
        let extra = areas + [CleaningArea(id: "new", name: "書斎", symbol: "deskclock", items: [])]
        let enlarged = layout.reconciled(with: extra)
        XCTAssertEqual(enlarged.rooms.count, extra.count)
        XCTAssertNil(enlarged.validationMessage(areas: extra))
        let edgeHall = CleaningLayout(width: 8, height: 4, corridor: .init(x: 0, y: 0, width: 2, height: 4), rooms: [
            .init(areaID: "a", rect: .init(x: 2, y: 0, width: 6, height: 4), door: .leading)
        ])
        let edgeAreas = [CleaningArea(id: "a", name: "部屋", symbol: "house", items: []), CleaningArea(id: "b", name: "追加", symbol: "house", items: [])]
        XCTAssertNil(edgeHall.reconciled(with: edgeAreas).validationMessage(areas: edgeAreas), "A corridor at the left edge adds rooms on the available side")
        let horizontal = CleaningLayout(width: 4, height: 8, corridor: .init(x: 0, y: 6, width: 4, height: 2), rooms: [
            .init(areaID: "a", rect: .init(x: 0, y: 0, width: 4, height: 6), door: .bottom)
        ])
        XCTAssertNil(horizontal.reconciled(with: edgeAreas).validationMessage(areas: edgeAreas))
    }

    func testPartialRoomCompletionDoesNotCompleteOtherRoomsAndIsIdempotent() {
        let first = CleaningArea(id: "a", name: "キッチン", symbol: "fork.knife", items: [.init(id: "sink", name: "シンク", frequency: .daily), .init(id: "floor", name: "床", frequency: .daily)])
        let second = CleaningArea(id: "b", name: "浴室", symbol: "bathtub", items: [.init(id: "bath", name: "浴槽", frequency: .daily)])
        var book = CleaningBook(areas: [first, second], active: .init(id: "session", startedAt: 100, areaIds: ["a", "b"], results: ["sink": .yes, "bath": .yes]))
        let saved = book.finishArea("a", at: 200)
        XCTAssertEqual(saved?.results["sink"], .yes); XCTAssertEqual(saved?.results["floor"], .no)
        XCTAssertEqual(book.areas[0].items[0].lastDone, 200); XCTAssertNil(book.areas[0].items[1].lastDone)
        XCTAssertNil(book.areas[1].items[0].lastDone)
        XCTAssertEqual(book.active?.areaIds, ["b"]); XCTAssertEqual(book.active?.results["bath"], .yes)
        XCTAssertEqual(book.areaState(book.areas[0], now: 200, time: time), .partial)
        XCTAssertEqual(book.history.count, 1)
        XCTAssertNil(book.finishArea("a", at: 201)); XCTAssertEqual(book.history.count, 1)
    }

    func testLayoutAndAreaEditsPreserveHistoricalNamesAndOldBooksDecode() throws {
        var book = CleaningBook.template()
        book.active = .init(id: "session", startedAt: 10, areaIds: ["bath"], results: ["bath-0": .yes])
        _ = book.finish(at: 20)
        let originalName = book.history[0].names["bath-0"]
        let legacy = try JSONValue.from(book)
        var object = legacy.objectValue!; object["layout"] = nil
        var decoded = try JSONValue.object(object).decode(CleaningBook.self)
        XCTAssertNil(decoded.layout)
        decoded.areas[0].name = "新しい浴室名"
        decoded.layout = decoded.effectiveLayout
        XCTAssertEqual(decoded.history[0].names["bath-0"], originalName)
        XCTAssertNil(decoded.layout?.validationMessage(areas: decoded.areas))
    }
}

private final class FailingBelongingsStore: RecordStore {
    let base = InMemoryStore()
    var fail = false
    func all(_ e: EntityName) -> [JSONValue] { base.all(e) }
    func get(_ e: EntityName, id: String) -> JSONValue? { base.get(e, id: id) }
    func put(_ e: EntityName, id: String, json: JSONValue) { base.put(e, id: id, json: json) }
    func delete(_ e: EntityName, id: String) { base.delete(e, id: id) }
    func appendLog(_ entry: JSONValue) { base.appendLog(entry) }
    func logs() -> [JSONValue] { base.logs() }
    func appendOutbox(_ entry: JSONValue) { base.appendOutbox(entry) }
    func outbox() -> [JSONValue] { base.outbox() }
    func settings() -> JSONValue? { base.settings() }
    func putSettings(_ value: JSONValue) { base.putSettings(value) }
    func transaction(_ body: () throws -> Void) throws {
        try base.transaction { try body(); if fail { throw RepositoryError("Simulated save failure") } }
    }
}
