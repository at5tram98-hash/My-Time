import SwiftUI
import MyTimeCore

/// 1日のようす（ホームと「この日」で共通）。どのカードも、押すとこの中で深く進み、長押しで操作が出る。
/// 並びは HomeLayout（長押し › カードの並び）。中身は 1分ごとに1回だけ計算した DayBoard を読むだけ
struct DayBriefContent: View {
    var day: EpochMs
    var active = true
    /// ホームだけ：My Work の入口も並べる
    var home = false
    /// 1分ごとに変わる値。渡さないと、中身が同じと見なされて描き直されない
    var tick = Date.distantPast
    @Environment(AppModel.self) private var model
    @AppStorage(HomePrefs.cards) private var raw = ""
    /// 長押しで身支度の長さを変えたら、すぐ計算し直す
    @AppStorage(HomePrefs.outPrep) private var prep = HomePrefs.outPrepDefault

    var body: some View {
        let _ = (tick, prep)
        let now = model.now
        let board = model.dayBoard(day, now: now, active: active)
        let shown = HomeLayout(raw: raw).visible(HomeCard.defaults, available: available(board))
        // 「いますること」と「今日の流れ」が続いているときは、立体と1枚にする
        let joined = shown.firstIndex(of: HomeCard.focus.rawValue).map { i in shown.firstIndex(of: HomeCard.route.rawValue).map { abs($0 - i) == 1 } ?? false } ?? false
        VStack(spacing: 14) {
            ForEach(rows(shown), id: \.first) { row in
                if row.count == 2 {
                    HStack(alignment: .top, spacing: 14) { ForEach(row, id: \.self) { card($0, board, now, wide: false) } }
                        .fixedSize(horizontal: false, vertical: true)
                } else if let id = row.first, !(joined && id == HomeCard.focus.rawValue) { card(id, board, now, wide: true, joined: joined) }
            }
            if shown.isEmpty { AllHiddenCard() }
        }
        .environment(\.homeShown, shown)
    }

    /// 中身のあるカードだけ
    private func available(_ board: DayBoard) -> Set<String> {
        let b = board.brief
        var out: [HomeCard] = [.focus, .route, .free, .items]
        // 大きく出しているものと同じ予定で、出発も無ければ、残り時間を重ねて出さない
        if board.moving != nil { out.append(.leave) } else if let t = board.leave, let next = b.next, t.departs || (next.ref != b.focus.ref && board.transit == nil) { out.append(.leave) }
        if !board.groups.isEmpty { out.append(.remind) }
        if b.recap?.leftIds.isEmpty == false { out.append(.leftover) }
        if b.phase != .past { out.append(.meals) }
        if b.prep != nil { out.append(.prep) }
        if !board.shifts.isEmpty || (!model.employers.isEmpty && b.phase == .today) { out.append(.work) }
        if !board.advice.isEmpty { out.append(.advice) }
        if home { out.append(.mywork) }
        return Set(out.map(\.rawValue))
    }

    /// 小さなカードが続くときは、横に2つ並べる
    private func rows(_ ids: [String]) -> [[String]] {
        var out: [[String]] = []
        for id in ids {
            let half = HomeCard(rawValue: id)?.half == true
            if half, let last = out.last, last.count == 1, HomeCard(rawValue: last[0])?.half == true { out[out.count - 1].append(id) } else { out.append([id]) }
        }
        return out
    }

    @ViewBuilder
    private func card(_ id: String, _ board: DayBoard, _ now: EpochMs, wide: Bool, joined: Bool = false) -> some View {
        switch HomeCard(rawValue: id) {
        case .focus: if !joined { FocusCard(board: board, now: now) }
        case .route: RouteCard(board: board, now: now, joined: joined)
        case .leave: if let trip = board.moving { TripCard(board: board, trip: trip, now: now) } else if let t = board.leave, let next = board.brief.next { LeaveCard(board: board, timeline: t, next: next, now: now) }
        case .remind: ReminderCard(board: board)
        case .leftover: LeftoverCard(ids: board.brief.recap?.leftIds ?? [], day: board.brief.day)
        case .free: FreeTimeCard(board: board, now: now)
        case .meals: MealCard(board: board)
        case .prep: PrepCard(board: board)
        case .work: WorkCard(board: board, wide: wide)
        case .items: ItemsCard(board: board, wide: wide)
        case .advice: AdviceCard(items: board.advice, day: board.brief.day)
        case .mywork: MyWorkShortcuts().homeCard(.mywork) { EmptyView() }
        case nil: EmptyView()
        }
    }
}

