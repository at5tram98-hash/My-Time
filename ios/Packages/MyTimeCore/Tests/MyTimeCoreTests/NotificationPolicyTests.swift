import XCTest
@testable import MyTimeCore

final class NotificationPolicyTests: XCTestCase {
    private let time = DomainTime(timeZone: TimeZone(identifier: "Asia/Tokyo")!)
    private let now: EpochMs = 1_796_774_400_000

    private func notice(_ id: String, _ hour: Int, alarm: Bool = false, calendar: String? = nil) -> NoticeCandidate {
        NoticeCandidate(id: id, title: "予定の名前", body: "詳細", at: time.at(day: now, hour: hour),
                        alarm: alarm, subtitle: "時刻", calendarID: calendar)
    }

    func testQuietHoursWrapThroughMidnightWithExactBoundaries() {
        var policy = NotificationPolicy()
        policy.quietHoursEnabled = true
        for (hour, allowed) in [(21, true), (22, false), (0, false), (6, false), (7, true)] {
            XCTAssertEqual(policy.allows(notice("event:1", hour), ordinaryEnabled: true, time: time), allowed, "\(hour):00")
        }
    }

    func testSameDayQuietHoursAndInvalidRange() {
        var policy = NotificationPolicy()
        policy.quietHoursEnabled = true
        policy.quietStartHour = 13
        policy.quietEndHour = 15
        XCTAssertFalse(policy.allows(notice("event:1", 14), ordinaryEnabled: true, time: time))
        XCTAssertTrue(policy.allows(notice("event:1", 15), ordinaryEnabled: true, time: time))
        policy.quietEndHour = 13
        XCTAssertTrue(policy.allows(notice("event:1", 13), ordinaryEnabled: true, time: time))
    }

    func testExplicitAlertsStillWorkWhenOrdinaryNoticesAreDisabled() {
        var policy = NotificationPolicy()
        policy.quietHoursEnabled = true
        XCTAssertTrue(policy.allows(notice("alarm0:abc", 23, alarm: true), ordinaryEnabled: false, time: time))
        XCTAssertTrue(policy.allows(notice("cp:abc", 23), ordinaryEnabled: false, time: time))
        XCTAssertFalse(policy.allows(notice("event:abc", 12), ordinaryEnabled: false, time: time))
    }

    func testMutedCalendarsAndCategoriesAreIndependent() {
        var policy = NotificationPolicy()
        policy.mutedCalendars = [MTCalendar.mioId]
        policy.mutedKinds = [.missedStart]
        XCTAssertFalse(policy.allows(notice("event:abc", 12, calendar: MTCalendar.mioId), ordinaryEnabled: true, time: time))
        XCTAssertTrue(policy.allows(notice("event:abc", 12, calendar: MTCalendar.selfId), ordinaryEnabled: true, time: time))
        XCTAssertFalse(policy.allows(notice("task-reminder:abc@120.missingStart", 12), ordinaryEnabled: true, time: time))
        XCTAssertTrue(policy.allows(notice("task-reminder:abc@120.upcoming", 12), ordinaryEnabled: true, time: time))
    }

    func testSelectionDeduplicatesBeforeLimitAndPrefersExplicitAlarms() {
        let alarm = notice("alarm0:abc", 15, alarm: true)
        let reminder = notice("event:abc", 12)
        let point = notice("cp:abc", 14)
        let past = notice("event:past", 8)
        let later = notice("event:future", 19)
        let result = NoticeCandidate.select([reminder, reminder, alarm, point, past, later],
                                            policy: .init(), enabled: true, now: time.at(day: now, hour: 9),
                                            through: time.at(day: now, hour: 16), limit: 2, time: time)
        XCTAssertEqual(result.chosen, [alarm, point])
        XCTAssertEqual(result.dropped, 1)
    }

    func testPrivateContentPreservesLinkScheduleAndKind() {
        var policy = NotificationPolicy()
        policy.hideDetails = true
        let original = notice("event:class@123", 12)
        let display = policy.displayCopy(original)
        XCTAssertEqual(display.title, "My Time")
        XCTAssertEqual(display.body, "予定の開始")
        XCTAssertEqual(display.subtitle, "")
        XCTAssertEqual(display.at, original.at)
        XCTAssertEqual(display.link(), original.link())
    }

