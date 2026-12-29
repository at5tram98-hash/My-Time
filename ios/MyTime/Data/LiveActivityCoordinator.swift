import Foundation
import SwiftUI
import MyTimeCore
#if canImport(ActivityKit)
import ActivityKit
#endif

/// Live Activity（ロック画面・ダイナミックアイランド）を1か所で開始・更新・終了する。
///
/// - 候補（次の授業・バイト・朝・清掃・勉強・移動・実行中のタスク・チェックポイント）を予定とタスクから毎回作り直し、
///   LivePlanner の重要度で今出すものを決める。端末がどれをダイナミックアイランドに出すかは OS が決める。
/// - ID は「元の予定・タスクの ID ＋ 表示を始める時刻」。予定を動かす・消すと ID が変わり、古いものは終える（T-03）。
/// - iOS 26 以降は、これから始まる授業・バイトを「予約開始」しておく（アプリを開いていなくても時刻になると出る）。
///   それより前の iOS では予約できないため、アプリを開いたとき・通知を受けたときに始める（通知が代わりの手段）。
/// - アプリが動いていない間に終える仕組み（サーバーからのプッシュ）は無いため、終わる時刻を staleDate に入れ、
///   時刻を過ぎると「終了」と表示する。次にアプリを開いたときに終える。
/// - ロック画面で払って消したものは、その予定・タスクが終わるまで出し直さない（「いま照合する」で忘れる）。
@MainActor
final class LiveActivityCoordinator {
    static let shared = LiveActivityCoordinator()
    private var pending: Task<Void, Never>?
    private var ticker: Task<Void, Never>?
    private var reconciliationTail: Task<Report, Never>?
    private var reconciliationSequence: UInt64 = 0

    struct Item {
        var candidate: LiveCandidate
        var content: MyTimeActivityAttributes.ContentState
        /// この時刻で表示が古くなる（開始前は開始時刻、進行中は終了時刻）。表示側が次の段階へ移る
        var staleAt: EpochMs
        /// 途中で中身が変わる時刻（詳細スケジュールの「いま」「次」）。裏の照合を頼む
        var changeAt: EpochMs? = nil
    }

    var activitiesEnabled: Bool {
        #if canImport(ActivityKit)
        return ActivityAuthorizationInfo().areActivitiesEnabled
        #else
        return false
        #endif
    }

