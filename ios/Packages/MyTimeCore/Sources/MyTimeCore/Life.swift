import Foundation

// MARK: - 清掃
//
// 保存は設定の `iosCleaning`（場所・箇所・履歴・進行中の清掃）。Web 版は知らない項目を無視する。

public enum CleaningStatus: String, Codable, CaseIterable, Sendable {
    /// 今回清掃した
    case yes
    /// 対象だが、まだ清掃していない
    case no
    /// 今回は清掃しない（完了率の分母に入れない）
    case skip
    public var label: String { self == .yes ? "Yes" : self == .no ? "No" : "対象外" }
}

/// 「times 回 / every unit」（例：週2回 = times 2, every 1, week。月1回 = 1, 1, month。3日に1回 = 1, 3, day）
public struct CleanFrequency: Codable, Hashable, Sendable {
    public enum Unit: String, Codable, CaseIterable, Sendable {
        case day, week, month
        public var label: String { self == .day ? "日" : self == .week ? "週" : "か月" }
    }
    public var times: Int
    public var every: Int
    public var unit: Unit
    public init(times: Int = 1, every: Int = 1, unit: Unit) { self.times = max(1, times); self.every = max(1, every); self.unit = unit }

    public var label: String {
        if times == 1 {
            if every == 1 { return unit == .day ? "毎日" : unit == .week ? "週1回" : "月1回" }
            return "\(every)\(unit.label)に1回"
        }
        return every == 1 ? "\(unit == .day ? "1日" : unit == .week ? "週" : "月")\(times)回" : "\(every)\(unit.label)に\(times)回"
    }

    public static let daily = CleanFrequency(unit: .day)
    public static let weekly = CleanFrequency(unit: .week)
    public static let monthly = CleanFrequency(unit: .month)

    /// 前回から次の目標日（1回の間隔）。月の単位で1回のときは暦の月で数える
    public func next(after last: EpochMs, time: DomainTime = .current) -> EpochMs {
        let day = time.startOfDay(last)
        let every = min(3_650, max(1, every))
        let times = max(1, times)
        switch unit {
        case .month where times == 1: return time.addMonths(day, every)
        case .month: return time.addDays(day, max(1, (every * 30) / times))
        case .week: return time.addDays(day, max(1, (every * 7) / times))
        case .day: return time.addDays(day, max(1, every / times))
        }
    }
}

public struct CleaningItem: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var frequency: CleanFrequency?
    public var lastDone: EpochMs?
    public var estimatedMinutes: Int?
    /// やり方（1行ずつ）・使う物・メモ。古いデータには無い
    public var steps: [String]?
    public var tools: [String]?
    public var note: String?
    public init(id: String = UUID().uuidString, name: String, frequency: CleanFrequency? = nil, lastDone: EpochMs? = nil,
                estimatedMinutes: Int? = nil, steps: [String]? = nil, tools: [String]? = nil, note: String? = nil) {
        self.steps = steps; self.tools = tools; self.note = note
        self.id = id; self.name = name; self.frequency = frequency; self.lastDone = lastDone
        self.estimatedMinutes = estimatedMinutes
    }

    public var planningMinutes: Int { max(1, min(180, estimatedMinutes ?? 5)) }

    public func nextDue(time: DomainTime = .current) -> EpochMs? {
        guard let f = frequency, let l = lastDone else { return nil }
        return f.next(after: l, time: time)
    }

    /// 目標日を過ぎている日数（未記録で頻度があれば「まだ一度も」として nil）
    public func overdueDays(now: EpochMs, time: DomainTime = .current) -> Int? {
        guard let due = nextDue(time: time) else { return nil }
        let d = time.calendar.dateComponents([.day], from: time.date(due), to: time.date(time.startOfDay(now))).day ?? 0
        return max(0, d)
    }
}

public struct CleaningArea: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var symbol: String
    public var items: [CleaningItem]
    public init(id: String = UUID().uuidString, name: String, symbol: String, items: [CleaningItem]) { self.id = id; self.name = name; self.symbol = symbol; self.items = items }
}

