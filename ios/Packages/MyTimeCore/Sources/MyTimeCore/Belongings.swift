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
    public var occurrenceKey: String?
    public init(id: String, at: EpochMs, title: String, sourceKeys: [String]? = nil, occurrenceKey: String? = nil) {
        self.id = id; self.at = at; self.title = title; self.sourceKeys = sourceKeys; self.occurrenceKey = occurrenceKey
    }
    public static func morning(runID: String, finishedAt: EpochMs) -> Self {
        .init(id: "morning:\(runID)", at: finishedAt, title: "朝の持ち物チェック")
    }
    public static func day(_ day: String, at: EpochMs) -> Self { .init(id: "day:\(day)", at: at, title: "今日の持ち物") }
    public static func event(masterID: String, key: String, at: EpochMs, title: String) -> Self {
        .init(id: "event:\(masterID):\(key)", at: at, title: title, sourceKeys: ["event:\(masterID)"], occurrenceKey: key)
    }
    public static func task(id: String, day: String, at: EpochMs, title: String) -> Self {
        .init(id: "task:\(id):\(day)", at: at, title: title, sourceKeys: ["task:\(id)"])
    }
}

public struct BelongingsCheckSession: Codable, Hashable, Sendable {
    public var context: BelongingsCheckContext
    public var checkedIDs: Set<String>
    public var names: [String: String]
    public var checkedAt: [String: EpochMs]?
    public var requiredNames: [String: String]?
    public var updatedAt: EpochMs
    public var completedAt: EpochMs?
    public init(context: BelongingsCheckContext, checkedIDs: Set<String> = [], names: [String: String] = [:], updatedAt: EpochMs, completedAt: EpochMs? = nil) {
        self.context = context; self.checkedIDs = checkedIDs; self.names = names; self.updatedAt = updatedAt; self.completedAt = completedAt
    }

    public func isComplete(for required: Set<String>) -> Bool {
        guard completedAt != nil, !required.isEmpty, required.isSubset(of: checkedIDs) else { return false }
        return requiredNames.map { Set($0.keys) == required } ?? true
    }

    public var recordedIDs: Set<String> {
        requiredNames.map { Set($0.keys) } ?? checkedIDs
    }

    public func recordedName(_ id: String) -> String? { requiredNames?[id] ?? names[id] }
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
    public static func occurrenceSource(masterID: String, key: String) -> String { "occurrence:\(masterID):\(key)" }
    public func eventSource(masterID: String, key: String? = nil) -> String {
        if let key, key != "one" {
            let occurrence = Self.occurrenceSource(masterID: masterID, key: key)
            if links[occurrence] != nil { return occurrence }
        }
        return "event:\(masterID)"
    }
    public func combinedIDs(sources: [String]) -> [String] {
        var seen = Set<String>()
        return sources.flatMap { links[$0] ?? [] }.filter { seen.insert($0).inserted }
    }
    /// 登録先と履歴のIDは維持し、出発時の表示と確認だけを同名でまとめる。
    public func packingIDs(sources: [String]) -> [String] {
        var seen = Set<String>()
        let names = packingNames
        return combinedIDs(sources: sources).filter { seen.insert(names[$0] ?? $0).inserted }
    }

