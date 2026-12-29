import XCTest
@testable import MyTimeCore

/// 詳細スケジュールの経路：読み書き・時刻・見せ方・AI から届いた形の整え
final class SubRouteTests: XCTestCase {
    let route = SubRoute(legs: [
        RouteLeg(id: "a", mode: .walk, from: "大学", to: "上賀茂神社前", minutes: 5),
        RouteLeg(id: "b", mode: .bus, from: "上賀茂神社前", to: "北大路", line: "市バス46系統", headsign: "祇園", wait: 3, minutes: 15),
        RouteLeg(id: "c", mode: .subway, from: "北大路", to: "四条", line: "地下鉄烏丸線", wait: 4, minutes: 10),
    ], fare: 490)

    func testRoundTripAndOldItemsStayTheSame() {
        let item = SubItem(id: "x", lane: .event, title: "", startMin: 10, endMin: 15).routed(route)
        XCTAssertEqual(SubItem(json: item.json), item)
        XCTAssertEqual(item.title, "四条へ")
        XCTAssertEqual(item.endMin, 47)
        let old = SubItem(id: "o", lane: .task, title: "受付", startMin: 0, endMin: 15)
        XCTAssertNil(old.json["route"], "経路の無い項目は、いままでと同じ形で残す")
        XCTAssertNil(SubItem(json: old.json)?.route)
    }

    func testTimesAndGuide() {
        XCTAssertEqual(route.minutes, 37)
        XCTAssertEqual(route.transfers, 1)
        XCTAssertEqual(route.times(start: 100).map(\.depart), [100, 108, 127])
        XCTAssertEqual(route.times(start: 100).map(\.arrive), [105, 123, 137])
        XCTAssertEqual(route.position(minute: -1), .before)
        XCTAssertEqual(route.position(minute: 0), .moving(0))
        XCTAssertEqual(route.position(minute: 6), .waiting(1))
        XCTAssertEqual(route.position(minute: 8), .moving(1))
        XCTAssertEqual(route.position(minute: 37), .arrived)
        XCTAssertEqual(route.guide(minute: 2)?.text, "上賀茂神社前で46に乗る")
        XCTAssertEqual(route.guide(minute: 10)?.text, "46・北大路へ")
        XCTAssertEqual(route.guide(minute: 19)?.text, "46・北大路へ")
        XCTAssertEqual(route.guide(minute: 20)?.text, "北大路で降りる")
        XCTAssertEqual(route.guide(minute: 24)?.text, "北大路で烏丸線に乗る")
        XCTAssertNil(route.guide(minute: 40))
    }

    func testBadges() {
        func badge(_ mode: RouteLeg.Mode, _ line: String?) -> String { RouteLeg(id: "", mode: mode, line: line, minutes: 1).badge }
        XCTAssertEqual(badge(.bus, "市バス46系統"), "46")
        XCTAssertEqual(badge(.bus, "市バス 46号系統"), "46")
        XCTAssertEqual(badge(.bus, "市バス特37号系統"), "特37")
        XCTAssertEqual(badge(.bus, "市バス46"), "46")
        XCTAssertEqual(badge(.bus, "京都バス"), "京都バス")
        XCTAssertEqual(badge(.bus, nil), "バス")
        XCTAssertEqual(badge(.subway, "京都市営地下鉄烏丸線"), "烏丸線")
        XCTAssertEqual(badge(.train, "阪急京都線"), "阪急京都線")
        XCTAssertEqual(route.legs[1].operatorName, "市バス")
        XCTAssertNil(route.legs[2].operatorName)
    }

    func testSubwayStationsBothWays() {
        XCTAssertEqual(route.legs[2].between, ["鞍馬口", "今出川", "丸太町", "烏丸御池"])
        XCTAssertEqual(route.tidied().legs[2].stops, 5)
        XCTAssertEqual(RouteLeg(id: "", mode: .subway, from: "四条駅", to: "今出川駅", line: "烏丸線", minutes: 6).between, ["烏丸御池", "丸太町"])
        XCTAssertEqual(RouteLeg(id: "", mode: .subway, from: "北山", to: "知らない駅", line: "烏丸線", minutes: 6).between, [])
        XCTAssertEqual(RouteLeg(id: "", mode: .train, from: "京都", to: "山科", line: "JR東西線", minutes: 6).between, [])
    }

    func testTidyFillsConnectionsAndMergesWalks() {
        let r = SubRoute(legs: [
            RouteLeg(id: "x", mode: .walk, from: "家", minutes: 3), RouteLeg(id: "x", mode: .walk, to: " 北山 ", minutes: 2),
            RouteLeg(id: "x", mode: .subway, line: "烏丸線", headsign: "竹田行き", minutes: 9), RouteLeg(id: "x", mode: .walk, from: "四条", to: "店", line: "いらない", minutes: 4),
        ]).tidied()
        XCTAssertEqual(r.legs.map(\.from), ["家", "北山", "四条"])
        XCTAssertEqual(r.legs.map(\.to), ["北山", "四条", "店"])
        XCTAssertEqual(r.legs[0].minutes, 5)
        XCTAssertEqual(r.legs[1].headsign, "竹田")
        XCTAssertNil(r.legs[2].line)
        XCTAssertEqual(Set(r.legs.map(\.id)).count, 3)
        XCTAssertEqual(r.minutes, 18, "つなげても合計は変わらない")
    }

