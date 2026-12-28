import SwiftUI
import MyTimeCore

// MARK: - 朝の画面に出す中身（計算は1分に1回・データが変わったときだけ）

struct MorningBoard {
    var day: EpochMs
    var isToday: Bool
    var routine: MorningRoutine
    /// 進行中の朝・終えた朝（この日の分）
    var run: MorningRun?
    var done: MorningRun?
    var plan: MorningPlan?
    var headline: MorningHeadline
    /// 出発が決まらない日は図を出さない
    var flow: MorningFlow?
    var estimate: (minutes: Int, unknown: Int)
    var shares: [MorningRoutine.Share]
    /// この朝の持ち物（無い日は nil）
    var bag: (total: Int, left: Int)?
}

struct MorningWeekSlot: Identifiable {
    var day: EpochMs
    var plan: MorningPlan?
    /// この日だけの工程を選んである
    var custom: Bool
    var id: EpochMs { day }
}

@MainActor
private enum MorningBoardMemo {
    struct Key: Equatable { var revision: Int; var departure: Int; var minute: EpochMs; var wakes: [EpochMs] }
    static var boards: [String: (key: Key, board: MorningBoard)] = [:]
    static var week: (revision: Int, departure: Int, day: EpochMs, slots: [MorningWeekSlot])?
}

extension AppModel {
    /// 今日から7日分の朝（データが変わったときだけ計算する）
    var morningWeek: [MorningWeekSlot] {
        _ = (tasks, events, settings, calendars, departureRevision)
        let today = time.startOfDay(now)
        if let m = MorningBoardMemo.week, m.revision == dataRevision, m.departure == departureRevision, m.day == today { return m.slots }
        let choices = morningDaySteps
        let slots = (0..<7).map { i -> MorningWeekSlot in
            let d = time.addDays(today, i)
            return MorningWeekSlot(day: d, plan: scheduledMorningPlan(on: d), custom: choices.ids(on: d, time: time) != nil)
        }
        MorningBoardMemo.week = (dataRevision, departureRevision, today, slots)
        return slots
    }

    /// 朝の画面に出す1日分。day も task も無ければ、いま見たい朝（今朝。終わっていれば次の朝）
    func morningBoard(day: EpochMs? = nil, task: MTTask? = nil, now: EpochMs) -> MorningBoard {
        _ = (tasks, events, settings, calendars, belongingsCatalog, departureRevision, wakeRule)
        let wakes = wakeAlarms(since: time.startOfDay(now))
        let id = task.map { "task:\($0.id)" } ?? day.map { "day:\($0)" } ?? "home"
        let key = MorningBoardMemo.Key(revision: dataRevision, departure: departureRevision, minute: now / MINUTE, wakes: wakes.map(\.at))
        if let hit = MorningBoardMemo.boards[id], hit.key == key { return hit.board }
        let board = makeMorningBoard(day: day, task: task, now: now, wakes: wakes)
        if MorningBoardMemo.boards.count > 8 { MorningBoardMemo.boards.removeAll() }
        MorningBoardMemo.boards[id] = (key, board)
        return board
    }

    private func makeMorningBoard(day wanted: EpochMs?, task: MTTask?, now: EpochMs, wakes: [WakeAlarm]) -> MorningBoard {
        let day = time.startOfDay(task.flatMap { $0.plannedStart ?? $0.actualStart } ?? wanted ?? morningFocusDay(now: now))
        let isToday = time.isSameDay(day, now)
        let routine = morning(on: day)
        let run = routine.active.flatMap { r -> MorningRun? in
            guard r.finishedAt == nil else { return nil }
            if let task { return r.taskID == task.id ? r : nil }
            return isToday ? r : nil
        }
        let done = run != nil ? nil : routine.history.first { r in
            guard r.cancelledAt == nil, let end = r.finishedAt else { return false }
            if let task { return r.taskID == task.id }
            return time.isSameDay(end, day)
        }
        var plan = scheduledMorningPlan(on: day)
        // 予定に結び付かない朝は、持ち物の確認まで済ませたところを終わりにする
        if let p = plan, p.anchor.id.hasPrefix("manual:") { plan?.leaveAt = max(p.leaveAt, p.end + EpochMs(p.belongingsMinutes) * MINUTE) }
        let estimate = routine.estimate()
        let f = routine.forecast(run: run, now: now)
        let context = done.flatMap { d in d.finishedAt.map { BelongingsCheckContext.morning(runID: d.id, finishedAt: $0) } } ?? belongingsContext(for: day)
        let items = belongingsItems(for: context)
        var left = items.filter { !$0.done }.count
        // 持ち物センターで今日の分がそろっていれば、朝の分もそろったとみなす
        if isToday, left > 0, done != nil, BelongingsList.leftCount(model: self).left == 0 { left = 0 }
        let flow = plan.flatMap { p -> MorningFlow? in
            let started = run?.startedAt ?? done?.startedAt
            if let started, started >= p.leaveAt { return nil }
            let ready = run != nil ? f.estimatedFinishAt : done?.finishedAt
            return .make(plan: p, wakeAt: wakeTime(on: day, before: p.start, wakes: wakes), startedAt: started, readyAt: ready)
        }
        return MorningBoard(day: day, isToday: isToday, routine: routine, run: run, done: done, plan: plan,
                            headline: .make(plan: plan, running: run != nil, finished: done != nil, remainingMs: f.remainingMs, unknownSteps: f.unknownSteps, now: now),
                            flow: flow, estimate: (estimate.minutes, estimate.unknown), shares: routine.shares(),
                            bag: items.isEmpty ? nil : (items.count, left))
    }