/// すべてのカードを消したとき
private struct AllHiddenCard: View {
    @Environment(HomeNavigator.self) private var nav
    var body: some View {
        Button { nav.go(.layout) } label: {
            Label("カードを選ぶ", systemImage: "rectangle.grid.1x2").font(.headline)
                .frame(maxWidth: .infinity, minHeight: 80).card(radius: 22)
        }
        .buttonStyle(PressableStyle())
    }
}

// MARK: - いますること

struct FocusCard: View {
    var board: DayBoard
    var now: EpochMs
    /// ほかのカードの中に置くとき（下地と長押しは、置いた側のもの）
    var bare = false
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(HomeNavigator.self) private var nav
    @State private var feedback = 0

    /// 朝・夜・清掃の最中は、その続きを出す
    private struct Routine { var label: String; var title: String; var done: Int; var total: Int; var symbol: String; var tint: Color; var route: TasksRoute }
    private var routine: Routine? {
        guard board.brief.phase == .today else { return nil }
        if let r = model.morning.active, r.finishedAt == nil {
            return Routine(label: "朝", title: r.current?.name ?? "朝", done: min(r.index, r.steps.count), total: r.steps.count, symbol: "sunrise.fill", tint: .orange, route: .morningRun)
        }
        if let r = model.night.active {
            return Routine(label: "実行中", title: "夜の準備", done: r.doneCount, total: r.steps.count, symbol: "moon.stars.fill", tint: .indigo, route: .nightRun)
        }
        if model.cleaning.active != nil {
            return Routine(label: "実行中", title: "清掃", done: 0, total: 0, symbol: "bubbles.and.sparkles.fill", tint: .teal, route: .cleaningRun)
        }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let r = routine {
                row(label: r.label, symbol: r.symbol, tint: r.tint, title: r.title, detail: r.total > 0 ? "\(r.done)/\(r.total)" : nil) {
                    if r.total > 0 {
                        RingGauge(value: Double(r.done) / Double(r.total), tint: r.tint, size: 84, line: 9) {
                            Text("\(r.total - r.done)").font(.system(size: 26, weight: .bold, design: .rounded)).monospacedDigit()
                        }
                    } else { disc(r.symbol, r.tint) }
                }
                action("続ける", "arrow.right", r.tint) { router.closeAll(); router.openTasks(r.route) }
            } else if let t = board.transit {
                trip(t)
            } else {
                let f = board.brief.focus
                if let ref = f.ref {
                    Button { nav.go(.item(board.brief.day, ref)) } label: { summary(f) }
                        .buttonStyle(PressableStyle())
                        .accessibilityIdentifier(isEvent(f) ? "dash.event" : "dash.focus")
                } else {
                    Button { nav.go(.route(board.brief.day)) } label: { summary(f) }.buttonStyle(PressableStyle())
                }
                button(f)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .sensoryFeedback(.success, trigger: feedback)
        .modifier(Shell(bare: bare) {
            if routine == nil, let t = board.transit { TripMenu(trip: t, model: model, router: router) }
            else if routine == nil, let ref = board.brief.focus.ref { RefMenu(ref: ref, model: model, router: router) }
        })
    }

    private struct Shell<Items: View>: ViewModifier {
        var bare: Bool
        @ViewBuilder var items: Items
        func body(content: Content) -> some View { if bare { content } else { content.card(radius: 24).homeCard(.focus) { items } } }
    }

    /// 移動中・着いて待っている間
    @ViewBuilder
    private func trip(_ t: DashboardBrief.Transit) -> some View {
        let moving = t.phase == .moving
        let left = moving ? t.minutesLeft(at: now) : Int((t.start - now + MINUTE - 1) / MINUTE)
        Button { nav.go(moving ? .leave(board.brief.day, t.ref) : .item(board.brief.day, t.ref)) } label: {
            row(label: moving ? (t.returning ? "帰り道" : "移動中") : "着きました", symbol: moving ? t.mode(at: now).symbol : "checkmark.circle.fill", tint: moving ? .blue : .green,
                title: moving ? "\(t.to)へ" : t.title, detail: moving ? "\(model.hm(t.arriveAt))に着く予定" + (t.late > 0 ? "・\(t.late)分遅れ" : "") : "\(model.hm(t.start))から") {
                RingGauge(value: moving ? 1 - t.share(at: now) : Double(left) / 60, tint: moving ? .blue : .green, size: 84, line: 9) { RingTime(minutes: left, size: 84) }
            }
        }
        .buttonStyle(PressableStyle())
        .accessibilityIdentifier("dash.trip")
        if moving {
            action(t.returning ? "家に着いた" : "着いた", "checkmark", .blue) { withAnimation(Motion.value) { model.tripArrived(t.key) }; feedback += 1 }
        }
    }

    private func isEvent(_ f: DashboardBrief.Focus) -> Bool { if case .event? = f.ref { return true }; return false }

    /// 左に題名と1行、右に図
    private func row<G: View>(label: String, symbol: String, tint: Color, title: String, detail: String?, @ViewBuilder figure: () -> G) -> some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Label(label, systemImage: symbol).font(.subheadline.weight(.semibold)).foregroundStyle(tint).labelStyle(CompactLabel())
                Text(title).font(.title2.weight(.bold)).foregroundStyle(Color.primary).lineLimit(2).minimumScaleFactor(0.85)
                    .fixedSize(horizontal: false, vertical: true)
                if let detail { Text(detail).font(.subheadline).foregroundStyle(.secondary).monospacedDigit().lineLimit(1) }
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            figure()
        }
        .contentShape(Rectangle())
    }

    private func disc(_ symbol: String, _ tint: Color) -> some View {
        Image(systemName: symbol).font(.system(size: 30, weight: .semibold)).foregroundStyle(tint)
            .frame(width: 84, height: 84).background(tint.opacity(0.13), in: Circle())
    }

    private func summary(_ f: DashboardBrief.Focus) -> some View {
        let look = lookOf(f)
        return row(label: look.label, symbol: look.symbol, tint: look.tint, title: f.title, detail: quiet(f) ? f.at.map { "\(model.hm($0))まで" } ?? f.detail : f.detail) {
            if let ring = ringOf(f) {
                RingGauge(value: ring.share, tint: look.tint, size: 84, line: 9) { RingTime(minutes: ring.minutes, size: 84) }
            } else if !bare { disc(look.symbol, look.tint) }
        }
    }

    private func lookOf(_ f: DashboardBrief.Focus) -> (label: String, symbol: String, tint: Color) {
        let today = board.brief.phase == .today
        switch f.kind {
        case .running:
            // していることの名前で（「休憩中」「課題中」）
            if case .task(let id)? = f.ref, let t = model.tasks.first(where: { $0.id == id }) { return (t.runStyle.doing, t.specType.map { model.specSymbol($0) } ?? "timer", t.specType.map { model.specTint($0) } ?? .green) }
            return ("実行中", "timer", .green)
        case .resume: return ("途中のタスク", "pause.fill", .orange)
        case .start: return ("いますること", "play.fill", .blue)
        case .leave: return ("出発", "figure.walk", .orange)
        case .ongoing:
            if case .event(let id)? = f.ref, let o = board.events.first(where: { $0.id == id }), let spec = o.event.specType { return (o.event.runStyle.doing, model.specSymbol(spec), model.occurrenceColor(o)) }
            return ("いまの予定", "calendar", .indigo)
        case .suggest: return (today ? "いまできること" : "この日にできること", "lightbulb.fill", .blue)
        case .upcoming: return today ? ("次にすること", "clock.fill", .blue) : ("この日のはじまり", "sunrise.fill", .orange)
        case .rest: return (today ? "いま" : "この日", "cup.and.saucer.fill", .teal)
        case .recap: return ("この日のまとめ", "checkmark.seal.fill", .green)
        }
    }

    /// 休憩・食事などは、残りを数えない
    private func quiet(_ f: DashboardBrief.Focus) -> Bool {
        switch (f.kind, f.ref) {
        case (.running, .task(let id)?): return model.tasks.first { $0.id == id }?.runStyle.clock == .quiet
        case (.ongoing, .event(let id)?): return board.events.first { $0.id == id }.map { $0.event.specType != nil && $0.event.runStyle.clock == .quiet } ?? false
        default: return false
        }
    }

    /// 輪：最中のものは残りの割合、これからのものは最後の1時間で減っていく
    private func ringOf(_ f: DashboardBrief.Focus) -> (minutes: Int, share: Double)? {
        guard board.brief.phase == .today, let at = f.at, at > now else { return nil }
        let left = Int((at - now + MINUTE - 1) / MINUTE)
        if quiet(f) { return nil }
        switch f.kind {
        case .leave, .upcoming, .start: return (left, Double(left) / 60)
        case .ongoing, .running:
            var start: EpochMs?
            switch f.ref {
            case .event(let id)?: start = board.events.first { $0.id == id }?.start
            case .task(let id)?: start = model.tasks.first { $0.id == id }.flatMap { $0.actualStart ?? $0.plannedStart }
            case nil: break
            }
            guard let start, at > start else { return (left, 1) }
            return (left, Double(at - now) / Double(at - start))
        case .resume, .suggest, .rest, .recap: return nil
        }
    }

    /// 大事な操作を1つだけ。ほかは長押し
    @ViewBuilder
    private func button(_ f: DashboardBrief.Focus) -> some View {
        let task: MTTask? = { if case .task(let id)? = f.ref { return model.tasks.first { $0.id == id } }; return nil }()
        switch f.kind {
        case .running:
            if let task { action(task.runStyle.finish, "checkmark", .green, soft: quiet(f)) { withAnimation(Motion.value) { model.finishTask(task.id) }; feedback += 1 } }
        case .start, .resume:
            if let task {
                if task.kind == .check { action("確認した", "checkmark", .blue) { withAnimation(Motion.value) { model.completeTask(task.id) }; feedback += 1 } }
                else { action(f.kind == .resume ? "再開" : "開始", "play.fill", .blue) { model.startTask(task, router: router) } }
            }
        case .suggest:
            if let task {
                if board.brief.phase == .today { action("開始", "play.fill", .blue) { model.startTask(task, router: router) } }
                else { action("この日に入れる", "calendar.badge.plus", .blue) { withAnimation(Motion.value) { model.placeTask(task.id, in: board.brief.slots) } } }
            }
        case .leave:
            if case .event(let id)? = f.ref { action("出発した", "figure.walk", .orange) { withAnimation(Motion.value) { model.tripLeft(id) }; feedback += 1 } }
        case .upcoming, .ongoing, .rest, .recap: EmptyView()
        }
    }

    private func action(_ title: String, _ symbol: String, _ tint: Color, soft: Bool = false, run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Label(title, systemImage: symbol).font(.body.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
                .foregroundStyle(soft ? tint.deepened : tint == .orange ? Color.white : tint.inkOnFill)
                .frame(maxWidth: .infinity, minHeight: 46)
                .background(soft ? tint.opacity(0.14) : tint == .orange ? Color.orangeFill : tint, in: Capsule())
        }
        .buttonStyle(PressableStyle())
    }
}

