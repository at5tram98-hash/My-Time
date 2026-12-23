import XCTest
@testable import MyTimeCore

final class MorningLifecycleTests: XCTestCase {
    var now: EpochMs = 10 * HOUR
    var store: FailingStore!
    var repo: Repository!
    let steps = [MorningStep(id: "face", name: "洗顔", group: "顔", plannedMinutes: 4),
                 MorningStep(id: "clothes", name: "着替え", group: "支度", plannedMinutes: 5)]
    override func setUp() {
        store = FailingStore(); repo = Repository(store: store, clock: { [unowned self] in now })
        try? repo.saveMorningConfiguration(MorningRoutine(steps: steps))
    }
    @discardableResult func task(_ id: String) throws -> MTTask {
        var task = MTTask.make(title: "朝の準備", now: now, id: id)
        task.plannedStart = now; task.plannedEnd = now + 9 * MINUTE
        task.extra = .object(["spec": .object(["type": "morning".json])])
        try repo.saveTask(task, isNew: true); return task
    }
    func complete(_ run: MorningRun) throws -> MorningRun {
        now += 4 * MINUTE
        try repo.advanceMorning(runID: run.id, expectedStepID: "face", at: now)
        now += 5 * MINUTE
        return try XCTUnwrap(repo.advanceMorning(runID: run.id, expectedStepID: "clothes", at: now))
    }

    func testMR04OneLinkedTaskSameFinishAndOneHandoffAcrossReload() throws {
        try task("linked")
        var other = try task("unrelated")
        other = try applyTaskAction(other, .start, at: now - HOUR).task
        try repo.saveTask(other, isNew: false)
        let run = try repo.beginMorning(taskID: "linked", at: now)
        XCTAssertEqual(run.taskID, "linked"); XCTAssertEqual(repo.task("linked")?.actualStart, run.startedAt)
        XCTAssertEqual(try repo.beginMorning(taskID: "linked", at: now + 1).id, run.id)
        let finished = try complete(run)
        XCTAssertEqual(repo.task("linked")?.actualEnd, finished.finishedAt)
        XCTAssertEqual(repo.task("linked")?.status, .done)
        XCTAssertEqual(repo.task("unrelated")?.status, .running, "無関係な朝をまとめて終えない")
        XCTAssertNil(repo.morningRoutine().active); XCTAssertEqual(repo.morningRoutine().history.count, 1)
        let logs = store.logs().count
        XCTAssertNil(try repo.advanceMorning(runID: run.id, expectedStepID: "clothes", at: now + MINUTE))
        XCTAssertEqual(try repo.completeMorning(runID: run.id, at: now + MINUTE)?.finishedAt, finished.finishedAt)
        XCTAssertEqual(store.logs().count, logs)
        let restored = Repository(store: store, clock: { self.now })
        XCTAssertNotNil(try restored.consumeMorningBelongings(runID: run.id))
        XCTAssertNil(try restored.consumeMorningBelongings(runID: run.id))
        XCTAssertEqual(repo.task("linked")?.actualEnd, finished.finishedAt, "持ち物への遷移で準備実績を延ばさない")
    }

    func testStaleStepTapDoesNotCompleteTheFollowingStep() throws {
        try task("linked"); let run = try repo.beginMorning(taskID: "linked", at: now)
        now += MINUTE
        XCTAssertNotNil(try repo.advanceMorning(runID: run.id, expectedStepID: "face", at: now))
        XCTAssertNil(try repo.advanceMorning(runID: run.id, expectedStepID: "face", at: now + 1))
        XCTAssertEqual(repo.morningRoutine().active?.index, 1)
        XCTAssertEqual(repo.task("linked")?.status, .running)
    }

    func testSelectedStepsStartInTemplateOrderWithoutRewritingTheTemplate() throws {
        var configured = steps
        configured.append(.init(id: "off", name: "任意", group: "その他", plannedMinutes: 2, enabled: false))
        try repo.saveMorningConfiguration(MorningRoutine(steps: configured))
        XCTAssertThrowsError(try repo.beginMorning(stepIDs: []))
        XCTAssertThrowsError(try repo.beginMorning(stepIDs: ["off"]))
        XCTAssertTrue(repo.tasks().isEmpty)
        let run = try repo.beginMorning(stepIDs: ["clothes"])
        XCTAssertEqual(run.steps.map(\.id), ["clothes"])
        XCTAssertEqual(repo.morningRoutine().steps, configured)
        XCTAssertEqual(repo.task(try XCTUnwrap(run.taskID))?.plannedEnd, now + 5 * MINUTE)
        XCTAssertThrowsError(try repo.beginMorning(stepIDs: ["face"]))
        XCTAssertEqual(try repo.beginMorning(stepIDs: ["clothes"]).id, run.id)
        let complete = try XCTUnwrap(repo.advanceMorning(runID: run.id, expectedStepID: "clothes", at: now + MINUTE))
        XCTAssertEqual(complete.measuredCount, 1)
        XCTAssertEqual(complete.skippedCount, 0)
        XCTAssertEqual(try repo.beginMorning(stepIDs: ["clothes", "face"], at: now + 2 * MINUTE).steps.map(\.id), ["face", "clothes"])
    }

