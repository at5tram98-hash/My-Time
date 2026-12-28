import Foundation
import SwiftUI
import AppIntents
import CryptoKit
import MyTimeCore
#if canImport(AlarmKit)
import AlarmKit
import ActivityKit
#endif

/// タスクのアラーム。iOS 26 以降は時計アプリと同じ本物のアラーム（AlarmKit）で鳴らす：
/// マナーモードや集中モードでも鳴り、ロック画面・ダイナミックアイランドに「止める」が出る。
/// 使えないとき（許可なし・古い iOS）は、通知とアプリ内のアラーム画面で代わりに知らせる。
@MainActor
enum TaskAlarms {
    /// 消音モードに従うか。iOS の本物のアラームは消音でも必ず鳴り、アプリから消音かどうかを知る方法もないので、
    /// 従うときは本物のアラームを使わず、消音で鳴らない通知の音で知らせる
    static var followsSilent: Bool { Prefs.bool(Prefs.alarmsFollowSilent, true) }
    /// 起床だけは消音でも鳴らす（本物のアラームを使う）
    static var wakeBreaksSilent: Bool { !followsSilent || Prefs.bool(Prefs.wakeBreaksSilent, true) }
    /// 本物のアラームの許可を求める必要があるか
    static var needsPermission: Bool { wakeBreaksSilent && available && !authorized }
    /// 本物のアラームがある iOS か
    static var available: Bool { if #available(iOS 26.0, *) { return true }; return false }

    /// 起床は消音モードでも鳴らすのが既定。起床の予定があるのにまだ許可を聞いていなければ、一度だけ聞く
    static func askForWakeOnce(model: AppModel) {
        #if canImport(AlarmKit)
        let key = "pref.askedWakeAlarm"
        guard #available(iOS 26.0, *), wakeBreaksSilent, AlarmManager.shared.authorizationState == .notDetermined,
              !UserDefaults.standard.bool(forKey: key), UIApplication.shared.applicationState == .active,
              !model.autoWakeAlarms.isEmpty || model.morning.alarms.contains(where: \.enabled) else { return }
        UserDefaults.standard.set(true, forKey: key)
        Task { @MainActor in
            // 許可されたら、起床を通知から本物のアラームに予約し直す
            if (try? await AlarmManager.shared.requestAuthorization()) == .authorized { model.scheduleNotifications() }
        }
        #endif
    }

    /// AlarmKit で鳴らせる状態か（このときは通知でのアラームとアプリ内の画面を出さない）
    static var systemAlarmsActive: Bool { !followsSilent && authorized }

    private static var authorized: Bool {
        #if canImport(AlarmKit)
        if #available(iOS 26.0, *) { return AlarmManager.shared.authorizationState == .authorized }
        #endif
        return false
    }

    /// アラームを使う許可を求める（アラームを初めてオンにしたとき）
    static func requestAuthorization() async -> Bool {
        if followsSilent {
            // 通知の音で知らせるので、通知の許可が要る
            let ok = await NotificationScheduler.requestAuthorization()
            if !wakeBreaksSilent { return ok }
        }
        #if canImport(AlarmKit)
        if #available(iOS 26.0, *) {
            switch AlarmManager.shared.authorizationState {
            case .authorized: return true
            case .denied: return false
            default: return (try? await AlarmManager.shared.requestAuthorization()) == .authorized
            }
        }
        #endif
        return false
    }

    /// 開始の音（数え下げを切っているときは標準の音）。音を変えたら ID も変わり、予約し直される
    private static var soundKey: String { Prefs.countdownPlan.enabled ? "|start\(CountdownPlan.soundVersion)" : "" }
    #if canImport(AlarmKit)
    @available(iOS 26.0, *)
    static var startSound: AlertConfiguration.AlertSound { Prefs.countdownPlan.enabled ? .named(CountdownPlan.startSound) : .default }
    #endif

