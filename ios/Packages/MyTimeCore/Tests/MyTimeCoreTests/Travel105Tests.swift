import XCTest
@testable import MyTimeCore

/// 10.5：出発と移動の場面の表。1日の並びを渡し、だれが・いつ・どこから・何分遅れで出るかを確かめる
final class Travel105Tests: XCTestCase {
    let time = DomainTime(timeZone: TimeZone(identifier: "Asia/Tokyo")!)
    let now: EpochMs = 1_794_793_200_000
    var day: EpochMs { time.addDays(time.startOfDay(now), 1) }
    func at(_ h: Int, _ m: Int = 0) -> EpochMs { day + EpochMs(h * 60 + m) * MINUTE }

    let base = DepartureSettings(defaultTravelMinutes: 30, classTravelMinutes: 50,
                                 employerTravel: ["muji": 25, "gu": 40], employerBuffer: ["muji": 10],
                                 employerPlaces: ["muji": "無印", "gu": "GU"])

    func occ(_ id: String, _ from: EpochMs, _ to: EpochMs, spec: String? = nil, place: String? = nil, employer: String? = nil,
             travel: Int? = nil, more: [String: JSONValue] = [:]) -> EventOccurrence {
        var e = MTEvent.make(title: id, calendarId: MTCalendar.selfId, start: from, end: to, now: now, id: id)
        var x = more
        if let spec { x["spec"] = .object(["type": .string(spec)]) }
        if let place { x["place"] = .object(["name": .string(place)]) }
        if let travel { x["travelMinutes"] = .number(Double(travel)) }
        e.extra = .object(x); e.employerId = employer
        return EventOccurrence(id: id, masterId: id, originalStart: nil, event: e, start: from, end: to, title: id)
    }
    func klass(_ id: String, _ from: EpochMs, _ to: EpochMs, more: [String: JSONValue] = [:]) -> EventOccurrence { occ(id, from, to, spec: "class", more: more) }

    /// 「予定 時刻 出発地 遅れ」の形で並べる（出発しない予定は出ない）
    func table(_ list: [EventOccurrence], _ s: DepartureSettings? = nil) -> [String] {
        list.compactMap { o in
            Departure.resolve(o, among: list, settings: s ?? base, time: time).map {
                "\(o.id) \(time.hm($0.at)) \($0.from)" + ($0.late > 0 ? " \($0.late)分遅れ" : "") + ($0.estimated ? " 目安" : "")
            }
        }
    }
    func decide(_ o: EventOccurrence, _ list: [EventOccurrence], _ s: DepartureSettings? = nil) -> DepartureDecision {
        Departure.decide(o, among: list, settings: s ?? base, time: time)
    }

    // MARK: 続く授業・空き・オンライン

    func testClassesInARowDepartOnceEvenWithGap() {
        XCTAssertEqual(table([klass("1限", at(9), at(10, 30)), klass("2限", at(10, 45), at(12, 15)), klass("4限", at(15), at(16, 30))]), ["1限 8:10 自宅"])
    }

    func testCampusPlacesCountAsSchool() {
        let list = [klass("1限", at(9), at(10, 30)), occ("昼", at(12), at(12, 40), place: "学食"), klass("3限", at(13, 15), at(14, 45)),
                    occ("相談", at(15), at(15, 30), place: "京都産業大学 14号館")]
        XCTAssertEqual(table(list), ["1限 8:10 自宅"])
    }

    func testOnlineClassDoesNotPutYouAtSchool() {
        let link: [String: JSONValue] = ["meetingUrl": .string("https://example.com/a")]
        // 家でオンライン → 学校へは家から出る。オンラインの途中では出ない
        let home = [klass("オンライン", at(9), at(10, 30), more: link), klass("2限", at(10, 45), at(12, 15))]
        XCTAssertEqual(decide(home[0], home), .none(.online))
        XCTAssertEqual(table(home), ["2限 10:30 自宅 35分遅れ"])
        // 学校にいる間のオンライン授業は、続きのまま
        let school = [klass("1限", at(9), at(10, 30)), klass("オンライン", at(13), at(14, 30), more: link), klass("5限", at(16, 30), at(18))]
        XCTAssertEqual(table(school), ["1限 8:10 自宅"])
    }