public struct CleaningSession: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var startedAt: EpochMs
    public var endedAt: EpochMs?
    /// 今回清掃する場所
    public var areaIds: [String]
    /// nil preserves the all-items behavior of earlier saved sessions.
    public var selectedItemIDs: Set<String>?
    /// 箇所ごとの状態（選んだ場所の箇所で、まだ選んでいないものは No として数える）
    public var results: [String: CleaningStatus]
    /// 箇所の名前（履歴を後から見るとき、箇所が改名・削除されても分かるように）
    public var names: [String: String]
    /// この清掃を始めた「清掃」のタスク（タスクから始めたときだけ。終えたらタスクも完了にする）
    public var taskID: String?
    public init(id: String = UUID().uuidString, startedAt: EpochMs, areaIds: [String], results: [String: CleaningStatus] = [:],
                names: [String: String] = [:], taskID: String? = nil, selectedItemIDs: Set<String>? = nil) {
        self.id = id; self.startedAt = startedAt; self.areaIds = areaIds; self.results = results; self.names = names; self.taskID = taskID
        self.selectedItemIDs = selectedItemIDs
    }

    public func items(in area: CleaningArea) -> [CleaningItem] {
        guard areaIds.contains(area.id) else { return [] }
        return area.items.filter { selectedItemIDs?.contains($0.id) ?? true }
    }

    /// 選んだ場所の箇所の状態（未選択は No）
    public func statuses(in areas: [CleaningArea]) -> [(item: CleaningItem, status: CleaningStatus)] {
        areas.flatMap { items(in: $0) }.map { ($0, results[$0.id] ?? .no) }
    }

    /// 完了率：Yes ÷（Yes + No）。対象外は分母に入れない。対象が無ければ nil
    public static func completion(_ statuses: [CleaningStatus]) -> (done: Int, total: Int, ratio: Double?) {
        let done = statuses.filter { $0 == .yes }.count
        let total = statuses.filter { $0 != .skip }.count
        return (done, total, total == 0 ? nil : Double(done) / Double(total))
    }
}

public struct CleaningBook: Codable, Hashable, Sendable {
    public var areas: [CleaningArea]
    public var history: [CleaningSession]
    public var active: CleaningSession?
    public var layout: CleaningLayout?
    public init(areas: [CleaningArea], history: [CleaningSession] = [], active: CleaningSession? = nil, layout: CleaningLayout? = nil) { self.areas = areas; self.history = history; self.active = active; self.layout = layout }

    /// 初期テンプレート（あとで自由に追加・削除・並べ替え・改名できる）
    public static func template() -> CleaningBook {
        func area(_ id: String, _ name: String, _ symbol: String, _ items: [(String, CleanFrequency?)]) -> CleaningArea {
            CleaningArea(id: id, name: name, symbol: symbol, items: items.enumerated().map { i, x in CleaningItem(id: "\(id)-\(i)", name: x.0, frequency: x.1) })
        }
        return CleaningBook(areas: [
            area("bath", "浴室", "bathtub.fill", [("浴槽", .daily), ("床", .weekly), ("排水口", CleanFrequency(times: 2, unit: .week)), ("鏡", .weekly), ("壁", .monthly)]),
            area("toilet", "トイレ", "toilet.fill", [("便器", CleanFrequency(times: 2, unit: .week)), ("床", .weekly), ("便座", CleanFrequency(times: 2, unit: .week)), ("洗面部分", .weekly)]),
            area("kitchen", "キッチン", "fork.knife", [("シンク", .daily), ("コンロ", .weekly), ("作業台", .daily), ("排水口", CleanFrequency(times: 2, unit: .week))]),
            area("room", "部屋", "bed.double.fill", [("床", .weekly), ("机", .weekly), ("棚", .monthly), ("窓", .monthly), ("ゴミ箱", .weekly)]),
        ])
    }

    /// 清掃を終える：Yes の箇所は前回清掃日を更新し、履歴に保存する（同じセッションを二度終えても重複しない）
    public mutating func finish(at now: EpochMs) -> CleaningSession? {
        guard var s = active else { return nil }
        let endedAt = max(s.startedAt, now)
        s.endedAt = endedAt
        let ids = Set(s.statuses(in: areas).map(\.item.id))
        if s.selectedItemIDs != nil {
            s.results = s.results.filter { ids.contains($0.key) }
            s.names = s.names.filter { ids.contains($0.key) }
        }
        for ai in areas.indices where s.areaIds.contains(areas[ai].id) {
            for ii in areas[ai].items.indices {
                let item = areas[ai].items[ii]
                guard ids.contains(item.id) else { continue }
                s.names[item.id] = "\(areas[ai].name)・\(item.name)"
                if s.results[item.id] == nil { s.results[item.id] = .no }
                if s.results[item.id] == .yes {
                    areas[ai].items[ii].lastDone = max(item.lastDone ?? endedAt, endedAt)
                }
            }
        }
        history.removeAll { $0.id == s.id }
        history.insert(s, at: 0)
        if history.count > 200 { history.removeLast(history.count - 200) }
        active = nil
        return s
    }

