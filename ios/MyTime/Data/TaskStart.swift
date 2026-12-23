import Foundation
import MyTimeCore

/// タスクを始める（どの画面の「開始」もここを通す）。
/// 「朝」のタスクは、朝の準備をそのまま始めて、朝の準備の画面を開く（タスクも実行中にする）。
/// 「清掃」のタスクは、清掃の場所を選ぶ画面を開く。
extension AppModel {
    @MainActor
    func startTask(_ t: MTTask, router: Router?) {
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
            perform(resume ? "再開しました" : "開始しました",
                    undo: {
                        try self.repo.taskAction(t.id, resume ? .undoResume : .undoStart)
                        // 開始の取り消しは実績も消すので、開始前に記録した％を戻す
                        if !resume, let p = t.manualProgress, var back = self.repo.task(t.id) {
                            back.manualProgress = p
                            try self.repo.saveTask(back, isNew: false)
                        }
                    }) {
                try self.repo.taskAction(t.id, resume ? .resume : .start)
            }
        }
    }


    /// 自動で開始するタスクのうち、開始の時刻になったものを始める（開始の記録は開始の時刻）
    @MainActor
    func autoStartDueTasks() {
        let due = tasks.contains { t in
            t.isAutoStart && t.status == .notStarted && (t.plannedStart.map { $0 <= now } ?? false) && (t.plannedEnd ?? .max) > now
        }
        guard due else { return }
        var ids: [String] = []
        let ok = perform { ids = try repo.autoStartTasks(now: now) }
        if ok, let first = ids.first, let t = tasks.first(where: { $0.id == first }) {
            toast = Toast(text: ids.count > 1 ? "「\(t.title)」ほか\(ids.count - 1)件を自動で開始しました" : "「\(t.title)」を自動で開始しました", undo: nil)
        }
    }
}
