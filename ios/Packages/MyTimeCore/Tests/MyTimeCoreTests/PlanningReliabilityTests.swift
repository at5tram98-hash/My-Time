import Foundation
import XCTest
@testable import MyTimeCore

final class PlanningReliabilityTests: XCTestCase {
    private let time = DomainTime(timeZone: TimeZone(identifier: "Asia/Tokyo")!)
    private let now: EpochMs = 1_796_774_400_000
    private var day: EpochMs { time.startOfDay(now) }

    private func at(_ hour: Int, _ minute: Int = 0, dayOffset: Int = 0) -> EpochMs {
        time.at(day: time.addDays(day, dayOffset), hour: hour, minute: minute)
    }

    private func task(_ id: String, _ start: EpochMs, _ end: EpochMs) -> MTTask {
        var task = MTTask.make(title: id, now: day, id: id)
        task.plannedStart = start
        task.plannedEnd = end
        return task
    }

    private func event(_ id: String, _ start: EpochMs, _ end: EpochMs, calendar: String = MTCalendar.selfId) -> MTEvent {
        MTEvent.make(title: id, calendarId: calendar, start: start, end: end, now: day, id: id)
    }

    func testFreeSlotsRoundsUpAfterBusyBlocksAndIgnoresInvertedIntervals() {
        let blocked = [TimeSlot(start: at(7), end: at(7, 10)), TimeSlot(start: at(8), end: at(7, 30))]
        let slots = freeSlots(day: day, busy: blocked, opts: .init(fromHour: 7, toHour: 9), after: at(7), time: time)
        XCTAssertEqual(slots, [TimeSlot(start: at(7, 15), end: at(9))])
    }

    func testEmptyOrInvalidPlanningSettingsDoNotProduceSlots() {
        XCTAssertTrue(freeSlots(day: day, busy: [], opts: .init(stepMin: 0), time: time).isEmpty)
        XCTAssertTrue(freeSlots(day: day, busy: [], opts: .init(fromHour: 15, toHour: 10), time: time).isEmpty)
        XCTAssertTrue(findSlots(minutes: 0, busy: [], from: at(7), until: at(8), time: time).isEmpty)
        XCTAssertTrue(findSlots(minutes: 15, busy: [], from: at(8), until: at(7), time: time).isEmpty)
    }

    func testSearchCanReturnAFiveMinuteSlot() {
        let from = at(9)
        let to = at(9, 5)
        XCTAssertEqual(findSlots(minutes: 5, busy: [], from: from, until: to, time: time),
                       [TimeSlot(start: from, end: to)])
    }

    func testPostponingOutsideActivityHoursUsesFirstValidSlot() throws {
        let item = task("課題", at(23), at(24))
        let tomorrow = try XCTUnwrap(postponeOptions(item, busy: [], now: at(23), opts: .init(fromHour: 8, toHour: 20),
                                                     time: time).first { $0.id.hasSuffix(":tomorrow") })
        XCTAssertEqual(tomorrow.changes.first?.after.start, at(8, dayOffset: 1))
    }

    func testPostponingDoesNotMoveCancelledOrAlreadyStartedTasks() throws {
        var item = task("課題", at(8), at(9))
        item.extra = .object(["cancelled": .bool(true)])
        XCTAssertTrue(postponeOptions(item, busy: [], now: at(10), time: time).isEmpty)
        item.extra = nil
        item.status = .running
        XCTAssertTrue(postponeOptions(item, busy: [], now: at(10), time: time).isEmpty)
    }

    func testReplanAvoidsFutureTaskAndDoesNotTouchFixedTasks() {
        let late = task("過ぎた", at(8), at(9))
        let future = task("決まっている", at(10), at(11))
        var fixed = task("固定", at(8), at(9))
        fixed.extra = .object(["fixed": .bool(true)])
        let proposal = replanDay(day, events: [], tasks: [late, future, fixed], subtasks: [],
                                 now: at(10), time: time)
        XCTAssertEqual(proposal.changes.map(\.id), [late.id])
        XCTAssertEqual(proposal.changes.first?.after.start, at(11))
    }

    func testReplanKeepsSeparateCalendarsAndNeverSuggestsPastTimes() {
        let other = event("みおの予定", at(10), at(12), calendar: MTCalendar.mioId)
        let own = task("自分のタスク", at(8), at(9))
        let occurrences = expandAll([other], from: day, to: at(24), time: time)
        let proposal = replanDay(day, events: occurrences, tasks: [own], subtasks: [], now: at(10), time: time)
        XCTAssertEqual(proposal.changes.first?.after.start, at(10))
        let expired = replanDay(day, events: occurrences, tasks: [own], subtasks: [],
                                now: at(12, dayOffset: 2), time: time)
        XCTAssertTrue(expired.changes.isEmpty)
        XCTAssertTrue(expired.alternatives.isEmpty)
    }

