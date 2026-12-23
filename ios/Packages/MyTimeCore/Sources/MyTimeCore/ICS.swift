import Foundation

// ICS（iCalendar）書き出し。予定と時刻を決めたタスクを他のカレンダーに渡す。

public struct CalendarExportSelection: Sendable {
    public var calendars: Set<String>
    public var includeEvents: Bool
    public var includeTasks: Bool
    public var includeCompletedTasks: Bool
    public var includeDetails: Bool

    public init(calendars: Set<String>, includeEvents: Bool = true, includeTasks: Bool = true,
                includeCompletedTasks: Bool = true, includeDetails: Bool = true) {
        self.calendars = calendars
        self.includeEvents = includeEvents
        self.includeTasks = includeTasks
        self.includeCompletedTasks = includeCompletedTasks
        self.includeDetails = includeDetails
    }

    public func contents(events: [MTEvent], tasks: [MTTask], interval: Range<EpochMs>? = nil,
                         time: DomainTime = .current) -> (events: [MTEvent], tasks: [MTTask]) {
        let events = includeEvents ? events.flatMap { event in
            if let interval { return scopedOccurrences(event, in: interval, time: time) }
            return scopedEvents(event)
        } : []
        let tasks = includeTasks ? tasks.filter { task in
            guard calendars.contains(task.calendarId ?? MTCalendar.selfId), includeCompletedTasks || !task.isDone,
                  canExport(task), let start = task.plannedStart, let end = task.plannedEnd else { return false }
            return interval.map { start < $0.upperBound && end > $0.lowerBound && !$0.isEmpty } ?? true
        } : []
        return (events, tasks)
    }

    private func scopedOccurrences(_ event: MTEvent, in interval: Range<EpochMs>, time: DomainTime) -> [MTEvent] {
        guard canExport(event) else { return [] }
        return expandEvent(event, from: interval.lowerBound, to: interval.upperBound, time: time).compactMap { occurrence in
            guard !occurrence.isStruck, calendars.contains(occurrence.event.calendarId) else { return nil }
            return singleEvent(occurrence.event, id: occurrence.id, start: occurrence.start, end: occurrence.end)
        }
    }

    private func scopedEvents(_ event: MTEvent) -> [MTEvent] {
        guard canExport(event) else { return [] }
        let includesSeries = calendars.contains(event.calendarId)
        guard event.recurrence != nil, !event.exceptions.isEmpty else { return includesSeries ? [event] : [] }
        let exceptions = latestExceptions(event)
        if includesSeries {
            var series = event
            series.exceptions = exceptions.map { exception in
                guard exception.kind == .override, !calendars.contains(event.applyingOccurrence(exception).calendarId) else {
                    return exception
                }
                return RecurrenceException(originalStart: exception.originalStart, kind: .cancelled)
            }
            return [series]
        }

        let time = DomainTime(timeZone: TimeZone(identifier: event.timeZone) ?? .current)
        return exceptions.compactMap { exception in
            guard exception.kind == .override, exception.raw["struck"]?.boolValue != true else { return nil }
            let moved = event.applyingOccurrence(exception)
            let original = exception.originalStart
            guard calendars.contains(moved.calendarId), original < .max,
                  ruleStarts(event, from: original, to: original + 1, time: time).contains(original),
                  let interval = occurrenceTimes(event, originalStart: original, exception: exception, time: time) else { return nil }
            return singleEvent(moved, id: "\(event.id)@\(original)", start: interval.start, end: interval.end)
        }
    }

    private func singleEvent(_ event: MTEvent, id: String, start: EpochMs, end: EpochMs) -> MTEvent {
        var copy = event
        copy.id = id
        copy.start = start
        copy.end = end
        copy.recurrence = nil
        copy.exceptions = []
        return copy
    }
}

private func latestExceptions(_ event: MTEvent) -> [RecurrenceException] {
    Dictionary(event.exceptions.map { ($0.originalStart, $0) }, uniquingKeysWith: { _, latest in latest })
        .values.sorted { $0.originalStart < $1.originalStart }
}

private func canExport(_ event: MTEvent) -> Bool {
    !event.isArchived && !event.isStruckAll && event.end > event.start
        && (event.recurrence == nil || (event.struckFrom ?? .max) > event.start)
}

private func canExport(_ task: MTTask) -> Bool {
    guard task.kind == .do, !task.isArchived, !task.isCancelled,
          let start = task.plannedStart, let end = task.plannedEnd else { return false }
    return end > start
}

