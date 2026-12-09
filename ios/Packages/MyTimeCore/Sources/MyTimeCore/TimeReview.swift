import Foundation

public struct ReviewDay: Identifiable, Equatable, Sendable {
    public var id: EpochMs { day }
    public let day: EpochMs
    public let worked: EpochMs
    public let scheduledEvents: EpochMs
    public let completedTasks: Int
    public let freeRatio: Double?
}

public struct TimeReview: Equatable, Sendable {
    public let days: [ReviewDay]
    public let completedTaskIDs: [String]
    public var worked: EpochMs { days.reduce(0) { $0 + $1.worked } }
    public var scheduledEvents: EpochMs { days.reduce(0) { $0 + $1.scheduledEvents } }
    public var daysWithWork: Int { days.filter { $0.worked > 0 }.count }

    public init(endingOn endDay: EpochMs, length: Int, now: EpochMs, time: DomainTime = .current,
                events: [EventOccurrence], tasks: [MTTask], fromHour: Int, toHour: Int) {
        let lastDay = time.startOfDay(endDay)
        let count = max(1, length)
        let rangeStart = time.addDays(lastDay, 1 - count)
        let rangeEnd = time.addDays(lastDay, 1)
        let tasks = tasks.filter { !$0.isCancelled }
        let events = events.filter { !$0.event.allDay && !$0.isStruck }.map { ($0.start, $0.end) }
        let work = tasks.flatMap { task in task.intervals.map { ($0.start, min($0.end ?? now, now)) } }
        let planned = tasks.compactMap { task -> (EpochMs, EpochMs)? in
            guard task.kind == .do, let start = task.plannedStart, let end = task.plannedEnd else { return nil }
            return (start, end)
        }
        let completions = tasks.compactMap { task -> (id: String, at: EpochMs)? in
            let completedAt = task.kind == .check ? (task.checked ? task.checkedAt : nil) : (task.isDone ? task.actualEnd : nil)
            guard let at = completedAt, at >= rangeStart, at < rangeEnd, at <= now else { return nil }
            return (task.id, at)
        }
        completedTaskIDs = completions.sorted { ($0.at, $0.id) > ($1.at, $1.id) }.map(\.id)
        let schedule = events + planned
        var completionsByDay: [EpochMs: Int] = [:]
        for completion in completions {
            completionsByDay[time.startOfDay(completion.at), default: 0] += 1
        }
        days = (0..<count).map { offset in
            let day = time.addDays(rangeStart, offset)
            let next = time.addDays(day, 1)
            let workingHours = (0...23).contains(fromHour) && (1...24).contains(toHour) && toHour > fromHour
            let free: Double?
            if workingHours {
                let from = time.at(day: day, hour: fromHour)
                let to = time.at(day: day, hour: toHour)
                let length = to - from
                free = length > 0 ? 1 - Double(unionMilliseconds(schedule, from: from, to: to)) / Double(length) : nil
            } else {
                free = nil
            }
            return ReviewDay(
                day: day, worked: unionMilliseconds(work, from: day, to: next),
                scheduledEvents: unionMilliseconds(events, from: day, to: next),
                completedTasks: completionsByDay[day, default: 0], freeRatio: free
            )
        }
    }
}