    func testPlanningDoesNotReportOverlapAcrossCalendars() {
        let own = event("授業", at(10), at(11))
        let other = event("授業", at(10), at(11), calendar: MTCalendar.mioId)
        let occurrences = expandAll([own, other], from: day, to: at(24), time: time)
        let issues = detectIssues(events: occurrences, tasks: [], subtasks: [], now: at(7), from: day, to: at(24), time: time)
        XCTAssertFalse(issues.contains { $0.kind == .overlap || $0.kind == .duplicate })
    }

    func testPlanShowsTravelOverThreeHoursWhenThereIsNotEnoughTime() {
        let prior = event("前の予定", at(8), at(9))
        var next = event("次の予定", at(13), at(14))
        next.extra = .object(["place": .object(["name": "会場".json]), "travelMinutes": .number(260)])
        let occurrences = expandAll([prior, next], from: day, to: at(24), time: time)
        let issues = detectIssues(events: occurrences, tasks: [], subtasks: [], now: at(7), from: day, to: at(24), time: time)
        XCTAssertTrue(issues.contains { $0.kind == .travel && $0.severity == .alert })
    }

    func testPlanShowsOverlapDuringTravelAndLeavesFixedTasksInPlace() throws {
        var appointment = event("通学先", at(11), at(12))
        appointment.extra = .object(["place": .object(["name": "会場".json]), "travelMinutes": .number(45)])
        var fixed = task("固定の作業", at(10, 30), at(10, 50))
        fixed.extra = .object(["fixed": .bool(true)])
        let events = expandAll([appointment], from: day, to: at(24), time: time)
        let issues = detectIssues(events: events, tasks: [fixed], subtasks: [], now: at(7), from: day, to: at(24), time: time)
        let issue = try XCTUnwrap(issues.first { $0.id == "tovl:\(fixed.id)" })
        XCTAssertTrue(issue.title.contains("移動時間"))
        XCTAssertEqual(issue.eventIds, [appointment.id])
        XCTAssertTrue(issue.proposals.isEmpty)
    }

    func testPlanSuggestsMovingTheLaterTaskInItsOwnCalendar() throws {
        let early = task("early", at(9), at(11))
        let late = task("late", at(10, 30), at(11, 30))
        var other = task("other", at(10), at(12))
        other.calendarId = MTCalendar.mioId
        let issues = detectIssues(events: [], tasks: [early, other, late], subtasks: [], now: at(8), from: day, to: at(24), time: time)
        let taskIssues = issues.filter { $0.kind == .overlap }
        let issue = try XCTUnwrap(taskIssues.first)
        XCTAssertEqual(taskIssues.count, 1)
        XCTAssertEqual(issue.taskIds, [early.id, late.id])
        XCTAssertEqual(issue.proposals.first?.changes.first?.id, late.id)
        XCTAssertTrue(issue.proposals.allSatisfy { $0.changes.allSatisfy { $0.id != other.id } })
    }

    func testPlanChecksTravelFromAnAppointmentThatEndedTheNightBefore() {
        let previous = event("late-night", at(23, 30, dayOffset: -1), at(23, 55, dayOffset: -1))
        var next = event("early-morning", at(0, 20), at(1))
        next.extra = .object(["place": .object(["name": "会場".json]), "travelMinutes": .number(35)])
        let events = expandAll([next, previous], from: at(22, dayOffset: -1), to: at(24), time: time)
        let issues = detectIssues(events: events, tasks: [], subtasks: [], now: day, from: day, to: at(24), time: time)
        XCTAssertEqual(issues.first { $0.kind == .travel }?.eventIds, [previous.id, next.id])
    }

    func testPlanHonorsDeadlineRangeAndReviewsLoadForTheSelectedCalendar() {
        var dueOutside = task("outside", at(12), at(12, 5))
        dueOutside.estimateMinutes = 600
        dueOutside.special = "assignment"
        dueOutside.assignment = .object(["deadline": at(1, dayOffset: 1).json])
        let other = event("other", at(7), at(22), calendar: MTCalendar.mioId)
        let myEvent = event("mine", at(10), at(11))
        let events = expandAll([other, myEvent], from: day, to: at(24), time: time)
        let issues = detectIssues(events: events, tasks: [dueOutside], subtasks: [], now: at(7), from: day, to: at(24), time: time)
        XCTAssertFalse(issues.contains { $0.kind == .deadline || $0.kind == .unplanned })
        XCTAssertEqual(issues.filter { $0.kind == .overload }.map(\.id), ["load:\(day):\(MTCalendar.mioId)"])
    }

