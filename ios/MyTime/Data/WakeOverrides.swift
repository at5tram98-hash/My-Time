import Foundation
import MyTimeCore

/// 自動で決まった起床アラームの「この回だけ」の補正（時刻を変える・この回はオフ）。
/// 自動の計算結果とは別に保存し、基準の予定・タスクの回＋対象日＋役割（1つ目／起床）に結び付ける。
/// 再計算・再起動でも上書きしない。基準の回が無くなれば使われない（別の予定・別の日へ流用しない）
typealias WakeOverride = WakeAlarmOverride

enum WakeOverrides {
    private static let key = "morning.wakeOverrides.v1"

    static func all() -> [String: WakeOverride] {
        guard let d = UserDefaults.standard.data(forKey: key),
              let v = try? JSONDecoder().decode([String: WakeOverride].self, from: d) else { return [:] }
        return v
    }

    static func get(_ stableKey: String) -> WakeOverride? { all()[stableKey] }

    /// nil で「自動に戻す」。過ぎた日の補正は消す
    static func set(_ changes: [String: WakeOverride?], today: EpochMs) {
        var values = all().filter { $0.value.day >= today }
        for (key, value) in changes {
            values[key] = value
        }
        if let data = try? JSONEncoder().encode(values) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    static func apply(_ wakes: [WakeAlarm], now: EpochMs, time: DomainTime) -> [WakeAlarm] {
        WakeOverride.apply(all(), to: wakes, now: now, time: time)
    }
}
