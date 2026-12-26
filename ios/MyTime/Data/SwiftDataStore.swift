import Foundation
import SwiftData
import MyTimeCore

/// 予定・タスクなどの1件。Web 版と同じ JSON をそのまま保存する（iOS 版が知らない項目も消さない）。
@Model
final class StoredRecord {
    /// `${entity}:${id}`
    @Attribute(.unique) var key: String
    /// 種類名（"calendar" など）。Core Data では `entity` という名前が「エンティティ型」と解釈され、
    /// `entity == "calendar"` の検索が失敗するため、別名で保存する
    @Attribute(originalName: "entity") var entityName: String
    var recordId: String
    var json: Data
    var updatedAt: Date

    init(entity: String, recordId: String, json: Data) {
        key = "\(entity):\(recordId)"
        entityName = entity
        self.recordId = recordId
        self.json = json
        updatedAt = .now
    }
}

/// 操作ログ（Web 版 operationLog と同じ JSON）。seq は端末内の順番
@Model
final class StoredLog {
    var seq: Int
    var json: Data
    init(seq: Int, json: Data) { self.seq = seq; self.json = json }
}

/// 未同期キュー（Web 版 outbox と同じ JSON）。同期を実装したときにそのまま送る
@Model
final class StoredOutbox {
    var seq: Int
    var json: Data
    init(seq: Int, json: Data) { self.seq = seq; self.json = json }
}

/// アプリの設定（Web 版 AppSettings と同じ JSON。1件だけ）
@Model
final class StoredSettings {
    @Attribute(.unique) var key: String
    var json: Data
    init(json: Data) { key = "app"; self.json = json }
}

enum MyTimeSchema {
    static let models: [any PersistentModel.Type] = [StoredRecord.self, StoredLog.self, StoredOutbox.self, StoredSettings.self]

    static func container(inMemory: Bool = false) throws -> ModelContainer {
        let config = ModelConfiguration("MyTime", isStoredInMemoryOnly: inMemory)
        return try ModelContainer(for: Schema(models), configurations: config)
    }
}

/// MyTimeCore の RecordStore を SwiftData で実装したもの。
/// 書き込みは `transaction` の中でまとめて保存し、途中で失敗したら変更を巻き戻す。
final class SwiftDataStore: RecordStore {
    let context: ModelContext
    private var inTransaction = false
    /// 種類ごとの解析済みの中身。1回の保存のあとの読み直しで同じ全件を何度も解析しない。書き込みではその1件だけ替え、巻き戻しで捨てる
    private var parsed: [EntityName: [JSONValue]] = [:]
    private var parsedSettings: JSONValue??
    private func forget() { parsed = [:]; parsedSettings = nil }

    init(context: ModelContext) {
        self.context = context
        context.autosaveEnabled = false
    }

    private func decode(_ data: Data) -> JSONValue? { try? JSONValue.parse(data) }