    /// 起きる時刻：準備の前に鳴る、いちばん後のアラーム（自動と、自分で決めたもの）
    private func wakeTime(on day: EpochMs, before start: EpochMs, wakes: [WakeAlarm]) -> EpochMs? {
        let weekday = time.weekday(day)
        let own = morning.alarms.filter { $0.enabled && ($0.weekdays.isEmpty || $0.weekdays.contains(weekday)) }
            .map { time.at(day: day, hour: $0.hour, minute: $0.minute) }
        return (own + wakes.filter { $0.day == day }.map(\.at)).filter { $0 <= start }.max()
    }

    /// 今朝が続いていれば今日。準備も持ち物も済んだ・もう出かけた時刻なら、次に朝のある日
    private func morningFocusDay(now: EpochMs) -> EpochMs {
        let today = time.startOfDay(now), m = morning
        if m.active != nil { return today }
        let slots = morningWeek
        let leave = slots.first?.plan?.leaveAt
        if let end = m.history.first(where: { $0.cancelledAt == nil && $0.finishedAt.map { time.isSameDay($0, now) } == true })?.finishedAt {
            if let leave, now < leave { return today }
            if BelongingsList.leftCount(model: self).left > 0, now < max(leave ?? 0, end) + 3 * HOUR { return today }
        } else if let leave, now <= leave + 2 * HOUR {
            return today
        }
        return slots.dropFirst().first { $0.plan != nil }?.day ?? today
    }
}

// MARK: - いちばん上：大きな数字・1本の図・始めるボタン

struct MorningHero: View {
    @Environment(AppModel.self) private var model
    /// カレンダーから開いた朝（nil は、いま見たい朝）
    var task: MTTask?
    var showsFlow = true
    /// 図を押したとき（時刻のくわしい画面へ）
    var onTimes: (() -> Void)?
    var onStart: () -> Void
    @State private var bagRun: MorningRun?