public func exportICS(events: [MTEvent], tasks: [MTTask], now: EpochMs, includeDetails: Bool = true) -> String {
    var lines = ["BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:-//My Time//iOS//JA", "CALSCALE:GREGORIAN", "X-WR-CALNAME:My Time"]
    let stamp = icsUTC(now)
    for event in events.sorted(by: { ($0.start, $0.id) < ($1.start, $1.id) }) {
        guard canExport(event) else { continue }
        let uid = icsEscape(event.id) + "@mytime"
        appendEvent(event, start: event.start, end: event.end, uid: uid, stamp: stamp, includeDetails: includeDetails, to: &lines)
        guard let rule = event.recurrence else {
            lines.append("END:VEVENT")
            continue
        }
        var recurrence = "RRULE:FREQ=\(rule.freq.rawValue.uppercased());INTERVAL=\(max(1, rule.interval))"
        if rule.freq == .weekly {
            let weekdays = Array(Set(rule.byWeekday ?? [])).filter { (0..<7).contains($0) }.sorted()
            if !weekdays.isEmpty {
                let names = ["SU", "MO", "TU", "WE", "TH", "FR", "SA"]
                recurrence += ";BYDAY=" + weekdays.map { names[$0] }.joined(separator: ",")
            }
            recurrence += ";WKST=SU"
        }
        // 「この回以降を中止」にした繰り返しは、その前までで終える
        if let until = [rule.until, event.struckFrom.map { $0 - 1 }].compactMap({ $0 }).min() {
            recurrence += ";UNTIL=" + (event.allDay ? icsDate(until, event.timeZone) : icsUTC(until))
        }
        lines.append(recurrence)
        let sorted = latestExceptions(event)
        let time = DomainTime(timeZone: TimeZone(identifier: event.timeZone) ?? .current)
        var overrides: [(RecurrenceException, EpochMs, EpochMs)] = []
        for exception in sorted {
            let original = exception.originalStart
            guard original < .max, original < (event.struckFrom ?? .max) || exception.raw["struck"]?.boolValue == false,
                  ruleStarts(event, from: original, to: original + 1, time: time).contains(original) else { continue }
            guard exception.kind == .override, exception.raw["struck"]?.boolValue != true,
                  let interval = occurrenceTimes(event, originalStart: original, exception: exception, time: time) else {
                lines.append(icsTime("EXDATE", original, event: event))
                continue
            }
            overrides.append((exception, interval.start, interval.end))
        }
        lines.append("END:VEVENT")
        for (exception, start, end) in overrides {
            appendEvent(event.applyingOccurrence(exception), start: start, end: end, uid: uid, stamp: stamp, includeDetails: includeDetails, to: &lines)
            lines.append(icsTime("RECURRENCE-ID", exception.originalStart, event: event))
            lines.append("END:VEVENT")
        }
    }
    for task in tasks.sorted(by: { ($0.plannedStart ?? .max, $0.id) < ($1.plannedStart ?? .max, $1.id) }) {
        guard canExport(task), let start = task.plannedStart, let end = task.plannedEnd else { continue }
        lines.append(contentsOf: [
            "BEGIN:VEVENT", "UID:task-\(icsEscape(task.id))@mytime", "DTSTAMP:\(stamp)",
            "DTSTART:\(icsUTC(start))", "DTEND:\(icsUTC(end))",
            "SUMMARY:\(icsEscape((task.isDone ? "✓ " : "") + task.title))",
            "CATEGORIES:タスク", "END:VEVENT",
        ])
    }
    lines.append("END:VCALENDAR")
    return lines.map(icsFold).joined(separator: "\r\n") + "\r\n"
}

private func appendEvent(_ event: MTEvent, start: EpochMs, end: EpochMs, uid: String, stamp: String, includeDetails: Bool, to lines: inout [String]) {
    lines.append(contentsOf: [
        "BEGIN:VEVENT", "UID:\(uid)", "DTSTAMP:\(stamp)",
        icsTime("DTSTART", start, event: event), icsTime("DTEND", end, event: event),
        "SUMMARY:\(icsEscape(event.title))",
    ])
    guard includeDetails else { return }
    if !event.notes.isEmpty { lines.append("DESCRIPTION:\(icsEscape(event.notes))") }
    if let place = event.placeName, !place.isEmpty { lines.append("LOCATION:\(icsEscape(place))") }
}

private func icsTime(_ property: String, _ timestamp: EpochMs, event: MTEvent) -> String {
    event.allDay ? "\(property);VALUE=DATE:\(icsDate(timestamp, event.timeZone))" : "\(property):\(icsUTC(timestamp))"
}

func icsUTC(_ t: EpochMs) -> String {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.timeZone = TimeZone(identifier: "UTC")
    f.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
    return f.string(from: Date(timeIntervalSince1970: Double(t) / 1000))
}

func icsDate(_ t: EpochMs, _ tz: String) -> String {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.timeZone = TimeZone(identifier: tz) ?? .current
    f.dateFormat = "yyyyMMdd"
    return f.string(from: Date(timeIntervalSince1970: Double(t) / 1000))
}

func icsEscape(_ s: String) -> String {
    s.replacingOccurrences(of: "\\", with: "\\\\")
        .replacingOccurrences(of: ";", with: "\\;")
        .replacingOccurrences(of: ",", with: "\\,")
        .replacingOccurrences(of: "\r\n", with: "\\n")
        .replacingOccurrences(of: "\r", with: "\\n")
        .replacingOccurrences(of: "\n", with: "\\n")
}

/// 75バイトを超える行は折り返す（UTF-8 のコードポイントは分割しない）。
func icsFold(_ line: String) -> String {
    var folded = ""
    var bytes = 0
    for scalar in line.unicodeScalars {
        let length = scalar.utf8.count
        if bytes + length > 75 {
            folded += "\r\n "
            bytes = 1
        }
        folded.unicodeScalars.append(scalar)
        bytes += length
    }
    return folded
}
