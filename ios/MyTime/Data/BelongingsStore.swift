import Foundation
import MyTimeCore

struct BelongingDisplayItem: Identifiable {
    var id: String
    var name: String
    var done: Bool
    var sources: [String]
    var category: String? = nil
    var checkedAt: EpochMs? = nil
    /// いつもの（毎日・勤務先・授業の決まった持ち物）か、今回だけ（その予定・タスク・この出発だけ）か
    var regular = false

    func matches(_ query: String) -> Bool {
        query.isEmpty || name.localizedStandardContains(query) ||
            category?.localizedStandardContains(query) == true ||
            sources.contains { $0.localizedStandardContains(query) }
    }
}

extension AppModel {
    var belongingsBook: BelongingsBook {
        belongingsCatalog
    }

    @discardableResult
    func ensureBelongingsCatalog() -> Bool {
        do {
            if try repo.migrateBelongings(time: time) { reload() }
            return true
        } catch {
            errorMessage = (error as? CustomStringConvertible)?.description ?? error.localizedDescription
            if !(error is RepositoryError) { Diagnostics.failure("save", error, context: "持ち物の移行") }
            return false
        }
    }

    func belongingsSelection(source: String) -> [BelongingItem] { belongingsBook.selection(for: source) }

    func belongingsContext(for date: EpochMs, resuming: Bool = true) -> BelongingsCheckContext {
        let day = dayKey(date)
        let dayContext = BelongingsCheckContext.day(day, at: time.startOfDay(date))
        guard resuming else { return dayContext }
        return belongingsBook.activeDayContexts[day] ?? dayContext
    }

    func eventPackingContexts(on day: EpochMs) -> [(context: BelongingsCheckContext, required: Int, checked: Int)] {
        let start = time.startOfDay(day)
        let book = belongingsBook
        let checks = book.packedTimes(on: start, time: time).keys
        return myEvents(from: start, to: time.addDays(start, 1))
            .filter { !$0.isStruck && !$0.event.isArchived }
            .compactMap { occurrence -> (context: BelongingsCheckContext, required: Int, checked: Int)? in
                let key = occurrence.originalStart.map(String.init) ?? "one"
                let items = eventBelongings(occurrence.event, key: key)
                guard !items.isEmpty else { return nil }
                let at = max(start, occurrence.start)
                let context = BelongingsCheckContext.event(masterID: occurrence.masterId, key: key, at: at, title: occurrence.title)
                return (context, items.count, items.filter { checks.contains($0.id) }.count)
            }.sorted { ($0.context.at, $0.context.id) < ($1.context.at, $1.context.id) }
    }

