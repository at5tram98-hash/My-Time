import XCTest
@testable import MyTimeCore

/// AI連携の新しい種類（勤務先・場所・設定・朝・夜・清掃・持ち物・助言）と、断り方・取り消し・大きさ
final class AIConnectionTests: XCTestCase {
    private let now: EpochMs = 1_798_383_600_000
    private let eventID = "11111111-1111-4111-8111-111111111111"
    private let taskID = "22222222-2222-4222-8222-222222222222"
    private let newID = "33333333-3333-4333-8333-333333333333"

    override func tearDown() { TaskStartDefaults.settings = TaskStartSettings(); super.tearDown() }

    private func makeRepo() throws -> Repository {
        let repo = Repository(store: InMemoryStore(), clock: { self.now })
        try repo.ensureDefaults()
        return repo
    }
    private func change(_ action: String, _ kind: String, _ id: String? = nil, _ fields: [String: JSONValue]? = nil, revision: String? = nil) -> JSONValue {
        var o: [String: JSONValue] = ["action": .string(action), "kind": .string(kind)]
        if let id { o["id"] = .string(id) }
        if let fields { o["fields"] = .object(fields) }
        if let revision { o["revision"] = .string(revision) }
        return .object(o)
    }
    @discardableResult
    private func apply(_ repo: Repository, _ context: AIContext = AIContext(), _ entries: JSONValue...) throws -> ChatGPTTransfer.Undo {
        let data = JSONValue.object(["format": .string("my-time-changes-v1"), "changes": .array(entries)]).data
        return try ChatGPTTransfer.applyWithUndo(ChatGPTTransfer.preview(data, in: repo, context: context), to: repo).undo
    }
    private func reason(_ repo: Repository, _ context: AIContext = AIContext(), _ entries: JSONValue...) -> String {
        let data = JSONValue.object(["format": .string("my-time-changes-v1"), "changes": .array(entries)]).data
        do { _ = try ChatGPTTransfer.preview(data, in: repo, context: context); return "" } catch { return "\(error)" }
    }
    private func rows(_ repo: Repository, _ name: String, _ context: AIContext = AIContext(), extended: Bool = false) -> [JSONValue] {
        ChatGPTTransfer.collections(repo, context: context, extended: extended)[name] ?? []
    }
    private func revision(_ repo: Repository, _ name: String, _ id: String, _ context: AIContext = AIContext()) throws -> String {
        try XCTUnwrap(rows(repo, name, context).first { $0["id"]?.stringValue == id }?["revision"]?.stringValue)
    }

    // MARK: 書けること・戻せること

    func testWorkplaceAddEditDeleteAndUndo() throws {
        let repo = try makeRepo()
        let added = try apply(repo, AIContext(), change("add", "workplace", newID, [
            "name": .string("カフェ"), "hourlyWage": .number(1200), "belongings": .array([.string("制服")]),
            "breakRules": .array([.object(["overMinutes": .number(360), "breakMinutes": .number(45)])]),
        ]))
        let first = try XCTUnwrap(repo.employers().first)
        XCTAssertEqual(first.name, "カフェ")
        XCTAssertEqual(first.pay.hourlyWage, 1200)
        XCTAssertEqual(first.pay.breakRules.map(\.breakMinutes), [45])
        XCTAssertEqual(try repo.belongingsSnapshot().selection(for: "workplace:\(newID)").map(\.name), ["制服"])

        let edited = try apply(repo, AIContext(), change("edit", "workplace", newID, ["hourlyWage": .number(1300)], revision: revision(repo, "workplaces", newID)))
        XCTAssertEqual(repo.employers().first?.pay.hourlyWage, 1300)
        XCTAssertEqual(repo.employers().first?.pay.breakRules.count, 1)
        try ChatGPTTransfer.undo(edited, in: repo)
        XCTAssertEqual(repo.employers().first?.pay.hourlyWage, 1200)

        let deleted = try apply(repo, AIContext(), change("delete", "workplace", newID, revision: revision(repo, "workplaces", newID)))
        XCTAssertTrue(repo.employers().isEmpty)
        try ChatGPTTransfer.undo(deleted, in: repo)
        XCTAssertEqual(repo.employers().map(\.name), ["カフェ"])
        try ChatGPTTransfer.undo(added, in: repo)
        XCTAssertTrue(repo.employers().isEmpty)
    }