// MARK: - AI の助言

private struct AdviceCard: View {
    var items: [AIAdvice]
    var day: EpochMs
    @Environment(AppModel.self) private var model
    @Environment(HomeNavigator.self) private var nav

    var body: some View {
        Button { nav.go(.advice(day)) } label: {
            VStack(alignment: .leading, spacing: 8) {
                HomeCardHead(.advice, value: items.count > 1 ? "\(items.count)" : nil)
                if let a = items.first {
                    Text(a.title).font(.body.weight(.semibold)).foregroundStyle(Color.primary).lineLimit(2).multilineTextAlignment(.leading)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .card(radius: 22)
        }
        .buttonStyle(PressableStyle())
        .homeCard(.advice) {
            if let a = items.first {
                Button("この助言を閉じる", systemImage: "xmark") { withAnimation(.snappy) { _ = model.perform { try model.repo.dismissAdvice(a.id) } } }
            }
        }
    }
}

// MARK: - 忘れそうなこと

extension DashboardBrief.Reminder.Kind {
    var symbol: String {
        switch self {
        case .overlap: return "square.on.square"
        case .belongings: return "bag.fill"
        case .late: return "clock.badge.exclamationmark.fill"
        case .deadline: return "flag.fill"
        case .note: return "note.text"
        case .unassigned: return "tray.fill"
        }
    }
    var tint: Color {
        switch self {
        case .overlap, .late: return .red
        case .belongings: return .brown
        case .deadline: return .orange
        case .note: return .blue
        case .unassigned: return .indigo
        }
    }
    var label: String {
        switch self {
        case .overlap: return "重なり"
        case .belongings: return "持ち物"
        case .late: return "やり残し"
        case .deadline: return "締切"
        case .note: return "メモ"
        case .unassigned: return "日時未定"
        }
    }
}

/// 種類ごとの記号と数のタイル。押すとその一覧で、その場で片づけられる
private struct ReminderCard: View {
    var board: DayBoard
    @Environment(AppModel.self) private var model
    @Environment(HomeNavigator.self) private var nav
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 10), count: 3)

