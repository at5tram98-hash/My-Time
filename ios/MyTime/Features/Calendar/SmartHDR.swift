import SwiftUI
import MyTimeCore

/// Smart HDR：カレンダーの「今日」の上に出す、いまの1日のようす。
/// - 1段目：次にやること・予定・実行中のタスク（開始・完了のボタン。右へなぞっても操作できる）
/// - 2段目：今日の残りの帯グラフ（予定は塗り、タスクは枠、チェックポイントは◆、いまは脈打つ線）
/// - 持ち物の確認がまだなら、縦に少し伸びて目立つ（品名と「確認する」）
/// - 下の小さな札：タスクの進み・次のチェックポイント・朝の終わる見込み
/// 下へスクロールすると1段目だけに畳まれ、上へ戻すと開く
struct SmartHDR: View {
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var now: EpochMs
    /// 畳んだ形（スクロール中）
    var folded: Bool

    var body: some View {
        let d0 = model.time.startOfDay(now)
        let events = model.myEvents(from: d0, to: model.time.addDays(d0, 2))
        let next = nextAction(events: events, tasks: model.tasks, now: now, time: model.time)
        let bring = belongingsLeft()
        VStack(alignment: .leading, spacing: 12) {
            NowCard(next: next, now: now, occurrences: events, compact: true)
                .id(next.kind == .free ? "free" : (next.taskId ?? next.eventId ?? next.title))
                .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity), removal: .move(edge: .leading).combined(with: .opacity)))
            if !folded {
                DayRibbon(now: now)
                    .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .top)))
                if let bring {
                    belongingsBlock(bring)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
                chips(now: now)
                    .transition(.opacity)
            }
        }
        .padding(14)
        .background {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(Color(.secondarySystemBackground))
                .overlay {
                    // 持ち物がまだのときは、縁がゆっくり光る
                    if bring != nil && !folded {
                        RoundedRectangle(cornerRadius: 24, style: .continuous)
                            .strokeBorder(Color.brown.opacity(0.55), lineWidth: 1.2)
                            .modifier(SoftGlow(on: !reduceMotion))
                    }
                }
        }
        .animation(reduceMotion ? nil : .spring(response: 0.45, dampingFraction: 0.86), value: folded)
        .animation(reduceMotion ? nil : .smooth(duration: 0.35), value: next.taskId ?? next.eventId ?? next.title)
        .animation(reduceMotion ? nil : .spring(response: 0.4, dampingFraction: 0.8), value: bring?.left)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Smart HDR")
    }

    // MARK: 持ち物

    private struct Bring: Equatable { var left: Int; var names: [String]; var title: String }

    /// 今日（出発がまだのもの）の持ち物で、確認がまだの物
    private func belongingsLeft() -> Bring? {
        let ctx = model.belongingsContext(for: now)
        let items = model.belongingsItems(for: ctx)
        let left = items.filter { !$0.done }
        guard !left.isEmpty else { return nil }
        return Bring(left: left.count, names: left.prefix(4).map(\.name), title: ctx.title)
    }

    private func belongingsBlock(_ b: Bring) -> some View {
        Button { router.openTasks(.belongings) } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Image(systemName: "bag.fill").font(.headline).foregroundStyle(.white)
                        .frame(width: 34, height: 34)
                        .background(Color.brown.gradient, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .modifier(BagNudge(on: !reduceMotion))
                    VStack(alignment: .leading, spacing: 0) {
                        Text("持ち物の確認がまだ").font(.caption.weight(.bold)).foregroundStyle(.brown)
                        Text("\(b.title)・あと\(b.left)個").font(.subheadline.weight(.semibold)).lineLimit(1)
                            .contentTransition(.numericText())
                    }
                    Spacer(minLength: 0)
                    Text("確認する").font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                        .padding(.horizontal, 12).frame(height: 32)
                        .background(Capsule().fill(Color.brown.gradient))
                }
                // 品名の札（4つまで）
                HStack(spacing: 6) {
                    ForEach(Array(b.names.enumerated()), id: \.offset) { i, n in
                        Text(n).font(.caption.weight(.medium)).lineLimit(1)
                            .padding(.horizontal, 9).frame(height: 24)
                            .background(Capsule().fill(Color.brown.opacity(0.14)))
                            .appearIn(delay: 0.05 * Double(i), rise: 4)
                    }
                    if b.left > b.names.count {
                        Text("ほか\(b.left - b.names.count)").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .padding(12)
            .background(Color.brown.opacity(0.10), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .accessibilityLabel("持ち物の確認がまだ \(b.left)個。押すと持ち物センターを開きます")
    }

    // MARK: 下の札

    @ViewBuilder
    private func chips(now: EpochMs) -> some View {
        let d0 = model.time.startOfDay(now)
        let tasks = tasksForDay(model.tasks, day: d0, time: model.time)
        let done = tasks.filter(\.isDone).count
        let cp = model.checkpoints(on: d0).filter { $0.at > now }.min { $0.at < $1.at }
        let run = model.morning.active
        if !tasks.isEmpty || cp != nil || run != nil {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    if !tasks.isEmpty {
                        chip(tint: done == tasks.count ? .green : .blue) {
                            MiniRing(value: Double(done) / Double(max(1, tasks.count)), tint: done == tasks.count ? .green : .blue)
                            Text("タスク \(done)/\(tasks.count)").monospacedDigit().contentTransition(.numericText())
                        } action: { router.openTaskFilter("今日") }
                    }
                    if let cp {
                        chip(tint: .orange) {
                            Image(systemName: "diamond.fill").font(.system(size: 9))
                            Text("\(model.hm(cp.at)) \(cp.title.isEmpty ? "チェックポイント" : cp.title)").lineLimit(1).monospacedDigit()
                        } action: { router.open(.checkpoint(cp)) }
                    }
                    if let run {
                        let f = model.morning.forecast(run: run, now: now)
                        chip(tint: .orange) {
                            Image(systemName: "sunrise.fill")
                            Text("朝 \(min(run.index + 1, run.steps.count))/\(run.steps.count)" + (f.estimatedFinishAt.map { "・\(model.hm($0))終了" } ?? "")).monospacedDigit()
                        } action: { router.openTasks(.morningRun) }
                    }
                }
            }
            .scrollClipDisabled()
        }
    }

    private func chip<C: View>(tint: Color, @ViewBuilder content: () -> C, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) { content() }
                .font(.caption.weight(.semibold))
                .foregroundStyle(tint)
                .padding(.horizontal, 10).frame(height: 28)
                .background(Capsule().fill(tint.opacity(0.12)))
        }
        .buttonStyle(PressableStyle())
    }
}

