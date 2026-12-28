import SwiftUI
import MyTimeCore

// 「今日の流れ」：車内の停留所の案内の、予定版。手前がいま、奥がこの先。
// 動き：開くと奥から停留所が近づいて標識が立つ。1つ終わると全体が1つぶん手前へ進む。移動中は道の線が流れ、着くまで行き先が近づく。
// 道と台座は静止画（Canvas）で、停留所は変形だけで動かす。流れ続けるのは真ん中の線と乗り物だけで、見えていない間と低電力モードでは止める。

// MARK: - ホームのカード

struct RouteCard: View {
    var board: DayBoard
    var now: EpochMs
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(HomeNavigator.self) private var nav
    @Environment(\.scenePhase) private var phase
    /// 全体がどれだけ奥にあるか（出てくるときに 3 → 0）
    @State private var lag = 3.0
    /// これまでに進んだ停留所の数（道の線を一緒に流す）
    @State private var driven = 0.0
    @State private var stood = false
    @State private var visible = false
    @State private var leftAt: Date?

    /// 道の上に並べるもの
    private enum Node: Identifiable {
        case now(EpochMs)
        case trip(DashboardBrief.Transit)
        case stop(DashboardBrief.Stop, current: Bool)
        /// この先に何も無い所
        case end(String)
        var id: String {
            switch self {
            // いまの印と乗り物は、同じ所にある1つのもの
            case .now, .trip: return "now"
            case .stop(let s, _): return s.id
            case .end: return "end"
            }
        }
    }

    private var nodes: [Node] {
        let w = board.route, today = board.brief.phase == .today
        var out: [Node] = []
        if let t = board.moving { out.append(.trip(t)) } else if let c = w.current { out.append(.stop(c, current: true)) } else if today { out.append(.now(now)) }
        out += w.stops.map { .stop($0, current: false) }
        if out.count < 3 {
            let free = board.brief.freeMinutes
            out.append(.end(board.brief.phase == .past ? "ここまで" : free > 0 ? "\(durationLabel(free))あいています" : today ? "今日はここまで" : "予定はありません"))
        }
        return out
    }

    /// 移動中は、行き先とその先を、残りの分だけ奥に置く
    private var away: Double { board.moving.map { 0.6 * (1 - $0.share(at: now)) } ?? 0 }

    var body: some View {
        let list = nodes, count = max(3, list.count), away = away
        let height = RouteShape.height(Double(count) + (board.moving == nil ? 0 : 0.6))
        let flowing = board.moving != nil && visible && phase == .active && !Motion.calm
        VStack(spacing: 0) {
            Button { nav.go(.route(board.brief.day)) } label: {
                HomeCardHead(.route, title: board.brief.phase == .today ? nil : "この日の流れ", value: board.route.rest > 0 ? "ほか\(board.route.rest)" : nil)
                    .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 6)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("home.route.all")
            GeometryReader { geo in
                let shape = RouteShape(width: geo.size.width, height: height)
                ZStack(alignment: .topLeading) {
                    RouteRoad(shape: shape, nodes: count)
                    TimelineView(.animation(minimumInterval: 1 / 30, paused: !flowing)) { t in
                        RouteDashes(shape: shape, nodes: count, run: lag - driven, flow: flowing ? RouteDashes.flow(t.date) : 0)
                    }
                    // 奥のものから描いて、手前を上に重ねる
                    ForEach(Array(list.enumerated()), id: \.element.id) { i, node in
                        let rest = Double(i) + (i == 0 ? 0 : away)
                        place(node, i, rest, shape, flowing)
                            .modifier(OnRoute(u: rest + (i == 0 ? -lag * 0.4 : lag), rest: rest, shape: shape))
                            .zIndex(Double(20 - i))
                            .transition(.asymmetric(insertion: .opacity, removal: .opacity.combined(with: .offset(y: 70))))
                    }
                }
                .animation(Motion.drive, value: list.map(\.id))
                .animation(Motion.drive, value: away)
            }
            .frame(height: height)
            // 奥から来る停留所が、見出しに重ならないように
            .clipped()
        }
        .card(radius: 24)
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .onSeen(threshold: 0.3) { seen in
            visible = seen
            if seen, !stood { arrive() }
        }
        // しばらくぶりに開いたときは、もう一度やって来る
        .onChange(of: phase) { _, p in
            if p == .background { leftAt = .now } else if p == .active, let t = leftAt, Date.now.timeIntervalSince(t) > 300 {
                leftAt = nil; stood = false; lag = 3
                if visible { arrive() }
            }
        }
        .onChange(of: list.map(\.id)) { old, new in
            // 終わった分だけ、道を進める
            guard let i = new.dropFirst().compactMap({ old.firstIndex(of: $0) }).first, let j = new.firstIndex(of: old[i]), i > j else { return }
            withAnimation(Motion.drive) { driven += Double(i - j) }
        }
        // 道の上の文字は、置ける高さが決まっている
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .homeCard(.route) {
            Button("すべての停留所を見る", systemImage: "list.bullet") { nav.go(.route(board.brief.day)) }
            Button("予定を追加", systemImage: "calendar.badge.plus") { add(.event) }
            Button("タスクを追加", systemImage: "checklist") { add(.task) }
        }
    }

