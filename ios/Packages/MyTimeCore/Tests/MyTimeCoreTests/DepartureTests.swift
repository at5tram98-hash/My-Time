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

    // MARK: 10：いろいろな1日を想定した確かめ

    private func placed(_ name: String, _ more: [String: JSONValue] = [:]) -> [String: JSONValue] {
        var x = more; x["place"] = .object(["name": .string(name)]); return x
    }
    private func leaves(_ list: [EventOccurrence], _ s: DepartureSettings? = nil) -> [String] {
        list.filter { Departure.resolve($0, among: list, settings: s ?? settings, time: time) != nil }.map(\.id)
    }

    /// 家で過ごす日：場所の無い予定には、移動時間が残っていても出発を付けない
    func testHomeDayHasNoDeparture() {
        let list = [
            occ("掃除", at(8), spec: "cleaning"),
            occ("勉強", at(10), spec: nil, extra: ["travelMinutes": .number(30)]),
            occ("オンライン会議", at(13), spec: "meeting", extra: placed("オンライン", ["travelMinutes": .number(20)])),
            occ("映画", at(20), spec: nil, extra: placed("自宅")),
        ]
        XCTAssertEqual(leaves(list), [])
        let saved = Departure.settings
        defer { Departure.settings = saved; Departure.setDayProvider(time: .current, nil) }
        Departure.setDayProvider(time: time, nil); Departure.settings = settings
        for a in MorningAuto.candidates(day: day, events: list, tasks: [], time: time) { XCTAssertEqual(a.travelMinutes, 0, a.id) }
    }

    /// 授業の日：続く授業・重なった授業・二重に入った同じ授業では、最初の1回だけ出発する
    func testClassDayDepartsOnce() {
        XCTAssertEqual(leaves([occ("1限", at(9)), occ("2限", at(10, 45)), occ("3限", at(13, 15)), occ("4限", at(15))]), ["1限"])
        XCTAssertEqual(leaves([occ("a", at(9)), occ("b", at(9))]), ["a"])
        XCTAssertEqual(leaves([occ("長い実習", at(9), minutes: 240), occ("途中の講義", at(10, 45))]), ["長い実習"])
        // 授業のあと、同じ学校での予定も出発しない
        XCTAssertEqual(leaves([occ("4限", at(15)), occ("相談", at(16, 40), minutes: 30, spec: nil, extra: placed("京都産業大学"))]), ["4限"])
    }

    /// 授業のあとバイト：学校と勤務先は別の場所なので、どちらも出発する。休憩をはさむ同じ勤務先の続きは出発しない
    func testClassThenSplitShift() {
        var a = occ("昼シフト", at(13), minutes: 180, spec: "shift"), b = occ("夜シフト", at(17), minutes: 240, spec: "shift")
        a.event.employerId = "emp1"; b.event.employerId = "emp1"
        let s = DepartureSettings(defaultTravelMinutes: 30, employerTravel: ["emp1": 20])
        XCTAssertEqual(leaves([occ("1限", at(9)), a, b], s), ["1限", "昼シフト"])
    }

    /// 場所が違う予定が続く日は、それぞれで出発する。終日・中止した予定は出発しない
    func testErrandsAcrossPlaces() {
        let list = [occ("歯医者", at(10), minutes: 45, spec: "appointment", extra: placed("駅前歯科")),
                    occ("買い物", at(11, 30), minutes: 45, spec: "shopping", extra: placed("スーパー")),
                    occ("お会計の確認", at(12, 20), minutes: 10, spec: nil, extra: placed("スーパー"))]
        XCTAssertEqual(leaves(list), ["歯医者", "買い物"])
        let allDay = occ("旅行", at(0), minutes: 1440, spec: "trip", extra: placed("東京", ["allDay": .bool(true)]))
        XCTAssertEqual(leaves([allDay]), [])
    }

    /// オンラインの授業・ほかの人の授業・日をまたぐ授業
    func testOnlineOtherPersonAndMidnightClasses() {
        XCTAssertEqual(leaves([occ("オンライン授業", at(9), extra: ["meetingUrl": .string("https://example.com/a")])]), [])
        var other = occ("ほかの人の1限", at(9)); other.event.calendarId = MTCalendar.mioId
        XCTAssertEqual(leaves([other, occ("2限", at(10, 45))]).contains("2限"), true)
        let late = occ("夜の講義", at(22, 30), minutes: 120), next = occ("深夜の講義", at(24, 40), minutes: 60)
        XCTAssertEqual(leaves([late, next]), ["夜の講義"])
    }

    /// 出かけない朝は「出発」にしない。家のタスクが先にあっても、出かける予定に合わせる
    func testMorningFollowsOutingNotHomeTask() {
        let saved = Departure.settings
        defer { Departure.settings = saved; Departure.setDayProvider(time: .current, nil) }
        Departure.setDayProvider(time: time, nil); Departure.settings = settings
        var chore = MTTask.make(title: "洗濯", now: now, id: "chore")
        chore.plannedStart = at(7); chore.plannedEnd = at(7, 10)
        let trip = occ("通院", at(11), spec: nil, extra: placed("駅前クリニック"))
        let plan = MorningAuto.planning(day: day, events: [trip], tasks: [chore], prepMinutes: 20, time: time).plan
        XCTAssertEqual(plan?.anchor.id, "event:通院"); XCTAssertEqual(plan?.departs, true); XCTAssertEqual(plan?.leaveAt, at(10, 30))
        let online = occ("オンライン授業", at(9), extra: ["meetingUrl": .string("https://example.com/a")])
        let home = MorningAuto.planning(day: day, events: [online], tasks: [], prepMinutes: 20, time: time).plan
        XCTAssertEqual(home?.departs, false)
    }
}
