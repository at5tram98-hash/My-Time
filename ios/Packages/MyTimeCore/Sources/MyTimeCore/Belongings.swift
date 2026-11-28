import Foundation

/// A shared item is identified by its ID, never by its display name.
public struct BelongingItem: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var category: String?
    public var archivedAt: EpochMs?
    public init(id: String = UUID().uuidString.lowercased(), name: String, category: String? = nil, archivedAt: EpochMs? = nil) {
        self.id = id; self.name = name; self.category = category; self.archivedAt = archivedAt
    }
}

/// A check belongs to an outing or an occurrence. A new day/run never inherits its checks.
public struct BelongingsCheckContext: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var at: EpochMs
    public var title: String
    public var sourceKeys: [String]?
    public init(id: String, at: EpochMs, title: String, sourceKeys: [String]? = nil) {
        self.id = id; self.at = at; self.title = title; self.sourceKeys = sourceKeys
    }
    public static func morning(runID: String, finishedAt: EpochMs) -> Self {
        .init(id: "morning:\(runID)", at: finishedAt, title: "朝の持ち物チェック")
    }
    public static func day(_ day: String, at: EpochMs) -> Self { .init(id: "day:\(day)", at: at, title: "今日の持ち物") }
    public static func event(masterID: String, key: String, at: EpochMs, title: String) -> Self {
        .init(id: "event:\(masterID):\(key)", at: at, title: title, sourceKeys: ["event:\(masterID)"])
    }
    public static func task(id: String, day: String, at: EpochMs, title: String) -> Self {
        .init(id: "task:\(id):\(day)", at: at, title: title, sourceKeys: ["task:\(id)"])
    }
}

public struct BelongingsCheckSession: Codable, Hashable, Sendable {
    public var context: BelongingsCheckContext
    public var checkedIDs: Set<String>
    public var names: [String: String]
    public var updatedAt: EpochMs
    public var completedAt: EpochMs?
    public init(context: BelongingsCheckContext, checkedIDs: Set<String> = [], names: [String: String] = [:], updatedAt: EpochMs, completedAt: EpochMs? = nil) {
        self.context = context; self.checkedIDs = checkedIDs; self.names = names; self.updatedAt = updatedAt; self.completedAt = completedAt
    }
}

