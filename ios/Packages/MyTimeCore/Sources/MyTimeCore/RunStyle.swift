import Foundation

// 種別ごとの動き方（10.6）
//
// 始まり方・終わり方・時計・言葉・立体の場面を、種類1つずつに決める。
// 休む・食べる・入る・移動するものは、押さなくても時刻どおりに始まって終わり、時間も数えない。
// 1件ごとに変えたいときは extra.autoStart / extra.autoEnd（予定は extra.manualRun）が優先される。

/// いましていることを表す、立体の場面
public enum LiveScene: String, CaseIterable, Sendable {
    case rest, sleep, meal, cook, bath, study, lecture, meeting, shop, office, laundry, clean, market, workout
    case ride, fair, flight, clinic, salon, medicine, pack, morning, park
}

public struct RunStyle: Equatable, Sendable {
    /// 最中に出す時計
    public enum Clock: String, Sendable {
        /// 数えない（「15:30まで」だけ）
        case quiet
        /// 終わりまでの残り
        case remaining
        /// 始めてからの経過
        case elapsed
    }
    public var autoStart: Bool
    public var autoEnd: Bool
    public var clock: Clock
    /// 最中の言葉（「休憩中」）
    public var doing: String
    /// 始めるボタン・終えるボタン
    public var begin: String
    public var finish: String
    public var scene: LiveScene

    init(_ scene: LiveScene, _ clock: Clock, auto: Bool, _ doing: String, _ begin: String = "開始", _ finish: String = "完了") {
        self.scene = scene; self.clock = clock; autoStart = auto; autoEnd = auto; self.doing = doing; self.begin = begin; self.finish = finish
    }