    func testCancelledMorningIsNeverLinkedByAutomaticStart() throws {
        var cancelled = try task("cancelled")
        cancelled.extra = (cancelled.extra ?? .object([:])).merging(.object(["cancelled": .bool(true)]))
        try repo.saveTask(cancelled, isNew: false)
        XCTAssertThrowsError(try repo.beginMorning(taskID: cancelled.id))
        let active = try repo.beginMorning()
        XCTAssertNotEqual(active.taskID, cancelled.id)
        XCTAssertThrowsError(try repo.beginMorning(taskID: cancelled.id))
        XCTAssertEqual(repo.task(cancelled.id)?.status, .notStarted)
    }

    func testRunTimeRemainsOrderedWhenDeviceClockMovesBackward() throws {
        let run = try repo.beginMorning(stepIDs: ["clothes"])
        let finished = try XCTUnwrap(repo.advanceMorning(runID: run.id, expectedStepID: "clothes", at: now - 5 * MINUTE))
        XCTAssertEqual(finished.finishedAt, now)
        XCTAssertEqual(finished.records.first?.ms, 0)
        XCTAssertEqual(repo.task(try XCTUnwrap(run.taskID))?.actualEnd, now)
    }

    func testComparisonUsesOnlyPriorFullyMeasuredRunsWithTheSameSteps() {
        func run(_ id: String, _ start: EpochMs, _ duration: EpochMs, steps: [MorningStep], skipped: Bool = false) -> MorningRun {
            var run = MorningRun(id: id, startedAt: start, steps: steps)
            while run.finishedAt == nil { run.complete(now: start + duration, skipped: skipped) }
            return run
        }
        let selected = [steps[0]]
        let short = run("short", 0, 2 * MINUTE, steps: selected)
        let long = run("long", DAY, 6 * MINUTE, steps: selected)
        let skipped = run("skipped", 2 * DAY, MINUTE, steps: selected, skipped: true)
        let different = run("different", 3 * DAY, MINUTE, steps: steps)
        let current = run("current", 4 * DAY, 5 * MINUTE, steps: selected)
        let future = run("future", 5 * DAY, MINUTE, steps: selected)
        let routine = MorningRoutine(steps: steps, history: [future, current, different, skipped, long, short])
        XCTAssertEqual(routine.comparableMedian(for: current), 4 * MINUTE)
        XCTAssertNil(routine.comparableMedian(for: skipped))
        XCTAssertNil(MorningRoutine(steps: steps, history: [short]).comparableMedian(for: current))
    }

    func testForecastDoesNotInventEndTimeFromInvalidDurationOrClock() {
        let zero = MorningRoutine(steps: [.init(name: "零", group: "顔", plannedMinutes: 0)])
        XCTAssertEqual(zero.estimate().unknown, 1)
        XCTAssertNil(zero.forecast(now: 0).estimatedFinishAt)
        let large = MorningRoutine(steps: [.init(name: "長い", group: "顔", plannedMinutes: Int.max)])
        XCTAssertEqual(large.estimate().minutes, 1_440)
        XCTAssertNil(large.forecast(now: .max - MINUTE).estimatedFinishAt)
        XCTAssertNil(MorningAlarm(hour: 38, minute: 99).next(after: now))
    }

    func testDT01FinalSaveFailureRollsBackTaskRunAndPendingHandoff() throws {
        try task("linked"); let run = try repo.beginMorning(taskID: "linked", at: now)
        now += 4 * MINUTE; try repo.advanceMorning(runID: run.id, expectedStepID: "face", at: now)
        let before = repo.task("linked")?.json
        let logs = store.logs().count
        store.fail = true; now += 5 * MINUTE
        XCTAssertThrowsError(try repo.advanceMorning(runID: run.id, expectedStepID: "clothes", at: now))
        XCTAssertEqual(repo.task("linked")?.json, before)
        XCTAssertEqual(repo.morningRoutine().active?.index, 1)
        XCTAssertNil(repo.morningRoutine().active?.finishedAt)
        XCTAssertTrue(repo.morningRoutine().history.isEmpty)
        XCTAssertEqual(store.logs().count, logs)
        store.fail = false
        let finished = try XCTUnwrap(repo.advanceMorning(runID: run.id, expectedStepID: "clothes", at: now))
        XCTAssertEqual(finished.finishedAt, repo.task("linked")?.actualEnd)
    }

