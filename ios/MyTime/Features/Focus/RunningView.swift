import SwiftUI
import MyTimeCore

// MARK: - 実行中の画面
//
// タスク・予定を実行している間の専用の画面。いま（残り・今やること）を大きく、次・メモ・持ち物はその下に置く。
// 小さくすると画面の上の1行（RunningBar）になる。集中モード（Device Control）の間も同じ画面を使い、ロックの状態を足す。

/// 実行中の画面に出す相手
enum RunTarget: Hashable {
    case task(String), event(String)
    var id: String {
        switch self { case .task(let id), .event(let id): return id }
    }
}

extension Router {
    /// タスクの実行中の画面を開く（開いているシートは閉じる。集中モードの間は、その画面へ戻る）
    func openRunning(taskId: String) { openRunning(.task(taskId)) }
    /// 予定の実行中の画面を開く
    func openRunning(occurrenceId: String) { openRunning(.event(occurrenceId)) }

    private func openRunning(_ target: RunTarget) {
        closeAll()
        showControlCenter = false
        if FocusMode.shared.runTarget == target { FocusMode.shared.minimized = false; return }
        running = target
        runningMinimized = false
    }

    /// 自動開始は上の1行だけ。手動で開いている画面を奪わない
    func offerRunning(taskId: String) {
        guard running == nil || runningMinimized else { return }
        running = .task(taskId)
        runningMinimized = true
    }
}

extension FocusMode {
    /// 集中モードの相手がタスク・予定のとき（朝・夜は工程の画面がある）
    var runTarget: RunTarget? {
        guard let s = session else { return nil }
        let ref = s.id.split(separator: ":", maxSplits: 1).last.map(String.init) ?? ""
        if s.id.hasPrefix("task:") { return .task(ref.split(separator: "@").dropLast().joined(separator: "@")) }
        if s.id.hasPrefix("event:") { return .event(ref.split(separator: "#").first.map(String.init) ?? ref) }
        return nil
    }
}

/// 実行中の画面に要る内容（タスクと予定で同じ形にそろえる）
struct RunItem {
    struct Step: Identifiable {
        enum Source { case schedule, subtask }
        var id: String
        var title: String
        var done: Bool
        var from: EpochMs?
        var to: EpochMs?
        var source: Source
        /// 移動の経路（あるときだけ）
        var route: SubRoute?
    }
    var target: RunTarget
    var title: String
    var symbol: String
    var tint: Color
    var start: EpochMs?
    var end: EpochMs?
    var place: String?
    var notes: String
    var bring: [String]
    var steps: [Step]
    var task: MTTask?
    var occurrence: EventOccurrence?
    /// この後の予定・タスク
    var following: (title: String, at: EpochMs)?

    /// 種類の決まり（時計・言葉）
    var style: RunStyle

    var isPaused: Bool { task?.status == .paused }

    /// 終わりの時刻に向けて数えるか（終わりを過ぎてから始めた・予定より前に始めたタスクは、経過だけを出す）
    func countsDown(at now: EpochMs) -> Bool {
        guard let start, let end, now >= start, !isPaused else { return false }
        return task.map { ($0.actualStart ?? start) < end } ?? true
    }

    /// 始めてからの長さ（タスクは、止めていた間を除く）
    func elapsed(at now: EpochMs) -> EpochMs {
        if let task { return workedMs(task, at: now) }
        return max(0, now - (start ?? now))
    }

    /// いまと次にやること。詳細スケジュールは時刻で、サブタスクは済んでいない順で決める
    func focus(at now: EpochMs) -> (now: Step?, next: Step?) {
        let plan = steps.filter { $0.source == .schedule && !$0.done }
        let subs = steps.filter { $0.source == .subtask && !$0.done }
        let current = plan.first { ($0.from ?? .max) <= now && now < ($0.to ?? .min) }
        let later = plan.first { ($0.from ?? .min) > now }
        if current != nil || later != nil {
            return (current ?? subs.first, later ?? (current == nil ? subs.dropFirst().first : subs.first))
        }
        return (subs.first, subs.dropFirst().first)
    }
}