/// 今日の残りの帯（いま〜24時）。予定は塗りの棒、タスクは枠の棒、チェックポイントは◆。
/// はじめて出るとき左から順にのび、いまの線は脈打つ
struct DayRibbon: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var now: EpochMs
    @State private var grown = false

    var body: some View {
        let d0 = model.time.startOfDay(now)
        let from = max(d0 + 6 * HOUR, now - HOUR)
        let to = max(from + 3 * HOUR, model.time.addDays(d0, 1))
        let span = Double(to - from)
        let events = model.myEvents(from: from, to: to).filter { !$0.event.allDay && !$0.isStruck && $0.end > from }
        let tasks = model.tasks.filter { !$0.isDone && ($0.plannedStart.map { $0 < to } ?? false) && ($0.plannedEnd.map { $0 > from } ?? false) }
        let cps = model.checkpoints(on: d0).filter { $0.at >= from && $0.at <= to }
        let left = events.filter { $0.start > now }.count
        VStack(alignment: .leading, spacing: 6) {
            GeometryReader { g in
                let w = g.size.width
                let x: (EpochMs) -> CGFloat = { CGFloat(Double(max(from, min(to, $0)) - from) / span) * w }
                ZStack(alignment: .leading) {
                    Capsule().fill(Color(.tertiarySystemFill)).frame(height: 6).offset(y: 6)
                    // 過ぎた分はうすく塗る
                    Capsule().fill(Color.secondary.opacity(0.25)).frame(width: x(now), height: 6).offset(y: 6)
                    ForEach(Array(events.enumerated()), id: \.element.id) { i, o in
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(model.occurrenceColor(o).gradient)
                            .frame(width: max(4, x(o.end) - x(o.start)), height: 12)
                            .opacity(o.end < now ? 0.4 : 1)
                            .offset(x: x(o.start))
                            .scaleEffect(x: grown ? 1 : 0.01, anchor: .leading)
                            .animation(reduceMotion ? nil : .spring(response: 0.6, dampingFraction: 0.8).delay(0.05 * Double(i)), value: grown)
                    }
                    ForEach(tasks, id: \.id) { t in
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .strokeBorder(Color.accentColor, lineWidth: 1.5)
                            .frame(width: max(4, x(t.plannedEnd ?? now) - x(t.plannedStart ?? now)), height: 8)
                            .offset(x: x(t.plannedStart ?? now), y: 13)
                            .opacity(grown ? 1 : 0)
                    }
                    ForEach(cps) { c in
                        Image(systemName: "diamond.fill").font(.system(size: 8)).foregroundStyle(.orange)
                            .offset(x: x(c.at) - 4, y: -9)
                    }
                    // いま
                    Capsule().fill(Color.red).frame(width: 2, height: 22).offset(x: x(now) - 1)
                        .modifier(SoftGlow(on: !reduceMotion))
                }
                .frame(height: 22, alignment: .leading)
            }
            .frame(height: 22)
            HStack {
                Text(model.hm(from)).monospacedDigit()
                Spacer()
                Text(left == 0 ? "この後の予定はありません" : "この後の予定 \(left)件").contentTransition(.numericText())
                Spacer()
                Text(to >= model.time.addDays(d0, 1) ? "24:00" : model.hm(to)).monospacedDigit()
            }
            .font(.caption2).foregroundStyle(.secondary)
        }
        .onAppear { grown = true }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("今日の残り：この後の予定 \(left)件")
    }
}

