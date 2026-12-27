import Foundation

// MARK: - Preferences (the switch is deliberately separate from route availability)

public enum AudioGuidanceCategory: String, Codable, CaseIterable, Sendable {
    case morning, movement, cleaning, event, task

    public var title: String {
        switch self {
        case .morning: return "朝"
        case .movement: return "移動"
        case .cleaning: return "清掃"
        case .event: return "予定"
        case .task: return "タスク"
        }
    }

    /// When several reminders are due together, departure has the first claim on attention.
    public var priority: Int {
        switch self {
        case .movement: return 0
        case .morning: return 1
        case .event: return 2
        case .cleaning: return 3
        case .task: return 4
        }
    }
}

public struct AudioCategorySettings: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var leadMinutes: Int
    public var speechRate: Double
    public var chime: Bool

    public init(enabled: Bool = true, leadMinutes: Int = 1, speechRate: Double = 0.5, chime: Bool = true) {
        self.enabled = enabled
        self.leadMinutes = min(30, max(0, leadMinutes))
        self.speechRate = speechRate.isFinite ? min(0.65, max(0.35, speechRate)) : 0.5
        self.chime = chime
    }

    public var sanitized: Self {
        Self(enabled: enabled, leadMinutes: leadMinutes, speechRate: speechRate, chime: chime)
    }
}

public struct AudioGuidanceSettings: Codable, Equatable, Sendable {
    public var enabled: Bool
    /// String keys allow future categories to round-trip without changing existing preferences.
    public var categories: [String: AudioCategorySettings]
    /// Only explicitly confirmed accessory UIDs belong here. A Bluetooth port type is not proof.
    public var confirmedHeadphoneUIDs: Set<String>

    public init(enabled: Bool = false, categories: [String: AudioCategorySettings] = [:], confirmedHeadphoneUIDs: Set<String> = []) {
        self.enabled = enabled
        self.categories = categories.mapValues(\.sanitized)
        self.confirmedHeadphoneUIDs = Set(confirmedHeadphoneUIDs.filter { !$0.isEmpty })
    }

    public subscript(_ category: AudioGuidanceCategory) -> AudioCategorySettings {
        get { (categories[category.rawValue] ?? AudioCategorySettings()).sanitized }
        set { categories[category.rawValue] = newValue.sanitized }
    }

    private enum CodingKeys: String, CodingKey { case enabled, categories, confirmedHeadphoneUIDs }
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(enabled: try values.decodeIfPresent(Bool.self, forKey: .enabled) ?? false,
                  categories: try values.decodeIfPresent([String: AudioCategorySettings].self, forKey: .categories) ?? [:],
                  confirmedHeadphoneUIDs: try values.decodeIfPresent(Set<String>.self, forKey: .confirmedHeadphoneUIDs) ?? [])
    }
}

// MARK: - Conservative, platform-independent output policy

public enum AudioOutputKind: String, Sendable {
    case headphones, bluetoothA2DP, bluetoothHFP, bluetoothLE, usbAudio
    case speaker, receiver, carAudio, airPlay, other

    /// These ports can also be speakers/interfaces. They require an explicit user confirmation.
    public var permitsHeadphoneConfirmation: Bool {
        switch self {
        case .bluetoothA2DP, .bluetoothHFP, .bluetoothLE, .usbAudio: return true
        default: return false
        }
    }
}

public struct AudioOutput: Equatable, Sendable {
    public var uid: String
    public var name: String
    public var kind: AudioOutputKind
    public init(uid: String, name: String, kind: AudioOutputKind) {
        self.uid = uid; self.name = name; self.kind = kind
    }
}

public enum AudioRouteAssessment: Equatable, Sendable {
    case available, needsHeadphoneConfirmation, unavailable
}

public enum AudioRoutePolicy {
    /// Every active output must be private. One headphone output must never mask a speaker.
    public static func assess(_ outputs: [AudioOutput], confirmedUIDs: Set<String>) -> AudioRouteAssessment {
        guard !outputs.isEmpty else { return .unavailable }
        var needsConfirmation = false
        for output in outputs {
            if output.kind == .headphones { continue }
            guard output.kind.permitsHeadphoneConfirmation, !output.uid.isEmpty else { return .unavailable }
            if !confirmedUIDs.contains(output.uid) { needsConfirmation = true }
        }
        return needsConfirmation ? .needsHeadphoneConfirmation : .available
    }

