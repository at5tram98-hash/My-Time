import Foundation
import SwiftUI
import Observation
import SwiftData
import MyTimeCore
import os

/// 保存の速さを測る（Console や `log show` で subsystem "mytime.perf" を見る）
enum PerfLog { static let save = Logger(subsystem: "mytime.perf", category: "save") }

/// 画面全体で共有する状態。書き込みはすべて Repository を通し、終わったら読み直して画面に反映する。
@MainActor
@Observable
final class AppModel {
    let repo: Repository
    let time = DomainTime.current
    let chatGPT = ChatGPTLiveConnection()

    /// 画面に出す予定・タスク（自動削除で片づけたものは含まない）
    private(set) var tasks: [MTTask] = []
    private(set) var events: [MTEvent] = []
    /// 出発の決まり（授業の出発時刻など）を変えたら増やす。出発を出す画面が描き直される
    var departureRevision = 0
    /// 読み直すたびに必ず増える番号（同期・起床アラームの覚えの鍵。画面からは見張らない）
    @ObservationIgnored private(set) var dataRevision = 0
    /// 自動削除で片づけた予定・タスク（1か月は分析のために中に残す）
    private(set) var archivedTasks: [MTTask] = []
    private(set) var archivedEvents: [MTEvent] = []
    /// 分析（振り返り）用：片づけたものも含む
    var analysisTasks: [MTTask] { tasks + archivedTasks }
    var analysisEvents: [MTEvent] { events + archivedEvents }
    private(set) var calendars: [MTCalendar] = []
    private(set) var subtasks: [MTSubtask] = []
    private(set) var employers: [MTEmployer] = []
    /// Read the shared catalog once per reload, rather than scanning every source for each row.
    private(set) var belongingsCatalog = BelongingsBook()
    /// Create Studio の種類（自分専用の種類）
    private(set) var studioTypes: [StudioType] = []
    private(set) var settings = AppSettings(json: nil)
    /// 同期待ちの変更の件数（設定の画面を出すときだけ数える。読み直しのたびには数えない）
    var outboxPending: Int { repo.store.outboxCount() }
    private(set) var wakeRule = WakeScheduleRule()
    /// 種類ごとのカレンダーへの出し方（normal / quiet / hidden）。設定を読み直すたびに作る
    private(set) var specDisplay: [SpecTypeId: String] = [:]

    /// 朝・夜・清掃などの設定の、読み取った値（設定を読み直すたびに捨てる）
    @ObservationIgnored var lifeCache: [String: Any] = [:]

    /// 直前の操作（画面には出さない。iPhone を振ると取り消せる）
    var toast: Toast?
    var errorMessage: String?
    /// 保存先を開けず、メモリ上で動いているとき（変更は保存されない）。画面の上に出し続ける
    var storeFailure: String?

    struct Toast: Identifiable, Equatable {
        let id = UUID()
        var text: String
        var undo: (() -> Void)?
        static func == (a: Toast, b: Toast) -> Bool { a.id == b.id }
    }

    init(store: RecordStore) {
        repo = Repository(store: store)
        try? repo.ensureDefaults()
        reload()
    }

    static func live(container: ModelContainer) -> AppModel {
        AppModel(store: SwiftDataStore(context: container.mainContext))
    }

