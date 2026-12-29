import Foundation

// MARK: - AI連携で渡す一覧（recordsJSON）・1項目の変更（field-v1）・結果の返し方

extension ChatGPTTransfer {
    // MARK: 使える値の説明

    /// 予定・タスク・チェックポイントの項目：日本語の名前・使える値・例
    static func usage(_ key: String, _ kind: Kind, _ calendars: Set<String> = []) -> (label: String, use: String, example: JSONValue) {
        let time = "時刻（epoch ミリ秒の整数）", at = JSONValue.number(1_798_383_600_000)
        let minutes = "0〜1440 の整数（分）"
        switch key {
        case "title": return ("タイトル", "1〜200文字の文字列", "歯医者".json)
        case "notes": return ("メモ", "20000文字までの文字列", "".json)
        case "calendarId":
            return ("カレンダー", (calendars.isEmpty ? "calendars にある id" : calendars.sorted().joined(separator: "・")) + (kind == .task ? "。null も可" : ""), MTCalendar.selfId.json)
        case "timeZone": return ("タイムゾーン", "IANA の名前", "Asia/Tokyo".json)
        case "start", "plannedStart", "autoStartAt": return ("開始", time + (kind == .task ? "。null で消す" : ""), at)
        case "end", "plannedEnd", "autoEndAt": return ("終了", time + (kind == .task ? "。null で消す" : ""), at)
        case "at", "checkAt": return ("時刻", time, at)
        case "onDay": return ("日付だけ", "その日の 0:00 の" + time + "。null で消す", at)
        case "deadline": return ("締切", time + "。null で消す", at)
        case "allDay", "hideAfterEnd", "flagged", "checked", "shiftPending", "autoStart", "alarm", "lockPhone":
            let names = ["allDay": "終日", "hideAfterEnd": "終了後に隠す", "flagged": "フラグ", "checked": "確認済み", "shiftPending": "仮シフト",
                         "autoStart": "時刻になったら自動で開始", "alarm": "アラーム", "lockPhone": "デバイスロック"]
            return (names[key] ?? key, "true か false", .bool(true))
        case "location", "subjectName", "room", "category": return (["room": "教室", "subjectName": "科目", "category": "カテゴリー"][key] ?? "場所", "500文字までの文字列。null で消す", "例".json)
        case "employerId": return ("勤務先", "workplaces にある id。null で外す", .null)
        case "eventId": return ("内包先の予定", "予定の id。null で外す", .null)
        case "icon": return ("アイコン", "SF Symbols の名前（1〜100文字）", "star.fill".json)
        case "place": return ("場所", "名前の文字列か {name, address, lat, lng}。null で消す", "京都駅".json)
        case "color": return ("色", "#RRGGBB。null で消す", "#0A84FF".json)
        case "repeat":
            return ("繰り返し", "daily・weekdays・weekly" + (kind == .task ? " か {freq, interval, byWeekday, until}" : "") + "。null で消す", "daily".json)
        case "recurrence":
            return ("繰り返し", "{freq: daily・weekly・monthly, interval: 1〜366, byWeekday: 0（日）〜6（土）の配列, until: 時刻か null}。null で消す",
                    .object(["freq": "weekly".json, "interval": .number(1), "byWeekday": .array([.number(1)])]))
        case "notifyBefore", "notifyMinutesBefore": return ("通知", minutes + "。null で消す", .number(10))
        case "travelMinutes": return ("移動時間", minutes + "。null で消す", .number(30))
        case "estimateMinutes": return ("見積時間", "1〜10000 の整数（分）。null で消す", .number(30))
        case "priority": return ("優先度", "0〜3 の整数", .number(1))
        case "tags": return ("タグ", "文字列の配列（100件・各200文字まで）", .array(["例".json]))
        case "bring": return ("持ち物", "名前の配列（100件・各200文字まで）", .array(["財布".json]))
        case "notifies": return ("通知", "何分前かの整数（0〜1440）の配列（20件まで）", .array([.number(10), .number(60)]))
        case "meetingUrl": return ("会議のリンク", "https:// の URL。null で消す", "https://example.com/meet".json)
        case "urls": return ("リンク", "{id, title, url} の配列（30件まで。url は https://）", .array([.object(["id": "1".json, "title": "資料".json, "url": "https://example.com".json])]))
        case "kind": return ("タスクの種類", "do（実行）か check（確認）", "do".json)
        case "spec":
            let types = specs(for: kind)
            return ("種類", "{type, details}。\(kind.label)で使える type：\(types.map { "\($0.id.rawValue)（\($0.name)）" }.joined(separator: "・"))",
                    .object(["type": (types.first?.id.rawValue ?? "").json, "details": .object([:])]))
        case "studio": return ("自分の種類", "{typeId, version, values}。studioTypes の id と version を使う", .object(["typeId": "ID".json, "version": .number(1), "values": .object([:])]))
        case "taskAction": return ("タスクの操作", "start・pause・resume・finish・undoFinish・undoStart・undoResume", "start".json)
        case "progress": return ("進捗", "0〜1 の数", .number(0.5))
        case "subtasks": return ("サブタスク", "{id, title, done, plannedStart, plannedEnd, estimateMinutes} の配列。新しいものは id に UUID", .array([]))
        case "subSchedule":
            return ("詳細スケジュール",
                    "{id, lane, title, startMin, endMin, done, place, color, route} の配列（200件まで）。送った配列で全部を置きかえるので、残す項目も入れる。id は項目ごとに別の文字列（省くと自動）。"
                    + "startMin・endMin は予定の開始からの分。lane は event（予定）か task（タスク）。"
                    + "移動は route に経路を入れる：{legs: [{mode, from, to, line, headsign, platform, stops, minutes, wait, color}], fare}。"
                    + "mode は walk・bus・subway・train・car・bike・plane・ship。minutes（乗る・歩く分）は必須、wait は乗る前に待つ分。"
                    + "きれいに見せるコツ：出発から到着までを1件にまとめ、乗り換えも同じ legs の中に乗る順で入れる。乗り場までの徒歩も1区間にする。"
                    + "line は「市バス46系統」「地下鉄烏丸線」「阪急京都線」の形、from・to は停留所や駅の名前だけ、headsign は行き先（行きは付けない）、platform は「1番線」「Bのりば」、fare は円。"
                    + "分からない値は作らずに省く。endMin・色・駅の数は経路から自動で入る",
                    .array([
                        .object(["id": "1".json, "title": "受付".json, "startMin": .number(0), "endMin": .number(15)]),
                        .object(["id": "2".json, "title": "四条へ移動".json, "startMin": .number(15), "route": .object([
                            "fare": .number(490),
                            "legs": .array([
                                .object(["mode": "walk".json, "from": "本館".json, "to": "上賀茂神社前".json, "minutes": .number(5)]),
                                .object(["mode": "bus".json, "line": "市バス4系統".json, "from": "上賀茂神社前".json, "to": "北大路".json, "headsign": "京都駅".json, "wait": .number(3), "minutes": .number(15)]),
                                .object(["mode": "subway".json, "line": "地下鉄烏丸線".json, "from": "北大路".json, "to": "四条".json, "headsign": "竹田".json, "platform": "1番線".json, "wait": .number(4), "minutes": .number(10)]),
                            ]),
                        ])]),
                    ]))
        default: return (key, "対応していない項目です", .null)
        }
    }