    /// 箇所の履歴（新しい順の、清掃した日）
    public func doneDates(itemId: String) -> [EpochMs] {
        history.compactMap { s in s.results[itemId] == .yes ? s.endedAt : nil }.sorted(by: >)
    }

    /// 場所ごとの達成率：頻度のある箇所のうち、目標日を過ぎていない割合
    public func areaAchievement(_ area: CleaningArea, now: EpochMs, time: DomainTime = .current) -> Double? {
        achievement(for: area.items, now: now, time: time)
    }

    public func overallAchievement(now: EpochMs, time: DomainTime = .current) -> Double? {
        achievement(for: areas.flatMap(\.items), now: now, time: time)
    }

    private func achievement(for items: [CleaningItem], now: EpochMs, time: DomainTime) -> Double? {
        let targets = items.filter { $0.frequency != nil }
        guard !targets.isEmpty else { return nil }
        let ok = targets.filter { i in (i.overdueDays(now: now, time: time) ?? 1) == 0 && i.lastDone != nil }.count
        return Double(ok) / Double(targets.count)
    }

    /// 長いあいだ清掃していない箇所（目標日を過ぎた日数が多い順。一度もない箇所も含む）
    public func neglected(now: EpochMs, time: DomainTime = .current) -> [(area: CleaningArea, item: CleaningItem, overdue: Int?)] {
        // 型を段ごとに決めて書く（1つの長い式だと、コンパイラによっては型の推論が終わらない）
        typealias Row = (area: CleaningArea, item: CleaningItem, overdue: Int?)
        var rows: [Row] = []
        for a in areas {
            for i in a.items where i.frequency != nil {
                let over: Int? = i.lastDone == nil ? nil : i.overdueDays(now: now, time: time)
                if i.lastDone == nil || (over ?? 0) > 0 { rows.append((area: a, item: i, overdue: over)) }
            }
        }
        return rows.sorted { (a: Row, b: Row) -> Bool in (a.overdue ?? Int.max) > (b.overdue ?? Int.max) }
    }
}

// MARK: - 朝
//
// 保存は設定の `iosMorning`（アラーム・工程・履歴・進行中の朝）。

public struct MorningAlarm: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var enabled: Bool
    public var hour: Int
    public var minute: Int
    /// 0=日〜6=土。空なら毎日
    public var weekdays: [Int]
    /// アラーム音（アプリに入れた音の名前。nil はシステムの標準）
    public var sound: String?
    /// スヌーズの分（0 はスヌーズなし）
    public var snoozeMinutes: Int
    public var label: String
    public init(id: String = UUID().uuidString, enabled: Bool = true, hour: Int, minute: Int, weekdays: [Int] = [], sound: String? = nil, snoozeMinutes: Int = 5, label: String = "") {
        self.id = id; self.enabled = enabled; self.hour = hour; self.minute = minute; self.weekdays = weekdays; self.sound = sound; self.snoozeMinutes = snoozeMinutes; self.label = label
    }

    /// now より後の次の鳴る時刻
    public func next(after now: EpochMs, suppressingDay: EpochMs? = nil, time: DomainTime = .current) -> EpochMs? {
        guard enabled, (0..<24).contains(hour), (0..<60).contains(minute) else { return nil }
        var day = time.startOfDay(now)
        for _ in 0..<8 {
            let at = time.at(day: day, hour: hour, minute: minute)
            if at > now && suppressingDay.map({ !time.isSameDay($0, day) }) != false &&
                (weekdays.isEmpty || weekdays.contains(time.weekday(day))) { return at }
            day = time.addDays(day, 1)
        }
        return nil
    }
}

public struct MorningStep: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    /// 「顔」「髪」などのまとまり
    public var group: String
    /// 自分で決めた目安（分）。実測が無いときに使うが、実測としては扱わない
    public var plannedMinutes: Int?
    public var enabled: Bool
    public init(id: String = UUID().uuidString, name: String, group: String, plannedMinutes: Int? = nil, enabled: Bool = true) {
        self.id = id; self.name = name; self.group = group; self.plannedMinutes = plannedMinutes; self.enabled = enabled
    }
}