    var body: some View {
        let day = board.brief.day
        VStack(spacing: 12) {
            Button { nav.go(.remind(day, nil)) } label: { HomeCardHead(.remind) }.buttonStyle(.plain)
            LazyVGrid(columns: columns, spacing: 10) {
                ForEach(board.groups) { g in
                    Button { nav.go(.remind(day, g.kind)) } label: { tile(g) }
                        .buttonStyle(PressableStyle())
                        .contextMenu { menu(g) }
                        .accessibilityIdentifier("home.remind.\(g.kind.rawValue)")
                }
            }
        }
        .padding(16)
        .card(radius: 22)
        .homeCard(.remind) { Button("すべて見る", systemImage: "list.bullet") { nav.go(.remind(day, nil)) } }
    }

    private func tile(_ g: DashboardBrief.ReminderGroup) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                Image(systemName: g.kind.symbol).font(.system(size: 17, weight: .semibold)).foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .background(g.kind.tint.gradient, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                Spacer(minLength: 0)
                Text("\(g.count)").font(.system(.title, design: .rounded).weight(.bold)).monospacedDigit().foregroundStyle(Color.primary)
                    .lineLimit(1).minimumScaleFactor(0.6).contentTransition(.numericText())
            }
            Text(g.kind.label).font(.footnote.weight(.semibold)).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(g.kind.tint.opacity(0.1), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    @ViewBuilder
    private func menu(_ g: DashboardBrief.ReminderGroup) -> some View {
        Button("\(g.kind.label)を見る", systemImage: "list.bullet") { nav.go(.remind(board.brief.day, g.kind)) }
        if g.kind == .late {
            Button("すべて今日へ", systemImage: "sun.max") { withAnimation(Motion.value) { model.moveToToday(g.taskIds) } }
        }
    }
}

extension DashboardBrief.ReminderGroup {
    var taskIds: [String] {
        items.flatMap { $0.refs.isEmpty ? [$0.ref].compactMap { $0 } : $0.refs }.compactMap { if case .task(let id) = $0 { return id }; return nil }
    }
}

/// 過ぎた日に終わらなかったタスク
private struct LeftoverCard: View {
    var ids: [String]
    var day: EpochMs
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(HomeNavigator.self) private var nav