    func testTownPlacesAreNotCampus() {
        for name in ["料理教室", "大戸屋食堂", "オープンキャンパス会場", "キャンパスプラザ京都"] {
            let list = [klass("4限", at(15), at(16, 30)), occ("用事", at(18), at(19), place: name)]
            XCTAssertEqual(decide(list[1], list).leave?.from, "京都産業大学", name)
        }
        for name in ["6302教室", "食堂", "神山キャンパス", "12号館"] {
            let list = [klass("4限", at(15), at(16, 30)), occ("用事", at(18), at(19), place: name)]
            XCTAssertEqual(decide(list[1], list), .none(.stays("4限")), name)
        }
        XCTAssertEqual(decide(occ("講義", at(9), at(10), spec: "class", place: "オンライン（Zoom）"), []), .none(.online))
    }

    func testDayTimeWinsDuringOnlineClassAtHome() {
        let list = [klass("オンライン", at(9), at(10, 30), more: ["meetingUrl": .string("https://example.com/a")]), klass("2限", at(10, 45), at(12, 15))]
        var s = base; s.classDay[day] = 10 * 60
        XCTAssertEqual(table(list, s), ["2限 10:00 自宅"])
        // 学校や用事の途中には出ない
        let out = [occ("歯医者", at(9), at(10, 30), place: "駅前歯科"), klass("3限", at(13, 15), at(14, 45))]
        XCTAssertEqual(decide(out[1], out, s).leave?.manual, false)
    }

    // MARK: 授業とバイト・バイトのはしご

    func testClassThenShiftLeavesFromSchool() throws {
        let list = [klass("1限", at(9), at(10, 30)), occ("勤務", at(17), at(22), spec: "shift", employer: "muji", travel: 25)]
        // 6時間以上空くので、いちど家に帰っている
        XCTAssertEqual(table(list).last, "勤務 16:35 自宅")
        let near = [klass("3限", at(13, 15), at(14, 45)), occ("勤務", at(17), at(22), spec: "shift", employer: "muji", travel: 25)]
        let leave = try XCTUnwrap(decide(near[1], near).leave)
        XCTAssertEqual(leave.from, "京都産業大学"); XCTAssertEqual(leave.previousTitle, "3限"); XCTAssertEqual(leave.to, "無印")
        XCTAssertTrue(leave.estimated, "学校からの時間はまだ分からない"); XCTAssertEqual(leave.wait, 110)
        // 学校 → 勤務先の時間が分かれば、自宅からの値の写し（25分）より先に使う
        var s = base; s.routes[DepartureSettings.routeKey(from: "京都産業大学", to: "無印")] = 55
        XCTAssertEqual(table(near, s).last, "勤務 16:05 京都産業大学")
        // 手で入れた値（写しではない）は、道の時間より優先
        let hand = [near[0], occ("勤務", at(17), at(22), spec: "shift", employer: "muji", travel: 70)]
        XCTAssertEqual(table(hand, s).last, "勤務 15:50 京都産業大学 目安")
    }

    func testTwoWorkplacesAndSplitShift() {
        var s = base; s.routes[DepartureSettings.routeKey(from: "GU", to: "無印")] = 20
        // 逆向きの時間も使う。同じ勤務先の続きは出発しない
        let list = [occ("朝", at(9), at(12), spec: "shift", employer: "muji"), occ("昼", at(13), at(16), spec: "shift", employer: "gu"),
                    occ("夜", at(17), at(20), spec: "shift", employer: "gu")]
        XCTAssertEqual(table(list, s), ["朝 8:35 自宅", "昼 12:40 無印"])
        XCTAssertEqual(decide(list[2], list, s), .none(.stays("昼")))
    }

