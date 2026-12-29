import Foundation
import MyTimeCore

/// 生活の「夜」：お風呂・炊飯器のセットなど、寝る前の工程を朝と同じように順に進める。
/// 工程と実行の記録は朝と同じ型（MorningStep・MorningRun）を使い、設定のレコードの iOS 専用キーに保存する。
struct NightRoutine: Codable, Equatable {
    var steps: [MorningStep]
    /// 始める時刻（その日の 0:00 からの分）。nil なら知らせない
    var startMinute: Int?
    /// 始める曜日（0=日曜 … 6=土曜）
    var weekdays: Set<Int>
    var active: MorningRun?
    var history: [MorningRun]
    /// Device Control：始める時刻から、作業完了まで選んだアプリを制限する（鍵の名前は前の版のまま）
    var lockPhone: Bool

    static func template() -> NightRoutine {
        let items: [(String, String, Int)] = [
            ("炊飯器をセット", "台所", 3), ("お風呂", "入浴", 30), ("スキンケア", "入浴", 5),
            ("歯みがき", "洗面", 3), ("明日の持ち物を用意", "準備", 5), ("スマホを充電", "寝る前", 1), ("アラームを確認", "寝る前", 1),
        ]
        return NightRoutine(steps: items.enumerated().map { MorningStep(id: "night-\($0)", name: $1.0, group: $1.1, plannedMinutes: $1.2) },
                            startMinute: 22 * 60, weekdays: Set(0...6), active: nil, history: [], lockPhone: false)
    }

    var enabledSteps: [MorningStep] { steps.filter(\.enabled) }

    /// その工程の実測の平均と回数（押し忘れの長すぎる記録は入れない）
    func average(_ s: MorningStep) -> (ms: EpochMs, count: Int)? {
        let limit = MorningRoutine.plausibleLimit(planned: s.plannedMinutes)
        let xs = history.flatMap(\.records).filter { $0.stepId == s.id && !$0.skipped && $0.ms > 0 && $0.ms <= limit }.map(\.ms)
        return xs.isEmpty ? nil : (xs.reduce(0, +) / EpochMs(xs.count), xs.count)
    }

    /// 工程ごとの平均（実測。無ければ目安）を足した見込み（分）
    func estimateMinutes() -> Int {
        enabledSteps.reduce(0) { sum, s in
            if let a = average(s) { return sum + Int((a.ms + MINUTE / 2) / MINUTE) }
            return sum + (s.plannedMinutes ?? 0)
        }
    }

    /// 次に始める時刻（now より後。曜日に合うもの）
    func nextStart(after now: EpochMs, time: DomainTime, excluding skipped: Set<EpochMs> = []) -> EpochMs? {
        guard let m = startMinute, !weekdays.isEmpty else { return nil }
        for i in 0..<(8 + skipped.count * 7) {
            let day = time.addDays(time.startOfDay(now), i)
            guard !skipped.contains(day), weekdays.contains(time.weekday(day)) else { continue }
            let at = day + EpochMs(m) * MINUTE
            if at > now { return at }
        }
        return nil
    }

    /// 0時を過ぎてもこの時刻までは、前の日の夜の続きとして扱う（0:00 からの分）
    static let lateUntil = 4 * 60

    /// その時刻が、どの日の夜か。0時〜4時は前の日の夜。始める時刻を0時〜4時にしているときは、その日のまま
    func nightDay(of at: EpochMs, time: DomainTime) -> EpochMs {
        let day = time.startOfDay(at)
        if let m = startMinute, m < Self.lateUntil { return day }
        return time.minutesOfDay(at) < Self.lateUntil ? time.addDays(day, -1) : day
    }

