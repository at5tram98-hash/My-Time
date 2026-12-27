import SwiftUI
import MyTimeCore

/// 1日のようす（ホームと「この日」で共通）。
/// 上から：いますること → 次に出るまでの余裕 → AI の助言 → 忘れそうなこと → 空き時間 → 食事・勤務・明日の準備（押すと詳しく）
struct DayBriefContent: View {
    var day: EpochMs
    var active = true
    @Environment(AppModel.self) private var model

    var body: some View {
        let now = model.now
        let board = model.dayBoard(day, now: now, active: active)
        let brief = board.brief
        FocusCard(board: board, now: now)
        // 大きく出しているものと同じ予定なら、重ねて出さない（準備の最中は、出発を下に出す）
        let routine = brief.phase == .today && (model.morning.active.map { $0.finishedAt == nil } ?? false || model.night.active != nil || model.cleaning.active != nil)
        if let next = brief.next, routine || next.ref != brief.focus.ref {
            NextCard(next: next, today: brief.phase == .today, now: now)
        }
        if !board.advice.isEmpty { AdviceCard(items: board.advice) }
        if !brief.reminders.isEmpty { ReminderCard(items: brief.reminders) }
        if let recap = brief.recap, !recap.leftIds.isEmpty { LeftoverCard(ids: recap.leftIds) }
        FreeTimeCard(board: board, now: now)
        DayRowsCard(board: board, now: now)
    }
}

// MARK: - いますること

private struct FocusCard: View {
    var board: DayBoard
    var now: EpochMs
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @State private var feedback = 0

    /// 朝・夜・清掃の最中は、その続きを出す
    private struct Routine { var title: String; var detail: String; var symbol: String; var tint: Color; var route: TasksRoute }
    private var routine: Routine? {
        guard board.brief.phase == .today else { return nil }
        if let r = model.morning.active, r.finishedAt == nil {
            return Routine(title: r.current?.name ?? "朝の準備", detail: "朝の準備 \(min(r.index + 1, r.steps.count))/\(r.steps.count)", symbol: "sunrise.fill", tint: .orange, route: .morningRun)
        }
        if let r = model.night.active {
            return Routine(title: "夜の準備", detail: "\(r.doneCount)/\(r.steps.count) 済み", symbol: "moon.stars.fill", tint: .indigo, route: .nightRun)
        }
        if model.cleaning.active != nil {
            return Routine(title: "清掃", detail: "途中の清掃があります", symbol: "bubbles.and.sparkles.fill", tint: .teal, route: .cleaningRun)
        }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let r = routine {
                heading("実行中", r.symbol, r.tint)
                texts(title: r.title, detail: r.detail, reason: nil)
                action("続ける", "arrow.right", r.tint) { router.closeAll(); router.openTasks(r.route) }
            } else {
                let f = board.brief.focus
                Group {
                    if let route = f.ref?.route {
                        Button { router.open(route) } label: { summary(f) }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier(isEvent(f) ? "dash.event" : "dash.focus")
                    } else { summary(f) }
                }
                buttons(f)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(radius: 24)
        .sensoryFeedback(.success, trigger: feedback)
    }

    private func isEvent(_ f: DashboardBrief.Focus) -> Bool { if case .event? = f.ref { return true }; return false }

    private func summary(_ f: DashboardBrief.Focus) -> some View {
        let look = lookOf(f)
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                heading(look.label, look.symbol, look.tint)
                Spacer(minLength: 8)
                if let left = countdown(f) {
                    Text(left).font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(look.tint)
                        .contentTransition(.numericText())
                }
            }
            texts(title: f.title, detail: f.detail, reason: f.reason)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    private func heading(_ label: String, _ symbol: String, _ tint: Color) -> some View {
        Label(label, systemImage: symbol).font(.subheadline.weight(.semibold)).foregroundStyle(tint).labelStyle(CompactLabel())
    }

    private func texts(title: String, detail: String, reason: String?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.title2.weight(.bold)).foregroundStyle(Color.primary).lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
            Text(detail).font(.body).foregroundStyle(.secondary).monospacedDigit()
            if let reason { Text(reason).font(.subheadline).foregroundStyle(.secondary).monospacedDigit() }
        }
        .multilineTextAlignment(.leading)
    }

    private func lookOf(_ f: DashboardBrief.Focus) -> (label: String, symbol: String, tint: Color) {
        switch f.kind {
        case .running: return ("実行中", "timer", .green)
        case .resume: return ("途中のタスク", "pause.circle.fill", .orange)
        case .start: return ("いますること", "play.circle.fill", .blue)
        case .leave: return ("出発", "figure.walk", .orange)
        case .ongoing: return ("いまの予定", "calendar", .indigo)
        case .suggest: return board.brief.phase == .today ? ("いまできること", "lightbulb.fill", .blue) : ("この日にできること", "lightbulb.fill", .blue)
        case .upcoming: return board.brief.phase == .today ? ("次にすること", "clock.fill", .blue) : ("この日のはじまり", "sunrise.fill", .orange)
        case .rest: return board.brief.phase == .today ? ("いま", "cup.and.saucer.fill", .teal) : ("この日", "cup.and.saucer.fill", .teal)
        case .recap: return ("この日のまとめ", "checkmark.seal.fill", .green)
        }
    }

    private func countdown(_ f: DashboardBrief.Focus) -> String? {
        guard board.brief.phase == .today, let at = f.at else { return nil }
        let m = Int((at - now + MINUTE - 1) / MINUTE)
        switch f.kind {
        case .leave, .upcoming: return m > 0 ? "あと\(lateText(m))" : "時刻です"
        case .ongoing, .running: return m > 0 ? "残り\(lateText(m))" : nil
        case .start: return m > 0 ? "あと\(lateText(m))" : nil
        default: return nil
        }
    }

    @ViewBuilder
    private func buttons(_ f: DashboardBrief.Focus) -> some View {
        let task: MTTask? = { if case .task(let id)? = f.ref { return model.tasks.first { $0.id == id } }; return nil }()
        switch f.kind {
        case .running:
            if let task { action("完了", "checkmark", .green) { model.finishTask(task.id); feedback += 1 } }
        case .start, .resume:
            if let task { action(f.kind == .resume ? "再開" : "開始", "play.fill", .blue) { model.startTask(task, router: router) } }
        case .suggest:
            if let task {
                HStack(spacing: 10) {
                    if board.brief.phase == .today { action("開始", "play.fill", .blue) { model.startTask(task, router: router) } }
                    action("時刻を決める", "calendar.badge.clock", .blue, quiet: board.brief.phase == .today) {
                        router.open(.editor(EditorSeed(kind: .task, taskId: task.id)))
                    }
                }
            }
        case .leave:
            if case .event(let id)? = f.ref, let o = board.events.first(where: { $0.id == id }), let place = AppleMaps.place(of: o.event) {
                action("経路を見る", "map.fill", .orange) { Task { await AppleMaps.openDirections(to: place) } }
            }
        case .upcoming, .ongoing, .rest, .recap: EmptyView()
        }
    }

    private func action(_ title: String, _ symbol: String, _ tint: Color, quiet: Bool = false, run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Label(title, systemImage: symbol).font(.body.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
                .foregroundStyle(quiet ? tint : tint == .orange ? Color.white : tint.inkOnFill)
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(quiet ? tint.opacity(0.13) : tint == .orange ? Color.orangeFill : tint, in: Capsule())
        }
        .buttonStyle(PressableStyle())
    }
}

