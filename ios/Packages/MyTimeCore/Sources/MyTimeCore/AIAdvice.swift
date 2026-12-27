import Foundation

// MARK: - AIからの助言
//
// AI連携（kind "advice"）が書き、1日のダッシュボードが読む短い文。
// 保存は設定の `iosAIAdvice`。10件まで・期限つき。押したときに開けるのはアプリの中（mytime://）だけ。

public struct AIAdvice: Equatable, Hashable, Sendable, Identifiable {
    public static let key = "iosAIAdvice"
    public static let limit = 10
    /// 期限を決めていないときに出しておく時間
    public static let defaultLife: EpochMs = 3 * DAY
    /// 期限に指定できる長さ
    public static let maxLife: EpochMs = 60 * DAY
    /// 開ける画面（アプリの mytime:// の入口と同じ）
    static let hosts: Set<String> = ["event", "task", "checkpoint", "route", "morning", "belongings", "night", "cleaning", "payroll", "today", "calendar"]

    public var id: String
    public var title: String
    public var body: String
    /// この日にだけ出す（その日の 0:00）。nil は期限まで毎日
    public var day: EpochMs?
    public var expiresAt: EpochMs
    public var link: String?
    public var createdAt: EpochMs

    public init(id: String, title: String, body: String, day: EpochMs? = nil, expiresAt: EpochMs, link: String? = nil, createdAt: EpochMs = 0) {
        self.id = id; self.title = title; self.body = body; self.day = day
        self.expiresAt = expiresAt; self.link = link; self.createdAt = createdAt
    }

    public init?(_ json: JSONValue) {
        guard let id = json["id"]?.stringValue, !id.isEmpty, let title = json["title"]?.stringValue, !title.isEmpty,
              let expiresAt = json["expiresAt"]?.intValue else { return nil }
        let link = json["link"]?.stringValue
        self.init(id: id, title: title, body: json["body"]?.stringValue ?? "", day: json["day"]?.intValue, expiresAt: expiresAt,
                  link: link.flatMap { Self.allows($0) ? $0 : nil }, createdAt: json["createdAt"]?.intValue ?? 0)
    }

    public var json: JSONValue {
        .object(["id": id.json, "title": title.json, "body": body.json, "day": day.json,
                 "expiresAt": expiresAt.json, "link": link.json, "createdAt": createdAt.json])
    }

    public var url: URL? { link.flatMap(URL.init(string:)) }

    /// 外のサイトやほかのアプリは開かせない
    public static func allows(_ link: String) -> Bool {
        guard link.count <= 300, let parts = URLComponents(string: link), parts.scheme == "mytime",
              let host = parts.host, hosts.contains(host), parts.user == nil, parts.port == nil, parts.query == nil else { return false }
        if ["event", "task", "checkpoint", "route"].contains(host) { return parts.path.count > 1 }
        return true
    }

    /// 保存してある助言（期限切れも含む。新しい順）
    public static func all(_ settings: AppSettings) -> [AIAdvice] {
        (settings.raw[key]?.arrayValue ?? []).compactMap(AIAdvice.init).sorted { ($0.createdAt, $0.id) > ($1.createdAt, $1.id) }
    }

    /// その日の画面に出す助言。期限切れ・別の日の助言は出さない
    public static func active(_ settings: AppSettings, on day: EpochMs, now: EpochMs, time: DomainTime = .current) -> [AIAdvice] {
        all(settings).filter { advice in
            guard advice.expiresAt > now else { return false }
            if let only = advice.day { return time.isSameDay(only, day) }
            return time.startOfDay(day) >= time.startOfDay(now) && time.startOfDay(day) < advice.expiresAt
        }
    }
}

public extension Repository {
    /// 助言を閉じる
    func dismissAdvice(_ id: String) throws {
        try store.transaction {
            updateSettings { s in
                s.raw = s.raw.merging(.object([AIAdvice.key: .array(AIAdvice.all(s).filter { $0.id != id }.map(\.json))]))
            }
        }
    }
}
