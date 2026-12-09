import Foundation

public extension ChatGPTTransfer {
    struct Pending: Identifiable, Equatable, Sendable {
        public let id: String
        public let created: EpochMs
        public let payload: JSONValue
    }

    static func pending(_ response: JSONValue, resolved: [String: JSONValue]) throws -> [Pending] {
        guard let rows = response["pending"]?.arrayValue else {
            throw RepositoryError("同期結果を読み取れませんでした")
        }
        var seen = Set<String>()
        return rows.compactMap { row in
            guard let id = row["id"]?.stringValue, !id.isEmpty, resolved[id] == nil,
                  let created = row["created"]?.intValue, created >= 0,
                  let payload = row["payload"], payload.objectValue != nil, seen.insert(id).inserted else { return nil }
            return Pending(id: id, created: created, payload: payload)
        }.sorted { ($0.created, $0.id) < ($1.created, $1.id) }
    }

    static func remainingResults(_ queued: [String: JSONValue], acknowledged: [String: JSONValue]) -> [String: JSONValue] {
        queued.filter { acknowledged[$0.key] != $0.value }
    }

    struct Undo {
        fileprivate struct Key: Hashable {
            let entity: EntityName?
            let id: String
            var isCheckpoint: Bool { entity == nil && !id.hasPrefix("settings:") }
        }

        fileprivate struct Row {
            let before: JSONValue?
            let after: JSONValue?
        }

        fileprivate var changes: [Key: Row] = [:]
        fileprivate var hasInterveningChanges = false
        public var isEmpty: Bool { changes.isEmpty }

        public func followed(by next: Undo) -> Undo {
            var result = changes
            var conflict = hasInterveningChanges || next.hasInterveningChanges
            for (key, row) in next.changes {
                if let previous = result[key] {
                    if previous.after != row.before { conflict = true }
                    result[key] = previous.before == row.after && !conflict ? nil : Row(before: previous.before, after: row.after)
                } else {
                    result[key] = row
                }
            }
            return Undo(changes: result, hasInterveningChanges: conflict)
        }
    }

    static func applyWithUndo(_ preview: Preview, to repository: Repository) throws -> (count: Int, undo: Undo) {
        var count = 0
        var undo = Undo()
        try repository.store.transaction {
            let before = undoSnapshot(repository)
            count = try apply(preview, to: repository)
            let after = undoSnapshot(repository)
            let keys = Set(before.keys).union(after.keys)
            let differences = keys.compactMap { key -> (Undo.Key, Undo.Row)? in
                guard before[key] != after[key] else { return nil }
                return (key, Undo.Row(before: before[key], after: after[key]))
            }
            undo = Undo(changes: Dictionary(uniqueKeysWithValues: differences))
        }
        return (count, undo)
    }

    static func undo(_ undo: Undo, in repository: Repository) throws {
        guard !undo.hasInterveningChanges else { throw RepositoryError("反映の間に別の変更があるため、元に戻せません") }
        guard !undo.isEmpty else { return }
        let store = repository.store
        try store.transaction {
            let current = undoSnapshot(repository)
            guard undo.changes.allSatisfy({ current[$0.key] == $0.value.after }) else {
                throw RepositoryError("反映後に別の変更があるため、元に戻せません")
            }
            var settings = repository.settings()
            var changedSettings = false
            let sorted = undo.changes.sorted { lhs, rhs in
                (lhs.key.entity?.rawValue ?? "", lhs.key.id) < (rhs.key.entity?.rawValue ?? "", rhs.key.id)
            }
            for (key, row) in sorted {
                if let entity = key.entity {
                    if let before = row.before {
                        store.put(entity, id: key.id, json: before)
                    } else {
                        store.delete(entity, id: key.id)
                    }
                    repository.record(entity, key.id, op: row.before == nil ? "delete" : "put", action: "undo")
                } else if key.isCheckpoint {
                    var points = settings.raw[checkpointsKey]?.arrayValue ?? []
                    if let index = points.firstIndex(where: { $0["id"]?.stringValue == key.id }) {
                        if let before = row.before { points[index] = before }
                        else { points.remove(at: index) }
                    } else if let before = row.before {
                        points.append(before)
                    }
                    settings.raw = settings.raw.merging(.object([checkpointsKey: .array(points)]))
                    changedSettings = true
                } else {
                    var values = settings.raw.objectValue ?? [:]
                    values[String(key.id.dropFirst("settings:".count))] = row.before
                    settings.raw = .object(values)
                    changedSettings = true
                }
            }
            if changedSettings { store.putSettings(settings.json) }
        }
    }

    private static func undoSnapshot(_ repository: Repository) -> [Undo.Key: JSONValue] {
        var rows: [Undo.Key: JSONValue] = [:]
        for entity in [EntityName.event, .task, .subtask] {
            for record in repository.store.all(entity) {
                if let id = record["id"]?.stringValue { rows[Undo.Key(entity: entity, id: id)] = record }
            }
        }
        let settings = repository.settings().raw
        for checkpoint in settings[checkpointsKey]?.arrayValue ?? [] {
            if let id = checkpoint["id"]?.stringValue {
                rows[Undo.Key(entity: nil, id: id)] = checkpoint
            }
        }
        // These settings can change while applying an event, task or morning operation.
        // Delivery acknowledgements and import receipts are processed separately.
        for key in [BelongingsBook.settingsKey, "iosMorning", "autoMorningSkip"] {
            rows[Undo.Key(entity: nil, id: "settings:" + key)] = settings[key]
        }
        return rows
    }
}