public struct MorningStepRecord: Codable, Hashable, Sendable {
    public var stepId: String
    public var name: String
    public var ms: EpochMs
    public var skipped: Bool
    public init(stepId: String, name: String, ms: EpochMs, skipped: Bool) { self.stepId = stepId; self.name = name; self.ms = ms; self.skipped = skipped }
}

/// 実行中の朝（アプリを閉じても続きから）
public struct MorningRun: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var startedAt: EpochMs
    /// この準備と同じ実績を持つタスク。古い保存データには無いので optional で読む。
    public var taskID: String?
    /// 完了後の案内は新しい完了だけで1回行う。古い履歴を開いても自動遷移しない。
    public var belongingsPending: Bool?
    public var belongingsPresentedAt: EpochMs?
    /// タスク削除等による中断。準備の完了とは区別する。
    public var cancelledAt: EpochMs?
    /// この朝の工程（開始したときの並び。途中で設定を変えても崩れない）
    public var steps: [MorningStep]
    public var index: Int
    public var stepStartedAt: EpochMs
    public var pausedAt: EpochMs?
    /// これまでの一時停止の合計（全体）と、今の工程の一時停止
    public var pausedTotal: EpochMs
    public var stepPaused: EpochMs
    public var records: [MorningStepRecord]
    public var finishedAt: EpochMs?

    public init(id: String = UUID().uuidString, startedAt: EpochMs, steps: [MorningStep], taskID: String? = nil) {
        self.id = id; self.startedAt = startedAt; self.steps = steps; index = 0; stepStartedAt = startedAt
        self.taskID = taskID; belongingsPending = nil; belongingsPresentedAt = nil; cancelledAt = nil
        pausedAt = nil; pausedTotal = 0; stepPaused = 0; records = []; finishedAt = nil
    }

    public var current: MorningStep? { steps.indices.contains(index) ? steps[index] : nil }
    public var next: MorningStep? {
        guard steps.indices.contains(index), index < steps.count - 1 else { return nil }
        return steps[index + 1]
    }
    public var doneCount: Int { max(0, min(index, steps.count)) }
    public var skippedCount: Int { records.filter(\.skipped).count }
    public var measuredCount: Int { records.filter { !$0.skipped }.count }
    public var isPaused: Bool { pausedAt != nil }
    /// 放置された実績を勝手に完了させない。再開・終了は本人が確定する。
    public func needsReview(now: EpochMs, after hours: Int = 6) -> Bool {
        finishedAt == nil && now - startedAt > EpochMs(hours) * HOUR
    }

    /// 準備の経過（一時停止を除く）
    public func elapsed(now: EpochMs) -> EpochMs { max(0, (finishedAt ?? cancelledAt ?? pausedAt ?? now) - startedAt - pausedTotal) }
    public func stepElapsed(now: EpochMs) -> EpochMs { max(0, (finishedAt ?? cancelledAt ?? pausedAt ?? now) - stepStartedAt - stepPaused) }

    public mutating func complete(now: EpochMs, skipped: Bool = false) {
        guard let s = current, finishedAt == nil, cancelledAt == nil else { return }
        let now = max(now, startedAt, stepStartedAt, pausedAt ?? startedAt)
        if isPaused { resume(now: now) }
        records.removeAll { $0.stepId == s.id }
        // スキップでも経過は残す（平均には入れない）。取り消して戻ったとき、その分から続けられる
        records.append(MorningStepRecord(stepId: s.id, name: s.name, ms: stepElapsed(now: now), skipped: skipped))
        index += 1
        stepStartedAt = now
        stepPaused = 0
        if index >= steps.count { finishedAt = now }
    }

    public mutating func back(now: EpochMs) {
        guard index > 0, index <= steps.count, cancelledAt == nil else { return }
        let now = max(now, stepStartedAt, pausedAt ?? stepStartedAt)
        if isPaused { resume(now: now) }
        if finishedAt != nil { finishedAt = nil }
        index -= 1
        let id = steps[index].id
        // 戻った工程は、すでに測った分から続けて数える（0 からやり直さない）
        let measured = records.last { $0.stepId == id }?.ms ?? 0
        records.removeAll { $0.stepId == id }
        stepStartedAt = now - measured
        stepPaused = 0
    }

    public mutating func pause(now: EpochMs) {
        if pausedAt == nil && finishedAt == nil && cancelledAt == nil { pausedAt = max(now, stepStartedAt) }
    }
    public mutating func resume(now: EpochMs) {
        guard let p = pausedAt else { return }
        pausedTotal += max(0, now - p)
        stepPaused += max(0, now - p)
        pausedAt = nil
    }
}

