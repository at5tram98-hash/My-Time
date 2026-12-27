import Foundation

// MARK: - 予定・タスク以外を AI連携で読み書きする
//
// どの種類も「平らな1件」（id・type・項目）にして渡し、同じ形で受け取る。書くときは元の保存の形へ戻す。
// 1回の依頼の中の変更は AIDraft に順に重ね、全部が正しいと分かってから、まとめて保存する。

/// 反映するときの端末の状態。アプリが作って渡す（コアは UserDefaults や制限の仕組みを知らない）
public struct AIContext: Equatable, Sendable {
    /// 実行中のデバイスコントロール。ここにあるものは、連携から終わらせることも弱めることもできない
    public struct Running: Equatable, Sendable {
        public var tasks: Set<String>
        public var events: Set<String>
        public var morning: Bool
        public var night: Bool
        public init(tasks: Set<String> = [], events: Set<String> = [], morning: Bool = false, night: Bool = false) {
            self.tasks = tasks; self.events = events; self.morning = morning; self.night = night
        }
        public var isActive: Bool { !tasks.isEmpty || !events.isEmpty || morning || night }
    }
    /// 許可した端末の設定の今の値（決めていないものは入れない）
    public var device: [String: JSONValue]
    /// 夜の準備をまだ保存していないときの雛形
    public var nightTemplate: JSONValue?
    public var running: Running
    /// 読むだけの状態（デバイスコントロールが使えるかなど）
    public var status: [String: JSONValue]
    /// 住所や名前も渡す・書ける（「全期間の記録を共有」がオン）
    public var personal: Bool

    public init(device: [String: JSONValue] = [:], nightTemplate: JSONValue? = nil, running: Running = Running(),
                status: [String: JSONValue] = [:], personal: Bool = false) {
        self.device = device; self.nightTemplate = nightTemplate; self.running = running; self.status = status; self.personal = personal
    }

    /// お気に入りの場所（端末の設定。ここでは配列で渡す）
    public static let placesKey = "places.favorites"

    static let busy = "デバイスコントロールの制限を実行中のため、終わるまで変えられません"
    /// 実行中でも変えてよい項目（制限の始まり・終わり・対象に関わらないもの）
    private static let harmless: Set<String> = ["title", "notes", "tags", "color", "urls", "bring", "flagged", "priority", "icon", "meetingUrl", "category"]

    func check(_ change: ChatGPTTransfer.Change, _ repo: Repository) throws {
        guard running.isActive else { return }
        let safe = change.action == .edit && Set(change.changedFields).isSubset(of: Self.harmless)
        switch change.kind {
        case .task:
            guard !safe else { return }
            let task = repo.task(change.id)
            if running.tasks.contains(change.id) || running.morning && task?.specType == .morning || running.night && task?.isAutoNight == true {
                throw RepositoryError(Self.busy)
            }
        case .event:
            if !safe, running.events.contains(change.id) { throw RepositoryError(Self.busy) }
        case .deviceControl:
            if change.id == "lock.morning" && running.morning || change.id == "night.lockPhone" && running.night { throw RepositoryError(Self.busy) }
        case .night:
            if running.night { throw RepositoryError(Self.busy) }
        case .morning:
            // 工程を減らして早く終わらせることもできないようにする
            if running.morning { throw RepositoryError(Self.busy) }
        default: break
        }
    }

    /// 取り消しも同じ（実行中のものに触る取り消しは断る）
    func checkUndo(_ rows: [(entity: EntityName?, id: String, before: JSONValue?, after: JSONValue?)], device: Set<String>) throws {
        guard running.isActive else { return }
        for row in rows {
            let bad: Bool
            switch row.entity {
            case .task:
                let task = (row.after ?? row.before).map(MTTask.init)
                bad = running.tasks.contains(row.id) || running.morning && task?.specType == .morning || running.night && task?.isAutoNight == true
            case .event: bad = running.events.contains(row.id)
            case nil: bad = running.night && row.id == "settings:iosNight" || running.morning && ["settings:iosMorning", "settings:" + MorningDaySteps.key].contains(row.id)
            default: bad = false
            }
            if bad { throw RepositoryError(Self.busy) }
        }
        if running.morning && device.contains("lock.morning") { throw RepositoryError(Self.busy) }
    }
}

