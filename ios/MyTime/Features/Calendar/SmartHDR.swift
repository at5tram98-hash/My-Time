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
        let key: String = next.kind == .free ? "free" : (next.taskId ?? next.eventId ?? next.title)
        VStack(alignment: .leading, spacing: 12) {
            NowCard(next: next, now: now, occurrences: events, compact: true)
                .id(key)
                .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity), removal: .move(edge: .leading).combined(with: .opacity)))
            if !folded { details(now: now, bring: bring) }
        }
        .padding(14)
        .background { cardBackground(glow: bring != nil && !folded) }
        .animation(reduceMotion ? nil : .spring(response: 0.45, dampingFraction: 0.86), value: folded)
        .animation(reduceMotion ? nil : .smooth(duration: 0.35), value: key)
        .animation(reduceMotion ? nil : .spring(response: 0.4, dampingFraction: 0.8), value: bring?.left)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Smart HDR")
    }

    /// 面（持ち物がまだのときは、縁がゆっくり光る）
    private func cardBackground(glow: Bool) -> some View {
        RoundedRectangle(cornerRadius: 24, style: .continuous)
            .fill(Color(.secondarySystemBackground))
            .overlay {
                if glow {
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .strokeBorder(Color.brown.opacity(0.55), lineWidth: 1.2)
                        .modifier(SoftGlow(on: !reduceMotion))
                }
            }
    }

    /// 開いているときの中身（帯グラフ・持ち物・札）。式を分けて、型の確認を軽くする
    @ViewBuilder
    private func details(now: EpochMs, bring: Bring?) -> some View {
                DayRibbon(now: now)
                    .transition(.blurReplace.combined(with: .scale(0.96, anchor: .top)))
                if let bring {
                    belongingsBlock(bring)
                        .transition(.blurReplace.combined(with: .move(edge: .top)))
                }
                chips(now: now)
                    .transition(.blurReplace)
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
                        // 光がすっと横切る（目に留まるように）
                        .modifier(Shimmer(on: !reduceMotion))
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
                        chip(tint: done == tasks.count ? .green : .blue, index: 0) {
                            MiniRing(value: Double(done) / Double(max(1, tasks.count)), tint: done == tasks.count ? .green : .blue)
                            Text("タスク \(done)/\(tasks.count)").monospacedDigit().contentTransition(.numericText())
                        } action: { router.openTaskFilter("今日") }
                    }
                    if let cp {
                        chip(tint: .orange, index: 1) {
                            Image(systemName: "diamond.fill").font(.system(size: 9))
                            Text("\(model.hm(cp.at)) \(cp.title.isEmpty ? "チェックポイント" : cp.title)").lineLimit(1).monospacedDigit()
                        } action: { router.open(.checkpoint(cp)) }
                    }
                    if let run {
                        let f = model.morning.forecast(run: run, now: now)
                        chip(tint: .orange, index: 2) {
                            Image(systemName: "sunrise.fill")
                            Text("朝 \(min(run.index + 1, run.steps.count))/\(run.steps.count)" + (f.estimatedFinishAt.map { "・\(model.hm($0))終了" } ?? "")).monospacedDigit()
                        } action: { router.openTasks(.morningRun) }
                    }
                }
            }
        }
    }

    private func chip<C: View>(tint: Color, index: Int, @ViewBuilder content: () -> C, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) { content() }
                .font(.caption.weight(.semibold))
                .foregroundStyle(tint)
                .padding(.horizontal, 10).frame(height: 28)
                .background(Capsule().fill(tint.opacity(0.12)))
        }
        .buttonStyle(PressableStyle())
        // 札は左から順に出る
        .appearIn(delay: 0.06 * Double(index), rise: 4)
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
        // いまの1時間前から（朝6時より前は6時から。ただし夜中はいまの1時間前から）
        let from = now < d0 + 6 * HOUR ? max(d0, now - HOUR) : max(d0 + 6 * HOUR, now - HOUR)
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
                            .offset(x: x(t.plannedStart ?? now), y: grown ? 13 : 20)
                            .opacity(grown ? 1 : 0)
                            .animation(reduceMotion ? nil : .spring(response: 0.5, dampingFraction: 0.8).delay(0.25), value: grown)
                    }
                    ForEach(cps) { c in
                        Image(systemName: "diamond.fill").font(.system(size: 8)).foregroundStyle(.orange)
                            .scaleEffect(grown ? 1 : 0.1)
                            .animation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.5).delay(0.35), value: grown)
                            .offset(x: x(c.at) - 4, y: -9)
                    }
                    // いま（時刻が進むと、すっと右へ）
                    Capsule().fill(Color.red).frame(width: 2, height: 22).offset(x: x(now) - 1)
                        .modifier(SoftGlow(on: !reduceMotion))
                        .animation(reduceMotion ? nil : .smooth(duration: 0.8), value: now)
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


/// 光がゆっくり横切る（ボタンを目立たせる）
struct Shimmer: ViewModifier {
    var on: Bool
    @State private var x: CGFloat = -1
    func body(content: Content) -> some View {
        content.overlay {
            if on {
                GeometryReader { g in
                    LinearGradient(colors: [.clear, .white.opacity(0.45), .clear], startPoint: .leading, endPoint: .trailing)
                        .frame(width: g.size.width * 0.5)
                        .offset(x: x * g.size.width * 1.5)
                        .blendMode(.plusLighter)
                }
                .clipShape(Capsule())
                .allowsHitTesting(false)
                .onAppear { withAnimation(.easeInOut(duration: 1.6).delay(0.6).repeatForever(autoreverses: false)) { x = 1 } }
            }
        }
    }
}
