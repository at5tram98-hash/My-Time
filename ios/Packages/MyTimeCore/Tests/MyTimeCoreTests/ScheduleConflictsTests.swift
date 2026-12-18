import XCTest
@testable import MyTimeCore

final class ScheduleConflictsTests: XCTestCase {
    private let base: EpochMs = 1_800_000_000_000

    func testFindsEventsAndTasksButNotTouchingDoneOrSelf() {
        let e1 = MTEvent.make(title: "授業", calendarId: MTCalendar.selfId, start: base, end: base + HOUR, now: base, id: "e1")
        let e2 = MTEvent.make(title: "接する", calendarId: MTCalendar.selfId, start: base + 2 * HOUR, end: base + 3 * HOUR, now: base, id: "e2")
        let occ = [e1, e2].map { EventOccurrence(id: $0.id, masterId: $0.id, originalStart: nil, event: $0, start: $0.start, end: $0.end, title: $0.title) }
        var t1 = MTTask.make(title: "課題", now: base, id: "t1"); t1.plannedStart = base + 30 * MINUTE; t1.plannedEnd = base + 90 * MINUTE
        var t2 = MTTask.make(title: "済み", now: base, id: "t2"); t2.plannedStart = base; t2.plannedEnd = base + HOUR; t2.status = .done
        let xs = ScheduleConflicts.find(start: base + 45 * MINUTE, end: base + 2 * HOUR, events: occ, tasks: [t1, t2])
        XCTAssertEqual(xs.map(\.title), ["授業", "課題"])
        XCTAssertEqual(ScheduleConflicts.find(start: base + 45 * MINUTE, end: base + 2 * HOUR, events: occ, tasks: [t1], excludingEvent: "e1", excludingTask: "t1"), [])
        XCTAssertEqual(ScheduleConflicts.summary(xs, time: DomainTime()), "授業ほか1件と重なり")
    }

    /// 計画の注意：終わった予定どうしの重なり（昨日）は出さない。これからの重なりは出す
    func testPlanIssuesSkipFinishedOverlaps() {
        let mk = { (id: String, s: EpochMs, e: EpochMs) -> EventOccurrence in
            let ev = MTEvent.make(title: id, calendarId: MTCalendar.selfId, start: s, end: e, now: self.base, id: id)
            return EventOccurrence(id: id, masterId: id, originalStart: nil, event: ev, start: s, end: e, title: id)
        }
        let now = base
        let past = [mk("昨日A", now - 20 * HOUR, now - 19 * HOUR), mk("昨日B", now - 20 * HOUR + 30 * MINUTE, now - 18 * HOUR)]
        let future = [mk("明日A", now + 20 * HOUR, now + 21 * HOUR), mk("明日B", now + 20 * HOUR + 30 * MINUTE, now + 22 * HOUR)]
        let issues = detectIssues(events: past + future, tasks: [], subtasks: [], now: now, from: now - DAY, to: now + 2 * DAY)
            .filter { $0.kind == .overlap }
        XCTAssertEqual(issues.map(\.eventIds), [["明日A", "明日B"]])
    }
}