    public static func of(_ spec: SpecTypeId?, isEvent: Bool = false) -> RunStyle {
        guard let spec else { return isEvent ? RunStyle(.meeting, .remaining, auto: true, "予定の最中", "始まった", "終わった") : RunStyle(.study, .remaining, auto: false, "作業中") }
        switch spec {
        // 休む・生活：押さなくてよい。数えない
        case .nap: return RunStyle(.rest, .quiet, auto: true, "休憩中", "休む", "休憩を終える")
        case .leisure: return RunStyle(.park, .quiet, auto: true, "自由時間", "始める", "切り上げる")
        case .breakfast, .lunch, .dinner: return RunStyle(.meal, .quiet, auto: true, "食事中", "食べ始める", "食べ終わった")
        case .bath: return RunStyle(.bath, .quiet, auto: true, "お風呂", "入る", "出た")
        case .routine: return RunStyle(.morning, .quiet, auto: true, "支度中", "始める", "できた")
        // 時刻で始まって終わる予定：残りだけ
        case .shift: return RunStyle(.shop, .remaining, auto: true, "勤務中", "出勤した", "退勤した")
        case .class: return RunStyle(.lecture, .remaining, auto: true, "授業中", "始まった", "終わった")
        case .seminar: return RunStyle(.meeting, .remaining, auto: true, "ゼミの最中", "始まった", "終わった")
        case .meeting: return RunStyle(.meeting, .remaining, auto: true, "打ち合わせ中", "始まった", "終わった")
        case .interview: return RunStyle(.meeting, .remaining, auto: true, "面接・説明会", "始まった", "終わった")
        case .presentation, .talk: return RunStyle(.lecture, .remaining, auto: true, "発表中", "始まった", "終わった")
        case .appointment: return RunStyle(.clinic, .remaining, auto: true, "通院・予約", "始まった", "終わった")
        case .beauty: return RunStyle(.salon, .remaining, auto: true, "美容院", "始まった", "終わった")
        case .club: return RunStyle(.workout, .remaining, auto: true, "活動中", "始まった", "終わった")
        // 楽しむ予定・移動：時刻で始まって終わる。数えない
        case .outing: return RunStyle(.fair, .quiet, auto: true, "おでかけ中", "着いた", "解散した")
        case .happening: return RunStyle(.fair, .quiet, auto: true, "イベント中", "始まった", "終わった")
        case .meal: return RunStyle(.meal, .quiet, auto: true, "食事中", "始まった", "解散した")
        case .trip: return RunStyle(.flight, .quiet, auto: true, "旅行中", "出発した", "帰ってきた")
        case .transit: return RunStyle(.ride, .quiet, auto: true, "移動中", "出発した", "着いた")
        // 量や時間を進めるもの：自分で始めて自分で終える。残りを出す
        case .assignment: return RunStyle(.study, .remaining, auto: false, "課題中", "始める", "終わった")
        case .report: return RunStyle(.study, .remaining, auto: false, "執筆中", "書き始める", "終わった")
        case .exam, .language, .certification: return RunStyle(.study, .remaining, auto: false, "勉強中", "勉強を始める", "終わった")
        case .reading: return RunStyle(.study, .remaining, auto: false, "読書中", "読み始める", "終わった")
        case .groupWork: return RunStyle(.meeting, .remaining, auto: false, "グループ作業中", "始める", "終わった")
        case .project: return RunStyle(.office, .remaining, auto: false, "制作中", "始める", "終わった")
        case .work: return RunStyle(.office, .remaining, auto: false, "作業中", "始める", "終わった")
        case .planning: return RunStyle(.office, .remaining, auto: false, "計画中", "始める", "終わった")
        case .paperwork: return RunStyle(.office, .remaining, auto: false, "手続き中", "始める", "終わった")
        case .focus: return RunStyle(.study, .remaining, auto: false, "集中中", "集中する", "終わった")
        // かかった時間が知りたいもの：経過を出す
        case .cooking: return RunStyle(.cook, .elapsed, auto: false, "料理中", "作り始める", "できあがり")
        case .chores: return RunStyle(.laundry, .elapsed, auto: false, "家事中", "始める", "終わった")
        case .cleaning: return RunStyle(.clean, .elapsed, auto: false, "清掃中", "始める", "終わった")
        case .shopping: return RunStyle(.market, .elapsed, auto: false, "買い物中", "店に着いた", "買い終わった")
        case .workout: return RunStyle(.workout, .elapsed, auto: false, "運動中", "体を動かす", "終わった")
        // 専用の進め方があるもの
        case .morning: return RunStyle(.morning, .remaining, auto: false, "朝の準備中", "朝を始める", "準備できた")
        case .belongings: return RunStyle(.pack, .quiet, auto: false, "持ち物の確認中", "確認する", "そろった")
        // 1回の確認だけ
        case .medicine: return RunStyle(.medicine, .quiet, auto: false, "薬", "飲む", "飲んだ")
        case .payment: return RunStyle(.office, .quiet, auto: false, "支払い", "確認する", "払った")
        case .shiftRequest: return RunStyle(.office, .quiet, auto: false, "シフトの提出", "始める", "提出した")
        case .payday: return RunStyle(.office, .quiet, auto: true, "給与日", "確認する", "確認した")
        }
    }

    /// 題名も見て場面を決める（「仮眠」は布団、「ランチ」は食事、「バイト」は店）
    public static func scene(_ spec: SpecTypeId?, title: String, isEvent: Bool) -> LiveScene {
        if spec == .nap { return ["仮眠", "昼寝", "寝"].contains(where: title.contains) ? .sleep : .rest }
        if let spec { return of(spec).scene }
        if let d = detectSpec(title) { return scene(d, title: title, isEvent: isEvent) }
        return of(nil, isEvent: isEvent).scene
    }
}

extension MTTask {
    public var runStyle: RunStyle { RunStyle.of(specType) }

    /// 予定どおり進むものに、開始や完了の確認を繰り返さない。
    public var followsClock: Bool {
        kind == .do && runStyle.clock == .quiet && isAutoStart && isAutoEnd &&
            plannedStart != nil && plannedEnd != nil && status != .paused
    }

    /// 工程のあるものは、タスクの状態だけを別に切り替えない。
    public var usesRoutineScreen: Bool { isRoutineTask }

    public var checkActionTitle: String { specType == .payment ? "支払った" : "確認した" }
    /// 時刻になったら自動で始める。1件ごとに決めていなければ、種類の決まり
    public var isAutoStart: Bool { kind == .do && (extra?["autoStart"]?.boolValue ?? (runStyle.autoStart && !isRoutineTask)) }
    /// 終わりの時刻に自動で完了にする。デバイスのロックは「作業完了」でだけ終えるので、付いていれば自動にしない
    public var isAutoEnd: Bool {
        kind == .do && extra?["lockPhone"]?.boolValue != true && (extra?["autoEnd"]?.boolValue ?? (runStyle.autoEnd && !isRoutineTask))
    }
    /// 朝・夜・清掃は、専用の画面で始めて終える
    private var isRoutineTask: Bool { specType == .morning || specType == .cleaning || isAutoMorning || isAutoNight }
}

