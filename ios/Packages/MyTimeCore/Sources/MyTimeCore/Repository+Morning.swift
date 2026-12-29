import Foundation

public extension Repository {
    func morningRoutine() -> MorningRoutine {
        (try? loadMorningRoutine()) ?? .template()
    }

    /// 工程・アラームの編集は、画面が保持していた古い実行状態で現在の準備を上書きしない。
    func saveMorningConfiguration(_ configuration: MorningRoutine) throws {
        try store.transaction {
            var current = try loadMorningRoutine()
            current.alarms = configuration.alarms
            current.steps = configuration.steps
            current.bufferMinutes = max(0, configuration.bufferMinutes)
            try writeMorningRoutine(current)
        }
    }

    /// 一時停止と再開を繰り返していても、中断した工程は履歴に残し予定枠だけを未着手に戻す。
    func stopMorning(runID: String, remove: Bool, at suppliedAt: EpochMs? = nil) throws {
        let at = suppliedAt ?? clock()
        try store.transaction {
            var routine = try loadMorningRoutine()
            guard var run = routine.active, run.id == runID else { throw RepositoryError("朝の準備が切り替わりました") }
            if run.isPaused { run.resume(now: at) }
            run.cancelledAt = at
            run.belongingsPending = false
            routine.history.removeAll { $0.id == run.id }
            routine.history.insert(run, at: 0)
            routine.history = Array(routine.history.prefix(MorningRoutine.historyLimit))
            routine.active = nil
            try writeMorningRoutine(routine)
            if let id = run.taskID, let t = task(id), t.specType == .morning {
                if remove && !t.isAutoMorning { skipAutoMorning(day: t.plannedStart ?? run.startedAt) }
                try stopRoutineTask(id, remove: remove, at: at)
            }
        }
    }

    /// その回だけ外す場合は削除履歴と再配置の除外日も同時に保存する。
    func stopRoutineTask(_ id: String, remove: Bool, at: EpochMs) throws {
        guard var t = task(id), t.specType == .morning || t.isAutoNight, !t.isDone else {
            throw RepositoryError("準備のタスクが変わりました")
        }
        if remove { try deleteTask(id); return }
        t.status = .notStarted
        t.actualStart = nil
        t.actualEnd = nil
        t.intervals = []
        t.pausedEver = false
        t.updatedAt = at
        store.put(.task, id: id, json: t.json)
        record(.task, id, op: "put", action: "stopRoutine")
    }

    /// 準備とタスクを同じトランザクションで開始する。再タップは同じ run を返す。
    @discardableResult
    func beginMorning(taskID: String? = nil, stepIDs: Set<String>? = nil, at suppliedAt: EpochMs? = nil,
                      time: DomainTime = .current) throws -> MorningRun {
        let at = suppliedAt ?? clock()
        var result: MorningRun!
        try store.transaction {
            var routine = try loadMorningRoutine()
            if let previous = routine.active, previous.finishedAt != nil {
                // 旧版の「完了済みのactive」を失わない。既存の確定時刻だけを履歴へ移す。
                routine.finishActive()
                try writeMorningRoutine(routine)
            }
            if var active = routine.active, active.finishedAt == nil {
                if let stepIDs, stepIDs != Set(active.steps.map(\.id)) {
                    throw RepositoryError("進行中の準備を終えてから、別の工程を選んでください")
                }
                if let taskID, let linked = active.taskID, taskID != linked {
                    throw RepositoryError("別の朝の準備が進行中です。現在の準備を開いてください")
                }
                let requested = try taskID.map { try startableMorningTask($0) }
                _ = try linkMorningTask(to: &active, requested: requested, at: at)
                routine.active = active
                try writeMorningRoutine(routine)
                result = active
                return
            }
            let selected: MTTask?
            if let taskID {
                selected = try startableMorningTask(taskID)
            } else {
                selected = tasks().filter {
                    $0.specType == .morning && !$0.isDone && !$0.isArchived && !$0.isCancelled &&
                    ($0.actualStart.map { time.isSameDay($0, at) } ?? $0.plannedStart.map { time.isSameDay($0, at) } ?? false)
                }.sorted {
                    func rank(_ task: MTTask) -> Int { task.status == .running ? 0 : task.status == .paused ? 1 : 2 }
                    return (rank($0), $0.plannedStart ?? at, $0.id) < (rank($1), $1.plannedStart ?? at, $1.id)
                }.first
            }
            // 画面で選んでいなければ、その日に決めておいた工程を使う（どの入口から始めても同じ）
            let steps = try stepIDs == nil
                ? routine.steps(on: at, choices: morningDaySteps(), time: time)
                : routine.stepsForRun(selectedIDs: stepIDs)
            var run = MorningRun(id: newId(), startedAt: min(selected?.actualStart ?? at, at), steps: steps, taskID: selected?.id)
            // 以前から実行中のタスクを開いた場合も、未記録の工程時間は作らない。
            run.stepStartedAt = at
            _ = try linkMorningTask(to: &run, requested: selected, at: at)
            routine.active = run
            try writeMorningRoutine(routine)
            result = run
        }
        return result
    }