    func testEventCanUseWorkplaceAddedInTheSameRequest() throws {
        let repo = try makeRepo()
        try apply(repo, AIContext(), change("add", "workplace", newID, ["name": .string("書店")]),
                  change("add", "event", eventID, ["title": .string("勤務"), "start": .number(Double(now + HOUR)), "end": .number(Double(now + 2 * HOUR)), "employerId": .string(newID)]))
        XCTAssertEqual(repo.event(eventID)?.employerId, newID)
    }

    func testDeviceSettingsAndPlacesAreReturnedForTheAppToWrite() throws {
        let repo = try makeRepo()
        let place = JSONValue.object(["id": .string("p1"), "name": .string("駅"), "address": .string("京都"), "symbol": .string("tram.fill")])
        var context = AIContext(device: ["pref.travelBuffer": .number(20), AIContext.placesKey: .array([place])])
        let undo = try apply(repo, context, change("edit", "setting", "pref.travelBuffer", ["value": .number(15)]),
                             change("add", "place", newID, ["name": .string("図書館"), "position": .number(0)]),
                             change("edit", "deviceControl", "pref.taskLockDefault", ["value": .bool(false)]))
        XCTAssertEqual(undo.deviceAfter["pref.travelBuffer"], .number(15))
        XCTAssertEqual(undo.deviceAfter["pref.taskLockDefault"], .bool(false))
        XCTAssertEqual(undo.deviceAfter[AIContext.placesKey]?.arrayValue?.compactMap { $0["name"]?.stringValue }, ["図書館", "駅"])
        // 今の値が違えば戻さない。同じなら前の値（決めていなかったものは null）へ
        XCTAssertThrowsError(try ChatGPTTransfer.undo(undo, in: repo, context: context))
        context.device.merge(undo.deviceAfter) { _, b in b }
        XCTAssertNoThrow(try ChatGPTTransfer.undo(undo, in: repo, context: context))
        XCTAssertEqual(undo.deviceBefore["pref.travelBuffer"], .number(20))
        XCTAssertEqual(undo.deviceBefore["pref.taskLockDefault"], .null)
    }

    func testAppSettingsKeepOtherValuesAndUndo() throws {
        let repo = try makeRepo()
        repo.updateSettings { $0.raw = $0.raw.merging(.object(["iosSpecSettings": .object(["shift": .object(["enabled": .bool(true), "templates": .array([.object(["name": .string("残す")])])])])])) }
        let before = repo.settings().raw
        let undo = try apply(repo, AIContext(), change("edit", "notification", "policy.quietHoursEnabled", ["value": .bool(true)]),
                             change("edit", "setting", "type.shift", ["value": .object(["defaultMinutes": .number(240)])]),
                             change("edit", "setting", "theme", ["value": .string("dark")]))
        let policy = try XCTUnwrap(repo.settings().raw["iosNotificationPolicy"]).decode(NotificationPolicy.self)
        XCTAssertTrue(policy.quietHoursEnabled)
        XCTAssertEqual(policy.deadlineMinutes, 180)
        let shift = repo.settings().raw["iosSpecSettings"]?["shift"]
        XCTAssertEqual(shift?["defaultMinutes"], .number(240))
        XCTAssertEqual(shift?["templates"]?.arrayValue?.count, 1)
        XCTAssertEqual(repo.settings().theme, "dark")
        try ChatGPTTransfer.undo(undo, in: repo)
        XCTAssertEqual(repo.settings().raw["iosNotificationPolicy"], before["iosNotificationPolicy"])
        XCTAssertEqual(repo.settings().raw["iosSpecSettings"], before["iosSpecSettings"])
        XCTAssertEqual(repo.settings().theme, "system")
    }