final class AIDraft {
    typealias Kind = ChatGPTTransfer.Kind
    let repo: Repository
    let context: AIContext
    private var lists: [Kind: [JSONValue]] = [:]
    private var touched: [Kind: [String]] = [:]

    init(_ repo: Repository, _ context: AIContext) { self.repo = repo; self.context = context }

    // MARK: 読む

    func list(_ kind: Kind) throws -> [JSONValue] {
        if let known = lists[kind] { return known }
        let made: [JSONValue]
        switch kind {
        case .workplace: made = try workplaces()
        case .place: made = (context.device[AIContext.placesKey]?.arrayValue ?? []).filter { $0["id"]?.stringValue != nil }
        case .setting, .notification, .deviceControl: made = settingRows(kind)
        case .morning: made = try morningRows()
        case .night: made = nightRows()
        case .cleaning: made = try cleaningRows()
        case .belongings: made = try belongingRows()
        case .advice: made = AIAdvice.all(repo.settings()).map(\.json)
        case .event, .task, .checkpoint, .record: made = []
        }
        // 決めていない項目も null で見せる（何が書けるか分かるように）
        let full = made.map { row -> JSONValue in
            guard let shape = AIShape.find(kind, row["type"]?.stringValue) else { return row }
            var o = row.objectValue ?? [:]
            for field in shape.fields where o[field.key] == nil && field.key != "position" { o[field.key] = .null }
            return .object(o)
        }
        lists[kind] = full
        return full
    }

    static func revision(_ row: JSONValue) -> String {
        SHA256.hex(JSONValue.object((row.objectValue ?? [:]).filter { $0.key != "position" && $0.key != "revision" }).canonical)
    }

    /// 渡す形（revision と並び順つき。住所などは許可があるときだけ）
    func shown(_ kind: Kind) throws -> [JSONValue] {
        var counts: [String: Int] = [:]
        return try list(kind).map { row in
            var o = row.objectValue ?? [:]
            o["revision"] = Self.revision(row).json
            let type = row["type"]?.stringValue
            if AIShape.find(kind, type)?.field("position") != nil {
                let n = counts[type ?? "", default: 0]
                o["position"] = .number(Double(n)); counts[type ?? ""] = n + 1
            }
            if !context.personal, kind == .workplace || kind == .place {
                for key in ["address", "latitude", "longitude", "lat", "lng", "memo"] { o[key] = nil }
            }
            return .object(o)
        }
    }

    private func workplaces() throws -> [JSONValue] {
        let book = try repo.belongingsSnapshot()
        return try repo.employers().map { e in
            var o = try JSONValue.from(e.pay).objectValue ?? [:]
            o["id"] = e.id.json; o["name"] = e.name.json
            o["belongings"] = .array(book.selection(for: "workplace:\(e.id)").map { $0.name.json })
            return .object(o)
        }
    }

    private func settingRows(_ kind: Kind) -> [JSONValue] {
        let raw = repo.settings().raw
        return AISetting.all.filter { $0.kind == kind && (context.personal || !$0.personal) }.map { s in
            let stored: JSONValue?
            switch s.store {
            case .device(let key): stored = context.device[key]
            case .app(let path): stored = path.dropFirst().reduce(raw[path[0]]) { $0?[$1] }
            }
            var o: [String: JSONValue] = ["id": s.id.json, "label": s.label.json, "value": s.shown(stored), "use": s.rule.usable.json]
            if s.readOnly { o["readOnly"] = .bool(true) }
            return .object(o)
        }
    }

