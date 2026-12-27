import AudioToolbox
import AVFoundation
import SwiftUI
import UserNotifications
import MyTimeCore

/// 選んだ音の保存・通知の音・操作の音をまとめる
@MainActor
enum SoundBox {
    static let toneKey = "pref.sound.tone"
    static let scenesKey = "pref.sound.scenes"
    static let effectsKey = "pref.sound.effects"

    static var choice: SoundChoice {
        let d = UserDefaults.standard
        return SoundChoice(enabled: Prefs.bool(Prefs.notifyChime, true),
                           tone: SoundTone(rawValue: d.string(forKey: toneKey) ?? "") ?? .glass,
                           scenes: d.dictionary(forKey: scenesKey) as? [String: String] ?? [:])
    }

    static func set(_ scene: SoundScene, _ value: String?) {
        var all = choice.scenes
        all[scene.rawValue] = value
        UserDefaults.standard.set(all, forKey: scenesKey)
    }

    static func notificationSound(_ scene: SoundScene?) -> UNNotificationSound? {
        switch choice.output(scene) {
        case .file(let name): return UNNotificationSound(named: UNNotificationSoundName(name))
        case .standard: return .default
        case .silent: return nil
        }
    }

    /// アラームに使う音の名前（nil は iOS の標準のアラーム音。アラームは無音にしない）
    static func alarmFile(_ scene: SoundScene) -> String? {
        if case .file(let name) = choice.output(scene) { return name }
        return nil
    }

    // MARK: 操作の音（マナーモードでは鳴らない。音楽も止めない）

    private static var loaded: [String: SystemSoundID] = [:]
    private static var pending: SoundEffect?

    /// 1つの操作でいくつも重なったら、いちばん大事な1つだけを鳴らす
    static func play(_ effect: SoundEffect) {
        guard Prefs.bool(effectsKey, true), UIApplication.shared.applicationState == .active, !MyClockSound.shared.isPlaying else { return }
        if let p = pending { if effect.rank > p.rank { pending = effect }; return }
        pending = effect
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) {
            guard let e = pending else { return }
            pending = nil
            if let id = system(choice.effect(e)) { AudioServicesPlaySystemSound(id) }
        }
    }

    private static func system(_ file: String) -> SystemSoundID? {
        if let id = loaded[file] { return id }
        guard let url = Bundle.main.url(forResource: file, withExtension: nil) else { return nil }
        var id: SystemSoundID = 0
        guard AudioServicesCreateSystemSoundID(url as CFURL, &id) == noErr else { return nil }
        loaded[file] = id
        return id
    }
}

/// 保存の前後を比べて、何の操作だったかを音にする（画面ごとに鳴らす処理を書かず、どこから操作しても同じ音になる）
struct SoundSnapshot {
    var status: [String: TaskStatus]
    var events: Int
    var runID: String?
    var step: Int
    var finishedMornings: Int
    var cleaning: [String: CleaningStatus]
    var cleaned: Int

    @MainActor init(_ model: AppModel) {
        status = Dictionary(model.tasks.map { ($0.id, $0.status) }, uniquingKeysWith: { a, _ in a })
        events = model.events.count
        let m = model.morning
        runID = m.active?.id; step = m.active?.index ?? 0; finishedMornings = m.history.first?.finishedAt == nil ? 0 : m.history.count
        let c = model.cleaning
        cleaning = c.active?.results ?? [:]; cleaned = c.history.count
    }

    func effect(to after: SoundSnapshot, allDone: Bool) -> SoundEffect? {
        if after.finishedMornings > finishedMornings || after.cleaned > cleaned { return .all }
        let newlyDone = after.status.contains { $0.value == .done && status[$0.key] != nil && status[$0.key] != .done }
        if newlyDone { return allDone ? .all : .done }
        if after.runID != nil && runID == nil { return .begin }
        if after.runID == runID && after.step != step { return after.step > step ? .step : .off }
        if after.status.contains(where: { $0.value == .running && status[$0.key] != .running }) { return .begin }
        if after.cleaning != cleaning {
            let up = after.cleaning.filter { $0.value == .yes }.count > cleaning.filter { $0.value == .yes }.count
            return after.cleaning.isEmpty || cleaning.isEmpty && after.cleaning.values.allSatisfy { $0 != .yes } ? nil : up ? .on : .off
        }
        if after.status.count > status.count || after.events > events { return .save }
        return nil
    }
}
