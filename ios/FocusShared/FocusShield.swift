import Foundation
import DeviceActivity
import FamilyControls
import ManagedSettings

/// Device Control の土台。アプリと監視の拡張（MyTimeFocusMonitor）の両方に入る。
/// 予定の時刻になると選んだアプリをシールドし、「作業完了」を押すまで続ける。
///
/// iOS の決まり：Family Controls の権限を取り消す・アプリを消すなど、iOS 側の操作までは防げない。

/// これから集中モードにする1件（拡張はデータベースを読めないので、要る分だけ渡す）
struct FocusPlan: Codable, Equatable, Identifiable {
    /// "task:ID@開始" のように、同じ回なら同じ ID
    var id: String
    var title: String
    /// 開始（ミリ秒）
    var start: Double
    /// 予定の終わり（目安。輪の進みに使う）
    var until: Double?
}

/// いま続いている集中モード
struct FocusSession: Codable, Equatable, Identifiable {
    var id: String
    var title: String
    var startedAt: Double
    var until: Double?
    /// 予定の開始（前の集中と重なって startedAt が後ろへずれても、アラームはこちらで見分ける）
    var scheduledAt: Double?
}

enum FocusShared {
    /// アプリと拡張で共有する置き場所の名前（Info.plist に入れてある）
    static let groupID = Bundle.main.object(forInfoDictionaryKey: "MTAppGroup") as? String ?? ""
    /// 共有の置き場所が使えるか。Family Controls と App Group の権限がある署名のときだけ使える
    static let isEntitled: Bool = !groupID.isEmpty && FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: groupID) != nil
    /// 権限の無い署名では、アプリだけの置き場所に書く（画面・アラーム・記録はそのまま使える）
    static var defaults: UserDefaults { isEntitled ? UserDefaults(suiteName: groupID) ?? .standard : .standard }

    private static let sessionKey = "focus.session", plansKey = "focus.plans", doneKey = "focus.done", selectionKey = "focus.selection"
    /// 開始を過ぎても、この時間までは集中モードを始める
    static let lateLimit: Double = 12 * 3600 * 1000

    static func read<T: Decodable>(_ key: String, _ type: T.Type) -> T? {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(type, from: $0) }
    }
    static func write<T: Encodable>(_ key: String, _ value: T?) {
        if let value, let data = try? JSONEncoder().encode(value) { defaults.set(data, forKey: key) } else { defaults.removeObject(forKey: key) }
    }

    static var session: FocusSession? {
        get { read(sessionKey, FocusSession.self) }
        set { write(sessionKey, newValue) }
    }
    static var plans: [FocusPlan] {
        get { read(plansKey, [FocusPlan].self) ?? [] }
        set { write(plansKey, newValue) }
    }
    static var selection: FamilyActivitySelection {
        get { read(selectionKey, FamilyActivitySelection.self) ?? FamilyActivitySelection() }
        set { write(selectionKey, newValue) }
    }
    /// 終えた回（ID → 終えた時刻）。同じ回をもう一度始めない
    static var done: [String: Double] { defaults.dictionary(forKey: doneKey) as? [String: Double] ?? [:] }
    static func markDone(_ id: String, at: Double) {
        var all = done.filter { $0.value > at - 8 * 24 * 3600 * 1000 }
        all[id] = at
        defaults.set(all, forKey: doneKey)
    }
}

/// 選んだアプリをシールドする（ManagedSettings）。設定は iOS が覚えるので、アプリを閉じても再起動しても続く
enum FocusShield {
    private static let store = ManagedSettingsStore(named: .init("mytime.focus"))

    static func apply(_ s: FamilyActivitySelection = FocusShared.selection) {
        store.shield.applications = s.applicationTokens.isEmpty ? nil : s.applicationTokens
        store.shield.applicationCategories = s.categoryTokens.isEmpty ? nil : .specific(s.categoryTokens)
        store.shield.webDomains = s.webDomainTokens.isEmpty ? nil : s.webDomainTokens
        store.shield.webDomainCategories = s.categoryTokens.isEmpty ? nil : .specific(s.categoryTokens)
    }
    static func clear() { store.clearAllSettings() }
}

extension DeviceActivityName {
    static let focusPrefix = "focus|"
    static func focus(_ id: String) -> Self { .init(focusPrefix + id) }
    var focusID: String? { rawValue.hasPrefix(Self.focusPrefix) ? String(rawValue.dropFirst(Self.focusPrefix.count)) : nil }
}