public struct BelongingsBook: Codable, Hashable, Sendable {
    public static let settingsKey = "iosBelongingsV4"
    public var version = 1
    public var items: [BelongingItem] = []
    /// event:<masterID>, task:<ID>, workplace:<ID>, everyday -> shared IDs.
    public var links: [String: [String]] = [:]
    public var checks: [String: BelongingsCheckSession] = [:]
    public var migratedChecks: Set<String> = []
    public var activeDayContexts: [String: BelongingsCheckContext] = [:]
    public init() {}
    enum CodingKeys: String, CodingKey { case version, items, links, checks, migratedChecks, activeDayContexts }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
        items = try c.decodeIfPresent([BelongingItem].self, forKey: .items) ?? []
        links = try c.decodeIfPresent([String: [String]].self, forKey: .links) ?? [:]
        checks = try c.decodeIfPresent([String: BelongingsCheckSession].self, forKey: .checks) ?? [:]
        migratedChecks = try c.decodeIfPresent(Set<String>.self, forKey: .migratedChecks) ?? []
        activeDayContexts = try c.decodeIfPresent([String: BelongingsCheckContext].self, forKey: .activeDayContexts) ?? [:]
    }
    public func item(_ id: String) -> BelongingItem? { items.first { $0.id == id } }
    public func selection(for source: String) -> [BelongingItem] { (links[source] ?? []).compactMap(item) }
    public func combinedIDs(sources: [String]) -> [String] {
        var seen = Set<String>()
        return sources.flatMap { links[$0] ?? [] }.filter { seen.insert($0).inserted }
    }
    /// Draft-created items are installed only when the owning editor saves.
    public mutating func setSelection(_ selection: [BelongingItem], for source: String) throws {
        var seen = Set<String>(); var ids: [String] = []
        for value in selection where seen.insert(value.id).inserted {
            let name = value.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.id.isEmpty, !name.isEmpty, name.count <= 100 else { throw RepositoryError("持ち物の名前は1〜100文字で入力してください") }
            if item(value.id) == nil { var copy = value; copy.name = name; items.append(copy) }
            ids.append(value.id)
        }
        links[source] = ids
    }
    public mutating func rename(_ id: String, to name: String) throws {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 100 else { throw RepositoryError("持ち物の名前は1〜100文字で入力してください") }
        guard let i = items.firstIndex(where: { $0.id == id }) else { throw RepositoryError("持ち物が見つかりません") }
        items[i].name = name
    }
    public mutating func setChecked(_ ids: [String], on: Bool, context: BelongingsCheckContext, at: EpochMs) {
        var check = checks[context.id] ?? BelongingsCheckSession(context: context, updatedAt: at)
        var changed = false
        for id in ids {
            guard let item = item(id) else { continue }
            guard check.checkedIDs.contains(id) != on else { continue }
            if on { check.checkedIDs.insert(id) } else { check.checkedIDs.remove(id) }
            check.names[id] = item.name
            changed = true
        }
        guard changed else { return }
        check.updatedAt = at; check.completedAt = nil
        checks[context.id] = check
    }
    public mutating func complete(context: BelongingsCheckContext, requiredIDs: [String], at: EpochMs) throws {
        var check = checks[context.id] ?? BelongingsCheckSession(context: context, updatedAt: at)
        guard Set(requiredIDs).isSubset(of: check.checkedIDs) else { throw RepositoryError("まだ確認していない持ち物があります") }
        if check.completedAt == nil { check.completedAt = at; check.updatedAt = at }
        checks[context.id] = check
    }
    public static func legacyID(source: String, field: String, index: Int, oldID: String? = nil) -> String {
        // UUIDs from old object lists survive a reorder. String-only slots remain source-specific.
        let slot = oldID.flatMap(UUID.init(uuidString:)).map { $0.uuidString.lowercased() } ?? String(index)
        let key = "\(source)|\(field)|\(slot)"
        return "legacy-" + key.utf8.map { String(format: "%02x", $0) }.joined()
    }
    mutating func importSource(_ source: String, extra: JSONValue, fields: [(String, [JSONValue])]) {
        if let refs = extra["belongingIDs"]?.arrayValue {
            let ids = refs.compactMap(\.stringValue)
            let names = extra["bring"]?.arrayValue?.compactMap(\.stringValue) ?? []
            for (i, id) in ids.enumerated() where item(id) == nil {
                items.append(.init(id: id, name: names.indices.contains(i) ? names[i] : "持ち物"))
            }
            var seen = Set<String>(); links[source] = ids.filter { seen.insert($0).inserted }; return
        }
        var ids: [String] = []
        for (field, values) in fields {
            for (index, value) in values.enumerated() {
                guard let raw = value.stringValue ?? value["name"]?.stringValue ?? value["title"]?.stringValue ?? value["text"]?.stringValue else { continue }
                let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty else { continue }
                let id = Self.legacyID(source: source, field: field, index: index, oldID: value["id"]?.stringValue)
                if let i = items.firstIndex(where: { $0.id == id }) { items[i].name = name }
                else { items.append(.init(id: id, name: name)) }
                ids.append(id)
            }
        }
        var seen = Set<String>(); links[source] = ids.filter { seen.insert($0).inserted }
    }
    mutating func importChecks(_ names: Set<String>, for source: String, context: BelongingsCheckContext, at: EpochMs) {
        let migrationKey = "\(source)|\(context.id)"
        guard migratedChecks.insert(migrationKey).inserted else { return }
        let ids = selection(for: source).filter { names.contains($0.name) }.map(\.id)
        guard !ids.isEmpty else { return }
        setChecked(ids, on: true, context: context, at: at)
    }
}