    private func morningRows() throws -> [JSONValue] {
        let routine = try repo.loadMorningRoutine()
        var out: [JSONValue] = [.object(["id": "routine".json, "type": "routine".json, "bufferMinutes": .number(Double(routine.bufferMinutes))])]
        out += try routine.alarms.map { try row($0, "alarm") }
        out += try routine.steps.map { try row($0, "step") }
        out += repo.morningDaySteps().days.sorted { $0.key < $1.key }.map {
            JSONValue.object(["id": $0.key.json, "type": "day".json, "steps": .array($0.value.map(\.json))])
        }
        return out
    }

    private var nightBase: JSONValue {
        if let saved = repo.settings().raw["iosNight"], saved.objectValue != nil { return saved }
        return context.nightTemplate ?? .object(["steps": .array([]), "startMinute": .number(1320), "history": .array([]), "lockPhone": .bool(false),
                                                 "weekdays": .array((0...6).map { .number(Double($0)) })])
    }
    private func nightRows() -> [JSONValue] {
        let base = nightBase
        let days = (base["weekdays"]?.arrayValue ?? []).compactMap(\.intValue).sorted()
        return [.object(["id": "routine".json, "type": "routine".json, "startMinute": base["startMinute"] ?? .null,
                         "weekdays": .array(days.map(\.json))])]
            + (base["steps"]?.arrayValue ?? []).map { $0.merging(.object(["type": "step".json])) }
    }

    private var cleaningBase: CleaningBook {
        get throws {
            guard let saved = repo.settings().raw["iosCleaning"], !saved.isNull else { return .template() }
            do { return try saved.decode(CleaningBook.self) }
            catch { throw RepositoryError("清掃の保存データを読み取れませんでした。元のデータを保持しています") }
        }
    }
    private func cleaningRows() throws -> [JSONValue] {
        try cleaningBase.areas.flatMap { area -> [JSONValue] in
            let head = JSONValue.object(["id": area.id.json, "type": "area".json, "name": area.name.json, "symbol": area.symbol.json])
            return try [head] + area.items.map { try row($0, "item").merging(.object(["areaID": area.id.json])) }
        }
    }

    private func belongingRows() throws -> [JSONValue] {
        let book = try repo.belongingsSnapshot()
        let everyday = repo.settings().raw["iosEverydayBring"]
        func names(_ source: String) -> JSONValue { .array(book.selection(for: source).map { $0.name.json }) }
        var out: [JSONValue] = [
            .object(["id": "everyday".json, "type": "list".json, "name": "いつもの持ち物".json, "items": names("everyday"),
                     "enabled": everyday?["enabled"] ?? .bool(true)]),
            .object(["id": "class:all".json, "type": "list".json, "name": "授業すべて".json, "items": names("class:all")]),
        ]
        out += book.links.keys.filter { $0.hasPrefix("class:name:") }.sorted().map {
            JSONValue.object(["id": $0.json, "type": "list".json, "name": String($0.dropFirst("class:name:".count)).json, "items": names($0)])
        }
        return out + book.items.map {
            JSONValue.object(["id": $0.id.json, "type": "item".json, "name": $0.name.json, "category": $0.category.json, "archived": .bool($0.archivedAt != nil)])
        }
    }

    private func row<T: Encodable>(_ value: T, _ type: String) throws -> JSONValue {
        try JSONValue.from(value).merging(.object(["type": type.json]))
    }

    // MARK: 確かめる

