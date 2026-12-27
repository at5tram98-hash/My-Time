import XCTest
@testable import MyTimeCore

final class DailyCareTests: XCTestCase {
    let time = DomainTime(timeZone: TimeZone(identifier: "Asia/Tokyo")!)
    var day: EpochMs { time.startOfDay(1_794_711_600_000) }
    func at(_ h: Int, _ d: Int = 0) -> EpochMs { time.addDays(day, d) + EpochMs(h) * HOUR }

    private func meal(_ id: String, _ type: SpecTypeId, _ menu: String, _ when: EpochMs, _ more: [String: JSONValue] = [:]) -> MTTask {
        var t = MTTask.make(title: "食事", now: at(8), id: id, timeZone: "Asia/Tokyo")
        t.plannedStart = when; t.plannedEnd = when + HOUR
        t.extra = .object(["spec": .object(["type": .string(type.rawValue), "details": .object(more.merging(["menu": .string(menu)]) { a, _ in a })])])
        return t
    }

    func testCookStartAndMissing() {
        let d: [String: JSONValue] = ["cookMinutes": .number(40), "ingredients": .array([MealPlan.checkItem("米", done: true), MealPlan.checkItem("卵"), MealPlan.checkItem("卵")])]
        XCTAssertEqual(MealPlan.cookStart(eatAt: at(19), details: d), at(19) - 40 * MINUTE)
        XCTAssertNil(MealPlan.cookStart(eatAt: nil, details: d))
        XCTAssertEqual(MealPlan.missing(d), ["卵"])
    }

    func testChoicesPutYesterdayLast() {
        let target = meal("x", .dinner, "", at(19))
        let list = MealPlan.choices(for: target, in: [
            target, meal("a", .dinner, "カレー", at(19, -1)), meal("b", .dinner, "うどん", at(19, -5)),
            meal("c", .dinner, "うどん", at(19, -3)), meal("d", .dinner, "鍋", at(19, -9)), meal("e", .lunch, "パスタ", at(12, -20)), meal("f", .dinner, "古い", at(19, -200)),
        ], now: at(8), time: time)
        XCTAssertEqual(list.map(\.menu), ["鍋", "うどん", "パスタ", "カレー"])
        XCTAssertEqual(list.map(\.isNear), [false, false, false, true])
    }

    func testShoppingIsCreatedOnceThenAppended() throws {
        let repo = Repository(store: InMemoryStore(), clock: { [unowned self] in at(8) })
        var t = meal("m", .dinner, "カレー", at(19), ["ingredients": .array([MealPlan.checkItem("米", done: true), MealPlan.checkItem("肉")])])
        try repo.saveTask(t, isNew: true)
        let first = try repo.createMealShopping("m", time: time)
        let made = try XCTUnwrap(repo.task(first.taskID))
        XCTAssertEqual(made.specType, .shopping); XCTAssertEqual(made.onDay, at(0)); XCTAssertEqual(made.title, "カレーの買い物")
        XCTAssertThrowsError(try repo.createMealShopping("m", time: time))
        t = meal("m", .dinner, "カレー", at(19), ["ingredients": .array([MealPlan.checkItem("肉"), MealPlan.checkItem("にんじん")])])
        try repo.saveTask(t, isNew: false)
        let second = try repo.createMealShopping("m", time: time)
        XCTAssertEqual(second.taskID, first.taskID); XCTAssertEqual(second.added, ["にんじん"])
        try repo.undoMealShopping(second)
        XCTAssertEqual(MealPlan.names(repo.task(first.taskID)?.extra?["spec"]?["details"]?["items"]), ["肉"])
    }

    func testBath() { XCTAssertEqual(BathPlan.start(bedAt: at(23), minutes: 30), at(21)) }
}