    private func arrive() {
        // アプリの起動の切り替わりに隠れないよう、画面が出てから走り出す
        Task {
            try? await Task.sleep(for: .milliseconds(450))
            guard !stood else { return }
            withAnimation(Motion.drive) { lag = 0 }
            stood = true
        }
    }

    private func add(_ kind: EditorSeed.Kind) {
        let st = model.defaultStart(on: board.brief.day)
        router.open(.editor(EditorSeed(kind: kind, start: st, end: st + HOUR)))
    }

    /// 停留所1つ：台座の位置に合わせて、右に文字を並べる
    @ViewBuilder
    private func place(_ node: Node, _ i: Int, _ u: Double, _ shape: RouteShape, _ flowing: Bool) -> some View {
        let s = shape.scale(u), puck = RouteShape.puck * s
        let width = max(60, shape.width - (shape.x(u) - puck / 2) - 14), row = shape.row(u)
        switch node {
        case .trip(let t):
            Button { nav.go(.leave(board.brief.day, t.ref)) } label: {
                HStack(spacing: 14) {
                    TimelineView(.animation(minimumInterval: 1 / 30, paused: !flowing)) { c in
                        let mode = t.mode(at: now), beat = flowing ? c.date.timeIntervalSinceReferenceDate : 0
                        ZStack {
                            TripVehicle(mode: mode, size: 74).id(mode).transition(.scale(scale: 0.6, anchor: .bottom).combined(with: .opacity))
                        }
                        .animation(Motion.pop, value: mode)
                        // 乗り物は路面の細かい揺れ、歩きは左右へ
                        .rotationEffect(.degrees(mode == .walk || mode == .bike ? sin(beat * 6) * 3 : 0), anchor: .bottom)
                        .offset(y: mode == .walk ? -abs(sin(beat * 6)) * 2.5 : sin(beat * 11) * 0.7)
                    }
                    .frame(width: puck, height: puck * 1.12)
                    .modifier(StandUp(on: stood, order: 0))
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 6) {
                            Text(t.returning ? "帰り道" : "移動中").foregroundStyle(.blue)
                            Text("あと\(lateText(t.minutesLeft(at: now)))").foregroundStyle(.secondary).contentTransition(.numericText()).animation(Motion.value, value: t.minutesLeft(at: now))
                        }
                        .font(.subheadline.weight(.semibold)).monospacedDigit()
                        Text("\(t.to)へ").font(.headline).foregroundStyle(Color.primary).minimumScaleFactor(0.75)
                    }
                    .lineLimit(1)
                    .modifier(SlideIn(on: stood, order: 0))
                    Spacer(minLength: 0)
                }
                .frame(width: width, height: row, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(StopPressStyle())
            .contextMenu { TripMenu(trip: t, model: model, router: router) }
            .accessibilityIdentifier("home.trip")
        case .now(let at):
            HStack(spacing: 12 * s) {
                StopPuck(symbol: "location.north.fill", tint: .blue, size: puck, current: true).modifier(StandUp(on: stood, order: 0))
                VStack(alignment: .leading, spacing: 0) {
                    Text("いま").font(.subheadline.weight(.semibold)).foregroundStyle(.blue)
                    Text(model.hm(at)).font(.system(.title2, design: .rounded).weight(.bold)).monospacedDigit()
                        .contentTransition(.numericText()).animation(Motion.value, value: at)
                }
                .modifier(SlideIn(on: stood, order: 0))
                Spacer(minLength: 0)
            }
            .frame(width: width, height: row, alignment: .leading)
        case .stop(let stop, let current):
            let look = board.looks[stop.id] ?? StopLook(symbol: "circle.fill", tint: .blue)
            Button { nav.go(stop.kind == .departure ? .leave(board.brief.day, stop.ref) : .item(board.brief.day, stop.ref)) } label: {
                HStack(spacing: 12 * s) {
                    StopPuck(symbol: look.symbol, tint: look.tint, size: puck, faded: stop.state == .passed || stop.state == .done, current: current).modifier(StandUp(on: stood, order: i))
                    label(stop, look, first: i == (board.brief.phase == .today ? 1 : 0), current: current, scale: s).modifier(SlideIn(on: stood, order: i))
                    Spacer(minLength: 0)
                }
                .frame(width: width, height: row, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(StopPressStyle())
            .contextMenu { RefMenu(ref: stop.ref, model: model, router: router) }
            .accessibilityIdentifier("home.stop.\(i)")
        case .end(let text):
            Button { nav.go(.time(board.brief.day)) } label: {
                HStack(spacing: 12 * s) {
                    StopPuck(symbol: "flag.fill", tint: Color(.systemGray), size: puck).modifier(StandUp(on: stood, order: i))
                    Text(text).font(.subheadline.weight(.medium)).foregroundStyle(.secondary).lineLimit(1).modifier(SlideIn(on: stood, order: i))
                    Spacer(minLength: 0)
                }
                .frame(width: width, height: row, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(StopPressStyle())
        }
    }

    /// 次の停留所を大きく、奥へ行くほど小さく
    @ViewBuilder
    private func label(_ s: DashboardBrief.Stop, _ look: StopLook, first: Bool, current: Bool, scale: CGFloat) -> some View {
        let today = board.brief.phase == .today
        // 重なっていて、これももう始まっているもの
        let live = current || s.state == .current
        if live || first {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(live ? "いま" : today ? "次は" : "最初は").foregroundStyle(look.tint.deepened)
                    if let m = minutes(s, current: live) { Text(m).foregroundStyle(.secondary).contentTransition(.numericText()).animation(Motion.value, value: m) }
                }
                .font(.subheadline.weight(.semibold)).monospacedDigit().lineLimit(1)
                Text(title(s)).font(live ? .headline : .title3.weight(.bold)).foregroundStyle(Color.primary).lineLimit(1).minimumScaleFactor(0.75)
                if !live { Text(model.stopStart(s, on: board.brief.day)).font(.subheadline).foregroundStyle(.secondary).monospacedDigit() }
            }
        } else {
            HStack(spacing: 8) {
                Text(model.stopStart(s, on: board.brief.day)).font(.system(size: max(13, 17 * scale), weight: .semibold, design: .rounded)).monospacedDigit().foregroundStyle(.secondary)
                Text(title(s)).font(.system(size: max(14, 19 * scale), weight: .semibold)).foregroundStyle(Color.primary).lineLimit(1)
            }
        }
    }

    private func title(_ s: DashboardBrief.Stop) -> String {
        s.kind == .departure ? (s.place.map { "\($0)へ出発" } ?? "出発") : s.title
    }

    private func minutes(_ s: DashboardBrief.Stop, current: Bool) -> String? {
        guard board.brief.phase == .today else { return nil }
        let target = current ? s.end : s.at
        guard let target else { return nil }
        let m = Int((target - now + MINUTE - 1) / MINUTE)
        return m > 0 ? (current ? "あと\(lateText(m))" : "\(lateText(m))後") : nil
    }
}

// MARK: - 遠近の計算

/// 道の上の位置。u は停留所の番号（0 が手前）。奥へ行くほど、間・幅・大きさが同じ割合で縮む
struct RouteShape {
    static let ratio = 0.84
    static let gap: CGFloat = 80
    static let base: CGFloat = 34
    static let top: CGFloat = 26
    static let puck: CGFloat = 62
    var width: CGFloat
    var height: CGFloat

    func scale(_ u: Double) -> CGFloat { CGFloat(pow(Self.ratio, u)) }
    func y(_ u: Double) -> CGFloat { height - Self.base - Self.gap * (1 - scale(u)) / CGFloat(1 - Self.ratio) }
    func x(_ u: Double) -> CGFloat {
        let s = scale(u), far = width * 0.42, near = width * 0.13
        return far + (near - far) * s + CGFloat(sin(u * 1.3)) * 10 * s
    }
    /// 停留所1行の高さ
    func row(_ u: Double) -> CGFloat { max(38, Self.gap * scale(u)) }
    /// 停留所が n 個のときの高さ
    static func height(_ n: Double) -> CGFloat {
        let far = CGFloat(pow(ratio, n - 1))
        return base + gap * (1 - far) / CGFloat(1 - ratio) + puck * far * 0.9 + top
    }
}

/// 停留所を道の上の u の位置へ置く。中身は rest の大きさで作ってあり、動く間は変形だけ（作り直さない）
private struct OnRoute: ViewModifier {
    var u: Double
    var rest: Double
    var shape: RouteShape
    func body(content: Content) -> some View {
        // 中身の大きさは一度に切り替え、動きは道の上の位置だけに付ける
        content.transaction(value: rest) { $0.animation = nil }.modifier(Effect(u: u, rest: rest, shape: shape))
    }
    private struct Effect: GeometryEffect {
        var u: Double
        var rest: Double
        var shape: RouteShape
        var animatableData: Double { get { u } set { u = newValue } }
        func effectValue(size: CGSize) -> ProjectionTransform {
            let s = shape.scale(u), k = s / shape.scale(rest)
            let anchor = CGPoint(x: RouteShape.puck * shape.scale(rest) / 2, y: size.height / 2)
            return ProjectionTransform(CGAffineTransform(translationX: shape.x(u), y: shape.y(u) - RouteShape.puck * s * 0.26)
                .scaledBy(x: k, y: k).translatedBy(x: -anchor.x, y: -anchor.y))
        }
    }
}

/// 標識が、根元から起き上がる
private struct StandUp: ViewModifier {
    var on: Bool
    var order: Int
    @State private var up = false
    func body(content: Content) -> some View {
        content.scaleEffect(x: up ? 1 : 0.7, y: up ? 1 : 0.02, anchor: .bottom).opacity(up ? 1 : 0)
            .animation(up ? .spring(response: 0.55, dampingFraction: 0.62).delay(0.3 + Double(min(order, 6)) * 0.13) : nil, value: up)
            .onAppear { if on { up = true } }
            .onChange(of: on) { _, v in up = v }
    }
}

/// 文字は、標識のあとに横から
private struct SlideIn: ViewModifier {
    var on: Bool
    var order: Int
    @State private var shown = false
    func body(content: Content) -> some View {
        content.opacity(shown ? 1 : 0).offset(x: shown ? 0 : -14)
            .animation(shown ? .easeOut(duration: 0.4).delay(0.5 + Double(min(order, 6)) * 0.13) : nil, value: shown)
            .onAppear { if on { shown = true } }
            .onChange(of: on) { _, v in shown = v }
    }
}

/// 押すと、停留所が道へ沈む
private struct StopPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(x: configuration.isPressed ? 1.02 : 1, y: configuration.isPressed ? 0.88 : 1, anchor: .bottomLeading)
            .animation(Motion.pop, value: configuration.isPressed)
    }
}