    private func record(_ entity: EntityName, _ id: String) -> StoredRecord? {
        let key = "\(entity.rawValue):\(id)"
        var d = FetchDescriptor<StoredRecord>(predicate: #Predicate { $0.key == key })
        d.fetchLimit = 1
        return (try? context.fetch(d))?.first
    }

    func all(_ entity: EntityName) -> [JSONValue] {
        if let hit = parsed[entity] { return hit }
        let name = entity.rawValue
        let d = FetchDescriptor<StoredRecord>(predicate: #Predicate { $0.entityName == name })
        // 読めなかったときは覚えない（次にもう一度読む）
        guard let rows = try? context.fetch(d) else { return [] }
        let out = rows.compactMap { decode($0.json) }
        parsed[entity] = out
        return out
    }

    func get(_ entity: EntityName, id: String) -> JSONValue? { record(entity, id).flatMap { decode($0.json) } }

    func put(_ entity: EntityName, id: String, json: JSONValue) {
        // 覚えた中身は捨てず、その1件だけ入れ替える（1件の保存のたびに全件を解析し直すと、操作が引っかかる）
        if var list = parsed.removeValue(forKey: entity) {
            if let i = list.firstIndex(where: { $0["id"]?.stringValue == id }) { list[i] = json } else { list.append(json) }
            parsed[entity] = list
        }
        if let r = record(entity, id) {
            r.json = json.data
            r.updatedAt = .now
        } else {
            context.insert(StoredRecord(entity: entity.rawValue, recordId: id, json: json.data))
        }
        saveIfNeeded()
    }

    func delete(_ entity: EntityName, id: String) {
        if var list = parsed.removeValue(forKey: entity) {
            list.removeAll { $0["id"]?.stringValue == id }
            parsed[entity] = list
        }
        if let r = record(entity, id) { context.delete(r) }
        saveIfNeeded()
    }

    private func nextSeq<T: PersistentModel>(_ type: T.Type, _ key: KeyPath<T, Int>) -> Int {
        var d = FetchDescriptor<T>(sortBy: [SortDescriptor(key, order: .reverse)])
        d.fetchLimit = 1
        return ((try? context.fetch(d))?.first.map { $0[keyPath: key] } ?? 0) + 1
    }

    func appendLog(_ entry: JSONValue) {
        context.insert(StoredLog(seq: nextSeq(StoredLog.self, \.seq), json: entry.data))
        saveIfNeeded()
    }

    func logs() -> [JSONValue] {
        ((try? context.fetch(FetchDescriptor<StoredLog>(sortBy: [SortDescriptor(\.seq)]))) ?? []).compactMap { decode($0.json) }
    }

    /// 新しい方から limit 件だけ（新しい順）
    func recentLogs(limit: Int) -> [JSONValue] {
        var d = FetchDescriptor<StoredLog>(sortBy: [SortDescriptor(\.seq, order: .reverse)])
        d.fetchLimit = max(0, limit)
        guard limit > 0 else { return [] }
        return ((try? context.fetch(d)) ?? []).compactMap { decode($0.json) }
    }

    func appendOutbox(_ entry: JSONValue) {
        context.insert(StoredOutbox(seq: nextSeq(StoredOutbox.self, \.seq), json: entry.data))
        saveIfNeeded()
    }

    func outbox() -> [JSONValue] {
        ((try? context.fetch(FetchDescriptor<StoredOutbox>(sortBy: [SortDescriptor(\.seq)]))) ?? []).compactMap { decode($0.json) }
    }

    /// 件数だけを保存先で数える（synced は常に 0 なので、全件＝同期待ち）
    func outboxCount() -> Int { (try? context.fetchCount(FetchDescriptor<StoredOutbox>())) ?? 0 }

    func settings() -> JSONValue? {
        var d = FetchDescriptor<StoredSettings>()
        d.fetchLimit = 1
        if let hit = parsedSettings { return hit }
        guard let rows = try? context.fetch(d) else { return nil }
        let out = rows.first.flatMap { decode($0.json) }
        parsedSettings = .some(out)
        return out
    }

    func putSettings(_ value: JSONValue) {
        parsedSettings = .some(value)
        var d = FetchDescriptor<StoredSettings>()
        d.fetchLimit = 1
        if let s = (try? context.fetch(d))?.first { s.json = value.data } else { context.insert(StoredSettings(json: value.data)) }
        saveIfNeeded()
    }

    func transaction(_ body: () throws -> Void) throws {
        if inTransaction { try body(); return }
        inTransaction = true
        defer { inTransaction = false }
        do {
            try body()
            try context.save()
            lastSaveError = nil
        } catch {
            context.rollback()
            forget()
            lastSaveError = error
            throw error
        }
    }

    /// 直前の保存の失敗（なければ nil）。呼び出し側はこれを見て「保存できませんでした」と知らせる
    private(set) var lastSaveError: Error?

    /// トランザクションの外の保存（設定など）。失敗したら変更を取り消し、エラーを残す（黙って成功にしない）
    private func saveIfNeeded() {
        guard !inTransaction else { return }
        do {
            try context.save()
            lastSaveError = nil
        } catch {
            context.rollback()
            forget()
            lastSaveError = error
            Task { @MainActor in Diagnostics.failure("save", error, context: "設定の保存") }
        }
    }
}