/// 内容の覚え。データが変わったときと1分ごとにだけ作り直す（予定の展開は重いので、1秒ごとの描き直しでは行わない）
@MainActor
final class RunItemMemo {
    private var revision = -1
    private var minute: EpochMs = -1
    private var target: RunTarget?
    private var item: RunItem?

    func item(_ target: RunTarget, model: AppModel) -> RunItem? {
        // 元の配列も読み、変わったら描き直されるようにする
        _ = (model.tasks.count, model.events.count, model.subtasks.count)
        let m = model.now / MINUTE
        if revision != model.dataRevision || minute != m || self.target != target {
            item = model.runItem(target)
            revision = model.dataRevision; minute = m; self.target = target
        }
        return item
    }
}

extension AppModel {
    /// 実行中の画面の内容。相手が無い・済んだ・取り消したときは nil
    func runItem(_ target: RunTarget) -> RunItem? {
        let now = self.now
        let later = nextUp(after: now, except: target)
        switch target {
        case .task(let id):
            guard let t = tasks.first(where: { $0.id == id }), !t.isCancelled, !t.isArchived, t.status == .running || t.status == .paused else { return nil }
            var steps: [RunItem.Step] = []
            if let s = t.plannedStart { steps = Self.runSteps(SubSchedule.items(t.extra), base: s) }
            var tint = Color.accentColor
            if let hex = t.extra?["color"]?.stringValue { tint = Color(hex: hex) } else if let s = t.specType { tint = specTint(s) }
            steps += subtasks(of: t.id).map { RunItem.Step(id: $0.id, title: $0.title, done: $0.done, source: .subtask) }
            return RunItem(target: target, title: t.title, symbol: t.specType.map { specSymbol($0) } ?? IconMap.symbol(t.icon),
                           tint: tint,
                           // 遅れて始めた分だけ、終わりも後ろへ（カレンダーと同じ）
                           start: t.plannedStart, end: expectedEnd(t), place: t.extra?["place"]?["name"]?.stringValue, notes: t.notes,
                           bring: belongingsSelection(source: "task:\(t.id)").map(\.name), steps: steps, task: t, following: later, style: t.runStyle)
        case .event(let id):
            guard let o = visibleEvents(from: now - DAY, to: now + DAY).first(where: { $0.id == id })?.shown(now: now), !o.event.allDay else { return nil }
            let place = o.event.specType == .class ? o.event.classInfo?["room"]?.stringValue : o.event.placeName
            return RunItem(target: target, title: o.title, symbol: o.event.specType.map { specSymbol($0) } ?? "calendar",
                           tint: occurrenceColor(o), start: o.start, end: o.end, place: place.flatMap { $0.isEmpty ? nil : $0 }, notes: o.event.notes,
                           bring: eventBelongings(o.event, key: BelongingsList.key(o)).map(\.name),
                           steps: Self.runSteps(SubSchedule.items(of: o.event, originalStart: o.originalStart), base: o.start),
                           occurrence: o, following: later, style: o.event.runStyle)
        }
    }

    private static func runSteps(_ items: [SubItem], base: EpochMs) -> [RunItem.Step] {
        items.sorted { ($0.startMin, $0.endMin) < ($1.startMin, $1.endMin) }.map {
            RunItem.Step(id: $0.id, title: $0.title, done: $0.done, from: base + EpochMs($0.startMin) * MINUTE, to: base + EpochMs($0.endMin) * MINUTE, source: .schedule, route: $0.route)
        }
    }

    private func nextUp(after now: EpochMs, except target: RunTarget) -> (title: String, at: EpochMs)? {
        let event = myEvents(from: now, to: time.addDays(time.startOfDay(now), 1))
            .filter { $0.start > now && !$0.event.allDay && !$0.isStruck && $0.id != target.id }.min { $0.start < $1.start }
        let task = tasks.filter { t in
            t.id != target.id && t.kind == .do && t.status == .notStarted && !t.isCancelled && t.plannedStart.map { $0 > now && time.isSameDay($0, now) } == true
        }.min { ($0.plannedStart ?? 0) < ($1.plannedStart ?? 0) }
        if let t = task, let at = t.plannedStart, at < (event?.start ?? .max) { return (title: t.title, at: at) }
        return event.map { (title: $0.title, at: $0.start) }
    }

    // MARK: 操作

