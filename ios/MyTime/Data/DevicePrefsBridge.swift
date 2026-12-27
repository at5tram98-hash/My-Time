import Foundation
import MyTimeCore

/// AI連携と、この端末だけの設定（UserDefaults）の橋渡し。
/// 読み書きできるのは、コアの許可リスト（AISetting.deviceRules）とお気に入りの場所だけ。
/// 連携そのものの設定・制限するアプリの選択・アプリの内部の状態は、ここを通らない。
@MainActor
enum DevicePrefsBridge {
    /// 「全期間の記録を共有」（住所・成績なども渡す。既定はオフ）
    static let shareKey = "shareExtendedRecords"
    static var sharesEverything: Bool { UserDefaults.standard.bool(forKey: shareKey) }

    // MARK: 読む

    static func values() -> [String: JSONValue] {
        let store = UserDefaults.standard
        var out: [String: JSONValue] = [:]
        for (key, setting) in AISetting.deviceRules {
            guard let raw = store.object(forKey: key) else { continue }
            if setting.rule.isBool { out[key] = (raw as? Bool).map { .bool($0) } }
            else if let text = raw as? String { out[key] = .string(text) }
            else if let map = raw as? [String: Int] { out[key] = .object(map.mapValues { .number(Double($0)) }) }
            else if let map = raw as? [String: String] { out[key] = .object(map.mapValues { .string($0) }) }
            else if let number = raw as? NSNumber { out[key] = .number(number.doubleValue) }
        }
        if let text = store.string(forKey: FavoritePlaces.key), let list = try? JSONValue.parse(text), list.arrayValue != nil {
            out[AIContext.placesKey] = list
        }
        return out
    }

    static func context(_ model: AppModel) -> AIContext {
        let focus = FocusMode.shared
        var status: [String: JSONValue] = [
            "canRestrict": .bool(focus.canShield), "state": .string(focus.statusText),
            "selectedApps": .number(Double(focus.selectedCount)), "running": .bool(focus.session != nil),
        ]
        if let session = FocusShared.session {
            status["runningTitle"] = .string(session.title)
            status["runningSince"] = .number(session.startedAt)
        }
        return AIContext(device: values(), nightTemplate: try? JSONValue.from(NightRoutine.template()),
                         running: running(), status: status, personal: sharesEverything)
    }

    /// いま続いている制限の対象
    private static func running() -> AIContext.Running {
        guard let session = FocusShared.session else { return .init() }
        let ref = session.id.split(separator: ":", maxSplits: 1).last.map(String.init) ?? ""
        if session.id.hasPrefix("morning:") { return .init(morning: true) }
        if session.id.hasPrefix("night:") { return .init(night: true) }
        if session.id.hasPrefix("event:") { return .init(events: [ref.split(separator: "#").first.map(String.init) ?? ref]) }
        return .init(tasks: [ref.split(separator: "@").dropLast().joined(separator: "@")])
    }

    // MARK: 書く

    /// コアが確かめた値を端末へ書き、起床・通知・予定の配置まで合わせる
    static func write(_ values: [String: JSONValue], model: AppModel) {
        guard !values.isEmpty else { return }
        let store = UserDefaults.standard
        for (key, value) in values {
            guard key == AIContext.placesKey || AISetting.deviceRules[key] != nil else { continue }
            switch value {
            case .null: store.removeObject(forKey: key)
            case .bool(let on):
                // 朝の制限をオンにした時は、もう始まっている今日の分からいきなり制限しない
                if key == FocusMode.morningKey, on, !Prefs.bool(key, true) { FocusMode.shared.activateFromNow(model: model) }
                store.set(on, forKey: key)
            case .number(let n):
                if let whole = value.intValue { store.set(Int(whole), forKey: key) } else { store.set(n, forKey: key) }
            case .string(let text): store.set(text, forKey: key)
            case .object(let map):
                let texts = map.compactMapValues(\.stringValue)
                if !texts.isEmpty { store.set(texts, forKey: key) } else { store.set(map.compactMapValues { $0.intValue.map { Int($0) } }, forKey: key) }
            case .array: store.set(value.canonical, forKey: key)
            }
        }
        model.refreshWakeOptions()
        model.reload()
    }

    // MARK: 反映のあと・取り消し

    /// 反映できたあとに呼ぶ：端末の設定を書き、アラームを合わせる
    static func finish(_ undo: ChatGPTTransfer.Undo, changes: [ChatGPTTransfer.Change], model: AppModel) {
        if changes.contains(where: { $0.id == "night.lockPhone" && $0.after?["value"]?.boolValue == true && $0.before?["value"]?.boolValue != true }) {
            FocusMode.shared.activateFromNow(model: model)
        }
        write(undo.deviceAfter, model: model)
        if changes.contains(where: { [.morning, .night, .setting, .deviceControl].contains($0.kind) }) {
            Task { await AlarmService.sync(model: model) }
        }
    }

    /// 連携で変えたものを元に戻す（端末の設定も一緒に。実行中の制限は弱めない）
    static func undo(_ undo: ChatGPTTransfer.Undo, model: AppModel) {
        let now = context(model)
        guard model.perform(nil, { try ChatGPTTransfer.undo(undo, in: model.repo, context: now) }) else { return }
        write(undo.deviceBefore, model: model)
        Task { await AlarmService.sync(model: model) }
    }
}