    func change(_ kind: Kind, _ action: ChatGPTTransfer.Action, id: String, entry: JSONValue, now: EpochMs) throws -> ChatGPTTransfer.Change {
        let rows = try list(kind)
        let current = rows.first { $0["id"]?.stringValue == id }
        let setting = AISetting.byID[id].flatMap { $0.kind == kind ? $0 : nil }
        let isSetting = [.setting, .notification, .deviceControl].contains(kind)
        var patch = entry["fields"]?.objectValue ?? [:]

        if action != .add {
            guard let current else {
                if isSetting { throw RepositoryError("設定「\(id)」が見つかりません。id は \(Self.collection(kind)) の一覧から選んでください") }
                throw RepositoryError("ID「\(id)」の\(kind.label)が見つかりません。\(Self.collection(kind)) を読み直してください")
            }
            let given = entry["revision"]?.stringValue
            // 設定は値を1つ決めるだけなので、revision を省ける
            guard given == Self.revision(current) || isSetting && given == nil else {
                throw RepositoryError("「\(current["name"]?.stringValue ?? current["label"]?.stringValue ?? kind.label)」は読んだあとに変わりました。読み直して、新しい revision を付けてください")
            }
        }
        // 形（type）を決める
        let shapes = AIShape.all.filter { $0.kind == kind }
        let typeName = action == .add ? patch["type"]?.stringValue : current?["type"]?.stringValue
        if action == .add || patch["type"]?.stringValue == typeName { patch["type"] = nil }
        guard let shape = shapes.count == 1 ? shapes[0] : shapes.first(where: { $0.type == typeName }) else {
            throw RepositoryError("type「\(typeName ?? "")」は使えません。使える値：\(shapes.compactMap(\.type).joined(separator: "・"))。例：\"type\":\"\(shapes.first?.type ?? "")\"")
        }
        guard shape.actions.contains(action) else {
            throw RepositoryError("\(shape.label)には \(action.rawValue) を使えません。使える操作：\(shape.actions.map(\.rawValue).joined(separator: "・"))")
        }
        if setting?.readOnly == true { throw RepositoryError("「\(setting?.label ?? id)」は AI からは変えられません。My Time の画面で変えてください") }

        if action == .delete {
            guard entry["fields"] == nil else { throw RepositoryError("削除に変更項目は指定できません") }
            if id == "everyday" || id == "class:all" { throw RepositoryError("この一覧は削除できません。items を空の配列にしてください") }
            return ChatGPTTransfer.Change(kind: kind, action: action, id: id, before: current, after: nil, changedFields: [], affectsSeries: false, relatedTasks: 0)
        }
        let allowed = shape.fields.map(\.key)
        let unknown = Set(patch.keys).subtracting(allowed)
        guard !patch.isEmpty, unknown.isEmpty else { throw AIProblem.fields(Array(unknown), allowed: allowed) }
        for (key, value) in patch.sorted(by: { $0.key < $1.key }) {
            if isSetting, let setting {
                try AIField("value", setting.label, setting.rule).check(value)
            } else if let field = shape.field(key) { try field.check(value) }
        }
        if action == .add {
            let missing = shape.fields.filter { $0.required && patch[$0.key] == nil }
            guard missing.isEmpty else {
                throw RepositoryError("\(shape.label)の追加には \(missing.map { "\($0.key)（\($0.label)）" }.joined(separator: "・")) が必要です")
            }
            try checkNewID(id, shape, rows)
        }
        var next = current?.objectValue ?? Self.defaults(shape)
        next["id"] = id.json
        if let type = shape.type { next["type"] = type.json }
        for (key, value) in patch {
            if isSetting, let old = next[key], old.objectValue != nil, case .object? = setting?.rule { next[key] = old.merging(value) }
            else { next[key] = value }
        }
        try normalize(&next, kind, id: id, patch: patch, now: now)
        return ChatGPTTransfer.Change(kind: kind, action: action, id: id, before: current, after: .object(next),
                                      changedFields: patch.keys.sorted(), affectsSeries: false, relatedTasks: 0)
    }

    private func checkNewID(_ id: String, _ shape: AIShape, _ rows: [JSONValue]) throws {
        guard !rows.contains(where: { $0["id"]?.stringValue == id }) else { throw RepositoryError("ID「\(id)」はもう使われています。変えるときは edit を使ってください") }
        switch (shape.kind, shape.type) {
        case (.morning, "day"):
            guard Self.day(id) != nil else { throw RepositoryError("id は yyyy-MM-dd の日付にしてください。例：2026-12-28") }
        case (.belongings, "list"):
            guard id.hasPrefix("class:name:"), id.count > "class:name:".count, id.count <= 200 else {
                throw RepositoryError("追加できる一覧は授業ごとの持ち物だけです。id の例：class:name:経営学")
            }
        default:
            guard UUID(uuidString: id) != nil else { throw RepositoryError("新規追加には未使用のUUIDを指定してください。id を省くと自動で付きます") }
        }
    }

