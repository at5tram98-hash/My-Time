import DeviceActivity
import FamilyControls
import Foundation
import SwiftUI
import MyTimeCore

/// Device Control：予定の時刻になったら、選んだアプリを「作業完了」まで制限する（ハード集中モード）。
/// 朝（設定）・夜（夜の画面）・タスクと予定（作成画面の切り替え。extra.lockPhone）に使える。
///
/// - 開始：AlarmKit のアラーム（使えないときは通知）と、DeviceActivity の拡張（アプリを閉じていても動く）
/// - 制限：ManagedSettings。Family Controls の権限がある署名でだけ働く
/// - 終わり：「作業完了」だけ。途中でやめる・あとにするボタンは置かない
struct FocusTarget: Identifiable, Equatable {
    enum Kind: Equatable { case morning(EpochMs), night(EpochMs), task(String), event(String) }
    var id: String
    var kind: Kind
    var title: String
    var symbol: String
    var tint: Color
    /// 開始と、予定の終わり（目安。過ぎても作業完了まで続く）
    var since: EpochMs
    var until: EpochMs
    /// 遅れて開いたときも始めるか。予定と朝は、もう終わっていたら始めない。タスクと夜は2時間までは待つ
    func canStart(at now: EpochMs) -> Bool {
        switch kind {
        case .event, .morning: return now < until
        case .task, .night: return now < max(until, since + 2 * HOUR)
        }
    }
}

/// 終えた集中モードの記録
struct FocusRecord: Codable, Equatable, Identifiable {
    var id: String
    var title: String
    var startedAt: Double
    var endedAt: Double
    var minutes: Int { max(0, Int((endedAt - startedAt) / 60_000)) }
}

@MainActor
@Observable
final class FocusMode {
    static let shared = FocusMode()
    /// 朝も Device Control にするか
    static let morningKey = "lock.morning"
    static func isOn(_ extra: JSONValue?) -> Bool { extra?["lockPhone"]?.boolValue == true }

    /// いま続いている集中モード
    private(set) var session: FocusSession?
    /// 集中モードの画面を小さくしているか（制限は続く）
    var minimized = false
    @ObservationIgnored private var startFailed: (id: String, at: EpochMs)?
    private(set) var records: [FocusRecord] = FocusShared.read("focus.records", [FocusRecord].self) ?? []
    private(set) var selection = FocusShared.selection
    private(set) var approved = false
    /// 許可を求めて断られた・使えなかった理由
    private(set) var accessError: String?
    @ObservationIgnored private var busy = false

    private init() { refreshAccess() }

    // MARK: 許可と、制限するアプリ

    func refreshAccess() {
        guard FocusShared.isEntitled else { approved = false; return }
        let s = AuthorizationCenter.shared.authorizationStatus
        approved = s != .notDetermined && s != .denied
    }

    /// アラームとスクリーンタイムの許可を求める
    func requestAccess() async {
        _ = await TaskAlarms.requestAuthorization()
        guard FocusShared.isEntitled else { return }
        refreshAccess()
        guard !approved else { return }
        do {
            try await AuthorizationCenter.shared.requestAuthorization(for: .individual)
            accessError = nil
        } catch {
            accessError = "許可されませんでした。設定アプリの「スクリーンタイム」を確かめてください。"
            Diagnostics.failure("focus", error, context: "スクリーンタイムの許可")
        }
        refreshAccess()
    }

    /// 朝・夜の対象をオンにした時：もう過ぎた今日の分では、いきなり始めない（次の回から）
    func activateFromNow(model: AppModel) { UserDefaults.standard.set(Double(model.now), forKey: "focus.activatedAt") }

    var selectedCount: Int { selection.applicationTokens.count + selection.categoryTokens.count + selection.webDomainTokens.count }
    /// 時刻になったら実際にアプリを制限できる状態か
    var canShield: Bool { approved && selectedCount > 0 }

    /// 集中モードの間は、制限を弱めない（足すことだけできる）
    func save(selection new: FamilyActivitySelection) {
        var s = new
        if session != nil {
            s.applicationTokens.formUnion(selection.applicationTokens)
            s.categoryTokens.formUnion(selection.categoryTokens)
            s.webDomainTokens.formUnion(selection.webDomainTokens)
        }
        selection = s
        FocusShared.selection = s
        if session != nil && approved { FocusShield.apply(s) }
    }