    func testMorningStepsAlarmsAndDay() throws {
        let repo = try makeRepo()
        let undo = try apply(repo, AIContext(), change("add", "morning", newID, ["type": .string("step"), "name": .string("水を飲む"), "plannedMinutes": .number(1), "position": .number(0)]),
                             change("add", "morning", taskID, ["type": .string("alarm"), "hour": .number(7), "minute": .number(5)]),
                             change("add", "morning", "2026-12-29", ["type": .string("day"), "steps": .array([.string(newID)])]))
        XCTAssertEqual(repo.morningRoutine().steps.first?.name, "水を飲む")
        XCTAssertEqual(repo.morningRoutine().alarms.map(\.minute), [5])
        XCTAssertEqual(repo.morningDaySteps().days["2026-12-29"], [newID])
        try ChatGPTTransfer.undo(undo, in: repo)
        XCTAssertNil(repo.settings().raw["iosMorning"])
        XCTAssertNil(repo.settings().raw[MorningDaySteps.key])

        let four = (1...4).map { change("add", "morning", "4444444\($0)-4444-4444-8444-444444444444", ["type": .string("alarm"), "hour": .number(7), "minute": .number(Double($0))]) }
        let data = JSONValue.object(["format": .string("my-time-changes-v1"), "changes": .array(four)]).data
        XCTAssertThrowsError(try ChatGPTTransfer.preview(data, in: repo)) { XCTAssertTrue("\($0)".contains("3件まで")) }
    }

    func testNightKeepsHistoryAndUsesTemplate() throws {
        let repo = try makeRepo()
        let template = JSONValue.object(["steps": .array([try JSONValue.from(MorningStep(id: "night-0", name: "お風呂", group: "入浴", plannedMinutes: 30))]),
                                         "startMinute": .number(1320), "weekdays": .array([.number(1)]), "history": .array([.string("記録")]), "lockPhone": .bool(false)])
        let context = AIContext(nightTemplate: template)
        try apply(repo, context, change("add", "night", newID, ["type": .string("step"), "name": .string("歯みがき")]),
                  change("edit", "night", "routine", ["startMinute": .number(1380)], revision: revision(repo, "night", "routine", context)),
                  change("edit", "deviceControl", "night.lockPhone", ["value": .bool(true)]))
        let night = try XCTUnwrap(repo.settings().raw["iosNight"])
        XCTAssertEqual(night["steps"]?.arrayValue?.compactMap { $0["name"]?.stringValue }, ["お風呂", "歯みがき"])
        XCTAssertEqual(night["startMinute"], .number(1380))
        XCTAssertEqual(night["lockPhone"], .bool(true))
        XCTAssertEqual(night["history"]?.arrayValue?.count, 1)
    }

    func testCleaningAreaAndItemTogether() throws {
        let repo = try makeRepo()
        let undo = try apply(repo, AIContext(), change("add", "cleaning", newID, ["type": .string("area"), "name": .string("玄関")]),
                             change("add", "cleaning", taskID, ["type": .string("item"), "name": .string("たたき"), "areaID": .string(newID),
                                                                "frequency": .object(["times": .number(1), "every": .number(1), "unit": .string("week")]),
                                                                "steps": .array([.string("掃く")])]))
        let book = try XCTUnwrap(repo.settings().raw["iosCleaning"]).decode(CleaningBook.self)
        XCTAssertEqual(book.areas.last?.items.first?.steps, ["掃く"])
        XCTAssertEqual(book.areas.count, CleaningBook.template().areas.count + 1)
        try ChatGPTTransfer.undo(undo, in: repo)
        XCTAssertNil(repo.settings().raw["iosCleaning"])
        XCTAssertTrue(reason(repo, AIContext(), change("add", "cleaning", taskID, ["type": .string("item"), "name": .string("床"), "areaID": .string("ない")])).contains("使える areaID"))
    }

    func testBelongingsItemListAndArchive() throws {
        let repo = try makeRepo()
        try apply(repo, AIContext(), change("add", "belongings", newID, ["type": .string("item"), "name": .string("充電器")]),
                  change("add", "belongings", "class:name:経営学", ["type": .string("list"), "items": .array([.string("充電器"), .string("教科書")])]))
        let book = try repo.belongingsSnapshot()
        XCTAssertEqual(book.links["class:name:経営学"]?.first, newID)
        XCTAssertEqual(book.selection(for: "class:name:経営学").map(\.name), ["充電器", "教科書"])
        let undo = try apply(repo, AIContext(), change("delete", "belongings", newID, revision: revision(repo, "belongings", newID)))
        XCTAssertNotNil(try repo.belongingsSnapshot().item(newID)?.archivedAt)
        try ChatGPTTransfer.undo(undo, in: repo)
        XCTAssertNil(try repo.belongingsSnapshot().item(newID)?.archivedAt)
    }