    private static func defaults(_ shape: AIShape) -> [String: JSONValue] {
        var o: [String: JSONValue] = [:]
        switch (shape.kind, shape.type) {
        case (.workplace, _): o = (try? JSONValue.from(PayProfile()).objectValue) ?? [:]; o["belongings"] = .array([])
        case (.place, _): o = ["address": "".json, "symbol": "star.fill".json]
        case (_, "step"): o = ["group": "".json, "enabled": .bool(true)]
        case (.morning, "alarm"): o = ["enabled": .bool(true), "weekdays": .array([]), "snoozeMinutes": .number(5), "label": "".json]
        case (.cleaning, "area"): o = ["symbol": "square.grid.2x2.fill".json]
        case (.belongings, "item"): o = ["archived": .bool(false)]
        case (.advice, _): o = ["body": "".json]
        default: break
        }
        for field in shape.fields where o[field.key] == nil && field.key != "position" { o[field.key] = .null }
        return o
    }

    private func normalize(_ next: inout [String: JSONValue], _ kind: Kind, id: String, patch: [String: JSONValue], now: EpochMs) throws {
        func trimmed(_ key: String) { if let s = next[key]?.stringValue { next[key] = s.trimmingCharacters(in: .whitespacesAndNewlines).json } }
        trimmed("name")
        switch kind {
        case .workplace:
            // ID を省いた行にも、毎回同じ ID を付ける（確かめたときと保存するときで変わらないように）
            for (key, base) in [("breakRules", JSONValue.object(["inclusive": .bool(false)])),
                                ("premiums", .object(["thresholdMinutes": .number(480), "fromMinute": .number(1320), "toMinute": .number(300),
                                                      "weekdays": .array([.number(0), .number(6)])]))] {
                guard let list = next[key]?.arrayValue else { continue }
                next[key] = .array(list.enumerated().map { i, v in .object(["id": "\(id)-\(key)-\(i)".json]).merging(base).merging(v) })
            }
        case .advice:
            let day = next["day"]?.intValue.map { DomainTime.current.startOfDay($0) }
            next["day"] = day.json
            if next["createdAt"]?.intValue == nil { next["createdAt"] = now.json }
            if next["expiresAt"]?.intValue == nil { next["expiresAt"] = (day.map { max($0, now) + DAY } ?? now + AIAdvice.defaultLife).json }
            guard let until = next["expiresAt"]?.intValue, until > now, until <= now + AIAdvice.maxLife else {
                throw RepositoryError("期限（expiresAt）は、今より後の60日以内にしてください。例：\(now + DAY)")
            }
        case .notification:
            if id == "pref.sound.scenes" {
                let scenes = next["value"]?.objectValue ?? [:], known = SoundScene.allCases.map(\.rawValue)
                let bad = scenes.keys.filter { !known.contains($0) }.sorted()
                guard bad.isEmpty else { throw RepositoryError("場面「\(bad.joined(separator: "・"))」は使えません。使える場面：\(known.joined(separator: "・"))。例：{\"leave\":\"wood\"}") }
                guard ![SoundScene.wake, .wakecheck].contains(where: { scenes[$0.rawValue]?.stringValue == SoundChoice.silentValue }) else {
                    throw RepositoryError("起床（wake・wakecheck）は無音にできません。音色か standard を選んでください")
                }
            }
            if id == "policy.mutedCalendars" {
                let known = Set(repo.calendars().map(\.id))
                let bad = (next["value"]?.arrayValue ?? []).compactMap(\.stringValue).filter { !known.contains($0) }
                guard bad.isEmpty else { throw RepositoryError("カレンダー「\(bad.joined(separator: "・"))」が見つかりません。使える ID：\(known.sorted().joined(separator: "・"))") }
            }
        case .setting:
            if id == "pref.classDepartWeekday" {
                guard next["value"]?.objectValue?.keys.allSatisfy({ ["0", "1", "2", "3", "4", "5", "6"].contains($0) }) == true else {
                    throw RepositoryError("曜日は 0（日）〜6（土）で指定してください。例：{\"1\":480}")
                }
            }
        default: break
        }
    }