    /// 表示の設定（端末の中だけの値）を変えたあとに外から呼ぶときは、必ず描き直す。
    /// 保存のあと（onlyChanges）は、変わったものだけを入れ替える（持ち物に印を付けただけで、カレンダー全体を描き直さない）
    func reload(onlyChanges: Bool = false) {
        // カレンダーは「自分」「みお」の2つ（取り込みで増えても、ここでまとめる。済んでいれば何もしない）
        _ = try? repo.consolidateCalendars()
        Prefs.apply()
        load(force: !onlyChanges)
        // 朝の自動配置（予定を変えたらすぐ付いて動く）。変えたら読み直す
        // UI テストでは -autoPlace を付けたときだけ朝・夜を自動で置く
        if autoPlaces {
            let m = placeMornings(), n = placeNights()
            if m || n { load(force: false) }
        }
        scheduleNotifications()
        chatGPT.changed(self)
        // 起床アラームは読み直しの後で（保存がまた読み直しを呼ぶため、入れ子にしない）。
        // 開いている間は、押した直後の動きと重ならないよう少し待ち、続けて押した分は1回にまとめる
        followUp?.cancel()
        followUp = Task { @MainActor [weak self] in
            if self?.isPreview == false, UIApplication.shared.applicationState == .active { try? await Task.sleep(for: .milliseconds(450)) }
            guard let self, !Task.isCancelled else { return }
            self.syncWakeAlarms()
            // タスクの完了・移動・削除を、集中モードの制限と監視にも合わせる
            FocusMode.shared.reconcile(model: self)
            // 前の予定から向かう回で、道の時間がまだ分からないものをマップで調べる
            await self.learnTravelRoutes()
        }
    }
    @ObservationIgnored private var followUp: Task<Void, Never>?
    /// 朝・夜を自動で置くか（UI テストでは -autoPlace を付けたときだけ）
    var autoPlaces: Bool { !isPreview || ProcessInfo.processInfo.arguments.contains("-autoPlace") }

    private func load(force: Bool) {
        dataRevision &+= 1
        var changed = force
        func set<T: Equatable>(_ path: ReferenceWritableKeyPath<AppModel, T>, _ value: T) {
            if force || self[keyPath: path] != value { self[keyPath: path] = value; changed = true }
        }
        // 出発の決まりが同じ日の授業の並びを見られるように（読み直すたびに覚えた分を捨てる）
        Departure.setDayProvider(time: time) { [weak self] day in
            guard let self, Thread.isMainThread else { return nil }
            // 隠した種類の授業も「続き」の判定には要る。日をまたぐ授業のため前の日から
            // 中止した回も渡す（毎週の出発時刻が、中止した授業に合わせたものかを見分ける）
            return MainActor.assumeIsolated { self.expanded(from: day - DAY, to: day + DAY, archived: false) }
        }
        let allTasks = repo.tasks(), allEvents = repo.events()
        set(\.tasks, allTasks.filter { !$0.isArchived })
        set(\.archivedTasks, allTasks.filter(\.isArchived))
        set(\.events, allEvents.filter { !$0.isArchived })
        set(\.archivedEvents, allEvents.filter(\.isArchived))
        spans = [:]
        set(\.calendars, repo.calendars())
        set(\.subtasks, repo.subtasks())
        set(\.employers, repo.employers())
        Prefs.useEmployers(employers)
        set(\.studioTypes, repo.studioTypes())
        // 設定と持ち物は、カレンダーの札には関わらない（番号を進めない）
        let book = (try? repo.belongingsSnapshot(time: time)) ?? BelongingsBook()
        if force || belongingsCatalog != book { belongingsCatalog = book }
        let saved = repo.settings()
        if force || settings != saved { settings = saved }
        lifeCache = [:]
        let rule = SmartWakeSettings.read(beta: BetaSettings.isEnabled)
        if force || wakeRule != rule { wakeRule = rule }
        var disp: [SpecTypeId: String] = [:]
        for (k, v) in settings.raw["iosSpecSettings"]?.objectValue ?? [:] {
            if let t = SpecTypeId(rawValue: k), let d = v["calendarDisplay"]?.stringValue, d != "normal" { disp[t] = d }
        }
        set(\.specDisplay, disp)
        if lastDeparture != Departure.settings { lastDeparture = Departure.settings; changed = true }
        if changed { departureRevision &+= 1 }
    }
    @ObservationIgnored private var lastDeparture: DepartureSettings?

    // MARK: 朝の自動配置（予定・タスクと起床アラームで同じ計算を使う）

    func autoPlaceMornings() {
        // 長時間の実行を完了と推測しない。本人が準備画面で実績を確定する。
        if placeMornings() { reload() }
        syncWakeAlarms()
    }

    func morningPlanning(on day: EpochMs) -> MorningPlanningResult {
        let day = time.startOfDay(day)
        let routine = morning(on: day)
        let estimate = routine.estimate()
        let occurrences = myEvents(from: time.addDays(day, -1), to: time.addDays(day, 1))
        return MorningAuto.planning(day: day, events: occurrences, tasks: tasks,
                                    prepMinutes: estimate.minutes, unknownSteps: estimate.unknown,
                                    bufferMinutes: routine.bufferMinutes, time: time)
    }