public struct MorningRoutine: Codable, Hashable, Sendable {
    public var alarms: [MorningAlarm]
    public var steps: [MorningStep]
    public var history: [MorningRun]
    public var active: MorningRun?
    /// 出発の何分前に準備を終えたいか（余裕）
    public var bufferMinutes: Int
    public static let maxAlarms = 3

    public init(alarms: [MorningAlarm] = [], steps: [MorningStep], history: [MorningRun] = [], active: MorningRun? = nil, bufferMinutes: Int = 0) {
        self.alarms = alarms; self.steps = steps; self.history = history; self.active = active; self.bufferMinutes = bufferMinutes
    }

    /// 初期の工程（顔9・髪2）
    public static func template() -> MorningRoutine {
        let face = ["コンタクト", "洗顔", "化粧水・乳液", "下地（日焼け止め）", "BBクリーム・PF", "メイクキープパウダー", "ノーズシャドウ", "HR（ハイライト）", "涙袋マーカー"]
        let hair = ["AR（アイロン）", "WSPR（ワックス・スプレー）"]
        return MorningRoutine(steps: face.enumerated().map { MorningStep(id: "face-\($0)", name: $1, group: "顔") }
                              + hair.enumerated().map { MorningStep(id: "hair-\($0)", name: $1, group: "髪") })
    }

    public var enabledSteps: [MorningStep] { steps.filter(\.enabled) }

    public func stepsForRun(selectedIDs: Set<String>?) throws -> [MorningStep] {
        let enabled = enabledSteps
        guard let selectedIDs else { return enabled }
        let selection = enabled.filter { selectedIDs.contains($0.id) }
        guard !selection.isEmpty else { throw RepositoryError("今朝行う工程を1つ以上選んでください") }
        guard Set(selection.map(\.id)) == selectedIDs, selection.count == selectedIDs.count else {
            throw RepositoryError("工程の設定が変わりました。選び直してください")
        }
        return selection
    }

    /// 工程の並べ替え（from の工程を to の位置へ）
    public mutating func moveStep(from: Int, to: Int) {
        guard steps.indices.contains(from) else { return }
        let s = steps.remove(at: from)
        steps.insert(s, at: max(0, min(steps.count, to)))
    }

    /// アラームを足す（最大3つ）
    @discardableResult
    public mutating func addAlarm(_ a: MorningAlarm) -> Bool {
        guard alarms.count < Self.maxAlarms else { return false }
        alarms.append(a)
        return true
    }

    /// 残しておく記録の数（ふり返りで8週前まで見られるように）
    public static let historyLimit = 80
    /// 実測として平均に入れる上限。完了を押し忘れて何時間も経った分は、見込みを壊すので入れない
    public static func plausibleLimit(planned: Int?) -> EpochMs { EpochMs(max(180, max(0, min(288, planned ?? 0)) * 5)) * MINUTE }

    /// 工程ごとの平均（実測のみ。スキップした回は数えない）。記録が無ければ nil
    public func average(stepId: String) -> (ms: EpochMs, count: Int)? {
        let limit = Self.plausibleLimit(planned: steps.first { $0.id == stepId }?.plannedMinutes)
        let xs = history.filter { $0.cancelledAt == nil }.flatMap(\.records)
            .filter { $0.stepId == stepId && !$0.skipped && $0.ms > 0 && $0.ms <= limit }.map(\.ms)
        guard !xs.isEmpty else { return nil }
        return (xs.reduce(0, +) / EpochMs(xs.count), xs.count)
    }