    /// 新しく作るときに使える種類
    private static func specs(for kind: Kind) -> [SpecDef] { SPEC_PICKABLE.filter { $0.isEvent == (kind == .event) } }

    /// 無くなった種類の代わり
    static func replacement(for type: SpecTypeId) -> String {
        switch type {
        case .interview: return "meeting（打ち合わせ）か appointment（予約）"
        case .talk, .seminar: return "class（大学の授業。details.kind に「\(type == .talk ? "プレゼン・発表" : "授業")」）"
        case .club: return "happening（イベント）か outing（遊び）"
        case .project: return "work（作業）か planning（計画・立案）"
        default: return "ほかの種類"
        }
    }

    // MARK: 一覧

    /// 渡す説明。AI はこれを読めば、どの種類をどう書けるかが分かる
    public static func editableSchema() -> [JSONValue] {
        var out: [JSONValue] = [.object([
            "id": "howTo".json, "label": "書き方".json,
            "note": "mytime_propose_changes の changes に {action, kind, id, revision, fields} を入れます。add は id と revision を省けます（UUID は自動）。edit・delete は一覧の id と revision が必要です。設定（setting・notification・deviceControl）の edit は revision を省けます。結果と理由は aiResults か mytime_change_status で読めます".json,
            "example": .object(["action": "edit".json, "kind": "setting".json, "id": "pref.travelBuffer".json, "fields": .object(["value": .number(15)])]),
        ])]
        for kind in Kind.allCases {
            var keys = Array(kind.fieldKeys)
            if kind == .task { keys += ["taskAction", "progress", "subtasks"] }
            out.append(.object([
                "id": kind.rawValue.json, "kind": kind.rawValue.json, "label": kind.label.json, "collection": AIDraft.collection(kind).json,
                "actions": .array(["add".json, "edit".json, "delete".json]),
                "fields": .array(keys.sorted().map { key in
                    let help = usage(key, kind)
                    return JSONValue.object(["key": key.json, "label": help.label.json, "use": help.use.json, "example": help.example])
                }),
            ]))
        }
        for shape in AIShape.all {
            out.append(.object([
                "id": (shape.kind.rawValue + (shape.type.map { ".\($0)" } ?? "")).json, "kind": shape.kind.rawValue.json, "type": shape.type.json,
                "label": shape.label.json, "collection": AIDraft.collection(shape.kind).json,
                "actions": .array(shape.actions.map(\.rawValue.json)), "fields": .array(shape.fields.map(\.schema)), "note": shape.note.json,
            ]))
        }
        // 1項目の変更（mytime_edit_field）だけで変えられる表
        for (entity, fields) in recordFields.sorted(by: { $0.key.table < $1.key.table }) {
            out.append(.object(["id": entity.table.json, "label": "1項目だけの変更".json, "collection": entity.table.json, "fields": .array(fields.map(\.schema))]))
        }
        out.append(.object([
            "id": "specTypes".json, "label": "新しく使える種類".json,
            "event": .array(specs(for: .event).map(\.id.rawValue.json)), "task": .array(specs(for: .task).map(\.id.rawValue.json)),
            "removed": .object(Dictionary(uniqueKeysWithValues: SPEC_REMOVED.map { ($0.rawValue, replacement(for: $0).json) })),
        ]))
        return out
    }