    func testFailedStartNeverLeavesOneHalfRunning() throws {
        try task("linked"); store.fail = true
        XCTAssertThrowsError(try repo.beginMorning(taskID: "linked", at: now))
        XCTAssertNil(repo.morningRoutine().active)
        XCTAssertEqual(repo.task("linked")?.status, .notStarted)
        XCTAssertNil(repo.task("linked")?.actualStart)
    }

    func testGenericTaskButtonsAndProgressCompletionUseSameLifecycle() throws {
        try task("linked")
        try repo.taskAction("linked", .start)
        let run = try XCTUnwrap(repo.morningRoutine().active)
        XCTAssertEqual(run.taskID, "linked")
        now += MINUTE; try repo.taskAction("linked", .pause)
        XCTAssertEqual(repo.morningRoutine().active?.pausedAt, now)
        now += 2 * MINUTE; try repo.taskAction("linked", .resume)
        XCTAssertNil(repo.morningRoutine().active?.pausedAt)
        now += MINUTE; try repo.completeFromProgress("linked")
        XCTAssertEqual(repo.morningRoutine().history.first?.finishedAt, now)
        XCTAssertEqual(repo.task("linked")?.actualEnd, now)
        XCTAssertTrue(repo.morningRoutine().history.first?.records.allSatisfy(\.skipped) == true,
                      "タスクからの完了で工程の実測を捏造しない")
    }

    func testCompletingAPausedStepResumesTheLinkedTaskToo() throws {
        try task("linked"); let run = try repo.beginMorning(taskID: "linked", at: now)
        now += MINUTE; try repo.controlMorning(runID: run.id, action: .pause, at: now)
        now += MINUTE; try repo.advanceMorning(runID: run.id, expectedStepID: "face", at: now)
        XCTAssertNil(repo.morningRoutine().active?.pausedAt)
        XCTAssertEqual(repo.task("linked")?.status, .running)
        XCTAssertEqual(repo.task("linked")?.intervals.last?.start, now)
    }

    func testUndoFinishedMorningRestoresPausedRunAndClearsActualEnd() throws {
        try task("linked"); let run = try repo.beginMorning(taskID: "linked", at: now)
        let finished = try complete(run)
        now += HOUR; try repo.taskAction("linked", .undoFinish)
        XCTAssertEqual(repo.morningRoutine().active?.id, finished.id)
        XCTAssertNil(repo.morningRoutine().active?.finishedAt)
        XCTAssertEqual(repo.morningRoutine().active?.pausedAt, now)
        XCTAssertEqual(repo.task("linked")?.status, .paused)
        XCTAssertNil(repo.task("linked")?.actualEnd)
        XCTAssertTrue(repo.morningRoutine().history.isEmpty)
    }

    func testUndoOfEarlyFinishReturnsToTheInterruptedStep() throws {
        try task("linked"); _ = try repo.beginMorning(taskID: "linked", at: now)
        now += 3 * MINUTE; try repo.taskAction("linked", .finish)
        now += HOUR; try repo.taskAction("linked", .undoFinish)
        let run = try XCTUnwrap(repo.morningRoutine().active)
        XCTAssertEqual(run.index, 0, "最後の工程へ飛ばない")
        XCTAssertTrue(run.records.isEmpty)
        XCTAssertEqual(now - run.stepStartedAt, 3 * MINUTE, "計った時間は残る")
    }

    func testConfigurationEditCannotOverwriteActiveRunFromAnOldSnapshot() throws {
        var draft = repo.morningRoutine()
        try task("linked"); let run = try repo.beginMorning(taskID: "linked", at: now)
        draft.steps.append(MorningStep(id: "new", name: "追加", group: "", plannedMinutes: 2))
        try repo.saveMorningConfiguration(draft)
        XCTAssertEqual(repo.morningRoutine().active?.id, run.id)
        XCTAssertEqual(repo.morningRoutine().active?.steps.count, 2, "実行中は開始時の工程スナップショットを維持")
        XCTAssertEqual(repo.morningRoutine().steps.count, 3)
    }

