import SwiftUI
import MyTimeCore

/// タスクタブの My Work：今日の流れ（済んだもの・次）と、朝・夜・清掃・持ち物・集中・勤務のタイル。
/// どれを出すかは「タスクの設定」で選べる
struct LifeTaskRows: View {
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @AppStorage("life.showMorning") private var showMorning = true
    @AppStorage("life.showCleaning") private var showCleaning = true
    @AppStorage("life.showBelongings") private var showBelongings = true
    @AppStorage("life.showNight") private var showNight = true
    @AppStorage("life.showFocus") private var showFocus = true
    @AppStorage("life.showJob") private var showJob = true
    @AppStorage("life.order") private var order = ""

    @AppStorage("life.showAllTiles") private var showAllTiles = false
    private let columns = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]

    /// My Work：朝・夜・清掃・持ち物を2列のタイルで。押すと開く、長押しで始める・設定などのメニュー
    var body: some View {
        let m = model.morning
        let b = model.cleaning
        let n = model.night
        let bring = BelongingsList.leftCount(model: model)
        let usesFlow = [showMorning, showBelongings, showCleaning, showNight].filter { $0 }.count > 1
        VStack(spacing: 10) {
            if usesFlow {
                MyWorkFlow(showMorning: showMorning, showBelongings: showBelongings, showCleaning: showCleaning, showNight: showNight)
                Button {
                    withAnimation(Motion.value) { showAllTiles.toggle() }
                } label: {
                    HStack {
                        Label(showAllTiles ? "項目を閉じる" : "すべての項目", systemImage: "square.grid.2x2")
                        Spacer()
                        Image(systemName: showAllTiles ? "chevron.up" : "chevron.down").font(.caption.bold())
                    }.font(.subheadline.weight(.medium)).padding(.horizontal, 14).frame(minHeight: 40).contentShape(Rectangle())
                }.buttonStyle(.plain).foregroundStyle(.secondary)
            }
            if !usesFlow || showAllTiles {
                LazyVGrid(columns: columns, spacing: 10) {
                    ForEach(LifeTile.ordered(order)) { t in tileView(t, m, n, b, bring) }
                }
            } else if FocusMode.shared.session != nil && showFocus {
                tileView(.focus, m, n, b, bring)
            }
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private func tileView(_ t: LifeTile, _ m: MorningRoutine, _ n: NightRoutine, _ b: CleaningBook, _ bring: (left: Int, groups: Int, tomorrow: Int)) -> some View {
        switch t {
        case .morning:
            if showMorning {
                tile(title: "朝", symbol: "sunrise.fill", tint: .orange, line: morningLine(m), running: m.active != nil,
                     progress: m.active.map { Double($0.doneCount) / Double(max(1, $0.steps.count)) }) {
                    router.tasksPath = [m.active != nil ? .morningRun : .morning]
                } menu: {
                    if m.active == nil {
                        Button("朝の準備を始める", systemImage: "play.fill") {
                            if model.startMorning() { router.tasksPath = [.morningRun] }
                        }
                    } else {
                        Button("進行中の朝を開く", systemImage: "sunrise.fill") { router.tasksPath = [.morningRun] }
                    }
                    Button("工程とアラーム", systemImage: "list.bullet") { router.tasksPath = [.morning] }
                    Button("持ち物を確認", systemImage: "bag") { router.tasksPath = [.belongings] }
                }
            }
        case .night:
            if showNight {
                tile(title: "夜", symbol: "moon.stars.fill", tint: .indigo, line: nightLine(n), running: n.active != nil,
                     progress: n.active.map { Double($0.doneCount) / Double(max(1, $0.steps.count)) }) {
                    router.tasksPath = [n.active != nil ? .nightRun : .night]
                } menu: {
                    if n.active == nil {
                        Button("夜の準備を始める", systemImage: "play.fill") { model.startNight(); router.tasksPath = [.nightRun] }
                    } else {
                        Button("進行中の夜を開く", systemImage: "moon.stars.fill") { router.tasksPath = [.nightRun] }
                    }
                    Button("工程と時刻", systemImage: "list.bullet") { router.tasksPath = [.night] }
                }
            }
        case .cleaning:
            if showCleaning {
                tile(title: "清掃", symbol: "bubbles.and.sparkles.fill", tint: .teal, line: cleaningLine(b), running: b.active != nil,
                     progress: b.active.map { CleaningSession.completion($0.statuses(in: b.areas).map(\.status)).ratio ?? 0 }) {
                    router.tasksPath = [b.active != nil ? .cleaningRun : .cleaning]
                } menu: {
                    if b.active != nil {
                        Button("進行中の清掃を開く", systemImage: "bubbles.and.sparkles") { router.tasksPath = [.cleaningRun] }
                    }
                    Button("清掃する箇所・記録", systemImage: "map") { router.tasksPath = [.cleaning] }
                }
            }
        case .belongings:
            if showBelongings {
                tile(title: "持ち物", symbol: "bag.fill", tint: .brown,
                     line: bring.left > 0 ? "今日 あと\(bring.left)個" : bring.tomorrow > 0 ? (bring.groups > 0 ? "今日はそろいました・" : "") + "明日 あと\(bring.tomorrow)個" : bring.groups == 0 ? "いつもの・予定の持ち物" : "すべてそろいました",
                     running: false, progress: nil) {
                    router.tasksPath = [.belongings]
                } menu: {
                    Button("今日の持ち物を確認", systemImage: "checkmark.circle") { router.tasksPath = [.belongings] }
                }
            }
        case .focus:
            if showFocus {
                tile(title: "集中", symbol: "scope", tint: .red, line: focusLine(), running: FocusMode.shared.session != nil, progress: nil) {
                    if FocusMode.shared.session != nil { FocusMode.shared.minimized = false } else { router.tasksPath = [.deviceControl] }
                } menu: {
                    Button("Device Control", systemImage: "lock.iphone") { router.tasksPath = [.deviceControl] }
                    Button("集中の記録", systemImage: "chart.bar") { router.tasksPath = [.focusRecords] }
                }
            }
        case .job:
            if showJob && !model.employers.isEmpty {
                tile(title: "勤務", symbol: "briefcase.fill", tint: .green, line: jobLine(), running: false, progress: nil) {
                    router.openMore(.employers)
                } menu: {
                    if let o = nextShift { Button("次の勤務を開く", systemImage: "calendar") { router.open(.event(o.id)) } }
                    Button("給与", systemImage: "yensign") { router.openMore(.payroll) }
                }
            }
        }
    }

    private func tile<M: View>(title: String, symbol: String, tint: Color, line: String, running: Bool, progress: Double?,
                               action: @escaping () -> Void, @ViewBuilder menu: () -> M) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 9, style: .continuous).fill(tint.gradient)
                        Image(systemName: symbol).font(.system(size: 16, weight: .semibold)).foregroundStyle(.white)
                            .symbolEffect(.pulse, options: .repeating, isActive: running)
                    }
                    .frame(width: 34, height: 34)
                    Spacer(minLength: 0)
                    if let p = progress {
                        ZStack {
                            Circle().stroke(tint.opacity(0.2), lineWidth: 3)
                            Circle().trim(from: 0, to: p).stroke(tint, style: StrokeStyle(lineWidth: 3, lineCap: .round)).rotationEffect(.degrees(-90))
                        }
                        .frame(width: 22, height: 22)
                        .animation(Motion.value, value: p)
                    } else {
                        Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(.tertiary)
                    }
                }
                HStack(spacing: 6) {
                    Text(title).font(.headline).foregroundStyle(.primary)
                    if running {
                        Text("進行中").font(.caption2.weight(.bold)).foregroundStyle(tint)
                            .padding(.horizontal, 6).padding(.vertical, 1)
                            .background(Capsule().fill(tint.opacity(0.14)))
                    }
                }
                // いつも2行分の高さを取り、4枚の札の高さと上端をそろえる
                Text(line).font(.caption).foregroundStyle(.secondary).lineLimit(2, reservesSpace: true).multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(12)
            .frame(maxWidth: .infinity, minHeight: 112, alignment: .topLeading)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(PressableStyle())
        .contextMenu {
            Button("開く", systemImage: "arrow.up.forward.app", action: action)
            menu()
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("tasks.life.\(symbol)")
    }

    private func morningLine(_ m: MorningRoutine) -> String {
        if let r = m.active, let c = r.current {
            // その日の進み具合から、終わる時刻の見込み
            let f = m.forecast(run: r, now: model.now)
            return "準備中 \(r.index + 1)/\(r.steps.count)・\(c.name)" + (f.estimatedFinishAt.map { "・\(model.hm($0))に終わる見込み" } ?? "")
        }
        let awakeAt = BetaSettings.isEnabled ? nil : model.wakeRule.awakeAt
        let manualWakes: [EpochMs] = m.alarms.compactMap { $0.next(after: model.now, suppressingDay: awakeAt, time: model.time) }
        if let n = (manualWakes + model.autoWakeAlarms.map(\.at)).min() {
            let t = model.time
            let d = t.isSameDay(n, model.now) ? "今日" : t.isSameDay(n, t.addDays(model.now, 1)) ? "明日" : t.dayLabel(n)
            return "起床 \(d) \(model.hm(n))・\(m.enabledSteps.count)工程"
        }
        return "\(m.enabledSteps.count)工程・アラームなし"
    }

    private func nightLine(_ n: NightRoutine) -> String {
        if let r = n.active, let c = r.current { return "進行中 \(r.index + 1)/\(r.steps.count)・\(c.name)" }
        guard let next = n.upcoming(now: model.now, time: model.time, excluding: model.skippedNights) else { return "\(n.enabledSteps.count)工程・約\(n.estimateMinutes())分" }
        if n.finished(day: next.day, time: model.time) { return "済みました・\(n.enabledSteps.count)工程" }
        if next.at <= model.now { return "\(model.hm(next.at))から・まだ・約\(n.estimateMinutes())分" }
        let t = model.time
        let d = t.isSameDay(next.at, model.now) ? "今夜" : t.isSameDay(next.at, t.addDays(model.now, 1)) ? "明日の夜" : t.dayLabel(next.at)
        return "\(d) \(model.hm(next.at))から・約\(n.estimateMinutes())分"
    }

    private func focusLine() -> String {
        let focus = FocusMode.shared
        if let s = focus.session { return "集中中・\(s.title)" }
        if let t = focus.targets(model: model, from: model.now, to: model.now + 2 * DAY).first {
            return "次は \(model.time.isSameDay(t.since, model.now) ? "今日" : model.time.dayLabel(t.since)) \(model.hm(t.since))・\(t.title)"
        }
        let week = focus.records.filter { $0.endedAt > Double(model.now - 7 * DAY) }.reduce(0) { $0 + $1.minutes }
        return week > 0 ? "7日で\(durationLabel(week))" : (focus.canShield ? "予定の時刻にアプリを制限" : "予定の時刻に集中モード")
    }

    private var nextShift: EventOccurrence? {
        model.myEvents(from: model.time.startOfDay(model.now), to: model.time.startOfDay(model.now) + 15 * DAY).filter { $0.event.specType == .shift && $0.start > model.now }.min { $0.start < $1.start }
    }
    private func jobLine() -> String {
        guard let o = nextShift else {
            let total = PayrollMath.monthTotal(model: model)
            return total > 0 ? "今月 \(total.formatted())円の見込み" : "2週間は勤務なし"
        }
        return "次は \(model.time.isSameDay(o.start, model.now) ? "今日" : model.time.dayLabel(o.start)) \(model.hm(o.start))〜\(model.hm(o.end))・\(o.title)"
    }

    private func cleaningLine(_ b: CleaningBook) -> String {
        if let s = b.active {
            let c = CleaningSession.completion(s.statuses(in: b.areas).map(\.status))
            return "清掃中 \(c.done)/\(c.total)"
        }
        let due = CleaningPlan.dueItems(in: b, at: model.now, time: model.time)
        guard let first = due.first else { return "すべて目標どおり" }
        return "今日までに \(due.count)箇所・\(first.areaName)の\(first.item.name)" + (due.count > 1 ? "など" : "")
    }

}

