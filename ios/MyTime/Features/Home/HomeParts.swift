import SwiftUI
import MyTimeCore

// ホームと「この日」で使う部品：カードの種類、ホームの中の行き先、長押しの操作、輪や器などの図

// MARK: - カード

enum HomeCard: String, CaseIterable, Identifiable {
    case focus, route, leave, remind, leftover, free, meals, prep, work, items, advice, mywork
    var id: String { rawValue }

    static let defaults = allCases.map(\.rawValue)

    var title: String {
        switch self {
        case .focus: return "いますること"
        case .route: return "今日の流れ"
        case .leave: return "家を出るまで"
        case .remind: return "忘れそうなこと"
        case .leftover: return "残っているタスク"
        case .free: return "空き時間"
        case .meals: return "食事"
        case .prep: return "明日の準備"
        case .work: return "勤務と給料"
        case .items: return "予定とタスク"
        case .advice: return "AI からの助言"
        case .mywork: return "My Work"
        }
    }
    var symbol: String {
        switch self {
        case .focus: return "scope"
        case .route: return "point.bottomleft.forward.to.point.topright.scurvepath"
        case .leave: return "figure.walk"
        case .remind: return "exclamationmark.bubble.fill"
        case .leftover: return "tray.full.fill"
        case .free: return "hourglass"
        case .meals: return "fork.knife"
        case .prep: return "moon.stars.fill"
        case .work: return "yensign"
        case .items: return "checklist"
        case .advice: return "text.bubble.fill"
        case .mywork: return "square.grid.2x2.fill"
        }
    }
    var tint: Color {
        switch self {
        case .focus, .route, .items: return .blue
        case .leave, .remind, .leftover, .meals: return .orange
        case .free: return .teal
        case .prep: return .indigo
        case .work: return .green
        case .advice: return .purple
        case .mywork: return .brown
        }
    }
    /// 隣り合うと、横に2つ並ぶ小さなカード
    var half: Bool { self == .work || self == .items }
}

// MARK: - ホームの中の行き先

enum HomeRoute: Hashable {
    /// この日の停留所すべて
    case route(EpochMs)
    /// 停留所1つ（予定・タスク）
    case item(EpochMs, DashboardBrief.Ref)
    /// 家を出るまで。予定を決めなければ次の予定
    case leave(EpochMs, DashboardBrief.Ref?)
    /// 忘れそうなこと。種類を決めなければ全部
    case remind(EpochMs, DashboardBrief.Reminder.Kind?)
    case time(EpochMs), meals(EpochMs), prep(EpochMs), work(EpochMs), items(EpochMs), advice(EpochMs)
    case layout
}

/// ホーム（または「この日」のシート）の中で深く進む
@MainActor
@Observable
final class HomeNavigator {
    var path: [HomeRoute] = []
    func go(_ route: HomeRoute) { if path.last != route { path.append(route) } }
}

/// 行き先の画面。1分ごとに見直す（残り時間の図を進める）
struct HomeDestination: View {
    var route: HomeRoute

    var body: some View {
        TimelineView(.everyMinute) { ctx in
            // 時刻を渡さないと、中身が同じと見なされて残り時間が進まない
            let tick = ctx.date
            switch route {
            case .route(let day): DayRouteDetail(day: day, tick: tick)
            case .item(let day, let ref): DayItemDetail(day: day, ref: ref, tick: tick)
            case .leave(let day, let ref): DayLeaveDetail(day: day, ref: ref, tick: tick)
            case .remind(let day, let kind): DayRemindDetail(day: day, kind: kind, tick: tick)
            case .time(let day): DayTimeDetail(day: day, tick: tick)
            case .meals(let day): DayMealsDetail(day: day, tick: tick)
            case .prep(let day): DayPrepDetail(day: day, tick: tick)
            case .work(let day): DayWorkDetail(day: day, tick: tick)
            case .items(let day): DayItemsDetail(day: day, tick: tick)
            case .advice(let day): DayAdviceDetail(day: day, tick: tick)
            case .layout: HomeLayoutEditor()
            }
        }
        .background(Color(.systemGroupedBackground))
    }
}

