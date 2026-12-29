import SwiftUI
import MyTimeCore

/// 移動の出発地・行き先を地図の場所に結び、マップで調べた時間を覚える。
/// いつ出発するかはここでは決めない（決まりは Core の Departure だけ）
extension AppModel {
    /// 予定の場所。住所が無い場所は、学校・勤務先・同じ名前のほかの予定から住所を補う
    func travelPlace(of e: MTEvent) -> PlaceValue? {
        if let p = AppleMaps.place(of: e) {
            if p.isLocated { return p }
            return travelPlace(named: p.name) ?? e.employerId.flatMap { id in employer(id) }.flatMap { $0.pay.workplacePlace(name: $0.name) } ?? p
        }
        return employer(e.employerId).flatMap { $0.pay.workplacePlace(name: $0.name) }
    }

    /// 名前から、住所の分かる場所を探す
    func travelPlace(named name: String) -> PlaceValue? {
        if name == Departure.settings.home { return AppleMaps.home }
        if let s = AppleMaps.school, s.name == name || name == Departure.settings.classPlace || name == "学校" { return s }
        if let e = employers.first(where: { $0.name == name }), let p = e.pay.workplacePlace(name: name) { return p }
        return events.lazy.compactMap { PlaceValue($0.extra?["place"]) }.first { $0.name == name && $0.isLocated }
    }

    /// この出発の出発地（前の予定から向かうときは、その予定の場所）
    func travelOrigin(_ leave: DepartureLeave) -> PlaceValue? {
        if let id = leave.previousId {
            let master = parseOccurrenceId(id)?.masterId ?? id
            if let e = events.first(where: { $0.id == master }), let p = travelPlace(of: e) { return p }
        }
        // 自宅の住所が無いときは nil（「自宅」という名前で地図を探さない）
        if leave.from == Departure.settings.home { return AppleMaps.home }
        return travelPlace(named: leave.from) ?? (leave.from.isEmpty ? nil : PlaceValue(name: leave.from))
    }

    /// 移動時間を決める。家から向かうときは予定に、ほかの場所から向かうときは「その道の時間」として覚える
    /// （家からの時間を、学校から向かう日の時間で書き換えない）
    func setTravelMinutes(_ minutes: Int, for o: EventOccurrence, leave: DepartureLeave?) {
        guard let before = events.first(where: { $0.id == o.masterId }), minutes > 0 else { return }
        var x = before.extra?.objectValue ?? [:]
        let chained = leave?.chained == true && leave?.source != .plan
        let from = leave?.routeFrom ?? "", to = leave?.routeTo ?? ""
        let old = chained ? Prefs.routes(Prefs.travelRoutes)[DepartureSettings.routeKey(from: from, to: to)] : nil
        if chained {
            // 予定に入っている値は「自宅からの時間」として残す（道の時間を先に使えるようにする）
            if let own = before.travelMinutes, own > 0 {
                x["travelAuto"] = .object(["minutes": .number(Double(own)), "from": .string(Departure.settings.home)])
            }
        } else {
            x["travelMinutes"] = .number(Double(minutes))
            x["travelAuto"] = nil
        }
        // ほかの授業・シフトに引き継いだ値も、取り消したら元へ戻す
        let shared = [Prefs.classTravel, Prefs.employerTravel].map { ($0, UserDefaults.standard.object(forKey: $0)) }
        saveDeparture("移動時間を変えました", before: before, extra: x, occurrence: o, travel: true, undo: {
            if chained { Prefs.rememberRoute(from: from, to: to, minutes: old) }
            else { for (key, value) in shared { UserDefaults.standard.set(value, forKey: key) } }
        }) {
            if chained { Prefs.rememberRoute(from: from, to: to, minutes: minutes) }
            // 家からの時間は、編集画面と同じく、ほかの授業・同じ勤務先のシフトにも引き継ぐ
            if !chained, leave?.from == Departure.settings.home { Prefs.rememberTravel(minutes: minutes, isClass: Departure.isClass(o.event), employerId: o.event.employerId) }
        }
    }

    /// 出発の変更を保存する。travel：移動時間を変えたとき（「この回だけ」の移動時間が残っていると変わって見えないので外す）。
    /// 手で動かした朝の準備も、ほかの画面と同じく新しい出発に合わせて置き直す（取り消したら戻す）
    func saveDeparture(_ message: String, before: MTEvent, extra: [String: JSONValue], occurrence o: EventOccurrence, travel: Bool,
                       undo: @escaping () -> Void = {}, also: () -> Void = {}) {
        var after = before
        after.extra = .object(extra)
        if travel, let original = o.originalStart {
            after.exceptions = after.exceptions.map { x in
                guard x.kind == .override, x.originalStart == original, var raw = x.raw.objectValue,
                      var over = raw["mcpOverrides"]?.objectValue, over["travelMinutes"] != nil else { return x }
                over["travelMinutes"] = nil
                raw["mcpOverrides"] = over.isEmpty ? nil : .object(over)
                var x = x
                x.raw = .object(raw)
                return x
            }
        }
        let mornings = handPlacedMornings(on: [o.start])
        _ = perform(message, undo: {
            undo()
            try self.repo.saveEvent(before, isNew: false)
            try self.restoreMornings(mornings)
        }) {
            also()
            try repo.store.transaction {
                try repo.saveEvent(after, isNew: false)
                try repo.releaseAutoMorning(day: o.start, time: time)
            }
        }
    }