    /// 渡す一覧。鍵・トークン・連携の接続設定は、選んで入れる作りなので混ざらない
    /// - extended：「全期間の記録を共有」がオン。全期間の予定・タスクなども渡す
    public static func collections(_ repo: Repository, context: AIContext, extended: Bool) -> [String: [JSONValue]] {
        let draft = AIDraft(repo, context)
        var out: [String: [JSONValue]] = ["editableSchema": editableSchema(), "aiResults": results(repo.settings())]
        for kind in Kind.connected {
            // 1つが読めなくても、ほかは渡す
            out[AIDraft.collection(kind)] = (try? draft.shown(kind)) ?? []
        }
        if !context.status.isEmpty {
            out["deviceControl", default: []].insert(.object(context.status.merging(["id": "status".json, "label": "今の状態".json, "readOnly": .bool(true)]) { _, b in b }), at: 0)
        }
        guard extended else { return out }
        for entity in EntityName.allCases {
            out[entity.table] = repo.store.all(entity).map(withoutSecrets).sorted { recency($0) > recency($1) }
        }
        if let history = repo.settings().raw["iosCleaning"]?["history"]?.arrayValue { out["cleaningHistory"] = history.map(withoutSecrets) }
        if let history = repo.settings().raw["iosMorning"]?["history"]?.arrayValue { out["morningHistory"] = history.map(withoutSecrets) }
        return out
    }

    private static let secretWords = ["secret", "password", "token", "authorization", "credential", "apikey", "privatekey", "passcode", "mailbody", "rawmail",
                                      "gmail", "chatgpt", "cookie", "accountnumber", "cardnumber", "authkey", "accesskey", "lockcode"]
    private static let secretNames: Set<String> = ["pin", "cvv", "cvc", "otp"]

    /// 鍵やパスワードらしい名前の項目を、深いところまで取り除く
    static func withoutSecrets(_ value: JSONValue) -> JSONValue {
        switch value {
        case .array(let xs): return .array(xs.map(withoutSecrets))
        case .object(let o):
            return .object(o.filter { key, _ in
                let name = key.lowercased().filter { $0.isLetter || $0.isNumber }
                return !secretNames.contains(name) && !secretWords.contains { name.contains($0) }
            }.mapValues(withoutSecrets))
        default: return value
        }
    }

    private static func recency(_ v: JSONValue) -> Int64 {
        v["start"]?.intValue ?? v["plannedStart"]?.intValue ?? v["checkAt"]?.intValue ?? v["at"]?.intValue ?? v["startedAt"]?.intValue ?? v["updatedAt"]?.intValue ?? 0
    }

    // MARK: 大きさ