    func testClassAfterShiftDepartsFromWork() {
        let list = [klass("1限", at(9), at(10, 30)), occ("勤務", at(11, 30), at(13, 30), spec: "shift", employer: "muji"), klass("4限", at(15), at(16, 30))]
        XCTAssertEqual(table(list), ["1限 8:10 自宅", "勤務 11:05 京都産業大学 目安", "4限 14:10 無印 目安"])
    }

    // MARK: 間に合わない・重なり・二重

    func testNeverLeavesDuringThePreviousPlace() throws {
        let list = [occ("歯医者", at(10), at(11), place: "駅前歯科"), occ("昼食", at(11, 20), at(12, 30), place: "河原町", travel: 45)]
        let l = try XCTUnwrap(decide(list[1], list).leave)
        XCTAssertEqual(l.at, at(11)); XCTAssertEqual(l.minutes, 45); XCTAssertEqual(l.late, 25); XCTAssertEqual(l.lead(to: at(11, 20)), 20)
        // 場所の無い予定（家の用事）は途中で切り上げる。遅れにはしない
        let soft = [occ("勉強", at(9), at(10, 45)), occ("歯医者", at(11), at(12), place: "駅前歯科")]
        let m = try XCTUnwrap(decide(soft[1], soft).leave)
        XCTAssertEqual(m.at, at(10, 30)); XCTAssertEqual(m.late, 0); XCTAssertEqual(m.interrupts, "勉強"); XCTAssertEqual(m.from, "自宅")
    }

    func testOverlapsNeverGiveNegativeTravel() {
        let list = [occ("勤務", at(12), at(18), spec: "shift", employer: "muji"), occ("飲み会", at(17, 30), at(20), place: "河原町"),
                    occ("二重", at(17, 30), at(20), place: "梅田")]
        for o in list {
            guard let l = decide(o, list).leave else { continue }
            XCTAssertGreaterThan(l.minutes, 0); XCTAssertLessThanOrEqual(l.at, o.start); XCTAssertGreaterThanOrEqual(l.late, 0)
        }
        XCTAssertEqual(decide(list[1], list).leave?.from, "無印")
        XCTAssertEqual(decide(list[1], list).leave?.interrupts, "勤務")
    }

    func testTransitEventIsNotCountedTwice() {
        let bus = occ("バスで大学へ", at(8), at(8, 50), spec: "transit")
        let first = klass("1限", at(9), at(10, 30))
        XCTAssertEqual(decide(first, [bus, first]), .none(.covered("バスで大学へ")))
        // 手で決めた移動時間は優先
        let hand = occ("面接", at(9), at(10), place: "本社", travel: 70)
        XCTAssertEqual(decide(hand, [bus, hand]).leave?.minutes, 70)
    }

    // MARK: 早朝・日またぎ・終日・中止

    func testEarlyMorningAndOvernight() {
        let early = occ("始発", at(0, 20), at(1), place: "駅", travel: 35)
        XCTAssertEqual(decide(early, [early]).leave?.at, at(0) - 15 * MINUTE)
        // 夜勤明けの授業は勤務先から、続きの勤務は出発なし
        let night = occ("夜勤", at(0) - 2 * HOUR, at(6), spec: "shift", employer: "gu")
        let more = occ("残り", at(7), at(8), spec: "shift", employer: "gu")
        XCTAssertEqual(decide(more, [night, more]), .none(.stays("夜勤")))
        let morning = klass("1限", at(9), at(10, 30))
        XCTAssertEqual(decide(morning, [night, morning]).leave?.from, "GU")
        XCTAssertEqual(decide(klass("5限", at(16, 30), at(18)), [night]).leave?.from, "自宅")
    }

    func testAllDayAndCancelledAreIgnored() {
        let trip = occ("旅行", at(0), at(24), place: "東京", more: ["allDay": .bool(true)])
        let off = klass("1限", at(9), at(10, 30), more: ["struck": .bool(true)])
        let second = klass("2限", at(10, 45), at(12, 15))
        let list = [trip, off, second]
        XCTAssertEqual(decide(trip, list), .none(.allDay)); XCTAssertEqual(decide(off, list), .none(.cancelled))
        XCTAssertEqual(table(list), ["2限 9:55 自宅"], "中止した1限の続きにはしない")
    }