    /// 1行で見せる今の状態
    var statusText: String {
        if !FocusShared.isEntitled { return "アラームと画面だけ" }
        if !approved { return "許可が必要" }
        return selectedCount == 0 ? "アプリが未選択" : "\(selectedCount)件を制限"
    }

    // MARK: 対象

    /// from〜to に始まる対象（まだ終えていないもの）
    func targets(model: AppModel, from: EpochMs, to: EpochMs) -> [FocusTarget] {
        let t = model.time
        let done = FocusShared.done
        var out: [FocusTarget] = []
        let first = t.startOfDay(from)
        let days = (0...max(0, Int((to - first) / DAY) + 1)).map { t.addDays(first, $0) }.filter { $0 < to }
        if Prefs.bool(Self.morningKey, true) {
            for day in days {
                // もう自分で始めた・済んだ日は出さない（始めた人をあとから止めない）
                guard let plan = model.scheduledMorningPlan(on: day), !model.morningStarted(on: day) else { continue }
                out.append(FocusTarget(id: "morning:\(day)", kind: .morning(day), title: "朝", symbol: "sunrise.fill", tint: .orange, since: plan.start, until: plan.leaveAt))
            }
        }
        let n = model.night
        if n.lockPhone, let m = n.startMinute {
            for day in days where !model.skippedNights.contains(day) && n.weekdays.contains(t.weekday(day)) {
                guard !n.history.contains(where: { $0.cancelledAt == nil && n.nightDay(of: $0.startedAt, time: t) == day }) else { continue }
                let at = day + EpochMs(m) * MINUTE
                out.append(FocusTarget(id: "night:\(day)", kind: .night(day), title: "夜の準備", symbol: "moon.stars.fill", tint: .indigo,
                                       since: at, until: at + EpochMs(max(30, n.estimateMinutes())) * MINUTE))
            }
        }
        for task in model.tasks where Self.isOn(task.extra) && task.kind == .do && !task.isDone && !task.isCancelled {
            guard let s = task.plannedStart else { continue }
            out.append(FocusTarget(id: "task:\(task.id)@\(s)", kind: .task(task.id), title: task.title, symbol: "checklist", tint: .blue, since: s, until: task.plannedEnd ?? s + HOUR))
        }
        for o in model.visibleEvents(from: from, to: to) where Self.isOn(o.event.extra) && !o.event.allDay {
            out.append(FocusTarget(id: "event:\(o.id)#\(o.start)", kind: .event(o.id), title: o.title, symbol: "calendar", tint: Color(hex: model.eventColor(o.event)), since: o.start, until: o.end))
        }
        return out.filter { $0.since >= from && $0.since < to && done[$0.id] == nil }.sorted { ($0.since, $0.id) < ($1.since, $1.id) }
    }

    /// 続いている集中モードの見せ方（予定・タスクが動いても消えても、始めたときの名前と時刻のまま）
    func currentTarget(model: AppModel) -> FocusTarget? {
        guard let s = session else { return nil }
        let start = EpochMs(s.scheduledAt ?? s.startedAt), k = kind(of: s.id)
        let look: (String, Color)
        switch k {
        case .morning: look = ("sunrise.fill", .orange)
        case .night: look = ("moon.stars.fill", .indigo)
        case .task: look = ("checklist", .blue)
        case .event(let id):
            let e = model.events.first { $0.id == (parseOccurrenceId(id)?.masterId ?? id) }
            look = ("calendar", e.map { Color(hex: model.eventColor($0)) } ?? .blue)
        }
        return FocusTarget(id: s.id, kind: k, title: s.title, symbol: look.0, tint: look.1, since: start, until: s.until.map { EpochMs($0) } ?? start + HOUR)
    }

    private func kind(of id: String) -> FocusTarget.Kind {
        let ref = id.split(separator: ":", maxSplits: 1).last.map(String.init) ?? ""
        if id.hasPrefix("morning:") { return .morning(EpochMs(ref) ?? 0) }
        if id.hasPrefix("night:") { return .night(EpochMs(ref) ?? 0) }
        if id.hasPrefix("event:") { return .event(ref.split(separator: "#").first.map(String.init) ?? ref) }
        return .task(ref.split(separator: "@").dropLast().joined(separator: "@"))
    }

    // MARK: 照合（起動・データの変更・20秒ごと）