    /// データが変わったとき（少し待ってまとめて照合する）
    func refresh(model: AppModel) {
        pending?.cancel()
        pending = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            await self?.reconcile(model: model)
        }
    }

    /// アプリが前面にある間は1分ごとに照合する（授業の切り替え・バイトの開始15分前など）
    func startTicking(model: AppModel) {
        ticker?.cancel()
        ticker = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                await self?.reconcile(model: model)
                try? await Task.sleep(for: .seconds(60))
            }
        }
    }

    func stopTicking() { ticker?.cancel(); ticker = nil }

    // MARK: 照合

    /// 照合の結果（設定の診断に出す）
    struct Report { var active = 0; var scheduled = 0; var ended = 0; var deferred = 0; var failed = 0; var at = Date() }
    private(set) var lastReport = Report()

    @discardableResult
    func reconcile(model: AppModel, allowStarting: Bool = true, forgetDismissed: Bool = false) async -> Report {
        await serialize {
            if forgetDismissed { self.dismissed = [] }
            return await self.applyReconciliation(model: model, allowStarting: allowStarting)
        }
    }

    // MARK: 払って消したもの

    /// アプリが出した表示の控え。アプリが閉じている間に払われると一覧からも消えるので、保存しておく
    private struct Shown: Codable {
        var activityID: String
        /// 実際に出ているのを確かめたか（予約しただけで始まらなかったものと区別する）
        var seen: Bool
        /// 入れ直すとまとめて消えることがあるので、同じアプリのときだけ「払った」と見なす
        var bundle: String
        /// 出したときの iPhone の起動時刻（秒）。再起動で一覧から消えたものを「払った」と間違えない
        var boot: Double?
    }
    /// iPhone が起動した時刻（秒）。時計の補正で少し動くので、比べるときは幅を持たせる
    private static let bootTime: Double = {
        var value = timeval()
        var size = MemoryLayout<timeval>.stride
        guard sysctlbyname("kern.boottime", &value, &size, nil, 0) == 0 else { return 0 }
        return Double(value.tv_sec)
    }()
    private static func sameBoot(_ record: Shown) -> Bool { record.boot.map { abs($0 - bootTime) < 120 } ?? true }
    private static let shownKey = "live.shown.v1", dismissedKey = "live.dismissed.v1"

    private var shown: [String: Shown] {
        get {
            guard let d = UserDefaults.standard.data(forKey: Self.shownKey) else { return [:] }
            return (try? JSONDecoder().decode([String: Shown].self, from: d)) ?? [:]
        }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: Self.shownKey) }
    }
    /// 払って消した表示の ID
    private var dismissed: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: Self.dismissedKey) ?? []) }
        set { UserDefaults.standard.set(newValue.sorted(), forKey: Self.dismissedKey) }
    }

    #if canImport(ActivityKit)
    private var observers: [String: Task<Void, Never>] = [:]

    /// 出した・予約したことを控え、払われるのを見張る
    private func track(_ activity: Activity<MyTimeActivityAttributes>, seen: Bool) {
        let source = activity.attributes.sourceId
        let before = shown[source]
        let same = before?.activityID == activity.id
        let record = Shown(activityID: activity.id, seen: seen || (same && before?.seen == true),
                           bundle: Bundle.main.bundlePath, boot: Self.bootTime)
        if !same || before?.seen != record.seen || before?.bundle != record.bundle || before.map(Self.sameBoot) != true { shown[source] = record }
        guard observers[activity.id] == nil else { return }
        let id = activity.id
        observers[id] = Task { @MainActor [weak self] in
            for await state in activity.activityStateUpdates {
                if state == .dismissed { self?.noteDismissed(source: source, activityID: id) }
                if state == .dismissed || state == .ended { break }
            }
            self?.observers[id] = nil
        }
    }

    /// 控えと同じ表示が消えたときだけ「払った」とする（アプリが終えたものは、先に控えを消してある）
    private func noteDismissed(source: String, activityID: String) {
        guard shown[source]?.activityID == activityID else { return }
        shown[source] = nil
        dismissed.insert(source)
    }

    /// アプリから終える（払ったものと区別するため、先に控えを消す）
    private func finish(_ activity: Activity<MyTimeActivityAttributes>) async {
        let source = activity.attributes.sourceId
        if shown[source]?.activityID == activity.id { shown[source] = nil }
        await activity.end(nil, dismissalPolicy: .immediate)
    }

    /// 前回の照合のあとに払われたものを見つける
    private func collectDismissals(_ existing: [Activity<MyTimeActivityAttributes>]) {
        for activity in existing {
            let source = activity.attributes.sourceId
            switch activity.activityState {
            case .dismissed: noteDismissed(source: source, activityID: activity.id)
            case .ended: if shown[source]?.activityID == activity.id { shown[source] = nil }
            default:
                // 出ているなら払われていない（一覧が遅れて届いたときに、ここで直る）
                if dismissed.contains(source) { dismissed.remove(source) }
                track(activity, seen: activity.activityState == .active || activity.activityState == .stale)
            }
        }
        let listed = Set(existing.map(\.id))
        for (source, record) in shown where !listed.contains(record.activityID) {
            if record.seen && record.bundle == Bundle.main.bundlePath && Self.sameBoot(record) { dismissed.insert(source) }
            shown[source] = nil
        }
    }
    #endif

    private func serialize(_ operation: @escaping @MainActor () async -> Report) async -> Report {
        let previous = reconciliationTail
        reconciliationSequence &+= 1
        let sequence = reconciliationSequence
        let operationTask = Task { @MainActor in
            _ = await previous?.value
            return await operation()
        }
        reconciliationTail = operationTask
        let result = await operationTask.value
        if sequence == reconciliationSequence { reconciliationTail = nil }
        return result
    }

    private func applyReconciliation(model: AppModel, allowStarting: Bool) async -> Report {
        var r = Report()
        #if canImport(ActivityKit)
        guard activitiesEnabled else {
            LiveBackground.setActivityDate(nil)
            shown = [:]
            lastReport = r
            return r
        }
        let existing = Activity<MyTimeActivityAttributes>.activities.sorted { lhs, rhs in
            (lhs.activityState == .active ? 0 : 1, lhs.id) < (rhs.activityState == .active ? 0 : 1, rhs.id)
        }
        collectDismissals(existing)
        let now = model.now
        let prefs = model.livePrefs
        let pause = prefs.pauseEnd(at: now)
        func displayIsCurrent() -> Bool {
            let latest = model.livePrefs
            return latest.privacy == prefs.privacy && latest.pausedUntil == prefs.pausedUntil
        }
        let priorities = LivePlanner.priorities(for: prefs.priorityOrder)
        let all = pause == nil ? candidates(model: model, now: now) : []
        // 払ったものは出さない。予定・タスクが終わったものは忘れる
        if pause == nil && !dismissed.isEmpty { dismissed.formIntersection(all.map(\.candidate.id)) }
        let hidden = dismissed
        let items = all.filter { !hidden.contains($0.candidate.id) }.map { source in
            var item = source
            item.candidate = LivePlanner.applyingPriorities(priorities, to: source.candidate)
            if prefs.privacy { item.content = privateContent(source.content, kind: item.candidate.kind) }
            return item
        }
        let byID = Dictionary(grouping: items, by: \.candidate.id)
        func item(for candidate: LiveCandidate) -> Item? {
            byID[candidate.id]?.first { $0.candidate == candidate }
        }
        // 裏の照合では新しく始められない。始められないものに場所を譲って、いま出ているものを消さない
        let listed = Set(existing.filter { $0.activityState != .ended && $0.activityState != .dismissed }.map(\.attributes.sourceId))
        let selectable = allowStarting ? items : items.filter { listed.contains($0.candidate.id) }
        if !allowStarting { r.deferred += items.filter { $0.candidate.isLive(at: now) && !prefs.disabled.contains($0.candidate.kind) && !listed.contains($0.candidate.id) }.count }
        let live = LivePlanner.select(selectable.map(\.candidate), now: now, disabled: prefs.disabled, limit: max(1, min(2, prefs.maxConcurrent)))
        var keep = Set(live.map(\.id))
        // 予約開始（iOS 26 以降）：これから24時間の授業・バイト・移動・チェックポイントを、近いものから4件まで。
        // 5件目以降は予約せず、近づいたときの照合（アプリを開いたとき）と通知で補う
        var schedule: [Item] = []
        if #available(iOS 26.0, *) {
            let up = LivePlanner.upcoming(items.map(\.candidate), now: now, disabled: prefs.disabled, within: 24 * HOUR)
                // 朝の10分前の数え下げも予約する（アプリを開いていない朝でも、島に出す）
                .filter { ([.classNext, .shift, .transit, .checkpoint, .event].contains($0.kind) || $0.id.hasPrefix("morning-pre:")) && !keep.contains($0.id) }
            schedule = up.prefix(4).compactMap(item(for:))
            keep.formUnion(schedule.map(\.candidate.id))
            if up.count > 4 { Diagnostics.record("live", ok: true, "予約は近い4件まで（残り\(up.count - 4)件は近づいてから）") }
        }
        var surviving: [String: Activity<MyTimeActivityAttributes>] = [:]
        for activity in existing {
            let id = activity.attributes.sourceId
            if activity.activityState == .dismissed { continue }
            // 長く出して iOS が終えたものは、ロック画面に残る。出し直すものと2枚にならないよう片づける
            if activity.activityState == .ended {
                await activity.end(nil, dismissalPolicy: .immediate)
                continue
            }
            if !keep.contains(id) || surviving[id] != nil {
                await finish(activity)
                r.ended += 1
            } else {
                surviving[id] = activity
            }
        }
        // 今出すもの：あれば内容を更新、なければ始める
        for c in live {
            guard let item = item(for: c) else { continue }
            let content = ActivityContent(state: item.content, staleDate: model.time.date(item.staleAt), relevanceScore: Self.relevance(c))
            guard displayIsCurrent() else { break }
            var current = surviving[c.id]
            if #available(iOS 26.0, *), let activity = current, activity.activityState == .pending, prefs.privacy,
               privateContent(activity.content.state, kind: c.kind) != activity.content.state {
                await finish(activity)
                r.ended += 1
                current = nil
            }
            guard displayIsCurrent() else { break }
            if let a = current {
                if !matches(a.content, content) { await a.update(content) }
                r.active += 1
            } else {
                guard allowStarting else { r.deferred += 1; continue }
                do {
                    let started = try Activity.request(attributes: MyTimeActivityAttributes(kind: c.kind.rawValue, sourceId: c.id), content: content, pushType: nil)
                    track(started, seen: true)
                    r.active += 1
                } catch {
                    r.failed += 1
                    Diagnostics.failure("live", error, context: "\(c.kind.label)の表示を始められませんでした")
                }
            }
        }
        if #available(iOS 26.0, *) {
            for item in schedule {
                guard displayIsCurrent() else { break }
                let content = ActivityContent(state: item.content, staleDate: model.time.date(item.staleAt), relevanceScore: Self.relevance(item.candidate))
                if let activity = surviving[item.candidate.id] {
                    if activity.activityState == .pending, matches(activity.content, content) {
                        r.scheduled += 1
                        continue
                    }
                    let alreadyPrivate = privateContent(activity.content.state, kind: item.candidate.kind) == activity.content.state
                    if !allowStarting && (!prefs.privacy || alreadyPrivate) && activity.activityState == .pending {
                        r.scheduled += 1
                        r.deferred += 1
                        continue
                    }
                    // A scheduled alert keeps the text supplied at request time. Replace it when that content changes.
                    await finish(activity)
                    r.ended += 1
                }
                guard displayIsCurrent() else { break }
                guard allowStarting else { r.deferred += 1; continue }
                // 朝の数え下げは、始まるときにチャイムを鳴らす（短い文で、すぐ小さな島に戻る）
                let morningPre = item.candidate.id.hasPrefix("morning-pre:") || item.candidate.id.hasPrefix("clock:")
                let alert = AlertConfiguration(title: LocalizedStringResource(stringLiteral: item.candidate.id.hasPrefix("morning-pre:") ? "朝の準備まであと10分" : item.content.title),
                                               body: LocalizedStringResource(stringLiteral: item.content.detail ?? ""),
                                               sound: morningPre ? (SoundBox.alarmFile(.event).map { .named($0) } ?? .default) : .default)
                do {
                    let reserved = try Activity.request(attributes: MyTimeActivityAttributes(kind: item.candidate.kind.rawValue, sourceId: item.candidate.id),
                                                        content: content, pushType: nil, style: .standard, alertConfiguration: alert,
                                                        start: model.time.date(item.candidate.showFrom))
                    track(reserved, seen: false)
                    r.scheduled += 1
                } catch {
                    r.failed += 1
                    Diagnostics.failure("live", error, context: "\(item.candidate.kind.label)の予約ができませんでした（通知で知らせます）")
                }
            }
        }
        if r.failed == 0 {
            let deferred = r.deferred == 0 ? "" : "・アプリを開いたときに再確認 \(r.deferred)件"
            Diagnostics.record("live", ok: true, "表示 \(r.active)件・予約 \(r.scheduled)件\(deferred)")
        }
        // 次に表示が変わる時刻（移動の区間の切り替わりなど）に、裏でもう一度照合を頼む（OS の都合で遅れることがある）
        let next = pause ?? items.filter { keep.contains($0.candidate.id) }.flatMap { [$0.staleAt, $0.changeAt].compactMap { $0 } }.filter { $0 > now }.min()
        LiveBackground.setActivityDate(next.map { model.time.date($0) })
        #endif
        lastReport = r
        return r
    }

    /// ダイナミックアイランドに出す順。同じ重要度なら、後に始まるものを上にする
    /// （同点だと iOS は先に出したものを選び、終わった授業の「終了」が次の授業を隠してしまう）
    private static func relevance(_ c: LiveCandidate) -> Double {
        let week = 7 * DAY
        return Double(c.priority) + Double(c.start % week) / Double(week)
    }

    /// すべて終える（設定の「いま出ているものをすべて終える」）。
    /// 払ったのと同じ扱いにして、1分後の照合で同じものを出し直さない。これから始まる予約は、次の照合で入れ直す
    func endAll() async {
        _ = await serialize {
            var report = Report()
            #if canImport(ActivityKit)
            for activity in Activity<MyTimeActivityAttributes>.activities {
                if activity.activityState == .active || activity.activityState == .stale {
                    self.dismissed.insert(activity.attributes.sourceId)
                }
                await self.finish(activity)
                report.ended += 1
            }
            #endif
            LiveBackground.setActivityDate(nil)
            self.lastReport = report
            return report
        }
    }

    #if canImport(ActivityKit)
    private func matches(_ a: ActivityContent<MyTimeActivityAttributes.ContentState>,
                         _ b: ActivityContent<MyTimeActivityAttributes.ContentState>) -> Bool {
        a.state == b.state && a.staleDate == b.staleDate && a.relevanceScore == b.relevanceScore
    }
    #endif

    private func privateContent(_ source: MyTimeActivityAttributes.ContentState,
                                kind: LiveKind) -> MyTimeActivityAttributes.ContentState {
        var content = source
        switch kind {
        case .shift: content.title = "勤務"
        case .classNext: content.title = "授業"
        case .transit: content.title = "移動"
        case .task: content.title = "タスク"
        case .event: content.title = "予定"
        default: content.title = source.kindName ?? kind.label
        }
        content.headline = nil
        content.detail = nil
        content.next = nil
        content.after = nil
        content.subNow = nil
        content.subNext = nil
        content.routeURL = nil
        content.legs = nil
        content.items = nil
        content.layout = nil
        if kind == .task { content.canComplete = false }
        content.compactLeading = nil
        content.compactTrailing = nil
        if let done = source.progressDone, let total = source.progressTotal, total > 0 {
            content.compactTrailing = "\(min(total, max(0, done)))/\(total)"
        }
        content.status = nil
        if source.pausedElapsed != nil { content.status = "一時停止中" }
        if source.overrun == true { content.status = "予定より延長" }
        if kind != .morning { content.token = nil }
        return content
    }

    /// いま出ているもの（設定画面の確認用）
    var activeSummaries: [String] {
        #if canImport(ActivityKit)
        return Activity<MyTimeActivityAttributes>.activities.filter { $0.activityState == .active || $0.activityState == .stale || "\($0.activityState)" == "pending" }
            .map { a in
                let st = a.content.state
                // 診断用に、小さい表示の左・状態・次に続くものも添える（何が出ているかを確かめられる）
                let parts = [st.compactLeading.map { "左:\($0)" }, st.status.map { "状態:\($0)" }, st.after.map { "次:\($0)" },
                             st.progressSkipped.flatMap { $0 > 0 ? "スキップ:\($0)" : nil }].compactMap { $0 }
                return "\(LiveKind(rawValue: a.attributes.kind)?.label ?? "")：\(st.title)" + ("\(a.activityState)" == "pending" ? "（予約）" : "")
                    + (parts.isEmpty ? "" : "［" + parts.joined(separator: "・") + "］")
            }
        #else
        return []
        #endif
    }

    // MARK: 候補を作る

    /// 短くする（Compact に入れる。長い名前は先頭だけ）
    static func short(_ s: String, _ n: Int) -> String {
        let t = s.trimmingCharacters(in: .whitespaces)
        return t.count <= n ? t : String(t.prefix(n))
    }

    /// 教室の表示。「12号館510教室」なども「12510」のようにつなげて出す（大きな見出しも、左の短い表示も同じ）
    static func roomText(_ raw: String) -> (full: String, code: String) {
        let r = compactRoom(raw)
        return (r, short(r, 6))
    }

    /// 授業の教室。その回だけの変更は classInfo に入るので、そちらを先に見る
    static func rawRoom(_ e: MTEvent) -> String? {
        let own = e.classInfo?["room"]?.stringValue
        if let own, !own.isEmpty { return own }
        let spec = e.extra?["spec"]?["details"]?["room"]?.stringValue
        return spec.flatMap { $0.isEmpty ? nil : $0 }
    }

    func candidates(model: AppModel, now: EpochMs) -> [Item] {
        var out: [Item] = []
        let time = model.time
        let prefs = model.livePrefs
        let privacy = prefs.privacy
        let occ = model.visibleEvents(from: now - 12 * HOUR, to: time.addDays(time.startOfDay(now), 2))
            // ほかの人の授業・勤務・移動は、自分のものとして出さない
            .filter { !model.isOtherPerson($0.event.calendarId) }
        func range(_ s: EpochMs, _ e: EpochMs) -> String {
            // 日をまたぐときは終わりに「翌」
            "\(time.hm(s))〜" + (time.isSameDay(s, e - 1) ? "" : "翌") + time.hm(e)
        }
        func date(_ t: EpochMs) -> Date { time.date(t) }
        /// 時刻で決まる段階：開始前は開始時刻で stale、進行中は終了時刻で stale
        func timed(start: EpochMs, end: EpochMs) -> (phase: String, stale: EpochMs) { now < start ? ("before", start) : ("active", end) }
        /// 詳細スケジュールが次に切り替わる時刻
        func subChange(_ o: EventOccurrence) -> EpochMs? {
            guard !privacy else { return nil }
            var minutes: [Int] = []
            for it in SubSchedule.items(o.event.extra) {
                minutes += [it.startMin, it.endMin]
                // 経路は、乗る・降りる時刻でも書き換える
                for t in it.route?.times(start: it.startMin) ?? [] { minutes += [t.depart, t.arrive] }
            }
            return minutes.map { o.start + EpochMs($0) * MINUTE }.filter { $0 > now && $0 < o.end }.min()
        }
        /// 詳細スケジュールの「いま」「次」（人前モードでは出さない）
        func sub(_ o: EventOccurrence) -> (now: String?, next: String?) {
            guard !privacy else { return (nil, nil) }
            let xs = SubSchedule.items(o.event.extra).filter { $0.lane == .event || !$0.done }
            let m = Int((now - o.start) / MINUTE)
            let nx = xs.first { $0.startMin > m }
            let cur = SubSchedule.current(xs, minute: m)
            // 経路の最中は、いますること（北大路で烏丸線に乗る など）
            return (cur.flatMap { c in c.route?.guide(minute: m - c.startMin)?.text } ?? cur?.title, nx.map { "\($0.title) \(time.hm(o.start + EpochMs($0.startMin) * MINUTE))" })
        }
        /// 場所がある予定は、ロック画面から Apple マップの経路を開ける
        func route(_ o: EventOccurrence) -> String? {
            guard !privacy, let p = o.event.placeName, !p.isEmpty else { return nil }
            return "mytime://route/\(o.id)"
        }

        // 授業：次の授業を1つ（休講＝取り消し・削除した回は occ に入らない。教室の変更はそのまま反映される）
        let isClass: (MTEvent) -> Bool = { e in e.specType == .class || e.classInfo != nil || model.calendar(e.calendarId)?.kind == .class }
        // 授業・バイトは「始まるまで」が大事：始まったら終える（授業中・勤務中に大きく出し続けない）。
        // 予定で「最中も出す」にしたもの・選んだカレンダーだけ、終わるまで出す
        func keepDuring(_ o: EventOccurrence) -> Bool {
            // 既定：始まってからも終わるまで「あと何分」を小さく出す（設定「授業中・勤務中も出す」でオフにできる）
            o.event.extra?["liveDuring"]?.boolValue ?? Prefs.bool(Prefs.liveDuring, true) || prefs.keepDuring.contains(o.event.calendarId)
        }
        let classes = occ.filter { isClass($0.event) && !$0.event.allDay && !$0.isStruck && !$0.event.isArchived }
        /// 授業を出し始める時刻：開始の何分前。前の授業の表示がまだ出ている間は、それが終わってから（授業中に次の授業で鳴らさない）
        func classFrom(_ c: EventOccurrence) -> EpochMs {
            let lead = c.start - EpochMs(prefs.classLeadMinutes) * MINUTE
            let previous = classes.filter { $0.id != c.id && $0.event.calendarId == c.event.calendarId }
                .map { keepDuring($0) ? $0.end : $0.start + MINUTE }
                .filter { $0 <= c.start }.max()
            return max(lead, previous ?? lead)
        }
        func addClass(_ c: EventOccurrence) {
            let room = Self.rawRoom(c.event).map(Self.roomText)
            let from = classFrom(c)
            let keep = keepDuring(c)
            let until = keep ? c.end : c.start + MINUTE
            let quiz = ClassQuiz.on(c.event, day: c.start, time: time) != nil
            let t = timed(start: c.start, end: until)
            // 同じ日のこの後の授業（授業中・休み時間に「次」が分かる）
            let after: String? = privacy ? nil : LivePlanner.followingClass(after: c, in: occ, isClass: isClass, time: time)
                .map { n in
                    let r = Self.rawRoom(n.event).map { Self.roomText($0).code }
                    return "\(n.title) \(time.hm(n.start))" + (r.map { "・\($0)" } ?? "")
                }
            out.append(Item(
                candidate: LiveCandidate(id: "class:\(c.id)@\(from)", kind: .classNext, showFrom: from, showUntil: until, start: c.start),
                content: .init(title: privacy ? "授業" : c.title, headline: privacy ? nil : room?.full, detail: range(c.start, c.end),
                               countdownTo: date(c.start), status: quiz && !privacy ? "小テストあり" : nil, endsAt: date(keep ? c.end : c.start),
                               tint: model.eventColor(c.event), symbol: "graduationcap.fill", url: "mytime://event/\(c.id)", canComplete: false,
                               compactLeading: privacy ? nil : room?.code, phase: t.phase,
                               subNow: sub(c).now, subNext: sub(c).next, routeURL: route(c), after: after),
                staleAt: t.stale, changeAt: subChange(c)))
        }
        // 最中も出す授業が進行中ならそれを、無ければ次に始まる授業（始まって1分で外れる）
        let first = LivePlanner.nextClass(occ.filter(keepDuring), isClass: isClass, now: now, endAfterStartMinutes: 1_440)
            ?? LivePlanner.nextClass(occ, isClass: isClass, now: now, endAfterStartMinutes: 1)
        if let first { addClass(first) }
        // 2コマ目以降も予約しておく（アプリを開かなくても、時刻になれば出る）
        for c in classes where c.id != first?.id && c.start > now && c.start < now + DAY {
            guard !model.isOtherPerson(c.event.calendarId) || model.calendar(c.event.calendarId)?.kind == .class else { continue }
            addClass(c)
        }

        // バイト：勤務先の開始前の分数から、終わるまで。Compact は勤務先の略称（住所は出さない）
        for o in occ where !o.event.allDay && o.end > now {
            let emp = model.employer(o.event.employerId)
            guard emp != nil || o.event.specType == .shift || model.calendar(o.event.calendarId)?.kind == .job else { continue }
            let p = emp?.pay ?? PayProfile()
            let from = o.start - EpochMs(p.noticeMinutes) * MINUTE
            let name = emp?.name ?? o.title
            let keep = keepDuring(o)
            guard keep || o.start + MINUTE > now else { continue }
            let t = timed(start: o.start, end: keep ? o.end : o.start + MINUTE)
            out.append(Item(
                candidate: LiveCandidate(id: "shift:\(o.id)@\(from)", kind: .shift, showFrom: from, showUntil: keep ? o.end : o.start + MINUTE, start: o.start),
                content: .init(title: privacy ? "勤務" : (name.contains("勤務") ? name : "\(name)勤務"),
                               headline: "\(time.hm(o.start)) 出勤", detail: range(o.start, o.end),
                               countdownTo: date(o.start), endsAt: date(keep ? o.end : o.start),
                               tint: emp.map { $0.pay.color } ?? model.eventColor(o.event), symbol: p.symbol, url: "mytime://event/\(o.id)", canComplete: false,
                               compactLeading: privacy ? nil : Self.short(name, 4), phase: t.phase,
                               subNow: sub(o).now, subNext: sub(o).next, routeURL: route(o)),
                staleAt: t.stale, changeAt: subChange(o)))
        }

        // ふつうの予定（授業・バイト以外の自分の予定）：開始の何分前から終わるまで。
        // 「次の予定まで あと何分」→ 始まったら「終わるまで あと何分」。ほかの人の予定・終日・中止は出さない
        let ownTimed = occ.filter { !$0.event.allDay && !model.isOtherPerson($0.event.calendarId) }.sorted { $0.start < $1.start }
        for o in ownTimed where o.end > now && o.start < time.addDays(now, 1) {
            guard !isClass(o.event), o.event.specType != .shift, o.event.employerId == nil,
                  model.calendar(o.event.calendarId)?.kind != .job else { continue }
            let from = o.start - EpochMs(prefs.eventLeadMinutes) * MINUTE
            let t = timed(start: o.start, end: o.end)
            let place = privacy ? nil : o.event.placeName.flatMap { $0.isEmpty ? nil : $0 }
            // オンラインの会議：島とロック画面のボタンは「参加」（経路より先）
            let meeting = privacy ? nil : o.event.extra?["meetingUrl"]?.stringValue.flatMap { $0.hasPrefix("https://") ? "mytime://meeting/\(o.id)" : nil }
            // 同じ日のこの後の予定（終わったあとに何があるか分かるように）
            let after: String? = privacy ? nil : ownTimed.first { $0.id != o.id && $0.start >= o.end && time.isSameDay($0.start, o.start) }
                .map { "\($0.title) \(time.hm($0.start))" }
            // 種類ごとの記号（試験・面談など）。無ければカレンダー
            let symbol = o.event.specType.flatMap { SPEC_BY_ID[$0]?.symbol } ?? "calendar"
            // 始まる5分前からは「まもなく」（アプリを開いているとき・照合したときに付く）
            let soon = now < o.start && o.start - now <= 5 * MINUTE
            out.append(Item(
                candidate: LiveCandidate(id: "event:\(o.id)@\(from)", kind: .event, showFrom: from, showUntil: o.end, start: o.start),
                content: .init(title: privacy ? "予定" : o.title, headline: place ?? (meeting != nil ? "オンライン" : nil), detail: range(o.start, o.end),
                               countdownTo: date(o.start), status: soon ? "まもなく" : nil, endsAt: date(o.end),
                               tint: model.eventColor(o.event), symbol: symbol, url: "mytime://event/\(o.id)", canComplete: false,
                               compactLeading: privacy ? nil : Self.short(o.title, 4), phase: t.phase,
                               subNow: sub(o).now, subNext: sub(o).next, routeURL: meeting ?? route(o), after: after),
                staleAt: t.stale, changeAt: subChange(o)))
        }

        // 移動：出発の何分前から出発まで（移動時間が入っている予定だけ。根拠のない出発時刻は出さない）。
        // 移動の段取りがあれば、家を出る前から着くまで出し、今の区間と次の乗り場（バス停・駅）を時刻に合わせて出す
        for o in occ where !o.event.allDay {
            guard let departure = Departure.leave(for: o) else { continue }
            let leave = departure.at, legs = Departure.legs(for: o, leave: departure)
            let until = legs.isEmpty ? leave + 5 * MINUTE : o.start + EpochMs(legs.last?.arriveMin ?? 0) * MINUTE
            guard until > now else { continue }
            let from = leave - EpochMs(prefs.transitLeadMinutes) * MINUTE
            let at = { (m: Int) in o.start + EpochMs(m) * MINUTE }
            var title = privacy ? "出発" : "\(o.title)へ出発"
            var headline = "\(time.hm(leave))発"
            // 段取りが無いときは出発の合図だけ（終わりは出発と同じ）
            var countdown = leave, ends = legs.isEmpty ? leave : until, phase = "before", stale = leave
            var leading = time.hm(leave)
            if !legs.isEmpty {
                let m = Int((now - o.start) / MINUTE)
                let pos = TravelPlan.position(legs, minute: m)
                let ride = legs.first { $0.mode.isRide && $0.departMin >= (pos.current?.departMin ?? m) }
                if now < leave {
                    // 家を出る前：最初に乗る所と時刻を大きく
                    if let r = ride, !privacy { headline = "\(r.from) \(time.hm(at(r.departMin)))発"; leading = Self.short(r.from, 5) }
                } else if let c = pos.current {
                    title = privacy ? "移動中" : "\(c.mode.label)・\(c.to)へ"
                    countdown = at(c.departMin); ends = at(c.arriveMin); phase = "active"; stale = ends
                    if c.mode.isRide {
                        headline = privacy ? "\(time.hm(ends))着" : "\(c.to)で降りる \(time.hm(ends))"
                        leading = Self.short(c.to, 5)
                    } else if let r = ride, !privacy {
                        // 歩いている間は、次に乗る所と時刻
                        headline = "\(r.from) \(time.hm(at(r.departMin)))発"; leading = Self.short(r.from, 5)
                    } else {
                        headline = "\(time.hm(ends))着"
                    }
                } else if let n = pos.next {
                    // 乗り場で待っている
                    title = privacy ? "移動中" : "\(n.from)で待つ"
                    headline = privacy ? "\(time.hm(at(n.departMin)))発" : "\(n.from) \(time.hm(at(n.departMin)))発"
                    countdown = at(n.departMin); ends = until; stale = countdown
                    leading = Self.short(n.from, 5)
                }
            }
            let legStates: [MyTimeActivityAttributes.LegState]? = legs.isEmpty || privacy ? nil : legs.map {
                .init(symbol: $0.mode.symbol, from: $0.from, to: $0.to, line: $0.line, depart: date(at($0.departMin)), arrive: date(at($0.arriveMin)), ride: $0.mode.isRide)
            }
            out.append(Item(
                candidate: LiveCandidate(id: "transit:\(o.id)@\(from)", kind: .transit, showFrom: from, showUntil: until, start: leave),
                content: .init(title: title, headline: headline, detail: privacy ? nil : (o.event.placeName.map { "\($0)・" } ?? "") + "\(time.hm(o.start))開始",
                               countdownTo: date(countdown), endsAt: date(ends),
                               tint: model.eventColor(o.event), symbol: legs.isEmpty ? "figure.walk" : (TravelPlan.position(legs, minute: Int((now - o.start) / MINUTE)).current?.mode.symbol ?? "figure.walk"),
                               url: "mytime://event/\(o.id)", canComplete: false,
                               compactLeading: leading, phase: phase, routeURL: route(o), legs: legStates,
                               arriveAt: legs.isEmpty ? nil : date(until)),
                staleAt: stale))
        }

        // 朝：実行中の朝
        let m = model.morning
        if let r = m.active, r.finishedAt == nil, !r.needsReview(now: now), let cur = r.current {
            let elapsed = r.elapsed(now: now)
            out.append(Item(
                candidate: LiveCandidate(id: "morning:\(r.id)", kind: .morning, showFrom: r.startedAt, showUntil: now + 4 * HOUR, start: r.startedAt),
                content: .init(title: cur.name, headline: nil, detail: cur.group.isEmpty ? nil : cur.group,
                               elapsedFrom: date(now - elapsed), pausedElapsed: r.isPaused ? Double(elapsed) / 1000 : nil,
                               progressDone: r.doneCount, progressTotal: r.steps.count, next: r.next?.name ?? (model.morningHasBag(on: now) && !model.morningBagReady(on: now) ? "持ち物の確認" : nil), status: r.isPaused ? "一時停止中" : nil,
                               tint: "#FF9F0A", symbol: "sunrise.fill", url: "mytime://morning", canComplete: true,
                               token: "\(r.id):\(r.index):\(r.isPaused ? "paused" : "running")", compactLeading: Self.short(cur.name, 5), compactTrailing: "\(r.index + 1)/\(r.steps.count)", phase: "run",
                               progressSkipped: r.skippedCount),
                staleAt: now + 4 * HOUR))
        }

        // 朝の準備の10分前から：小さな島で「あと何分」を数え下げる（まだ始めていない日だけ。画面は大きく出さない）
        if m.active == nil, Prefs.bool(Prefs.morningCountdown, true) {
            for offset in 0...1 {
                let day = time.addDays(time.startOfDay(now), offset)
                guard let plan = model.scheduledMorningPlan(on: day), plan.start > now else { continue }
                guard !model.morningStarted(on: day) else { continue }
                let from = plan.start - 10 * MINUTE
                out.append(Item(
                    candidate: LiveCandidate(id: "morning-pre:\(day)", kind: .morning, showFrom: from, showUntil: plan.start + MINUTE, start: plan.start),
                    content: .init(title: "朝", headline: "\(time.hm(plan.start))から", detail: plan.leaveLabel(time.hm),
                                   countdownTo: date(plan.start), endsAt: date(plan.start),
                                   tint: "#FF9F0A", symbol: "sunrise.fill", url: "mytime://morning", canComplete: false,
                                   compactLeading: "朝まで", phase: "before"),
                    staleAt: plan.start))
                break
            }
        }

        // My Clock：始める時刻の5分前から、ダイナミックアイランドで数え下げ（朝は上の10分前の分で出す）
        // ロックを付けた予定は、予定の表示が自分で数え下げる
        for t in model.myClockTargets(now: now) where (t.kind == .night || t.kind == .task) && t.at > now {
            let url: String
            switch t.kind {
            case .night: url = "mytime://night"
            default: url = t.id.split(separator: ":", maxSplits: 1).last?.split(separator: "@").first.map { "mytime://task/\($0)" } ?? "mytime://today"
            }
            out.append(Item(
                candidate: LiveCandidate(id: "clock:\(t.id)", kind: .checkpoint, showFrom: t.at - 5 * MINUTE, showUntil: t.at + MINUTE, start: t.at, priority: 74),
                content: .init(title: privacy && t.kind == .task ? "My Clock" : t.title, headline: "\(time.hm(t.at))", detail: privacy ? nil : t.subtitle,
                               countdownTo: date(t.at), endsAt: date(t.at),
                               tint: t.kind == .night ? "#5E5CE6" : "#FF375F",
                               symbol: t.symbol, url: url, canComplete: false,
                               compactLeading: privacy ? nil : Self.short(t.title, 4), phase: "before", kindName: "My Clock"),
                staleAt: t.at))
        }

        // 持ち物：確認がまだのとき、知らせの5分前から出発まで（残りの品を並べる）
        // 朝の準備の最中・始める前は、持ち物は「朝」の中で確認するので別の候補にしない
        if Prefs.bool(Prefs.bringAlarm, true), !(m.active.map { !$0.needsReview(now: now) } ?? false),
           let plan = model.scheduledMorningPlan(on: now), plan.departs, plan.leaveAt > now,
           model.morningStarted(on: now) || plan.start <= now {
            let ctx = model.belongingsContext(for: plan.leaveAt)
            let left = model.belongingsItems(for: ctx).filter { !$0.done }.map(\.name)
            if !left.isEmpty {
                let from = plan.leaveAt - EpochMs(Prefs.int(Prefs.bringAlarmLead, 10) + 5) * MINUTE
                out.append(Item(
                    candidate: LiveCandidate(id: "bring:\(ctx.id)@\(from)", kind: .checkpoint, showFrom: from, showUntil: plan.leaveAt, start: plan.leaveAt, priority: 74),
                    content: .init(title: "朝の持ち物", headline: "あと\(left.count)個", detail: plan.leaveLabel(time.hm),
                                   countdownTo: date(plan.leaveAt), endsAt: date(plan.leaveAt),
                                   tint: "#A2845E", symbol: "bag.fill", url: "mytime://belongings", canComplete: false,
                                   compactLeading: "\(left.count)個", phase: "before", kindName: "持ち物", layout: "bring", items: Array(left.prefix(6))),
                    staleAt: plan.leaveAt))
            }
        }

        // 夜：実行中の夜の準備（朝と同じ工程の形）
        let night = model.night
        if let r = night.active, r.finishedAt == nil, !r.needsReview(now: now), let cur = r.current {
            let elapsed = r.elapsed(now: now)
            out.append(Item(
                candidate: LiveCandidate(id: "night:\(r.id)", kind: .task, showFrom: r.startedAt, showUntil: now + 4 * HOUR, start: r.startedAt, priority: 88),
                content: .init(title: cur.name, headline: nil, detail: nil,
                               elapsedFrom: date(now - elapsed), pausedElapsed: r.isPaused ? Double(elapsed) / 1000 : nil,
                               progressDone: r.doneCount, progressTotal: r.steps.count, next: r.next?.name, status: r.isPaused ? "一時停止中" : nil,
                               tint: "#5E5CE6", symbol: "moon.stars.fill", url: "mytime://night", canComplete: true,
                               token: "\(r.id):\(r.index):\(r.isPaused ? "paused" : "running")", compactLeading: Self.short(cur.name, 5), compactTrailing: "\(r.index + 1)/\(r.steps.count)", phase: "run",
                               progressSkipped: r.skippedCount, kindName: "夜の準備", layout: "night"),
                staleAt: now + 4 * HOUR))
        }

        // 清掃：実行中の清掃（いま清掃する箇所を大きく）
        let book = model.cleaning
        if let s = book.active {
            let st = s.statuses(in: book.areas)
            let c = CleaningSession.completion(st.map(\.status))
            let nextItem = st.first { $0.status == .no }
            let nextArea = nextItem.flatMap { n in book.areas.first { $0.items.contains { $0.id == n.item.id } } }
            out.append(Item(
                candidate: LiveCandidate(id: "cleaning:\(s.id)", kind: .cleaning, showFrom: s.startedAt, showUntil: now + 4 * HOUR, start: s.startedAt),
                content: .init(title: "清掃", headline: nextItem.map { "\(nextArea?.name ?? "")・\($0.item.name)" } ?? "すべて記録しました",
                               detail: "残り \(c.total - c.done)箇所", elapsedFrom: date(s.startedAt),
                               progressDone: c.done, progressTotal: c.total, next: nil,
                               tint: "#30B0C7", symbol: "bubbles.and.sparkles.fill", url: "mytime://cleaning", canComplete: false,
                               compactLeading: nil, compactTrailing: "\(c.done)/\(c.total)", phase: "run"),
                staleAt: now + 4 * HOUR))
        }

        // 集中モード（Device Control）：予定・夜。タスクは下の「実行中のタスク」、朝は朝の表示にまとめる
        let focusing = FocusShared.session
        if let f = focusing, f.id.hasPrefix("event:") || (f.id.hasPrefix("night:") && night.active == nil) {
            let end = f.until.map { Date(timeIntervalSince1970: $0 / 1000) }
            let until: EpochMs? = f.until.map { EpochMs($0) }
            let stale: EpochMs = until.flatMap { $0 > now ? $0 : nil } ?? (now + 4 * HOUR)
            out.append(Item(
                candidate: LiveCandidate(id: "focus:\(f.id)", kind: .task, showFrom: EpochMs(f.startedAt), showUntil: now + 4 * HOUR, start: EpochMs(f.startedAt), priority: 90),
                content: .init(title: privacy ? "集中モード" : f.title, headline: nil, detail: "作業完了まで", elapsedFrom: date(EpochMs(f.startedAt)), status: "集中モード",
                               tint: "#FF375F", symbol: "lock.fill", url: "mytime://focus", canComplete: false,
                               compactLeading: privacy ? nil : Self.short(f.title, 4), phase: "run", kindName: "集中モード",
                               layout: "running", startedAt: date(EpochMs(f.startedAt)), plannedEnd: end),
                staleAt: stale))
        }

        // 実行中のタスク（勉強は種類で分ける）
        // 一時停止したものは30分だけ残す（ロック画面から止めて、そのまま再開できるように）
        for t in model.tasks where t.status == .running || t.status == .paused {
            let pausedAt: EpochMs = t.intervals.compactMap(\.end).max() ?? 0
            if t.status == .paused, pausedAt <= now - 30 * MINUTE { continue }
            // 夜の準備は上の「夜」にまとめる
            if t.isAutoNight, night.active != nil { continue }
            let paused = t.status == .paused
            // 同じ準備を「朝」と「タスク」の2枚として出さない。長時間の未確認も自動完了せず画面で確認する。
            if t.specType == .morning, m.active?.taskID == t.id { continue }
            let study = t.specType?.isExamLike == true || t.specType == .assignment || t.specType == .report || t.extra?["studyFor"] != nil
            let worked = workedMs(t, at: now)
            let kind: LiveKind = study ? .study : .task
            let until: EpochMs = paused ? pausedAt + 30 * MINUTE : max(now + HOUR, (t.plannedEnd ?? now) + HOUR)
            // 予定の終わりが先にあるときは、残りを数える（実行中の画面と同じ決まり）
            let begun = t.actualStart ?? now - worked
            var ends: EpochMs?
            let style = t.runStyle, quiet = style.clock == .quiet && t.plannedEnd != nil
            let plannedEnd = expectedEnd(t)
            if !paused, let e = plannedEnd, e > now, begun < e, (t.plannedStart ?? 0) <= now { ends = e }
            // 予定の終わりを過ぎても続けているときは「延長」と分かるように
            let over = (plannedEnd.map { $0 < now } ?? false)
            let locked = focusing?.id.hasPrefix("task:\(t.id)@") == true
            let status: String = paused ? "一時停止中" : over ? "予定より延長" : locked ? "集中モード" : style.doing
            let tint: String = locked ? "#FF375F" : study ? "#5E5CE6" : "#34C759"
            let symbol: String = locked ? "lock.fill" : t.specType.map { model.specSymbol($0) } ?? (study ? "book.fill" : "checklist")
            let title: String = privacy ? (study ? "勉強" : "タスク") : t.title
            out.append(Item(
                candidate: LiveCandidate(id: "task:\(t.id)", kind: kind, showFrom: now - MINUTE, showUntil: until, start: t.plannedStart ?? now, priority: locked ? 90 : nil),
                content: .init(title: title, headline: nil, detail: quiet ? nil : plannedEnd.map { "\(time.hm($0))までの予定" },
                               elapsedFrom: date(now - worked), pausedElapsed: paused ? Double(worked) / 1000 : nil, status: status,
                               tint: tint, symbol: symbol, url: locked ? "mytime://focus" : "mytime://running/\(t.id)", canComplete: false,
                               token: privacy ? nil : t.id, compactLeading: privacy ? nil : Self.short(t.title, 4), phase: "run", overrun: over, kindName: locked ? "集中モード" : style.doing,
                               layout: "running", startedAt: date(max(begun, t.plannedStart ?? begun)), plannedEnd: ends.map(date), canPause: !locked && !quiet, quiet: quiet && ends != nil),
                staleAt: ends ?? until))
        }

        // チェックポイント：何分前から、その時刻まで。時刻を過ぎたら終える
        for c in (0..<2).flatMap({ model.checkpoints(on: time.addDays(time.startOfDay(now), $0)) }) where c.at > now {
            let from = c.at - EpochMs(prefs.checkpointLeadMinutes) * MINUTE
            // 迫っているほど優先（10分以内は授業・バイトと同じくらい）
            let urgent = c.at - now <= 10 * MINUTE
            out.append(Item(
                candidate: LiveCandidate(id: "cp:\(c.id)@\(c.at)", kind: .checkpoint, showFrom: from, showUntil: c.at + MINUTE, start: c.at, priority: urgent ? 74 : nil),
                content: .init(title: privacy ? "チェックポイント" : (c.title.isEmpty ? "チェックポイント" : c.title), headline: "\(time.hm(c.at))", detail: nil,
                               countdownTo: date(c.at), endsAt: date(c.at),
                               tint: "#FF9F0A", symbol: "flag.checkered", url: "mytime://checkpoint/\(c.id)", canComplete: false,
                               compactLeading: privacy || c.title.isEmpty ? nil : Self.short(c.title, 4), phase: "before"),
                staleAt: c.at))
        }
        return out
    }
}

