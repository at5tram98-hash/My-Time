import Foundation
import XCTest
@testable import MyTimeCore

final class MorningTransferTests: XCTestCase {
    var now: EpochMs = 1_800_000_000_000
    var store: FailingStore!
    var repo: Repository!
    let taskID = "9645d7c3-593d-458b-a2b0-be4662f88000"
    override func setUp() {
        store = FailingStore(); repo = Repository(store: store, clock: { [unowned self] in now })
        try? repo.ensureDefaults()
        try? repo.saveMorningConfiguration(MorningRoutine(steps: [
            MorningStep(id: "face", name: "洗顔", group: "", plannedMinutes: 4),
            MorningStep(id: "hair", name: "身支度", group: "", plannedMinutes: 5),
        ]))
        var task = MTTask.make(title: "朝の準備", now: now, id: taskID)
        task.extra = .object(["spec": .object(["type": "morning".json])])
        try? repo.saveTask(task, isNew: true)
    }
    func preview(_ fields: [String: JSONValue]) throws -> ChatGPTTransfer.Preview {
        let snapshot = ChatGPTTransfer.snapshot(repo, kinds: [.task], from: now - DAY, to: now + DAY)
        let revision = try XCTUnwrap(snapshot["task"]?.arrayValue?.first?["revision"])
        let input: JSONValue = .object(["format": "my-time-changes-v1".json, "changes": .array([
            .object(["kind": "task".json, "action": "edit".json, "id": taskID.json, "revision": revision, "fields": .object(fields)]),
        ])])
        return try ChatGPTTransfer.preview(input.data, in: repo)
    }

    func testMorningImportStartsAndFinishesLinkedRunAtApprovalTime() throws {
        let start = try preview(["taskAction": "start".json, "notes": "今日の準備".json])
        XCTAssertNil(repo.morningRoutine().active, "確認だけでは開始しない")
        XCTAssertEqual(repo.task(taskID)?.status, .notStarted)
        now += MINUTE
        try ChatGPTTransfer.apply(start, to: repo)
        let run = try XCTUnwrap(repo.morningRoutine().active)
        XCTAssertEqual(run.taskID, taskID); XCTAssertEqual(run.startedAt, now)
        XCTAssertEqual(repo.task(taskID)?.actualStart, now)
        XCTAssertEqual(repo.task(taskID)?.notes, "今日の準備")
        let finish = try preview(["taskAction": "finish".json, "progress": .number(1)])
        now += 9 * MINUTE
        try ChatGPTTransfer.apply(finish, to: repo)
        XCTAssertEqual(repo.task(taskID)?.actualEnd, now)
        XCTAssertEqual(repo.morningRoutine().history.first?.finishedAt, now)
        XCTAssertNil(repo.morningRoutine().active)
        XCTAssertEqual(repo.task(taskID)?.manualProgress?.value, 1)
        XCTAssertThrowsError(try ChatGPTTransfer.apply(finish, to: repo))
        XCTAssertEqual(repo.morningRoutine().history.count, 1)
    }

    func testMorningImportRejectsAChangedPreparationEvenWhenTaskRecordIsUnchanged() throws {
        let run = try repo.beginMorning(taskID: taskID, at: now)
        let finish = try preview(["taskAction": "finish".json])
        let taskBefore = repo.task(taskID)?.json
        now += MINUTE
        try repo.advanceMorning(runID: run.id, expectedStepID: "face", at: now)
        XCTAssertEqual(repo.task(taskID)?.json, taskBefore)
        XCTAssertThrowsError(try ChatGPTTransfer.apply(finish, to: repo))
        XCTAssertEqual(repo.morningRoutine().active?.index, 1)
        XCTAssertEqual(repo.task(taskID)?.status, .running)
    }

    func testMorningImportSaveFailureRollsBackFieldsTaskAndRunTogether() throws {
        let start = try preview(["taskAction": "start".json, "title": "変更した朝".json])
        store.fail = true
        XCTAssertThrowsError(try ChatGPTTransfer.apply(start, to: repo))
        XCTAssertEqual(repo.task(taskID)?.title, "朝の準備")
        XCTAssertEqual(repo.task(taskID)?.status, .notStarted)
        XCTAssertNil(repo.morningRoutine().active)
    }

    func testOrdinaryMorningEditDoesNotStartOrFinishPreparation() throws {
        try ChatGPTTransfer.apply(preview(["title": "朝の支度".json]), to: repo)
        XCTAssertNil(repo.morningRoutine().active)
        XCTAssertEqual(repo.task(taskID)?.status, .notStarted)
        XCTAssertEqual(repo.task(taskID)?.title, "朝の支度")
    }
}