    /// Includes workplace defaults without copying them into the shift's own additions.
    func belongingsSources(for context: BelongingsCheckContext) -> [(key: String, title: String)] {
        var sources: [(key: String, title: String)] = everydayBring.enabled && context.sourceKeys == nil
            ? [("everyday", "いつもの持ち物")] : []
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
        let occurrences = context.sourceKeys == nil
            ? myEvents(from: d0, to: d1)
            : allOccurrences(from: d0, to: d1)
        for occurrence in occurrences where !occurrence.isStruck && !occurrence.event.isArchived &&
            (context.sourceKeys?.contains("event:\(occurrence.masterId)") ?? true) {
            if let key = context.occurrenceKey, key != (occurrence.originalStart.map(String.init) ?? "one") { continue }
            if context.sourceKeys == nil && occurrence.end <= context.at { continue }
            let source = book.eventSource(masterID: occurrence.masterId, key: occurrence.originalStart.map(String.init))
            sources.append((source, occurrence.title))
            if occurrence.event.specType == .shift, occurrence.event.extra?["includeWorkplaceBelongings"]?.boolValue != false,
               let employer = employer(occurrence.event.employerId) {
                sources.append(("workplace:\(employer.id)", "\(employer.name)の持ち物"))
            }
            // 大学の授業：授業すべての持ち物と、その授業の持ち物
            if occurrence.event.specType == .class {
                sources.append(("class:all", "授業の持ち物"))
                sources.append((Repository.classBelongingsSource(occurrence.title), "\(occurrence.title)の持ち物"))
            }
        }
        // 朝にまとめた持ち物の確認は、朝が遅れても・この朝で確認し終えても、この朝の持ち物に入れたままにする
        let merged = context.sourceKeys == nil ? Set(mergedBelongings(on: context.at).map(\.id)) : []
        let checkedHere = merged.isEmpty ? Set<String>() : Set(book.packedTimes(on: context.at, time: time).keys)
        // ほかの所で済ませた確認は、もう一度たずねない
        func finishedHere(_ id: String) -> Bool {
            guard merged.contains(id), let own = book.links["task:\(id)"], !own.isEmpty else { return false }
            return own.allSatisfy(checkedHere.contains)
        }
        for task in tasks where !task.isArchived && !task.isCancelled &&
            (!task.isDone || finishedHere(task.id) || context.sourceKeys?.contains("task:\(task.id)") == true) {
            let key = "task:\(task.id)"
            if let wanted = context.sourceKeys { guard wanted.contains(key) else { continue } }
            else if !merged.contains(task.id) {
                guard (task.calendarId ?? MTCalendar.selfId) == MTCalendar.selfId,
                      task.plannedEnd.map({ $0 > context.at }) ?? true else { continue }
                let at = task.checkAt ?? task.plannedStart ?? task.onDay ?? task.deadline
                guard at.map({ $0 >= d0 && $0 < d1 }) ?? (task.specType == .belongings && time.isSameDay(d0, now)) else { continue }
            }
            sources.append((key, task.title))
        }
        // この出発だけの持ち物（今回だけ）
        sources.append((onceBelongingsSource(for: context), "今回だけ"))
        var seen = Set<String>()
        return sources.filter { seen.insert($0.key).inserted }
    }

    /// いつもの持ち物になる一覧（毎日・勤務先・授業）
    static func isRegularBelongingsSource(_ key: String) -> Bool {
        key == "everyday" || key.hasPrefix("workplace:") || key.hasPrefix("class:")
    }