    func testAdviceLimitExpiryDayAndLink() throws {
        let repo = try makeRepo()
        for n in 0..<12 {
            repo.clock = { self.now + EpochMs(n) * MINUTE }
            try apply(repo, AIContext(), change("add", "advice", nil, ["title": .string("助言\(n)")]))
        }
        let all = AIAdvice.all(repo.settings())
        XCTAssertEqual(all.count, AIAdvice.limit)
        XCTAssertEqual(all.first?.title, "助言11")
        XCTAssertEqual(AIAdvice.active(repo.settings(), on: now, now: now + HOUR).count, 10)
        XCTAssertTrue(AIAdvice.active(repo.settings(), on: now + 5 * DAY, now: now + 5 * DAY).isEmpty)
        XCTAssertTrue(reason(repo, AIContext(), change("add", "advice", nil, ["title": .string("外"), "link": .string("https://example.com")])).contains("mytime://"))
        XCTAssertTrue(reason(repo, AIContext(), change("add", "advice", nil, ["title": .string("過去"), "expiresAt": .number(Double(now - DAY))])).contains("expiresAt"))
        XCTAssertTrue(AIAdvice.allows("mytime://task/abc"))
        XCTAssertFalse(AIAdvice.allows("mytime://task"))
        XCTAssertFalse(AIAdvice.allows("mytime://unknown"))
        try repo.dismissAdvice(all[0].id)
        XCTAssertEqual(AIAdvice.all(repo.settings()).count, 9)
    }

    func testSubScheduleDeadlineAndLockFields() throws {
        let repo = try makeRepo()
        try apply(repo, AIContext(), change("add", "event", eventID, [
            "title": .string("旅行"), "start": .number(Double(now + HOUR)), "end": .number(Double(now + 3 * HOUR)), "lockPhone": .bool(true),
            "subSchedule": .array([.object(["id": .string("a"), "title": .string("集合"), "startMin": .number(0), "endMin": .number(10)])]),
        ]), change("add", "task", taskID, ["title": .string("課題"), "deadline": .number(Double(now + DAY)), "autoStart": .bool(false)]))
        XCTAssertEqual(SubSchedule.items(repo.event(eventID)?.extra).count, 1)
        XCTAssertEqual(repo.event(eventID)?.extra?["lockPhone"], .bool(true))
        XCTAssertEqual(repo.task(taskID)?.deadline, now + DAY)
        XCTAssertTrue(reason(repo, AIContext(), change("add", "event", newID, ["title": .string("x"), "start": .number(Double(now)), "end": .number(Double(now + HOUR)),
                                                                             "subSchedule": .array([.string("だめ")])])).contains("詳細スケジュール"))
    }

    /// AI が渡された例のとおりに経路を送ると、整った形で予定に入る。分の無い区間は、書き方を添えて断る
    func testRouteFromAIIsAppliedAsShownInTheExample() throws {
        let repo = try makeRepo()
        let example = ChatGPTTransfer.usage("subSchedule", .event).example
        let base: [String: JSONValue] = ["title": .string("買い物"), "start": .number(Double(now + HOUR)), "end": .number(Double(now + 3 * HOUR))]
        try apply(repo, AIContext(), change("add", "event", eventID, base.merging(["subSchedule": example]) { $1 }))
        let item = try XCTUnwrap(SubSchedule.items(repo.event(eventID)?.extra).last)
        XCTAssertEqual(item.route?.legs.map(\.badge), ["徒歩", "4", "烏丸線"])
        XCTAssertEqual(item.route?.legs.last?.stops, 5)
        XCTAssertEqual(item.endMin, 15 + 37)
        let broken: JSONValue = .array([.object(["title": .string("移動"), "startMin": .number(0), "endMin": .number(9), "route": .object(["legs": .array([.object(["mode": .string("bus")])])])])])
        XCTAssertTrue(reason(repo, AIContext(), change("add", "event", newID, base.merging(["subSchedule": broken]) { $1 })).contains("minutes"))
    }