    /// 準備にかかる見込み：実測の平均があればそれ、無ければ自分で決めた目安。どちらも無い工程は「未確認」として数を返す
    public func estimate(steps selected: [MorningStep]? = nil) -> (minutes: Int, measured: Int, planned: Int, unknown: Int) {
        var total: EpochMs = 0, measured = 0, planned = 0, unknown = 0
        for s in selected ?? enabledSteps {
            if let a = average(stepId: s.id) { total = min(DAY, total + a.ms); measured += 1 }
            else if let p = s.plannedMinutes, p > 0 { total = min(DAY, total + EpochMs(min(1_440, p)) * MINUTE); planned += 1 }
            else { unknown += 1 }
        }
        // 短い実測（合計30秒未満など）を丸めて 0分＝「工程なし」にしない。実測がある限り1分以上として扱う
        let minutes = Int((total + MINUTE / 2) / MINUTE)
        return (total > 0 ? max(1, minutes) : minutes, measured, planned, unknown)
    }

    /// 互換用。経過時間から完了時刻は推定できないため、未完了の記録を変更しない。
    /// UI と Live Activity は needsReview で長時間の実行を区別する。
    @discardableResult
    public mutating func closeStale(now: EpochMs, after hours: Int = 6) -> Bool {
        false
    }

    public mutating func finishActive() {
        guard let r = active, r.finishedAt != nil else { return }
        history.removeAll { $0.id == r.id }
        history.insert(r, at: 0)
        if history.count > MorningRoutine.historyLimit { history.removeLast(history.count - MorningRoutine.historyLimit) }
        active = nil
    }

    public func comparableMedian(for run: MorningRun) -> EpochMs? {
        let ids = run.steps.map(\.id)
        guard !ids.isEmpty, run.skippedCount == 0, run.measuredCount == ids.count, run.cancelledAt == nil else { return nil }
        let before = history.compactMap { sample -> EpochMs? in
            guard sample.id != run.id, sample.startedAt < run.startedAt, sample.steps.map(\.id) == ids,
                  sample.cancelledAt == nil, let end = sample.finishedAt, sample.skippedCount == 0,
                  sample.measuredCount == ids.count else { return nil }
            let elapsed = sample.elapsed(now: end)
            return elapsed > 0 && elapsed <= DAY ? elapsed : nil
        }.sorted()
        guard before.count >= 2 else { return nil }
        let low = before[(before.count - 1) / 2], high = before[before.count / 2]
        return low + (high - low) / 2
    }
}

/// 出発の目安。移動時間が分からないときは出発時刻を決めない（根拠のない時刻を出さない）
public struct DeparturePlan: Equatable, Sendable {
    public var eventStart: EpochMs
    public var leaveAt: EpochMs?
    public var prepStartAt: EpochMs?
    public var prepMinutes: Int
    /// 移動時間が未入力
    public var travelUnknown: Bool
    /// 準備の時間に目安も実測も無い工程がある
    public var unknownSteps: Int

    public static func make(eventStart: EpochMs, travelMinutes: Int?, routine: MorningRoutine) -> DeparturePlan {
        let est = routine.estimate()
        guard let travel = travelMinutes, travel >= 0 else {
            return DeparturePlan(eventStart: eventStart, leaveAt: nil, prepStartAt: nil, prepMinutes: est.minutes, travelUnknown: true, unknownSteps: est.unknown)
        }
        let leave = MorningAuto.scheduleTimes(anchor: eventStart, travel: travel, prep: 0, buffer: 0)?.leave
        let prep = MorningAuto.scheduleTimes(anchor: eventStart, travel: travel, prep: est.minutes,
                                             buffer: max(0, routine.bufferMinutes))?.start
        return DeparturePlan(eventStart: eventStart, leaveAt: leave, prepStartAt: prep, prepMinutes: est.minutes, travelUnknown: false, unknownSteps: est.unknown)
    }
}

// MARK: - Live Activity の候補と優先度
//
// 端末が実際にどれをダイナミックアイランドに出すかは OS が決める。ここで決めるのは
// 「アプリとしてどれを始めるか・どれを先に並べるか」（表示優先度）だけ。

public enum LiveKind: String, Codable, CaseIterable, Sendable {
    case morning, cleaning, study, shift, classNext, transit, task, checkpoint
    /// ふつうの予定（授業・バイト以外）：始まる前から終わるまで
    case event
    public var label: String {
        switch self {
        case .morning: return "朝の準備"
        case .cleaning: return "清掃"
        case .study: return "勉強"
        case .shift: return "バイト"
        case .classNext: return "次の授業"
        case .transit: return "移動・出発"
        case .task: return "実行中のタスク"
        case .checkpoint: return "チェックポイント"
        case .event: return "予定"
        }
    }
    /// 既定の重要度（大きいほど先）。自分で進めているもの＞時刻の決まった用事＞その他
    public var basePriority: Int {
        switch self {
        case .morning: return 90
        case .cleaning: return 80
        case .shift: return 75
        case .classNext: return 70
        case .transit: return 72
        case .study: return 60
        case .task: return 50
        case .checkpoint: return 40
        case .event: return 65
        }
    }
}