    /// 時刻と、タスクの状態と、制限の状態を合わせる。何度呼んでも同じ結果になる
    func reconcile(model: AppModel) {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        refreshAccess()
        let now = model.now
        // この機能を使い始める前に過ぎた予定では、制限を始めない
        let sinceKey = "focus.activatedAt"
        if UserDefaults.standard.double(forKey: sinceKey) == 0 { UserDefaults.standard.set(Double(now), forKey: sinceKey) }
        let activated = EpochMs(UserDefaults.standard.double(forKey: sinceKey))

        // 続いているもの：ほかの画面やロック画面で完了していたら終える
        if let s = FocusShared.session, let end = finishedElsewhere(s, model: model) { close(s, at: max(end, EpochMs(s.startedAt)), model: model) }
        // 無ければ、時刻になったものを始める（アプリを後から開いたとき・再起動後もここで戻る）
        if FocusShared.session == nil,
           let t = targets(model: model, from: now - 12 * HOUR, to: now + 1).first(where: { $0.since >= activated - 5 * MINUTE && $0.canStart(at: now) }) {
            // 前の集中モードと重なる分は、二重に数えない
            let begin = max(Double(t.since), min(Double(now), records.first?.endedAt ?? 0))
            FocusShared.session = FocusSession(id: t.id, title: t.title, startedAt: begin, until: Double(t.until), scheduledAt: Double(t.since))
        }
        let current = FocusShared.session
        if session != current {
            if session?.id != current?.id {
                minimized = false
                if current != nil { SoundBox.play(.lock) }
            }
            session = current
        }
        if let current {
            if approved { FocusShield.apply(selection) }
            startWork(current, model: model)
        } else if approved {
            FocusShield.clear()
        }
        schedule(model: model, now: now)
    }

    /// 集中モードが始まったら、タスクも実行中にする（開始は予定の時刻）
    private func startWork(_ s: FocusSession, model: AppModel) {
        guard case .task(let id) = kind(of: s.id), let t = model.tasks.first(where: { $0.id == id }), t.status == .notStarted,
              t.specType != .morning, t.specType != .cleaning else { return }
        // 保存に失敗したら1分おく（読み直しのたびに試し続けて、画面を固めない）
        if let f = startFailed, f.id == s.id, model.now - f.at < MINUTE { return }
        startFailed = (s.id, model.now)
        let ok = model.perform { try model.repo.taskAction(id, .start, at: EpochMs(s.startedAt)) }
        if ok { startFailed = nil }
    }

    private func finishedElsewhere(_ s: FocusSession, model: AppModel) -> EpochMs? {
        switch kind(of: s.id) {
        case .task(let id):
            return model.tasks.first { $0.id == id && $0.isDone }.map { $0.actualEnd ?? model.now }
        case .morning(let day):
            guard model.morning.active == nil else { return nil }
            return model.morning.history.first { $0.cancelledAt == nil && model.time.isSameDay($0.startedAt, day) }?.finishedAt
        case .night(let day):
            let n = model.night
            return n.history.first { $0.cancelledAt == nil && n.nightDay(of: $0.startedAt, time: model.time) == day }?.finishedAt
        case .event: return nil
        }
    }

    // MARK: 作業完了

    /// 「作業完了」：先に完了を保存し、保存できたときだけ制限を解除する
    @discardableResult
    func complete(model: AppModel) -> Bool {
        guard let s = session else { return false }
        busy = true
        var ok = true
        switch kind(of: s.id) {
        case .task(let id):
            if let t = model.tasks.first(where: { $0.id == id }), !t.isDone {
                ok = model.perform {
                    if t.status == .notStarted { try model.repo.taskAction(id, .start, at: EpochMs(s.startedAt)) }
                    try model.repo.taskAction(id, .finish)
                }
            }
        case .morning(let day):
            if let run = model.morning.active { ok = model.completeMorning(runID: run.id) != nil }
            else if let t = model.morningTask(on: day), !t.isDone { ok = model.perform { try model.repo.taskAction(t.id, .finish) } }
        case .night: ok = model.finishNight(since: EpochMs(s.startedAt))
        case .event: break
        }
        if ok { close(s, at: model.now, model: model) }
        busy = false
        reconcile(model: model)
        return ok
    }