    /// expectedStepID は古い画面・ロック画面・連打から別の工程を完了させないための鍵。
    @discardableResult
    func advanceMorning(runID: String, expectedStepID: String, at suppliedAt: EpochMs? = nil, skipped: Bool = false) throws -> MorningRun? {
        let at = suppliedAt ?? clock()
        var result: MorningRun?
        try store.transaction {
            var routine = try loadMorningRoutine()
            guard var run = routine.active, run.id == runID, run.finishedAt == nil,
                  run.current?.id == expectedStepID else { return }
            let linked = try linkMorningTask(to: &run, at: at)
            let wasPaused = run.isPaused
            run.complete(now: at, skipped: skipped)
            if let completedAt = run.finishedAt { try finishMorning(&run, in: &routine, at: completedAt) }
            else {
                if wasPaused, linked.status == .paused { _ = try writeMorningTransition(linked, .resume, at: at, runID: run.id) }
                routine.active = run; try writeMorningRoutine(routine)
            }
            result = run
        }
        return result
    }

    @discardableResult
    func controlMorning(runID: String, expectedIndex: Int? = nil, action: MorningControl, at suppliedAt: EpochMs? = nil) throws -> MorningRun? {
        let at = suppliedAt ?? clock()
        var result: MorningRun?
        try store.transaction {
            var routine = try loadMorningRoutine()
            guard var run = routine.active, run.id == runID, run.finishedAt == nil,
                  expectedIndex == nil || expectedIndex == run.index else { return }
            var linked = try linkMorningTask(to: &run, at: at, resume: false)
            switch action {
            case .pause:
                run.pause(now: at)
                if linked.status == .running { linked = try writeMorningTransition(linked, .pause, at: at, runID: run.id) }
            case .resume:
                run.resume(now: at)
                if linked.status == .paused { linked = try writeMorningTransition(linked, .resume, at: at, runID: run.id) }
            case .back:
                if run.index > 0 {
                    run.back(now: at)
                    if linked.status == .paused { linked = try writeMorningTransition(linked, .resume, at: at, runID: run.id) }
                }
            }
            routine.active = run
            try writeMorningRoutine(routine)
            result = run
        }
        return result
    }

    /// 「タスク完了」からでも同じ時刻を使う。残りの工程は未計測（スキップ）として残す。
    @discardableResult
    func completeMorning(runID: String, at suppliedAt: EpochMs? = nil) throws -> MorningRun? {
        let at = suppliedAt ?? clock()
        var result: MorningRun?
        try store.transaction {
            var routine = try loadMorningRoutine()
            if let previous = routine.history.first(where: { $0.id == runID && $0.finishedAt != nil }) {
                result = previous
                return
            }
            guard var run = routine.active, run.id == runID else { return }
            _ = try linkMorningTask(to: &run, at: at, resume: false)
            if run.finishedAt == nil {
                while run.current != nil { run.complete(now: at, skipped: true) }
            }
            let completedAt = run.finishedAt ?? max(at, run.startedAt, run.stepStartedAt, run.pausedAt ?? run.startedAt)
            run.finishedAt = completedAt
            try finishMorning(&run, in: &routine, at: completedAt)
            result = run
        }
        return result
    }

    /// 遷移を予約した後は、復帰・再描画・再起動で自動遷移を繰り返さない。
    /// 手動で持ち物を開く操作にはこのフラグを使わない。
    @discardableResult
    func consumeMorningBelongings(runID: String, at suppliedAt: EpochMs? = nil) throws -> MorningRun? {
        let at = suppliedAt ?? clock()
        var result: MorningRun?
        try store.transaction {
            var routine = try loadMorningRoutine()
            guard let index = routine.history.firstIndex(where: { $0.id == runID }),
                  routine.history[index].finishedAt != nil, routine.history[index].belongingsPending == true else { return }
            routine.history[index].belongingsPending = false
            routine.history[index].belongingsPresentedAt = at
            try writeMorningRoutine(routine)
            result = routine.history[index]
        }
        return result
    }