    func belongingsItems(for context: BelongingsCheckContext) -> [BelongingDisplayItem] {
        let book = belongingsBook, sources = belongingsSources(for: context)
        let ids = book.packingIDs(sources: sources.map(\.key))
        let checked = book.packedTimes(on: context.at, time: time)
        let names = book.packingNames
        let first = Dictionary(uniqueKeysWithValues: ids.map { (names[$0] ?? $0, $0) })
        var titlesByID: [String: [String]] = [:]
        var regular = Set<String>()
        for source in sources {
            for original in book.links[source.key] ?? [] {
                guard let id = first[names[original] ?? original] else { continue }
                if Self.isRegularBelongingsSource(source.key) { regular.insert(id) }
                if !titlesByID[id, default: []].contains(source.title) { titlesByID[id, default: []].append(source.title) }
            }
        }
        let candidates = Dictionary(book.items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return ids.compactMap { id in
            guard let item = candidates[id] else { return nil }
            return BelongingDisplayItem(id: id, name: item.name, done: checked[id] != nil,
                                        sources: titlesByID[id, default: []], category: item.category,
                                        checkedAt: checked[id], regular: regular.contains(id))
        }
    }

    func cashNeeded(on day: EpochMs) -> Int {
        tasks.reduce(0) { total, task in
            guard task.specType == .payment, !task.isArchived, !task.isDone, !task.isCancelled,
                  (task.calendarId ?? MTCalendar.selfId) == MTCalendar.selfId,
                  let date = task.checkAt ?? task.plannedStart ?? task.onDay ?? task.deadline,
                  time.isSameDay(date, day),
                  let details = task.extra?["spec"]?["details"], details["paid"]?.boolValue != true,
                  details["cash"]?.boolValue == true || task.title.contains("現金") && details["cash"] == nil,
                  let amount = details["amount"]?.intValue, amount > 0, amount <= Int.max - total else { return total }
            return total + Int(amount)
        }
    }

    func eventBelongings(_ event: MTEvent, key: String? = nil) -> [BelongingItem] {
        let book = belongingsBook
        var sources = [book.eventSource(masterID: event.id, key: key)]
        if event.specType == .shift, event.extra?["includeWorkplaceBelongings"]?.boolValue != false, let employer = event.employerId { sources.append("workplace:\(employer)") }
        if event.specType == .class { sources += ["class:all", Repository.classBelongingsSource(event.title)] }
        return book.packingIDs(sources: sources).compactMap(book.item)
    }

    @discardableResult
    func checkBelongings(_ ids: [String], on: Bool, context: BelongingsCheckContext, expectedUpdatedAt: EpochMs? = nil,
                         autoComplete: Bool = false) -> Bool {
        let items = belongingsItems(for: context)
        let required = items.map(\.id)
        let allowed = Set(required)
        guard !ids.isEmpty, Set(ids).isSubset(of: allowed) else { return false }
        let finishes = on && autoComplete && allowed.isSubset(of: Set(items.filter(\.done).map(\.id)).union(ids))
        return perform(sound: finishes ? .all : on ? .on : .off) {
            try repo.store.transaction {
                try repo.activateBelongingsContext(context, dayKey: dayKey(context.at))
                try repo.setBelongingsChecked(ids, on: on, context: context, expectedUpdatedAt: expectedUpdatedAt)
                if finishes { try repo.completeBelongings(context: context, requiredIDs: required) }
                try mirrorToMergedBelongings(ids, on: on, finishes: finishes, required: required, context: context)
            }
        }
    }

    @discardableResult
    func startBelongingsOuting(_ context: BelongingsCheckContext) -> Bool {
        perform { try repo.activateBelongingsContext(context, dayKey: dayKey(context.at)) }
    }

    @discardableResult
    func checkAllBelongings(_ context: BelongingsCheckContext) -> Bool {
        let ids = belongingsItems(for: context).map(\.id)
        guard !ids.isEmpty else { return false }
        return perform(sound: .all) {
            try repo.store.transaction {
                try repo.activateBelongingsContext(context, dayKey: dayKey(context.at))
                try repo.setBelongingsChecked(ids, on: true, context: context)
                try repo.completeBelongings(context: context, requiredIDs: ids)
                try mirrorToMergedBelongings(ids, on: true, finishes: true, required: ids, context: context)
            }
        }
    }

    @discardableResult
    func completeBelongings(_ context: BelongingsCheckContext) -> Bool {
        let ids = belongingsItems(for: context).map(\.id)
        guard !ids.isEmpty else { return false }
        return perform {
            try repo.store.transaction {
                try repo.activateBelongingsContext(context, dayKey: dayKey(context.at))
                try repo.completeBelongings(context: context, requiredIDs: ids)
                try mirrorToMergedBelongings(ids, on: true, finishes: true, required: ids, context: context)
            }
        }
    }

    /// 今回だけの持ち物を足す（この出発の確認だけに入る）
    @discardableResult
    func addOnceBelonging(_ name: String, context: BelongingsCheckContext) -> Bool {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty else { return false }
        let key = onceBelongingsSource(for: context)
        let existing = belongingsBook.items.first { $0.name == n && $0.archivedAt == nil }
        let sel = belongingsSelection(source: key) + [existing ?? BelongingItem(name: n)]
        return perform { try repo.saveBelongingsSelection(sel, source: key) }
    }

    /// 今回だけの持ち物の置き場所。朝の準備のあとの確認は、前の晩にその日へ足した分と同じ所を使う
    func onceBelongingsSource(for context: BelongingsCheckContext) -> String {
        context.id.hasPrefix("morning:") ? "once:day:\(dayKey(context.at))" : "once:\(context.id)"
    }

    /// 今回だけの持ち物から外す
    @discardableResult
    func removeOnceBelonging(_ id: String, context: BelongingsCheckContext) -> Bool {
        let key = onceBelongingsSource(for: context)
        return perform { try repo.saveBelongingsSelection(belongingsSelection(source: key).filter { $0.id != id }, source: key) }
    }

    /// 授業の名前（重なりなし・よく出る順）
    var classTitles: [String] {
        var count: [String: Int] = [:]
        for e in events where e.specType == .class && !e.isArchived { count[e.title.trimmingCharacters(in: .whitespacesAndNewlines), default: 0] += 1 }
        return count.keys.filter { !$0.isEmpty }.sorted { (count[$0]!, $1) > (count[$1]!, $0) }
    }
}