    public var packingNames: [String: String] {
        Dictionary(items.map { ($0.id, $0.name.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.widthInsensitive, .caseInsensitive], locale: Locale(identifier: "ja_JP"))) },
            uniquingKeysWith: { first, _ in first })
    }

    public func packedTimes(on day: EpochMs, time: DomainTime = .current) -> [String: EpochMs] {
        let names = packingNames
        var byName: [String: EpochMs] = [:]
        for session in checks.values where time.isSameDay(session.context.at, day) {
            for id in session.checkedIDs {
                guard let name = names[id] else { continue }
                let at = session.checkedAt?[id] ?? session.updatedAt
                byName[name] = max(at, byName[name] ?? at)
            }
        }
        return names.compactMapValues { byName[$0] }
    }

    public func recentChecks(matching rawQuery: String = "", completedOnly: Bool = false) -> [BelongingsCheckSession] {
        let query = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        return checks.values.filter { check in
            (!completedOnly || check.completedAt != nil) &&
                (query.isEmpty || check.context.title.localizedStandardContains(query) ||
                 check.recordedIDs.contains { check.recordedName($0)?.localizedStandardContains(query) == true })
        }.sorted { ($0.updatedAt, $0.context.id) > ($1.updatedAt, $1.context.id) }
    }

    /// Draft-created items are installed only when the owning editor saves.
    public mutating func setSelection(_ selection: [BelongingItem], for source: String) throws {
        var seen = Set<String>(); var ids: [String] = []
        for value in selection where seen.insert(value.id).inserted {
            let name = value.name.trimmingCharacters(in: .whitespacesAndNewlines)
            let category = value.category?.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.id.isEmpty, !name.isEmpty, name.count <= 100 else { throw RepositoryError("持ち物の名前は1〜100文字で入力してください") }
            guard (category?.count ?? 0) <= 100 else { throw RepositoryError("分類は100文字以内で入力してください") }
            if item(value.id) == nil { var copy = value; copy.name = name; copy.category = category?.isEmpty == false ? category : nil; items.append(copy) }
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
        var check = checks[context.id].flatMap { DomainTime.current.isSameDay($0.context.at, context.at) ? $0 : nil }
            ?? BelongingsCheckSession(context: context, updatedAt: at)
        let itemsByID = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var checkedAt = check.checkedAt ?? [:]
        var changed = false
        for id in ids {
            guard check.checkedIDs.contains(id) != on else { continue }
            if on {
                guard let item = itemsByID[id] else { continue }
                check.checkedIDs.insert(id)
                check.names[id] = item.name
                checkedAt[id] = at
            } else {
                check.checkedIDs.remove(id)
                checkedAt.removeValue(forKey: id)
            }
            changed = true
        }
        guard changed else { return }
        check.checkedAt = checkedAt
        check.updatedAt = at; check.completedAt = nil; check.requiredNames = nil
        checks[context.id] = check
    }
    public mutating func complete(context: BelongingsCheckContext, requiredIDs: [String], at: EpochMs) throws {
        guard !requiredIDs.isEmpty else { throw RepositoryError("確認する持ち物がありません") }
        var check = checks[context.id].flatMap { DomainTime.current.isSameDay($0.context.at, context.at) ? $0 : nil }
            ?? BelongingsCheckSession(context: context, updatedAt: at)
        let shared = packedTimes(on: context.at)
        for id in requiredIDs where !check.checkedIDs.contains(id) {
            guard let stamp = shared[id] else { continue }
            check.checkedIDs.insert(id)
            check.names[id] = item(id)?.name
            if check.checkedAt == nil { check.checkedAt = [:] }
            check.checkedAt?[id] = stamp
        }
        let required = Set(requiredIDs)
        guard required.isSubset(of: check.checkedIDs) else { throw RepositoryError("まだ確認していない持ち物があります") }
        if !check.isComplete(for: required) {
            check.completedAt = at
            check.updatedAt = at
        }
        if check.requiredNames == nil || Set(check.requiredNames?.keys.map { $0 } ?? []) != required {
            check.requiredNames = Dictionary(uniqueKeysWithValues: required.map { ($0, check.names[$0] ?? item($0)?.name ?? "持ち物") })
        }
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
        let grouped = Dictionary(grouping: selection(for: source), by: \.name)
        // A name-only legacy check cannot prove which of two different objects was
        // checked. Preserve the old record, but require a fresh check for that ambiguity.
        let ids = names.compactMap { name in grouped[name]?.count == 1 ? grouped[name]?.first?.id : nil }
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
        var currentOccurrenceSources = Set<String>()
        for event in events() {
            let source = "event:\(event.id)", extra = event.extra ?? .object([:])
            let d = extra["spec"]?["details"]
            book.importSource(source, extra: extra, fields: [("bring", extra["bring"]?.arrayValue ?? []), ("spec.bring", d?["bring"]?.arrayValue ?? []), ("spec.packing", d?["packing"]?.arrayValue ?? [])])
            for exception in event.exceptions where exception.kind == .override {
                let overrides = exception.raw["mcpOverrides"] ?? .object([:])
                let detail = overrides["spec"]?["details"]
                guard overrides["bring"] != nil || overrides["belongingIDs"] != nil || detail?["bring"] != nil || detail?["packing"] != nil else { continue }
                let occurrenceSource = BelongingsBook.occurrenceSource(masterID: event.id, key: String(exception.originalStart))
                currentOccurrenceSources.insert(occurrenceSource)
                var effective = event.applyingOccurrence(exception).extra?.objectValue ?? [:]
                // An occurrence which only has legacy names must not inherit the master's IDs.
                effective["belongingIDs"] = overrides["belongingIDs"]
                let details = effective["spec"]?["details"]
                book.importSource(occurrenceSource, extra: .object(effective), fields: [("bring", effective["bring"]?.arrayValue ?? []), ("spec.bring", details?["bring"]?.arrayValue ?? []), ("spec.packing", details?["packing"]?.arrayValue ?? [])])
            }
            for (key, value) in extra["bringChecked"]?.objectValue ?? [:] {
                book.importChecks(Set(value.arrayValue?.compactMap(\.stringValue) ?? []), for: book.eventSource(masterID: event.id, key: key), context: .event(masterID: event.id, key: key, at: Int64(key) ?? event.start, title: event.title), at: now)
            }
        }
        // Removing an override restores inheritance. Retain catalog items and historical
        // checks, but never let an orphaned current link hide the master's current list.
        for source in Array(book.links.keys) where source.hasPrefix("occurrence:") && !currentOccurrenceSources.contains(source) {
            book.links.removeValue(forKey: source)
        }
        for task in tasks() {
            let source = "task:\(task.id)", extra = task.extra ?? .object([:]), d = extra["spec"]?["details"]
            var fields: [(String, [JSONValue])] = [("bring", extra["bring"]?.arrayValue ?? []), ("spec.bring", d?["bring"]?.arrayValue ?? []), ("spec.packing", d?["packing"]?.arrayValue ?? [])]
            if task.specType == .belongings { fields.append(("spec.items", d?["items"]?.arrayValue ?? [])) }
            book.importSource(source, extra: extra, fields: fields)
            if task.specType == .belongings, book.migratedChecks.insert("task-legacy:\(task.id)").inserted {
                let at = task.checkAt ?? task.plannedStart ?? task.onDay ?? now
                let owned = Set(book.links[source] ?? [])
                let ids = (d?["items"]?.arrayValue ?? []).enumerated().compactMap { index, value -> String? in
                    guard value["done"]?.boolValue == true else { return nil }
                    let rawID = value["id"]?.stringValue
                    let id = value["belongingID"]?.stringValue ?? rawID.flatMap { owned.contains($0) ? $0 : nil }
                        ?? BelongingsBook.legacyID(source: source, field: "spec.items", index: index, oldID: rawID)
                    return owned.contains(id) ? id : nil
                }
                book.setChecked(ids, on: true, context: .task(id: task.id, day: day(at), at: at, title: task.title), at: now)
            }
        }
        for employer in employers() {
            book.importSource("workplace:\(employer.id)", extra: employer.raw, fields: [("bring", employer.raw["bring"]?.arrayValue ?? []), ("extra.bring", employer.raw["extra"]?["bring"]?.arrayValue ?? [])])
        }
        return book
    }

    @discardableResult
    public func migrateBelongings(time: DomainTime = .current) throws -> Bool {
        let book = try belongingsSnapshot(time: time)
        if let existing = settings().raw[BelongingsBook.settingsKey], existing != .null,
           try existing.decode(BelongingsBook.self) == book { return false }
        try store.transaction { try putBelongings(book) }
        return true
    }

    private func putBelongings(_ book: BelongingsBook) throws {
        let value = try JSONValue.from(book)
        var s = settings(); s.raw = s.raw.merging(.object([BelongingsBook.settingsKey: value])); store.putSettings(s.json)
    }
    public func belongingsExtra(_ old: JSONValue?, ids: [String], book: BelongingsBook, isChecklist: Bool = false) -> JSONValue {
        var o = old?.objectValue ?? [:]
        o["belongingIDs"] = .array(ids.map(\.json))
        o["bring"] = .array(ids.compactMap { book.item($0)?.name.json })
        if o["spec"] != nil || isChecklist {
            var spec = o["spec"]?.objectValue ?? [:], details = spec["details"]?.objectValue ?? [:]
            // These old inputs are now one shared input. Their values are retained by ID
            // in the canonical bring list, so stale copies cannot reappear after a rename.
            details.removeValue(forKey: "bring"); details.removeValue(forKey: "packing")
            if isChecklist {
                let oldItems = details["items"]?.arrayValue ?? []
                details["items"] = .array(ids.compactMap { id in
                    guard let item = book.item(id) else { return nil }
                    let wasDone = oldItems.first { $0["belongingID"]?.stringValue == id }?["done"]?.boolValue ?? false
                    return .object(["id": id.json, "belongingID": id.json, "name": item.name.json, "done": .bool(wasDone)])
                })
            }
            spec["details"] = .object(details); o["spec"] = .object(spec)
        }
        return .object(o)
    }
    public func saveEvent(_ value: MTEvent, isNew: Bool, belongings: [BelongingItem]) throws {
        var book = try belongingsSnapshot(); try book.setSelection(belongings, for: "event:\(value.id)")
        var event = value; event.extra = belongingsExtra(value.extra, ids: book.links["event:\(value.id)"] ?? [], book: book)
        try store.transaction { try saveEvent(event, isNew: isNew); try putBelongings(book) }
    }
    /// 繰り返しの予定の時刻・日付を変えたとき、回ごとの持ち物の確認と「今回だけ」の持ち物も新しい回へ移す
    public func moveOccurrenceBelongings(eventId: String, by rekey: OccurrenceRekey) throws {
        var book = try belongingsSnapshot()
        let prefix = "event:\(eventId):", oncePrefix = "once:" + prefix
        var checks: [(BelongingsCheckSession, EpochMs, EpochMs)] = []
        for (id, check) in book.checks where id.hasPrefix(prefix) {
            guard let from = EpochMs(id.dropFirst(prefix.count)), let to = rekey.key(from), to != from else { continue }
            checks.append((check, from, to))
        }
        var once: [(String, String, [String])] = []
        for (id, items) in book.links where id.hasPrefix(oncePrefix) {
            guard let from = EpochMs(id.dropFirst(oncePrefix.count)), let to = rekey.key(from), to != from else { continue }
            once.append((id, oncePrefix + String(to), items))
        }
        guard !checks.isEmpty || !once.isEmpty else { return }
        // 移す先が別の回の元の場所でもよいよう、先に全部はずしてから入れる
        for (_, from, _) in checks { book.checks[prefix + String(from)] = nil }
        for (from, _, _) in once { book.links[from] = nil }
        for (check, from, to) in checks {
            var x = check
            x.context.id = prefix + String(to)
            x.context.occurrenceKey = String(to)
            if x.context.at == from { x.context.at = to }
            let oldSource = BelongingsBook.occurrenceSource(masterID: eventId, key: String(from))
            let newSource = BelongingsBook.occurrenceSource(masterID: eventId, key: String(to))
            x.context.sourceKeys = x.context.sourceKeys?.map { $0 == oldSource ? newSource : $0 }
            book.checks[x.context.id] = x
        }
        for (_, to, items) in once { book.links[to] = items }
        try store.transaction { try putBelongings(book) }
    }
    /// Legacy clients supply names. Reuse only references already owned/inherited by this
    /// source, consuming each once; never match against the global catalog by name.
    public func legacyBelongingsSelection(_ names: [String], source: String, inheriting inheritedSource: String? = nil) throws -> [BelongingItem] {
        let book = try belongingsSnapshot()
        var remaining = book.selection(for: book.links[source] != nil ? source : (inheritedSource ?? source))
        return names.compactMap { raw in
            let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { return nil }
            if let index = remaining.firstIndex(where: { $0.name == name }) { return remaining.remove(at: index) }
            return BelongingItem(id: newId(), name: name)
        }
    }
    /// Also accepts old type-specific inputs. Only fields explicitly supplied by the
    /// client are reconciled; an unrelated spec edit never recreates the source's items.
    public func legacyBelongingsSelection(changedFields: [String], previousExtra: JSONValue?, nextExtra: JSONValue?,
                                         source: String, inheriting inheritedSource: String? = nil) throws -> [BelongingItem]? {
        guard changedFields.contains("bring") || changedFields.contains("spec") else { return nil }
        let book = try belongingsSnapshot()
        let origin = book.links[source] != nil ? source : (inheritedSource ?? source)
        let existing = book.selection(for: origin)
        func name(_ value: JSONValue) -> String? {
            (value.stringValue ?? value["name"]?.stringValue ?? value["title"]?.stringValue)?.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        func resolve(_ values: [JSONValue], using candidates: [BelongingItem], field: String? = nil) throws -> [BelongingItem] {
            var remaining = candidates
            var explicitNames: [String: String] = [:]
            return try values.enumerated().compactMap { index, value in
                guard let text = name(value), !text.isEmpty else { return nil }
                let rawID = value["id"]?.stringValue
                let ownedID = rawID.flatMap { candidate in candidates.contains { $0.id == candidate } ? candidate : nil }
                let legacyID = field.flatMap { field in rawID.flatMap(UUID.init(uuidString:)) == nil ? nil : BelongingsBook.legacyID(source: origin, field: field, index: index, oldID: rawID) }
                if let id = value["belongingID"]?.stringValue ?? ownedID ?? legacyID {
                    if let previous = explicitNames[id], previous != text { throw RepositoryError("同じ持ち物IDに異なる名前が指定されています") }
                    explicitNames[id] = text
                    let known = candidates.first(where: { $0.id == id }) ?? (value["belongingID"] != nil ? book.item(id) : nil)
                    if let known {
                        guard known.name == text else { throw RepositoryError("共有した持ち物の名前は持ち物センターで変更してください。別の物に置き換える場合は、名前だけのbring入力を使ってください") }
                        remaining.removeAll { $0.id == id }
                        return known
                    }
                    // Explicit IDs establish identity; names never establish a link to
                    // another source. New legacy UUID rows receive source-specific IDs.
                    return BelongingItem(id: id, name: text)
                }
                if let i = remaining.firstIndex(where: { $0.name == text }) { return remaining.remove(at: i) }
                return BelongingItem(id: newId(), name: text)
            }
        }
        // The common input is authoritative when a client sends both old and new aliases.
        if changedFields.contains("bring") { return try resolve(nextExtra?["bring"]?.arrayValue ?? [], using: existing) }
        var changed = false
        var selected = existing
        if changedFields.contains("spec") {
            var keys = ["bring", "packing"]
            if nextExtra?["spec"]?["type"]?.stringValue == SpecTypeId.belongings.rawValue { keys.append("items") }
            if previousExtra?["belongingIDs"]?.arrayValue != nil {
                // After canonicalization these are compatibility aliases of one input.
                let changedValues = keys.compactMap { key -> (String, JSONValue)? in
                    let next = nextExtra?["spec"]?["details"]?[key]
                    guard let next, next != previousExtra?["spec"]?["details"]?[key] else { return nil }
                    return (key, next)
                }
                if !changedValues.isEmpty { return try resolve(changedValues.flatMap { $0.1.arrayValue ?? [] }, using: existing, field: changedValues.count == 1 ? "spec.\(changedValues[0].0)" : nil) }
                return nil
            }
            for key in keys {
                let next = nextExtra?["spec"]?["details"]?[key]
                let old = previousExtra?["spec"]?["details"]?[key]
                // Absence is not a request to erase independently attached belongings.
                guard let next, next != old else { continue }
                let oldValues = old?.arrayValue ?? []
                var remaining = existing, prior: [BelongingItem] = []
                for (index, value) in oldValues.enumerated() {
                    let oldID = value["belongingID"]?.stringValue ?? BelongingsBook.legacyID(source: origin, field: "spec.\(key)", index: index, oldID: value["id"]?.stringValue)
                    if let i = remaining.firstIndex(where: { $0.id == oldID }) { prior.append(remaining.remove(at: i)) }
                    else if let text = name(value), let i = remaining.firstIndex(where: { $0.name == text }) { prior.append(remaining.remove(at: i)) }
                }
                let replacing = Set(prior.map(\.id))
                selected.removeAll { replacing.contains($0.id) }
                selected.append(contentsOf: try resolve(next.arrayValue ?? [], using: prior, field: "spec.\(key)"))
                changed = true
            }
        }
        guard changed else { return nil }
        var seen = Set<String>()
        return selected.filter { seen.insert($0.id).inserted }
    }
    /// An old checklist may include explicit check results. Map each row within the same
    /// task (including duplicate names) and keep the result scoped to that task's day.
    public func importLegacyBelongingsChecks(_ values: [JSONValue], previous: [JSONValue] = [], taskID: String) throws {
        guard let task = task(taskID), task.specType == .belongings else { return }
        let time = DomainTime(timeZone: TimeZone(identifier: task.timeZone) ?? .current)
        let at = task.checkAt ?? task.plannedStart ?? task.onDay ?? clock()
        let c = time.calendar.dateComponents([.year, .month, .day], from: time.date(at))
        let day = String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
        let context = BelongingsCheckContext.task(id: task.id, day: day, at: at, title: task.title)
        var remaining = try belongingsSnapshot().selection(for: "task:\(task.id)")
        var prior = previous
        try store.transaction {
            for (index, value) in values.enumerated() {
                guard let done = value["done"]?.boolValue, let name = value["name"]?.stringValue else { continue }
                let rawID = value["id"]?.stringValue
                let ownedID = rawID.flatMap { id in remaining.contains { $0.id == id } ? id : nil }
                let legacyID = rawID.flatMap(UUID.init(uuidString:)).map { _ in BelongingsBook.legacyID(source: "task:\(task.id)", field: "spec.items", index: index, oldID: rawID) }
                let identity = value["belongingID"]?.stringValue ?? ownedID ?? legacyID
                let match = identity.flatMap { id in remaining.firstIndex { $0.id == id } } ?? (identity == nil ? remaining.firstIndex { $0.name == name } : nil)
                guard let i = match else { continue }
                let item = remaining.remove(at: i)
                let previous = prior.firstIndex { old in
                    if let explicit = value["belongingID"]?.stringValue { return old["belongingID"]?.stringValue == explicit || old["id"]?.stringValue == explicit }
                    if identity != nil, let rawID { return old["id"]?.stringValue == rawID }
                    return old["name"]?.stringValue == name
                }
                if let old = previous {
                    let before = prior.remove(at: old)
                    if before["done"]?.boolValue == done { continue }
                }
                try setBelongingsChecked([item.id], on: done, context: context)
            }
        }
    }
    public func editOccurrence(masterId: String, originalStart: EpochMs, start: EpochMs, end: EpochMs,
                               title: String? = nil, notes: String? = nil, overrides: [String: JSONValue] = [:],
                               belongings: [BelongingItem]) throws {
        var book = try belongingsSnapshot()
        let source = BelongingsBook.occurrenceSource(masterID: masterId, key: String(originalStart))
        try book.setSelection(belongings, for: source)
        let extra = belongingsExtra(.object(overrides), ids: book.links[source] ?? [], book: book)
        try store.transaction {
            try editOccurrence(masterId: masterId, originalStart: originalStart, start: start, end: end, title: title, notes: notes, overrides: extra.objectValue ?? [:])
            try putBelongings(book)
        }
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
    /// 予定・タスク・勤務先以外の持ち物のまとまり（授業すべて "class:all"・授業ごと "class:name:<名前>"・今回だけ "once:<確認>"）
    public func saveBelongingsSelection(_ selection: [BelongingItem], source: String) throws {
        guard source.hasPrefix("class:") || source.hasPrefix("once:") else { throw RepositoryError("この持ち物の一覧は保存できません") }
        var book = try belongingsSnapshot(); try book.setSelection(selection, for: source)
        if selection.isEmpty { book.links[source] = nil }
        try store.transaction { try putBelongings(book) }
    }
    /// 授業の名前ごとの持ち物の一覧の名前
    public static func classBelongingsSource(_ title: String) -> String {
        "class:name:" + title.trimmingCharacters(in: .whitespacesAndNewlines)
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
            for var event in events() {
                var changed = false
                if (book.links["event:\(event.id)"] ?? []).contains(id) {
                    event.extra = belongingsExtra(event.extra, ids: book.links["event:\(event.id)"] ?? [], book: book); changed = true
                }
                for index in event.exceptions.indices {
                    let source = BelongingsBook.occurrenceSource(masterID: event.id, key: String(event.exceptions[index].originalStart))
                    guard (book.links[source] ?? []).contains(id) else { continue }
                    let value = belongingsExtra(event.exceptions[index].raw["mcpOverrides"], ids: book.links[source] ?? [], book: book)
                    event.exceptions[index].raw = event.exceptions[index].raw.merging(.object(["mcpOverrides": value])); changed = true
                }
                if changed { try saveEvent(event, isNew: false) }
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
    public func updateBelonging(_ id: String, name: String, category: String?) throws {
        let category = category?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (category?.count ?? 0) <= 100 else { throw RepositoryError("分類は100文字以内で入力してください") }
        try store.transaction {
            try renameBelonging(id, to: name)
            var book = try belongingsSnapshot()
            guard let index = book.items.firstIndex(where: { $0.id == id }) else { throw RepositoryError("持ち物が見つかりません") }
            book.items[index].category = category?.isEmpty == false ? category : nil
            try putBelongings(book)
        }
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
        if context.id.hasPrefix("day:"), let active = book.activeDayContexts[dayKey], !active.id.hasPrefix("day:") {
            return
        }
        book.activeDayContexts[dayKey] = context
        try store.transaction { try putBelongings(book) }
    }
    public func setBelongingsChecked(_ ids: [String], on: Bool, context: BelongingsCheckContext, expectedUpdatedAt: EpochMs? = nil) throws {
        let at = clock()
        var book = try belongingsSnapshot()
        if let expectedUpdatedAt, book.checks[context.id]?.updatedAt != expectedUpdatedAt {
            throw RepositoryError("その後に確認内容が変わりました。持ち物を開き直して確認してください")
        }
        let wasComplete = book.checks[context.id]?.completedAt != nil
        if on {
            book.setChecked(ids, on: true, context: context, at: at)
        } else {
            let names = book.packingNames
            let removed = Set(ids.compactMap { names[$0] })
            let aliases = names.compactMap { removed.contains($0.value) ? $0.key : nil }
            for session in book.checks.values where DomainTime.current.isSameDay(session.context.at, context.at) &&
                !session.checkedIDs.isDisjoint(with: aliases) {
                book.setChecked(aliases, on: false, context: session.context, at: at)
            }
        }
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