    func testNewTasksGetTheDefaultAlarmAndLockUnlessGiven() throws {
        let repo = try makeRepo()
        TaskStartDefaults.settings = TaskStartSettings(alarm: true, lock: true)
        try apply(repo, AIContext(), change("add", "task", taskID, ["title": .string("作業")]),
                  change("add", "task", newID, ["title": .string("作業2"), "lockPhone": .bool(false)]))
        XCTAssertEqual(repo.task(taskID)?.extra?["lockPhone"], .bool(true))
        XCTAssertEqual(repo.task(newID)?.extra?["lockPhone"], .bool(false))
        XCTAssertEqual(repo.task(newID)?.extra?["alarm"], .bool(true))
    }

    // MARK: 断り方

    func testReasonsNameTheValueTheUsableValuesAndAnExample() throws {
        let repo = try makeRepo()
        let text = reason(repo, AIContext(), change("edit", "setting", "pref.travelBuffer", ["value": .number(999)]),
                          change("add", "task", taskID, ["title": .string("x"), "priority": .number(9)]),
                          change("add", "workplace", newID, ["name": .string("店"), "wage": .number(1)]))
        XCTAssertTrue(text.contains("1件目"))
        XCTAssertTrue(text.contains("999"))
        XCTAssertTrue(text.contains("0〜180"))
        XCTAssertTrue(text.contains("2件目"))
        XCTAssertTrue(text.contains("0〜3"))
        XCTAssertTrue(text.contains("3件目"))
        XCTAssertTrue(text.contains("hourlyWage"))
        XCTAssertTrue(repo.tasks().isEmpty)
    }

    func testRemovedTypesAreRefusedForNewButKeptForExisting() throws {
        let repo = try makeRepo()
        let spec = JSONValue.object(["type": .string("club"), "details": .object([:])])
        let base: [String: JSONValue] = ["title": .string("練習"), "start": .number(Double(now + HOUR)), "end": .number(Double(now + 2 * HOUR)), "spec": spec]
        let text = reason(repo, AIContext(), change("add", "event", eventID, base))
        XCTAssertTrue(text.contains("無くなりました"))
        XCTAssertTrue(text.contains("happening"))
        var old = MTEvent.make(title: "前からある", calendarId: MTCalendar.selfId, start: now + HOUR, end: now + 2 * HOUR, now: now, id: eventID)
        old.extra = .object(["spec": spec])
        try repo.saveEvent(old, isNew: true)
        let revision = ChatGPTTransfer.revision(try XCTUnwrap(repo.event(eventID)).raw)
        XCTAssertEqual(reason(repo, AIContext(), change("edit", "event", eventID, ["title": .string("改名"), "spec": spec], revision: revision)), "")
    }

    func testSoundScenesAreCheckedAndWakeCannotBeSilent() throws {
        let repo = try makeRepo()
        func scenes(_ value: [String: JSONValue]) -> String { reason(repo, AIContext(), change("edit", "notification", "pref.sound.scenes", ["value": .object(value)])) }
        XCTAssertEqual(scenes(["leave": .string("wood"), "bring": .string("silent")]), "")
        XCTAssertTrue(scenes(["どこか": .string("wood")]).contains("使える場面"))
        XCTAssertTrue(scenes(["wake": .string("silent")]).contains("無音にできません"))
        XCTAssertTrue(scenes(["leave": .string("trumpet")]).contains("使える値"))
    }

    func testStaleRevisionAndReadOnlySettings() throws {
        let repo = try makeRepo()
        let step = try XCTUnwrap(repo.morningRoutine().steps.first?.id)
        XCTAssertTrue(reason(repo, AIContext(), change("edit", "morning", step, ["name": .string("x")], revision: "古い")).contains("変わりました"))
        XCTAssertTrue(reason(repo, AIContext(), change("edit", "setting", "autoDelete.enabled", ["value": .bool(true)])).contains("AI からは変えられません"))
        for id in ["chatgpt.autoApply", "shareExtendedRecords", "focus.selection", "iosChatGPTLiveResults"] {
            XCTAssertTrue(reason(repo, AIContext(), change("edit", "setting", id, ["value": .bool(true)])).contains("見つかりません"), id)
        }
    }