    /// 送れる大きさに収める。大きすぎるときは、全期間の記録 → 過ぎた予定 → 遠い予定の順に落とし、同期は続ける。
    /// 落としたときは `truncated` に、どこを何件落としたかを書く
    public static func fitted(_ snapshot: JSONValue, records: [String: [JSONValue]], maxBytes: Int, now: EpochMs) -> JSONValue {
        var wire = snapshot.objectValue ?? [:], records = records
        var dropped: [String: Int] = [:]
        func size(_ v: JSONValue) -> Int { v.canonical.utf8.count }
        func assembled() -> JSONValue {
            var o = wire
            o["recordsJSON"] = JSONValue.object(records.mapValues { .array($0) }).canonical.json
            if !dropped.isEmpty { o["truncated"] = .object(dropped.mapValues { .number(Double($0)) }) }
            return .object(o)
        }
        /// 後ろから（＝先に落としてよいものから）、必要な分だけ外す
        func trim(_ list: [JSONValue], _ over: inout Int, _ name: String, escaped: Bool) -> [JSONValue] {
            var kept = list
            while over > 0, let last = kept.popLast() {
                over -= size(escaped ? last.canonical.json : last) + 1
                dropped[name, default: 0] += 1
            }
            return kept
        }
        // 全期間の記録は新しい順に並べてあるので、後ろが古い
        let extras = ["morningHistory", "cleaningHistory"] + EntityName.allCases.map(\.table).filter { $0 != "events" && $0 != "tasks" && $0 != "subjects" } + ["tasks", "events", "subjects"]
        for _ in 0..<4 {
            let value = assembled()
            var over = size(value) - maxBytes
            guard over > 0 else { return value }
            over += 2_000
            for name in extras where over > 0 {
                guard let list = records[name] else { continue }
                records[name] = trim(list, &over, name, escaped: true)
                if records[name]?.isEmpty == true { records[name] = nil }
            }
            for name in ["checkpointOccurrences", "occurrences", "task"] where over > 0 {
                guard let list = wire[name]?.arrayValue else { continue }
                // 今日以降を近い順、そのあとに過ぎたものを新しい順。日時の無いタスクは残す
                func rank(_ v: JSONValue) -> Int64 {
                    let at = recency(v)
                    if at == 0 { return -1 }
                    return at >= now - DAY ? at - now + DAY : 2 * 7_258_118_400_000 - at
                }
                wire[name] = .array(trim(list.sorted { rank($0) < rank($1) }, &over, name, escaped: false))
            }
            for name in ["belongings", "settings", "editableSchema", "aiResults"] where over > 0 {
                guard let list = records[name] else { continue }
                records[name] = trim(list, &over, name, escaped: true)
            }
        }
        // それでも入らないときは、一覧なしで予定だけを送る
        records = [:]
        let small = assembled()
        return size(small) <= maxBytes ? small : .object(wire.mapValues { $0.arrayValue == nil ? $0 : .array([]) })
    }

    // MARK: 結果と理由

    public static let resultsKey = "iosAIResults"
    static let maxResults = 50

    /// 依頼の結果と理由を残す（新しいものから50件）。AI はこれを読んで直せる
    public static func addResult(_ id: String, applied: Bool, reason: String? = nil, at: EpochMs, settings: inout AppSettings) {
        var row: [String: JSONValue] = ["id": id.json, "status": (applied ? "applied" : "rejected").json, "at": at.json]
        if let reason = reason.map({ String($0.prefix(1_500)) }), !applied {
            row["reason"] = reason.json
            row["fix"] = fix(for: reason).json
        }
        let rest = results(settings).filter { $0["id"]?.stringValue != id }
        settings.raw = settings.raw.merging(.object([resultsKey: .array(Array(([.object(row)] + rest).prefix(maxResults)))]))
    }

    public static func results(_ settings: AppSettings) -> [JSONValue] { settings.raw[resultsKey]?.arrayValue ?? [] }
    public static func fix(for reason: String) -> String { AIProblem.fix(reason) }

    // MARK: 1項目の変更（field-v1）

    enum FieldEdit {
        case record(Change)
        case change(JSONValue)
    }

    /// 表の記録で、1項目だけ変えられるもの（予定・タスクなどは、いつもの変更として扱う）
    private static let recordFields: [EntityName: [AIField]] = [
        .calendar: [.init("name", "名前", .text(1...100)), .init("color", "色", .color), .init("visible", "表示", .bool), .init("icon", "アイコン", .text(1...100))],
        .subtask: [.init("title", "タイトル", .text(1...200))],
        .subject: [.init("name", "名前", .text(1...200)), .init("room", "教室", .nullable(.text(0...200))), .init("memo", "メモ", .nullable(.text(0...20_000))),
                   .init("notes", "メモ", .nullable(.text(0...20_000)))],
        .category: [.init("name", "名前", .text(1...100)), .init("color", "色", .color), .init("icon", "アイコン", .text(1...100))],
        .studioType: [.init("name", "名前", .text(1...100))],
    ]