extension View {
    /// 画面に見えているか（iOS 17 では、現れたときと消えたとき）
    @ViewBuilder
    func onSeen(threshold: Double, _ action: @escaping (Bool) -> Void) -> some View {
        if #available(iOS 18.0, *) {
            onScrollVisibilityChange(threshold: threshold, action).onDisappear { action(false) }
        } else { onAppear { action(true) }.onDisappear { action(false) } }
    }
}

/// 道の細長い面
private func routeRibbon(_ shape: RouteShape, _ from: Double, _ to: Double, half: CGFloat, dx: CGFloat = 0, dy: CGFloat = 0) -> Path {
    var left: [CGPoint] = [], right: [CGPoint] = []
    let steps = max(2, Int((to - from) / 0.12))
    for i in 0...steps {
        let u = from + (to - from) * Double(i) / Double(steps), s = shape.scale(u)
        let c = CGPoint(x: shape.x(u) + dx * s, y: shape.y(u) + dy * s)
        left.append(CGPoint(x: c.x - half * s, y: c.y)); right.append(CGPoint(x: c.x + half * s, y: c.y))
    }
    var p = Path()
    p.addLines(left + right.reversed())
    p.closeSubpath()
    return p
}

/// 真ん中の線。道を進むと手前へ流れる
private struct RouteDashes: View, Animatable {
    static let step = 0.32
    /// 移動中に流れる位置（1秒に0.8本ぶん）
    static func flow(_ date: Date) -> Double { -(date.timeIntervalSinceReferenceDate * 0.8).truncatingRemainder(dividingBy: 1) * step }
    var shape: RouteShape
    var nodes: Int
    var run: Double
    var flow: Double
    var animatableData: Double { get { run } set { run = newValue } }