    /// 画面で見せる「次の夜」：始める時刻を6時間まで過ぎた今夜の分か、その次の対象日
    func upcoming(now: EpochMs, time: DomainTime, excluding skipped: Set<EpochMs> = []) -> (day: EpochMs, at: EpochMs)? {
        guard let m = startMinute else { return nil }
        let day = nightDay(of: now, time: time), at = day + EpochMs(m) * MINUTE
        if !skipped.contains(day), weekdays.contains(time.weekday(day)), now < at + 6 * HOUR { return (day, at) }
        return nextStart(after: now, time: time, excluding: skipped).map { (time.startOfDay($0), $0) }
    }
    /// その日の夜を最後まで終えたか
    func finished(day: EpochMs, time: DomainTime) -> Bool {
        history.contains { $0.cancelledAt == nil && nightDay(of: $0.startedAt, time: time) == day }
    }

    /// 今夜の分の最後の記録（中断も含む）
    func lastTonight(now: EpochMs, time: DomainTime) -> MorningRun? {
        let tonight = nightDay(of: now, time: time)
        return history.first { nightDay(of: $0.startedAt, time: time) == tonight }
    }

    /// 今夜の準備を最後まで終えたか（中断した夜は数えない）
    func finishedTonight(now: EpochMs, time: DomainTime) -> Bool {
        let tonight = nightDay(of: now, time: time)
        return history.contains { $0.cancelledAt == nil && nightDay(of: $0.startedAt, time: time) == tonight }
    }
}

extension AppModel {
    var skippedNights: Set<EpochMs> {
        Set((settings.raw["autoNightSkip"]?.arrayValue ?? []).compactMap(\.intValue))
    }

    var night: NightRoutine { lifeValue(.night, as: NightRoutine.self) ?? .template() }

    @discardableResult
    func saveNight(_ r: NightRoutine, message: String? = nil) -> Bool {
        let ok = setLifeValue(.night, r, message: message)
        if ok {
            // 曜日・時刻・工程が変わったらカレンダーの夜も置き直す
            // （ふだんは保存の読み直しの中で済んでいる。自動の配置を止めているテストのときだけここで置く）
            if !autoPlaces, placeNights() { reload() }
            scheduleNotifications()
        }
        return ok
    }

    /// 工程とカレンダーを一緒に保存する。片方だけ進んだ状態を作らない。
    @discardableResult
    private func saveNightTransition(_ routine: NightRoutine, startedAt: EpochMs, action: TaskAction?) -> Bool {
        let task = nightTask(startedAt: startedAt)
        let at = now
        let saved = perform {
            try repo.store.transaction {
                var current = repo.settings()
                current.raw = current.raw.merging(.object([LifeKey.night.rawValue: try JSONValue.from(routine)]))
                repo.store.putSettings(current.json)
                guard let action, let t = task, !t.isCancelled, !t.isArchived, !t.isDone else { return }
                if action == .start, t.status == .paused {
                    try repo.taskAction(t.id, .resume, at: at)
                } else if action == .finish && t.status == .notStarted {
                    try repo.taskAction(t.id, .start, at: startedAt)
                    try repo.taskAction(t.id, .finish, at: at)
                } else if availableActions(t).contains(action) {
                    try repo.taskAction(t.id, action, at: action == .start ? startedAt : at)
                }
            }
        }
        if saved { scheduleNotifications() }
        return saved
    }

    func startNight() {
        var r = night
        guard r.active == nil else { return }
        let steps = r.enabledSteps
        guard !steps.isEmpty else { return }
        r.active = MorningRun(id: UUID().uuidString, startedAt: now, steps: steps)
        let startedAt = r.active?.startedAt ?? now
        r.active?.taskID = nightTask(startedAt: startedAt)?.id
        saveNightTransition(r, startedAt: startedAt, action: .start)
    }

    /// その回の夜のタスク。0時を過ぎてから始めた分は、その日の夜ではなく前の日の夜のタスクを使う
    private func nightTask(startedAt: EpochMs) -> MTTask? {
        if let run = night.active, run.startedAt == startedAt, let id = run.taskID {
            return tasks.first { $0.id == id && $0.isAutoNight }
        }
        return NightAuto.task(in: tasks, startedAt: night.nightDay(of: startedAt, time: time), time: time)
    }