public struct LiveCandidate: Equatable, Sendable, Identifiable {
    /// 元の予定・タスクから決まる ID（同じものは同じ ID。二重に始めない）
    public var id: String
    public var kind: LiveKind
    /// 表示を始める時刻（含む）と終える時刻（含まない）
    public var showFrom: EpochMs
    public var showUntil: EpochMs
    /// 予定の開始（並べ替えに使う）
    public var start: EpochMs
    public var priority: Int
    public init(id: String, kind: LiveKind, showFrom: EpochMs, showUntil: EpochMs, start: EpochMs, priority: Int? = nil) {
        self.id = id; self.kind = kind; self.showFrom = showFrom; self.showUntil = showUntil; self.start = start; self.priority = priority ?? kind.basePriority
    }
    public func isLive(at now: EpochMs) -> Bool { showFrom <= now && now < showUntil }
}

public enum LivePlanner {
    public static func kindOrder(_ preferred: [LiveKind] = []) -> [LiveKind] {
        let defaults = LiveKind.allCases.sorted { $0.basePriority > $1.basePriority }
        var seen = Set<LiveKind>()
        return (preferred + defaults).filter { seen.insert($0).inserted }
    }

    /// Preserve any temporary boost, such as an urgent checkpoint, on top of the chosen order.
    public static func priorities(for preferred: [LiveKind]) -> [LiveKind: Int] {
        guard !preferred.isEmpty else { return [:] }
        let kinds = kindOrder(preferred)
        return Dictionary(uniqueKeysWithValues: kinds.enumerated().map { ($0.element, (kinds.count - $0.offset) * 10) })
    }

    public static func applyingPriorities(_ priorities: [LiveKind: Int], to original: LiveCandidate) -> LiveCandidate {
        guard let chosen = priorities[original.kind] else { return original }
        let boost = original.priority > original.kind.basePriority ? min(40, original.priority - original.kind.basePriority) : 0
        var candidate = original
        let (priority, overflow) = chosen.addingReportingOverflow(boost)
        candidate.priority = overflow ? .max : priority
        return candidate
    }

    /// いま出すもの（重要度→開始の早い順）。無効にした種類は除く。limit 件まで
    public static func select(_ cands: [LiveCandidate], now: EpochMs, disabled: Set<LiveKind> = [], limit: Int = 2) -> [LiveCandidate] {
        guard limit > 0 else { return [] }
        let sorted = cands.filter { !disabled.contains($0.kind) && $0.isLive(at: now) }
            .sorted { lhs, rhs in
                if lhs.priority != rhs.priority { return lhs.priority > rhs.priority }
                return (lhs.start, lhs.id) < (rhs.start, rhs.id)
            }
        var seen = Set<String>()
        var selected: [LiveCandidate] = []
        for candidate in sorted where seen.insert(candidate.id).inserted {
            selected.append(candidate)
            if selected.count == limit { break }
        }
        return selected
    }

    /// これから始まるもの（予約開始に使う。同じ ID は1つ）
    public static func upcoming(_ cands: [LiveCandidate], now: EpochMs, disabled: Set<LiveKind> = [], within: EpochMs) -> [LiveCandidate] {
        guard within > 0 else { return [] }
        let sorted = cands.filter { candidate in
            guard !disabled.contains(candidate.kind), candidate.showFrom > now, candidate.showUntil > candidate.showFrom else { return false }
            let (delay, overflow) = candidate.showFrom.subtractingReportingOverflow(now)
            return !overflow && delay < within
        }.sorted { lhs, rhs in
            if lhs.showFrom != rhs.showFrom { return lhs.showFrom < rhs.showFrom }
            if lhs.priority != rhs.priority { return lhs.priority > rhs.priority }
            return (lhs.start, lhs.id) < (rhs.start, rhs.id)
        }
        var seen = Set<String>()
        return sorted.filter { seen.insert($0.id).inserted }
    }

