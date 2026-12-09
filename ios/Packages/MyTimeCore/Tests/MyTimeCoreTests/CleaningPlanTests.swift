import XCTest
@testable import MyTimeCore

final class CleaningPlanTests: XCTestCase {
    private let time = DomainTime(timeZone: TimeZone(identifier: "Asia/Tokyo")!)

    func testDueItemsIncludeTodayAndOnlyScheduledItems() {
        let today = time.startOfDay(100 * DAY)
        let yesterday = time.addDays(today, -1)
        let old = time.addDays(today, -4)
        let book = CleaningBook(areas: [
            CleaningArea(id: "room", name: "部屋", symbol: "house", items: [
                .init(id: "today", name: "机", frequency: .daily, lastDone: yesterday),
                .init(id: "optional", name: "棚"),
                .init(id: "first", name: "ドア", frequency: .weekly),
                .init(id: "fresh", name: "窓", frequency: .weekly, lastDone: yesterday),
                .init(id: "late", name: "床", frequency: .daily, lastDone: old),
            ])
        ])
        let entries = CleaningPlan.dueItems(in: book, at: today, time: time)
        XCTAssertEqual(entries.map(\.item.id), ["late", "first", "today"])
        XCTAssertEqual(entries.map(\.timing), [.overdue(3), .unrecorded, .dueToday])
        XCTAssertEqual(entries.map(\.areaID), ["room", "room", "room"])
    }

    func testBudgetSkipsAnOversizedItemAndUsesTheDefaultForOtherItems() {
        let book = CleaningBook(areas: [
            .init(id: "room", name: "部屋", symbol: "house", items: [
                .init(id: "large", name: "窓", frequency: .daily, estimatedMinutes: 20),
                .init(id: "default", name: "鏡", frequency: .daily),
                .init(id: "small", name: "机", frequency: .daily, estimatedMinutes: 3),
            ])
        ])
        let entries = CleaningPlan.dueItems(in: book, at: 100, time: time)
        XCTAssertEqual(CleaningPlan.fitting(entries, minutes: -1).entries.count, 0)
        let plan = CleaningPlan.fitting(entries, minutes: 8)
        XCTAssertEqual(plan.entries.map(\.item.id), ["default", "small"])
        XCTAssertEqual(plan.totalMinutes, 8)
        XCTAssertEqual(CleaningPlan.fitting(entries, minutes: 22).entries.map(\.item.id), ["large"])
    }

    func testScopedFinishesDoNotAddOtherItemsAndKeepOtherRoomsInProgress() throws {
        let a = CleaningArea(id: "a", name: "浴室", symbol: "bathtub", items: [
            .init(id: "one", name: "浴槽"), .init(id: "omitted", name: "壁", lastDone: 900)
        ])
        let b = CleaningArea(id: "b", name: "部屋", symbol: "house", items: [.init(id: "two", name: "机")])
        var book = CleaningBook(areas: [a, b],
                                active: .init(id: "session", startedAt: 100, areaIds: ["a", "b"],
                                              results: ["one": .yes, "two": .skip, "omitted": .yes],
                                              selectedItemIDs: ["one", "two"]))
        XCTAssertEqual(book.active?.statuses(in: book.areas).map(\.item.id), ["one", "two"])
        XCTAssertEqual(book.finishArea("a", at: 200)?.results, ["one": .yes])
        XCTAssertEqual(book.active?.selectedItemIDs, ["two"])
        XCTAssertEqual(book.active?.results, ["two": .skip])
        XCTAssertEqual(book.areas[0].items[1].lastDone, 900)
        XCTAssertEqual(book.finish(at: 300)?.results, ["two": .skip])
        XCTAssertEqual(book.history.count, 2)
        XCTAssertNil(book.active)
        XCTAssertNil(book.finish(at: 400))
    }

    func testOldItemsAndSessionsDecodeWithTheirPreviousScope() throws {
        let data = #"{"id":"old","name":"机","lastDone":100}"#
        let item = try JSONDecoder().decode(CleaningItem.self, from: Data(data.utf8))
        XCTAssertNil(item.estimatedMinutes)
        XCTAssertEqual(item.planningMinutes, 5)
        let session = #"{"id":"old","startedAt":100,"areaIds":["a"],"results":{},"names":{}}"#
        let active = try JSONDecoder().decode(CleaningSession.self, from: Data(session.utf8))
        XCTAssertNil(active.selectedItemIDs)
        XCTAssertEqual(active.items(in: .init(id: "a", name: "部屋", symbol: "house", items: [item])), [item])
    }

    func testOverdueDaysCountCalendarDaysAcrossSpringClockChange() {
        let losAngeles = DomainTime(timeZone: TimeZone(identifier: "America/Los_Angeles")!)
        let now = losAngeles.ms(losAngeles.calendar.date(from: DateComponents(year: 2026, month: 3, day: 9, hour: 12))!)
        let last = losAngeles.addDays(losAngeles.startOfDay(now), -2)
        let item = CleaningItem(name: "床", frequency: .daily, lastDone: last)
        XCTAssertEqual(item.overdueDays(now: now, time: losAngeles), 1)
    }

    func testFinishingWithAnEarlierClockPreservesTheNewerCompletion() {
        let area = CleaningArea(id: "a", name: "部屋", symbol: "house",
                                items: [.init(id: "i", name: "机", lastDone: 500)])
        var book = CleaningBook(areas: [area], active: .init(startedAt: 200, areaIds: ["a"], results: ["i": .yes]))
        XCTAssertEqual(book.finish(at: 100)?.endedAt, 200)
        XCTAssertEqual(book.areas[0].items[0].lastDone, 500)
    }
}