    /// deleteTask の同じ transaction から呼ぶ。削除後に工程操作が新しいタスクを復活させない。
    func cancelMorningForDeletedTask(id: String, at: EpochMs) throws {
        try store.transaction {
            var routine = try loadMorningRoutine()
            guard var run = routine.active,
                  run.taskID == id || (run.taskID == nil && task(id)?.actualStart == run.startedAt) else { return }
            if run.isPaused { run.resume(now: at) }
            run.taskID = id
            run.cancelledAt = at
            run.finishedAt = nil
            run.belongingsPending = false
            routine.history.removeAll { $0.id == run.id }
            routine.history.insert(run, at: 0)
            if routine.history.count > MorningRoutine.historyLimit { routine.history.removeLast(routine.history.count - MorningRoutine.historyLimit) }
            routine.active = nil
            try writeMorningRoutine(routine)
        }
    }

    /// 本人が削除を取り消したときだけ、同じ中断記録を復元する。削除中の時間は作業時間に加えない。
    @discardableResult
    func restoreMorningAfterTaskUndo(id: String, at suppliedAt: EpochMs? = nil) throws -> Bool {
        let at = suppliedAt ?? clock()
        var restored = false
        try store.transaction {
            var routine = try loadMorningRoutine()
            guard routine.active == nil, var task = task(id), task.specType == .morning,
                  task.status == .running || task.status == .paused,
                  let index = routine.history.firstIndex(where: { $0.taskID == id && $0.cancelledAt != nil }),
                  let cancelled = routine.history[index].cancelledAt else { return }
            var run = routine.history.remove(at: index)
            run.cancelledAt = nil
            run.pausedTotal += max(0, at - cancelled)
            run.stepPaused += max(0, at - cancelled)
            if task.status == .running {
                task = try writeMorningTransition(task, .pause, at: cancelled, runID: run.id)
                _ = try writeMorningTransition(task, .resume, at: at, runID: run.id)
                run.pausedAt = nil
            } else { run.pausedAt = at }
            routine.active = run
            try writeMorningRoutine(routine)
            restored = true
        }
        return restored
    }

    /// Repository.taskAction の共通入口から呼ぶ。関係のない朝やタスクは終了しない。
    @discardableResult
    func handleMorningTaskAction(_ task: MTTask, _ action: TaskAction, at: EpochMs) throws -> Bool {
        guard task.specType == .morning else { return false }
        if action == .start {
            _ = try beginMorning(taskID: task.id, at: at)
            return true
        }
        var routine = try loadMorningRoutine()
        let belongsToActive = routine.active?.taskID == task.id ||
            (routine.active?.taskID == nil && routine.active?.startedAt == task.actualStart && task.actualStart != nil)
        if action == .finish, belongsToActive, let id = routine.active?.id {
            _ = try completeMorning(runID: id, at: at)
            return true
        }
        if action == .resume, !belongsToActive {
            let run = try beginMorning(taskID: task.id, at: at)
            _ = try controlMorning(runID: run.id, action: .resume, at: at)
            return true
        }
        if belongsToActive, let id = routine.active?.id, action == .pause || action == .resume {
            _ = try controlMorning(runID: id, action: action == .pause ? .pause : .resume, at: at)
            return true
        }
        try store.transaction {
            guard var current = self.task(task.id) else { throw RepositoryError("朝のタスクが見つかりません") }
            routine = try loadMorningRoutine()
            switch action {
            case .finish:
                guard !current.isDone else { return }
                // 準備画面を開かずにタスクを完了した場合。工程の実測は作らない。
                if current.status == .notStarted { current = try writeMorningTransition(current, .start, at: at, runID: nil) }
                var run = MorningRun(id: newId(), startedAt: current.actualStart ?? at, steps: [], taskID: current.id)
                run.finishedAt = at
                try finishMorning(&run, in: &routine, at: at)
            case .undoFinish:
                if let index = routine.history.firstIndex(where: { $0.taskID == current.id && $0.finishedAt != nil }) {
                    guard routine.active == nil else { throw RepositoryError("現在の朝の準備を終えてから取り消してください") }
                    var run = routine.history.remove(at: index)
                    let ended = run.finishedAt ?? at
                    run.finishedAt = nil
                    run.belongingsPending = false
                    run.belongingsPresentedAt = nil
                    run.pausedTotal += max(0, at - ended)
                    run.pausedAt = at
                    var measured: EpochMs = 0
                    if !run.steps.isEmpty {
                        // まとめて完了したときに0秒のスキップになった工程は、まだの状態へ戻す
                        let untouched = run.records.reversed().prefix(while: { $0.skipped && $0.ms == 0 }).count
                        run.index = max(0, run.steps.count - 1 - untouched)
                        let currentID = run.steps[run.index].id
                        let reopened = Set(run.steps[run.index...].map(\.id))
                        // 戻った工程は、すでに計った分から続ける
                        measured = run.records.last(where: { $0.stepId == currentID })?.ms ?? 0
                        run.records.removeAll { reopened.contains($0.stepId) }
                    }
                    run.stepStartedAt = at - measured
                    run.stepPaused = 0
                    routine.active = run
                }
                _ = try writeMorningTransition(current, action, at: at, runID: routine.active?.id)
                try writeMorningRoutine(routine)
            case .undoStart:
                _ = try writeMorningTransition(current, action, at: at, runID: routine.active?.id)
                if routine.active?.taskID == current.id { routine.active = nil }
                try writeMorningRoutine(routine)
            default:
                _ = try writeMorningTransition(current, action, at: at, runID: nil)
            }
        }
        return true
    }
}