    /// やること1つの「済み」を切り替える
    func toggleRunStep(_ step: RunItem.Step, of item: RunItem) {
        guard step.source == .schedule else {
            perform { try repo.toggleSubtask(step.id) }
            return
        }
        func flipped(_ xs: [SubItem]) -> [SubItem] { xs.map { var x = $0; if x.id == step.id { x.done.toggle() }; return x } }
        if let t = item.task.flatMap({ t in tasks.first { $0.id == t.id } }) {
            var c = t
            c.extra = SubSchedule.write(flipped(SubSchedule.items(t.extra)), into: t.extra)
            perform { try repo.saveTask(c, isNew: false) }
        } else if let o = item.occurrence, var e = repo.event(o.masterId) {
            e.extra = SubSchedule.write(flipped(SubSchedule.items(of: e, originalStart: o.originalStart)), to: e, originalStart: o.originalStart)
            perform { try repo.saveEvent(e, isNew: false) }
        }
    }

    /// 終わりを5分のばす（もう過ぎていれば、いまから5分）
    func extendRun(_ item: RunItem) {
        guard let end = item.end else { return }
        let base = now > end ? (now + MINUTE - 1) / MINUTE * MINUTE : end
        moveRunEnd(item, to: base + 5 * MINUTE, message: "5分のばしました")
    }

    /// 予定をいま終える（終わりの時刻をいまにする）
    @discardableResult
    func endRunNow(_ item: RunItem) -> Bool {
        guard let o = item.occurrence else { return false }
        let at = now / MINUTE * MINUTE
        // 始まる前・始まってすぐ・もう終わりを過ぎている予定は、時刻を変えずに画面だけ閉じる
        guard at > o.start, at < o.end else { return true }
        return moveRunEnd(item, to: at, message: "「\(o.title)」を終えました")
    }

    @discardableResult
    private func moveRunEnd(_ item: RunItem, to end: EpochMs, message: String) -> Bool {
        if let t = item.task {
            guard let s = t.plannedStart, let old = t.plannedEnd else { return false }
            // 画面の終わりを動かした分だけ、予定の終わりも動かす
            let new = max(s + 5 * MINUTE, old + end - (item.end ?? old))
            return perform(message, undo: { try self.repo.resizeTask(t.id, start: s, end: old) }) { try repo.resizeTask(t.id, start: s, end: new) }
        }
        guard let o = item.occurrence, let before = repo.event(o.masterId) else { return false }
        return perform(message, undo: { try self.repo.saveEvent(before, isNew: false) }) {
            if before.recurrence != nil, let original = o.originalStart {
                try repo.editOccurrence(masterId: o.masterId, originalStart: original, start: o.start, end: end)
            } else {
                try repo.resizeEvent(o.masterId, start: o.start, end: end)
            }
        }
    }
}

// MARK: - 画面

struct RunningView: View {
    var target: RunTarget
    /// 集中モード（Device Control）の間
    var locked = false
    var onMinimize: () -> Void
    /// 終えたとき・相手が無くなったとき
    var onClose: () -> Void
    /// 詳細を開く（集中モードの間は出さない）
    var onDetail: (() -> Void)?
    @Environment(AppModel.self) private var model
    @State private var memo = RunItemMemo()
    @State private var confirm = false
    @State private var showSteps = false
    @State private var showNotes = false
    @State private var done = 0
    private let focus = FocusMode.shared