// MARK: - カードの長押し

private struct HomeShownKey: EnvironmentKey { static let defaultValue: [String] = [] }
extension EnvironmentValues {
    /// いま見えているカードの並び（上へ・下へで使う）
    var homeShown: [String] {
        get { self[HomeShownKey.self] }
        set { self[HomeShownKey.self] = newValue }
    }
}

private struct HomeCardMenu<Items: View>: ViewModifier {
    var card: HomeCard
    @ViewBuilder var items: Items
    @AppStorage(HomePrefs.cards) private var raw = ""
    @Environment(\.homeShown) private var shown
    @Environment(HomeNavigator.self) private var nav

    func body(content: Content) -> some View {
        content
            .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: 22, style: .continuous))
            .contextMenu {
                items
                Section {
                    Menu("カードの並び", systemImage: "rectangle.grid.1x2") {
                        if shown.first != card.id { Button("上へ", systemImage: "arrow.up") { move(-1) } }
                        if shown.last != card.id { Button("下へ", systemImage: "arrow.down") { move(1) } }
                        Button("すべてのカードを編集", systemImage: "slider.horizontal.3") { nav.go(.layout) }
                    }
                    Button("このカードを消す", systemImage: "eye.slash") {
                        change { $0.setHidden(card.id, true) }
                    }
                }
            }
    }

    private func move(_ step: Int) { change { $0.move(card.id, by: step, shown: shown, defaults: HomeCard.defaults) } }

    private func change(_ body: (inout HomeLayout) -> Void) {
        var layout = HomeLayout(raw: raw)
        body(&layout)
        withAnimation(Motion.sheet) { raw = layout.raw }
    }
}

extension View {
    /// ホームのカードの長押し：そのカードの操作と、並べ替え・消す
    func homeCard<Items: View>(_ card: HomeCard, @ViewBuilder menu: () -> Items) -> some View {
        modifier(HomeCardMenu(card: card, items: menu))
    }
}

/// 予定・タスク1つの長押しの操作
struct RefMenu: View {
    var ref: DashboardBrief.Ref
    var model: AppModel
    var router: Router

    var body: some View {
        switch ref {
        case .task(let id):
            if let t = model.tasks.first(where: { $0.id == id }) { taskItems(t) }
        case .event(let id):
            let master = parseOccurrenceId(id)?.masterId ?? id
            if let e = model.events.first(where: { $0.id == master }) {
                Button("時間をずらす", systemImage: "clock.arrow.2.circlepath") { router.open(.shift(.event(id))) }
                if let place = AppleMaps.place(of: e) {
                    Button("経路を見る", systemImage: "map") { Task { await AppleMaps.openDirections(to: place) } }
                }
                Button("編集", systemImage: "pencil") { router.open(.editor(EditorSeed(kind: .event, eventId: master))) }
            }
        }
    }

    @ViewBuilder
    private func taskItems(_ t: MTTask) -> some View {
        if !t.isDone {
            if t.kind == .do {
                switch t.status {
                case .notStarted: Button("開始", systemImage: "play.fill") { model.startTask(t, router: router) }
                case .paused: Button("再開", systemImage: "play.fill") { model.startTask(t, router: router) }
                case .running:
                    if t.specType != .morning {
                        Button("一時停止", systemImage: "pause.fill") {
                            model.perform("一時停止しました", undo: { try model.repo.taskAction(t.id, .resume) }) { try model.repo.taskAction(t.id, .pause) }
                        }
                    }
                case .done: EmptyView()
                }
            }
            Button(t.kind == .check ? "確認した" : "完了", systemImage: "checkmark") { withAnimation(Motion.value) { model.completeTask(t.id) } }
            if t.status == .notStarted, t.plannedStart != nil, t.plannedEnd != nil {
                Menu("時間をずらす", systemImage: "clock.arrow.2.circlepath") {
                    ForEach([10, 30, 60], id: \.self) { m in
                        Button("\(durationLabel(m))あとへ") { withAnimation(Motion.value) { model.delayTask(t.id, minutes: m) } }
                    }
                    Button("時刻を選ぶ", systemImage: "clock") { router.open(.shift(.task(t.id))) }
                }
            }
        }
        Button("編集", systemImage: "pencil") { router.open(.editor(EditorSeed(kind: .task, taskId: t.id))) }
    }
}