// MARK: - 次の出発・予定

private struct NextCard: View {
    var next: DashboardBrief.Next
    var today: Bool
    var now: EpochMs
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router

    var body: some View {
        let left = Int((next.deadline - now + MINUTE - 1) / MINUTE)
        let late = today && next.leaveAt != nil && left <= 0
        Button { router.open(next.ref.route) } label: {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(caption(late: late)).font(.subheadline.weight(.semibold)).foregroundStyle(late ? Color.red : Color.secondary)
                    Text(today ? (left > 0 ? lateText(left) : "いま") : model.hm(next.deadline))
                        .font(.system(.title, design: .rounded).weight(.semibold)).monospacedDigit()
                        .foregroundStyle(late ? Color.red : today && left <= 15 ? Color.orange : Color.primary)
                        .contentTransition(.numericText())
                    Text(line).font(.subheadline).foregroundStyle(.secondary).monospacedDigit().lineLimit(2).multilineTextAlignment(.leading)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .card(radius: 20)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .accessibilityIdentifier("dash.event")
    }

    private func caption(late: Bool) -> String {
        if next.leaveAt == nil { return today ? "次の予定まで" : "最初の予定" }
        return late ? "出発の時刻を過ぎています" : today ? "家を出るまで" : "家を出る時刻"
    }

    private var line: String {
        let what = "\(model.hm(next.start)) \(next.title)" + (next.place.map { "・\($0)" } ?? "")
        guard today, let leave = next.leaveAt else { return what }
        return "\(model.hm(leave))に出発 → \(what)"
    }
}

// MARK: - AI の助言

private struct AdviceCard: View {
    var items: [AIAdvice]
    @Environment(AppModel.self) private var model
    @State private var all = false