    var body: some View {
        let item = memo.item(target, model: model)
        ZStack {
            Color(.systemGroupedBackground).ignoresSafeArea()
            if let item {
                TimelineView(.periodic(from: .now, by: 10)) { context in
                    let moving = item.focus(at: model.time.ms(context.date)).now?.route != nil
                    ScrollView {
                        VStack(spacing: 16) {
                            if moving {
                                RunJourney(item: item)
                            } else {
                                LiveStage(item: item)
                                RunClock(item: item, locked: locked).padding(.top, 8).padding(.bottom, 12)
                            }
                            if locked { lockState }
                            RunSteps(item: item, showAll: $showSteps)
                            if !item.notes.isEmpty { notes(item.notes) }
                            if !item.bring.isEmpty { bring(item.bring) }
                        }
                        .padding(.horizontal, 20).padding(.bottom, 24)
                    }
                    .safeAreaInset(edge: .top, spacing: 0) { header(item) }
                    .safeAreaInset(edge: .bottom, spacing: 0) {
                        if locked || item.isPaused || (!moving && (item.style.clock != .quiet || item.task?.followsClock == false)) {
                            controls(item)
                        }
                    }
                }
            } else if locked {
                // 集中モードの途中で相手が消えた・まだ始めていないときも、ここから必ず終えられる
                FocusCover(onMinimize: onMinimize, onSteps: {})
            }
        }
        .interactiveDismissDisabled()
        .sensoryFeedback(.success, trigger: done)
        .confirmationDialog(locked ? "作業は終わりましたか？" : "いま終えますか？", isPresented: $confirm, titleVisibility: .visible) {
            if locked {
                Button("完了して制限を解除") { if focus.complete(model: model) { done += 1 } }
                Button("まだ続ける", role: .cancel) {}
            } else {
                Button("いま終える") { if let item, model.endRunNow(item) { done += 1; onClose() } }
                Button("キャンセル", role: .cancel) {}
            }
        } message: {
            if !locked { Text("カレンダーの終わりの時刻を、いまの時刻にします。") }
        }
        .alert("できませんでした", isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
            Button("OK", role: .cancel) { model.errorMessage = nil }
        } message: { Text(model.errorMessage ?? "") }
    }

    // MARK: 上

    private func header(_ item: RunItem) -> some View {
        HStack {
            GlassCircleButton(symbol: "chevron.down", label: "画面を小さくする", action: onMinimize)
                .accessibilityIdentifier(locked ? "focusMinimize" : "runningMinimize")
            Spacer()
            Label(locked ? "集中モード" : item.isPaused ? "一時停止中" : item.style.doing, systemImage: locked ? "lock.fill" : item.symbol)
                .font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
            Spacer()
            if let onDetail {
                GlassCircleButton(symbol: "info", label: "詳細を開く", action: onDetail).accessibilityIdentifier("runningDetail")
            } else {
                Color.clear.frame(width: 40, height: 40)
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 8)
        .background(Color(.systemGroupedBackground))
    }

    /// 制限の状態。できていないことを、できているように見せない
    private var lockState: some View {
        Label(focus.canShield ? "作業完了まで\(focus.selectedCount)件のアプリを制限中" : FocusShared.isEntitled ? "アプリの制限は未設定です" : "この端末ではアプリを制限できません",
              systemImage: focus.canShield ? "lock.fill" : "lock.open")
            .font(.footnote).foregroundStyle(.secondary)
    }

    // MARK: 詳しい内容

    private func notes(_ text: String) -> some View {
        Button { withAnimation(Motion.pop) { showNotes.toggle() } } label: {
            VStack(alignment: .leading, spacing: 6) {
                Text("メモ").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                Text(text).font(.body).foregroundStyle(.primary).multilineTextAlignment(.leading).lineLimit(showNotes ? nil : 3)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16).card()
        }
        .buttonStyle(PressableStyle())
    }

    private func bring(_ names: [String]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("持ち物").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
            Text(names.joined(separator: "・")).font(.body)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16).card()
    }

    // MARK: 下の操作

    private func controls(_ item: RunItem) -> some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                if item.end != nil && !item.isPaused {
                    RunButton(title: "5分のばす", symbol: "plus", tint: .primary) { model.extendRun(item) }
                        .accessibilityIdentifier("runningExtend")
                }
                // 集中モードには、途中で止めるボタンを置かない
                if let t = item.task, !locked {
                    if t.status == .paused {
                        RunButton(title: "再開", symbol: "play.fill", tint: .accentColor) { act(t, .resume, undo: .undoResume, "再開しました") }
                            .accessibilityIdentifier("runningResume")
                    } else if item.style.clock != .quiet {
                        RunButton(title: "一時停止", symbol: "pause.fill", tint: .primary) { act(t, .pause, undo: nil, "一時停止しました") }
                            .accessibilityIdentifier("runningPause")
                    }
                }
            }
            RunButton(title: locked ? "作業完了" : item.task == nil ? "終える" : item.style.finish, symbol: "checkmark", tint: .green, filled: true) {
                if locked || item.task == nil { confirm = true } else if let t = item.task, act(t, .finish, undo: .undoFinish, "完了しました") { done += 1; onClose() }
            }
            .accessibilityIdentifier(locked ? "focusComplete" : "runningComplete")
        }
        .padding(.horizontal, 20).padding(.top, 12).padding(.bottom, 12)
        .background(Color(.systemGroupedBackground))
    }

    @discardableResult
    private func act(_ t: MTTask, _ a: TaskAction, undo: TaskAction?, _ message: String) -> Bool {
        model.perform(message, undo: undo.map { u in { try model.repo.taskAction(t.id, u) } }) { try model.repo.taskAction(t.id, a) }
    }
}