    func morningPlanning(for days: [EpochMs]) -> [EpochMs: MorningPlanningResult] {
        let days = Array(Set(days.map { time.startOfDay($0) })).sorted()
        guard let first = days.first, let last = days.last else { return [:] }
        let occurrences = myEvents(from: time.addDays(first, -1), to: time.addDays(last, 1))
        let usual = morning, choices = morningDaySteps
        let usualEstimate = usual.estimate()
        return Dictionary(uniqueKeysWithValues: days.map { day in
            // 工程を選んである日だけ見込みを計算し直す
            let estimate = choices.ids(on: day, time: time) == nil ? usualEstimate
                : usual.estimate(steps: usual.steps(on: day, choices: choices, time: time))
            let plan = MorningAuto.planning(day: day, events: occurrences, tasks: tasks,
                                            prepMinutes: estimate.minutes, unknownSteps: estimate.unknown,
                                            bufferMinutes: usual.bufferMinutes, time: time)
            return (day, plan)
        })
    }

    var nextMorningAnchor: MorningAnchor? {
        (0..<2).flatMap { offset in
            let day = time.addDays(time.startOfDay(now), offset)
            return MorningAuto.candidates(day: day, events: myEvents(from: day, to: time.addDays(day, 1)), tasks: tasks, time: time)
        }.filter { $0.start > now && $0.startsMorning }.sorted { ($0.start, $0.id) < ($1.start, $1.id) }.first
    }

    /// 7日分。固定された朝はその開始を尊重し、生成分は同じ planning の開始で鳴らす。
    /// 実際に鳴らす起床アラーム（自動の計算に「この回だけ」の補正を重ねたもの。画面・アラーム・代わりの通知で共通）
    var autoWakeAlarms: [WakeAlarm] { WakeOverrides.apply(wakeCandidates, now: now, time: time) }

    /// この時刻より後の起床（もう鳴った分も）。起きたかの確認に使う
    func wakeAlarms(since: EpochMs) -> [WakeAlarm] { WakeOverrides.apply(wakeCandidates, now: since, time: time) }

    /// 編集に出すのは、残っている自動の回か、時刻を後へ動かした回。
    var autoWakeAlarmsComputed: [WakeAlarm] {
        let now = now
        let candidates = wakeCandidates
        let adjusted = Set(WakeOverrides.apply(candidates, now: now, time: time).map(\.stableKey))
        return candidates.filter { $0.at > now || adjusted.contains($0.stableKey) }
    }

    /// 補正の時刻が自動の時刻より後になることがあるため、候補は当日の過去分を保持する。
    /// 次に読み直すまで使い回す（7日分の計画を、画面を描くたびに計算し直さない）
    private var wakeCandidates: [WakeAlarm] {
        _ = (tasks, events, settings, calendars)   // 覚えた分を返すときも見張る（変わったら描き直す）
        let margins = "\(MorningAuto.belongingsMinutes)|\(MorningAuto.leadMinutes)|\(MorningAuto.wakeMargin)|\(MorningAuto.firstAlarmLead)|\(Departure.settings)|\(UserDefaults.standard.object(forKey: Self.autoWakeKey) as? Bool ?? true)"
        let key = WakeKey(revision: dataRevision, day: time.startOfDay(now), beta: BetaSettings.isEnabled, rule: wakeRule, margins: margins)
        if let m = wakeMemo, m.key == key { return m.value }
        let value = makeWakeCandidates()
        wakeMemo = (key, value)
        return value
    }
    private struct WakeKey: Equatable { var revision: Int; var day: EpochMs; var beta: Bool; var rule: WakeScheduleRule; var margins: String }
    /// 朝と持ち物をまとめた表示の覚え（MorningMergeStore）
    @ObservationIgnored var mergeMemo: MorningMergeCache?
    @ObservationIgnored private var wakeMemo: (key: WakeKey, value: [WakeAlarm])?