// MARK: - 実際の時間

/// カレンダーに出す時間
public struct ShownSpan: Equatable, Sendable {
    public var start: EpochMs
    public var end: EpochMs
    /// 実際の時間で出しているか（予定の時刻のままなら false）
    public var actual: Bool
    public init(start: EpochMs, end: EpochMs, actual: Bool) { self.start = start; self.end = end; self.actual = actual }
}

/// タスク1つをカレンダーのどこに出すか。始めたら実際の時間で、自動で始まって終わるものは予定の時刻のまま
public func shownSpan(_ t: MTTask, now: EpochMs) -> ShownSpan? {
    guard t.kind == .do else { return nil }
    let planned = t.plannedStart.flatMap { s in t.plannedEnd.flatMap { $0 > s ? (start: s, end: $0) : nil } }
    let plan = planned.map { ShownSpan(start: $0.start, end: $0.end, actual: false) }
    guard t.status != .notStarted, let begun = t.actualStart ?? t.intervals.map(\.start).min() else { return plan }
    if t.isAutoStart, t.isAutoEnd, let plan { return plan }
    // 止めていた分だけ、終わりも後ろへ
    let ran = t.intervals.sorted { $0.start < $1.start }
    let rested = zip(ran, ran.dropFirst()).reduce(EpochMs(0)) { $0 + max(0, $1.1.start - ($1.0.end ?? $1.1.start)) }
    let expected = planned.map { t.isAutoEnd ? $0.end : begun + $0.end - $0.start + rested }
    switch t.status {
    case .done:
        let end = max(begun, t.actualEnd ?? t.intervals.compactMap(\.end).max() ?? begun)
        // 始めずに丸だけ付けたもの（長さが無い）は、いつしたか分からないので予定の時刻に
        if end - begun < MINUTE, let plan { return plan }
        return ShownSpan(start: begun, end: max(end, begun + MINUTE), actual: true)
    case .paused:
        // 止めている間は、いまに合わせて伸ばさない
        let last = t.intervals.compactMap(\.end).max() ?? begun
        return ShownSpan(start: begun, end: max(expected ?? last, last, begun + MINUTE), actual: true)
    default:
        return ShownSpan(start: begun, end: max(expected ?? now, now, begun + MINUTE), actual: true)
    }
}

/// 実行中のタスクが終わる見込み。遅れて始めた分・止めた分だけ、予定の終わりより後になる（過ぎていても、いまには合わせない）
public func expectedEnd(_ t: MTTask) -> EpochMs? {
    guard t.plannedEnd != nil else { return nil }
    return shownSpan(t, now: t.actualStart ?? t.intervals.map(\.start).min() ?? 0)?.end ?? t.plannedEnd
}

/// 予定の実際の時間（回ごと）。元の予定の時刻は変えない
public struct EventActual: Equatable, Sendable {
    public var start: EpochMs?
    public var end: EpochMs?
    public init(start: EpochMs? = nil, end: EpochMs? = nil) { self.start = start; self.end = end }
    init?(_ j: JSONValue?) {
        guard let o = j?.objectValue else { return nil }
        self.init(start: o["start"]?.intValue, end: o["end"]?.intValue)
        if start == nil, end == nil { return nil }
    }
    var json: JSONValue? {
        var o: [String: JSONValue] = [:]
        o["start"] = start.map(\.json); o["end"] = end.map(\.json)
        return o.isEmpty ? nil : .object(o)
    }
}

public extension MTEvent {
    static let actualsKey = "actuals"
    /// 自分で始めて自分で終える予定（既定は時刻どおり）
    var isManualRun: Bool { extra?["manualRun"]?.boolValue == true }
    var runStyle: RunStyle { RunStyle.of(specType, isEvent: true) }

    static func actualKey(originalStart: EpochMs?) -> String { originalStart.map { String($0) } ?? "one" }
    func actual(originalStart: EpochMs?) -> EventActual? { EventActual(extra?[Self.actualsKey]?[Self.actualKey(originalStart: originalStart)]) }