/// していることが動く立体。止めている間は、その姿のまま止まる
private struct LiveStage: View {
    var item: RunItem
    @Environment(\.scenePhase) private var phase
    @State private var shown = false
    @State private var arrivals = 0
    @State private var yaw = 0.0

    var body: some View {
        let kind = Diorama.Kind.scene(RunStyle.scene(item.task?.specType ?? item.occurrence?.event.specType, title: item.title, isEvent: item.occurrence != nil))
        let tint = UIColor(item.tint).resolvedColor(with: UITraitCollection(userInterfaceStyle: .light))
        WorldView(map: WorldMap(stations: [.init(id: item.target.id, kind: kind, tint: tint, s: 0.35, scale: 1.45, live: true)]),
                  playing: shown && phase == .active && !item.isPaused, close: true, yaw: yaw, arrivals: arrivals)
            .frame(height: 232)
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .contentShape(Rectangle())
            .modifier(WorldDrag(yaw: $yaw))
            .onAppear { shown = true; Task { try? await Task.sleep(for: .milliseconds(250)); arrivals += 1 } }
            .onDisappear { shown = false }
    }
}

/// 名前・残り（または経過）・時刻と進み。1秒ごとに描き直すのはこの数字と棒だけ
private struct RunClock: View {
    var item: RunItem
    var locked: Bool
    @Environment(AppModel.self) private var model
    /// 押すと、残りと経過を入れ替える
    @State private var showElapsed = false

