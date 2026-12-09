import Foundation

public struct CleaningPlan: Sendable {
    public struct Entry: Identifiable, Sendable {
        public enum Timing: Equatable, Sendable {
            case overdue(Int)
            case dueToday
            case unrecorded

            public var label: String {
                switch self {
                case .overdue(let days): return "\(days)日過ぎ"
                case .dueToday: return "今日が目標日"
                case .unrecorded: return "記録なし"
                }
            }
        }

        public let areaID: String
        public let areaName: String
        public let item: CleaningItem
        public let timing: Timing
        public var id: String { "\(areaID)/\(item.id)" }
    }

    public let entries: [Entry]
    public let totalMinutes: Int

    public struct Deadline: Identifiable, Sendable {
        public let areaID: String
        public let areaName: String
        public let item: CleaningItem
        public let due: EpochMs
        public var id: String { "\(areaID)/\(item.id)" }
    }

    public static func upcoming(in book: CleaningBook, after now: EpochMs, through end: EpochMs,
                                time: DomainTime = .current) -> [Deadline] {
        let start = time.startOfDay(now)
        let limit = time.startOfDay(end)
        guard limit > start else { return [] }
        return book.areas.flatMap { area in
            area.items.compactMap { item -> Deadline? in
                guard let due = item.nextDue(time: time), due > start, due <= limit else { return nil }
                return Deadline(areaID: area.id, areaName: area.name, item: item, due: due)
            }
        }.sorted { ($0.due, $0.areaID, $0.item.id) < ($1.due, $1.areaID, $1.item.id) }
    }

    public static func dueItems(in book: CleaningBook, at now: EpochMs, time: DomainTime = .current) -> [Entry] {
        let today = time.startOfDay(now)
        return book.areas.flatMap { area in
            area.items.compactMap { item -> Entry? in
                guard item.frequency != nil else { return nil }
                let timing: Entry.Timing
                if let due = item.nextDue(time: time) {
                    guard due <= today else { return nil }
                    timing = due == today ? .dueToday : .overdue(item.overdueDays(now: now, time: time) ?? 0)
                } else {
                    timing = .unrecorded
                }
                return Entry(areaID: area.id, areaName: area.name, item: item, timing: timing)
            }
        }.sorted { lhs, rhs in
            func priority(_ timing: Entry.Timing) -> Int {
                switch timing {
                case .overdue(let days): return 2 + days
                case .dueToday: return 1
                case .unrecorded: return 2
                }
            }
            return priority(lhs.timing) > priority(rhs.timing)
        }
    }

    public static func fitting(_ due: [Entry], minutes: Int) -> Self {
        var budget = max(0, minutes)
        var entries: [Entry] = []
        var total = 0
        var seen = Set<String>()
        for entry in due where !seen.contains(entry.item.id) {
            let cost = entry.item.planningMinutes
            guard cost <= budget else { continue }
            entries.append(entry)
            seen.insert(entry.item.id)
            total += cost
            budget -= cost
        }
        return Self(entries: entries, totalMinutes: total)
    }
}
