import Foundation
import MyTimeCore

/// タスクを始める（どの画面の「開始」もここを通す）。
/// 「朝」のタスクは、朝の準備をそのまま始めて、朝の準備の画面を開く（タスクも実行中にする）。
/// 「清掃」のタスクは、清掃の場所を選ぶ画面を開く。
extension AppModel {
    @MainActor
    func startTask(_ t: MTTask, router: Router?) {
        if t.isAutoNight {
            let day = night.nightDay(of: now, time: time)
            guard let start = t.plannedStart, time.isSameDay(day, start) else {
                router?.open(.task(t.id))
                return
            }
            if let active = night.active, active.isPaused {
                controlNight { $0.resume(now: now) }
            } else if night.active == nil {
                startNight()
            }
            guard night.active != nil else { return }
            router?.closeAll()
            router?.openTasks(.nightRun)
            return
        }
        switch t.specType {
        case .morning:
            if t.status == .paused {
                let resumed = perform { try repo.taskAction(t.id, .resume) }
                guard resumed else { return }
            } else {
                guard startMorning(taskID: t.id) else { return }
            }
            router?.closeAll()
            router?.openTasks(.morningRun)
        case .cleaning:
            // タスクは、清掃する場所を決めて清掃を始めたときに一緒に開始する（ここでは変えない）
            router?.closeAll()
            router?.openTasks(cleaning.active != nil ? .cleaningRun : .cleaning)
            // 結び付けは画面を開いたあとに（tasksPath が変わると外れるため）
            if cleaning.active == nil { router?.cleaningTaskID = t.status == .done ? nil : t.id }
        default:
            // 初めての開始と再開は、取り消し方が違う（再開の取り消しは一時停止へ戻すだけ）
            let resume = t.status == .paused
            let ok = perform(resume ? "再開しました" : "開始しました",
                    undo: { try self.repo.taskAction(t.id, resume ? .undoResume : .undoStart) }) {
                try self.repo.taskAction(t.id, resume ? .resume : .start)
            }
            // 始めたら、そのまま実行中の画面へ（夜の準備は、工程の画面があるので開かない）
            // 休憩・食事など数えないものは、始めても画面を出さない
            if ok, !t.isAutoNight, t.runStyle.clock != .quiet { router?.openRunning(taskId: t.id) }
        }
    }

    /// アラームとスクリーンタイムの許可を1回だけ求める（新しいタスクに既定で付いたとき。断られたら、設定の画面から）
    @MainActor
    func askStartAccess(lock: Bool) {
        let key = "pref.askedStartAccess"
        guard !ProcessInfo.processInfo.arguments.contains("-inMemory"), !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        Task { @MainActor in
            // 作成画面が閉じる動きを待つ
            try? await Task.sleep(for: .milliseconds(900))
            if lock { await FocusMode.shared.requestAccess() } else { _ = await TaskAlarms.requestAuthorization() }
            scheduleNotifications()
        }
    }
}