    /// カレンダーの「夜の準備」（始めた夜の自動のタスク）を、夜の進み具合に合わせる。0時をまたいでも始めた夜の分を使う
    func nightTaskAction(_ a: TaskAction, startedAt: EpochMs, at: EpochMs? = nil) {
        guard let t = nightTask(startedAt: startedAt) else { return }
        if a == .start && t.status != .notStarted { return }
        if a == .finish && t.isDone { return }
        if a == .finish && t.status == .notStarted { try? repo.taskAction(t.id, .start, at: at == nil ? nil : startedAt) }
        _ = perform { try repo.taskAction(t.id, a, at: at) }
    }

    /// 7日分の夜を置く（曜日・始める時刻・見込みの長さから）。変えたら true
    func placeNights() -> Bool {
        let n = night
        // 0時を過ぎても、4時までは昨夜の分を片付けない（これから始める夜の分として残す）
        var changed = (try? repo.pruneStaleNights(before: n.nightDay(of: now, time: time), time: time)) == true
        // 見込みと全タスクは1回だけ用意する（置き直すのはその日の分だけなので、日ごとに読み直さない）
        let minutes = n.estimateMinutes(), steps = n.enabledSteps.count, known = repo.tasks()
        for offset in 0..<7 {
            let day = time.addDays(time.startOfDay(now), offset)
            if (try? repo.autoPlaceNight(day: day, startMinute: n.startMinute, weekdays: n.weekdays,
                                         minutes: minutes, steps: steps, time: time, tasks: known)) == true { changed = true }
        }
        return changed
    }

    /// 今の工程を終える（skipped で飛ばす）。最後まで行けば記録に移す
    @discardableResult
    func advanceNight(skipped: Bool = false) -> Bool {
        var r = night
        guard var run = r.active else { return false }
        run.complete(now: now, skipped: skipped)
        let finished = run.finishedAt != nil
        if finished {
            r.history.insert(run, at: 0)
            r.history = Array(r.history.prefix(MorningRoutine.historyLimit))
            r.active = nil
        } else {
            r.active = run
        }
        return saveNightTransition(r, startedAt: run.startedAt, action: finished ? .finish : nil)
    }

    @discardableResult
    func controlNight(_ action: (inout MorningRun) -> Void) -> Bool {
        var r = night
        guard var run = r.active else { return false }
        let wasPaused = run.isPaused
        action(&run)
        r.active = run
        return saveNightTransition(r, startedAt: run.startedAt, action: wasPaused == run.isPaused ? nil : (run.isPaused ? .pause : .resume))
    }

    @discardableResult
    func cancelNight(remove: Bool = false, expected: String? = nil) -> Bool {
        var r = night
        guard var run = r.active, expected == nil || run.id == expected else { return false }
        let at = now
        if run.isPaused { run.resume(now: at) }
        run.cancelledAt = at
        r.history.insert(run, at: 0)
        r.history = Array(r.history.prefix(MorningRoutine.historyLimit))
        r.active = nil
        let task = nightTask(startedAt: run.startedAt)
        let saved = perform(remove ? "今回の夜を外しました" : "夜の準備を中止しました") {
            try repo.store.transaction {
                var current = repo.settings()
                current.raw = current.raw.merging(.object([LifeKey.night.rawValue: try JSONValue.from(r)]))
                repo.store.putSettings(current.json)
                if let task, !task.isDone {
                    try repo.stopRoutineTask(task.id, remove: remove, at: at)
                } else if remove && task == nil {
                    repo.skipAutoNight(day: r.nightDay(of: run.startedAt, time: time), time: time)
                }
            }
        }
        if saved { scheduleNotifications() }
        return saved
    }
}