    var body: some View {
        TimelineView(.everyMinute) { ctx in
            let now = max(model.now, model.time.ms(ctx.date))
            content(model.morningBoard(task: task, now: now), now: now)
        }
        .sheet(item: $bagRun) { d in
            NavigationStack {
                if let end = d.finishedAt {
                    BelongingsView(checkContext: .morning(runID: d.id, finishedAt: end))
                        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("閉じる") { bagRun = nil } } }
                }
            }
        }
    }

    private func content(_ b: MorningBoard, now: EpochMs) -> some View {
        let big = headline(b)
        return VStack(spacing: 18) {
            VStack(spacing: 2) {
                Text(big.value)
                    .font(.system(size: 60, weight: .bold, design: .rounded)).monospacedDigit()
                    .foregroundStyle(big.tint).lineLimit(1).minimumScaleFactor(0.5)
                    .contentTransition(.numericText())
                Text(big.caption).font(.subheadline.weight(.medium)).foregroundStyle(.secondary).lineLimit(1)
                if let run = b.run, let step = run.current {
                    Text("\(step.name)・\(min(run.index + 1, run.steps.count))/\(run.steps.count)")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(.orange).monospacedDigit().lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity)
            if showsFlow, let flow = b.flow {
                if let onTimes {
                    Button(action: onTimes) { MorningFlowBar(flow: flow, now: now) }.buttonStyle(PressableStyle())
                } else {
                    MorningFlowBar(flow: flow, now: now)
                }
            }
            buttons(b)
        }
        .padding(.horizontal, 16).padding(.top, 18).padding(.bottom, 16)
        .card(radius: 22)
        .animation(Motion.value, value: big.value)
    }

    @ViewBuilder
    private func buttons(_ b: MorningBoard) -> some View {
        let closed = task?.isDone == true
        if let d = b.done, let bag = b.bag, bag.left > 0 {
            button("持ち物を確認・あと\(bag.left)個", "bag.fill", strong: true) { bagRun = d }
            if !closed {
                Button("もう一度始める", action: onStart).font(.subheadline).buttonStyle(.borderless)
                    .disabled(b.routine.enabledSteps.isEmpty)
                    .accessibilityIdentifier("morning.start")
            }
        } else if !closed {
            button(b.run != nil ? "朝の準備を続ける" : b.done != nil ? "もう一度始める" : "朝の準備を始める",
                   b.run != nil ? "arrow.forward.circle.fill" : "play.fill",
                   // 今朝の分だけ濃く（次の朝を見ているときは静かに）
                   strong: b.run != nil || (b.isToday && b.done == nil), action: onStart)
                .disabled(b.run == nil && b.routine.enabledSteps.isEmpty)
                .accessibilityIdentifier("morning.start")
        }
    }

    private func button(_ title: String, _ symbol: String, strong: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol).font(.headline)
                .frame(maxWidth: .infinity, minHeight: 50)
                .foregroundStyle(strong ? Color.white : Color.orange)
                .background(strong ? AnyShapeStyle(Color.orangeFill.gradient) : AnyShapeStyle(Color.orange.opacity(0.14)),
                            in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(PressableStyle())
    }

    /// 1つだけの大きな数字と、そのひとこと
    private func headline(_ b: MorningBoard) -> (value: String, caption: String, tint: Color) {
        if let d = b.done {
            if case .untilLeave(let m) = b.headline, m > 0 { return (durationLabel(m), b.plan?.departs == false ? "開始まで" : "出発まで", .primary) }
            return (durationLabel(max(1, Int(d.finishedDuration / MINUTE))), "準備にかかった時間", .primary)
        }
        switch b.headline {
        case .margin(let m) where m >= 0: return (durationLabel(m), "余裕", m >= 5 ? .green : .primary)
        case .margin(let m): return (durationLabel(-m), "おくれそう", .orange)
        case .startsAt(let at): return (model.hm(at), dayWord(b.day) + "・準備の開始", .primary)
        case .untilLeave(let m): return (durationLabel(m), "出発まで", .primary)
        case .remaining(let m): return (durationLabel(m), "準備の目安", .primary)
        case .unknown:
            return ("—", b.routine.enabledSteps.isEmpty ? "工程がありません" : "\(max(1, b.estimate.unknown))工程は時間が未入力", .secondary)
        }
    }

    private func dayWord(_ d: EpochMs) -> String {
        let t = model.time
        return t.isSameDay(d, model.now) ? "今日" : t.isSameDay(d, t.addDays(model.now, 1)) ? "明日" : t.dayLabel(d)
    }
}

/// 起きる → 準備 → 持ち物 → 出発 を1本で。帯の長さが時間の長さ、下が時刻、上が分
struct MorningFlowBar: View {
    @Environment(AppModel.self) private var model
    var flow: MorningFlow
    var now: EpochMs

    var body: some View {
        GeometryReader { geo in
            let inset: CGFloat = 22, width = max(1, geo.size.width - inset * 2)
            let least = flow.gaps.count > 2 ? 0.24 : 0.3
            let weights = flow.weights(minimum: least)
            let xs: [CGFloat] = Self.edges(weights).map { inset + $0 * width }
            let here = flow.position(at: now, minimum: least).map { inset + CGFloat($0) * width }
            let past = here ?? (now > (flow.stations.last?.at ?? .max) ? inset + width : inset)
            ForEach(Array(flow.gaps.enumerated()), id: \.offset) { i, gap in
                let a = xs[i], b = xs[i + 1], tint = segmentTint(i)
                Rectangle().fill(tint.opacity(0.25)).frame(width: b - a, height: 8).position(x: (a + b) / 2, y: 38)
                if past > a {
                    Rectangle().fill(tint).frame(width: min(past, b) - a, height: 8).position(x: (a + min(past, b)) / 2, y: 38)
                }
                let minutes = Int((Double(gap) / Double(MINUTE)).rounded())
                if minutes > 0 {
                    Text((isPrepare(i) && b - a > 96 ? "準備 " : "") + durationLabel(minutes))
                        .font(.caption.weight(.semibold)).foregroundStyle(.secondary).monospacedDigit()
                        .lineLimit(1).fixedSize().position(x: (a + b) / 2, y: 10)
                }
            }
            ForEach(Array(flow.stations.enumerated()), id: \.element.id) { i, s in
                Image(systemName: symbol(s.kind)).font(.system(size: 13, weight: .bold)).foregroundStyle(.white)
                    .frame(width: 32, height: 32).background(tint(s.kind), in: Circle())
                    .position(x: xs[i], y: 38)
                Text(model.hm(s.at)).font(.subheadline.weight(.bold)).monospacedDigit().foregroundStyle(.primary)
                    .contentTransition(.numericText()).fixedSize().position(x: xs[i], y: 67)
                Text(name(s.kind)).font(.caption2).foregroundStyle(.secondary).fixedSize().position(x: xs[i], y: 84)
            }
            // いま
            if let here {
                Capsule().fill(Color.primary).frame(width: 3, height: 20).position(x: here, y: 38)
            }
        }
        .frame(height: 94)
        .contentShape(Rectangle())
    }

