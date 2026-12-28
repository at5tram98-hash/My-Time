import Foundation

/// 新しいタスクに最初から付ける「アラーム」と「デバイスロック」。
/// - 新しく作るときだけ使う。前からあるタスクは、読んでも保存しても変えない
/// - extra に値があれば（外した false も）触らない
/// - 設定はアプリが入れる（Prefs.apply）。アプリが入れるまでは何も付けない
public struct TaskStartSettings: Equatable, Sendable {
    public var alarm: Bool
    public var lock: Bool
    public init(alarm: Bool = false, lock: Bool = false) { self.alarm = alarm; self.lock = lock }
}

public enum TaskStartDefaults {
    private static let mutex = NSLock()
    private static var _settings = TaskStartSettings()
    public static var settings: TaskStartSettings {
        get { mutex.lock(); defer { mutex.unlock() }; return _settings }
        set { mutex.lock(); defer { mutex.unlock() }; _settings = newValue }
    }

    /// 自分の画面を持つもの（朝・清掃・持ち物）。ここでは付けない
    private static let own: Set<SpecTypeId> = [.morning, .cleaning, .belongings, .routine]
    /// 暮らしや体を動かすこと：スマホを使うことも多く、ロックは強すぎるのでアラームだけ
    private static let alarmOnly: Set<SpecTypeId> = [
        .breakfast, .lunch, .dinner, .bath, .medicine, .shopping, .cooking, .chores, .workout, .payment,
    ]
    /// 休むこと：自動で始まるので、アラームもロックも付けない
    private static let quiet: Set<SpecTypeId> = [.nap, .leisure]

    /// その種類に付ける既定
    public static func values(kind: TaskKind, spec: SpecTypeId?) -> TaskStartSettings {
        let s = settings
        if let spec, own.contains(spec) || quiet.contains(spec) { return TaskStartSettings() }
        // 確認だけのタスクは今までどおり通知で知らせる。薬だけは飲み忘れないようアラームを付ける
        if kind == .check { return TaskStartSettings(alarm: s.alarm && spec == .medicine) }
        if let spec, alarmOnly.contains(spec) { return TaskStartSettings(alarm: s.alarm) }
        return s
    }

    /// 新しく作るタスクに既定を入れる。時刻をあとで決めても効くように、時刻がなくても入れておく
    /// （鳴る・ロックするのは開始の時刻があるときだけ）。もう過ぎた時刻のタスクには付けない（作った瞬間にロックしない）
    public static func applied(to task: MTTask, now: EpochMs) -> MTTask {
        guard !task.isDone, !task.isCancelled, task.status == .notStarted,
              (task.calendarId ?? MTCalendar.selfId) == MTCalendar.selfId,
              task.extra?["autoMorning"] == nil, task.extra?["autoNight"] == nil,
              (task.plannedStart ?? task.checkAt).map({ $0 > now }) ?? true else { return task }
        let v = values(kind: task.kind, spec: task.specType)
        var extra = task.extra?.objectValue ?? [:]
        let before = extra.count
        if v.alarm && extra["alarm"] == nil { extra["alarm"] = .bool(true) }
        if v.lock && extra["lockPhone"] == nil { extra["lockPhone"] = .bool(true) }
        guard extra.count != before else { return task }
        var t = task
        t.extra = .object(extra)
        return t
    }
}
