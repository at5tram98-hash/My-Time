import SwiftUI
import MyTimeCore

/// 「出発した」「まだ出ていない」「着いた」の印。この端末だけに覚え、2日たったら忘れる
@MainActor
@Observable
final class TripMarks {
    static let shared = TripMarks()
    private struct Saved: Codable { var mark: TripMark; var at: EpochMs }
    private static let key = "trip.marks"
    private var saved: [String: Saved] = [:]
    /// 変わった回数（ホームの覚えた計算を作り直すのに使う）
    private(set) var revision = 0

    private init() {
        if let d = UserDefaults.standard.data(forKey: Self.key), let v = try? JSONDecoder().decode([String: Saved].self, from: d) { saved = v }
    }
    var all: [String: TripMark] { saved.mapValues(\.mark) }

    func set(_ key: String, now: EpochMs, _ change: (inout TripMark) -> Void) {
        var m = saved[key]?.mark ?? TripMark()
        change(&m)
        saved = saved.filter { $0.value.at > now - 2 * DAY }
        saved[key] = Saved(mark: m, at: now)
        revision &+= 1
        UserDefaults.standard.set(try? JSONEncoder().encode(saved), forKey: Self.key)
    }
}

extension AppModel {
    /// いまの移動。朝の段取りの最中は、「出発した」を押すまで家にいると見なす
    func transit(among events: [EventOccurrence], now: EpochMs) -> DashboardBrief.Transit? {
        var marks = TripMarks.shared.all
        if let r = morning.active, r.finishedAt == nil {
            for o in events where marks[o.id]?.left == nil { marks[o.id, default: TripMark()].held = true }
        }
        return DashboardBrief.transit(among: events, marks: marks, home: Departure.settings.home, now: now)
    }
    func tripLeft(_ key: String) { let n = now; TripMarks.shared.set(key, now: n) { $0 = TripMark(left: n) } }
    func tripHeld(_ key: String) { TripMarks.shared.set(key, now: now) { $0 = TripMark(held: true) } }
    func tripArrived(_ key: String) { let n = now; TripMarks.shared.set(key, now: n) { $0.arrived = n } }
}