    var body: some View {
        BriefCard(title: "AI からの助言", symbol: "text.bubble.fill", tint: .purple) {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(all ? items : Array(items.prefix(2))) { a in
                    Group {
                        if let url = a.url {
                            Button { NotificationCenter.default.post(name: .mytimeOpenLink, object: url) } label: { row(a, link: true) }.buttonStyle(.plain)
                        } else { row(a, link: false) }
                    }
                    .contextMenu {
                        Button("この助言を閉じる", systemImage: "xmark") {
                            withAnimation(.snappy) { _ = model.perform { try model.repo.dismissAdvice(a.id) } }
                        }
                    }
                }
                if items.count > 2 { MoreButton(open: $all, hidden: items.count - 2) }
            }
        }
    }

    private func row(_ a: AIAdvice, link: Bool) -> some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(a.title).font(.body.weight(.semibold))
                if !a.body.isEmpty { Text(a.body).font(.subheadline).foregroundStyle(.secondary) }
            }
            .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if link { Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary) }
        }
        .contentShape(Rectangle())
    }
}

// MARK: - 忘れそうなこと

private struct ReminderCard: View {
    var items: [DashboardBrief.Reminder]
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @State private var all = false

    var body: some View {
        BriefCard(title: "忘れそうなこと", symbol: "exclamationmark.bubble.fill", tint: .orange) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(all ? items : Array(items.prefix(3))) { r in
                    Button { open(r) } label: { row(r) }.buttonStyle(.plain)
                }
                if items.count > 3 { MoreButton(open: $all, hidden: items.count - 3).padding(.top, 8) }
            }
        }
    }

    private func row(_ r: DashboardBrief.Reminder) -> some View {
        let look = lookOf(r.kind)
        return HStack(spacing: 12) {
            Image(systemName: look.symbol).font(.body.weight(.medium)).foregroundStyle(look.tint).frame(width: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text(r.title).font(.body).foregroundStyle(Color.primary).lineLimit(2)
                if let d = r.detail, !d.isEmpty { Text(d).font(.subheadline).foregroundStyle(.secondary).lineLimit(1).monospacedDigit() }
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 4)
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
        }
        .frame(minHeight: 52)
        .contentShape(Rectangle())
    }

    private func lookOf(_ k: DashboardBrief.Reminder.Kind) -> (symbol: String, tint: Color) {
        switch k {
        case .overlap: return ("square.on.square", .red)
        case .belongings: return ("bag", .brown)
        case .late: return ("clock.badge.exclamationmark", .red)
        case .deadline: return ("flag", .orange)
        case .note: return ("note.text", .blue)
        case .unassigned: return ("tray", .indigo)
        }
    }

    private func open(_ r: DashboardBrief.Reminder) {
        if let ref = r.ref { router.open(ref.route); return }
        switch r.kind {
        case .belongings: router.closeAll(); router.openTasks(.belongings)
        case .late: router.closeAll(); router.openTaskFilter("期限切れ")
        case .unassigned: router.open(.inbox)
        default: break
        }
    }
}

/// 過ぎた日に終わらなかったタスク
private struct LeftoverCard: View {
    var ids: [String]
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router

    var body: some View {
        let tasks = ids.compactMap { id in model.tasks.first { $0.id == id } }
        if !tasks.isEmpty {
            BriefCard(title: "残っているタスク", symbol: "tray.full.fill", tint: .orange) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(tasks.prefix(5), id: \.id) { t in
                        Button { router.open(.task(t.id)) } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "circle").foregroundStyle(.secondary).frame(width: 26)
                                Text(t.title).foregroundStyle(Color.primary).lineLimit(1)
                                Spacer(minLength: 0)
                                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                            }
                            .frame(minHeight: 44).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    Button { withAnimation(.snappy) { model.moveToToday(tasks.map(\.id)) } } label: {
                        Text(tasks.count == 1 ? "今日へ移す" : "\(tasks.count)件を今日へ移す").font(.body.weight(.semibold)).foregroundStyle(.blue)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(Color.blue.opacity(0.13), in: Capsule())
                    }
                    .buttonStyle(PressableStyle())
                    .padding(.top, 10)
                }
            }
        }
    }
}

// MARK: - 空き時間と負担

private struct FreeTimeCard: View {
    var board: DayBoard
    var now: EpochMs