/// 今日の流れ：朝 → 持ち物 → 清掃 → 夜を1本の線で。済んだもの・いま・次がひと目で分かり、次の1つをここから始められる
struct MyWorkFlow: View {
    var showMorning: Bool, showBelongings: Bool, showCleaning: Bool, showNight: Bool
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @State private var stepped = 0

    private struct Step: Identifiable {
        var id: String, title: String, symbol: String, tint: Color
        var at: EpochMs?
        var done: Bool, running: Bool
        /// 今日はもう時間が過ぎた（次には勧めない）
        var passed = false
        var start: String
        var action: () -> Void
    }

    var body: some View {
        let steps = steps()
        if !steps.isEmpty, [showMorning, showBelongings, showCleaning, showNight].filter({ $0 }).count > 1 {
            let minute = model.time.minutesOfDay(model.now)
            let asleep = minute < 240 && model.night.finishedTonight(now: model.now, time: model.time)
            // 時刻が遠い工程は時刻だけ。未明は朝を、日中は今夜を早々に勧めない。
            let due = steps.filter { s in
                guard !s.done, !s.passed else { return false }
                if let at = s.at { return at <= model.now + 30 * MINUTE }
                return s.id == "night" ? minute >= 18 * 60 : minute >= 240
            }
            let next = steps.first { $0.running } ?? (asleep ? nil :
                due.last { ($0.at ?? .max) <= model.now } ?? due.first)
            VStack(spacing: 14) {
                if let r = model.night.active, r.needsReview(now: model.now) { unclosed("夜の準備", r) { _ = model.finishNight() } }
                if let r = model.morning.active, r.needsReview(now: model.now) { unclosed("朝", r) {
                    // 記録を閉じるだけなので、持ち物の案内は出さない
                    if model.completeMorning(runID: r.id, at: r.stepStartedAt) != nil { _ = model.consumeMorningBelongings(runID: r.id) }
                } }
                HStack(alignment: .top, spacing: 0) {
                    ForEach(Array(steps.enumerated()), id: \.element.id) { i, s in
                        VStack(spacing: 5) {
                            ZStack {
                                // 前後をつなぐ線（済んだ所までは色）
                                HStack(spacing: 0) {
                                    Rectangle().fill(i == 0 ? Color.clear : line(steps[i - 1].done)).frame(height: 3)
                                    Rectangle().fill(i == steps.count - 1 ? Color.clear : line(s.done)).frame(height: 3)
                                }
                                Circle().fill(Color(.secondarySystemGroupedBackground)).frame(width: 40, height: 40)
                                Circle().fill(s.done ? AnyShapeStyle(Color.green.gradient) : s.id == next?.id ? AnyShapeStyle(s.tint.gradient) : AnyShapeStyle(Color(.tertiarySystemFill)))
                                    .frame(width: 34, height: 34)
                                Image(systemName: s.done ? "checkmark" : s.symbol).font(.system(size: 14, weight: .bold))
                                    .foregroundStyle(s.done || s.id == next?.id ? Color.white : .secondary)
                                    .contentTransition(.symbolEffect(.replace))
                            }
                            Text(s.title).font(.caption.weight(s.id == next?.id ? .bold : .medium)).foregroundStyle(s.id == next?.id ? .primary : .secondary)
                            Text(s.done ? "済み" : s.running ? "進行中" : s.passed ? "まだ" : s.at.map { model.hm($0) } ?? "いつでも").font(.caption2).foregroundStyle(.secondary).monospacedDigit()
                        }
                        .frame(maxWidth: .infinity)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            // 丸は詳細へ。開始は明示したボタンからだけ行う。
                            if s.running { s.action() }
                            else { router.tasksPath = [s.id == "morning" ? TasksRoute.morning : s.id == "bring" ? TasksRoute.belongings : s.id == "clean" ? TasksRoute.cleaning : TasksRoute.night] }
                        }
                        .accessibilityIdentifier("flow.\(s.id)")
                    }
                }
                if let next, next.running, let run = next.id == "morning" ? model.morning.active : next.id == "night" ? model.night.active : nil, let step = run.current {
                    current(next, run, step)
                } else if let next {
                    Button(action: next.action) {
                        HStack(spacing: 6) {
                            Image(systemName: next.running ? "arrow.right" : "play.fill").font(.caption.weight(.bold))
                            Text(next.running ? "\(next.title)の続き" : next.start)
                        }
                            .font(.subheadline.weight(.semibold)).foregroundStyle(next.tint)
                            .frame(maxWidth: .infinity).frame(height: 44)
                            .background(next.tint.opacity(0.13), in: Capsule())
                    }
                    .buttonStyle(PressableStyle())
                    .accessibilityIdentifier("flow.next")
                } else if asleep || steps.allSatisfy(\.done) {
                    Label(asleep ? "今日もおつかれさまでした" : "今日の分はすべて済みました", systemImage: asleep ? "moon.zzz.fill" : "checkmark.seal.fill").font(.subheadline.weight(.semibold)).foregroundStyle(asleep ? .indigo : .green).frame(height: 44)
                }
                Divider()
                Button { router.tasksPath = [.review] } label: {
                    HStack(spacing: 6) {
                        Text("今週").font(.subheadline.weight(.medium))
                        Spacer(minLength: 8)
                        Text(MyWorkWeek(model: model, containing: model.now).summary).font(.subheadline).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
                        Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(.tertiary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("flow.review")
            }
            .padding(14)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .animation(Motion.value, value: steps.map(\.done))
        }
    }

    /// 何時間も前から開いたままの準備：最後に進めた時刻までで終える
    private func unclosed(_ name: String, _ r: MorningRun, close: @escaping () -> Void) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange)
            Text("\(model.time.dayLabel(r.startedAt))の\(name)が開いたまま").font(.subheadline).lineLimit(2)
            Spacer(minLength: 4)
            Button("ここまでで終える", action: close).font(.subheadline.weight(.semibold)).buttonStyle(.borderless)
        }
        .accessibilityIdentifier("flow.unclosed")
    }

    /// 進行中の工程：開かなくても、ここで「完了」にして次へ進める
    private func current(_ s: Step, _ run: MorningRun, _ step: MorningStep) -> some View {
        HStack(spacing: 12) {
            Button(action: s.action) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(step.name).font(.headline).lineLimit(1).contentTransition(.opacity)
                    HStack(spacing: 4) {
                        Text("\(run.index + 1)/\(run.steps.count)")
                        if run.isPaused { Text("一時停止中") } else {
                            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                                Text(FocusTime.clock(run.stepElapsed(now: model.time.ms(ctx.date))))
                            }
                            if let p = step.plannedMinutes { Text("目安\(p)分") }
                        }
                    }
                    .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                }
                .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button {
                if s.id == "morning" { model.advanceMorning(runID: run.id, stepID: step.id) } else { model.advanceNight() }
                stepped += 1
            } label: {
                Label("完了", systemImage: "checkmark").font(.subheadline.weight(.bold)).foregroundStyle(.white)
                    .padding(.horizontal, 18).frame(height: 44).background(s.tint.gradient, in: Capsule())
            }
            .buttonStyle(PressableStyle())
            .accessibilityIdentifier("flow.complete")
        }
        .sensoryFeedback(.success, trigger: stepped)
        .animation(Motion.value, value: step.id)
    }

    private func line(_ done: Bool) -> Color { done ? .green : Color(.tertiarySystemFill) }

    private func steps() -> [Step] {
        let now = model.now, today = model.time.startOfDay(now)
        var out: [Step] = []
        let plan = model.scheduledMorningPlan(on: today)
        let bag = showBelongings ? BelongingsList.leftCount(model: model) : (left: 0, groups: 0, tomorrow: 0)
        let prepared = model.morning.history.contains { $0.cancelledAt == nil && $0.finishedAt != nil && model.time.isSameDay($0.startedAt, now) }
        // 朝のある日は、持ち物の確認も「朝」の中（朝の無い日だけ、持ち物を別に出す）
        let skipMorning = model.repo.isAutoMorningSkipped(day: today, time: model.time) && model.morning.active == nil && !prepared
        let bagInMorning = showMorning && !skipMorning && bag.groups > 0 && (plan != nil || prepared || model.morningStarted(on: today))
        if showMorning && !skipMorning {
            // 前の日から閉じ忘れている分は「進行中」にしない（下に、終える1行を出す）
            let running = model.morning.active.map { !$0.needsReview(now: now) } ?? false
            out.append(Step(id: "morning", title: "朝", symbol: "sunrise.fill", tint: .orange, at: plan?.start,
                            done: !running && prepared && (!bagInMorning || bag.left == 0),
                            running: running, passed: !running && now > max(plan?.leaveAt ?? 0, today + 12 * HOUR),
                            start: prepared ? "朝の持ち物を確認する" : "朝の準備を始める") {
                // 準備まで済んでいれば、残りは持ち物の確認
                if prepared && !running { router.tasksPath = [.belongings]; return }
                if running || model.startMorning() { router.tasksPath = [.morningRun] } else { router.tasksPath = [.morning] }
            })
        }
        if showBelongings, !bagInMorning {
            let b = bag
            if b.groups > 0 {
                out.append(Step(id: "bring", title: "持ち物", symbol: "bag.fill", tint: .brown, at: plan.flatMap { $0.departs ? $0.leaveAt : nil }, done: b.left == 0, running: false, passed: plan.map { now > $0.leaveAt + HOUR } ?? false, start: "持ち物を確認する") { router.tasksPath = [.belongings] })
            }
        }
        if showCleaning {
            let running = model.cleaning.active != nil
            let cleanedToday = model.cleaning.history.contains { s in s.endedAt.map { model.time.isSameDay($0, now) } == true && s.results.values.contains(.yes) }
            out.append(Step(id: "clean", title: "清掃", symbol: "bubbles.and.sparkles.fill", tint: .teal, at: nil,
                            done: !running && (cleanedToday || CleaningPlan.dueItems(in: model.cleaning, at: now, time: model.time).isEmpty), running: running, start: "清掃する場所を選ぶ") {
                router.tasksPath = [running ? .cleaningRun : .cleaning]
            })
        }
        if showNight {
            let n = model.night, running = n.active.map { !$0.needsReview(now: now) } ?? false
            let next = n.upcoming(now: now, time: model.time, excluding: model.skippedNights)
            // 今日・今夜の分だけ（休みの曜日は出さない。時刻を決めていなければ、いつでも）
            if running || next.map({ $0.at < today + DAY + 4 * HOUR }) ?? (n.startMinute == nil && !model.skippedNights.contains(n.nightDay(of: now, time: model.time))) {
            out.append(Step(id: "night", title: "夜", symbol: "moon.stars.fill", tint: .indigo, at: next?.at,
                            done: !running && (next.map { n.finished(day: $0.day, time: model.time) } ?? n.finishedTonight(now: now, time: model.time)), running: running, start: "夜の準備を始める") {
                if !running { model.startNight() }
                router.tasksPath = [model.night.active != nil ? .nightRun : .night]
            })
            }
        }
        return out
    }
}