    /// 割合（合計1）から、駅の位置（0〜1）
    private static func edges(_ weights: [Double]) -> [CGFloat] {
        var out: [CGFloat] = [0], x = 0.0
        for w in weights { x += w; out.append(CGFloat(min(1, x))) }
        return out
    }
    /// 起きてから始めるまでの待ちは灰色
    private func segmentTint(_ i: Int) -> Color {
        switch flow.stations[i].kind {
        case .wake: return isPrepare(i) ? .orange : Color(.systemGray3)
        case .prepare: return .orange
        case .belongings, .leave: return .brown
        }
    }
    private func isPrepare(_ i: Int) -> Bool { flow.stations[i + 1].kind == .belongings }
    private func name(_ k: MorningFlow.Kind) -> String {
        switch k { case .wake: return "起きる"; case .prepare: return "準備"; case .belongings: return "持ち物"; case .leave: return "出発" }
    }
    private func symbol(_ k: MorningFlow.Kind) -> String {
        switch k { case .wake: return "alarm.fill"; case .prepare: return "sunrise.fill"; case .belongings: return "bag.fill"; case .leave: return "figure.walk" }
    }
    private func tint(_ k: MorningFlow.Kind) -> Color {
        switch k { case .wake: return .indigo; case .prepare: return .orange; case .belongings: return .brown; case .leave: return .blue }
    }
}

// MARK: - 下のカード

/// 工程：まとまりごとの時間の配分を1本の帯で
struct MorningStepsCard: View {
    var board: MorningBoard

    var body: some View {
        let count = board.routine.enabledSteps.count
        let shares = board.shares.filter { $0.ms > 0 }
        VStack(alignment: .leading, spacing: 12) {
            LayerRow(title: "工程の計画", symbol: "list.number", tint: .orange,
                     value: board.estimate.unknown == 0 && count > 0 ? "\(durationLabel(board.estimate.minutes))" : "\(count)工程", strong: true)
            if !shares.isEmpty {
                let total = max(1, shares.reduce(0) { $0 + $1.ms })
                GeometryReader { geo in
                    let room = max(1, geo.size.width - CGFloat(shares.count - 1) * 3)
                    HStack(spacing: 3) {
                        ForEach(Array(shares.enumerated()), id: \.element.id) { i, s in
                            Rectangle().fill(Self.tint(s.group, i)).frame(width: max(3, room * CGFloat(s.ms) / CGFloat(total)))
                        }
                    }
                }
                .frame(height: 14).clipShape(Capsule())
                HStack(spacing: 14) {
                    ForEach(Array(shares.prefix(4).enumerated()), id: \.element.id) { i, s in
                        HStack(spacing: 5) {
                            Circle().fill(Self.tint(s.group, i)).frame(width: 8, height: 8)
                            Text(s.group).foregroundStyle(.primary)
                            Text(durationLabel(max(1, Int((s.ms + MINUTE / 2) / MINUTE)))).foregroundStyle(.secondary).monospacedDigit()
                        }
                        .font(.caption).lineLimit(1)
                    }
                }
            }
        }
        .padding(.vertical, 6)
    }

    static func tint(_ group: String, _ i: Int) -> Color {
        group == "顔" ? .orange : group == "髪" ? .pink : [Color.teal, .indigo, .blue, .green][i % 4]
    }
}