    private func makeWakeCandidates() -> [WakeAlarm] {
        guard UserDefaults.standard.object(forKey: Self.autoWakeKey) as? Bool ?? true else { return [] }
        let beta = BetaSettings.isEnabled
        let rules = wakeRule
        let today = time.startOfDay(now)
        let days = (0..<7).map { time.addDays(today, $0) }
        let planned = morningPlanning(for: days)
        let routine = morning
        var plans: [MorningPlan] = []
        for day in days {
            guard rules.allows(day, time: time) else { continue }
            guard !repo.isAutoMorningSkipped(day: day, time: time) else { continue }
            let dayMornings = tasks.filter {
                $0.specType == .morning && !$0.isArchived && !$0.isCancelled && $0.plannedStart.map { time.isSameDay($0, day) } == true
            }
            if dayMornings.contains(where: { $0.isDone || $0.status == .running || $0.status == .paused }) { continue }
            let fixed = dayMornings.filter { !$0.isAutoMorning || !MorningAuto.canReposition($0) }
                .sorted { ($0.plannedStart ?? 0, $0.id) < ($1.plannedStart ?? 0, $1.id) }.first
            var plan = planned[day]?.plan
            if let fixed, let start = fixed.plannedStart {
                let duration = max(0, morning(on: day).estimate().minutes)
                if plan == nil {
                    let anchor = MorningAnchor(id: "manual:\(fixed.id)", kind: .task, title: fixed.title,
                                               start: fixed.plannedEnd ?? start, travelMinutes: 0)
                    plan = MorningPlan(anchor: anchor, start: start, end: fixed.plannedEnd ?? start,
                                       leaveAt: fixed.plannedEnd ?? start, prepMinutes: duration,
                                       belongingsMinutes: MorningAuto.belongingsMinutes, bufferMinutes: routine.bufferMinutes)
                } else {
                    plan?.start = start
                    plan?.end = fixed.plannedEnd ?? start + EpochMs(duration) * MINUTE
                }
            }
            if let plan { plans.append(plan) }
        }
        let wakes = MorningAuto.wakeAlarms(plans: plans, now: .min, time: time, leadMinutes: rules.leadMinutes)
        guard beta else { return wakes }
        // At the same minute the manually configured alarm takes priority.
        let manual = routine.alarms.filter(\.enabled)
        return wakes.filter { wake in
            let minute = time.minutesOfDay(wake.at)
            return !manual.contains { alarm in
                alarm.hour * 60 + alarm.minute == minute &&
                (alarm.weekdays.isEmpty || alarm.weekdays.contains(time.weekday(wake.at)))
            }
        }
    }

    func syncWakeAlarms() {
        guard !isPreview else { return }
        let routine = morning
        let cleaned = MorningAuto.removeLegacyAutoAlarms(routine)
        if cleaned.alarms != routine.alarms { saveMorning(cleaned) }
    }
    static let autoWakeKey = "morning.autoWake"

    func refreshWakeOptions() {
        wakeRule = SmartWakeSettings.read(beta: BetaSettings.isEnabled)
        scheduleNotifications()
    }

    private func placeMornings() -> Bool {
        let usual = morning, choices = morningDaySteps
        let usualEstimate = usual.estimate()
        var changed = false
        do {
            changed = try repo.preserveLegacyAutoMornings(time: time)
            // 7日分の繰り返しを1回だけ展開して日ごとに切り出す（以前は日ごとに全予定を展開していた）
            let first = time.startOfDay(now)
            let all = expandAll(events.filter { $0.calendarId == MTCalendar.selfId },
                                from: time.addDays(first, -1), to: time.addDays(first, 8), time: time)
            // 全タスクも1回だけ読み、置き直したときだけ読み直す
            var known = repo.tasks()
            let buffer = morning.bufferMinutes
            for offset in 0..<7 {
                let day = time.addDays(first, offset)
                let estimate = choices.ids(on: day, time: time) == nil ? usualEstimate
                    : usual.estimate(steps: usual.steps(on: day, choices: choices, time: time))
                // 前日から続く予定も衝突判定に含める。
                let lo = time.addDays(day, -1), hi = time.addDays(day, 1)
                let occurrences = all.filter { $0.start < hi && $0.end > lo }
                if try repo.autoPlaceMorning(day: day, events: occurrences, minutes: estimate.minutes,
                                             unknownSteps: estimate.unknown, bufferMinutes: buffer, time: time, tasks: known) != nil { changed = true; known = repo.tasks() }
            }
        } catch {
            errorMessage = "朝の自動配置を保存できませんでした。\(Self.reason(error))"
            Diagnostics.failure("morning", error, context: "朝の自動配置")
        }
        return changed
    }