    func testLinksPreserveTaskIDsWithAtSignsAndRecurringEventOccurrences() {
        XCTAssertEqual(notice("task-reminder:study@abc@123.upcoming", 12).link(), "mytime://task/study@abc")
        XCTAssertEqual(notice("due:study@abc", 12).link(), "mytime://task/study@abc")
        XCTAssertEqual(notice("event:class@123", 12).link(), "mytime://event/class@123")
        XCTAssertEqual(notice("cp:study@abc@123", 12).link(), "mytime://checkpoint/study@abc")
    }

    func testPolicyRoundTripKeepsChosenLeadTimesAndScopes() throws {
        var policy = NotificationPolicy()
        policy.taskMinutes = 120
        policy.deadlineMinutes = 720
        policy.mutedCalendars = [MTCalendar.mioId]
        policy.mutedKinds = [.quiz, .check]
        XCTAssertEqual(try JSONValue.from(policy).decode(NotificationPolicy.self), policy)
    }

    func testAtStartNoticesKeepKindAndLink() {
        func n(_ id: String) -> NoticeCandidate { NoticeCandidate(id: id, title: "t", body: "", at: 1) }
        XCTAssertEqual(n("event0:abc").kind, .event)
        XCTAssertEqual(n("leave0:abc").kind, .departure)
        XCTAssertEqual(n("event0:abc").link(), "mytime://event/abc")
        XCTAssertEqual(n("cp0:cp1@100").link(), n("cp:cp1@100").link())
        var policy = NotificationPolicy(); policy.mutedKinds = [.event]
        XCTAssertFalse(policy.allows(n("event0:abc"), ordinaryEnabled: true, time: .current))
        XCTAssertTrue(policy.allows(n("cp0:cp1@100"), ordinaryEnabled: false, time: .current))
    }

    func testExtraLeadsKeepKindAndLink() {
        XCTAssertEqual(notice("event-10:class@123", 12).kind, .event)
        XCTAssertEqual(notice("event-10:class@123", 12).link(), "mytime://event/class@123")
        XCTAssertEqual(notice("check-60:abc", 12).kind, .check)
        XCTAssertEqual(notice("check-60:abc", 12).link(), "mytime://task/abc")
        XCTAssertEqual(notice("task-reminder:abc@120.upcoming-10", 12).link(), "mytime://task/abc")
        XCTAssertEqual(notice("task-reminder:abc@120.upcoming-10", 12).kind, .taskStart)
    }

    func testBelongingsAndLockLinksOpenTheirOwnScreens() {
        for id in ["bring:day:1", "bring-eve:day:1", "bring-leave:day:1"] {
            XCTAssertEqual(notice(id, 12).link(), "mytime://belongings", id)
        }
        XCTAssertEqual(notice("lock:morning:123-0", 12).link(), "mytime://morning")
        XCTAssertEqual(notice("lock:night:123-3", 12).link(), "mytime://night")
        XCTAssertEqual(notice("lock:night-run:a-b-3", 12).link(), "mytime://night")
        XCTAssertEqual(notice("lock:task:a-b@123-14", 12).link(), "mytime://task/a-b")
        XCTAssertEqual(notice("lock:event:a-b@123-1", 12).link(), "mytime://event/a-b@123")
    }

    func testDistantLockNagsDoNotPushOutNearNotices() {
        let start = time.at(day: now, hour: 6)
        func n(_ id: String, _ at: EpochMs, alarm: Bool = false) -> NoticeCandidate {
            NoticeCandidate(id: id, title: "t", body: "", at: at, alarm: alarm)
        }
        let far = n("lock:morning:2-0", start + 25 * HOUR, alarm: true)
        let near = n("lock:morning:1-0", start + HOUR, alarm: true)
        let wake = n("morning:wake-1", start + 25 * HOUR, alarm: true)
        let event = n("event:a", start + 5 * HOUR)
        let result = NoticeCandidate.select([far, near, wake, event], policy: .init(), enabled: true, now: start,
                                            through: start + 7 * DAY, limit: 3, time: time)
        XCTAssertEqual(result.chosen.map(\.id), [near.id, wake.id, event.id])
    }
}