    // MARK: 重ねる

    func apply(_ change: ChatGPTTransfer.Change) throws {
        var rows = try list(change.kind)
        let index = rows.firstIndex { $0["id"]?.stringValue == change.id }
        if let after = change.after {
            var o = after.objectValue ?? [:]
            let position = o.removeValue(forKey: "position")?.intValue.map(Int.init)
            let value = JSONValue.object(o)
            if let position {
                if let index { rows.remove(at: index) }
                let same = rows.indices.filter { rows[$0]["type"] == value["type"] }
                rows.insert(value, at: position < same.count ? same[position] : (same.last.map { $0 + 1 } ?? rows.count))
            } else if let index { rows[index] = value } else { rows.append(value) }
        } else if let index {
            rows.remove(at: index)
            if change.kind == .cleaning { rows.removeAll { $0["areaID"]?.stringValue == change.id } }
        }
        if change.kind == .advice {
            rows = Array(rows.sorted { ($0["createdAt"]?.intValue ?? 0) > ($1["createdAt"]?.intValue ?? 0) }.prefix(AIAdvice.limit))
        }
        lists[change.kind] = rows
        touched[change.kind, default: []].append(change.id)
        // 保存の形に戻せるか、ここで確かめる（保存の途中で失敗させない）
        switch change.kind {
        case .cleaning: _ = try cleaningBook()
        case .morning: _ = try morningRoutine()
        case .workplace: if let after = change.after { _ = try pay(after) }
        default: break
        }
    }

    private func rows(_ kind: Kind, _ type: String) throws -> [JSONValue] { try list(kind).filter { $0["type"]?.stringValue == type } }
    /// null の項目を外して読む（決めていない、の意味）
    private func decode<T: Decodable>(_ row: JSONValue, over old: JSONValue? = nil, as type: T.Type) throws -> T {
        let merged = (old ?? .object([:])).merging(row).objectValue ?? [:]
        do { return try JSONValue.object(merged.filter { !$0.value.isNull }).decode(T.self) }
        catch { throw RepositoryError("「\(row["name"]?.stringValue ?? "項目")」の形が正しくありません。editableSchema の例に合わせてください") }
    }

    private func pay(_ row: JSONValue) throws -> PayProfile { try decode(row, as: PayProfile.self) }

    private func cleaningBook() throws -> CleaningBook {
        var book = try cleaningBase
        let items = try rows(.cleaning, "item"), areas = try rows(.cleaning, "area")
        let known = Set(areas.compactMap { $0["id"]?.stringValue })
        if let lost = items.first(where: { !known.contains($0["areaID"]?.stringValue ?? "") }) {
            throw RepositoryError("場所「\(lost["areaID"]?.stringValue ?? "")」が見つかりません。使える areaID：\(known.sorted().joined(separator: "・"))")
        }
        let old = try Dictionary(book.areas.flatMap(\.items).map { ($0.id, try JSONValue.from($0)) }, uniquingKeysWith: { a, _ in a })
        let edited = try areas.map { area -> CleaningArea in
            let id = area["id"]?.stringValue ?? ""
            return CleaningArea(id: id, name: area["name"]?.stringValue ?? "", symbol: area["symbol"]?.stringValue ?? "square.grid.2x2.fill",
                                items: try items.filter { $0["areaID"]?.stringValue == id }.map {
                                    try decode($0, over: old[$0["id"]?.stringValue ?? ""], as: CleaningItem.self)
                                })
        }
        try book.updateAreas(edited, basedOn: book.areas)
        return book
    }