    private func close(_ s: FocusSession, at end: EpochMs, model: AppModel) {
        FocusShared.markDone(s.id, at: Double(end))
        // 続いている間に時刻を少し動かした同じ予定を、終えた直後にもう一度始めない
        if case .event(let id) = kind(of: s.id) {
            for t in targets(model: model, from: model.now - 12 * HOUR, to: model.now + 1) where t.kind == .event(id) { FocusShared.markDone(t.id, at: Double(end)) }
        }
        records.insert(FocusRecord(id: s.id, title: s.title, startedAt: s.startedAt, endedAt: Double(end)), at: 0)
        records = Array(records.prefix(200))
        FocusShared.write("focus.records", records)
        FocusShared.session = nil
        session = nil
        minimized = false
        if approved { FocusShield.clear() }
        SoundBox.play(.unlock)
        Diagnostics.record("focus", ok: true, "作業完了で制限を解除")
        model.scheduleNotifications()
        LiveActivityCoordinator.shared.refresh(model: model)
    }

    // MARK: 予定の時刻の監視（DeviceActivity。同時に20件までなので、近いものから）

    private func schedule(model: AppModel, now: EpochMs) {
        // 保存先を開けず空のデータで動いているときは、前に登録した監視を消さない
        guard model.storeFailure == nil else { return }
        let next = targets(model: model, from: now, to: now + 7 * DAY)
        let plans = (next.map { FocusPlan(id: $0.id, title: $0.title, start: Double($0.since), until: Double($0.until)) }).prefix(16)
        if FocusShared.plans != Array(plans) { FocusShared.plans = Array(plans) }
        guard FocusShared.isEntitled else { return }
        let center = DeviceActivityCenter()
        let wanted: [String: Double] = canShield ? Dictionary(plans.map { ($0.id, $0.start) }, uniquingKeysWith: { a, _ in a }) : [:]
        let key = "focus.monitored"
        var known = UserDefaults.standard.dictionary(forKey: key) as? [String: Double] ?? [:]
        let alive = Set(center.activities.compactMap(\.focusID))
        let stale = alive.filter { known[$0] != wanted[$0] }
        if !stale.isEmpty { center.stopMonitoring(stale.map { .focus($0) }) }
        known = known.filter { alive.contains($0.key) && !stale.contains($0.key) }
        let units: Set<Calendar.Component> = [.year, .month, .day, .hour, .minute, .second]
        for (id, start) in wanted where known[id] == nil {
            let from = model.time.date(EpochMs(start))
            // 監視の区間は15分以上と決まっている。終わりは使わない（作業完了まで続けるため）
            let to = from.addingTimeInterval(3600)
            let calendar = Calendar(identifier: .gregorian)
            do {
                try center.startMonitoring(.focus(id), during: DeviceActivitySchedule(intervalStart: calendar.dateComponents(units, from: from),
                                                                                    intervalEnd: calendar.dateComponents(units, from: to), repeats: false))
                known[id] = start
            } catch { Diagnostics.failure("focus", error, context: "開始の監視（アプリを開いたときに始めます）") }
        }
        UserDefaults.standard.set(known, forKey: key)
    }
}

extension AppModel {
    /// 夜の準備をまとめて終える（済んでいない工程は「飛ばした」として残す）。保存は1回だけ。
    /// 始めていない夜も、since（集中モードの開始）から済ませたものとして記録する。
    /// 閉じ忘れて何時間も経った分は、最後に進めた時刻で終えたことにする
    @MainActor
    @discardableResult
    func finishNight(since: EpochMs? = nil) -> Bool {
        var r = night
        var run: MorningRun
        if let a = r.active {
            run = a
            let end = a.needsReview(now: now) ? a.stepStartedAt : now
            while run.finishedAt == nil, run.current != nil { run.complete(now: end, skipped: true) }
            if run.finishedAt == nil { run.finishedAt = end }
            r.active = nil
        } else {
            let start = since ?? now
            guard !r.finishedTonight(now: start, time: time) else { return true }
            run = MorningRun(startedAt: start, steps: [])
            run.finishedAt = max(start, now)
        }
        r.history.insert(run, at: 0)
        // 閉じ忘れていたのが前の夜なら、いま終えた今夜の分も記録する
        var tonight: MorningRun?
        if let since, !r.finishedTonight(now: since, time: time) {
            var x = MorningRun(startedAt: since, steps: [])
            x.finishedAt = max(since, now)
            r.history.insert(x, at: 0)
            tonight = x
        }
        r.history = Array(r.history.prefix(MorningRoutine.historyLimit))
        guard saveNight(r) else { return false }
        nightTaskAction(.finish, startedAt: run.startedAt, at: run.finishedAt)
        if let tonight { nightTaskAction(.finish, startedAt: tonight.startedAt, at: tonight.finishedAt) }
        return true
    }
}