    // MARK: 実行中の制限

    func testRunningRestrictionsCannotBeEndedOrWeakened() throws {
        let repo = try makeRepo()
        var task = MTTask.make(title: "集中", now: now, id: taskID)
        task.extra = .object(["lockPhone": .bool(true)])
        try repo.saveTask(task, isNew: true)
        let revision = ChatGPTTransfer.revision(try XCTUnwrap(repo.task(taskID)).raw)
        let context = AIContext(device: ["lock.morning": .bool(true)], running: .init(tasks: [taskID], morning: true, night: true))
        for entry in [change("delete", "task", taskID, revision: revision),
                      change("edit", "task", taskID, ["lockPhone": .bool(false)], revision: revision),
                      change("edit", "task", taskID, ["taskAction": .string("start")], revision: revision),
                      change("edit", "deviceControl", "lock.morning", ["value": .bool(false)]),
                      change("add", "morning", newID, ["type": .string("step"), "name": .string("x")]),
                      change("edit", "deviceControl", "night.lockPhone", ["value": .bool(false)])] {
            XCTAssertTrue(reason(repo, context, entry).contains("実行中"), "\(entry)")
        }
        // 名前やメモは変えてよい
        let undo = try apply(repo, AIContext(), change("edit", "task", taskID, ["lockPhone": .bool(false)], revision: revision))
        XCTAssertThrowsError(try ChatGPTTransfer.undo(undo, in: repo, context: context))
        let latest = ChatGPTTransfer.revision(try XCTUnwrap(repo.task(taskID)).raw)
        XCTAssertEqual(reason(repo, context, change("edit", "task", taskID, ["notes": .string("メモ")], revision: latest)), "")
    }

    // MARK: 読み取り

    func testCollectionsHideSecretsAndPersonalValues() throws {
        let repo = try makeRepo()
        repo.updateSettings { $0.raw = $0.raw.merging(.object(["iosChatGPTLiveResults": .object(["秘密の鍵": .string("x")]), "apiToken": .string("SECRET-VALUE")])) }
        var event = MTEvent.make(title: "予定", calendarId: MTCalendar.selfId, start: now, end: now + HOUR, now: now, id: eventID)
        event.extra = .object(["accessToken": .string("SECRET-VALUE"), "shopping": .string("牛乳"), "pin": .string("SECRET-VALUE")])
        try repo.saveEvent(event, isNew: true)
        let context = AIContext(device: ["account.homeAddress": .string("自宅の住所の値"),
                                         AIContext.placesKey: .array([.object(["id": .string("p"), "name": .string("家"), "address": .string("自宅の住所の値"), "symbol": .string("house.fill")])])])
        func text(_ context: AIContext, _ extended: Bool) -> String {
            JSONValue.object(ChatGPTTransfer.collections(repo, context: context, extended: extended).mapValues { .array($0) }).canonical
        }
        XCTAssertFalse(text(context, false).contains("自宅の住所の値"))
        XCTAssertTrue(rows(repo, "events", context).isEmpty)
        var open = context
        open.personal = true
        let shared = text(open, true)
        XCTAssertTrue(shared.contains("自宅の住所の値"))
        XCTAssertTrue(shared.contains("牛乳"))
        XCTAssertFalse(shared.contains("SECRET-VALUE"))
        XCTAssertFalse(shared.contains("iosChatGPTLiveResults"))
    }

    func testSchemaListsEveryKindAndEveryExampleIsAccepted() {
        let kinds = Set(ChatGPTTransfer.editableSchema().compactMap { $0["kind"]?.stringValue })
        XCTAssertEqual(kinds, Set((ChatGPTTransfer.Kind.allCases + ChatGPTTransfer.Kind.connected).map(\.rawValue)))
        for shape in AIShape.all { for field in shape.fields {
            XCTAssertTrue(field.rule.accepts(field.example ?? field.rule.example), "\(shape.label) \(field.key)")
        } }
        for setting in AISetting.all { XCTAssertTrue(setting.rule.accepts(setting.fallback), setting.id) }
        XCTAssertEqual(Set(AISetting.all.map(\.id)).count, AISetting.all.count)
    }

