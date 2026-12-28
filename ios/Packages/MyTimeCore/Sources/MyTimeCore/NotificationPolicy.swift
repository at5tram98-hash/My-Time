import Foundation

public enum NoticeKind: String, CaseIterable, Codable, Identifiable, Sendable {
    case event, departure, taskStart, missedStart, check, deadline, quiz
    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .event: return "予定の開始"
        case .departure: return "出発時刻"
        case .taskStart: return "タスクの開始予定"
        case .missedStart: return "タスクの開始忘れ"
        case .check: return "チェックタスク"
        case .deadline: return "締切"
        case .quiz: return "授業の小テスト"
        }
    }
}

public struct NoticeCandidate: Equatable, Sendable {
    public var id: String
    public var title: String
    public var body: String
    public var at: EpochMs
    public var alarm: Bool
    public var subtitle: String
    public var calendarID: String?
    /// 音のファイル名（数え下げなど、決まった音で鳴らすもの。無ければ種類に合わせた音）
    public var sound: String?

    public init(id: String, title: String, body: String, at: EpochMs, alarm: Bool = false,
                subtitle: String = "", calendarID: String? = nil, sound: String? = nil) {
        self.id = id
        self.title = title
        self.body = body
        self.at = at
        self.alarm = alarm
        self.subtitle = subtitle
        self.calendarID = calendarID
        self.sound = sound
    }

    public var kind: NoticeKind? {
        switch Self.family(id) {
        case "event", "event0": return .event
        case "leave", "leave0": return .departure
        case "task-reminder": return id.hasSuffix(".missingStart") ? .missedStart : .taskStart
        case "check": return .check
        case "due": return .deadline
        case "quiz": return .quiz
        default: return nil
        }
    }

    /// ID の種類の部分。複数の通知を選んだときの「event-10」「check-10」は、もとの種類として扱う
    private static func family(_ id: String) -> String {
        let head = id.split(separator: ":", maxSplits: 1).first.map(String.init) ?? ""
        // 数え下げ：「count180」はタスク、「count180-event」は予定
        if isCountdown(head) { return head.hasSuffix("-event") ? "count-event" : "count" }
        for base in ["event", "check"] where head.hasPrefix(base + "-") && Int(head.dropFirst(base.count + 1)) != nil { return base }
        return head
    }

    /// 開始前の数え下げの通知か（アプリを開いている間は、画面と音が代わりをする）
    public static func isCountdown(_ id: String) -> Bool { id.hasPrefix("count") }

    private func priority(now: EpochMs) -> Int {
        // 明日より先のロックの催促は、近い予定の通知を押しのけない（起床などのアラームはそのまま先）
        if id.hasPrefix("lock:") && at - now > DAY { return 3 }
        // 「まだ始めていません」の催促も同じ（アラームを付けたタスクが多い週に、予定の通知が落ちないように）
        if (id.hasPrefix("alarm1:") || id.hasPrefix("alarm2:")) && at - now > DAY { return 3 }
        // 数え下げは近い数件だけなので、予定の通知より先に入れる（アラーム・起床の次）
        if Self.isCountdown(id) { return 1 }
        if alarm { return 0 }
        if id.hasPrefix("cp:") || id.hasPrefix("cp0:") { return 1 }
        return kind == .quiz ? 2 : 3
    }

