import SwiftUI
import MyTimeCore

/// 畳み・開きだけを見張る入れ物。スクロール中に畳んでも、時間軸の札までは描き直さない
struct FoldingSmartHDR: View {
    @Environment(Router.self) private var router
    var now: EpochMs
    var body: some View { SmartHDR(now: now, folded: router.calendarHeaderFolded) }
}

/// Smart HDR：カレンダーの「今日」の上に出す、いまの1件。
/// 一度に2つの情報を並べない（騒がしくしない）。次にやること・持ち物・チェックポイント・今日のタスクを
/// 同じ枠で1件ずつ、約5秒ごとに入れ替える（前の1件を消してから次を出す。旧と新を重ねて読ませない）。
/// - 実行中のタスク・朝の準備があれば、それだけを止めて出す（操作している対象を入れ替えない）
/// - 候補が1件なら静止。0件のときは「この後の予定はありません」1つ
/// - VoiceOver・バックグラウンドでは入れ替えない。点を押すと次へ。「今日の流れ」で帯グラフを開ける
/// 高さは全候補のいちばん高いものにそろえ、下の時刻軸が入れ替えのたびに上下しないようにする
struct SmartHDR: View {
    static let foldMotion: Animation = .spring(response: 0.45, dampingFraction: 0.88)
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    var now: EpochMs
    /// 畳んだ形（スクロール中）。今日の流れは閉じる
    var folded: Bool
    /// いま見せている候補（番号ではなく ID。1秒ごとの更新で最初に戻らない）
    @State private var shownID: String?
    /// 今日の流れ（帯グラフ）を開いているか
    @AppStorage("smart.showFlow") private var showFlow = false

