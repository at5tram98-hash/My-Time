import Foundation

// MARK: - 日付ごとの朝の工程
//
// 「この日はこの工程だけ」を日付ごとに残す。保存は設定の `iosMorningDaySteps`（{"yyyy-MM-dd": [工程のID]}）。
// 工程そのもの（`iosMorning`）には混ぜないので、古い版で開いても消えず、いつもの工程も変わらない。

public struct MorningDaySteps: Equatable, Sendable {
    public static let key = "iosMorningDaySteps"
    /// 過ぎた日を残しておく日数（それより前は、次に保存するときに片づける）
    public static let keepDays = 14
    public private(set) var days: [String: [String]]

    public init(_ json: JSONValue?) {
        days = (json?.objectValue ?? [:]).compactMapValues { v in
            v.arrayValue.map { $0.compactMap(\.stringValue) }.flatMap { $0.isEmpty ? nil : $0 }
        }
    }

    public var json: JSONValue { .object(days.mapValues { .array($0.map(\.json)) }) }

    /// "yyyy-MM-dd"（端末の暦の設定に左右されない）
    public static func dayKey(_ day: EpochMs, time: DomainTime = .current) -> String {
        let c = time.calendar.dateComponents([.year, .month, .day], from: time.date(day))
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    public func ids(on day: EpochMs, time: DomainTime = .current) -> Set<String>? {
        days[Self.dayKey(day, time: time)].map(Set.init)
    }

    /// nil で「いつもの工程」に戻す
    public mutating func set(_ ids: [String]?, on day: EpochMs, now: EpochMs, time: DomainTime = .current) {
        let key = Self.dayKey(day, time: time)
        days[key] = ids.flatMap { $0.isEmpty ? nil : $0 }
        let oldest = Self.dayKey(time.addDays(time.startOfDay(now), -Self.keepDays), time: time)
        days = days.filter { $0.key >= oldest }
    }
}

public extension MorningRoutine {
    /// その日に使う工程。消した・オフにした工程は除き、1つも残らなければいつもの工程に戻す
    func steps(on day: EpochMs, choices: MorningDaySteps, time: DomainTime = .current) -> [MorningStep] {
        guard let ids = choices.ids(on: day, time: time) else { return enabledSteps }
        let chosen = enabledSteps.filter { ids.contains($0.id) }
        return chosen.isEmpty ? enabledSteps : chosen
    }
}

public extension Repository {
    func morningDaySteps() -> MorningDaySteps { MorningDaySteps(settings().raw[MorningDaySteps.key]) }

    /// その日の工程を決める。いつもの工程と同じ・nil なら指定を消す
    func setMorningSteps(_ ids: Set<String>?, on day: EpochMs, time: DomainTime = .current) throws {
        try store.transaction {
            let enabled: [String] = morningRoutine().enabledSteps.map(\.id)
            var choices = morningDaySteps()
            var value: [String]?
            if let ids, ids != Set(enabled) {
                let ordered = enabled.filter(ids.contains)
                guard !ordered.isEmpty else { throw RepositoryError("この日に行う工程を1つ以上選んでください") }
                value = ordered
            }
            choices.set(value, on: day, now: clock(), time: time)
            var settings = settings()
            settings.raw = settings.raw.merging(.object([MorningDaySteps.key: choices.json]))
            store.putSettings(settings.json)
        }
    }
}

// MARK: - 起きたかの確認

/// 本番の起床アラームのあと、まだ「起きた」と確かめていなければ、もう一度鳴らす分。
/// 「止める」を押して寝てしまう場合に備える。起きたと確かめた・朝の準備を始めたら、呼ぶ側が wakes を空にする。
public enum WakeCheck {
    public static let afterMinutes = [5, 10]
    public static let prefix = "check"

    /// 1日に何本も鳴る日は、いちばん遅い本番の分だけを確かめる
    public static func alarms(wakes: [WakeAlarm], now: EpochMs) -> [WakeAlarm] {
        let mains = Dictionary(grouping: wakes.filter { !$0.first && !$0.key.hasPrefix(prefix) }, by: \.day)
            .values.compactMap { $0.max { ($0.at, $0.key) < ($1.at, $1.key) } }
        return mains.flatMap { w in
            afterMinutes.map { m in
                var a = WakeAlarm(key: "\(prefix)\(m)-\(w.key)", at: w.at + EpochMs(m) * MINUTE, label: "起きましたか？",
                                  day: w.day, first: false, anchorID: "\(prefix)\(m)-\(w.anchorID)")
                a.adjusted = w.adjusted
                return a
            }
        }
        .filter { $0.at > now }
        .sorted { ($0.at, $0.key) < ($1.at, $1.key) }
    }
}