    // MARK: 手で決めた値

    func testWeekdayTimeIsNotUsedWhenItsClassIsCancelled() {
        var s = base; s.classWeekday[time.weekday(day)] = 8 * 60
        let first = klass("1限", at(9), at(10, 30)), second = klass("2限", at(10, 45), at(12, 15)), late = klass("4限", at(15), at(16, 30))
        XCTAssertEqual(table([first, second], s), ["1限 8:00 自宅"])
        XCTAssertEqual(table([klass("1限", at(9), at(10, 30), more: ["struck": .bool(true)]), second], s), ["2限 9:55 自宅"])
        XCTAssertEqual(table([late], s), ["4限 14:10 自宅"], "何時間も早くは出さない")
        // この日だけの時刻は、そのまま使う
        s.classDay[day] = 9 * 60
        XCTAssertEqual(table([late], s), ["4限 9:00 自宅"])
    }

    func testChosenOriginAndZero() {
        let first = occ("用事", at(12), at(13), place: "河原町")
        let from = { (name: String) in ["departFrom": JSONValue.object(["name": .string(name)])] }
        let next = occ("映画", at(15), at(17), place: "梅田", more: from("自宅"))
        XCTAssertEqual(decide(next, [first, next]).leave?.from, "自宅")
        XCTAssertEqual(decide(occ("a", at(15), at(16), place: "梅田", more: from("梅田")), [first]), .none(.samePlace))
        XCTAssertEqual(decide(occ("b", at(15), at(16), place: "梅田", travel: 0), [first]), .none(.zero))
        // 同じ場所でも「自宅から」と選んであれば出発する
        let again = occ("二次会", at(15), at(17), place: "河原町", more: from("自宅"))
        XCTAssertEqual(decide(again, [first, again]).leave?.at, at(14, 30))
    }

    func testNoPlaceHomeAndUnknownTime() {
        XCTAssertEqual(decide(occ("勉強", at(10), at(11), travel: 30), []), .none(.noPlace))
        XCTAssertEqual(decide(occ("映画", at(10), at(11), place: "自宅", travel: 30), []), .none(.home))
        XCTAssertEqual(decide(occ("歯医者", at(10), at(11), place: "駅前"), [], DepartureSettings()), .none(.unknownTime))
        // 外の用事のあと家の用事をはさんだら、次は家から
        let list = [occ("用事", at(9), at(10), place: "河原町"), occ("昼", at(11), at(12), place: "自宅"), occ("映画", at(14), at(16), place: "梅田")]
        XCTAssertEqual(table(list), ["用事 8:30 自宅", "映画 13:30 自宅"])
    }

    // MARK: 繰り返し・余裕・帰り・段取り・タスク

    func testRecurringOccurrenceIsNotItsOwnPrevious() {
        var e = occ("勤務", at(10), at(14), spec: "shift", place: "無印", employer: "muji").event
        e.recurrence = RecurrenceRule(freq: .daily)
        let list = expandAll([e], from: day - DAY, to: day + 2 * DAY, time: time)
        XCTAssertFalse(list.isEmpty)
        for o in list { XCTAssertEqual(decide(o, list).leave?.from, "自宅") }
        // 動かした回（ID は元の開始のまま）を、開始の時刻から作った回と同じものとみなす
        let moved = EventOccurrence(id: "勤務@1", masterId: "勤務", originalStart: 1, event: e, start: at(10), end: at(14), title: "勤務")
        let asked = Departure.occurrence(of: e, start: at(10))
        XCTAssertNotNil(decide(asked, [moved]).leave)
    }

