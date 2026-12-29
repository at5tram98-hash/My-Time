import XCTest
@testable import MyTimeCore

final class BelongingsAndCleaningV4Tests: XCTestCase {
    private let time = DomainTime(timeZone: TimeZone(identifier: "Asia/Tokyo")!)
    private func event(_ id: String, name: String = "授業", items: [String] = []) -> MTEvent {
        var e = MTEvent.make(title: name, calendarId: MTCalendar.selfId, start: 10 * HOUR, end: 11 * HOUR, now: 0, id: id)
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

    func testOutingSharesChecksOnlyWithinDay() throws {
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
        try repo.completeBelongings(context: b, requiredIDs: [item.id])
        let tomorrow = BelongingsCheckContext.day("1970-01-02", at: DAY)
        XCTAssertThrowsError(try repo.completeBelongings(context: tomorrow, requiredIDs: [item.id]))
        let alias = BelongingItem(id: "other", name: "財布")
        try repo.saveBelongingsSelection([alias], source: "once:test")
        let packed = try repo.belongingsSnapshot()
        XCTAssertEqual(packed.packingIDs(sources: ["everyday", "once:test"]), ["wallet"])
        XCTAssertEqual(packed.packedTimes(on: 200)[alias.id], 100)
        try repo.setBelongingsChecked([alias.id], on: false, context: b)
        XCTAssertTrue(try repo.belongingsSnapshot().packedTimes(on: 200).isEmpty)
        XCTAssertNil(book.checks[BelongingsCheckContext.day("2026-12-01", at: DAY).id])
    }

    func testIndividualCheckTimesSurviveNoOpAndTrackOnlyCurrentChecks() throws {
        var book = BelongingsBook()
        try book.setSelection([.init(id: "a", name: "鍵"), .init(id: "b", name: "財布")], for: "everyday")
        let context = BelongingsCheckContext.day("1970-01-01", at: 0)
        book.setChecked(["a", "unknown"], on: true, context: context, at: 100)
        book.setChecked(["a", "b"], on: true, context: context, at: 200)
        XCTAssertEqual(book.checks[context.id]?.checkedAt, ["a": 100, "b": 200])
        try book.complete(context: context, requiredIDs: ["a", "b"], at: 300)
        book.setChecked(["b"], on: true, context: context, at: 400)
        XCTAssertEqual(book.checks[context.id]?.completedAt, 300)
        book.setChecked(["b"], on: false, context: context, at: 500)
        XCTAssertEqual(book.checks[context.id]?.checkedAt, ["a": 100])
        XCTAssertNil(book.checks[context.id]?.completedAt)
        let roundTrip = try JSONDecoder().decode(BelongingsBook.self, from: JSONEncoder().encode(book))
        XCTAssertEqual(roundTrip, book)
    }

    func testHistorySortsFiltersAndFindsNamesAsRecorded() throws {
        var book = BelongingsBook()
        try book.setSelection([.init(id: "a", name: "学生証")], for: "everyday")
        let morning = BelongingsCheckContext.morning(runID: "run", finishedAt: 100)
        let trip = BelongingsCheckContext(id: "outing:trip", at: 200, title: "大阪へ")
        book.setChecked(["a"], on: true, context: morning, at: 100)
        try book.complete(context: morning, requiredIDs: ["a"], at: 150)
        try book.rename("a", to: "新しい学生証")
        book.setChecked(["a"], on: true, context: trip, at: 200)
        XCTAssertEqual(book.recentChecks().map(\.context.id), [trip.id, morning.id])
        XCTAssertEqual(book.recentChecks(completedOnly: true).map(\.context.id), [morning.id])
        XCTAssertEqual(book.recentChecks(matching: " 大阪 ").map(\.context.id), [trip.id])
        XCTAssertEqual(book.recentChecks(matching: "新しい").map(\.context.id), [trip.id])
        XCTAssertEqual(book.recentChecks(matching: "学生証").map(\.context.id), [trip.id, morning.id])
    }

    func testEmptyOrStaleChecklistWriteLeavesSavedStateAlone() throws {
        var now: EpochMs = 100
        let repo = Repository(store: InMemoryStore(), clock: { now })
        let context = BelongingsCheckContext.day("1970-01-01", at: 0)
        XCTAssertThrowsError(try repo.completeBelongings(context: context, requiredIDs: []))
        XCTAssertNil(try repo.belongingsSnapshot().checks[context.id])
        try repo.saveEverydayBelongings([.init(id: "a", name: "鍵"), .init(id: "b", name: "財布")], enabled: true)
        try repo.setBelongingsChecked(["a"], on: true, context: context)
        now = 200
        try repo.setBelongingsChecked(["b"], on: true, context: context)
        XCTAssertThrowsError(try repo.setBelongingsChecked(["a"], on: false, context: context, expectedUpdatedAt: 100))
        XCTAssertEqual(try repo.belongingsSnapshot().checks[context.id]?.checkedIDs, ["a", "b"])
        try repo.setBelongingsChecked(["b"], on: false, context: context, expectedUpdatedAt: 200)
        XCTAssertEqual(try repo.belongingsSnapshot().checks[context.id]?.checkedIDs, ["a"])
    }

    func testOldCheckbookDecodesWithUnknownPerItemTimes() throws {
        let legacy = #"{"context":{"id":"day:1970-01-01","at":0,"title":"持ち物"},"checkedIDs":["a"],"names":{"a":"鍵"},"updatedAt":100,"completedAt":100}"#
        let restored = try JSONDecoder().decode(BelongingsCheckSession.self, from: Data(legacy.utf8))
        XCTAssertEqual(restored.checkedIDs, ["a"])
        XCTAssertEqual(restored.completedAt, 100)
        XCTAssertNil(restored.checkedAt)
    }

    func testCompletionKeepsTheRecordedRequirementsAndRenewedScopeGetsNewTime() throws {
        var book = BelongingsBook()
        try book.setSelection([.init(id: "a", name: "鍵"), .init(id: "b", name: "財布")], for: "everyday")
        let context = BelongingsCheckContext.day("1970-01-01", at: 0)
        book.setChecked(["a", "b"], on: true, context: context, at: 100)
        try book.complete(context: context, requiredIDs: ["a"], at: 101)
        let check = try XCTUnwrap(book.checks[context.id])
        XCTAssertEqual(check.recordedIDs, ["a"])
        XCTAssertTrue(check.isComplete(for: ["a"]))
        XCTAssertFalse(check.isComplete(for: ["a", "b"]))
        XCTAssertTrue(book.recentChecks(matching: "財布").isEmpty)
        try book.complete(context: context, requiredIDs: ["a", "b"], at: 200)
        XCTAssertEqual(book.checks[context.id]?.completedAt, 200)
        XCTAssertEqual(book.checks[context.id]?.recordedIDs, ["a", "b"])
    }

    func testDoingTheDayChecklistDoesNotReplaceTheLatestOuting() throws {
        let repo = Repository(store: InMemoryStore())
        let day = BelongingsCheckContext.day("1970-01-01", at: 0)
        let first = BelongingsCheckContext(id: "outing:first", at: 100, title: "1回目")
        let latest = BelongingsCheckContext(id: "outing:latest", at: 200, title: "2回目")
        try repo.activateBelongingsContext(day, dayKey: "1970-01-01")
        try repo.activateBelongingsContext(first, dayKey: "1970-01-01")
        try repo.activateBelongingsContext(latest, dayKey: "1970-01-01")
        try repo.activateBelongingsContext(day, dayKey: "1970-01-01")
        XCTAssertEqual(try repo.belongingsSnapshot().activeDayContexts["1970-01-01"], latest)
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

    func testLegacyTransferEditsExistingReferencesWithoutGlobalNameMerge() throws {
        let r = Repository(store: InMemoryStore(), clock: { 20 * HOUR })
        try r.ensureDefaults()
        let keep = BelongingItem(id: "keep", name: "学生証")
        let remove = BelongingItem(id: "remove", name: "教科書")
        let other = BelongingItem(id: "different-key", name: "鍵")
        try r.saveEvent(event("event"), isNew: true, belongings: [keep, remove])
        try r.saveEvent(event("other"), isNew: true, belongings: [other])
        let before = try r.belongingsSnapshot()
        try transferPatch(r, kind: .event, id: "event", fields: ["notes": "メモだけ変更".json])
        XCTAssertEqual(try r.belongingsSnapshot(), before, "Unrelated patches do not rebuild belongings")
        try transferPatch(r, kind: .event, id: "event", fields: ["bring": .array(["学生証".json, "鍵".json, "鍵".json])])
        let updated = try r.belongingsSnapshot().selection(for: "event:event")
        XCTAssertEqual(updated.map(\.name), ["学生証", "鍵", "鍵"])
        XCTAssertEqual(updated.first?.id, keep.id)
        XCTAssertEqual(Set(updated.map(\.id)).count, 3)
        XCTAssertFalse(updated.map(\.id).contains(other.id), "An equal name on another source is not evidence of identity")
        XCTAssertEqual(r.event("other")?.extra?["belongingIDs"]?.arrayValue, [other.id.json])
        var task = MTTask.make(title: "タスク", now: 0, id: "task")
        task.extra = .object(["unrelated": "retained".json])
        try r.saveTask(task, isNew: true, belongings: [keep])
        try transferPatch(r, kind: .task, id: task.id, fields: ["bring": .array(["学生証".json, "資料".json])])
        XCTAssertEqual(try r.belongingsSnapshot().selection(for: "task:task").first?.id, keep.id)
        XCTAssertEqual(r.task(task.id)?.extra?["unrelated"], "retained".json)
    }

    func testOccurrenceBelongingsKeepScopeAcrossMovesRenameAndOtherEdits() throws {
        let r = Repository(store: InMemoryStore(), clock: { 20 * HOUR })
        try r.ensureDefaults()
        let shared = BelongingItem(id: "shared", name: "学生証")
        var master = event("series"); master.recurrence = .init(freq: .daily)
        try r.saveEvent(master, isNew: true, belongings: [shared])
        let original = master.start + DAY, moved = master.start + 3 * DAY
        try transferPatch(r, kind: .event, id: master.id, fields: ["bring": .array(["学生証".json, "今回だけの資料".json])], originalStart: original)
        let source = BelongingsBook.occurrenceSource(masterID: master.id, key: String(original))
        let first = try r.belongingsSnapshot()
        XCTAssertEqual(first.links["event:series"], [shared.id])
        XCTAssertEqual(first.selection(for: source).first?.id, shared.id, "An unchanged inherited item keeps its known identity")
        XCTAssertEqual(first.selection(for: source).count, 2)
        XCTAssertEqual(first.eventSource(masterID: master.id, key: String(master.start)), "event:series")
        XCTAssertEqual(first.eventSource(masterID: master.id, key: String(original)), source)
        try transferPatch(r, kind: .event, id: master.id, fields: ["start": moved.json, "end": (moved + HOUR).json, "notes": "移動した回".json], originalStart: original)
        XCTAssertEqual(try r.belongingsSnapshot().links[source], first.links[source])
        try r.renameBelonging(shared.id, to: "大学の学生証")
        let renamed = try XCTUnwrap(r.event(master.id))
        let occurrence = try XCTUnwrap(expandEvent(renamed, from: moved, to: moved + HOUR).first { $0.originalStart == original })
        XCTAssertEqual(occurrence.event.extra?["bring"]?.arrayValue?.first, "大学の学生証".json)
        XCTAssertEqual(occurrence.event.extra?["belongingIDs"]?.arrayValue?.count, 2)
        XCTAssertEqual(renamed.extra?["bring"]?.arrayValue, ["大学の学生証".json])
        XCTAssertEqual(try r.belongingsSnapshot().links[source], first.links[source])
        XCTAssertEqual(occurrence.event.notes, "移動した回")
        let localID = try XCTUnwrap(first.links[source]?.last)
        let context = BelongingsCheckContext.event(masterID: master.id, key: String(original), at: moved, title: master.title)
        try r.setBelongingsChecked([localID], on: true, context: context)
        var restored = renamed; restored.exceptions = []
        try r.saveEvent(restored, isNew: false)
        let reverted = try r.belongingsSnapshot()
        XCTAssertEqual(reverted.eventSource(masterID: master.id, key: String(original)), "event:series")
        XCTAssertNil(reverted.links[source])
        XCTAssertNotNil(reverted.item(localID)); XCTAssertTrue(reverted.checks[context.id]?.checkedIDs.contains(localID) == true)
    }

    func testLegacyOccurrenceMigrationIsSeparateAndKeepsItsChecks() throws {
        let r = Repository(store: InMemoryStore(), clock: { 20 * HOUR })
        var master = event("legacy-series", items: ["教科書"]); master.recurrence = .init(freq: .daily)
        let original = master.start + DAY
        var exception = RecurrenceException(originalStart: original, kind: .override)
        exception.raw = .object(["mcpOverrides": .object(["bring": .array(["資料".json])])])
        master.exceptions = [exception]
        master.extra = master.extra?.merging(.object(["bringChecked": .object([String(original): .array(["資料".json])])]))
        try r.saveEvent(master, isNew: true)
        try r.migrateBelongings(time: time)
        let first = try r.belongingsSnapshot(time: time)
        let source = first.eventSource(masterID: master.id, key: String(original))
        XCTAssertEqual(first.selection(for: source).map(\.name), ["資料"])
        XCTAssertNotEqual(first.links[source], first.links["event:legacy-series"])
        let context = BelongingsCheckContext.event(masterID: master.id, key: String(original), at: original, title: master.title)
        XCTAssertEqual(first.checks[context.id]?.checkedIDs, Set(first.links[source] ?? []))
        try r.migrateBelongings(time: time)
        XCTAssertEqual(first, try r.belongingsSnapshot(time: time))
    }

    func testLegacySpecInputsJoinTheCommonInputWithoutDroppingUnrelatedFields() throws {
        let r = Repository(store: InMemoryStore(), clock: { 20 * HOUR })
        try r.ensureDefaults()
        var e = event("old-input", items: ["財布"])
        e.extra = e.extra?.merging(.object(["spec": .object(["type": "class".json, "details": .object(["room": "302".json, "bring": .array(["教科書".json])])])]))
        try r.saveEvent(e, isNew: true); try r.migrateBelongings()
        let wallet = try XCTUnwrap(try r.belongingsSnapshot().selection(for: "event:old-input").first { $0.name == "財布" })
        try transferPatch(r, kind: .event, id: e.id, fields: ["spec": .object(["type": "class".json, "details": .object(["room": "303".json, "bring": .array(["ノート".json])])])])
        let migrated = try r.belongingsSnapshot().selection(for: "event:old-input")
        XCTAssertEqual(migrated.map(\.name), ["財布", "ノート"])
        XCTAssertEqual(migrated.first?.id, wallet.id)
        XCTAssertEqual(r.event(e.id)?.extra?["spec"]?["details"]?["room"], "303".json)
        XCTAssertNil(r.event(e.id)?.extra?["spec"]?["details"]?["bring"], "The obsolete alias no longer competes with the shared input")
        try transferPatch(r, kind: .event, id: e.id, fields: ["spec": .object(["type": "class".json, "details": .object(["room": "304".json])])])
        XCTAssertEqual(try r.belongingsSnapshot().selection(for: "event:old-input"), migrated)
        try transferPatch(r, kind: .event, id: e.id, fields: ["spec": .object(["type": "class".json, "details": .object(["bring": .array(["上履き".json])])])])
        XCTAssertEqual(try r.belongingsSnapshot().selection(for: "event:old-input").map(\.name), ["上履き"], "After conversion the legacy field is an alias of the common input")
    }

    func testLegacyChecklistOnlyChangesExplicitlyEditedCheckResults() throws {
        let r = Repository(store: InMemoryStore(), clock: { 20 * HOUR })
        try r.ensureDefaults()
        let item = BelongingItem(id: "wallet", name: "財布")
        var task = MTTask.make(title: "持ち物", now: 0, id: "checklist", timeZone: "Asia/Tokyo")
        task.extra = .object(["spec": .object(["type": "belongings".json, "details": .object([:])])])
        try r.saveTask(task, isNew: true, belongings: [item])
        let context = BelongingsCheckContext.task(id: task.id, day: "1970-01-02", at: 20 * HOUR, title: task.title)
        try r.setBelongingsChecked([item.id], on: true, context: context)
        var spec = try XCTUnwrap(r.task(task.id)?.extra?["spec"]?.objectValue)
        var details = spec["details"]?.objectValue ?? [:]
        details["note"] = "予定だけ変更".json; spec["details"] = .object(details)
        try transferPatch(r, kind: .task, id: task.id, fields: ["spec": .object(spec)])
        XCTAssertTrue(try r.belongingsSnapshot().checks[context.id]?.checkedIDs.contains(item.id) == true, "An unchanged legacy false must not undo a newer shared check")
        var values = details["items"]?.arrayValue ?? []
        values[0] = values[0].merging(.object(["done": .bool(true)])); details["items"] = .array(values); spec["details"] = .object(details)
        try transferPatch(r, kind: .task, id: task.id, fields: ["spec": .object(spec)])
        values[0] = values[0].merging(.object(["done": .bool(false)])); details["items"] = .array(values); spec["details"] = .object(details)
        try transferPatch(r, kind: .task, id: task.id, fields: ["spec": .object(spec)])
        XCTAssertFalse(try r.belongingsSnapshot().checks[context.id]?.checkedIDs.contains(item.id) == true)
    }

    func testLegacyChecklistMigrationKeepsSameNameRowsSeparate() throws {
        let r = Repository(store: InMemoryStore(), clock: { 20 * HOUR })
        var task = MTTask.make(title: "持ち物", now: 0, id: "same-name", timeZone: "Asia/Tokyo")
        let a = UUID().uuidString, b = UUID().uuidString
        task.extra = .object(["spec": .object(["type": "belongings".json, "details": .object(["items": .array([
            .object(["id": a.json, "name": "鍵".json, "done": .bool(true)]),
            .object(["id": b.json, "name": "鍵".json, "done": .bool(false)])
        ])])])])
        try r.saveTask(task, isNew: true); try r.migrateBelongings(time: time)
        let book = try r.belongingsSnapshot(time: time)
        let items = book.selection(for: "task:same-name")
        XCTAssertEqual(items.count, 2)
        let context = BelongingsCheckContext.task(id: task.id, day: "1970-01-02", at: 20 * HOUR, title: task.title)
        XCTAssertEqual(book.checks[context.id]?.checkedIDs, [items[0].id])
        XCTAssertNotEqual(items[0].id, items[1].id)
    }

    func testExplicitChecklistIDsSurviveReorderAndKeepCorrectChecks() throws {
        let r = Repository(store: InMemoryStore(), clock: { 20 * HOUR })
        try r.ensureDefaults()
        let a = BelongingItem(id: "key-a", name: "鍵"), b = BelongingItem(id: "key-b", name: "鍵")
        var task = MTTask.make(title: "持ち物", now: 0, id: "identified-list", timeZone: "Asia/Tokyo")
        task.extra = .object(["spec": .object(["type": "belongings".json, "details": .object([:])])])
        try r.saveTask(task, isNew: true, belongings: [a, b])
        let aRow = JSONValue.object(["id": a.id.json, "belongingID": a.id.json, "name": a.name.json, "done": .bool(false)])
        let bRow = JSONValue.object(["id": b.id.json, "belongingID": b.id.json, "name": b.name.json, "done": .bool(true)])
        let patch: (Array<JSONValue>) -> [String: JSONValue] = { rows in ["spec": .object(["type": "belongings".json, "details": .object(["items": .array(rows)])])] }
        try transferPatch(r, kind: .task, id: task.id, fields: patch([bRow, aRow]))
        let context = BelongingsCheckContext.task(id: task.id, day: "1970-01-02", at: 20 * HOUR, title: task.title)
        XCTAssertEqual(try r.belongingsSnapshot().links["task:\(task.id)"], [b.id, a.id])
        XCTAssertEqual(try r.belongingsSnapshot().checks[context.id]?.checkedIDs, [b.id])
        try transferPatch(r, kind: .task, id: task.id, fields: patch([aRow, bRow]))
        XCTAssertEqual(try r.belongingsSnapshot().links["task:\(task.id)"], [a.id, b.id])
        XCTAssertEqual(try r.belongingsSnapshot().checks[context.id]?.checkedIDs, [b.id])
        let before = r.task(task.id)?.json, beforeSettings = r.store.settings()
        XCTAssertThrowsError(try transferPatch(r, kind: .task, id: task.id, fields: patch([aRow.merging(.object(["name": "別の鍵".json])), bRow])))
        XCTAssertEqual(r.task(task.id)?.json, before)
        XCTAssertEqual(r.store.settings(), beforeSettings, "A scoped old editor cannot silently rename a shared item everywhere")
    }

    private func transferPatch(_ repo: Repository, kind: ChatGPTTransfer.Kind, id: String, fields: [String: JSONValue], originalStart: EpochMs? = nil) throws {
        let snapshot = ChatGPTTransfer.snapshot(repo, kinds: [kind], from: 0, to: 20 * DAY)
        let revision = try XCTUnwrap(snapshot[kind.rawValue]?.arrayValue?.first { $0["id"]?.stringValue == id }?["revision"])
        var change: [String: JSONValue] = ["action": "edit".json, "kind": kind.rawValue.json, "id": id.json, "revision": revision, "fields": .object(fields)]
        if let originalStart { change["occurrenceStart"] = originalStart.json }
        let input = JSONValue.object(["format": "my-time-changes-v1".json, "changes": .array([.object(change)])]).data
        let preview = try ChatGPTTransfer.preview(input, in: repo)
        let applied = try ChatGPTTransfer.apply(preview, to: repo)
        XCTAssertEqual(applied, 1)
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
        book.active?.areaIds.append("a"); book.active?.results["sink"] = .yes
        _ = book.finishArea("a", at: 300)
        XCTAssertEqual(book.history.count, 2, "Explicitly starting the room again preserves the earlier cleaning record")
        XCTAssertEqual(book.doneDates(itemId: "sink"), [300, 200])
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

    func testAreaEditorMergesNewRecordsWithoutErasingHistoryOrActiveWork() throws {
        var book = CleaningBook.template()
        let original = book.areas
        var edited = original; edited[0].name = "浴室の名前を変更"
        book.active = .init(id: "running", startedAt: 100, areaIds: ["bath"], results: ["bath-0": .yes])
        _ = book.finish(at: 200)
        try book.updateAreas(edited, basedOn: original)
        XCTAssertEqual(book.areas[0].name, "浴室の名前を変更")
        XCTAssertEqual(book.areas[0].items[0].lastDone, 200)
        XCTAssertEqual(book.history[0].names["bath-0"], "浴室・浴槽")
        book.active = .init(id: "next", startedAt: 300, areaIds: ["bath"], results: ["bath-0": .yes])
        let before = book
        XCTAssertThrowsError(try book.updateAreas(Array(book.areas.dropFirst()), basedOn: book.areas))
        XCTAssertEqual(book, before, "Deleting an active room cannot discard ongoing work")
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
