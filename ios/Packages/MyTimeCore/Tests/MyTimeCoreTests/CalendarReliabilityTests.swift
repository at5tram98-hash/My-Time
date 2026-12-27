import Foundation
import XCTest
@testable import MyTimeCore

final class CalendarReliabilityTests: XCTestCase {
    private let tokyo = DomainTime(timeZone: TimeZone(identifier: "Asia/Tokyo")!)

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, time: DomainTime? = nil) -> EpochMs {
        let time = time ?? tokyo
        return time.ms(time.calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!)
    }

    func testRecurringEventsAreFoundLongAfterCreation() {
        let first = date(1990, 1, 1, 9)
        let day = date(2026, 12, 8)
        var event = MTEvent.make(title: "毎日", calendarId: MTCalendar.selfId, start: first, end: first + HOUR, now: first)
        event.recurrence = .init(freq: .daily)
        XCTAssertEqual(ruleStarts(event, from: day, to: tokyo.addDays(day, 1), time: tokyo), [day + 9 * HOUR])

        event.recurrence = .init(freq: .weekly, byWeekday: [2, 2, 25])
        XCTAssertEqual(ruleStarts(event, from: day, to: tokyo.addDays(day, 1), time: tokyo), [day + 9 * HOUR])

        event.recurrence = .init(freq: .daily, interval: .max)
        XCTAssertTrue(ruleStarts(event, from: day, to: tokyo.addDays(day, 1), time: tokyo).isEmpty)
        XCTAssertEqual(ruleStarts(event, from: first, to: first + DAY, time: tokyo), [first])
    }

    func testMonthlyRecurrenceClipsToTheLastDayAndNextMonthRestoresTheDay() {
        let first = date(2026, 1, 31, 9)
        var event = MTEvent.make(title: "月末", calendarId: MTCalendar.selfId, start: first, end: first + HOUR, now: first)
        event.recurrence = .init(freq: .monthly)
        XCTAssertEqual(ruleStarts(event, from: date(2026, 2, 1), to: date(2026, 4, 1), time: tokyo),
                       [date(2026, 2, 28, 9), date(2026, 3, 31, 9)])
    }

    func testAllDayRecurrenceEndsAtLocalMidnightAcrossDaylightSaving() {
        let time = DomainTime(timeZone: TimeZone(identifier: "America/Los_Angeles")!)
        let first = date(2026, 3, 1, time: time)
        var event = MTEvent.make(title: "終日", calendarId: MTCalendar.selfId, start: first,
                                 end: time.addDays(first, 1), now: first, timeZone: time.calendar.timeZone.identifier)
        event.extra = .object(["allDay": .bool(true)])
        event.recurrence = .init(freq: .weekly)
        let day = date(2026, 3, 8, time: time)
        let nextDay = time.addDays(day, 1)
        let occurrence = expandEvent(event, from: day, to: nextDay, time: time).first
        XCTAssertEqual(occurrence?.start, day)
        XCTAssertEqual(occurrence?.end, nextDay)
        XCTAssertTrue(expandEvent(event, from: nextDay, to: time.addDays(nextDay, 1), time: time).isEmpty)
    }

    func testExportUsesDateTypedExceptionsAndCarriesEdits() {
        let first = date(2026, 12, 8)
        let second = tokyo.addDays(first, 1)
        let third = tokyo.addDays(first, 2)
        let fourth = tokyo.addDays(first, 3)
        var event = MTEvent.make(title: "元の予定", calendarId: MTCalendar.selfId, start: first,
                                 end: second, now: first, id: "series", timeZone: tokyo.calendar.timeZone.identifier)
        event.extra = .object(["allDay": .bool(true)])
        event.notes = "メモ\r\n2行目\r3行目"
        event.recurrence = .init(freq: .daily, until: fourth)
        event.exceptions = [
            .init(originalStart: second, kind: .cancelled),
            .init(originalStart: third, kind: .archived),
            .init(originalStart: fourth, kind: .override, start: tokyo.addDays(fourth, 1),
                  end: tokyo.addDays(fourth, 2), title: "変更分"),
        ]
        let ics = exportICS(events: [event], tasks: [], now: first)
        XCTAssertTrue(ics.contains("UNTIL=20261211\r\n"))
        XCTAssertTrue(ics.contains("EXDATE;VALUE=DATE:20261209\r\n"))
        XCTAssertTrue(ics.contains("EXDATE;VALUE=DATE:20261210\r\n"))
        XCTAssertTrue(ics.contains("RECURRENCE-ID;VALUE=DATE:20261211\r\n"))
        XCTAssertTrue(ics.contains("DTSTART;VALUE=DATE:20261212\r\n"))
        XCTAssertTrue(ics.contains("SUMMARY:変更分\r\n"))
        XCTAssertTrue(ics.contains("DESCRIPTION:メモ\\n2行目\\n3行目\r\n"))
        XCTAssertEqual(ics.components(separatedBy: "UID:series@mytime").count - 1, 2)

        let privateICS = exportICS(events: [event], tasks: [], now: first, includeDetails: false)
        XCTAssertFalse(privateICS.contains("DESCRIPTION:"))
    }

    func testExportScopeDoesNotIncludeOtherCalendarOrCancelledTasks() {
        let start = date(2026, 12, 8, 8)
        let mine = MTEvent.make(title: "自分の予定", calendarId: MTCalendar.selfId, start: start, end: start + HOUR, now: start)
        let other = MTEvent.make(title: "みおの予定", calendarId: MTCalendar.mioId, start: start, end: start + HOUR, now: start)
        var open = MTTask.make(title: "自分のタスク", now: start)
        open.plannedStart = start
        open.plannedEnd = start + HOUR
        var cancelled = open
        cancelled.id = "cancelled"
        cancelled.extra = .object(["cancelled": .bool(true)])
        var done = open
        done.id = "done"
        done.status = .done
        let scope = CalendarExportSelection(calendars: [MTCalendar.selfId], includeCompletedTasks: false)
        let contents = scope.contents(events: [mine, other], tasks: [open, cancelled, done])
        XCTAssertEqual(contents.events.map(\.id), [mine.id])
        XCTAssertEqual(contents.tasks.map(\.id), [open.id])
    }

    func testStartOnlyRecurringOverrideKeepsDurationInCalendarAndExport() throws {
        let origin = date(2026, 12, 8, 9)
        let original = tokyo.addDays(origin, 1)
        let moved = tokyo.addDays(original, 3) + 2 * HOUR
        var event = MTEvent.make(title: "予定", calendarId: MTCalendar.selfId, start: origin,
                                 end: origin + HOUR, now: origin, timeZone: tokyo.calendar.timeZone.identifier)
        event.recurrence = .init(freq: .daily, until: original)
        event.exceptions = [.init(originalStart: original, kind: .override, start: moved)]

        XCTAssertTrue(expandEvent(event, from: original, to: original + HOUR, time: tokyo).isEmpty)
        let occurrence = try XCTUnwrap(expandEvent(event, from: moved, to: moved + HOUR, time: tokyo).first)
        XCTAssertEqual(occurrence.originalStart, original)
        XCTAssertEqual(occurrence.start, moved)
        XCTAssertEqual(occurrence.end, moved + HOUR)
        let ics = exportICS(events: [event], tasks: [], now: origin)
        XCTAssertTrue(ics.contains("DTSTART:\(icsUTC(moved))\r\nDTEND:\(icsUTC(moved + HOUR))\r\n"))
        XCTAssertTrue(ics.contains("RECURRENCE-ID:\(icsUTC(original))\r\n"))
    }

    func testStartOnlyAllDayOverrideKeepsLocalDayAcrossClockChange() throws {
        let time = DomainTime(timeZone: TimeZone(identifier: "America/Los_Angeles")!)
        let origin = date(2026, 3, 1, time: time)
        let original = date(2026, 3, 2, time: time)
        let moved = date(2026, 3, 8, time: time)
        let end = date(2026, 3, 9, time: time)
        var event = MTEvent.make(title: "終日", calendarId: MTCalendar.selfId, start: origin,
                                 end: original, now: origin, timeZone: time.calendar.timeZone.identifier)
        event.extra = .object(["allDay": .bool(true)])
        event.recurrence = .init(freq: .daily, until: original)
        event.exceptions = [.init(originalStart: original, kind: .override, start: moved)]

        let occurrence = try XCTUnwrap(expandEvent(event, from: moved, to: end, time: time).first)
        XCTAssertEqual(occurrence.end, end)
        XCTAssertEqual(occurrence.end - occurrence.start, 23 * HOUR)
        let ics = exportICS(events: [event], tasks: [], now: origin)
        XCTAssertTrue(ics.contains("DTSTART;VALUE=DATE:20260308\r\nDTEND;VALUE=DATE:20260309\r\n"))
    }

    func testInvalidAndUnmatchedOverridesCannotResurrectInExport() {
        let origin = date(2026, 12, 8, 9)
        let original = tokyo.addDays(origin, 1)
        let nonOccurrence = tokyo.addDays(origin, 2)
        var event = MTEvent.make(title: "予定", calendarId: MTCalendar.selfId, start: origin,
                                 end: origin + HOUR, now: origin, timeZone: tokyo.calendar.timeZone.identifier)
        event.recurrence = .init(freq: .daily, until: original)
        event.exceptions = [
            .init(originalStart: original, kind: .override, end: original - MINUTE),
            .init(originalStart: nonOccurrence, kind: .override, title: "範囲外"),
        ]
        XCTAssertTrue(expandEvent(event, from: original, to: nonOccurrence + HOUR, time: tokyo).isEmpty)
        let ics = exportICS(events: [event], tasks: [], now: origin)
        XCTAssertTrue(ics.contains("EXDATE:\(icsUTC(original))\r\n"))
        XCTAssertFalse(ics.contains("範囲外"))
    }

    func testExportUsesTheEffectiveCalendarForARecurringOccurrence() throws {
        let origin = date(2026, 12, 8, 9)
        let original = tokyo.addDays(origin, 1)
        let moved = original + HOUR
        var event = MTEvent.make(title: "元の予定", calendarId: MTCalendar.selfId, start: origin,
                                 end: origin + HOUR, now: origin, timeZone: tokyo.calendar.timeZone.identifier)
        event.recurrence = .init(freq: .daily, until: original)
        var change = RecurrenceException(originalStart: original, kind: .override, start: moved, title: "移動先の予定")
        change.notes = "移動先のメモ"
        change.raw = .object(["mcpOverrides": .object(["calendarId": .string(MTCalendar.mioId)])])
        event.exceptions = [change]

        let source = CalendarExportSelection(calendars: [MTCalendar.selfId]).contents(events: [event], tasks: [])
        let sourceICS = exportICS(events: source.events, tasks: [], now: origin)
        XCTAssertTrue(sourceICS.contains("EXDATE:\(icsUTC(original))\r\n"))
        XCTAssertFalse(sourceICS.contains("移動先"))

        let destination = CalendarExportSelection(calendars: [MTCalendar.mioId]).contents(events: [event], tasks: [])
        let occurrence = try XCTUnwrap(destination.events.first)
        XCTAssertEqual(destination.events.count, 1)
        XCTAssertEqual(occurrence.calendarId, MTCalendar.mioId)
        XCTAssertEqual(occurrence.start, moved)
        XCTAssertEqual(occurrence.end, moved + HOUR)
        let destinationICS = exportICS(events: destination.events, tasks: [], now: origin)
        XCTAssertTrue(destinationICS.contains("SUMMARY:移動先の予定"))
        XCTAssertTrue(destinationICS.contains("DESCRIPTION:移動先のメモ"))
        XCTAssertFalse(destinationICS.contains("元の予定"))
        XCTAssertFalse(destinationICS.contains("RRULE"))

        let both = CalendarExportSelection(calendars: [MTCalendar.selfId, MTCalendar.mioId]).contents(events: [event], tasks: [])
        let bothICS = exportICS(events: both.events, tasks: [], now: origin)
        XCTAssertEqual(both.events.count, 1)
        XCTAssertEqual(bothICS.components(separatedBy: "SUMMARY:移動先の予定").count, 2)
        XCTAssertTrue(bothICS.contains("RECURRENCE-ID:\(icsUTC(original))\r\n"))
        XCTAssertEqual(event.exceptions, [change])
    }

    func testDatedExportKeepsOnlyOverlappingOccurrencesAndScheduledTasks() {
        let day = date(2026, 12, 8)
        let end = tokyo.addDays(day, 2)
        let original = tokyo.addDays(day, -4) + 9 * HOUR
        var series = MTEvent.make(title: "日課", calendarId: MTCalendar.selfId, start: original,
                                  end: original + HOUR, now: original, id: "daily")
        series.recurrence = .init(freq: .daily)
        let cancelled = day + 9 * HOUR
        let moved = day + 13 * HOUR
        series.exceptions = [
            .init(originalStart: cancelled, kind: .cancelled),
            .init(originalStart: original, kind: .override, start: moved, title: "移動した日課"),
        ]
        let other = MTEvent.make(title: "別のカレンダー", calendarId: MTCalendar.mioId,
                                 start: day, end: day + HOUR, now: day)
        var inside = MTTask.make(title: "日付をまたぐタスク", now: day, id: "inside")
        inside.plannedStart = day - HOUR
        inside.plannedEnd = day + HOUR
        var before = MTTask.make(title: "前日だけ", now: day, id: "before")
        before.plannedStart = day - HOUR
        before.plannedEnd = day
        var after = MTTask.make(title: "期間の翌日", now: day, id: "after")
        after.plannedStart = end
        after.plannedEnd = end + HOUR

        let scope = CalendarExportSelection(calendars: [MTCalendar.selfId])
        let contents = scope.contents(events: [series, other], tasks: [inside, before, after], interval: day..<end, time: tokyo)
        XCTAssertEqual(Set(contents.events.map(\.start)), [moved, tokyo.addDays(cancelled, 1)])
        XCTAssertEqual(contents.events.count, 2)
        XCTAssertTrue(contents.events.allSatisfy { $0.recurrence == nil })
        XCTAssertEqual(contents.tasks.map(\.id), [inside.id])
        let ics = exportICS(events: contents.events, tasks: contents.tasks, now: day)
        XCTAssertTrue(ics.contains("SUMMARY:移動した日課"))
        XCTAssertFalse(ics.contains("RRULE"))

        let empty = scope.contents(events: [series], tasks: [inside], interval: day..<day, time: tokyo)
        XCTAssertTrue(empty.events.isEmpty)
        XCTAssertTrue(empty.tasks.isEmpty)
    }

    func testLongGraphemeFoldsWithoutBreakingUTF8OrExceedingByteLimit() {
        let raw = "SUMMARY:" + "A" + String(repeating: "\u{0301}", count: 100)
        let folded = icsFold(raw)
        XCTAssertTrue(folded.components(separatedBy: "\r\n").allSatisfy { $0.utf8.count <= 75 })
        let lines = folded.components(separatedBy: "\r\n")
        let unfolded = lines.enumerated().flatMap { line in
            Array(line.element.utf8.dropFirst(line.offset == 0 ? 0 : 1))
        }
        XCTAssertEqual(unfolded, Array(raw.utf8))
    }

    func testPlannerIgnoresCancelledRecordsAndSuggestsEarliestDeparture() {
        let now = date(2026, 12, 8, 8)
        let soon = MTEvent.make(title: "オンライン", calendarId: MTCalendar.selfId,
                                start: now + HOUR, end: now + 2 * HOUR, now: now)
        var far = MTEvent.make(title: "遠くの予定", calendarId: MTCalendar.selfId,
                               start: now + 4 * HOUR, end: now + 5 * HOUR, now: now)
        far.extra = .object(["place": .object(["name": "会場".json]), "travelMinutes": .number(230)])
        var cancelled = MTTask.make(title: "中止した作業", now: now)
        cancelled.extra = .object(["cancelled": .bool(true)])
        cancelled.plannedStart = now
        cancelled.plannedEnd = now + HOUR
        var struck = soon
        struck.extra = .object(["struck": .bool(true)])

        let events = expandAll([soon, far], from: now, to: now + DAY, time: tokyo)
        let action = nextAction(events: events, tasks: [cancelled], now: now, time: tokyo)
        XCTAssertEqual(action.kind, .leave)
        XCTAssertEqual(action.eventId, far.id)
        XCTAssertEqual(action.at, now + 10 * MINUTE)
        let struckOccurrences = expandAll([struck], from: now, to: now + DAY, time: tokyo)
        XCTAssertTrue(busyItems(events: struckOccurrences, tasks: [cancelled]).isEmpty)
    }

    func testFreeRatioUsesActualLengthOfShortAndLongDays() {
        let time = DomainTime(timeZone: TimeZone(identifier: "America/Los_Angeles")!)
        for day in [date(2026, 3, 8, time: time), date(2026, 11, 1, time: time)] {
            let item = BusyItem(id: "full", title: "終日", start: day, end: time.addDays(day, 1), fixed: true)
            XCTAssertEqual(freeRatio(day: day, busy: [item], fromHour: 0, toHour: 24, time: time), 0)
        }
    }

    func testSearchFoldsWidthAndFindsTaskSpanningMidnight() {
        let day = date(2026, 12, 8)
        var task = MTTask.make(title: "ＡＢＣ課題", now: day)
        task.plannedStart = day - HOUR
        task.plannedEnd = day + HOUR
        let query = SearchQuery(from: day, to: day + DAY, words: ["abc"], spec: nil, label: "", before: nil)
        XCTAssertEqual(searchItems(query, events: [], tasks: [task]).map(\.id), [task.id])
        var missingReference = query
        missingReference.before = "面談"
        XCTAssertTrue(searchItems(missingReference, events: [], tasks: [task]).isEmpty)
    }
    func testReviewCountsChecksAndUnionsWorkWithoutMovingCompletionDates() {
        let day = date(2026, 12, 8)
        var a = MTTask.make(title: "作業1", now: day, id: "a")
        a.status = .done
        a.actualEnd = day + HOUR
        a.intervals = [.init(start: day - HOUR, end: day + HOUR)]
        var b = MTTask.make(title: "作業2", now: day, id: "b")
        b.intervals = [.init(start: day, end: day + 2 * HOUR)]
        var check = MTTask.make(title: "確認", kind: .check, now: day, id: "check")
        check.status = .done
        check.checked = true
        check.checkedAt = day + 2 * HOUR
        var cancelled = a
        cancelled.id = "cancelled"
        cancelled.extra = .object(["cancelled": .bool(true)])
        let review = TimeReview(endingOn: day, length: 2, now: day + 3 * HOUR, time: tokyo, events: [],
                                tasks: [a, b, check, cancelled], fromHour: 7, toHour: 23)
        XCTAssertEqual(review.days.map(\.worked), [HOUR, 2 * HOUR])
        XCTAssertEqual(review.days.map(\.completedTasks), [0, 2])
        XCTAssertEqual(review.completedTaskIDs, ["check", "a"])
        XCTAssertEqual(review.daysWithWork, 2)
    }

    func testReviewKeepsPastPlannedTimeAndClipsFutureActualIntervals() {
        let day = date(2026, 12, 8)
        var task = MTTask.make(title: "完了した作業", now: day)
        task.status = .done
        task.plannedStart = day + 8 * HOUR
        task.plannedEnd = day + 9 * HOUR
        task.intervals = [.init(start: day + 8 * HOUR, end: day + 10 * HOUR)]
        let first = MTEvent.make(title: "予定", calendarId: MTCalendar.selfId,
                                 start: day + 9 * HOUR, end: day + 11 * HOUR, now: day)
        let second = MTEvent.make(title: "重なった予定", calendarId: MTCalendar.selfId,
                                  start: day + 10 * HOUR, end: day + 12 * HOUR, now: day)
        let events = expandAll([first, second], from: day, to: day + DAY, time: tokyo)
        let review = TimeReview(endingOn: day, length: 1, now: day + 9 * HOUR, time: tokyo, events: events,
                                tasks: [task], fromHour: 8, toHour: 16)
        XCTAssertEqual(review.worked, HOUR)
        XCTAssertEqual(review.scheduledEvents, 3 * HOUR)
        XCTAssertEqual(review.days.first?.freeRatio, 0.5)
    }

    func testDelayedWakeRemainsScheduledAfterOriginalTimePasses() throws {
        let day = date(2026, 12, 8)
        let auto = day + 7 * HOUR
        let delayed = auto + HOUR
        let wake = WakeAlarm(key: "wake2@\(auto)", at: auto, label: "起床", day: day, first: false, anchorID: "event:one")
        let early = WakeAlarm(key: "wake1@\(auto - 15 * MINUTE)", at: auto - 15 * MINUTE, label: "1つ目",
                             day: day, first: true, anchorID: "event:one")
        let override = WakeAlarmOverride(mode: .time, at: delayed, autoAtWhenSet: auto, day: day)
        let value = try XCTUnwrap(WakeAlarmOverride.apply([wake.stableKey: override], to: [early, wake],
                                                         now: auto + 5 * MINUTE, time: tokyo).first)
        XCTAssertEqual(value.at, delayed)
        XCTAssertEqual(value.autoAt, auto)
        XCTAssertTrue(value.adjusted)
        XCTAssertEqual(value.stableKey, wake.stableKey)
    }

    func testWakeOverrideDoesNotCrossDaysOrChangeOtherAlarm() {
        let day = date(2026, 12, 8)
        let auto = day + 7 * HOUR
        let wake = WakeAlarm(key: "wake2", at: auto, label: "起床", day: day, first: false, anchorID: "event:one")
        let early = WakeAlarm(key: "wake1", at: auto - 15 * MINUTE, label: "1つ目", day: day, first: true, anchorID: "event:one")
        let invalid = WakeAlarmOverride(mode: .time, at: auto + DAY, autoAtWhenSet: auto, day: day)
        XCTAssertEqual(WakeAlarmOverride.apply([wake.stableKey: invalid], to: [wake, early], now: day, time: tokyo), [early])
        let disabled = WakeAlarmOverride(mode: .off, at: nil, autoAtWhenSet: auto, day: day)
        XCTAssertEqual(WakeAlarmOverride.apply([wake.stableKey: disabled], to: [wake, early], now: day, time: tokyo), [early])
    }

    func testTransferJSONRejectsInvalidNumbersAndUnescapedControls() throws {
        for invalid in ["+1", "01", "1.", "1e", "1e309", "{\"s\":\"line\nline\"}", "\"\\u+123\""] {
            XCTAssertThrowsError(try JSONValue.parse(invalid), invalid)
        }
        XCTAssertEqual(try JSONValue.parse("-1.25E+2"), .number(-125))
        XCTAssertThrowsError(try JSONValue.parse(String(repeating: "[", count: 257) + String(repeating: "]", count: 257)))
        let store = InMemoryStore()
        let payload = DeviceTransfer.export(store: store, now: 0)
        XCTAssertEqual(try DeviceTransfer.read(Data(("\u{FEFF}" + payload).utf8)).body,
                       try DeviceTransfer.read(payload).body)
    }

}