    public func link(scheme: String = "mytime") -> String? {
        let pieces = id.split(separator: ":", maxSplits: 1)
        guard pieces.count == 2 else { return nil }
        var parts = URLComponents()
        parts.scheme = scheme
        let identifier = String(pieces[1])
        // 朝・夜・持ち物の数え下げ（「count60:night@時刻」）
        if Self.isCountdown(id), let host = ["morning": "morning", "night": "night", "bring": "belongings"].first(where: { identifier.hasPrefix($0.key + "@") })?.value {
            parts.host = host
            return parts.string
        }
        switch Self.family(id) {
        case "event", "event0", "leave", "leave0", "quiz", "count-event":
            parts.host = "event"
            parts.path = "/" + identifier
        case "cp", "cp0", "cpalarm":
            parts.host = "checkpoint"
            let key = parseOccurrenceId(identifier)?.masterId ?? identifier
            parts.path = "/" + key
        case "morning", "mnudge": parts.host = "morning"
        case "bring", "bring-eve", "bring-leave": parts.host = "belongings"
        case "lock":
            // "lock:種類:ID-回数"。回数を外し、ロックしているものの画面へ
            let target = identifier.lastIndex(of: "-").map { String(identifier[..<$0]) } ?? identifier
            let bits = target.split(separator: ":", maxSplits: 1).map(String.init)
            switch bits.first ?? "" {
            case "night", "night-run": parts.host = "night"
            case "task" where bits.count == 2:
                parts.host = "task"
                parts.path = "/" + (bits[1].lastIndex(of: "@").map { String(bits[1][..<$0]) } ?? bits[1])
            case "event" where bits.count == 2:
                parts.host = "event"
                parts.path = "/" + bits[1]
            default: parts.host = "morning"
            }
        case "task-reminder":
            parts.host = "task"
            let key = identifier.lastIndex(of: "@").map { String(identifier[..<$0]) } ?? identifier
            parts.path = "/" + key
        default:
            parts.host = "task"
            parts.path = "/" + identifier
        }
        return parts.string
    }

    public static func select(_ candidates: [Self], policy: NotificationPolicy, enabled: Bool,
                              now: EpochMs, through end: EpochMs, limit: Int, time: DomainTime = .current) -> (chosen: [Self], dropped: Int) {
        var seen = Set<String>()
        let eligible = candidates.filter { $0.at > now && $0.at <= end && policy.allows($0, ordinaryEnabled: enabled, time: time) }
            .sorted { ($0.priority(now: now), $0.at, $0.id) < ($1.priority(now: now), $1.at, $1.id) }
            .filter { seen.insert($0.id).inserted }
        let count = max(0, limit)
        return (Array(eligible.prefix(count)).map(policy.displayCopy), max(0, eligible.count - count))
    }
}

public struct NotificationPolicy: Codable, Equatable, Sendable {
    public var mutedKinds: Set<NoticeKind> = []
    public var mutedCalendars: Set<String> = []
    public var quietHoursEnabled = false
    public var quietStartHour = 22
    public var quietEndHour = 7
    public var hideDetails = false
    public var taskMinutes = 5
    public var deadlineMinutes = 180

    public init() {}

    public func allows(_ notice: NoticeCandidate, ordinaryEnabled: Bool, time: DomainTime) -> Bool {
        if notice.alarm || notice.id.hasPrefix("cp:") || notice.id.hasPrefix("cp0:") { return true }
        guard ordinaryEnabled else { return false }
        if let kind = notice.kind, mutedKinds.contains(kind) { return false }
        if let calendarID = notice.calendarID, mutedCalendars.contains(calendarID) { return false }
        guard quietHoursEnabled, (0...23).contains(quietStartHour), (0...23).contains(quietEndHour),
              quietStartHour != quietEndHour else { return true }
        let hour = time.calendar.component(.hour, from: time.date(notice.at))
        let quiet = quietStartHour < quietEndHour
            ? (quietStartHour..<quietEndHour).contains(hour)
            : hour >= quietStartHour || hour < quietEndHour
        return !quiet
    }

    public func displayCopy(_ notice: NoticeCandidate) -> NoticeCandidate {
        guard hideDetails, !notice.alarm, !notice.id.hasPrefix("cp:"), !notice.id.hasPrefix("cp0:") else { return notice }
        var notice = notice
        notice.title = "My Time"
        notice.subtitle = ""
        notice.body = notice.kind?.label ?? "通知があります"
        return notice
    }
}
