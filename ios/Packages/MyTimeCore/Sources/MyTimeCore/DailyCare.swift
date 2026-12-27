import Foundation

// 食事・お風呂の専用カードの計算（献立・作り始める時刻・足りない材料・最近の献立）

/// 前に作った献立（同じ名前は1つにまとめる）
public struct MealChoice: Identifiable, Equatable, Sendable {
    public var id: String { menu }
    public var menu: String
    public var style: String?
    public var cookMinutes: Int?
    public var ingredients: [String]
    /// 最後に食べた（食べる予定の）時刻
    public var lastAt: EpochMs
    /// 前の日・同じ日・次の日の献立と同じ
    public var isNear: Bool
}

public enum MealPlan {
    static func details(_ t: MTTask) -> JSONValue? { t.extra?["spec"]?["details"] }

    public static func menu(_ details: [String: JSONValue]) -> String? {
        let s = (details["menu"]?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return s.isEmpty ? nil : s
    }

    /// 作り始める時刻（食べる時刻 − 作る時間）。どちらかが無ければ nil
    public static func cookStart(eatAt: EpochMs?, details: [String: JSONValue]) -> EpochMs? {
        guard let eatAt, let m = details["cookMinutes"]?.intValue, (1...1_440).contains(m) else { return nil }
        return eatAt - m * MINUTE
    }

    /// チェックの付いていない材料（買う物）。同じ名前は1つにまとめる
    public static func missing(_ details: [String: JSONValue]) -> [String] {
        names(details["ingredients"], where: { $0["done"]?.boolValue != true })
    }

    static func names(_ list: JSONValue?, where keep: (JSONValue) -> Bool = { _ in true }) -> [String] {
        var seen = Set<String>()
        return (list?.arrayValue ?? []).filter(keep).compactMap { item in
            let name = (item["name"]?.stringValue ?? item.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return !name.isEmpty && seen.insert(name).inserted ? name : nil
        }
    }

    static func eatAt(_ t: MTTask) -> EpochMs? { t.plannedStart ?? t.onDay ?? t.actualStart }

    /// 献立の候補。前後の日と重ならない物を先に、同じ食事（朝・昼・晩）→ しばらく食べていない順に並べる
    public static func choices(for task: MTTask, in tasks: [MTTask], now: EpochMs, limit: Int = 8, time: DomainTime = .current) -> [MealChoice] {
        let at = eatAt(task) ?? now
        let day = time.startOfDay(at)
        let near = time.addDays(day, -1)..<time.addDays(day, 2)
        let oldest = time.addDays(day, -90)
        var found: [String: (choice: MealChoice, same: Bool)] = [:]
        for t in tasks where t.id != task.id && !t.isCancelled && t.specType?.isMeal == true {
            guard let when = eatAt(t), when >= oldest, let d = details(t)?.objectValue, let name = menu(d) else { continue }
            let same = t.specType == task.specType
            var c = MealChoice(menu: name, style: d["style"]?.stringValue, cookMinutes: d["cookMinutes"]?.intValue.map(Int.init),
                               ingredients: names(d["ingredients"]), lastAt: when, isNear: near.contains(when))
            if let old = found[name] {
                // 新しいほうの中身を使い、近い日・同じ食事の印は合わせる
                let isNear = c.isNear || old.choice.isNear
                if old.choice.lastAt > c.lastAt { c = old.choice }
                c.isNear = isNear
                found[name] = (c, same || old.same)
            } else {
                found[name] = (c, same)
            }
        }
        let current = details(task)?.objectValue.flatMap(menu)
        return found.values.filter { $0.choice.menu != current }.sorted { a, b in
            if a.choice.isNear != b.choice.isNear { return !a.choice.isNear }
            if a.same != b.same { return a.same }
            return (a.choice.lastAt, a.choice.menu) < (b.choice.lastAt, b.choice.menu)
        }.prefix(max(0, limit)).map(\.choice)
    }

    /// 選んだ献立を入れた項目（材料は、まだ持っていない状態で入れる。同じ名前のチェックは残す）
    public static func applying(_ choice: MealChoice, to details: [String: JSONValue]) -> [String: JSONValue] {
        var d = details
        d["menu"] = .string(choice.menu)
        if let style = choice.style { d["style"] = .string(style) }
        if let m = choice.cookMinutes { d["cookMinutes"] = .number(Double(m)) }
        if !choice.ingredients.isEmpty {
            let have = Set(names(details["ingredients"], where: { $0["done"]?.boolValue == true }))
            d["ingredients"] = .array(choice.ingredients.map { checkItem($0, done: have.contains($0)) })
        }
        return d
    }

    public static func checkItem(_ name: String, done: Bool = false) -> JSONValue {
        .object(["id": .string(name), "name": .string(name), "done": .bool(done)])
    }
}

public enum BathPlan {
    /// お風呂に入り始める目安：寝る時刻の1時間半前に上がれるように
    public static func start(bedAt: EpochMs, minutes: Int) -> EpochMs { bedAt - EpochMs(90 + max(5, minutes)) * MINUTE }
}

/// 足りない材料から作った買い物（取り消しに使う）
public struct MealShopping: Sendable, Equatable {
    public var taskID: String
    /// 今回入れた物
    public var added: [String]
    /// すでにあった買い物に足したときの、足す前の中身
    var before: JSONValue?
    var after: JSONValue
}

public extension Repository {
    /// この食事から作った、まだ終わっていない買い物
    func mealShopping(for mealID: String) -> MTTask? {
        tasks().first { $0.extra?["fromMeal"]?.stringValue == mealID && !$0.isDone && !$0.isCancelled && !$0.isArchived }
    }

    /// 足りない材料を買い物のタスクにする。前に作った買い物が残っていれば、無い物だけを足す
    func createMealShopping(_ mealID: String, time: DomainTime = .current) throws -> MealShopping {
        guard let meal = task(mealID), let details = MealPlan.details(meal)?.objectValue else { throw RepositoryError("食事が見つかりません") }
        let missing = MealPlan.missing(details)
        guard !missing.isEmpty else { throw RepositoryError("足りない材料はありません") }
        if var t = mealShopping(for: mealID) {
            let before = t.json
            var spec = t.extra?["spec"]?.objectValue ?? ["type": SpecTypeId.shopping.rawValue.json]
            var d = spec["details"]?.objectValue ?? [:]
            let have = Set(MealPlan.names(d["items"]))
            let add = missing.filter { !have.contains($0) }
            guard !add.isEmpty else { throw RepositoryError("足りない材料は、もう買い物に入っています") }
            d["items"] = .array((d["items"]?.arrayValue ?? []) + add.map { MealPlan.checkItem($0) })
            spec["details"] = .object(d)
            t.extra = (t.extra ?? .object([:])).merging(.object(["spec": .object(spec)]))
            try saveTask(t, isNew: false)
            return MealShopping(taskID: t.id, added: add, before: before, after: store.get(.task, id: t.id) ?? .null)
        }
        var t = MTTask.make(title: "買い物", now: clock(), id: newId(), timeZone: meal.timeZone)
        if let menu = MealPlan.menu(details), menu.count <= 100 { t.title = "\(menu)の買い物" }
        t.calendarId = meal.calendarId
        t.icon = SPEC_BY_ID[.shopping]?.symbol ?? t.icon
        var extra: [String: JSONValue] = [
            "spec": .object(["type": SpecTypeId.shopping.rawValue.json, "details": .object(["items": .array(missing.map { MealPlan.checkItem($0) })])]),
            "fromMeal": mealID.json,
        ]
        // 食べる日のうちに買えるように、日付だけ合わせる（過ぎた日には入れない）
        if let at = MealPlan.eatAt(meal) { extra["onDay"] = max(time.startOfDay(at), time.startOfDay(clock())).json }
        t.extra = .object(extra)
        try saveTask(t, isNew: true)
        return MealShopping(taskID: t.id, added: missing, before: nil, after: store.get(.task, id: t.id) ?? .null)
    }

    func undoMealShopping(_ x: MealShopping) throws {
        guard store.get(.task, id: x.taskID) == x.after else { throw RepositoryError("このあとに変更があるため、元に戻せません") }
        if let before = x.before { try saveTask(MTTask(json: before), isNew: false) } else { try deleteTask(x.taskID) }
    }
}