    mutating func setActual(_ a: EventActual?, originalStart: EpochMs?) {
        var x = extra?.objectValue ?? [:], all = x[Self.actualsKey]?.objectValue ?? [:]
        all[Self.actualKey(originalStart: originalStart)] = a?.json
        x[Self.actualsKey] = all.isEmpty ? nil : .object(all)
        extra = x.isEmpty ? nil : .object(x)
    }
}

/// 予定1回をカレンダーのどこに出すか
public func shownSpan(_ o: EventOccurrence, now: EpochMs) -> ShownSpan {
    let plan = ShownSpan(start: o.start, end: o.end, actual: false)
    guard !o.event.allDay, let a = o.event.actual(originalStart: o.originalStart) else { return plan }
    // 終わりだけ記録したものは、始まりは予定どおり
    let start = a.start ?? o.start
    if let end = a.end { return ShownSpan(start: min(start, end - MINUTE), end: end, actual: true) }
    // 時刻で終わる予定は、始まりがずれた分だけ終わりもずらす。自分で終える予定は、終えるまで伸ばす（押し忘れは12時間まで）
    let expected = start + o.end - o.start
    return ShownSpan(start: start, end: o.event.isManualRun ? max(expected, min(now, start + 12 * HOUR)) : expected, actual: true)
}

extension EventOccurrence {
    /// 1回分（ID は `予定` か `予定@元の開始`）
    public init(id: String, event: MTEvent, start: EpochMs, end: EpochMs) {
        self.init(id: id, masterId: event.id, originalStart: parseOccurrenceId(id)?.originalStart, event: event, start: start, end: end, title: event.title)
    }
    /// 実際の時間に置き直したもの（表示だけに使う）
    public func shown(now: EpochMs) -> EventOccurrence {
        let s = shownSpan(self, now: now)
        guard s.actual else { return self }
        var o = self; o.start = s.start; o.end = s.end
        return o
    }
}

extension Repository {
    /// 予定の実際の時間を記録する（nil で消す）。予定の時刻・ほかの回は変えない
    public func setEventActual(masterId: String, originalStart: EpochMs?, _ actual: EventActual?) throws {
        guard var e = event(masterId) else { throw RepositoryError("予定が見つかりません") }
        if let s = actual?.start, let end = actual?.end, end <= s { throw RepositoryError("終わりは始まりより後にしてください") }
        e.setActual(actual, originalStart: originalStart)
        try saveEvent(e, isNew: false)
    }

    public struct AutoRun: Equatable, Sendable {
        /// 始めた・終えたタスク
        public var started: [String] = []
        public var finished: [String] = []
        public var isEmpty: Bool { started.isEmpty && finished.isEmpty }
        public init(started: [String] = [], finished: [String] = []) { self.started = started; self.finished = finished }
    }

    /// 自動で始まる・終わるタスクを、いまの時刻に合わせる。記録は予定の時刻どおり（アプリを開くのが遅れても変わらない）。
    /// 開いていない間に始まって終わったものは、2日前までさかのぼって済みにする
    @discardableResult
    public func autoRunTasks(now: EpochMs) throws -> AutoRun {
        var out = AutoRun()
        try store.transaction {
            for var t in tasks() where t.kind == .do && !t.isArchived && !t.isCancelled && !t.isDone {
                guard t.specType != .morning, t.specType != .cleaning, !t.isAutoNight, let s = t.plannedStart, s <= now else { continue }
                let end = t.plannedEnd ?? s + HOUR
                if t.status == .notStarted {
                    guard t.isAutoStart, end > now || (t.isAutoEnd && end > now - 2 * DAY) else { continue }
                    var tr = try applyTaskAction(t, .start, at: s)
                    tr.action = "autoStart"
                    write(tr); t = tr.task
                    out.started.append(t.id)
                }
                guard t.status == .running, t.isAutoEnd, let planned = t.plannedEnd, planned <= now, planned >= (t.intervals.last?.start ?? planned) else { continue }
                var tr = try applyTaskAction(t, .finish, at: planned)
                tr.action = "autoFinish"
                write(tr)
                out.started.removeAll { $0 == t.id }
                out.finished.append(t.id)
            }
        }
        return out
    }
}