extension Repository {
    func startableMorningTask(_ id: String) throws -> MTTask {
        guard let task = task(id), task.specType == .morning, !task.isDone, !task.isCancelled, !task.isArchived else {
            throw RepositoryError("開始できる朝のタスクが見つかりません")
        }
        return task
    }

    func loadMorningRoutine() throws -> MorningRoutine {
        guard let json = settings().raw["iosMorning"], json != .null else { return .template() }
        do { return try json.decode(MorningRoutine.self) }
        catch { throw RepositoryError("朝の保存データを読み取れませんでした。元のデータを保持しています") }
    }

    func writeMorningRoutine(_ routine: MorningRoutine) throws {
        let json = try JSONValue.from(routine)
        var settings = settings()
        settings.raw = settings.raw.merging(.object(["iosMorning": json]))
        store.putSettings(settings.json)
    }

    @discardableResult
    func writeMorningTransition(_ task: MTTask, _ action: TaskAction, at: EpochMs, runID: String?) throws -> MTTask {
        let transition = try applyTaskAction(task, action, at: at)
        store.put(.task, id: task.id, json: transition.task.json)
        var detail: [String: JSONValue] = ["from": transition.from.rawValue.json, "to": transition.to.rawValue.json]
        if let runID { detail["morningRunID"] = runID.json }
        record(.task, task.id, op: "put", action: action.rawValue, detail: detail)
        return transition.task
    }

    func linkMorningTask(to run: inout MorningRun, requested: MTTask? = nil, at: EpochMs, resume: Bool = true) throws -> MTTask {
        var linked = run.taskID.flatMap { task($0) } ?? requested
        if linked == nil {
            let matches = tasks().filter { $0.specType == .morning && !$0.isDone && !$0.isCancelled && !$0.isArchived && $0.actualStart == run.startedAt }
            if matches.count == 1 { linked = matches.first }
        }
        if linked == nil {
            var task = MTTask.make(title: "朝の準備", now: at, id: newId())
            task.icon = "sun"
            task.extra = .object(["spec": .object(["type": "morning".json, "details": .object([:])])])
            task.plannedStart = run.startedAt
            let estimate = try loadMorningRoutine().forecast(run: run, now: run.startedAt)
            if let end = estimate.estimatedFinishAt, estimate.remainingMs > 0 { task.plannedEnd = end }
            store.put(.task, id: task.id, json: task.json)
            record(.task, task.id, op: "put", action: "create", detail: ["morningRunID": run.id.json])
            linked = task
        }
        guard var task = linked, task.specType == .morning else { throw RepositoryError("朝のタスクとの関連を確認してください") }
        guard !task.isDone, !task.isCancelled, !task.isArchived else { throw RepositoryError("この朝のタスクは終了しています") }
        run.taskID = task.id
        if task.status == .notStarted { task = try writeMorningTransition(task, .start, at: run.startedAt, runID: run.id) }
        if run.isPaused {
            if task.status == .running { task = try writeMorningTransition(task, .pause, at: run.pausedAt ?? at, runID: run.id) }
        } else if task.status == .paused && resume {
            task = try writeMorningTransition(task, .resume, at: at, runID: run.id)
        }
        return task
    }

    func finishMorning(_ run: inout MorningRun, in routine: inout MorningRoutine, at: EpochMs) throws {
        guard let taskID = run.taskID, let task = task(taskID) else { throw RepositoryError("朝のタスクが見つかりません") }
        guard !task.isDone else { throw RepositoryError("この朝の準備はすでに完了しています") }
        run.finishedAt = at
        run.belongingsPending = true
        run.belongingsPresentedAt = nil
        _ = try writeMorningTransition(task, .finish, at: at, runID: run.id)
        routine.history.removeAll { $0.id == run.id }
        routine.history.insert(run, at: 0)
        if routine.history.count > MorningRoutine.historyLimit { routine.history.removeLast(routine.history.count - MorningRoutine.historyLimit) }
        if routine.active?.id == run.id { routine.active = nil }
        try writeMorningRoutine(routine)
    }
}