    var body: some View {
        let b = board.brief
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(b.phase == .past ? "使った時間" : "空き時間").font(.headline)
                Spacer(minLength: 8)
                NavigationLink { DayTimeDetail(day: b.day) } label: {
                    HStack(spacing: 4) {
                        Text(durationLabel(b.phase == .past ? b.load.busyMinutes : b.freeMinutes)).font(.headline).monospacedDigit().foregroundStyle(Color.primary)
                            .contentTransition(.numericText())
                        Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                    }
                    .frame(minHeight: 32).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("dash.time")
            }
            DayLoadBar(spans: b.load.spans, day: b.day, now: b.phase == .today ? now : nil)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Circle().fill(b.load.level.tint).frame(width: 8, height: 8)
                Text(b.load.level.label).fontWeight(.semibold)
                Text(b.load.message).foregroundStyle(.secondary).monospacedDigit().fixedSize(horizontal: false, vertical: true)
            }
            .font(.subheadline)
            // すぐ次の空きに入るもの（上に大きく出しているものは除く）
            let fits = b.fits.filter { $0.ref == nil || $0.ref != b.focus.ref }.prefix(2)
            if !fits.isEmpty {
                Divider()
                Text(b.phase == .today ? "次の空きに入ります" : "空きに入ります").font(.subheadline).foregroundStyle(.secondary)
                ForEach(Array(fits)) { FitRow(fit: $0) }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(radius: 20)
    }
}

/// 空き時間に入るもの1つ。右のボタンでその時刻に入れる（清掃は清掃の画面へ）
struct FitRow: View {
    var fit: DashboardBrief.Fit
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router

    var body: some View {
        HStack(spacing: 12) {
            Button {
                if let ref = fit.ref { router.open(ref.route) } else { openCleaning() }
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
            .frame(height: 14)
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

// MARK: - 食事・勤務・明日の準備・予定とタスク（値は1つ、押すと詳しく）

private struct DayRowsCard: View {
    var board: DayBoard
    var now: EpochMs
    @Environment(AppModel.self) private var model

    var body: some View {
        let b = board.brief
        VStack(spacing: 0) {
            if b.phase != .past {
                row("食事", "fork.knife", .orange, mealValue) { DayMealsDetail(day: b.day) }
                Divider().padding(.leading, 40)
            }
            if !board.shifts.isEmpty || (!model.employers.isEmpty && b.phase == .today) {
                row("勤務と給料", "yensign", .green, workValue) { DayWorkDetail(day: b.day) }
                Divider().padding(.leading, 40)
            }
            if b.prep != nil {
                row(b.phase == .today ? "明日の準備" : "朝の準備", "alarm.fill", .indigo, prepValue) { DayPrepDetail(day: b.day) }
                Divider().padding(.leading, 40)
            }
            row("予定とタスク", "list.bullet", .blue, "予定 \(b.eventCount)・タスク \(board.tasks.count)") { DayItemsDetail(day: b.day) }
        }
        .padding(.horizontal, 16).padding(.vertical, 6)
        .card(radius: 20)
    }

    private func row<D: View>(_ title: String, _ symbol: String, _ tint: Color, _ value: String?, @ViewBuilder destination: @escaping () -> D) -> some View {
        NavigationLink(destination: destination) {
            HStack(spacing: 8) {
                LayerRow(title: title, symbol: symbol, tint: tint, value: value)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .frame(minHeight: 48)
        }
        .buttonStyle(.plain)
    }

    /// これから食べる最初の1回
    private var mealValue: String {
        for m in board.brief.meals {
            switch m.state {
            case .done, .passed: continue
            case .planned(let at): return "\(m.name) \(at.map(model.hm) ?? "決定")"
            case .open(let s): return "\(m.name) \(model.hm(s.start))ごろ"
            case .tight: return "\(m.name)の時間が短め"
            }
        }
        return "このあとはなし"
    }

    private var workValue: String? {
        if let s = board.shifts.first { return "\(model.hm(s.start))〜\(model.hm(s.end))" }
        return board.payday.map { "次の支給 \(model.time.dayLabel($0.period.payday))" }
    }

    private var prepValue: String {
        guard let p = board.brief.prep else { return "" }
        if let w = p.wake { return "起床 \(model.hm(w))" }
        if let f = p.first { return "\(model.hm(f.start)) \(f.title)" }
        return "予定なし"
    }
}

// MARK: - 共通の部品

/// 見出しつきのカード
struct BriefCard<Content: View>: View {
    var title: String
    var symbol: String
    var tint: Color
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label { Text(title).foregroundStyle(Color.primary) } icon: { Image(systemName: symbol).foregroundStyle(tint) }
                .font(.headline).labelStyle(CompactLabel())
            content
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(radius: 20)
    }
}

/// 「ほか◯件」を開く・閉じる
private struct MoreButton: View {
    @Binding var open: Bool
    var hidden: Int
    var body: some View {
        Button { withAnimation(.snappy) { open.toggle() } } label: {
            Text(open ? "少なく表示" : "ほか\(hidden)件").font(.subheadline.weight(.semibold)).foregroundStyle(.blue)
                .frame(minHeight: 32).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