extension Repository {
    /// Resolves legacy content without changing or deleting the original records.
    public func belongingsSnapshot(time: DomainTime = .current) throws -> BelongingsBook {
        let settings = settings()
        var book: BelongingsBook
        if let json = settings.raw[BelongingsBook.settingsKey], json != .null { book = try json.decode(BelongingsBook.self) }
        else { book = BelongingsBook() }
        let now = clock()
        func day(_ at: EpochMs) -> String {
            let c = time.calendar.dateComponents([.year, .month, .day], from: time.date(at))
            return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
        }
        let everyday = settings.raw["iosEverydayBring"] ?? .object(["items": .array(["財布".json, "鍵".json, "スマホ".json])])
        let everydayExtra = everyday.merging(.object(["bring": everyday["items"] ?? .array([])]))
        book.importSource("everyday", extra: everydayExtra, fields: [("items", everyday["items"]?.arrayValue ?? [])])
        for (key, value) in everyday["checked"]?.objectValue ?? [:] {
            book.importChecks(Set(value.arrayValue?.compactMap(\.stringValue) ?? []), for: "everyday", context: .day(key, at: now), at: now)
        }
        for event in events() {
            let source = "event:\(event.id)", extra = event.extra ?? .object([:])
            let d = extra["spec"]?["details"]
            book.importSource(source, extra: extra, fields: [("bring", extra["bring"]?.arrayValue ?? []), ("spec.bring", d?["bring"]?.arrayValue ?? []), ("spec.packing", d?["packing"]?.arrayValue ?? [])])
            for (key, value) in extra["bringChecked"]?.objectValue ?? [:] {
                book.importChecks(Set(value.arrayValue?.compactMap(\.stringValue) ?? []), for: source, context: .event(masterID: event.id, key: key, at: Int64(key) ?? event.start, title: event.title), at: now)
            }
        }
        for task in tasks() {
            let source = "task:\(task.id)", extra = task.extra ?? .object([:]), d = extra["spec"]?["details"]
            var fields: [(String, [JSONValue])] = [("bring", extra["bring"]?.arrayValue ?? []), ("spec.bring", d?["bring"]?.arrayValue ?? []), ("spec.packing", d?["packing"]?.arrayValue ?? [])]
            if task.specType == .belongings { fields.append(("spec.items", d?["items"]?.arrayValue ?? [])) }
            book.importSource(source, extra: extra, fields: fields)
            if task.specType == .belongings, book.migratedChecks.insert("task-legacy:\(task.id)").inserted {
                let at = task.checkAt ?? task.plannedStart ?? task.onDay ?? now
                let names = Set((d?["items"]?.arrayValue ?? []).filter { $0["done"]?.boolValue == true }.compactMap { $0["name"]?.stringValue })
                book.importChecks(names, for: source, context: .task(id: task.id, day: day(at), at: at, title: task.title), at: now)
            }
        }
        for employer in employers() {
            book.importSource("workplace:\(employer.id)", extra: employer.raw, fields: [("bring", employer.raw["bring"]?.arrayValue ?? []), ("extra.bring", employer.raw["extra"]?["bring"]?.arrayValue ?? [])])
        }
        return book
    }

    public func migrateBelongings(time: DomainTime = .current) throws {
        let book = try belongingsSnapshot(time: time)
        if let existing = settings().raw[BelongingsBook.settingsKey], existing != .null,
           try existing.decode(BelongingsBook.self) == book { return }
        try store.transaction { try putBelongings(book) }
    }

