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
    /// 「スマホをロックする」：始めるまで何度も知らせ、始めたら終わるまでこの画面から離れにくくする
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

    /// 工程ごとの平均（実測。無ければ目安）を足した見込み（分）
    func estimateMinutes() -> Int {
        enabledSteps.reduce(0) { sum, s in
            let xs = history.flatMap(\.records).filter { $0.stepId == s.id && !$0.skipped && $0.ms > 0 && $0.ms <= DAY }.map(\.ms)
            if !xs.isEmpty { return sum + Int((xs.reduce(0, +) / EpochMs(xs.count) + MINUTE / 2) / MINUTE) }
            return sum + (s.plannedMinutes ?? 0)
        }
    }

    /// 次に始める時刻（now より後。曜日に合うもの）
    func nextStart(after now: EpochMs, time: DomainTime) -> EpochMs? {
        guard let m = startMinute, !weekdays.isEmpty else { return nil }
        for i in 0..<8 {
            let day = time.addDays(time.startOfDay(now), i)
            guard weekdays.contains(time.weekday(day)) else { continue }
            let at = day + EpochMs(m) * MINUTE
            if at > now { return at }
        }
        return nil
    }

    /// 今日の夜をもう始めた（または終えた）か
    func startedToday(now: EpochMs, time: DomainTime) -> Bool {
        (active.map { time.isSameDay($0.startedAt, now) } ?? false) || history.contains { time.isSameDay($0.startedAt, now) }
    }
}

extension AppModel {
    var night: NightRoutine { lifeValue(.night, as: NightRoutine.self) ?? .template() }

    @discardableResult
    func saveNight(_ r: NightRoutine, message: String? = nil) -> Bool {
        let ok = setLifeValue(.night, r, message: message)
        if ok {
            // 曜日・時刻・工程が変わったらカレンダーの夜も置き直す
            if placeNights() { reload() }
            scheduleNotifications()
        }
        return ok
    }

    func startNight() {
        var r = night
        guard r.active == nil else { return }
        let steps = r.enabledSteps
        guard !steps.isEmpty else { return }
        r.active = MorningRun(id: UUID().uuidString, startedAt: now, steps: steps)
        saveNight(r)
        nightTaskAction(.start)
    }

    /// カレンダーの「夜の準備」（その日の自動のタスク）を、夜の進み具合に合わせる
    private func nightTaskAction(_ a: TaskAction) {
        guard let t = tasks.first(where: { $0.isAutoNight && $0.plannedStart.map { time.isSameDay($0, now) } == true }) else { return }
        if a == .start && t.status != .notStarted { return }
        if a == .finish && t.isDone { return }
        if a == .finish && t.status == .notStarted { try? repo.taskAction(t.id, .start) }
        _ = perform { try repo.taskAction(t.id, a) }
    }

    /// 7日分の夜を置く（曜日・始める時刻・見込みの長さから）。変えたら true
    func placeNights() -> Bool {
        let n = night
        var changed = (try? repo.pruneStaleNights(before: now, time: time)) == true
        for offset in 0..<7 {
            let day = time.addDays(time.startOfDay(now), offset)
            if (try? repo.autoPlaceNight(day: day, startMinute: n.startMinute, weekdays: n.weekdays,
                                         minutes: n.estimateMinutes(), steps: n.enabledSteps.count, time: time)) == true { changed = true }
        }
        return changed
    }

    /// 今の工程を終える（skipped で飛ばす）。最後まで行けば記録に移す
    func advanceNight(skipped: Bool = false) {
        var r = night
        guard var run = r.active else { return }
        run.complete(now: now, skipped: skipped)
        let finished = run.finishedAt != nil
        if finished {
            r.history.insert(run, at: 0)
            r.history = Array(r.history.prefix(30))
            r.active = nil
        } else {
            r.active = run
        }
        saveNight(r)
        if finished { nightTaskAction(.finish) }
    }

    func controlNight(_ action: (inout MorningRun) -> Void) {
        var r = night
        guard var run = r.active else { return }
        action(&run)
        r.active = run
        saveNight(r)
    }

    func cancelNight() {
        var r = night
        guard var run = r.active else { return }
        run.cancelledAt = now
        r.history.insert(run, at: 0)
        r.history = Array(r.history.prefix(30))
        r.active = nil
        saveNight(r)
    }
}