    var body: some View {
        Canvas { ctx, size in
            ctx.clip(to: Path(CGRect(origin: .zero, size: size)))
            let last = Double(nodes) + 3
            var move = (run + flow).truncatingRemainder(dividingBy: Self.step)
            if move < 0 { move += Self.step }
            var path = Path(), u = -0.92 + move
            while u < last { path.addPath(routeRibbon(shape, u, u + 0.16, half: 1.8)); u += Self.step }
            ctx.fill(path, with: .linearGradient(Gradient(stops: [.init(color: Color(.systemBackground).opacity(0), location: 0), .init(color: Color(.systemBackground), location: 0.3)]),
                                                 startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// 奥へ続く道（影・厚み・路面）
private struct RouteRoad: View {
    var shape: RouteShape
    var nodes: Int

    var body: some View {
        Canvas { ctx, size in
            ctx.clip(to: Path(CGRect(origin: .zero, size: size)))
            let last = Double(nodes) + 3
            // 奥はうすく消える
            func fading(_ color: Color) -> GraphicsContext.Shading {
                .linearGradient(Gradient(stops: [.init(color: color.opacity(0), location: 0), .init(color: color, location: 0.3)]),
                                startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height))
            }
            ctx.fill(routeRibbon(shape, -1, last, half: 37, dx: 5, dy: 15), with: fading(Color.black.opacity(0.07)))
            ctx.fill(routeRibbon(shape, -1, last, half: 35, dy: 9), with: fading(Color(.systemGray3)))
            ctx.fill(routeRibbon(shape, -1, last, half: 35), with: fading(Color(.systemGray5)))
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - この日のすべての停留所

/// 下が手前（いま）、上が奥（この先）。スクロールすると、停留所が道に沿って近づく
struct DayRouteDetail: View {
    var day: EpochMs
    var tick = Date.distantPast
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(HomeNavigator.self) private var nav
    @State private var placed = false
    @State private var stood = false

    private struct Row: Identifiable { var id: String; var stop: DashboardBrief.Stop? }

    var body: some View {
        let now = model.now
        let board = model.dayBoard(day, now: now)
        let rows = makeRows(board)
        GeometryReader { geo in ScrollViewReader { reader in
            ScrollView {
                VStack(spacing: 0) {
                    let here = rows.firstIndex { $0.stop == nil } ?? rows.count - 1
                    ForEach(Array(rows.enumerated()), id: \.element.id) { i, r in
                        Group {
                            if let s = r.stop { stop(s, board, now, order: abs(here - i)) } else if let t = board.moving { trip(t, now) } else { marker(now) }
                        }
                        .frame(height: 88)
                        .modifier(OnRoad())
                        // 真ん中の線は行と一緒に動くので、スクロールすると道を進んで見える
                        .background(alignment: .topLeading) { RowDashes() }
                        .id(r.id)
                    }
                }
                .padding(.vertical, 60)
                // 停留所が少ない日も、手前（下）から並べる
                .frame(maxWidth: .infinity, minHeight: geo.size.height, alignment: .bottom)
            }
            .background { FarRoad() }
            .onAppear {
                guard !placed else { return }
                placed = true; stood = true
                if let target = board.brief.phase == .today ? "now" : rows.last?.id { reader.scrollTo(target, anchor: UnitPoint(x: 0, y: 0.82)) }
            }
        } }
        .animation(Motion.drive, value: rows.map(\.id))
        .overlay {
            if board.brief.stops.isEmpty {
                ContentUnavailableView("この先はあいています", systemImage: "flag", description: Text("右上の＋から足せます。"))
            }
        }
        .navigationTitle(board.brief.phase == .today ? "今日の流れ" : "この日の流れ")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button("予定を追加", systemImage: "calendar.badge.plus") { add(.event) }
                    Button("タスクを追加", systemImage: "checklist") { add(.task) }
                    Section { Button("カレンダーで見る", systemImage: "calendar") { router.openCalendar(at: max(board.brief.day + 8 * HOUR, board.brief.stops.first?.at ?? 0), model: model) } }
                } label: { Image(systemName: "plus") }
                    .accessibilityLabel("この日に追加")
            }
        }
    }

    private func add(_ kind: EditorSeed.Kind) {
        let st = model.defaultStart(on: day)
        router.open(.editor(EditorSeed(kind: kind, start: st, end: st + HOUR)))
    }

    /// 奥（遅い時刻）から手前へ。今日は、いまの印を入れる
    private func makeRows(_ board: DayBoard) -> [Row] {
        let stops = board.brief.stops
        var out = stops.map { Row(id: $0.id, stop: $0) }
        if board.brief.phase == .today {
            let i = stops.firstIndex { $0.state == .ahead } ?? stops.count
            out.insert(Row(id: "now", stop: nil), at: i)
        }
        return out.reversed()
    }

    private func marker(_ now: EpochMs) -> some View {
        HStack(spacing: 14) {
            StopPuck(symbol: "location.north.fill", tint: .blue, size: 60, current: true).modifier(StandUp(on: stood, order: 0))
            Text("いま").font(.headline).foregroundStyle(.blue)
            Text(model.hm(now)).font(.system(.title2, design: .rounded).weight(.bold)).monospacedDigit()
            Spacer(minLength: 0)
        }
        .padding(.leading, 18).padding(.trailing, 16)
    }

    private func trip(_ t: DashboardBrief.Transit, _ now: EpochMs) -> some View {
        Button { nav.go(.leave(day, t.ref)) } label: {
            HStack(spacing: 14) {
                TripVehicle(mode: t.mode(at: now), size: 72).frame(width: 60, height: 67).modifier(StandUp(on: stood, order: 0))
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        Text(t.returning ? "帰り道" : "移動中").foregroundStyle(.blue)
                        Text("あと\(lateText(t.minutesLeft(at: now)))").foregroundStyle(.secondary).contentTransition(.numericText()).animation(Motion.value, value: t.minutesLeft(at: now))
                    }
                    .font(.headline).monospacedDigit().lineLimit(1)
                    ProgressView(value: stood ? t.share(at: now) : 0).tint(.blue).animation(Motion.draw, value: stood)
                    Text("\(t.to)へ　\(model.hm(t.arriveAt))着").font(.subheadline).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.leading, 18).padding(.trailing, 16)
            .contentShape(Rectangle())
        }
        .buttonStyle(StopPressStyle())
        .contextMenu { TripMenu(trip: t, model: model, router: router) }
        .accessibilityIdentifier("route.trip")
    }

    private func stop(_ s: DashboardBrief.Stop, _ board: DayBoard, _ now: EpochMs, order: Int) -> some View {
        let look = board.looks[s.id] ?? StopLook(symbol: "circle.fill", tint: .blue)
        let over = s.state == .passed || s.state == .done
        return Button { nav.go(s.kind == .departure ? .leave(day, s.ref) : .item(day, s.ref)) } label: {
            HStack(spacing: 14) {
                StopPuck(symbol: s.state == .done ? "checkmark" : look.symbol, tint: look.tint, size: 60, faded: over, current: s.state == .current).modifier(StandUp(on: stood, order: order))
                VStack(alignment: .leading, spacing: 2) {
                    Text(s.title).font(.headline).foregroundStyle(over ? Color.secondary : Color.primary).lineLimit(1)
                    HStack(spacing: 8) {
                        Text(model.stopTime(s, on: board.brief.day)).monospacedDigit()
                        if let p = s.place, !p.isEmpty { Text(p).lineLimit(1) }
                    }
                    .font(.subheadline).foregroundStyle(s.state == .late ? Color.red : Color.secondary)
                }
                .modifier(SlideIn(on: stood, order: order))
                Spacer(minLength: 0)
            }
            .padding(.leading, 18).padding(.trailing, 16)
            .contentShape(Rectangle())
        }
        .buttonStyle(StopPressStyle())
        .contextMenu { RefMenu(ref: s.ref, model: model, router: router) }
    }
}

/// 画面の中の高さから、道の幅・位置・大きさを決める（奥の背景の道と、停留所で同じ式）
private enum FarShape {
    static let near: CGFloat = 48
    static let far: CGFloat = 96
    static func scale(_ y: CGFloat, _ height: CGFloat) -> CGFloat {
        0.58 + 0.42 * min(1.1, max(-0.1, height > 0 ? y / height : 1))
    }
    static func shift(_ s: CGFloat) -> CGFloat { far * (1 - s) }
}

/// 停留所を、道の上の大きさと位置に合わせる（スクロールに付いてくるだけ。配置は計算し直さない）
private struct OnRoad: ViewModifier {
    func body(content: Content) -> some View {
        content.visualEffect { view, proxy in
            let height = proxy.bounds(of: .scrollView)?.height ?? 700
            let s = FarShape.scale(proxy.frame(in: .scrollView).midY, height)
            return view.scaleEffect(s, anchor: .leading).offset(x: FarShape.shift(s))
        }
    }
}

/// 1行ぶんの真ん中の線（2本）
private struct RowDashes: View {
    var body: some View {
        VStack(spacing: 18) {
            ForEach(0..<2, id: \.self) { _ in Capsule().fill(Color(.systemBackground)).frame(width: 3.2, height: 26).frame(width: FarShape.near * 2).modifier(OnRoad()) }
        }
        .padding(.top, 9)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct FarRoad: View {
    var body: some View {
        Canvas { ctx, size in
            func band(_ half: CGFloat, dx: CGFloat = 0) -> Path {
                func point(_ y: CGFloat, _ side: CGFloat) -> CGPoint {
                    let s = FarShape.scale(y, size.height)
                    return CGPoint(x: FarShape.near * s + FarShape.shift(s) + (dx + side * half) * s, y: y)
                }
                var p = Path()
                p.addLines([point(0, -1), point(size.height, -1), point(size.height, 1), point(0, 1)])
                p.closeSubpath()
                return p
            }
            func fading(_ color: Color) -> GraphicsContext.Shading {
                .linearGradient(Gradient(stops: [.init(color: color.opacity(0), location: 0), .init(color: color, location: 0.22)]),
                                startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height))
            }
            ctx.fill(band(36, dx: 7), with: fading(.black.opacity(0.06)))
            ctx.fill(band(35, dx: 3), with: fading(Color(.systemGray3)))
            ctx.fill(band(34), with: fading(Color(.systemGray5)))
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