    func testBufferAndReturnTrip() throws {
        let shift = occ("勤務", at(17), at(22), spec: "shift", employer: "muji")
        let l = try XCTUnwrap(decide(shift, [shift]).leave)
        XCTAssertEqual(l.at, at(16, 35)); XCTAssertEqual(l.arriveAt, at(16, 50)); XCTAssertEqual(l.buffer, 10)
        let back = Departure.returnTrip(after: shift, among: [shift], settings: base, time: time)
        XCTAssertEqual(back?.arriveAt, at(22, 15))
        // このあとも外の予定があれば、まだ帰らない
        let first = klass("4限", at(15), at(16, 30))
        XCTAssertNil(Departure.returnTrip(after: first, among: [first, shift], settings: base, time: time))
        XCTAssertNil(Departure.returnTrip(after: occ("勉強", at(9), at(10)), among: [], settings: base, time: time))
    }

    func testLegsFollowTheActualDeparture() throws {
        let legs = TravelPlan.chain([TravelLeg(id: "a", mode: .walk, from: "自宅", to: "駅", departMin: 0, arriveMin: 10),
                                     TravelLeg(id: "b", mode: .train, from: "駅", to: "本社", departMin: 0, arriveMin: 30)], endAt: -5)
        var o = occ("面接", at(13), at(14), place: "本社")
        o.event.extra = TravelPlan.write(legs, into: o.event.extra)
        let l = try XCTUnwrap(decide(o, [o]).leave)
        XCTAssertEqual(l.at, at(12, 15)); XCTAssertEqual(l.source, .plan); XCTAssertEqual(l.buffer, 5)
        XCTAssertEqual(Departure.legs(for: o, leave: l), legs)
        // 前の予定が延びたら、区間も遅れてずれる。移動時間を短く直したら、入りきらない段取りは使わない
        var late = l; late.at = at(12, 30); late.late = 15
        XCTAssertEqual(Departure.legs(for: o, leave: late).first?.departMin, -30)
        var short = l; short.at = at(12, 40)
        XCTAssertEqual(Departure.legs(for: o, leave: short), [])
    }

    func testTaskFollowsTheSameRule() {
        let saved = Departure.settings
        defer { Departure.settings = saved; Departure.setDayProvider(time: .current, nil) }
        let first = klass("1限", at(9), at(10, 30))
        Departure.setDayProvider(time: time) { _ in [first] }
        Departure.settings = base
        var t = MTTask.make(title: "本を返す", now: now, id: "t")
        t.plannedStart = at(11); t.plannedEnd = at(11, 30)
        t.extra = .object(["travelMinutes": .number(30)])
        XCTAssertNil(Departure.leave(for: t), "場所の無いタスクは出発しない")
        t.extra = .object(["place": .object(["name": .string("大学図書館")])])
        XCTAssertNil(Departure.leave(for: t), "授業のあと学校の中")
        t.extra = .object(["place": .object(["name": .string("市役所")])])
        XCTAssertEqual(Departure.leave(for: t)?.from, "京都産業大学")
        XCTAssertTrue(Departure.continuesClass(klass("2限", at(10, 45), at(12, 15))))
    }

    func testMorningAndPlanUseTheSameAnswer() {
        let saved = Departure.settings
        defer { Departure.settings = saved; Departure.setDayProvider(time: .current, nil) }
        let list = [occ("歯医者", at(10), at(11), place: "駅前歯科"), occ("昼食", at(11, 20), at(12, 30), place: "河原町", travel: 45)]
        Departure.setDayProvider(time: time) { _ in list }
        Departure.settings = base
        XCTAssertEqual(MorningAuto.candidates(day: day, events: list, tasks: [], time: time).map(\.travelMinutes), [30, 20])
        XCTAssertEqual(list[1].departureLead, 20); XCTAssertEqual(list[1].departureMinutes, 45)
        // 予定の時間と移動の時間は重ならない
        let buffer = busyItems(events: list, tasks: []).first { $0.id == "buffer:昼食" }
        XCTAssertEqual(buffer?.start, at(11)); XCTAssertEqual(buffer?.end, at(11, 20))
        let issues = detectIssues(events: list, tasks: [], subtasks: [], now: at(7), from: day, to: day + DAY, time: time)
        XCTAssertEqual(issues.first { $0.kind == .travel }?.eventIds, ["歯医者", "昼食"])
    }
}