    func testLegacyRunDecodesWithoutLinkAndOnlyMatchingTaskIsAdopted() throws {
        var task = try task("legacy")
        task = try applyTaskAction(task, .start, at: now).task; try repo.saveTask(task, isNew: false)
        var routine = MorningRoutine(steps: steps, active: MorningRun(id: "old-run", startedAt: now, steps: steps))
        var json = try JSONValue.from(routine)
        var active = json["active"]!.objectValue!
        active.removeValue(forKey: "taskID"); active.removeValue(forKey: "belongingsPending"); active.removeValue(forKey: "belongingsPresentedAt")
        json = json.merging(.object(["active": .object(active)]))
        routine = try json.decode(MorningRoutine.self)
        XCTAssertNil(routine.active?.taskID)
        repo.updateSettings { $0.raw = $0.raw.merging(.object(["iosMorning": json])) }
        now += MINUTE
        try repo.advanceMorning(runID: "old-run", expectedStepID: "face", at: now)
        XCTAssertEqual(repo.morningRoutine().active?.taskID, "legacy")
        XCTAssertEqual(repo.tasks().count, 1)
    }

    func testZeroStepMorningCanBeExplicitlyCompletedWithoutSpinning() throws {
        try repo.saveMorningConfiguration(MorningRoutine(steps: [])); try task("empty")
        let run = try repo.beginMorning(taskID: "empty", at: now)
        XCTAssertNil(run.finishedAt)
        let finished = try XCTUnwrap(repo.completeMorning(runID: run.id, at: now))
        XCTAssertEqual(finished.finishedAt, now); XCTAssertTrue(finished.records.isEmpty)
        XCTAssertEqual(repo.task("empty")?.actualEnd, now)
    }

    func testLegacyFinishedActiveKeepsItsRecordedFinishWithoutLooping() throws {
        try task("linked")
        var run = try repo.beginMorning(taskID: "linked", at: now)
        let recordedFinish = now + 9 * MINUTE
        run.finishedAt = recordedFinish // 旧版で index 更新が不完全なまま保存されたケース
        var routine = repo.morningRoutine(); routine.active = run
        let json = try JSONValue.from(routine)
        repo.updateSettings { $0.raw = $0.raw.merging(.object(["iosMorning": json])) }
        now += HOUR
        XCTAssertEqual(try repo.completeMorning(runID: run.id, at: now)?.finishedAt, recordedFinish)
        XCTAssertEqual(repo.task("linked")?.actualEnd, recordedFinish)
    }

    func testUnreadableMorningDataIsNotOverwrittenByStarting() throws {
        repo.updateSettings { $0.raw = $0.raw.merging(.object(["iosMorning": "unreadable".json])) }
        XCTAssertThrowsError(try repo.beginMorning(at: now))
        XCTAssertEqual(repo.settings().raw["iosMorning"], "unreadable".json)
        XCTAssertTrue(repo.tasks().isEmpty)
    }

    func testDeletingLinkedTaskInterruptsWithoutCompletionOrResurrection() throws {
        try task("linked"); let run = try repo.beginMorning(taskID: "linked", at: now)
        now += MINUTE
        try repo.deleteTask("linked")
        XCTAssertNil(repo.morningRoutine().active)
        XCTAssertEqual(repo.morningRoutine().history.first?.cancelledAt, now)
        XCTAssertNil(repo.morningRoutine().history.first?.finishedAt)
        XCTAssertNil(try repo.advanceMorning(runID: run.id, expectedStepID: "face", at: now + MINUTE))
        XCTAssertNil(repo.task("linked"))
    }

    func testExplicitDeleteUndoRestoresSameRunWithoutCountingDeletedTime() throws {
        try task("linked"); let run = try repo.beginMorning(taskID: "linked", at: now)
        now += MINUTE
        let snapshot = try XCTUnwrap(repo.task("linked"))
        try repo.deleteTask("linked")
        now += 5 * MINUTE
        try repo.store.transaction {
            try repo.saveTask(snapshot, isNew: true)
            XCTAssertTrue(try repo.restoreMorningAfterTaskUndo(id: snapshot.id, at: now))
        }
        XCTAssertEqual(repo.morningRoutine().active?.id, run.id)
        XCTAssertEqual(repo.morningRoutine().active?.elapsed(now: now), MINUTE)
        XCTAssertEqual(workedMs(try XCTUnwrap(repo.task("linked")), at: now), MINUTE)
        XCTAssertTrue(repo.morningRoutine().history.isEmpty)
    }
}