    var body: some View {
        let tasks = ids.compactMap { id in model.tasks.first { $0.id == id } }
        VStack(alignment: .leading, spacing: 10) {
            HomeCardHead(.leftover, value: "\(tasks.count)", chevron: false)
            ForEach(tasks.prefix(4), id: \.id) { t in
                Button { nav.go(.item(day, .task(t.id))) } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "circle").foregroundStyle(.secondary)
                        Text(MorningMerge.title(t.title)).foregroundStyle(Color.primary).lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .frame(minHeight: 40).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .contextMenu { RefMenu(ref: .task(t.id), model: model, router: router) }
            }
            Button { withAnimation(.snappy) { model.moveToToday(tasks.map(\.id)) } } label: {
                Text("今日へ移す").font(.body.weight(.semibold)).foregroundStyle(.blue)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(Color.blue.opacity(0.13), in: Capsule())
            }
            .buttonStyle(PressableStyle())
        }
        .padding(16)
        .card(radius: 22)
        .homeCard(.leftover) { EmptyView() }
    }
}

// MARK: - 空き時間

private struct FreeTimeCard: View {
    var board: DayBoard
    var now: EpochMs
    @Environment(AppModel.self) private var model
    @Environment(HomeNavigator.self) private var nav

    var body: some View {
        let b = board.brief
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: HomeCard.free.symbol).font(.footnote.weight(.bold)).foregroundStyle(.teal)
                Text(b.phase == .past ? "使った時間" : "空き時間").font(.subheadline.weight(.semibold)).foregroundStyle(.teal)
                Spacer(minLength: 8)
                Button { nav.go(.time(b.day)) } label: {
                    HStack(spacing: 6) {
                        Text(durationLabel(b.phase == .past ? b.load.busyMinutes : b.freeMinutes))
                            .font(.system(.title2, design: .rounded).weight(.bold)).monospacedDigit().foregroundStyle(Color.primary)
                            .contentTransition(.numericText())
                        Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                    }
                    .frame(minHeight: 32).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("dash.time")
            }
            DayLoadBar(spans: b.load.spans, day: b.day, now: b.phase == .today ? now : nil, height: 20)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(radius: 22)
        .contentShape(Rectangle())
        .onTapGesture { nav.go(.time(b.day)) }
        .homeCard(.free) { FreeMenu(board: board, model: model, nav: nav) }
    }
}