    static func fieldEdit(_ input: JSONValue, _ repo: Repository, _ draft: AIDraft) throws -> FieldEdit {
        guard let collection = input["collection"]?.stringValue, let id = input["id"]?.stringValue, let field = input["field"]?.stringValue,
              !id.isEmpty, id.count <= 500 else {
            throw RepositoryError("collection・id・field が必要です")
        }
        /// サーバーは値を JSON の文字列にして渡す
        func value(_ key: String) throws -> JSONValue {
            guard let text = input[key]?.stringValue else { return input[key] ?? .null }
            guard let parsed = try? JSONValue.parse(text) else {
                throw RepositoryError("\(key) を JSON として読めません。例：\"\\\"新しい名前\\\"\" や \"15\"")
            }
            return parsed
        }
        let before = try value("before"), after = try value("after")
        func same(_ current: JSONValue?) throws {
            guard (current ?? .null) == before else {
                throw RepositoryError("「\(field)」は読んだあとに変わりました（今の値：\(String((current ?? .null).canonical.prefix(80)))）。読み直してから送り直してください")
            }
        }
        func edit(_ kind: Kind, _ revision: String) -> FieldEdit {
            .change(.object(["format": "my-time-changes-v1".json, "changes": .array([.object([
                "action": "edit".json, "kind": kind.rawValue.json, "id": id.json, "revision": revision.json, "wholeSeries": .bool(true),
                "fields": .object([field: after]),
            ])])]))
        }
        if let kind = [Kind.event, .task, .checkpoint].first(where: { AIDraft.collection($0) == collection }) {
            guard let current = (activeRecords(repo)[kind] ?? []).first(where: { $0["id"]?.stringValue == id }) else {
                throw RepositoryError("ID「\(id)」の\(kind.label)が見つかりません。\(collection) を読み直してください")
            }
            try same(fields(kind, current)[field])
            return edit(kind, revision(current))
        }
        let name = collection == EntityName.employer.table ? AIDraft.collection(.workplace) : collection
        if let kind = Kind.connected.first(where: { AIDraft.collection($0) == name }) {
            guard let current = try draft.list(kind).first(where: { $0["id"]?.stringValue == id }) else {
                throw RepositoryError("ID「\(id)」の\(kind.label)が見つかりません。\(collection) を読み直してください")
            }
            try same(current[field])
            return edit(kind, AIDraft.revision(current))
        }
        guard let entity = EntityName.allCases.first(where: { $0.table == collection }), let allowed = recordFields[entity] else {
            let usable = [Kind.event, .task, .checkpoint].map(AIDraft.collection) + Kind.connected.map(AIDraft.collection) + recordFields.keys.map(\.table).sorted()
            throw RepositoryError("collection「\(collection)」は変えられません。使える値：\(usable.joined(separator: "・"))")
        }
        guard let rule = allowed.first(where: { $0.key == field }) else { throw AIProblem.fields([field], allowed: allowed.map(\.key)) }
        guard let current = repo.store.get(entity, id: id) else { throw RepositoryError("ID「\(id)」が見つかりません。\(collection) を読み直してください") }
        try same(current[field])
        try rule.check(after)
        return .record(Change(kind: .record, action: .edit, id: "\(entity.table)/\(id)", before: current, after: current.merging(.object([field: after])),
                              changedFields: [field], affectsSeries: false, relatedTasks: 0))
    }

    static func writeRecord(_ change: Change, _ value: JSONValue, _ repo: Repository) throws {
        guard let slash = change.id.firstIndex(of: "/"), let entity = EntityName.allCases.first(where: { $0.table == change.id[..<slash] }) else {
            throw RepositoryError("記録が見つかりません")
        }
        let id = String(change.id[change.id.index(after: slash)...])
        repo.store.put(entity, id: id, json: value.merging(.object(["updatedAt": repo.clock().json])))
        repo.record(entity, id, op: "put", action: "update", detail: change.before.map { ["snapshot": $0] })
    }

    /// 確認の画面に出す、項目の日本語の名前
    public static func fieldLabel(_ change: Change, _ key: String) -> String? {
        if let setting = AISetting.byID[change.id], setting.kind == change.kind { return "値" }
        if change.kind == .record { return recordFields.values.joined().first { $0.key == key }?.label }
        let type = (change.after ?? change.before)?["type"]?.stringValue
        return AIShape.find(change.kind, type)?.field(key)?.label
    }
}