    public static func permitsGuidance(enabled: Bool, foreground: Bool, route: AudioRouteAssessment,
                                       interrupted: Bool, callActive: Bool, needsResume: Bool, hasError: Bool) -> Bool {
        enabled && foreground && route == .available && !interrupted && !callActive && !needsResume && !hasError
    }
}

// MARK: - Real schedule adapters

public struct AudioGuidance: Identifiable, Equatable, Sendable {
    public var id: String
    public var targetID: String
    public var category: AudioGuidanceCategory
    public var title: String
    public var startAt: EpochMs
    public var scheduledAt: EpochMs
    public var expiresAt: EpochMs
    public var timeZone: String

    public init(targetID: String, category: AudioGuidanceCategory, title: String, startAt: EpochMs,
                revision: EpochMs, leadMinutes: Int, timeZone: String) {
        self.targetID = targetID; self.category = category; self.title = title; self.startAt = startAt
        self.scheduledAt = startAt - EpochMs(min(30, max(0, leadMinutes))) * 60_000
        // A short foreground scheduling tolerance, not a backlog to replay after reconnection.
        self.expiresAt = scheduledAt + 30_000
        self.timeZone = timeZone
        self.id = "\(category.rawValue)|\(targetID.utf8.count):\(targetID)|\(startAt)|\(revision)|\(scheduledAt)"
    }