/// 空き時間の長押し：次の空きに入るものを、その場で入れる
private struct FreeMenu: View {
    var board: DayBoard
    var model: AppModel
    var nav: HomeNavigator

    var body: some View {
        ForEach(board.brief.fits.filter { $0.kind == .task }) { f in
            Button("\(model.hm(f.start)) に「\(f.title)」", systemImage: "plus") { withAnimation(Motion.value) { model.putInSlot(f) } }
        }
        Button("空き時間を見る", systemImage: "hourglass") { nav.go(.time(board.brief.day)) }
    }
}

/// 空き時間に入るもの1つ。右のボタンでその時刻に入れる（清掃は清掃の画面へ）
struct FitRow: View {
    var fit: DashboardBrief.Fit
    var day: EpochMs
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(HomeNavigator.self) private var nav

    var body: some View {
        HStack(spacing: 12) {
            Button {
                if let ref = fit.ref { nav.go(.item(day, ref)) } else { openCleaning() }
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(fit.title).foregroundStyle(Color.primary).lineLimit(1)
                    Text("\(model.hm(fit.start))から約\(fit.minutes)分" + (fit.reason.map { "・\($0)" } ?? ""))
                        .font(.subheadline).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button {
                if fit.kind == .task { withAnimation(.snappy) { model.putInSlot(fit) } } else { openCleaning() }
            } label: {
                Text(fit.kind == .task ? "入れる" : "開く").font(.subheadline.weight(.semibold)).foregroundStyle(.blue)
                    .padding(.horizontal, 14).frame(minHeight: 34)
                    .background(Color.blue.opacity(0.13), in: Capsule())
            }
            .buttonStyle(PressableStyle())
        }
        .frame(minHeight: 44)
    }

    private func openCleaning() { router.closeAll(); router.openTasks(.cleaning) }
}

/// 6時から24時までの帯。使っている時間だけを塗る。今日は過ぎた分をうすく、いまを線で
struct DayLoadBar: View {
    var spans: [TimeSlot]
    var day: EpochMs
    var now: EpochMs?
    var height: CGFloat = 14
    @Environment(AppModel.self) private var model

    var body: some View {
        let from = model.time.at(day: day, hour: 6), to = model.time.addDays(day, 1)
        VStack(spacing: 4) {
            Canvas { ctx, size in
                let w = size.width, h = size.height, whole = Double(max(1, to - from))
                func x(_ t: EpochMs) -> CGFloat { CGFloat(Double(min(max(t, from), to) - from) / whole) * w }
                ctx.clip(to: Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: h / 2))
                ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(.tertiarySystemFill)))
                for s in spans where s.end > from {
                    let past = now.map { s.end <= $0 } ?? false
                    ctx.fill(Path(CGRect(x: x(s.start), y: 0, width: max(2, x(s.end) - x(s.start)), height: h)), with: .color(Color.blue.opacity(past ? 0.35 : 0.85)))
                }
                if let now, now > from { ctx.fill(Path(CGRect(x: x(now) - 1, y: 0, width: 2, height: h)), with: .color(.red)) }
            }
            .frame(height: height)
            HStack { Text("6"); Spacer(); Text("12"); Spacer(); Text("18"); Spacer(); Text("24時") }
                .font(.caption2).foregroundStyle(.secondary).monospacedDigit()
        }
    }
}

extension DashboardBrief.Load.Level {
    var tint: Color {
        switch self {
        case .free, .light: return .green
        case .normal: return .blue
        case .busy: return .orange
        case .heavy: return .red
        }
    }
}

// MARK: - 夜から朝

/// 寝る前から朝の出発までの帯。眠る所を濃く、朝へ向かって明るく
struct NightStrip: View {
    var band: DashboardBrief.NightBand
    var height: CGFloat = 26