    /// タスクと時刻と名前から決まる ID（同じものは何度予約し直しても同じ。名前を変えたら予約し直す）
    static func alarmID(taskId: String, at: EpochMs, title: String = "") -> UUID {
        let d = Insecure.MD5.hash(data: Data("mytime-alarm:\(taskId)@\(at)|\(title)\(soundKey)".utf8))
        let b = Array(d)
        return UUID(uuid: (b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7], b[8], b[9], b[10], b[11], b[12], b[13], b[14], b[15]))
    }

    /// 起床の音。予告は目覚めの旋律、確認は強い旋律。本番は確実に起きられるよう iPhone のアラーム音
    /// （「音」で起床の音色を自分で選んだときは、本番もその音）
    @MainActor static func wakeSound(_ w: WakeAlarm) -> String? {
        if w.key.hasPrefix(WakeCheck.prefix) { return SoundBox.alarmFile(.wakecheck) }
        return w.first || SoundBox.choice.scenes[SoundScene.wake.rawValue] != nil ? SoundBox.alarmFile(.wake) : nil
    }

    /// 朝のアラームの ID（時刻・曜日・音・スヌーズを変えたら別の ID になり、古いものは取り消される）
    static func morningAlarmID(_ a: MorningAlarm) -> UUID {
        let key = "mytime-morning:\(a.id)@\(a.hour):\(a.minute)|\(a.weekdays.sorted())|\(a.sound ?? "-")|\(a.snoozeMinutes)|\(a.label)"
        let b = Array(Insecure.MD5.hash(data: Data(key.utf8)))
        return UUID(uuid: (b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7], b[8], b[9], b[10], b[11], b[12], b[13], b[14], b[15]))
    }
}

/// アラームをまとめて管理する（タスク・チェックポイント・朝の起床）。
/// AlarmKit に予約したものをアプリが知っている一覧と照らし合わせ、要らないものは取り消し、足りないものを予約する。
/// 何度呼んでも同じ ID なので重複しない。アプリの起動時と、データが変わるたびに呼ぶ。
@MainActor
enum AlarmService {
    static let sounds: [(name: String?, label: String)] = [(nil, "標準"), ("mt_chime.caf", "チャイム"), ("mt_beep.caf", "ビープ"), ("mt_soft.caf", "やわらか")]
        + SoundTone.allCases.map { (SoundChoice.file($0, SoundScene.wake.rawValue), "目覚め・" + $0.label) }

    static func sync(model: AppModel) async {
        // 保存先を開けず空のデータで動いているときは、前に予約したアラームを消さない
        guard model.storeFailure == nil else { return }
        let cps = (0..<8).flatMap { model.checkpoints(on: model.time.addDays(model.time.startOfDay(model.now), $0)) }
        // 朝の準備を始めた・自動の起床をオフにしたら、鳴っている・スヌーズ中の起床も止める
        let autoWake = UserDefaults.standard.object(forKey: AppModel.autoWakeKey) as? Bool ?? true
        let keepWake = autoWake && !model.morningStarted(on: model.now)
        await sync(tasks: model.listTasks, checkpoints: cps, morning: model.morning, wakes: model.autoWakeAlarms + model.wakeChecks, focus: FocusMode.shared.targets(model: model, from: model.now, to: model.now + 7 * DAY), keepRingingWake: keepWake, now: model.now, time: model.time)
    }