    private func putBelongings(_ book: BelongingsBook) throws {
        let value = try JSONValue.from(book)
        var s = settings(); s.raw = s.raw.merging(.object([BelongingsBook.settingsKey: value])); store.putSettings(s.json)
    }
    public func belongingsExtra(_ old: JSONValue?, ids: [String], book: BelongingsBook, isChecklist: Bool = false) -> JSONValue {
        var o = old?.objectValue ?? [:]
        o["belongingIDs"] = .array(ids.map(\.json))
        o["bring"] = .array(ids.compactMap { book.item($0)?.name.json })
        if isChecklist {
            var spec = o["spec"]?.objectValue ?? [:], details = spec["details"]?.objectValue ?? [:]
            let oldItems = details["items"]?.arrayValue ?? []
            details["items"] = .array(ids.compactMap { id in
                guard let item = book.item(id) else { return nil }
                let wasDone = oldItems.first { $0["belongingID"]?.stringValue == id }?["done"]?.boolValue ?? false
                return .object(["id": id.json, "belongingID": id.json, "name": item.name.json, "done": .bool(wasDone)])
            })
            spec["details"] = .object(details); o["spec"] = .object(spec)
        }
        return .object(o)
    }
    public func saveEvent(_ value: MTEvent, isNew: Bool, belongings: [BelongingItem]) throws {
        var book = try belongingsSnapshot(); try book.setSelection(belongings, for: "event:\(value.id)")
        var event = value; event.extra = belongingsExtra(value.extra, ids: book.links["event:\(value.id)"] ?? [], book: book)
        try store.transaction { try saveEvent(event, isNew: isNew); try putBelongings(book) }
    }
    public func saveTask(_ value: MTTask, isNew: Bool, belongings: [BelongingItem]) throws {
        var book = try belongingsSnapshot(); try book.setSelection(belongings, for: "task:\(value.id)")
        var task = value; task.extra = belongingsExtra(value.extra, ids: book.links["task:\(value.id)"] ?? [], book: book, isChecklist: task.specType == .belongings)
        try store.transaction { try saveTask(task, isNew: isNew); try putBelongings(book) }
    }
    public func updateEmployer(_ id: String, name: String, pay: PayProfile, belongings: [BelongingItem]) throws {
        var book = try belongingsSnapshot(); try book.setSelection(belongings, for: "workplace:\(id)")
        try store.transaction {
            try updateEmployer(id, name: name, pay: pay)
            guard let raw = store.get(.employer, id: id) else { throw RepositoryError("勤務先が見つかりません") }
            store.put(.employer, id: id, json: belongingsExtra(raw, ids: book.links["workplace:\(id)"] ?? [], book: book))
            try putBelongings(book)
        }
    }
    public func saveEverydayBelongings(_ selection: [BelongingItem], enabled: Bool) throws {
        var book = try belongingsSnapshot(); try book.setSelection(selection, for: "everyday")
        try store.transaction {
            var s = settings(), old = settings().raw["iosEverydayBring"]?.objectValue ?? [:]
            old["enabled"] = .bool(enabled); old["items"] = .array(book.selection(for: "everyday").map { $0.name.json })
            old["belongingIDs"] = .array((book.links["everyday"] ?? []).map(\.json))
            s.raw = s.raw.merging(.object(["iosEverydayBring": .object(old)])); store.putSettings(s.json); try putBelongings(book)
        }
    }
    public func renameBelonging(_ id: String, to name: String) throws {
        var book = try belongingsSnapshot(); try book.rename(id, to: name)
        try store.transaction {
            // Compatibility names are updated with the catalog so old detail/export readers agree.
            for var event in events() where (book.links["event:\(event.id)"] ?? []).contains(id) {
                event.extra = belongingsExtra(event.extra, ids: book.links["event:\(event.id)"] ?? [], book: book)
                try saveEvent(event, isNew: false)
            }
            for var task in tasks() where (book.links["task:\(task.id)"] ?? []).contains(id) {
                task.extra = belongingsExtra(task.extra, ids: book.links["task:\(task.id)"] ?? [], book: book, isChecklist: task.specType == .belongings)
                try saveTask(task, isNew: false)
            }
            for employer in employers() where (book.links["workplace:\(employer.id)"] ?? []).contains(id) {
                store.put(.employer, id: employer.id, json: belongingsExtra(employer.raw, ids: book.links["workplace:\(employer.id)"] ?? [], book: book))
                record(.employer, employer.id, op: "put", action: "belonging-rename")
            }
            if (book.links["everyday"] ?? []).contains(id) {
                var s = settings(), old = settings().raw["iosEverydayBring"]?.objectValue ?? [:]
                old["items"] = .array(book.selection(for: "everyday").map { $0.name.json })
                old["belongingIDs"] = .array((book.links["everyday"] ?? []).map(\.json))
                s.raw = s.raw.merging(.object(["iosEverydayBring": .object(old)])); store.putSettings(s.json)
            }
            try putBelongings(book)
        }
    }
    public func addBelongingToCatalog(_ item: BelongingItem) throws {
        var book = try belongingsSnapshot(); try book.setSelection([item], for: "catalog-draft")
        book.links.removeValue(forKey: "catalog-draft")
        try store.transaction { try putBelongings(book) }
    }
    public func archiveBelonging(_ id: String) throws {
        try setBelongingArchived(id, archived: true)
    }
    public func setBelongingArchived(_ id: String, archived: Bool) throws {
        var book = try belongingsSnapshot()
        guard let index = book.items.firstIndex(where: { $0.id == id }) else { throw RepositoryError("持ち物が見つかりません") }
        book.items[index].archivedAt = archived ? (book.items[index].archivedAt ?? clock()) : nil
        try store.transaction { try putBelongings(book) }
    }
    public func activateBelongingsContext(_ context: BelongingsCheckContext, dayKey: String) throws {
        guard context.sourceKeys == nil else { return }
        var book = try belongingsSnapshot()
        guard book.activeDayContexts[dayKey] != context else { return }
        book.activeDayContexts[dayKey] = context
        try store.transaction { try putBelongings(book) }
    }
    public func setBelongingsChecked(_ ids: [String], on: Bool, context: BelongingsCheckContext) throws {
        let at = clock()
        var book = try belongingsSnapshot()
        let wasComplete = book.checks[context.id]?.completedAt != nil
        book.setChecked(ids, on: on, context: context, at: at)
        try store.transaction {
            if wasComplete, book.checks[context.id]?.completedAt == nil,
               let keys = context.sourceKeys, keys.count == 1, keys[0].hasPrefix("task:"),
               let value = task(String(keys[0].dropFirst(5))), value.specType == .belongings, value.isDone {
                let reopened = value.kind == .check ? try MyTimeCore.toggleCheck(value, at: at).task : try applyTaskAction(value, .undoFinish, at: at).task
                try saveTask(reopened, isNew: false)
            }
            try putBelongings(book)
        }
    }
    public func completeBelongings(context: BelongingsCheckContext, requiredIDs: [String]) throws {
        let at = clock()
        var book = try belongingsSnapshot(); try book.complete(context: context, requiredIDs: requiredIDs, at: at)
        try store.transaction {
            // Only a dedicated belongings task is completed here. A shared outing, general
            // task attachment, or morning run never changes other tasks' completion times.
            if let keys = context.sourceKeys, keys.count == 1, keys[0].hasPrefix("task:"),
               var value = task(String(keys[0].dropFirst(5))), value.specType == .belongings, !value.isDone {
                if value.kind == .check {
                    value = try MyTimeCore.toggleCheck(value, at: at).task
                } else {
                    if value.status == .notStarted { value = try applyTaskAction(value, .start, at: at).task }
                    value = try applyTaskAction(value, .finish, at: at).task
                }
                try saveTask(value, isNew: false)
            }
            try putBelongings(book)
        }
    }
}
