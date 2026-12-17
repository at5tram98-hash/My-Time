import XCTest
@testable import MyTimeCore

/// 出発（◆）の決まり：授業の続き・手で決めた時刻・既定の移動時間・出発場所
final class DepartureTests: XCTestCase {
    let time = DomainTime(timeZone: TimeZone(identifier: "Asia/Tokyo")!)
    let now: EpochMs = 1_794_793_200_000
    var day: EpochMs { time.addDays(time.startOfDay(now), 1) }
    func at(_ h: Int, _ m: Int = 0) -> EpochMs { time.at(day: day, hour: h, minute: m) }

    func occ(_ id: String, _ start: EpochMs, minutes: Int = 90, spec: String? = "class", extra: [String: JSONValue] = [:]) -> EventOccurrence {
        var e = MTEvent.make(title: id, calendarId: MTCalendar.selfId, start: start, end: start + EpochMs(minutes) * MINUTE, now: now, id: id)
        var x = extra
        if let spec { x["spec"] = .object(["type": .string(spec)]) }
        e.extra = .object(x)
        return EventOccurrence(id: id, masterId: id, originalStart: nil, event: e, start: e.start, end: e.end, title: id)
    }
    let settings = DepartureSettings(defaultTravelMinutes: 30)

    func testConsecutiveClassesDoNotDepartAgain() {
        let a = occ("1限", at(9)), b = occ("2限", at(10, 40)), c = occ("5限", at(16, 20))
        let list = [a, b, c]
        XCTAssertEqual(a.event.specType, .class)
        XCTAssertEqual(Departure.resolve(a, among: list, settings: settings, time: time)?.at, at(8, 30))
        // 1限の後に続く2限は出発しない
        XCTAssertNil(Departure.resolve(b, among: list, settings: settings, time: time))
        // 2限の終わり（12:10）から4時間以上空いた5限は出発する
        XCTAssertEqual(Departure.resolve(c, among: list, settings: settings, time: time)?.at, at(15, 50))
    }

    func testManualClassDepartureByWeekdayAndDay() {
        let a = occ("1限", at(9)), b = occ("2限", at(10, 40))
        var s = settings
        s.classWeekday[time.weekday(day)] = 8 * 60 + 5
        XCTAssertEqual(Departure.resolve(a, among: [a, b], settings: s, time: time)?.at, at(8, 5))
        XCTAssertEqual(Departure.resolve(a, among: [a, b], settings: s, time: time)?.manual, true)
        // 日ごとの時刻は曜日ごとより優先
        s.classDay[day] = 7 * 60 + 50
        XCTAssertEqual(Departure.resolve(a, among: [a, b], settings: s, time: time)?.at, at(7, 50))
        XCTAssertNil(Departure.resolve(b, among: [a, b], settings: s, time: time))
        // 朝の授業から4時間以上空いた夕方の授業：決めた時刻が朝の授業の後なら、それを使う
        let c = occ("5限", at(16, 20))
        s.classDay[day] = 15 * 60 + 40
        XCTAssertEqual(Departure.resolve(c, among: [a, b, c], settings: s, time: time)?.at, at(15, 40))
    }

    func testDefaultTravelAndExplicitZeroAndOrigin() {
        let place: JSONValue = .object(["name": .string("駅前クリニック")])
        let withPlace = occ("通院", at(14), spec: nil, extra: ["place": place])
        XCTAssertEqual(Departure.resolve(withPlace, among: [withPlace], settings: settings, time: time)?.minutes, 30)
        // 場所が無ければ出発しない
        let noPlace = occ("会議", at(14), spec: nil)
        XCTAssertNil(Departure.resolve(noPlace, among: [noPlace], settings: settings, time: time))
        // 移動時間を 0 にしたら出発しない
        let zero = occ("通院0", at(14), spec: nil, extra: ["place": place, "travelMinutes": .number(0)])
        XCTAssertNil(Departure.resolve(zero, among: [zero], settings: settings, time: time))
        // 出発場所を選べる・行き先と同じなら出発しない
        let from = occ("通院2", at(14), spec: nil, extra: ["place": place, "travelMinutes": .number(15), "departFrom": .object(["name": .string("大学")])])
        XCTAssertEqual(Departure.resolve(from, among: [from], settings: settings, time: time)?.from, "大学")
        let same = occ("通院3", at(14), spec: nil, extra: ["place": place, "departFrom": .object(["name": .string("駅前クリニック")])])
        XCTAssertNil(Departure.resolve(same, among: [same], settings: settings, time: time))
        // 既定の移動時間が無い設定なら、空のままでは付かない（これまでと同じ）
        XCTAssertNil(Departure.resolve(withPlace, among: [withPlace], settings: DepartureSettings(), time: time))
    }

    /// 朝の自動配置：移動時間が空でも、場所のある予定・授業は既定の移動時間を見て朝を置く
    func testMorningUsesDefaultTravelAndManualClassDeparture() {
        let saved = Departure.settings
        defer { Departure.settings = saved; Departure.setDayProvider(time: .current, nil) }
        Departure.setDayProvider(time: time, nil)
        Departure.settings = DepartureSettings(defaultTravelMinutes: 30)
        let place: JSONValue = .object(["name": .string("駅前クリニック")])
        let a = occ("通院", at(10), spec: nil, extra: ["place": place])
        let anchors = MorningAuto.candidates(day: day, events: [a], tasks: [], time: time)
        XCTAssertEqual(anchors.first?.travelMinutes, 30)
        // 授業：手で決めた出発時刻（8:20）なら、授業 9:00 までの 40 分を移動として朝を置く
        var s = Departure.settings; s.classWeekday[time.weekday(day)] = 8 * 60 + 20; Departure.settings = s
        let c = occ("1限", at(9))
        let plan = MorningAuto.planning(day: day, events: [c], tasks: [], prepMinutes: 20, time: time).plan
        XCTAssertEqual(plan?.leaveAt, at(8, 20))
    }

    func testClassTravelIsSharedAndShiftUsesWorkplace() {
        let s = DepartureSettings(defaultTravelMinutes: 30, classTravelMinutes: 55, employerTravel: ["emp1": 20])
        // 授業は授業の移動時間（場所が空でも学校へ）
        let c = occ("線形代数", at(9))
        XCTAssertEqual(Departure.resolve(c, among: [c], settings: s, time: time)?.minutes, 55)
        XCTAssertEqual(s.destination(of: c.event), "京都産業大学")
        // シフトはバイト先の移動時間
        var w = occ("バイト", at(17), minutes: 300, spec: nil)
        w.event.employerId = "emp1"
        XCTAssertEqual(Departure.resolve(w, among: [w], settings: s, time: time)?.minutes, 20)
        // 予定で移動時間を入れていれば、それが優先
        var x = w.event.extra?.objectValue ?? [:]; x["travelMinutes"] = .number(40); w.event.extra = .object(x)
        XCTAssertEqual(Departure.resolve(w, among: [w], settings: s, time: time)?.minutes, 40)
    }
}