    func testStaleProposalLeavesAllTasksAsTheyAre() throws {
        let repo = Repository(store: InMemoryStore(), clock: { self.day })
        let first = task("first", at(8), at(9))
        var second = task("second", at(9), at(10))
        try repo.saveTask(first, isNew: true)
        try repo.saveTask(second, isNew: true)
        let plan = Proposal(id: "plan", title: "組み直し", reason: "", changes: [
            taskChange(first, at(10), at(11)), taskChange(second, at(11), at(12)),
        ])
        second.plannedStart = at(12)
        second.plannedEnd = at(13)
        try repo.saveTask(second, isNew: false)
        let history = repo.history().count
        XCTAssertThrowsError(try repo.applyProposal(plan))
        XCTAssertEqual(repo.task(first.id)?.plannedStart, at(8))
        XCTAssertEqual(repo.task(second.id)?.plannedStart, at(12))
        XCTAssertEqual(repo.history().count, history)
    }

    func testProposalRejectsAStartedTaskOrReassignedCalendarEvenAtTheSameTime() throws {
        let repo = Repository(store: InMemoryStore(), clock: { self.day })
        let first = task("first", at(8), at(9))
        var second = task("second", at(9), at(10))
        let proposal = Proposal(id: "manual", title: "移す", reason: "", changes: [
            taskChange(first, at(12), at(13)), taskChange(second, at(13), at(14)),
        ])
        try repo.saveTask(first, isNew: true)
        try repo.saveTask(second, isNew: true)

        second.status = .running
        try repo.saveTask(second, isNew: false)
        XCTAssertThrowsError(try repo.applyProposal(proposal))
        XCTAssertEqual(repo.task(first.id)?.plannedStart, at(8))

        second.status = .notStarted
        second.calendarId = MTCalendar.mioId
        try repo.saveTask(second, isNew: false)
        XCTAssertThrowsError(try repo.applyProposal(proposal))
        XCTAssertEqual(repo.task(first.id)?.plannedStart, at(8))
        XCTAssertEqual(repo.task(second.id)?.calendarId, MTCalendar.mioId)
    }

    func testOutOfRangeShiftDoesNotProducePartialChanges() {
        let basic = shiftProposal(entity: .event, id: "event", title: "予定", start: at(9), end: at(10),
                                  deltaMin: .max, tasks: [], busy: [])
        XCTAssertTrue(basic.changes.isEmpty)
        var prep = task("prep", .max - HOUR, .max - MINUTE)
        prep.sourceEventId = "event"
        let withPrep = shiftProposal(entity: .event, id: "event", title: "予定", start: at(9), end: at(10),
                                     deltaMin: 15, tasks: [prep], busy: [])
        XCTAssertTrue(withPrep.changes.isEmpty)
    }

    func testSessionOrderFollowsHighestExistingOrderAndUndoDoesNotDeleteEditedSession() throws {
        let repo = Repository(store: InMemoryStore(), clock: { self.day })
        let item = task("課題", at(8), at(9))
        try repo.saveTask(item, isNew: true)
        let existing = MTSubtask.make(taskId: item.id, title: "前の作業", order: 10, now: day)
        repo.store.put(.subtask, id: existing.id, json: existing.json)
        let plan = Proposal(id: "sessions", title: "作業枠", reason: "", changes: [], sessions: [
            NewSession(taskId: item.id, title: "作業1", start: at(10), end: at(11)),
            NewSession(taskId: item.id, title: "作業2", start: at(13), end: at(14)),
        ])
        let undo = try repo.applyProposal(plan)
        XCTAssertEqual(repo.subtasks().map(\.order), [10, 11, 12])
        var edited = try XCTUnwrap(repo.subtasks().last)
        edited.title = "変更した作業"
        repo.store.put(.subtask, id: edited.id, json: edited.json)
        XCTAssertThrowsError(try repo.undoProposal(undo))
        XCTAssertEqual(repo.subtasks().map(\.title), ["前の作業", "作業1", "変更した作業"])
    }

    func testProposalRejectsInvalidOrDuplicateUpdates() throws {
        let repo = Repository(store: InMemoryStore(), clock: { self.day })
        let item = task("課題", at(8), at(9))
        try repo.saveTask(item, isNew: true)
        let valid = taskChange(item, at(10), at(11))
        XCTAssertThrowsError(try repo.applyProposal(Proposal(id: "duplicate", title: "", reason: "", changes: [valid, valid])))
        let invalid = taskChange(item, at(12), at(11))
        XCTAssertThrowsError(try repo.applyProposal(Proposal(id: "invalid", title: "", reason: "", changes: [invalid])))
        XCTAssertEqual(repo.task(item.id)?.plannedStart, at(8))
    }
}