    /// 次の授業：まだ終わっていない授業のうち、開始の早いもの（休講＝削除・取り消した回は occurrences に含まれない）
    public static func nextClass(_ occ: [EventOccurrence], isClass: (MTEvent) -> Bool, now: EpochMs, endAfterStartMinutes: Int) -> EventOccurrence? {
        let grace = EpochMs(min(1_440, max(0, endAfterStartMinutes))) * MINUTE
        return occ.filter { occurrence in
            guard eligibleClass(occurrence, isClass: isClass), now < occurrence.end else { return false }
            let (limit, overflow) = occurrence.start.addingReportingOverflow(grace)
            return overflow || now < limit
        }.min { lhs, rhs in
            let leftOwner = lhs.event.calendarId == MTCalendar.selfId ? 0 : 1
            let rightOwner = rhs.event.calendarId == MTCalendar.selfId ? 0 : 1
            return (lhs.start, leftOwner, lhs.id) < (rhs.start, rightOwner, rhs.id)
        }
    }

    public static func followingClass(after first: EventOccurrence, in occurrences: [EventOccurrence],
                                      isClass: (MTEvent) -> Bool, time: DomainTime = .current) -> EventOccurrence? {
        occurrences.filter { occurrence in
            occurrence.id != first.id && occurrence.start >= first.end &&
                occurrence.event.calendarId == first.event.calendarId &&
                time.isSameDay(occurrence.start, first.start) && eligibleClass(occurrence, isClass: isClass)
        }.min { ($0.start, $0.id) < ($1.start, $1.id) }
    }

    private static func eligibleClass(_ occurrence: EventOccurrence, isClass: (MTEvent) -> Bool) -> Bool {
        !occurrence.isStruck && !occurrence.event.isArchived && !occurrence.event.allDay &&
            occurrence.end > occurrence.start && isClass(occurrence.event)
    }
}

// MARK: - 自動削除のきまり

public enum AutoDeleteRules {
    /// 中に残す日数（分析のため）
    public static let retentionDays = 30
    public static let restoreGraceDays = 7

    /// タスクの終わり（完了した時刻・予定の終わり・締切のうち分かるもの）
    public static func taskEnd(_ t: MTTask) -> EpochMs? {
        if t.isDone { return t.actualEnd ?? t.checkedAt ?? t.plannedEnd ?? t.updatedAt }
        // 作業の予定が過ぎても、締切がまだなら終わっていない
        return [t.plannedEnd, t.deadline].compactMap { $0 }.max()
    }

    /// 終わってから days 日たった予定（繰り返しは除く）
    public static func expiredEvents(_ events: [MTEvent], now: EpochMs, days: Int) -> [String] {
        let cutoff = now - DAY * EpochMs(min(365, max(2, days)))
        return events.filter {
            $0.recurrence == nil && !$0.isArchived && $0.end < cutoff && eligibleAfterRestore($0.extra, now: now)
        }.map(\.id)
    }

    public static func expiredTasks(_ tasks: [MTTask], now: EpochMs, days: Int, includeUnfinished: Bool) -> [String] {
        let cutoff = now - DAY * EpochMs(min(365, max(2, days)))
        return tasks.filter { task in
            guard !task.isArchived, task.repeatRule == nil, task.status != .running, task.status != .paused,
                  eligibleAfterRestore(task.extra, now: now), let end = taskEnd(task), end < cutoff else { return false }
            return task.isDone || (includeUnfinished && !task.flagged)
        }.map(\.id)
    }

    private static func eligibleAfterRestore(_ extra: JSONValue?, now: EpochMs) -> Bool {
        guard let restored = extra?["cleanupRestoredAt"]?.intValue else { return true }
        return restored < now - DAY * EpochMs(restoreGraceDays)
    }

    public static func expiredCheckpoints(_ records: [JSONValue], now: EpochMs, days: Int) -> [String] {
        let cutoff = now - DAY * EpochMs(min(365, max(2, days)))
        return records.compactMap { record in
            guard record["repeat"]?.stringValue == nil, let at = record["at"]?.intValue, at < cutoff else { return nil }
            return record["id"]?.stringValue
        }
    }

    /// 片づけてから30日たったもの（完全に削除する）
    public static func purgeable(archivedAt: [String: EpochMs], now: EpochMs) -> [String] {
        archivedAt.filter { $0.value < now - DAY * EpochMs(retentionDays) }.map(\.key).sorted()
    }
}