    var body: some View {
        Canvas { ctx, size in
            let w = size.width, h = size.height
            func x(_ t: EpochMs) -> CGFloat { CGFloat(band.position(t)) * w }
            ctx.clip(to: Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: h / 2))
            let whole = Path(CGRect(origin: .zero, size: size))
            let dawn = band.wake.map(band.position) ?? 0.75
            ctx.fill(whole, with: .linearGradient(Gradient(stops: [
                .init(color: Color.indigo.opacity(0.45), location: 0),
                .init(color: Color.indigo.opacity(0.45), location: max(0, dawn - 0.12)),
                .init(color: Color.orange.opacity(0.55), location: min(1, dawn + 0.06)),
                .init(color: Color.yellow.opacity(0.4), location: 1),
            ]), startPoint: .zero, endPoint: CGPoint(x: w, y: 0)))
            if let bed = band.bed, let wake = band.wake {
                ctx.fill(Path(roundedRect: CGRect(x: x(bed), y: 0, width: max(2, x(wake) - x(bed)), height: h), cornerRadius: h / 2), with: .color(.indigo))
                var zz = ctx.resolve(Text(Image(systemName: "bed.double.fill")).font(.system(size: h * 0.5, weight: .semibold)))
                zz.shading = .color(.white)
                ctx.draw(zz, at: CGPoint(x: (x(bed) + x(wake)) / 2, y: h / 2))
            }
            for t in [band.leave, band.first].compactMap({ $0 }) {
                ctx.fill(Path(CGRect(x: min(w - 3, x(t)), y: 0, width: 3, height: h)), with: .color(t == band.leave ? Color.orangeFill : Color.blue))
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

/// 帯の下の、記号と時刻（寝る・起きる・出発か最初の予定）
struct NightTimes: View {
    var band: DashboardBrief.NightBand
    var shortNight: Bool
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 8) {
            if let bed = band.bed { mark("bed.double.fill", .indigo, bed, tint: shortNight ? .orange : .primary); Spacer(minLength: 0) }
            if let wake = band.wake { mark("alarm.fill", .orange, wake); Spacer(minLength: 0) }
            if let leave = band.leave { mark("figure.walk", .orange, leave) } else if let first = band.first { mark("calendar", .blue, first) }
        }
    }

    private func mark(_ symbol: String, _ color: Color, _ at: EpochMs, tint: Color = .primary) -> some View {
        HStack(spacing: 5) {
            Image(systemName: symbol).font(.footnote.weight(.semibold)).foregroundStyle(color)
            Text(model.hm(at)).font(.system(.title3, design: .rounded).weight(.semibold)).monospacedDigit().foregroundStyle(tint)
        }
        .lineLimit(1)
    }
}

private struct PrepCard: View {
    var board: DayBoard
    @Environment(Router.self) private var router
    @Environment(HomeNavigator.self) private var nav

    var body: some View {
        let day = board.brief.day, today = board.brief.phase == .today
        Button { nav.go(.prep(day)) } label: {
            VStack(alignment: .leading, spacing: 14) {
                HomeCardHead(.prep, title: today ? nil : "朝の準備")
                if let band = board.night {
                    NightStrip(band: band)
                    HStack(spacing: 12) {
                        NightTimes(band: band, shortNight: board.brief.prep?.shortNight == true)
                        if today, board.tomorrowBelongings > 0 { bag }
                    }
                } else {
                    HStack(spacing: 10) {
                        Image(systemName: "moon.zzz.fill").font(.title2).foregroundStyle(.indigo)
                        Text("ゆっくり眠れます").font(.headline).foregroundStyle(Color.primary)
                        Spacer(minLength: 0)
                        if today, board.tomorrowBelongings > 0 { bag }
                    }
                }
            }
            .padding(16)
            .card(radius: 22)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .accessibilityIdentifier("home.prep")
        .homeCard(.prep) {
            Button("朝", systemImage: "sunrise") { router.closeAll(); router.openTasks(.morning) }
            Button("夜の準備", systemImage: "moon.stars") { router.closeAll(); router.openTasks(.night) }
            Button("持ち物", systemImage: "bag") { router.closeAll(); router.openTasks(.belongings) }
        }
    }

    private var bag: some View {
        Label("\(board.tomorrowBelongings)", systemImage: "bag.fill").labelStyle(CompactLabel())
            .font(.subheadline.weight(.bold)).monospacedDigit().foregroundStyle(Color.brown.deepened)
            .padding(.horizontal, 10).frame(minHeight: 30)
            .background(Color.brown.opacity(0.15), in: Capsule())
    }
}

// MARK: - 勤務と給料・予定とタスク（小さなカード）

/// 週ごとの棒。濃い所が終わった勤務、うすい所がこれから
private struct PayBars: View {
    var weeks: [DashboardBrief.PayWeek]

