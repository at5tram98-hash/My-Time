import Foundation

/// 授業の小テスト。繰り返しの授業でも「この回にある」を回ごとに持つ。
/// `spec.details.quizzes = [{ day: その日の0:00, scope: "範囲" }]`。
/// これまでの `quizAt`・`quizScope`（1件だけ）も読み、書くときは次の1件をそこにも写す（Web 版と食い違わないように）。
public struct ClassQuizItem: Equatable, Sendable {
    public var day: EpochMs
    public var scope: String?
    public init(day: EpochMs, scope: String?) { self.day = day; self.scope = scope }
}

public enum ClassQuiz {
    /// その授業の小テストの一覧（日付順）
    public static func items(_ details: [String: JSONValue], time: DomainTime = .current) -> [ClassQuizItem] {
        var out: [ClassQuizItem] = details["quizzes"]?.arrayValue?.compactMap { v in
            guard let d = v["day"]?.intValue else { return nil }
            let s = v["scope"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
            return ClassQuizItem(day: time.startOfDay(d), scope: s?.isEmpty == false ? s : nil)
        } ?? []
        if let q = details["quizAt"]?.intValue, !out.contains(where: { $0.day == time.startOfDay(q) }) {
            let s = details["quizScope"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
            out.append(ClassQuizItem(day: time.startOfDay(q), scope: s?.isEmpty == false ? s : nil))
        }
        return out.sorted { $0.day < $1.day }
    }

    public static func details(_ e: MTEvent) -> [String: JSONValue] { e.extra?["spec"]?["details"]?.objectValue ?? [:] }

    /// その日の回に小テストがあるか（あれば範囲）
    public static func on(_ e: MTEvent, day: EpochMs, time: DomainTime = .current) -> ClassQuizItem? {
        let d = time.startOfDay(day)
        return items(details(e), time: time).first { $0.day == d }
    }

    /// 今日以降で一番近い小テスト
    public static func next(_ e: MTEvent, now: EpochMs, time: DomainTime = .current) -> ClassQuizItem? {
        let d0 = time.startOfDay(now)
        return items(details(e), time: time).first { $0.day >= d0 }
    }

    /// その日の小テストを付ける・外す・範囲を変える（scope が nil かつ on が false で外す）
    public static func setting(_ details: [String: JSONValue], day: EpochMs, on: Bool, scope: String?, now: EpochMs, time: DomainTime = .current) -> [String: JSONValue] {
        let d = time.startOfDay(day)
        var list = items(details, time: time).filter { $0.day != d }
        if on { list.append(ClassQuizItem(day: d, scope: scope?.isEmpty == false ? scope : nil)) }
        list.sort { $0.day < $1.day }
        // 過ぎてから60日より前のものは捨てる（増え続けないように）
        let keepFrom = time.addDays(time.startOfDay(now), -60)
        list = list.filter { $0.day >= keepFrom }
        var x = details
        x["quizzes"] = .array(list.map { .object(["day": .number(Double($0.day)), "scope": $0.scope.map { .string($0) } ?? .null]) })
        // 次の1件を、これまでの項目にも写す
        if let n = list.first(where: { $0.day >= time.startOfDay(now) }) {
            x["quizAt"] = .number(Double(n.day)); x["quizScope"] = n.scope.map { .string($0) } ?? .null
        } else {
            x["quizAt"] = nil; x["quizScope"] = nil
        }
        return x
    }
}