    func testRouteDoesNotRunPastTheEvent() {
        let item = SubItem(id: "x", lane: .event, title: "帰る", startMin: 40, endMin: 45).routed(route, total: 60)
        XCTAssertEqual(item.endMin, 60)
        XCTAssertEqual(item.overflow(total: 60), 17)
        XCTAssertEqual(SubItem(id: "x", lane: .event, title: "帰る", startMin: 99, endMin: 100).routed(route, total: 60).startMin, 59)
    }

    /// AI が雑に書いても（日本語の乗り物・印なし・終わりなし）、手で入れたときと同じ形になる
    func testLooseInputFromAIIsTidied() throws {
        let raw: JSONValue = .array([.object(["title": .string(""), "startMin": .number(15), "route": .array([
            .object(["mode": .string("徒歩"), "from": .string("大学"), "minutes": .number(5)]),
            .object(["mode": .string("市バス"), "line": .string("市バス46系統"), "from": .string("上賀茂神社前"), "minutes": .number(15)]),
            .object(["line": .string("地下鉄烏丸線"), "from": .string("北大路駅"), "to": .string("四条駅"), "headsign": .string("竹田行き"), "minutes": .number(10)]),
        ])])])
        let item = try XCTUnwrap(SubSchedule.tidied(raw).arrayValue?.first.flatMap(SubItem.init(json:)))
        XCTAssertFalse(item.id.isEmpty)
        XCTAssertEqual(item.title, "四条駅へ")
        XCTAssertEqual(item.endMin, 45)
        XCTAssertEqual(item.route?.legs.map(\.mode), [.walk, .bus, .subway])
        XCTAssertEqual(item.route?.legs.map(\.to), ["上賀茂神社前", "北大路駅", "四条駅"])
        XCTAssertEqual(item.route?.legs.last?.stops, 5)
        XCTAssertFalse(SubSchedule.brokenRoute(raw))
        XCTAssertTrue(SubSchedule.brokenRoute(.array([.object(["route": .array([.object(["mode": .string("bus")])])])])), "分の無い区間は断る")
        XCTAssertTrue(SubSchedule.brokenRoute(.array([.object(["route": .object(["legs": .array([])])])])))
    }

    func testTidyIsStableAndReverseKeepsTotal() {
        let raw: JSONValue = .array([.object(["title": .string("a"), "startMin": .number(0), "endMin": .number(5)]), .object(["id": .string("item1"), "title": .string("b"), "startMin": .number(5), "endMin": .number(9)])])
        let once = SubSchedule.tidied(raw)
        XCTAssertEqual(once, SubSchedule.tidied(raw))
        XCTAssertEqual(once, SubSchedule.tidied(once))
        XCTAssertEqual(once.arrayValue?.compactMap { $0["id"]?.stringValue }, ["item2", "item1"])
        let back = route.reversed()
        XCTAssertEqual(back.from, "四条"); XCTAssertEqual(back.to, "大学"); XCTAssertEqual(back.minutes, route.minutes)
        XCTAssertNil(back.legs[1].headsign)
    }

    /// 桁の大きすぎる分が届いても、読まずに断る（時刻の計算で落ちないように）
    func testHugeMinutesAreRejected() {
        let huge = JSONValue.number(9_000_000_000_000_000)
        XCTAssertNil(SubItem(json: .object(["id": .string("a"), "title": .string("x"), "startMin": .number(0), "endMin": huge])))
        XCTAssertNil(TravelLeg(json: .object(["id": .string("a"), "departMin": .number(0), "arriveMin": huge])))
        XCTAssertNil(RouteLeg(json: .object(["mode": .string("bus"), "minutes": huge])))
        XCTAssertNil(RouteLeg(json: .object(["mode": .string("bus"), "departMin": .number(-9e18), "arriveMin": .number(9e18)])))
    }

    func testTravelPlanUsesTheSameShape() {
        let r = SubRoute(travel: [TravelLeg(id: "1", mode: .walk, from: "家", to: "北山", departMin: -40, arriveMin: -35),
                                  TravelLeg(id: "2", mode: .subway, from: "北山", to: "四条", line: "烏丸線", departMin: -30, arriveMin: -18)])
        XCTAssertEqual(r.legs.map(\.wait), [0, 5])
        XCTAssertEqual(r.times(start: -40).map(\.arrive), [-35, -18])
    }
}
