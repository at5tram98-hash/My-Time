import Foundation
import MyTimeCore

/// 自動で決まった起床アラームの「この回だけ」の補正（時刻を変える・この回はオフ）。
/// 自動の計算結果とは別に保存し、基準の予定・タスクの回＋対象日＋役割（1つ目／起床）に結び付ける。
/// 再計算・再起動でも上書きしない。基準の回が無くなれば使われない（別の予定・別の日へ流用しない）
struct WakeOverride: Codable, Equatable {
    enum Mode: String, Codable { case time, off }
    var mode: Mode
    /// 手動の時刻（mode == .time）
    var at: EpochMs?
    /// 補正した時点の自動の時刻（自動の値が変わったことを画面で知らせるため）
    var autoAtWhenSet: EpochMs?
    var day: EpochMs
}

enum WakeOverrides {
    private static let key = "morning.wakeOverrides.v1"

    static func all() -> [String: WakeOverride] {
        guard let d = UserDefaults.standard.data(forKey: key),
              let v = try? JSONDecoder().decode([String: WakeOverride].self, from: d) else { return [:] }
        return v
    }

    static func get(_ stableKey: String) -> WakeOverride? { all()[stableKey] }

    /// nil で「自動に戻す」。過ぎた日の補正は消す
    static func set(_ stableKey: String, _ value: WakeOverride?, today: EpochMs) {
        var v = all().filter { $0.value.day >= today }
        v[stableKey] = value
        if let d = try? JSONEncoder().encode(v) { UserDefaults.standard.set(d, forKey: key) }
    }

    /// 自動の起床アラームに補正を重ねる。オフの回は除き、時刻を変えた回は予約用のキーも新しくする
    static func apply(_ wakes: [WakeAlarm], now: EpochMs) -> [WakeAlarm] {
        let o = all()
        return wakes.compactMap { w in
            guard let x = o[w.stableKey] else { return w }
            switch x.mode {
            case .off: return nil
            case .time:
                guard let at = x.at, at > now else { return nil }
                var n = w
                n.at = at
                n.adjusted = true
                n.key = (w.first ? "wake1m@" : "wake2m@") + "\(at)"
                return n
            }
        }
    }
}