/// 今日から7日の、準備を始める時刻
struct MorningWeekStrip: View {
    @Environment(AppModel.self) private var model
    var slots: [MorningWeekSlot]

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Array(slots.enumerated()), id: \.element.id) { i, s in
                VStack(spacing: 5) {
                    Text(i == 0 ? "今日" : DomainTime.weekdayJa[model.time.weekday(s.day)]).font(.caption2).foregroundStyle(.secondary)
                    Circle().fill(s.plan == nil ? Color(.tertiarySystemFill) : s.custom ? Color.blue : Color.orange).frame(width: 9, height: 9)
                    Text(s.plan.map { model.hm($0.start) } ?? "—").font(.caption.weight(.semibold)).monospacedDigit()
                        .foregroundStyle(s.plan == nil ? .tertiary : .primary).lineLimit(1).minimumScaleFactor(0.7)
                }
                .frame(maxWidth: .infinity)
            }
        }
    }
}

extension Array where Element == MorningRun {
    /// 平均の長さ（分）。無ければ nil
    var averageMinutes: Int? {
        guard !isEmpty else { return nil }
        let total: EpochMs = reduce(0) { $0 + $1.finishedDuration }
        return Swift.max(1, Int(total / EpochMs(count) / MINUTE))
    }
}

/// 最近の朝にかかった時間（古い → 新しい）。いちばん新しい朝だけ濃く
struct MorningRecentChart: View {
    @Environment(AppModel.self) private var model
    var runs: [MorningRun]

    var body: some View {
        let list = Array(runs.reversed())
        let most = max(1, list.map(\.finishedDuration).max() ?? 1)
        HStack(alignment: .bottom, spacing: list.count > 14 ? 3 : 8) {
            ForEach(list) { r in
                let last = r.id == list.last?.id
                VStack(spacing: 4) {
                    if list.count <= 7 {
                        Text("\(max(1, Int(r.finishedDuration / MINUTE)))").font(.caption2.weight(last ? .bold : .regular)).monospacedDigit()
                            .foregroundStyle(last ? .primary : .secondary)
                    }
                    RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Color.orange.opacity(last ? 1 : 0.35))
                        .frame(maxWidth: 26).frame(height: max(4, 56 * CGFloat(r.finishedDuration) / CGFloat(most)))
                    if list.count <= 7 {
                        Text("\(model.time.calendar.component(.day, from: model.time.date(r.startedAt)))").font(.caption2).foregroundStyle(.secondary).monospacedDigit()
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
        .frame(height: 88, alignment: .bottom)
    }
}

// MARK: - 朝の実行の最後の工程：持ち物の確認

/// 準備を終えたら、同じ画面の中で続けて持ち物を確認する。確認した記録は今まで通り残る
struct MorningBagStep: View {
    @Environment(AppModel.self) private var model
    var run: MorningRun
    var finishedAt: EpochMs
    var onEnd: () -> Void

    var body: some View {
        let context = BelongingsCheckContext.morning(runID: run.id, finishedAt: finishedAt)
        let ready = model.belongingsItems(for: context).allSatisfy(\.done)
        BelongingsView(checkContext: context)
            .safeAreaInset(edge: .top, spacing: 0) {
                MorningRunProgress(done: run.steps.count, total: run.steps.count, bag: true, bagDone: ready)
                    .padding(.horizontal, 20).padding(.vertical, 10).background(.bar)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                Button(action: onEnd) {
                    Text(ready ? "朝を終える" : "あとで確認する").font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .foregroundStyle(ready ? Color.white : Color.primary)
                        .background(ready ? AnyShapeStyle(Color.orangeFill.gradient) : AnyShapeStyle(Color(.tertiarySystemFill)),
                                    in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(PressableStyle())
                .accessibilityIdentifier("morning.finish")
                .padding(.horizontal, 20).padding(.vertical, 8).background(.bar)
                .animation(Motion.value, value: ready)
            }
    }
}

/// 朝の進み具合：準備の帯と、最後の持ち物
struct MorningRunProgress: View {
    var done: Int
    var total: Int
    var bag: Bool
    var bagDone = false

    var body: some View {
        HStack(spacing: 8) {
            ProgressView(value: Double(done), total: Double(max(1, total))).tint(.green)
                .animation(Motion.value, value: done)
            if bag {
                Image(systemName: bagDone ? "checkmark" : "bag.fill").font(.system(size: 11, weight: .bold))
                    .foregroundStyle(bagDone || done >= total ? Color.white : Color.secondary)
                    .frame(width: 24, height: 24)
                    .background(bagDone ? Color.green : done >= total ? Color.brown : Color(.tertiarySystemFill), in: Circle())
                    .contentTransition(.symbolEffect(.replace))
            }
        }
    }
}