    var body: some View {
        let top = max(1, weeks.map(\.total).max() ?? 1)
        Canvas { ctx, size in
            let n = CGFloat(max(1, weeks.count)), gap: CGFloat = 6, w = (size.width - gap * (n - 1)) / n
            for (i, k) in weeks.enumerated() {
                let x = CGFloat(i) * (w + gap), radius = min(5, w / 2)
                func bar(_ yen: Int) -> Path {
                    let h = max(4, size.height * CGFloat(yen) / CGFloat(top))
                    return Path(roundedRect: CGRect(x: x, y: size.height - h, width: w, height: h), cornerRadius: radius)
                }
                ctx.fill(bar(k.total), with: .color(k.total == 0 ? Color(.tertiarySystemFill) : Color.green.opacity(0.35)))
                if k.done > 0 { ctx.fill(bar(k.done), with: .color(.green)) }
            }
        }
        .accessibilityHidden(true)
    }
}

private struct WorkCard: View {
    var board: DayBoard
    var wide: Bool
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(HomeNavigator.self) private var nav

    var body: some View {
        Button { nav.go(.work(board.brief.day)) } label: {
            VStack(alignment: .leading, spacing: 8) {
                HomeCardHead(.work)
                Text(yen(board.monthPay)).font(.system(.title2, design: .rounded).weight(.bold)).monospacedDigit().foregroundStyle(Color.primary)
                    .lineLimit(1).minimumScaleFactor(0.6).contentTransition(.numericText())
                Spacer(minLength: 0)
                PayBars(weeks: board.payWeeks).frame(height: 54)
                if let s = board.shifts.first {
                    Label("\(model.hm(s.start))〜\(model.hm(s.end))", systemImage: "briefcase.fill").labelStyle(CompactLabel())
                        .font(.footnote.weight(.semibold)).monospacedDigit().foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 166, maxHeight: wide ? nil : .infinity, alignment: .topLeading)
            .card(radius: 22)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .accessibilityIdentifier("home.pay")
        .homeCard(.work) {
            if let s = board.shifts.first { RefMenu(ref: .event(s.id), model: model, router: router) }
            Button("給与の画面", systemImage: "yensign.circle") { router.closeAll(); router.openMore(.payroll) }
        }
    }
}

/// 終わった割合の2重の輪（外がタスク、内が予定）
struct ProgressRings: View {
    var progress: DashboardBrief.Progress
    var size: CGFloat = 92

    var body: some View {
        RingGauge(value: progress.taskShare, tint: .blue, size: size, line: size * 0.115) {
            RingGauge(value: progress.eventShare, tint: .indigo, size: size * 0.7, line: size * 0.115) {
                Image(systemName: progress.tasksTotal > 0 && progress.tasksDone == progress.tasksTotal ? "checkmark" : "checklist")
                    .font(.system(size: size * 0.19, weight: .bold)).foregroundStyle(.blue)
            }
        }
        .accessibilityHidden(true)
    }
}

private struct ItemsCard: View {
    var board: DayBoard
    var wide: Bool
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(HomeNavigator.self) private var nav

    var body: some View {
        let p = board.progress
        Button { nav.go(.items(board.brief.day)) } label: {
            VStack(spacing: 8) {
                HomeCardHead(.items)
                Spacer(minLength: 0)
                ProgressRings(progress: p)
                Spacer(minLength: 0)
                HStack(spacing: 14) {
                    count(p.tasksDone, p.tasksTotal, .blue)
                    count(p.eventsDone, p.eventsTotal, .indigo)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 166, maxHeight: wide ? nil : .infinity)
            .card(radius: 22)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .accessibilityIdentifier("home.items")
        .homeCard(.items) {
            Button("予定を追加", systemImage: "calendar.badge.plus") { add(.event) }
            Button("タスクを追加", systemImage: "checklist") { add(.task) }
        }
    }

    private func count(_ done: Int, _ total: Int, _ tint: Color) -> some View {
        HStack(spacing: 4) {
            Circle().fill(tint).frame(width: 7, height: 7)
            Text("\(done)/\(total)").font(.footnote.weight(.semibold)).monospacedDigit().foregroundStyle(.secondary)
        }
        .lineLimit(1)
    }

    private func add(_ kind: EditorSeed.Kind) {
        let st = model.defaultStart(on: board.brief.day)
        router.open(.editor(EditorSeed(kind: kind, start: st, end: st + HOUR)))
    }
}