    var body: some View {
        VStack(spacing: 14) {
            VStack(spacing: 4) {
                Text(item.title).font(.title2.weight(.semibold)).multilineTextAlignment(.center).lineLimit(3)
                if let p = item.place { Text(p).font(.subheadline).foregroundStyle(.secondary).lineLimit(1) }
            }
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                let now = model.time.ms(ctx.date)
                VStack(spacing: 14) {
                    Button { withAnimation(Motion.value) { showElapsed.toggle() } } label: { reading(now) }
                        .buttonStyle(.plain)
                    if let s = item.start, let e = item.end { bar(from: s, to: e, now: now) }
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func reading(_ now: EpochMs) -> some View {
        let r = value(now)
        return VStack(spacing: 2) {
            Text(r.label).font(.subheadline.weight(.medium)).foregroundStyle(r.over ? Color.orange : Color.secondary)
            Text(r.fixed ?? FocusTime.clock(r.ms))
                .font(.system(size: 76, weight: .semibold, design: .rounded)).monospacedDigit()
                .foregroundStyle(r.over ? Color.orange : item.isPaused ? Color.secondary : Color.primary)
                .lineLimit(1).minimumScaleFactor(0.5)
                .accessibilityIdentifier(locked ? "focusElapsed" : "runningTime")
        }
        .contentShape(Rectangle())
    }

    private func value(_ now: EpochMs) -> (label: String, ms: EpochMs, over: Bool, fixed: String?) {
        // 休憩・食事などは数えない。いつまでかだけ
        if item.style.clock == .quiet, !showElapsed, let e = item.end { return ("終わり", 0, false, model.hm(e)) }
        let v = counted(now)
        return (v.label, v.ms, v.over, nil)
    }

    private func counted(_ now: EpochMs) -> (label: String, ms: EpochMs, over: Bool) {
        if item.task == nil, let s = item.start, now < s { return ("開始まで", s - now + 999, false) }
        if item.isPaused { return ("一時停止中・ここまで", item.elapsed(at: now), false) }
        if showElapsed == (item.style.clock == .elapsed), item.countsDown(at: now), let e = item.end {
            return now < e ? ("残り", e - now + 999, false) : ("予定を過ぎて", now - e, true)
        }
        return ("経過", item.elapsed(at: now), false)
    }

    private func bar(from s: EpochMs, to e: EpochMs, now: EpochMs) -> some View {
        VStack(spacing: 6) {
            ProgressView(value: min(1, max(0, Double(now - s) / Double(max(1, e - s))))).tint(item.tint)
            HStack {
                Text(model.hm(s))
                Spacer()
                Text(model.hm(e))
            }
            .font(.footnote).foregroundStyle(.secondary).monospacedDigit()
        }
    }
}

/// いまやることと次。全体は押して開く
private struct RunSteps: View {
    var item: RunItem
    @Binding var showAll: Bool
    @Environment(AppModel.self) private var model

    var body: some View {
        // 時刻で変わるのは分の単位なので、10秒ごとに見直す
        TimelineView(.periodic(from: .now, by: 10)) { ctx in
            let f = item.focus(at: model.time.ms(ctx.date))
            VStack(spacing: 16) {
                if !item.steps.isEmpty && (item.steps.count > 1 || f.now?.route == nil) {
                    VStack(alignment: .leading, spacing: 0) {
                        if showAll {
                            title("詳細スケジュール", trailing: count)
                            ForEach(item.steps) { row($0, current: $0.id == f.now?.id) }
                        } else {
                            if let current = f.now, current.route == nil { title("いま", trailing: count) }
                            if let s = f.now { if s.route == nil { row(s, current: true) } } else if f.next == nil {
                                Text(item.steps.allSatisfy(\.done) ? "すべて済みました" : "このあとの予定はありません").foregroundStyle(.secondary).padding(.vertical, 10)
                            }
                            if let n = f.next {
                                if f.now != nil && f.now?.route == nil { Divider().padding(.vertical, 4) }
                                HStack(spacing: 10) {
                                    Text("次").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                                    Text(n.title).font(.subheadline).lineLimit(1)
                                    Spacer(minLength: 8)
                                    if let at = n.from { Text(model.hm(at)).font(.subheadline).foregroundStyle(.secondary).monospacedDigit() }
                                }
                                .padding(.vertical, 6)
                            }
                        }
                        if item.steps.count > 1 {
                            Button(showAll ? "閉じる" : "すべて見る") { withAnimation(Motion.pop) { showAll.toggle() } }
                                .font(.subheadline).padding(.top, 8)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16).card()
                }
                if let n = item.following {
                    HStack(spacing: 10) {
                        Text("この後").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                        Text(n.title).font(.subheadline).lineLimit(1)
                        Spacer(minLength: 8)
                        Text(model.hm(n.at)).font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                    }
                    .padding(.horizontal, 16).padding(.vertical, 14).card()
                }
            }
        }
    }

    private var count: String {
        let actions = item.steps.filter { $0.route == nil }
        return actions.isEmpty ? "" : "\(actions.filter(\.done).count)/\(actions.count)"
    }

    private func title(_ text: String, trailing: String) -> some View {
        HStack {
            Text(text)
            Spacer()
            Text(trailing).monospacedDigit().contentTransition(.numericText())
        }
        .font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
    }

    @ViewBuilder private func row(_ s: RunItem.Step, current: Bool) -> some View {
        if let route = s.route {
            HStack(spacing: 12) {
                Image(systemName: route.legs.first?.mode.symbol ?? "tram.fill").foregroundStyle(item.tint)
                Text(s.title).lineLimit(2)
                Spacer()
                if let at = s.from { Text(model.hm(at)).monospacedDigit().foregroundStyle(.secondary) }
            }.padding(.vertical, 10)
        } else {
            stepButton(s, current: current)
        }
    }

    private func stepButton(_ s: RunItem.Step, current: Bool) -> some View {
        Button { withAnimation(Motion.pop) { model.toggleRunStep(s, of: item) } } label: {
            HStack(spacing: 12) {
                Image(systemName: s.done ? "checkmark.circle.fill" : "circle").font(.title2)
                    .foregroundStyle(s.done ? Color.green : current ? item.tint : Color.secondary)
                    .contentTransition(.symbolEffect(.replace))
                VStack(alignment: .leading, spacing: 5) {
                    Text(s.title).font(current ? .title3.weight(.semibold) : .body)
                        .foregroundStyle(s.done ? Color.secondary : Color.primary).strikethrough(s.done).multilineTextAlignment(.leading).lineLimit(2)
                }
                Spacer(minLength: 8)
                if let to = s.to, let from = s.from {
                    Text(current ? "\(model.hm(to))まで" : model.hm(from)).font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                }
            }
            .padding(.vertical, 10).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// 実行中の画面のボタン（単色。塗りは1つだけ）
struct RunButton: View {
    var title: String
    var symbol: String
    var tint: Color
    var filled = false
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Label(title, systemImage: symbol).font(.headline).lineLimit(1).minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, minHeight: 52)
                .foregroundStyle(filled ? tint.inkOnFill : tint)
                .background(filled ? tint : Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(PressableStyle())
    }
}

/// 実行中の画面を小さくしているときの1行（押すと戻る）
struct RunningBar: View {
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @State private var memo = RunItemMemo()

    var body: some View {
        if let target = router.running, router.runningMinimized, FocusMode.shared.runTarget != target, let item = memo.item(target, model: model) {
            TopStatusBar(symbol: item.isPaused ? "pause.fill" : item.symbol, title: item.title, tint: item.tint) {
                TimelineView(.periodic(from: .now, by: 1)) { ctx in Text(text(item, model.time.ms(ctx.date))) }
            } action: { withAnimation(.snappy) { router.runningMinimized = false } }
            .accessibilityIdentifier("runningBar")
            .transition(.move(edge: .top).combined(with: .opacity))
        }
    }

    private func text(_ item: RunItem, _ now: EpochMs) -> String {
        if item.style.clock == .quiet, let e = item.end { return model.hm(e) + "まで" }
        guard item.style.clock == .remaining, item.countsDown(at: now), let e = item.end else { return FocusTime.clock(item.elapsed(at: now)) }
        return now < e ? "残り" + FocusTime.clock(e - now + 999) : FocusTime.clock(now - e) + "超過"
    }
}

/// 画面のいちばん上の1行（集中モード・実行中で同じ形）
struct TopStatusBar<Trailing: View>: View {
    var symbol: String
    var title: String
    var tint: Color
    @ViewBuilder var trailing: Trailing
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbol).font(.footnote.weight(.bold))
                Text(title).font(.subheadline.weight(.semibold)).lineLimit(1)
                Spacer(minLength: 8)
                trailing.font(.subheadline.weight(.semibold)).monospacedDigit()
                Image(systemName: "chevron.up").font(.caption.weight(.bold)).opacity(0.7)
            }
            .foregroundStyle(tint.inkOnFill).padding(.horizontal, 16).frame(height: 44)
            .background(tint, in: Capsule())
            .padding(.horizontal, 12).padding(.vertical, 4)
        }
        .buttonStyle(PressableStyle())
    }
}

/// 移動中は全体の時計より、次の乗降時刻と残り時間を優先する。
private struct RunJourney: View {
    let item: RunItem
    @Environment(AppModel.self) private var model
    var body: some View {
        TimelineView(.periodic(from: .now, by: 10)) { ctx in
            let now = model.time.ms(ctx.date)
            let focus = item.focus(at: now)
            if let s = focus.now, let route = s.route, let base = s.from,
               let guide = route.guide(minute: Int((now - base) / MINUTE)) {
                let minute = Int((now - base) / MINUTE)
                VStack(alignment: .leading, spacing: 16) {
                    Text(item.title).font(.title2.bold()).lineLimit(2)
                    RouteGuide(guide: guide, minute: minute, start: base)
                    ProgressView(value: Double(minute), total: Double(max(1, route.minutes))).tint(guide.leg.paint)
                    RouteStrip(route: route, large: true)
                    if case .moving(let index) = route.position(minute: minute), index + 1 < route.legs.count {
                        let next = route.legs[index + 1]
                        let at = base + EpochMs(route.times()[index + 1].depart) * MINUTE
                        LabeledContent("次は\(next.badge)", value: "\(model.hm(at))  \(next.from)")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                }.padding(.vertical, 12)
            } else {
                RunClock(item: item, locked: false)
            }
        }
    }
}