    private func morningRoutine() throws -> MorningRoutine {
        var routine = try repo.loadMorningRoutine()
        routine.alarms = try rows(.morning, "alarm").map { try decode($0, as: MorningAlarm.self) }
        guard routine.alarms.count <= MorningRoutine.maxAlarms else {
            throw RepositoryError("起床アラームは\(MorningRoutine.maxAlarms)件までです。いまあるものを edit で変えるか、delete で減らしてください")
        }
        routine.steps = try rows(.morning, "step").map { try decode($0, as: MorningStep.self) }
        routine.bufferMinutes = try Int(rows(.morning, "routine").first?["bufferMinutes"]?.intValue ?? 0)
        let usable = Set(routine.enabledSteps.map(\.id))
        for id in Set(touched[.morning] ?? []) {
            guard let day = try rows(.morning, "day").first(where: { $0["id"]?.stringValue == id }) else { continue }
            let picked = (day["steps"]?.arrayValue ?? []).compactMap(\.stringValue)
            guard !picked.isEmpty, picked.allSatisfy(usable.contains) else {
                throw RepositoryError("使える朝の工程を1つ以上選んでください。使える ID：\(routine.enabledSteps.map(\.id).joined(separator: "・"))")
            }
        }
        return routine
    }

    // MARK: 保存

    /// まとめて保存し、端末の設定に書く値を返す（端末への書き込みは、保存できたあとにアプリがする）
    func commit() throws -> [String: JSONValue] {
        var device: [String: JSONValue] = [:]
        for kind in Kind.connected {
            guard let ids = touched[kind], !ids.isEmpty else { continue }
            switch kind {
            case .workplace: try commitWorkplaces(ids)
            case .place: device[AIContext.placesKey] = .array(try list(.place).map { v in JSONValue.object((v.objectValue ?? [:]).filter { !$0.value.isNull }) })
            case .setting, .notification, .deviceControl: try commitSettings(kind, ids, &device)
            case .morning:
                try repo.saveMorningConfiguration(try morningRoutine())
                for id in ids {
                    guard let day = Self.day(id) else { continue }
                    let picked = try rows(.morning, "day").first { $0["id"]?.stringValue == id }?["steps"]?.arrayValue?.compactMap(\.stringValue)
                    try repo.setMorningSteps(picked.map(Set.init), on: day)
                }
            case .night:
                let routine = try rows(.night, "routine").first
                let steps = try rows(.night, "step").map { try JSONValue.from(try decode($0, as: MorningStep.self)) }
                put("iosNight", nightBase.merging(.object(["steps": .array(steps), "startMinute": routine?["startMinute"] ?? .null,
                                                           "weekdays": routine?["weekdays"] ?? .array([])])))
            case .cleaning: put("iosCleaning", try JSONValue.from(try cleaningBook()))
            case .belongings: try commitBelongings(ids)
            case .advice:
                let now = repo.clock()
                put(AIAdvice.key, .array(try list(.advice).filter { ($0["expiresAt"]?.intValue ?? 0) > now }))
            case .event, .task, .checkpoint, .record: break
            }
        }
        return device
    }

    private func put(_ key: String, _ value: JSONValue) {
        repo.updateSettings { $0.raw = $0.raw.merging(.object([key: value])) }
    }

    private func commitSettings(_ kind: Kind, _ ids: [String], _ device: inout [String: JSONValue]) throws {
        for id in ids {
            guard let setting = AISetting.byID[id], let value = try list(kind).first(where: { $0["id"]?.stringValue == id })?["value"] else { continue }
            switch setting.store {
            case .device(let key): device[key] = value
            case .app(let path):
                guard path.count > 1 else { put(path[0], value); continue }
                var root = repo.settings().raw[path[0]] ?? .null
                if path[0] == "iosNight" { root = nightBase }
                // 通知の設定は、全部の項目がそろっていないと読めない
                if path[0] == "iosNotificationPolicy" { root = try JSONValue.from(NotificationPolicy()).merging(root.objectValue == nil ? .object([:]) : root) }
                if root.objectValue == nil { root = .object([:]) }
                var leaf = value
                if case .object = setting.rule, let old = root[path[1]], old.objectValue != nil { leaf = old.merging(value) }
                put(path[0], root.merging(.object([path[1]: leaf])))
            }
        }
    }