/// 小さな輪（札の中の進み具合）
struct MiniRing: View {
    var value: Double
    var tint: Color
    var body: some View {
        ZStack {
            Circle().stroke(tint.opacity(0.25), lineWidth: 2.5)
            Circle().trim(from: 0, to: value).stroke(tint, style: StrokeStyle(lineWidth: 2.5, lineCap: .round)).rotationEffect(.degrees(-90))
        }
        .frame(width: 13, height: 13)
        .animation(.spring(response: 0.5, dampingFraction: 0.8), value: value)
    }
}

/// ゆっくり明るさが変わる（目立たせたいものに）
struct SoftGlow: ViewModifier {
    var on: Bool
    @State private var phase = false
    func body(content: Content) -> some View {
        content
            .opacity(on ? (phase ? 1 : 0.45) : 1)
            .onAppear {
                guard on else { return }
                withAnimation(.easeInOut(duration: 1.4).repeatForever(autoreverses: true)) { phase = true }
            }
    }
}

/// かばんの印が、ときどき小さく揺れる（持ち物がまだのとき）
struct BagNudge: ViewModifier {
    var on: Bool
    @State private var tick = 0
    func body(content: Content) -> some View {
        content
            .rotationEffect(.degrees(on && tick % 2 == 1 ? 8 : 0), anchor: .top)
            .animation(.spring(response: 0.25, dampingFraction: 0.3), value: tick)
            .task {
                guard on else { return }
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(tick % 2 == 0 ? 3.5 : 0.18))
                    tick += 1
                }
            }
    }
}
