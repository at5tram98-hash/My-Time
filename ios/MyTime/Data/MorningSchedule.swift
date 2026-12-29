import Foundation
import MyTimeCore

extension MorningPlan {
    /// 朝の締めの言い方。出かけない日（自宅・オンライン）は「出発」と言わない
    func leaveLabel(_ hm: (EpochMs) -> String) -> String { departs ? "\(hm(leaveAt))に出発" : "\(hm(anchor.start))に開始" }
}

/// 朝の「決めた時刻」。自動の計算（MorningAuto）より、自分で動かした朝のタスクの時刻を優先する。
/// 起床アラーム・ロック・知らせ・My Clock・ダイナミックアイランド・持ち物の確認が、同じ時刻に従う。
extension AppModel {
    /// その日の朝の工程だけにした設定（日付ごとに選んだ工程があればそれ、無ければいつもの工程）。
    /// 見込み・起床の時刻・画面が、同じ工程から計算する
    func morning(on day: EpochMs) -> MorningRoutine {
        var r = morning
        r.steps = r.steps(on: day, choices: morningDaySteps, time: time)
        return r
    }

    var morningDaySteps: MorningDaySteps { MorningDaySteps(settings.raw[MorningDaySteps.key]) }

    /// その日の朝のタスク（自分で置いた・動かしたものを優先）
    func morningTask(on day: EpochMs) -> MTTask? {
        tasks.filter {
            $0.specType == .morning && !$0.isArchived && !$0.isCancelled && $0.plannedStart.map { time.isSameDay($0, day) } == true
        }
        .sorted { (MorningAuto.canReposition($0) ? 1 : 0, $0.plannedStart ?? 0, $0.id) < (MorningAuto.canReposition($1) ? 1 : 0, $1.plannedStart ?? 0, $1.id) }
        .first
    }

    /// その日の朝をもう始めたか（朝の準備の記録・朝のタスクの状態のどちらか）
    func morningStarted(on day: EpochMs) -> Bool {
        let m = morning
        if let a = m.active, time.isSameDay(a.startedAt, day) { return true }
        if m.history.contains(where: { $0.cancelledAt == nil && time.isSameDay($0.startedAt, day) }) { return true }
        return tasks.contains {
            $0.specType == .morning && $0.plannedStart.map { time.isSameDay($0, day) } == true && ($0.status != .notStarted || $0.actualStart != nil)
        }
    }

    /// 決めた時刻の朝の計画。自分で動かした朝のタスクがあれば、その開始・終わりにする
    func scheduledMorningPlan(on day: EpochMs) -> MorningPlan? {
        let day = time.startOfDay(day)
        var plan = morningPlanning(on: day).plan
        guard let t = morningTask(on: day), let s = t.plannedStart else {
            // 「この日の朝は要らない」と消した日は、集中モード・知らせも出さない（起床アラームと同じ）
            return repo.isAutoMorningSkipped(day: day, time: time) ? nil : plan
        }
        // 自動で置いたまま（動かしていない）ならそのまま
        if t.isAutoMorning && MorningAuto.canReposition(t), plan != nil { return plan }
        let e = t.plannedEnd ?? s + EpochMs(max(0, morning(on: day).estimate().minutes)) * MINUTE
        if plan == nil {
            let anchor = MorningAnchor(id: "manual:\(t.id)", kind: .task, title: t.title, start: e, travelMinutes: 0)
            return MorningPlan(anchor: anchor, start: s, end: e, leaveAt: e, prepMinutes: Int((e - s) / MINUTE),
                               belongingsMinutes: MorningAuto.belongingsMinutes, bufferMinutes: morning.bufferMinutes)
        }
        plan?.start = s
        plan?.end = e
        // 出発は予定から決まる。準備の終わりが出発より後なら、出発を準備の終わりにそろえる
        if let p = plan, p.leaveAt < e { plan?.leaveAt = e }
        return plan
    }
}