    /// 予定に場所があって移動時間が空のとき、自宅から公共交通機関で調べて（＋余裕）入れる。自宅が無ければ何もしない
    @MainActor
    func fillTravel(eventId: String) {
        guard AppleMaps.home != nil else { return }
        Task { @MainActor in
            guard let e = events.first(where: { $0.id == eventId }), e.travelMinutes == nil, !e.startsWithTravel, TravelPlan.legs(e.extra).isEmpty,
                  PlaceValue(e.extra?["place"]) != nil || !(e.placeName ?? "").isEmpty,
                  // 家・オンライン・終日・中止には入れない
                  Self.goesOut(Departure.decision(for: Departure.occurrence(of: e, start: e.start))),
                  let p = travelPlace(of: e) else { return }
            let arrive = time.date(e.start)
            // 電車・バスで行けない近さなら、歩く時間
            var found = await AppleMaps.minutes(to: p, mode: .transit, arrival: arrive)
            if found == nil { found = await AppleMaps.minutes(to: p, mode: .walking, arrival: arrive).flatMap { $0 <= 45 ? $0 : nil } }
            guard let m = found, var cur = events.first(where: { $0.id == eventId }), cur.travelMinutes == nil, !cur.startsWithTravel, TravelPlan.legs(cur.extra).isEmpty,
                  cur.placeName == e.placeName else { return }
            let total = AppleMaps.withBuffer(m)
            var o = cur.extra?.objectValue ?? [:]
            o["travelMinutes"] = .number(Double(total))
            // 「自宅から調べた値」の印。ほかの場所から向かう日は、その道の時間を先に使う
            o["travelAuto"] = .object(["minutes": .number(Double(total)), "from": .string(Departure.settings.home), "buffer": .number(Double(total - m))])
            cur.extra = .object(o)
            // あとから補う移動時間で、直前の追加・変更の取り消しを消さない
            let keep = toast
            if perform(nil, { try repo.saveEvent(cur, isNew: false) }) { toast = keep }
        }
    }

    private static func goesOut(_ d: DepartureDecision) -> Bool {
        switch d {
        case .leave, .none(.stays), .none(.covered), .none(.unknownTime): return true
        default: return false
        }
    }

    /// 前の予定の場所から向かう回（学校 → 勤務先など）の移動時間を、マップで調べて覚える。
    /// 7日分・1回に3つまで。両方の住所が分かるときだけ。取れなければ、今までの値のまま（次に起動したときにまた試す）
    @MainActor
    func learnTravelRoutes() async {
        guard !ProcessInfo.processInfo.arguments.contains("-inMemory"), UIApplication.shared.applicationState == .active else { return }
        var asked = 0, learned = false
        for o in myEvents(from: now, to: now + 7 * DAY) where asked < 3 {
            guard let leave = Departure.leave(for: o), leave.chained, leave.estimated else { continue }
            let key = DepartureSettings.routeKey(from: leave.routeFrom, to: leave.routeTo)
            guard !TravelTries.done.contains(key), Prefs.routes(Prefs.travelRoutesAuto)[key] == nil, let from = travelOrigin(leave), let to = travelPlace(of: o.event),
                  from.isLocated, to.isLocated else { continue }
            TravelTries.done.insert(key)
            asked += 1
            guard let m = await AppleMaps.minutes(from: from, to: to, mode: AppleMaps.preferredMode, arrival: time.date(o.start)) else { continue }
            Prefs.rememberRoute(from: leave.routeFrom, to: leave.routeTo, minutes: AppleMaps.withBuffer(m), measured: true)
            learned = true
        }
        if learned { reload(onlyChanges: true) }
    }
}

/// 起動してから調べた道（同じ道を何度も問い合わせない）
@MainActor private enum TravelTries { static var done = Set<String>() }

extension PlaceValue {
    /// 地図で場所が決まるか（住所か緯度経度がある）
    var isLocated: Bool { lat != nil && lng != nil || !address.isEmpty && !address.hasSuffix("このまま使う") && !address.hasSuffix("のまま使う") }
}