// MARK: - 見出し

/// カードの見出し：小さな記号と名前、右に値と「進む」しるし
struct HomeCardHead: View {
    var title: String
    var symbol: String
    var tint: Color
    var value: String?
    var chevron = true

    init(_ card: HomeCard, title: String? = nil, value: String? = nil, chevron: Bool = true, look: (symbol: String, tint: Color)? = nil) {
        self.title = title ?? card.title; symbol = look?.symbol ?? card.symbol; tint = look?.tint ?? card.tint; self.value = value; self.chevron = chevron
    }

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).font(.footnote.weight(.bold)).foregroundStyle(tint)
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(tint).lineLimit(1).minimumScaleFactor(0.8)
            Spacer(minLength: 4)
            if let value {
                Text(value).font(.subheadline.weight(.medium)).monospacedDigit().foregroundStyle(.secondary).lineLimit(1)
                    .contentTransition(.numericText())
            }
            if chevron { Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary) }
        }
        .contentShape(Rectangle())
    }
}

// MARK: - 図

/// 残り・割合の輪。真ん中に数字や記号
struct RingGauge<Center: View>: View {
    var value: Double
    var tint: Color
    var size: CGFloat
    var line: CGFloat
    @ViewBuilder var center: Center

    var body: some View {
        ZStack {
            Circle().stroke(tint.opacity(0.16), lineWidth: line)
            Circle().trim(from: 0, to: min(1, max(0, value)))
                .stroke(tint, style: StrokeStyle(lineWidth: line, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(Motion.value, value: value)
            center
        }
        .padding(line / 2)
        .frame(width: size, height: size)
    }
}

/// 残り時間の輪の中：数字と単位を分けて、数字だけ大きく
struct RingTime: View {
    var minutes: Int
    var size: CGFloat

    var body: some View {
        let m = max(0, minutes)
        VStack(spacing: -1) {
            Text(m < 60 ? "\(m)" : m < 24 * 60 ? "\(m / 60):" + String(format: "%02d", m % 60) : "\(m / (24 * 60))")
                .font(.system(size: size * 0.29, weight: .bold, design: .rounded)).monospacedDigit().foregroundStyle(Color.primary)
                .contentTransition(.numericText())
            Text(m < 60 ? "分" : m < 24 * 60 ? "時間" : "日").font(.system(size: size * 0.14, weight: .semibold)).foregroundStyle(.secondary)
        }
        .lineLimit(1).minimumScaleFactor(0.7)
        .padding(.horizontal, size * 0.14)
    }
}

/// 停留所の台座と標識。厚みと影を付けた立体の静止画
struct StopPuck: View {
    var symbol: String
    var tint: Color
    /// 台座の幅。高さは同じ
    var size: CGFloat
    /// 過ぎたもの
    var faded = false
    /// いまの位置（台座のまわりに輪を足す）
    var current = false

    var body: some View {
        let color = faded ? Color(.systemGray3) : tint
        Canvas { ctx, s in
            let w = s.width, cx = w / 2, by = s.height - w * 0.3
            let rx = w * 0.46, ry = w * 0.17, thick = w * 0.1
            func oval(_ y: CGFloat, _ k: CGFloat = 1) -> Path { Path(ellipseIn: CGRect(x: cx - rx * k, y: y - ry * k, width: rx * 2 * k, height: ry * 2 * k)) }
            // 影 → 台座の側面 → 上の面
            ctx.fill(oval(by + thick * 1.7, 1.06), with: .color(.black.opacity(0.14)))
            var side = oval(by + thick)
            side.addRect(CGRect(x: cx - rx, y: by, width: rx * 2, height: thick))
            ctx.fill(side, with: .color(color))
            ctx.fill(side, with: .color(.black.opacity(0.3)))
            ctx.fill(oval(by), with: .color(color))
            ctx.fill(oval(by, 0.8), with: .color(.white.opacity(current ? 0.85 : 0.3)))
            // 標識の柱と板（板にも厚み）
            let r = w * 0.3, sy = r + w * 0.02
            let pole = CGRect(x: cx - w * 0.035, y: sy, width: w * 0.07, height: by - sy)
            ctx.fill(Path(roundedRect: pole, cornerRadius: w * 0.03), with: .color(color))
            ctx.fill(Path(roundedRect: pole, cornerRadius: w * 0.03), with: .color(.black.opacity(0.35)))
            let back = Path(ellipseIn: CGRect(x: cx - r + w * 0.04, y: sy - r + w * 0.03, width: r * 2, height: r * 2))
            ctx.fill(back, with: .color(color)); ctx.fill(back, with: .color(.black.opacity(0.35)))
            let face = Path(ellipseIn: CGRect(x: cx - r, y: sy - r, width: r * 2, height: r * 2))
            ctx.fill(face, with: .color(color))
            ctx.stroke(face, with: .color(.white.opacity(0.7)), lineWidth: max(1, w * 0.03))
            var icon = ctx.resolve(Text(Image(systemName: symbol)).font(.system(size: r * 0.95, weight: .bold)))
            icon.shading = .color(.white)
            ctx.draw(icon, at: CGPoint(x: cx, y: sy))
        }
        .frame(width: size, height: size * 1.12)
        .accessibilityHidden(true)
    }
}

extension AppModel {
    /// 停留所の始まり（前の日から続くものは「前日〜」）
    func stopStart(_ s: DashboardBrief.Stop, on day: EpochMs) -> String { s.at < day ? "前日〜" : hm(s.at) }

    /// 停留所の時刻（終わりがあれば「まで」も）
    func stopTime(_ s: DashboardBrief.Stop, on day: EpochMs) -> String {
        guard s.kind != .departure, let end = s.end else { return stopStart(s, on: day) }
        return (s.at < day ? "前日〜" : "\(hm(s.at))〜") + (end > time.addDays(day, 1) ? "翌日" : "") + hm(end)
    }
}

// MARK: - カードの並べ替え

struct HomeLayoutEditor: View {
    @AppStorage(HomePrefs.cards) private var raw = ""

    var body: some View {
        let layout = HomeLayout(raw: raw)
        let all = layout.arranged(HomeCard.defaults)
        let shown = all.filter { !layout.hidden.contains($0) }, hidden = all.filter { layout.hidden.contains($0) }
        List {
            Section("表示") {
                ForEach(shown, id: \.self) { row($0, on: true) }
                    .onMove { from, to in
                        var xs = shown
                        xs.move(fromOffsets: from, toOffset: to)
                        var l = layout
                        l.order = xs + hidden
                        save(l)
                    }
            }
            if !hidden.isEmpty {
                Section("消したカード") { ForEach(hidden, id: \.self) { row($0, on: false) } }
            }
            Section {
                Button("最初の並びに戻す", systemImage: "arrow.counterclockwise") { save(HomeLayout()) }
                    .disabled(layout == HomeLayout())
            }
        }
        .environment(\.editMode, .constant(.active))
        .navigationTitle("カードを編集")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private func row(_ id: String, on: Bool) -> some View {
        if let card = HomeCard(rawValue: id) {
            HStack(spacing: 12) {
                Button {
                    var l = HomeLayout(raw: raw)
                    l.setHidden(id, on)
                    save(l)
                } label: {
                    Image(systemName: on ? "minus.circle.fill" : "plus.circle.fill").font(.title3)
                        .symbolRenderingMode(.palette).foregroundStyle(.white, on ? Color.red : Color.green)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(on ? "\(card.title)を消す" : "\(card.title)を表示")
                RowIcon(symbol: card.symbol, tint: card.tint)
                Text(card.title)
            }
            .moveDisabled(!on)
        }
    }

    private func save(_ layout: HomeLayout) { withAnimation(.snappy) { raw = layout == HomeLayout() ? "" : layout.raw } }
}