    private func commitWorkplaces(_ ids: [String]) throws {
        for id in ids {
            guard let row = try list(.workplace).first(where: { $0["id"]?.stringValue == id }) else { try repo.deleteEmployer(id); continue }
            let name = row["name"]?.stringValue ?? "", profile = try pay(row)
            if repo.store.get(.employer, id: id) == nil { _ = try repo.saveEmployer(name: name, id: id) }
            let names = (row["belongings"]?.arrayValue ?? []).compactMap(\.stringValue), source = "workplace:\(id)"
            let book = try repo.belongingsSnapshot()
            if names == book.selection(for: source).map(\.name) { try repo.updateEmployer(id, name: name, pay: profile) }
            else { try repo.updateEmployer(id, name: name, pay: profile, belongings: select(names, source, book)) }
        }
    }

    private func commitBelongings(_ ids: [String]) throws {
        // 先に物、あとで一覧（同じ依頼で足した物を、一覧から名前で選べるように）
        let all = try list(.belongings)
        let isList = { (id: String) in id == "everyday" || id.hasPrefix("class:") }
        for id in ids.filter({ !isList($0) }) + ids.filter(isList) {
            let row = all.first { $0["id"]?.stringValue == id }
            let book = try repo.belongingsSnapshot()
            if isList(id) {
                let picked = select((row?["items"]?.arrayValue ?? []).compactMap(\.stringValue), id, book)
                if id == "everyday" { try repo.saveEverydayBelongings(picked, enabled: row?["enabled"]?.boolValue ?? true) }
                else { try repo.saveBelongingsSelection(picked, source: id) }
                continue
            }
            guard let row else { try repo.archiveBelonging(id); continue }
            let name = row["name"]?.stringValue ?? "", category = row["category"]?.stringValue
            if let old = book.item(id) {
                if old.name != name || old.category != category { try repo.updateBelonging(id, name: name, category: category) }
            } else {
                var item = BelongingItem(id: id, name: name)
                item.category = category
                try repo.addBelongingToCatalog(item)
            }
            let archived = row["archived"]?.boolValue == true
            if archived != (book.item(id)?.archivedAt != nil) { try repo.setBelongingArchived(id, archived: archived) }
        }
    }

    /// 名前から持ち物を選ぶ。もう一覧にある物 → 登録してある同じ名前の物 → 新しい物
    private func select(_ names: [String], _ source: String, _ book: BelongingsBook) -> [BelongingItem] {
        var own = book.selection(for: source), used = Set<String>()
        return names.compactMap { raw in
            let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { return nil }
            let item: BelongingItem
            if let i = own.firstIndex(where: { $0.name == name && !used.contains($0.id) }) { item = own.remove(at: i) }
            else { item = book.items.first { $0.archivedAt == nil && $0.name == name && !used.contains($0.id) } ?? BelongingItem(id: repo.newId(), name: name) }
            used.insert(item.id)
            return item
        }
    }

    static func day(_ id: String, time: DomainTime = .current) -> EpochMs? {
        let parts = id.split(separator: "-").compactMap { Int($0) }
        guard id.count == 10, parts.count == 3,
              let date = time.calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])) else { return nil }
        let at = EpochMs(date.timeIntervalSince1970 * 1000)
        return MorningDaySteps.dayKey(at, time: time) == id ? at : nil
    }

    static func collection(_ kind: Kind) -> String {
        switch kind {
        case .event: return "events"
        case .task: return "tasks"
        case .checkpoint: return "checkpoints"
        case .workplace: return "workplaces"
        case .place: return "places"
        case .setting: return "settings"
        case .notification: return "notificationSettings"
        case .deviceControl, .morning, .night, .cleaning, .belongings, .advice: return kind.rawValue
        case .record: return "records"
        }
    }
}