/// Live Activity のボタン（ロック画面・ダイナミックアイランド）から呼ばれる操作。アプリの中で実行する。
/// value は「操作:朝のID:工程の番号」。いまの工程が違えば（連打・古い表示）何もしない＝冪等。
@MainActor
enum LiveActions {
    static func handle(kind: String, value: String, model: AppModel) async -> Bool {
        let saved = perform(kind: kind, value: value, model: model)
        // ロック画面から完了したときも、その場で制限を解除する
        FocusMode.shared.reconcile(model: model)
        // 裏で起動されたアプリは、操作を返した直後に止まることがある。返す前に、表示と通知を合わせておく
        await LiveActivityCoordinator.shared.reconcile(model: model)
        if kind == "finishTask", saved { await NotificationScheduler.reschedule(model: model) }
        return saved
    }

    private static func perform(kind: String, value: String, model: AppModel) -> Bool {
        switch kind {
        case "morning":
            let parts = value.split(separator: ":").map(String.init)
            guard let op = parts.first else { return false }
            guard let run = model.morning.active else { return true }
            if parts.count >= 3, let index = Int(parts[2]) {
                guard parts[1] == run.id, index == run.index else { return true }
            }
            if parts.count >= 4 {
                guard parts[3] == (run.isPaused ? "paused" : "running") else { return true }
            }
            let ok: Bool
            switch op {
            case "complete", "skip":
                guard let step = run.current else { return true }
                ok = model.advanceMorning(runID: run.id, stepID: step.id, skipped: op == "skip") != nil
            case "back":
                ok = model.controlMorning(runID: run.id, index: run.index, action: .back)
            case "pause":
                ok = model.controlMorning(runID: run.id, index: run.index, action: run.isPaused ? .resume : .pause)
            default: return false
            }
            Diagnostics.record("live", ok: ok, ok ? "ロック画面の操作（朝）を保存" : "ロック画面の操作（朝）を保存できませんでした")
            return ok
        case "night":
            let parts = value.split(separator: ":").map(String.init)
            guard parts.count >= 3, let run = model.night.active else { return true }
            guard parts[1] == run.id, Int(parts[2]) == run.index else { return true }
            if parts.count >= 4 { guard parts[3] == (run.isPaused ? "paused" : "running") else { return true } }
            switch parts[0] {
            case "complete", "skip": model.advanceNight(skipped: parts[0] == "skip")
            case "pause":
                let at = model.now
                model.controlNight { if $0.isPaused { $0.resume(now: at) } else { $0.pause(now: at) } }
            default: return false
            }
            return model.lastSaveSucceeded
        case "pauseTask", "resumeTask":
            let resume = kind == "resumeTask"
            // もう変わっていれば何もしない（連打・古い表示）
            guard let t = model.tasks.first(where: { $0.id == value }), t.status == (resume ? .paused : .running) else { return true }
            return model.perform(resume ? "再開しました" : "一時停止しました") { try model.repo.taskAction(value, resume ? .resume : .pause) }
        case "finishTask":
            guard let t = model.tasks.first(where: { $0.id == value }), !t.isDone else { return true }
            return model.perform("完了しました", undo: { try model.repo.taskAction(value, .undoFinish) }) { try model.repo.taskAction(value, .finish) }
        default:
            return false
        }
    }
}