    var body: some View {
        let slots = candidates()
        let ids = slots.map(\.id)
        let current = slots.first { $0.id == shownID } ?? slots.first
        let fixed = slots.first?.pinned == true
        VStack(alignment: .leading, spacing: 10) {
            ZStack(alignment: .topLeading) {
                ForEach(slots) { slot in
                    let on = slot.id == current?.id
                    slotView(slot, on: on)
                        // 前の1件はすぐ消え、次の1件は少し遅れて下からすっと出る（重ねて読ませない）
                        .opacity(on ? 1 : 0)
                        .offset(y: on || reduceMotion ? 0 : 6)
                        .animation(reduceMotion ? .easeInOut(duration: 0.15) : on ? .easeOut(duration: 0.2).delay(0.1) : .easeIn(duration: 0.1), value: current?.id)
                        .allowsHitTesting(on)
                        .accessibilityHidden(!on)
                }
            }
            if slots.count > 1 || !folded {
                footer(slots: slots, current: current?.id, fixed: fixed)
            }
            if showFlow && !folded {
                DayRibbon(now: now)
                    .transition(.blurReplace.combined(with: .scale(0.96, anchor: .top)))
            }
        }
        .padding(14)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        // 長押し：ほかのお知らせへ移る・よく使う画面へ（タップはそのお知らせの操作）
        .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: 24, style: .continuous))
        .contextMenu {
            if slots.count > 1 {
                Section("お知らせ（\(slots.count)件）") {
                    ForEach(slots) { s in
                        Button(s.title, systemImage: s.id == current?.id ? "checkmark" : symbol(for: s.kind)) {
                            withAnimation { shownID = s.id }
                        }
                    }
                }
            }
            Section {
                Button(showFlow ? "今日の流れを閉じる" : "今日の流れを開く", systemImage: "chart.bar.xaxis") { showFlow.toggle() }
                Button("持ち物センター", systemImage: "bag.fill") { router.openTasks(.belongings) }
                Button("朝", systemImage: "sunrise.fill") { router.openTasks(model.morning.active != nil ? .morningRun : .morning) }
            }
        }
        .animation(reduceMotion ? nil : .spring(response: 0.45, dampingFraction: 0.86), value: folded)
        .animation(reduceMotion ? nil : .spring(response: 0.4, dampingFraction: 0.86), value: showFlow)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Smart HDR")
        // 自動の入れ替え：候補・止める条件が変わったときだけ数え直す（1秒ごとの再描画では数え直さない）
        .task(id: "\(ids.joined(separator: "|"))#\(fixed)#\(scenePhase == .active)") {
            guard !fixed, ids.count > 1, scenePhase == .active else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                guard !Task.isCancelled, !UIAccessibility.isVoiceOverRunning else { continue }
                advance(ids)
            }
        }
    }

    private func symbol(for kind: Slot.Kind) -> String {
        switch kind {
        case .now: return "play.circle"
        case .bring: return "bag"
        case .checkpoint: return "flag.checkered"
        case .tasks: return "checklist"
        case .morning: return "sunrise"
        }
    }

    private func advance(_ ids: [String]) {
        guard ids.count > 1 else { return }
        let i = shownID.flatMap { ids.firstIndex(of: $0) } ?? 0
        shownID = ids[(i + 1) % ids.count]
    }

    /// 点（何件あって、いま何件目か）と「今日の流れ」
    private func footer(slots: [Slot], current: String?, fixed: Bool) -> some View {
        HStack(spacing: 6) {
            if slots.count > 1 {
                Button { withAnimation { advance(slots.map(\.id)) } } label: {
                    HStack(spacing: 5) {
                        ForEach(slots) { s in
                            Capsule().fill(s.id == current ? Color.primary.opacity(0.7) : Color.secondary.opacity(0.3))
                                .frame(width: s.id == current ? 14 : 5, height: 5)
                        }
                    }
                    .frame(minHeight: 28).contentShape(Rectangle())
                    .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: current)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(slots.count)件中 \((slots.firstIndex { $0.id == current } ?? 0) + 1)件目")
                .accessibilityHint("押すと次の1件を出します")
                .accessibilityAdjustableAction { _ in advance(slots.map(\.id)) }
            }
            Spacer(minLength: 0)
            if !folded {
                Button { showFlow.toggle() } label: {
                    Label("今日の流れ", systemImage: showFlow ? "chevron.up" : "chart.bar.xaxis")
                        .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        .frame(minHeight: 28).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(showFlow ? "今日の流れを閉じる" : "今日の流れを開く")
            }
        }
    }

    // MARK: 候補

    struct Slot: Identifiable {
        enum Kind { case now, bring, checkpoint, tasks, morning }
        var id: String
        var kind: Kind
        /// 止めて出す（実行中のもの）
        var pinned = false
        var next: NextAction?
        var title = ""
        var detail = ""
        var count = 0
        var total = 0
        /// 持ち物：出発の時刻
        var leave = ""
        var at: EpochMs?
        var cp: Checkpoint?
    }

    /// 候補の覚え（畳む・5秒ごとの入れ替えでは中身が変わらないので、同じ時刻・同じデータの間は使い回す）
    private final class SlotMemo { var revision = -1; var now: EpochMs = -1; var slots: [Slot] = [] }
    @State private var slotMemo = SlotMemo()
    private func candidates() -> [Slot] {
        // 使い回す回も、変わったら描き直せるように、もとのデータは見張っておく
        _ = (model.tasks, model.events, model.settings, model.belongingsCatalog, model.departureRevision)
        if slotMemo.revision != model.dataRevision || slotMemo.now != now {
            slotMemo.slots = makeCandidates()
            slotMemo.revision = model.dataRevision; slotMemo.now = now
        }
        return slotMemo.slots
    }

    /// 出す候補（同じ日・同じ表示対象で判定。済み・取り消し・削除は入れない）
    private func makeCandidates() -> [Slot] {
        let d0 = model.time.startOfDay(now)
        let events = model.myEvents(from: d0, to: model.time.addDays(d0, 2))
        let next = nextAction(events: events, tasks: model.listTasks.filter { !$0.isCancelled }, now: now, time: model.time)
        // 朝の準備の最中：それだけを止めて出す
        if let run = model.morning.active {
            let f = model.morning.forecast(run: run, now: now)
            return [Slot(id: "morning:\(run.id)", kind: .morning, pinned: true, title: run.current?.name ?? "朝",
                         detail: "朝 \(min(run.index + 1, run.steps.count))/\(run.steps.count)" + (f.estimatedFinishAt.map { "・\(model.hm($0))ごろ終了見込み" } ?? ""))]
        }
        let nowKey = next.kind == .free ? "free" : (next.taskId ?? next.eventId ?? next.title)
        var out = [Slot(id: "now:\(nowKey)", kind: .now, pinned: next.kind == .continue, next: next)]
        // 実行中のタスク：入れ替えない
        if next.kind == .continue { return out }
        let ctx = model.belongingsContext(for: now)
        let left = model.belongingsItems(for: ctx).filter { !$0.done }
        // 朝を始める時刻までは、持ち物は「朝」の中で確認する（2つ並べない）。過ぎても始めていなければ、出発までに気づけるよう出す
        let beforeMorning = !model.morningStarted(on: d0) && (model.scheduledMorningPlan(on: d0).map { $0.start > now } ?? false)
        if !left.isEmpty, !beforeMorning {
            out.append(Slot(id: "bring:\(ctx.id)", kind: .bring, title: ctx.title,
                            detail: left.prefix(3).map(\.name).joined(separator: "・") + (left.count > 3 ? " ほか\(left.count - 3)" : ""),
                            count: left.count, leave: leaveText(d0)))
        }
        if let cp = model.checkpoints(on: d0).filter({ $0.at > now }).min(by: { $0.at < $1.at }) {
            out.append(Slot(id: "cp:\(cp.id)", kind: .checkpoint, title: cp.title.isEmpty ? "チェックポイント" : cp.title, at: cp.at, cp: cp))
        }
        let tasks = tasksForDay(model.listTasks, day: d0, time: model.time).filter { !$0.isCancelled }
        if !tasks.isEmpty {
            // 次にやること（同じタスク）と重ねて出さないよう、残りが2件以上か、全部済んだときだけ
            let done = tasks.filter(\.isDone).count
            if tasks.count - done != 1 || next.taskId == nil {
                out.append(Slot(id: "tasks:\(d0)", kind: .tasks, count: done, total: tasks.count))
            }
        }
        return out
    }

    /// 出発の時刻の覚え（朝の計画は重いので、データが変わったときだけ計算する）
    private final class LeaveMemo { var revision = -1; var day: EpochMs = -1; var at: EpochMs? }
    @State private var leaveMemo = LeaveMemo()
    private func leaveText(_ day: EpochMs) -> String {
        if leaveMemo.revision != model.dataRevision || leaveMemo.day != day {
            let plan = model.scheduledMorningPlan(on: day)
            leaveMemo.at = plan?.departs == true ? plan?.leaveAt : nil
            leaveMemo.revision = model.dataRevision; leaveMemo.day = day
        }
        return leaveMemo.at.flatMap { $0 > now ? "\(model.hm($0))に出発" : nil } ?? ""
    }

    @ViewBuilder
    private func slotView(_ slot: Slot, on: Bool) -> some View {
        switch slot.kind {
        case .now:
            if let next = slot.next {
                NowCard(next: next, now: now, occurrences: model.myEvents(from: model.time.startOfDay(now), to: model.time.addDays(model.time.startOfDay(now), 2)), compact: true)
            }
        case .morning:
            row(symbol: "sunrise.fill", tint: .orange, caption: "朝", title: slot.title, detail: slot.detail, action: "続ける") {
                router.openTasks(.morningRun)
            }
        case .bring:
            bringCard(slot)
        case .checkpoint:
            row(symbol: "diamond.fill", tint: .orange, caption: "次のチェックポイント", title: slot.title,
                detail: slot.at.map { "\(model.hm($0))" } ?? "", action: "開く") {
                if let cp = slot.cp { router.open(.checkpoint(cp)) }
            }
        case .tasks:
            let all = slot.count == slot.total
            row(symbol: all ? "checkmark.circle.fill" : "checklist", tint: all ? .green : .blue, caption: "今日のタスク",
                title: all ? "すべて済みました" : "\(slot.total - slot.count)件のこり", detail: "\(slot.count)/\(slot.total) 済み", action: "一覧") {
                router.openTaskFilter("今日")
            }
        }
    }

    /// 持ち物：あと何個・何を・いつ出るか。押すと持ち物センター
    private func bringCard(_ slot: Slot) -> some View {
        Button { router.openTasks(.belongings) } label: {
            HStack(spacing: 12) {
                Image(systemName: "bag.fill").font(.body.weight(.semibold)).foregroundStyle(Color.brown)
                    .frame(width: 40, height: 40)
                    .background(Color(.tertiarySystemFill), in: Circle())
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text("持ち物").foregroundStyle(.primary)
                        Text("あと\(slot.count)個").foregroundStyle(Color.brown).monospacedDigit().contentTransition(.numericText())
                    }
                    .font(.subheadline.weight(.semibold)).lineLimit(1)
                    Text(slot.detail).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                    if !slot.leave.isEmpty {
                        Text(slot.leave).font(.caption).foregroundStyle(.secondary).lineLimit(1).monospacedDigit()
                    }
                }
                Spacer(minLength: 0)
                Text("確認する").font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                    .padding(.horizontal, 14).frame(height: 34)
                    .background(Color.accentColor, in: Capsule())
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .accessibilityElement(children: .combine)
    }

    /// 1件の形（印・小見出し・名前・補足・ボタン）。同じ対象の情報だけを1組にする
    private func row(symbol: String, tint: Color, caption: String, title: String, detail: String, action: String,
                     perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            HStack(spacing: 10) {
                Image(systemName: symbol).font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                    .frame(width: 34, height: 34)
                    .background(tint, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                VStack(alignment: .leading, spacing: 0) {
                    Text(caption).font(.caption.weight(.bold)).foregroundStyle(tint).lineLimit(1)
                    Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.primary).lineLimit(1)
                    if !detail.isEmpty {
                        Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1).monospacedDigit()
                    }
                }
                Spacer(minLength: 0)
                Text(action).font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                    .padding(.horizontal, 12).frame(height: 32)
                    .background(Capsule().fill(tint))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .accessibilityElement(children: .combine)
        .accessibilityHint("押すと\(action == "一覧" ? "今日のタスク" : title)を開きます")
    }
}

/// 今日の残りの帯（いま〜24時）。予定は塗りの棒、タスクは枠の棒、チェックポイントは◆。
/// はじめて出るとき左から順にのびる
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
        let tasks = model.listTasks.filter { !$0.isDone && ($0.plannedStart.map { $0 < to } ?? false) && ($0.plannedEnd.map { $0 > from } ?? false) }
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
                            .fill(model.occurrenceColor(o))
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