    public func spokenText(now: EpochMs) -> String {
        let title = String(self.title.replacingOccurrences(of: "\n", with: " ").prefix(80))
        let future = startAt > now + 1_000
        let introduction: String
        switch category {
        case .morning:
            introduction = future ? "まもなく朝の準備が始まります。" : "朝の準備を始める時間です。"
        case .movement:
            introduction = future ? "まもなく「\(title)」へ向かう移動時間です。" : "「\(title)」へ向かう移動時間です。"
        case .cleaning, .event, .task:
            introduction = future ? "まもなく「\(title)」が始まります。" : "「\(title)」を始める時間です。"
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ja_JP")
        formatter.timeZone = TimeZone(identifier: timeZone) ?? .current
        formatter.dateFormat = "H時mm分"
        let time = formatter.string(from: Date(timeIntervalSince1970: Double(startAt) / 1_000))
        let remaining = max(0, Int(ceil(Double(startAt - now) / 60_000)))
        return introduction + "\(time)に開始します。" + (remaining > 0 ? "あと\(remaining)分です。" : "")
    }
}

public enum AudioGuidanceSchedule {
    /// Pass the user's own, expanded occurrences. All-day, archived and started/completed tasks do not speak.
    public static func make(events: [EventOccurrence], tasks: [MTTask], settings: AudioGuidanceSettings) -> [AudioGuidance] {
        var result: [AudioGuidance] = []
        func append(targetID: String, category: AudioGuidanceCategory, title: String, start: EpochMs,
                    revision: EpochMs, timeZone: String) {
            guard settings[category].enabled else { return }
            result.append(AudioGuidance(targetID: targetID, category: category, title: title,
                                        startAt: start, revision: revision, leadMinutes: settings[category].leadMinutes, timeZone: timeZone))
        }
        func departure(start: EpochMs, extra: JSONValue?, minutes: Int?) -> EpochMs? {
            if let first = TravelPlan.legs(extra).first, first.departMin < 0 {
                return start + EpochMs(first.departMin) * 60_000
            }
            guard let minutes, minutes > 0 else { return nil }
            return start - EpochMs(minutes) * 60_000
        }
        func category(_ type: SpecTypeId?, fallback: AudioGuidanceCategory) -> AudioGuidanceCategory {
            switch type {
            case .morning: return .morning
            case .cleaning: return .cleaning
            case .transit: return .movement
            default: return fallback
            }
        }
        for occurrence in events where !occurrence.event.allDay && !occurrence.event.isArchived {
            let event = occurrence.event, kind = category(event.specType, fallback: .event)
            let target = "event:\(occurrence.id)"
            append(targetID: target, category: kind, title: occurrence.title, start: occurrence.start,
                   revision: event.updatedAt, timeZone: event.timeZone)
            // 出発は、予定の出発の決まり（場所なし・続きの授業では出発しない）に従う
            if kind != .movement, let start = departure(start: occurrence.start, extra: event.extra, minutes: occurrence.departureMinutes) {
                append(targetID: target, category: .movement, title: occurrence.title, start: start,
                       revision: event.updatedAt, timeZone: event.timeZone)
            }
        }
        for task in tasks where !task.isArchived && !task.isDone && !task.isCancelled && task.status == .notStarted && task.actualStart == nil {
            guard let start = task.kind == .check ? task.checkAt : task.plannedStart else { continue }
            let kind = category(task.specType, fallback: .task), target = "task:\(task.id)"
            append(targetID: target, category: kind, title: task.title, start: start,
                   revision: task.updatedAt, timeZone: task.timeZone)
            let place = (task.extra?["place"]?["name"]?.stringValue ?? task.location ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let goesOut = !place.isEmpty && place != Departure.settings.home && !Departure.isStayHome(place)
            if kind != .movement, let start = departure(start: start, extra: task.extra, minutes: goesOut ? task.travelMinutes : nil) {
                append(targetID: target, category: .movement, title: task.title, start: start,
                       revision: task.updatedAt, timeZone: task.timeZone)
            }
        }
        return ordered(result)
    }

    static func ordered(_ candidates: [AudioGuidance]) -> [AudioGuidance] {
        var seen = Set<String>()
        return candidates.filter { seen.insert($0.id).inserted }.sorted {
            if $0.scheduledAt != $1.scheduledAt { return $0.scheduledAt < $1.scheduledAt }
            if $0.category.priority != $1.category.priority { return $0.category.priority < $1.category.priority }
            return $0.id < $1.id
        }
    }
}

// MARK: - Cancellation, freshness and exactly-once selection (no AVFoundation needed)

public struct AudioGuidanceQueue: Sendable {
    public private(set) var generation: UInt64 = 0
    public private(set) var isActive = false
    public private(set) var eligibleSince: EpochMs = .max
    public private(set) var candidates: [AudioGuidance] = []
    private var consumed = Set<String>()

    public init() {}

    @discardableResult
    public mutating func replace(_ newCandidates: [AudioGuidance], now: EpochMs) -> Bool {
        let ordered = AudioGuidanceSchedule.ordered(newCandidates)
        guard candidates != ordered else { return false }
        candidates = ordered
        consumed.formIntersection(Set(ordered.map(\.id)))
        invalidate(now: now)
        return true
    }

    /// Every transition starts a new epoch. In particular, reconnect never catches up past reminders.
    public mutating func setActive(_ active: Bool, now: EpochMs) {
        guard active != isActive else { return }
        isActive = active
        invalidate(now: now)
    }

    public mutating func invalidate(now: EpochMs) {
        generation &+= 1
        eligibleSince = now
    }

    public mutating func takeNext(now: EpochMs) -> AudioGuidance? {
        guard isActive else { return nil }
        guard let next = candidates.first(where: {
            !consumed.contains($0.id) && $0.scheduledAt >= eligibleSince && $0.scheduledAt <= now && now <= $0.expiresAt
        }) else { return nil }
        // Consume before playback. A failed, stopped or interrupted attempt must not replay later.
        consumed.insert(next.id)
        return next
    }

    public func isCurrent(_ candidate: AudioGuidance, generation: UInt64, now: EpochMs) -> Bool {
        isActive && self.generation == generation && candidates.contains(candidate) &&
        candidate.scheduledAt >= eligibleSince && now <= candidate.expiresAt
    }

    public func next(after now: EpochMs) -> AudioGuidance? {
        candidates.first { !consumed.contains($0.id) && $0.scheduledAt >= now }
    }
}
