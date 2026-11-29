import Foundation
import MyTimeCore

struct BelongingDisplayItem: Identifiable {
    var id: String
    var name: String
    var done: Bool
    var sources: [String]
}

extension AppModel {
    var belongingsBook: BelongingsBook {
        belongingsCatalog
    }

    @discardableResult
    func ensureBelongingsCatalog() -> Bool { perform { try repo.migrateBelongings(time: time) } }

    func belongingsSelection(source: String) -> [BelongingItem] { belongingsBook.selection(for: source) }

    func belongingsContext(for date: EpochMs) -> BelongingsCheckContext {
        let day = dayKey(date)
        return belongingsBook.activeDayContexts[day] ?? .day(day, at: time.startOfDay(date))
    }

    /// Includes workplace defaults without copying them into the shift's own additions.
    func belongingsSources(for context: BelongingsCheckContext) -> [(key: String, title: String)] {
        var sources: [(key: String, title: String)] = everydayBring.enabled ? [("everyday", "いつもの持ち物")] : []
        let d0 = time.startOfDay(context.at)
        var d1 = time.addDays(d0, 1)
        // Preparation for a shortly-after-midnight target may finish the previous day.
        // Include that known target day without moving this outing's checks to another run.
        if context.id.hasPrefix("morning:"),
           let run = morning.history.first(where: { "morning:\($0.id)" == context.id }),
           let taskID = run.taskID,
           let anchor = tasks.first(where: { $0.id == taskID })?.extra?["autoMorning"]?["anchorStart"]?.intValue,
           time.isSameDay(anchor, time.addDays(context.at, 1)) {
            d1 = max(d1, time.addDays(time.startOfDay(anchor), 1))
        }
        let book = belongingsBook
        let occurrences = visibleEvents(from: d0, to: d1)
        for occurrence in occurrences where !occurrence.isStruck && (context.sourceKeys?.contains("event:\(occurrence.masterId)") ?? true) {
            if let key = context.occurrenceKey, key != (occurrence.originalStart.map(String.init) ?? "one") { continue }
            // A morning/outgoing check does not include appointments which have already ended.
            if context.sourceKeys == nil && occurrence.end < context.at { continue }
            let source = book.eventSource(masterID: occurrence.masterId, key: occurrence.originalStart.map(String.init))
            sources.append((source, occurrence.title))
            if occurrence.event.extra?["includeWorkplaceBelongings"]?.boolValue != false,
               let employer = employer(occurrence.event.employerId) {
                sources.append(("workplace:\(employer.id)", "\(employer.name)の持ち物"))
            }
        }
        for task in tasks where !task.isDone || context.sourceKeys?.contains("task:\(task.id)") == true {
            let key = "task:\(task.id)"
            if let wanted = context.sourceKeys { guard wanted.contains(key) else { continue } }
            else {
                let at = task.checkAt ?? task.plannedStart ?? task.onDay ?? task.deadline
                guard at.map({ $0 >= d0 && $0 < d1 }) ?? (task.specType == .belongings && time.isSameDay(d0, now)) else { continue }
            }
            sources.append((key, task.title))
        }
        var seen = Set<String>()
        return sources.filter { seen.insert($0.key).inserted }
    }

    func belongingsItems(for context: BelongingsCheckContext) -> [BelongingDisplayItem] {
        let book = belongingsBook, sources = belongingsSources(for: context)
        let ids = book.combinedIDs(sources: sources.map(\.key))
        let checked = book.checks[context.id]?.checkedIDs ?? []
        return ids.compactMap { id in
            guard let item = book.item(id) else { return nil }
            return BelongingDisplayItem(id: id, name: item.name, done: checked.contains(id),
                sources: sources.filter { (book.links[$0.key] ?? []).contains(id) }.map(\.title))
        }
    }

    func eventBelongings(_ event: MTEvent, key: String? = nil) -> [BelongingItem] {
        let book = belongingsBook
        var sources = [book.eventSource(masterID: event.id, key: key)]
        if event.extra?["includeWorkplaceBelongings"]?.boolValue != false, let employer = event.employerId { sources.append("workplace:\(employer)") }
        return book.combinedIDs(sources: sources).compactMap(book.item)
    }

    @discardableResult
    func checkBelongings(_ ids: [String], on: Bool, context: BelongingsCheckContext) -> Bool {
        perform {
            try repo.store.transaction {
                try repo.activateBelongingsContext(context, dayKey: dayKey(context.at))
                try repo.setBelongingsChecked(ids, on: on, context: context)
            }
        }
    }

    @discardableResult
    func completeBelongings(_ context: BelongingsCheckContext) -> Bool {
        let ids = belongingsItems(for: context).map(\.id)
        return perform {
            try repo.store.transaction {
                try repo.activateBelongingsContext(context, dayKey: dayKey(context.at))
                try repo.completeBelongings(context: context, requiredIDs: ids)
            }
        }
    }
}