    // MARK: 通知（端末内の予約。変更のたびに少し待ってから予約し直す）

    @ObservationIgnored private var notifyTask: Task<Void, Never>?
    private var isPreview: Bool { ProcessInfo.processInfo.arguments.contains("-inMemory") }

    func scheduleNotifications() {
        guard !isPreview else { return }
        notifyTask?.cancel()
        notifyTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            guard let self, !Task.isCancelled else { return }
            await NotificationScheduler.reschedule(model: self)
        }
    }

    /// iOS 版だけの設定（Web 版の設定に項目を足すだけ。Web 版は知らない項目を無視する）
    /// 既定でオン（2.5 から。開始の5分前と開始ちょうどに知らせる。iOS の許可は別）
    var notificationsEnabled: Bool { settings.raw["iosNotifications"]?.boolValue ?? true }
    var notifyMinutesBefore: Int { settings.raw["iosNotifyMinutes"]?.intValue.map(Int.init) ?? 5 }
    func setNotifications(enabled: Bool? = nil, minutes: Int? = nil) {
        updateSettings { s in
            var o: [String: JSONValue] = [:]
            if let enabled { o["iosNotifications"] = .bool(enabled) }
            if let minutes { o["iosNotifyMinutes"] = .number(Double(minutes)) }
            s.raw = s.raw.merging(.object(o))
        }
    }

    var planOptions: PlanOptions { PlanOptions(fromHour: settings.suggestFromHour, toHour: settings.suggestToHour) }

    var now: EpochMs { EpochMs(Date().timeIntervalSince1970 * 1000) }

    /// 書き込みを行い、失敗したら理由を表示する（入力・データはそのまま）
    @discardableResult
    func perform(_ message: String? = nil, sound: SoundEffect? = nil, undo: (() throws -> Void)? = nil, _ body: () throws -> Void) -> Bool {
        let before = SoundSnapshot(self)
        let started = DispatchTime.now().uptimeNanoseconds
        defer { PerfLog.save.notice("perform \(Double(DispatchTime.now().uptimeNanoseconds - started) / 1_000_000, format: .fixed(precision: 1), privacy: .public)ms") }
        do {
            try body()
            // reload() の中で朝の配置と起床アラームの同期も済む（以前は続けてもう一度配置していた）
            reload(onlyChanges: true)
            // ロック画面・Dynamic Island もすぐ合わせる（予定の取り消し・削除・移動が1分待たずに反映される。まとめて照合）
            LiveActivityCoordinator.shared.refresh(model: self)
            // 取り消せる操作だけを覚えておく（知らせは表示しない）
            if let undo {
                toast = Toast(text: message ?? "直前の変更", undo: { [weak self] in self?.perform(sound: .undo) { try undo() } })
            } else {
                // 取り消せない変更をしたあとに、それより前の変更を振って戻さない（後の記録を巻き戻してしまう）
                toast = nil
            }
            if let effect = sound ?? before.effect(to: SoundSnapshot(self), allDone: todayAllDone) { SoundBox.play(effect) }
            return true
        } catch {
            errorMessage = Self.reason(error)
            SoundBox.play(.error)
            if !(error is RepositoryError) { Diagnostics.failure("save", error, context: "保存") }
            reload()
            return false
        }
    }

    /// 今日のタスクをすべて終えたか（2つ以上あるときだけ。1つを終えたときは「完了」の音）
    private var todayAllDone: Bool {
        let today = tasks.filter { !$0.isArchived && !$0.isCancelled && $0.plannedStart.map { time.isSameDay($0, now) } == true }
        return today.count > 1 && today.allSatisfy(\.isDone)
    }

    /// 画面に出す失敗の理由。保存先など iOS のエラーの文（英語の長い文）はそのまま出さない
    static func reason(_ error: Error) -> String {
        if !(type(of: error) is NSError.Type), let known = error as? CustomStringConvertible { return known.description }
        return "保存できませんでした。もう一度お試しください。（\(Diagnostics.describe(error))）"
    }

    // MARK: 読み取りの補助

    private struct Span: Hashable {
        var from: EpochMs
        var to: EpochMs
        var archived: Bool
    }
    /// 同じ期間の繰り返しの展開を、次に読み直すまで使い回す（1回の描画で同じ日を何度も展開していた）
    @ObservationIgnored private var spans: [Span: [EventOccurrence]] = [:]

    private func expanded(from: EpochMs, to: EpochMs, archived: Bool = false) -> [EventOccurrence] {
        // 覚えた分を返すときも events を読む（読まないと、予定が変わっても画面が描き直されない）
        let source = archived ? analysisEvents : events
        guard from < to else { return [] }
        // 日の境目にそろえて展開し、必要な分だけ切り出す（「今から」の問い合わせも、同じ日の間は使い回せる）
        let lo = time.startOfDay(from), last = time.startOfDay(to)
        let hi = last == to ? to : time.addDays(last, 1)
        let key = Span(from: lo, to: hi, archived: archived)
        let all: [EventOccurrence]
        if let known = spans[key] { all = known } else {
            // もっと長い期間を展開してあれば、そこから切り出す
            if let wide = spans.first(where: { $0.key.archived == archived && $0.key.from <= lo && $0.key.to >= hi })?.value {
                all = wide.filter { $0.start < hi && $0.end > lo }
            } else {
                all = expandAll(source, from: lo, to: hi, time: time)
            }
            if spans.count >= 64 { spans.removeAll(keepingCapacity: true) }
            spans[key] = all
        }
        return lo == from && hi == to ? all : all.filter { $0.start < to && $0.end > from }
    }
    /// すべての人・種類の回（絞り込みなし）。次に読み直すまで使い回す
    func allOccurrences(from: EpochMs, to: EpochMs, archived: Bool = false) -> [EventOccurrence] { expanded(from: from, to: to, archived: archived) }

    func subtasks(of taskId: String) -> [MTSubtask] { subtasks.filter { $0.taskId == taskId } }
    func calendar(_ id: String?) -> MTCalendar? { calendars.first { $0.id == id } }
    /// 「自分」（最初のカレンダー）以外の人の予定か。時間軸の札では、ほかの人の予定にだけ人のしるしを付ける
    func isOtherPerson(_ calendarId: String?) -> Bool { calendarId != nil && calendarId != MTCalendar.selfId && calendars.count > 1 }
    /// 人ごとの表示・非表示（隠すだけで予定は消えない）
    func setCalendarVisible(_ id: String, _ visible: Bool) {
        _ = perform(visible ? "表示しました" : "隠しました", undo: { try self.repo.setCalendarVisible(id, !visible) }) { try repo.setCalendarVisible(id, visible) }
    }
    /// 表示する予定。取り消した予定は既定で含めない（通知・ロック画面・給与・計画・分析に使わない）。
    /// カレンダーと今日の時間軸だけ includeStruck: true で灰色に出す
    func visibleEvents(from: EpochMs, to: EpochMs, includeArchived: Bool = false, includeStruck: Bool = false) -> [EventOccurrence] {
        let hidden = Set(calendars.filter { !$0.visible }.map(\.id))
        // 種類の設定で「出さない」にした種類は出さない
        let hiddenTypes = Set(specDisplay.filter { $0.value == "hidden" }.map(\.key))
        let all = expanded(from: from, to: to, archived: includeArchived)
            .filter { !hidden.contains($0.event.calendarId) && !($0.event.specType.map(hiddenTypes.contains) ?? false) }
        // 「表示と動き」で「ほかの人の予定を出さない」にしたとき
        let shown = Prefs.hideOthers ? all.filter { $0.event.calendarId == MTCalendar.selfId } : all
        return includeStruck ? shown : shown.filter { !$0.isStruck }
    }
    /// 下に引っぱって最新にする：読み直し・朝の置き直し・ChatGPT の同期・ロック画面と通知の照合
    @MainActor
    func refreshAll() async {
        let started = Date()
        reload()
        autoPlaceMornings()
        await chatGPT.sync(self)
        LiveActivityCoordinator.shared.refresh(model: self)
        scheduleNotifications()
        // すぐ終わっても、引っぱった手応えが分かるよう少しだけ待つ
        let wait = 0.45 - Date().timeIntervalSince(started)
        if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }

    /// ほかの人の予定をうすく出すか（「表示と動き」で選ぶ）
    func dimOther(_ calendarId: String?) -> Bool { isOtherPerson(calendarId) && (Prefs.dimOthers || Prefs.minimizeOthers) }
    /// 「自分」の予定だけ（今日の画面・朝の目安。カレンダーの表示の切り替えに関係なく出す）
    /// 時間の重なり（自分の予定と時刻を決めたタスク。決まりは ScheduleConflicts に1つ）
    func conflicts(start: EpochMs, end: EpochMs, excludingEvent: String? = nil, excludingTask: String? = nil) -> [ScheduleConflict] {
        ScheduleConflicts.find(start: start, end: end, events: myEvents(from: start - DAY, to: end + HOUR),
                               tasks: tasks.filter { ($0.calendarId ?? MTCalendar.selfId) == MTCalendar.selfId },
                               excludingEvent: excludingEvent, excludingTask: excludingTask)
    }

    func myEvents(from: EpochMs, to: EpochMs, includeStruck: Bool = false) -> [EventOccurrence] {
        let hiddenTypes = Set(specDisplay.filter { $0.value == "hidden" }.map(\.key))
        let all = expanded(from: from, to: to)
            .filter { $0.event.calendarId == MTCalendar.selfId && !($0.event.specType.map(hiddenTypes.contains) ?? false) }
        return includeStruck ? all : all.filter { !$0.isStruck }
    }
    /// 予定の色：自分で決めた色 → 勤務先の色（勤務先の画面で決めたとき）→ カレンダーの色
    func eventColor(_ e: MTEvent) -> String {
        e.colorOverride ?? employer(e.employerId).flatMap { $0.raw["pay"] != nil ? $0.pay.color : nil }
            // 「自分」の中の授業・勤務は種類の色（カレンダーをまとめても見分けられるように）
            ?? (e.calendarId == MTCalendar.selfId ? e.specType.flatMap { $0 == .class || $0 == .shift ? SPEC_BY_ID[$0]?.color : nil } : nil)
            ?? calendar(e.calendarId)?.color ?? "#0A84FF"
    }
    /// 回の色（取り消した回は灰色）
    func occurrenceColor(_ o: EventOccurrence) -> Color { o.isStruck ? Color.gray : Color(hex: eventColor(o.event)) }
    func employer(_ id: String?) -> MTEmployer? { employers.first { $0.id == id } }
    func studioType(_ id: String?) -> StudioType? { studioTypes.first { $0.id == id } }

    /// 未割当（時間を決めていない実行タスク）
    var inbox: [MTTask] { tasks.filter { $0.kind == .do && !$0.isDone && $0.plannedStart == nil && $0.onDay == nil }.sorted { ($0.deadline ?? .max) < ($1.deadline ?? .max) } }

    func updateSettings(_ change: (inout AppSettings) -> Void) {
        repo.updateSettings(change)
        // 保存に失敗したら、変更は取り消されている（画面は読み直した保存済みの値になる）
        if let e = (repo.store as? SwiftDataStore)?.lastSaveError {
            errorMessage = "保存できませんでした。変更は元に戻しました。（\(Diagnostics.describe(e))）"
        }
        reload(onlyChanges: true)
    }

    /// 直前の設定の保存が成功したか
    var lastSaveSucceeded: Bool { (repo.store as? SwiftDataStore)?.lastSaveError == nil }
}

/// 時刻と日付の表示
extension AppModel {
    func hm(_ t: EpochMs) -> String { time.hm(t) }
    func dayTitle(_ t: EpochMs) -> String {
        let c = time.calendar.dateComponents([.month, .day], from: time.date(t))
        return "\(c.month ?? 0)月\(c.day ?? 0)日 \(DomainTime.weekdayJa[time.weekday(t)])曜日"
    }
}