    /// 予約した自動の起床（アラームの ID → 鳴らす時刻）。時刻を過ぎると計算の一覧から外れるので、スヌーズ中に見分けるために控える
    private static let wakeTimesKey = "alarm.wakeTimes.v1"
    private static var wakeTimes: [String: Double] {
        get { UserDefaults.standard.dictionary(forKey: wakeTimesKey) as? [String: Double] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: wakeTimesKey) }
    }

    /// 本物のアラーム（AlarmKit）として予約できたもの（通知で代わりに鳴らす必要がないもの）。
    /// 鍵：タスクは "task:ID@時刻"、チェックポイントは "cp:ID@時刻"、朝は "morning:ID"
    static private(set) var confirmed: Set<String> = []

    static func sync(tasks: [MTTask], checkpoints: [Checkpoint], morning: MorningRoutine, wakes: [WakeAlarm] = [], focus: [FocusTarget] = [], keepRingingWake: Bool = true, now: EpochMs, time: DomainTime) async {
        #if canImport(AlarmKit)
        guard #available(iOS 26.0, *), AlarmManager.shared.authorizationState == .authorized else {
            confirmed = []
            return
        }
        let manager = AlarmManager.shared
        enum Item { case once(MTTask, EpochMs), morning(MorningAlarm), wake(WakeAlarm), focus(FocusTarget) }
        var wanted: [UUID: Item] = [:]
        // Device Control の開始。同じ時刻のタスクのアラームは、こちらにまとめる（2つ重ねて鳴らさない）
        var focusOf: [String: FocusTarget] = [:]
        for f in focus.prefix(20) where f.since > now {
            wanted[TaskAlarms.alarmID(taskId: "focus-" + f.id, at: f.since, title: f.title)] = .focus(f)
            if case .task(let id) = f.kind { focusOf["\(id)@\(f.since)"] = f }
        }
        var covered = Set<String>()
        for t in tasks {
            guard let at = NotificationScheduler.alarmTime(t), at > now, at < now + 7 * DAY else { continue }
            if focusOf["\(t.id)@\(at)"] != nil { covered.insert("task:\(t.id)@\(at)"); continue }
            wanted[TaskAlarms.alarmID(taskId: t.id, at: at, title: t.title)] = .once(t, at)
        }
        for c in checkpoints where c.alarm && c.at > now && c.at < now + 7 * DAY {
            let t = MTTask.make(title: c.title.isEmpty ? "チェックポイント" : c.title, now: now, id: "cp-" + c.id)
            wanted[TaskAlarms.alarmID(taskId: t.id, at: c.at, title: t.title)] = .once(t, c.at)
        }
        // 朝：起床完了を押した日は、その日の残りのアラームを鳴らさない（翌日以降の分は次の照合で戻す）
        let woke = SmartWakeSettings.read().awakeAt
        let wokeToday = woke.map { time.isSameDay($0, now) } == true
        // 自動の起床（その日の予定に合わせた1回ずつのアラーム）
        for w in wakes where w.at > now && !(wokeToday && !BetaSettings.isEnabled && time.isSameDay(w.at, now)) {
            wanted[TaskAlarms.alarmID(taskId: "wake-" + w.key, at: w.at, title: TaskAlarms.wakeSound(w) ?? "")] = .wake(w)
        }
        for a in morning.alarms.prefix(MorningRoutine.maxAlarms) where a.enabled {
            guard a.next(after: now, time: time) != nil else { continue }
            if !BetaSettings.isEnabled && wokeToday, let next = a.next(after: now, time: time), time.isSameDay(next, now) { continue }
            wanted[TaskAlarms.morningAlarmID(a)] = .morning(a)
        }
        // 消音モードに従うときは、本物のアラームを予約しない（前に予約した分は下で取り消し、通知が代わりをする）
        if TaskAlarms.followsSilent {
            let wake = TaskAlarms.wakeBreaksSilent
            wanted = wanted.filter { _, item in
                switch item {
                case .wake, .morning: return wake
                case .once, .focus: return false
                }
            }
        }
        var keyOf: [UUID: String] = [:]
        for (id, item) in wanted {
            switch item {
            case .once(let t, let at): keyOf[id] = (t.id.hasPrefix("cp-") ? "cp:\(t.id.dropFirst(3))" : "task:\(t.id)") + "@\(at)"
            case .morning(let a): keyOf[id] = "morning:\(a.id)"
            case .wake(let w): keyOf[id] = "wake:\(w.key)"
            case .focus(let f): keyOf[id] = "focus:\(f.id)"
            }
        }
        var wakeAt = wakeTimes.filter { $0.value > Double(now - DAY) }
        for (id, item) in wanted {
            if case .wake(let w) = item { wakeAt[id.uuidString] = Double(w.at) }
        }
        if wakeAt != wakeTimes { wakeTimes = wakeAt }
        // 時刻を過ぎても、まだ用のあるアラーム（始めていないタスク・チェックポイント・起きていない朝）。
        // 鳴っている間・スヌーズ中にアプリを開いても取り消さない
        var stillNeeded: [UUID: String] = [:]
        for t in tasks {
            guard let at = NotificationScheduler.alarmTime(t), at <= now else { continue }
            stillNeeded[TaskAlarms.alarmID(taskId: t.id, at: at, title: t.title)] = "task:\(t.id)@\(at)"
        }
        for c in checkpoints where c.alarm && c.at <= now {
            stillNeeded[TaskAlarms.alarmID(taskId: "cp-" + c.id, at: c.at, title: c.title.isEmpty ? "チェックポイント" : c.title)] = "cp:\(c.id)@\(c.at)"
        }
        // 集中モードの開始のアラーム：始まってから10分は、鳴っていても消さない（画面を開いたら止める）
        if let s = FocusShared.session, now - EpochMs(s.scheduledAt ?? s.startedAt) < 10 * MINUTE {
            stillNeeded[TaskAlarms.alarmID(taskId: "focus-" + s.id, at: EpochMs(s.scheduledAt ?? s.startedAt), title: s.title)] = "focus:\(s.id)"
        }
        let current: [Alarm]
        do { current = try manager.alarms } catch {
            Diagnostics.failure("alarm", error, context: "予約済みのアラームを読めませんでした")
            current = []
        }
        let existing = Set(current.map(\.id))
        var ok = Set(existing.filter { wanted[$0] != nil }.compactMap { keyOf[$0] })
        for alarm in current where wanted[alarm.id] == nil {
            let ringing = alarm.state == .alerting || alarm.state == .countdown
            if ringing {
                if let key = stillNeeded[alarm.id] { ok.insert(key); continue }
                // 起床：起きたと押した後（その時刻より後に押した）でなければ残す
                if keepRingingWake, let at = wakeAt[alarm.id.uuidString], woke.map({ Double($0) < at }) ?? true { continue }
                // 鳴っているものは、まず止める。1回だけのアラームは止めると消える
                try? manager.stop(id: alarm.id)
                let remains = (try? manager.alarms.contains { $0.id == alarm.id }) ?? true
                if !remains { continue }
            }
            do { try manager.cancel(id: alarm.id) } catch { Diagnostics.failure("alarm", error, context: "アラームの取り消し") }
        }
        var failed = 0
        for (id, item) in wanted where !existing.contains(id) {
            switch item {
            case .once(let t, let at):
                let alert = AlarmPresentation.Alert(
                    title: LocalizedStringResource(stringLiteral: t.title),
                    stopButton: AlarmButton(text: "止める", textColor: .white, systemImageName: "stop.circle.fill")
                )
                let attributes = AlarmAttributes<TaskAlarmMetadata>(presentation: AlarmPresentation(alert: alert), metadata: TaskAlarmMetadata(taskId: t.id), tintColor: .orange)
                let config = AlarmManager.AlarmConfiguration<TaskAlarmMetadata>.alarm(schedule: .fixed(Date(timeIntervalSince1970: TimeInterval(at) / 1000)), attributes: attributes, sound: TaskAlarms.startSound)
                do { _ = try await manager.schedule(id: id, configuration: config); if let k = keyOf[id] { ok.insert(k) } }
                catch { failed += 1; Diagnostics.failure("alarm", error, context: "アラームの予約（通知で代わりに知らせます）") }
            case .focus(let f):
                let alert = AlarmPresentation.Alert(
                    title: LocalizedStringResource(stringLiteral: "集中モード：\(f.title)"),
                    stopButton: AlarmButton(text: "止める", textColor: .white, systemImageName: "stop.circle.fill"),
                    secondaryButton: AlarmButton(text: "開く", textColor: .white, systemImageName: "lock.fill"),
                    secondaryButtonBehavior: .custom
                )
                let attributes = AlarmAttributes<TaskAlarmMetadata>(presentation: AlarmPresentation(alert: alert), metadata: TaskAlarmMetadata(taskId: "focus-" + f.id), tintColor: .red)
                let config = AlarmManager.AlarmConfiguration<TaskAlarmMetadata>.alarm(schedule: .fixed(Date(timeIntervalSince1970: TimeInterval(f.since) / 1000)), attributes: attributes, secondaryIntent: OpenFocusIntent(), sound: TaskAlarms.startSound)
                do { _ = try await manager.schedule(id: id, configuration: config); if let k = keyOf[id] { ok.insert(k) } }
                catch { failed += 1; Diagnostics.failure("alarm", error, context: "集中モードのアラームの予約（通知で代わりに知らせます）") }
            case .wake(let w):
                // 起きたかの確認は「起きた」でアプリを開き、確かめるまで次の確認も鳴る
                let check = w.key.hasPrefix(WakeCheck.prefix)
                let alert = AlarmPresentation.Alert(
                    title: LocalizedStringResource(stringLiteral: check ? "起きましたか？" : "起床"),
                    stopButton: AlarmButton(text: "止める", textColor: .white, systemImageName: "stop.circle.fill"),
                    secondaryButton: check ? AlarmButton(text: "起きた", textColor: .white, systemImageName: "sun.max.fill")
                        : AlarmButton(text: "スヌーズ", textColor: .white, systemImageName: "zzz"),
                    secondaryButtonBehavior: check ? .custom : .countdown
                )
                let attributes = AlarmAttributes<TaskAlarmMetadata>(presentation: AlarmPresentation(alert: alert), metadata: TaskAlarmMetadata(taskId: "wake-" + w.key), tintColor: .orange)
                let config = AlarmManager.AlarmConfiguration<TaskAlarmMetadata>(
                    countdownDuration: check ? nil : Alarm.CountdownDuration(preAlert: nil, postAlert: 5 * 60),
                    schedule: .fixed(Date(timeIntervalSince1970: TimeInterval(w.at) / 1000)), attributes: attributes,
                    secondaryIntent: check ? WakeProofIntent() : nil, sound: TaskAlarms.wakeSound(w).map { .named($0) } ?? .default)
                do { _ = try await manager.schedule(id: id, configuration: config); if let k = keyOf[id] { ok.insert(k) } }
                catch { failed += 1; Diagnostics.failure("alarm", error, context: "起床アラームの予約（通知で代わりに知らせます）") }
            case .morning(let a):
                let snooze = a.snoozeMinutes > 0
                let alert = AlarmPresentation.Alert(
                    title: LocalizedStringResource(stringLiteral: a.label.isEmpty || a.label.hasPrefix(MorningAuto.autoLabelPrefix) ? "起床" : a.label),
                    stopButton: AlarmButton(text: "止める", textColor: .white, systemImageName: "stop.circle.fill"),
                    secondaryButton: snooze ? AlarmButton(text: "スヌーズ", textColor: .white, systemImageName: "zzz") : nil,
                    secondaryButtonBehavior: snooze ? .countdown : nil
                )
                let attributes = AlarmAttributes<TaskAlarmMetadata>(presentation: AlarmPresentation(alert: alert), metadata: TaskAlarmMetadata(taskId: "morning-" + a.id), tintColor: .orange)
                let days = (a.weekdays.isEmpty ? Array(0...6) : a.weekdays).compactMap { Self.weekday($0) }
                let schedule = Alarm.Schedule.relative(.init(time: .init(hour: a.hour, minute: a.minute), repeats: .weekly(days)))
                let config = AlarmManager.AlarmConfiguration<TaskAlarmMetadata>(
                    countdownDuration: snooze ? Alarm.CountdownDuration(preAlert: nil, postAlert: TimeInterval(a.snoozeMinutes * 60)) : nil,
                    schedule: schedule, attributes: attributes,
                    sound: a.sound.map { .named($0) } ?? .default)
                do { _ = try await manager.schedule(id: id, configuration: config); if let k = keyOf[id] { ok.insert(k) } }
                catch { failed += 1; Diagnostics.failure("alarm", error, context: "アラームの予約（通知で代わりに知らせます）") }
            }
        }
        // まとめたタスクのアラームは、集中モードのアラームを予約できたときだけ「予約済み」とする
        for (key, f) in focusOf where covered.contains("task:" + key) && ok.contains("focus:" + f.id) { ok.insert("task:" + key) }
        confirmed = ok
        Diagnostics.setCount("alarms", ok.count)
        if failed == 0 { Diagnostics.record("alarm", ok: true, "アラーム \(ok.count)件を予約") }
        #endif
    }

    /// 集中モードの画面を開いたら、鳴っている開始のアラームを止める
    static func stopFocusAlarm() {
        #if canImport(AlarmKit)
        guard #available(iOS 26.0, *), let s = FocusShared.session else { return }
        try? AlarmManager.shared.stop(id: TaskAlarms.alarmID(taskId: "focus-" + s.id, at: EpochMs(s.scheduledAt ?? s.startedAt), title: s.title))
        #endif
    }

    /// 起床完了：今鳴っている・スヌーズ中の朝のアラームを止め、今日の残りのアラームを取り消す（自動の起床は sync が止める）
    static func markAwake(model: AppModel) async {
        UserDefaults.standard.set(Double(model.now), forKey: SmartWakeSettings.regularAwakeDayKey)
        model.refreshWakeOptions()
        #if canImport(AlarmKit)
        if #available(iOS 26.0, *) {
            for a in model.morning.alarms { try? AlarmManager.shared.stop(id: TaskAlarms.morningAlarmID(a)) }
        }
        #endif
        await sync(model: model)
    }

    #if canImport(AlarmKit)
    @available(iOS 26.0, *)
    static func weekday(_ d: Int) -> Locale.Weekday? {
        [.sunday, .monday, .tuesday, .wednesday, .thursday, .friday, .saturday][safe: d]
    }
    #endif

    /// 鳴らし方（設定の行の値）
    static var modeText: String { TaskAlarms.followsSilent ? "消音に従う" : stateText }

    /// アラームの許可の状態（画面の説明用）
    static var stateText: String {
        #if canImport(AlarmKit)
        if #available(iOS 26.0, *) {
            switch AlarmManager.shared.authorizationState {
            case .authorized: return "許可済み"
            case .denied: return "許可されていません"
            default: return "未設定"
            }
        }
        #endif
        return "この iOS では使えません（iOS 26 以降）"
    }
}

extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}

#if canImport(AlarmKit)
/// アラームに付ける情報（どのタスクか）
struct TaskAlarmMetadata: AlarmMetadata {
    var taskId: String
}
#endif

/// アラームの「開く」：MyTime を開いて集中モードの画面を出す
struct OpenFocusIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "集中モードを開く"
    static var isDiscoverable = false
    static var openAppWhenRun = true
    init() {}
    @MainActor func perform() async throws -> some IntentResult {
        FocusMode.shared.minimized = false
        return .result()
    }
}