    func testFittedDropsOldestFirstAndStaysUnderTheLimit() {
        func item(_ i: Int, _ at: EpochMs) -> JSONValue { .object(["id": .string("\(i)"), "start": .number(Double(at)), "notes": .string(String(repeating: "あ\"", count: 200))]) }
        let occurrences = (-50..<50).map { item($0, now + EpochMs($0) * DAY) }
        let snapshot = JSONValue.object(["format": .string("my-time-snapshot-v1"), "occurrences": .array(occurrences)])
        let events = (0..<200).map { item($0, now - EpochMs($0) * DAY) }
        for limit in [60_000, 30_000, 5_000] {
            let value = ChatGPTTransfer.fitted(snapshot, records: ["events": events, "settings": []], maxBytes: limit, now: now)
            XCTAssertLessThanOrEqual(value.canonical.utf8.count, limit)
            XCTAssertNotNil(value["occurrences"])
            if limit == 30_000 {
                let kept = (value["occurrences"]?.arrayValue ?? []).compactMap { $0["id"]?.stringValue }.compactMap(Int.init)
                XCTAssertTrue(kept.contains(0))
                XCTAssertFalse(kept.contains(-50))
                XCTAssertNotNil(value["truncated"]?["events"])
            }
        }
        let small = ChatGPTTransfer.fitted(snapshot, records: ["settings": []], maxBytes: 2_000_000, now: now)
        XCTAssertNil(small["truncated"])
        XCTAssertNotNil(small["recordsJSON"]?.stringValue)
    }

    func testResultsKeepReasonAndOnlyTheNewestFifty() {
        var settings = AppSettings(json: nil)
        for i in 0..<60 { ChatGPTTransfer.addResult("r\(i)", applied: i % 2 == 0, reason: "1件目　値が違います", at: now + EpochMs(i), settings: &settings) }
        let rows = ChatGPTTransfer.results(settings)
        XCTAssertEqual(rows.count, 50)
        XCTAssertEqual(rows.first?["id"], .string("r59"))
        XCTAssertEqual(rows.first?["status"], .string("rejected"))
        XCTAssertNotNil(rows.first?["fix"]?.stringValue)
        XCTAssertNil(rows[1]["reason"])
    }

    // MARK: 1項目の変更

    private func field(_ collection: String, _ id: String, _ field: String, _ before: JSONValue, _ after: JSONValue) -> Data {
        JSONValue.object(["format": .string("field-v1"), "collection": .string(collection), "id": .string(id), "field": .string(field),
                          "before": .string(before.canonical), "after": .string(after.canonical)]).data
    }

    func testFieldEditForEventSettingAndCalendar() throws {
        let repo = try makeRepo()
        try repo.saveEvent(MTEvent.make(title: "前", calendarId: MTCalendar.selfId, start: now, end: now + HOUR, now: now, id: eventID), isNew: true)
        func run(_ data: Data) throws -> ChatGPTTransfer.Undo {
            try ChatGPTTransfer.applyWithUndo(ChatGPTTransfer.preview(data, in: repo), to: repo).undo
        }
        _ = try run(field("events", eventID, "title", .string("前"), .string("後")))
        XCTAssertEqual(repo.event(eventID)?.title, "後")
        XCTAssertEqual(try run(field("settings", "pref.travelBuffer", "value", .number(20), .number(5))).deviceAfter["pref.travelBuffer"], .number(5))
        let undo = try run(field("calendars", MTCalendar.selfId, "name", .string("自分"), .string("わたし")))
        XCTAssertEqual(repo.calendars().first { $0.id == MTCalendar.selfId }?.name, "わたし")
        try ChatGPTTransfer.undo(undo, in: repo)
        XCTAssertEqual(repo.calendars().first { $0.id == MTCalendar.selfId }?.name, "自分")
        XCTAssertThrowsError(try run(field("events", eventID, "title", .string("前"), .string("x")))) { XCTAssertTrue("\($0)".contains("変わりました")) }
        XCTAssertThrowsError(try run(field("chatgpt", "x", "token", .null, .string("x")))) { XCTAssertTrue("\($0)".contains("使える値")) }
        XCTAssertThrowsError(try run(field("calendars", MTCalendar.selfId, "kind", .string("general"), .string("x"))))
    }
}
