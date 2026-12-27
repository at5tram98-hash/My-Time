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
        /// 端末の設定（UserDefaults）。トランザクションの外なので、アプリが保存のあとに書く
        fileprivate var device: [String: Row] = [:]
        fileprivate var hasInterveningChanges = false
        public var isEmpty: Bool { changes.isEmpty && device.isEmpty }
        /// 反映したあとに端末へ書く値と、元に戻すときに書く値（null は「決めていない」に戻す）
        public var deviceAfter: [String: JSONValue] { device.mapValues { $0.after ?? .null } }
        public var deviceBefore: [String: JSONValue] { device.mapValues { $0.before ?? .null } }

        public func followed(by next: Undo) -> Undo {
            var conflict = hasInterveningChanges || next.hasInterveningChanges
            func joined<K: Hashable>(_ first: [K: Row], _ second: [K: Row]) -> [K: Row] {
                var result = first
                for (key, row) in second {
                    if let previous = result[key] {
                        if previous.after != row.before { conflict = true }
                        result[key] = previous.before == row.after && !conflict ? nil : Row(before: previous.before, after: row.after)
                    } else {
                        result[key] = row
                    }
                }
                return result
            }
            let records = joined(changes, next.changes), settings = joined(device, next.device)
            return Undo(changes: records, device: settings, hasInterveningChanges: conflict)
        }
    }

    static func applyWithUndo(_ preview: Preview, to repository: Repository) throws -> (count: Int, undo: Undo) {
        var count = 0
        var undo = Undo()
        try repository.store.transaction {
            let before = undoSnapshot(repository)
            let applied = try applyCollecting(preview, to: repository)
            count = applied.count
            let old = preview.deviceValues
            let device = applied.device.filter { old[$0.key] != $0.value }.map { ($0.key, Undo.Row(before: old[$0.key], after: $0.value)) }
            let after = undoSnapshot(repository)
            let keys = Set(before.keys).union(after.keys)
            let differences = keys.compactMap { key -> (Undo.Key, Undo.Row)? in
                guard before[key] != after[key] else { return nil }
                return (key, Undo.Row(before: before[key], after: after[key]))
            }
            undo = Undo(changes: Dictionary(uniqueKeysWithValues: differences), device: Dictionary(uniqueKeysWithValues: device))
        }
        return (count, undo)
    }

    /// context：今の端末の設定と、実行中の制限。端末の設定を戻すのは、これが成功したあとにアプリがする（deviceBefore）
    static func undo(_ undo: Undo, in repository: Repository, context: AIContext = AIContext()) throws {
        guard !undo.hasInterveningChanges else { throw RepositoryError("反映の間に別の変更があるため、元に戻せません") }
        guard !undo.isEmpty else { return }
        guard undo.device.allSatisfy({ (context.device[$0.key] ?? .null) == ($0.value.after ?? .null) }) else {
            throw RepositoryError("反映後に設定が変わっているため、元に戻せません")
        }
        try context.checkUndo(undo.changes.map { ($0.key.entity, $0.key.id, $0.value.before, $0.value.after) }, device: Set(undo.device.keys))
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
        for entity in EntityName.allCases {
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
        let keys = AISetting.appRoots.union([BelongingsBook.settingsKey, "iosEverydayBring", "iosMorning", MorningDaySteps.key, "autoMorningSkip",
                                             "iosCleaning", "iosNight", AIAdvice.key])
        for key in keys {
            rows[Undo.Key(entity: nil, id: "settings:" + key)] = settings[key]
        }
        return rows
    }
}
