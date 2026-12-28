import SwiftUI
import MyTimeCore

// 「今日の流れ」：立体の世界。手前の台が「いま」、道が時間軸で、この先の台へつながる。移動は矢印と乗り物が流れる。

// MARK: - ホームのカード

struct RouteCard: View {
    var board: DayBoard
    var now: EpochMs
    /// すぐ下に「いますること」を続けて、1枚にする
    var joined = false
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(HomeNavigator.self) private var nav
    @Environment(\.scenePhase) private var phase
    @Environment(\.colorScheme) private var scheme
    @State private var visible = false
    @State private var arrivals = 0
    @State private var leftAt: Date?
    @State private var yaw = 0.0
    @State private var spots: [String: CGRect] = [:]

    var body: some View {
        let plan = model.worldPlan(board, now: now, limit: 2, heroPlate: !joined)
        VStack(spacing: 0) {
            ZStack(alignment: .top) {
                WorldView(map: plan.map, playing: visible && phase == .active, yaw: yaw, arrivals: arrivals) { spots = $0 }
                touches(plan)
                // 見出しの下は、遠くの景色を薄く
                LinearGradient(colors: [Color(uiColor: DayWorld.haze(scheme == .dark)), Color(uiColor: DayWorld.haze(scheme == .dark)).opacity(0)], startPoint: UnitPoint(x: 0.5, y: 0.35), endPoint: .bottom)
                    .frame(height: 74).allowsHitTesting(false)
                Button { nav.go(.route(board.brief.day)) } label: {
                    HomeCardHead(.route, title: board.brief.phase == .today ? nil : "この日の流れ", value: board.route.rest > 0 ? "ほか\(board.route.rest)" : nil)
                        .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 10)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("home.route.all")
            }
            .frame(height: 392)
            .contentShape(Rectangle())
            .modifier(WorldDrag(yaw: $yaw))
            if joined { FocusCard(board: board, now: now, bare: true) }
        }
        .card(radius: 24)
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .onSeen(threshold: 0.12) { seen in
            visible = seen
            if seen, arrivals == 0 { arrive() }
        }
        // しばらくぶりに開いたときは、もう一度やって来る
        .onChange(of: phase) { _, p in
            if p == .background { leftAt = .now } else if p == .active, let t = leftAt, Date.now.timeIntervalSince(t) > 300 { leftAt = nil; if visible { arrive() } }
        }
        .homeCard(.route) {
            Button("1日の流れを見る", systemImage: "list.bullet") { nav.go(.route(board.brief.day)) }
            Button("予定を追加", systemImage: "calendar.badge.plus") { add(.event) }
            Button("タスクを追加", systemImage: "checklist") { add(.task) }
        }
    }

    private func arrive() {
        // アプリの起動の切り替わりに隠れないよう、画面が出てから
        Task { try? await Task.sleep(for: .milliseconds(350)); arrivals += 1 }
    }

    private func add(_ kind: EditorSeed.Kind) {
        let st = model.defaultStart(on: board.brief.day)
        router.open(.editor(EditorSeed(kind: kind, start: st, end: st + HOUR)))
    }

    /// いましていることの台は、実行中の画面へ
    private func openRun(_ ref: DashboardBrief.Ref) -> Bool {
        switch ref {
        case .task(let id):
            guard model.runItem(.task(id)) != nil else { return false }
            router.openRunning(taskId: id); return true
        case .event(let id):
            guard let e = model.runItem(.event(id))?.end, e > model.now else { return false }
            router.openRunning(occurrenceId: id); return true
        default: return false
        }
    }

    /// 台ごとの、押せる範囲。押すとその予定へ、長押しで操作
    private func touches(_ plan: WorldPlan) -> some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            ForEach(Array(plan.map.stations.enumerated()), id: \.element.id) { i, s in
                if let r = spots[s.id] {
                    let trip = s.live ? board.moving : nil, ref = plan.refs[s.id]
                    Button {
                        if let trip { nav.go(.leave(board.brief.day, trip.ref)) } else if s.live, let ref, openRun(ref) {} else if let ref { nav.go(.item(board.brief.day, ref)) } else { nav.go(.route(board.brief.day)) }
                    } label: { Color.clear.contentShape(Rectangle()) }
                        .buttonStyle(.plain)
                        .contextMenu {
                            if let trip { TripMenu(trip: trip, model: model, router: router) } else if let ref { RefMenu(ref: ref, model: model, router: router) }
                        } preview: { StationPreview(station: s, title: board.brief.stops.first { $0.id == s.id }?.title ?? trip.map { "\($0.to)へ" } ?? "いま") }
                        .accessibilityLabel(s.plate?.title ?? (s.live ? "いま" : ""))
                        .accessibilityIdentifier(trip != nil ? "home.trip" : "home.stop.\(i)")
                        .frame(width: r.width, height: r.height)
                        .offset(x: r.minX, y: r.minY)
                        // 手前の台を上に
                        .zIndex(Double(20 - i))
                }
            }
        }
    }
}

/// 長押しのときに見せる札
private struct StationPreview: View {
    var station: WorldMap.Station
    var title: String
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: station.plate?.symbol ?? "location.fill").font(.title3.weight(.semibold)).foregroundStyle(.white)
                .frame(width: 44, height: 44).background(Color(uiColor: station.tint), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                if let t = station.plate?.time, !t.isEmpty { Text(t).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary).monospacedDigit() }
                Text(title).font(.headline).lineLimit(1)
            }
        }
        .padding(16)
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

// MARK: - 1日の流れ

/// 上に立体の世界、下に時間軸の一覧。一覧を送ると、世界の中を道に沿って進む
struct DayRouteDetail: View {
    var day: EpochMs
    var tick = Date.distantPast
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(HomeNavigator.self) private var nav
    @Environment(\.scenePhase) private var phase
    @State private var placed = false
    @State private var at: String?
    @State private var yaw = 0.0
    @State private var shown = false
    @State private var arrivals = 0

    private struct Row: Identifiable {
        var id: String
        var seg: DashboardBrief.AxisSegment
        /// 同時に進んでいる、元の線の色（重なりの行でも線を切らない）
        var base: Color?
    }

    /// 重なって始まるものには、まだ続いている元の線を添える
    private func makeRows(_ segs: [DashboardBrief.AxisSegment], _ board: DayBoard) -> [Row] {
        var main: (color: Color, end: EpochMs)?
        return segs.map { g in
            let color: Color
            switch g.kind { case .item(let s): color = board.looks[s.id]?.tint ?? .blue; case .travel: color = .blue; case .gap: color = Color(.systemGray3) }
            let under = g.overlaps ? main.map { $0.end > g.start ? $0.color : nil } ?? nil : nil
            if under == nil || g.end > (main?.end ?? 0) { main = (color, g.end) }
            return Row(id: g.id, seg: g, base: under)
        }
    }

    var body: some View {
        let now = model.now
        let board = model.dayBoard(day, now: now), today = board.brief.phase == .today
        let plan = model.worldPlan(board, now: now, limit: nil, heroPlate: true)
        let trips = DashboardBrief.axisTrips(board.events, day: board.brief.day, to: model.time.addDays(board.brief.day, 1), home: "家", transit: board.transit)
        let rows = makeRows(DashboardBrief.axis(board.brief.stops, trips: trips, now: today ? now : nil), board)
        VStack(spacing: 0) {
            WorldView(map: plan.map, playing: shown && phase == .active, close: true, focus: at.flatMap { plan.places[$0] } ?? plan.map.hero?.s ?? 0, yaw: yaw, arrivals: arrivals)
                .frame(height: 300)
                .contentShape(Rectangle())
                .modifier(WorldDrag(yaw: $yaw))
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(rows) { r in row(r, board, now).id(r.id) }
                    // 最後の行も、上まで送れるように
                    Color.clear.frame(height: 260)
                }
                .scrollTargetLayout()
                .padding(.top, 10)
            }
            .scrollPosition(id: $at, anchor: .top)
            .background(Color(.systemGroupedBackground))
        }
        .overlay {
            if board.brief.stops.isEmpty {
                ContentUnavailableView("この先はあいています", systemImage: "flag", description: Text("右上の＋から足せます。")).padding(.top, 300)
            }
        }
        .onAppear {
            shown = true
            guard !placed else { return }
            placed = true
            at = rows.first { $0.seg.stop?.id == board.route.current?.id && $0.seg.stop != nil }?.id ?? rows.first { $0.seg.share(at: now) != nil }?.id ?? rows.first?.id
            Task { try? await Task.sleep(for: .milliseconds(250)); arrivals += 1 }
        }
        .onDisappear { shown = false }
        .navigationTitle(today ? "今日の流れ" : "この日の流れ")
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

    /// 左に時刻、真ん中に1本でつながる線、右に中身。長い予定ほど、少し背が高い
    @ViewBuilder
    private func row(_ r: Row, _ board: DayBoard, _ now: EpochMs) -> some View {
        let g = r.seg, today = board.brief.phase == .today, over = today && g.end <= now, share = today ? g.share(at: now) : nil
        switch g.kind {
        case .gap:
            AxisRow(time: model.hm(g.start), rail: .gap, height: 40 + min(24, Double(g.minutes) / 8), share: share, over: over, base: r.base) {
                Text(share != nil ? "いま・あと\(durationLabel(max(1, Int((g.end - now) / MINUTE))))あき" : "\(durationLabel(g.minutes))あき")
                    .font(.subheadline).foregroundStyle(share != nil ? Color.primary : Color.secondary)
            }
        case .travel(let ref, let to, let mode, let returning):
            let trip = share != nil ? board.moving : nil
            Button { nav.go(.leave(day, ref)) } label: {
                AxisRow(time: model.hm(g.start), rail: .travel, height: 58, share: share, over: over, base: r.base) {
                    HStack(spacing: 10) {
                        Image(systemName: mode.symbol).font(.body.weight(.semibold)).foregroundStyle(.blue).frame(width: 26)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("\(to)へ").font(.body.weight(.semibold)).foregroundStyle(over ? Color.secondary : Color.primary).lineLimit(1)
                            Text(trip.map { "あと\(lateText($0.minutesLeft(at: now)))・\(model.hm($0.arriveAt))着" } ?? "\(mode.label)で\(durationLabel(g.minutes))\(returning ? "・帰り道" : "")")
                                .font(.subheadline).foregroundStyle(trip != nil ? Color.blue : Color.secondary).monospacedDigit().lineLimit(1)
                        }
                    }
                }
            }
            .buttonStyle(PressableStyle())
            .contextMenu { if let trip { TripMenu(trip: trip, model: model, router: router) } else { RefMenu(ref: ref, model: model, router: router) } }
            .accessibilityIdentifier(trip != nil ? "route.trip" : "route.travel")
        case .item(let s):
            let look = board.looks[s.id] ?? StopLook(symbol: "circle.fill", tint: .blue), done = s.state == .done || s.state == .passed
            Button { nav.go(.item(day, s.ref)) } label: {
                AxisRow(time: model.stopStart(s, on: board.brief.day), rail: .item(look.tint), height: 60 + min(64, Double(g.minutes) / 4), share: s.state == .current ? share : nil, over: done, base: r.base) {
                    HStack(spacing: 10) {
                        Image(systemName: s.state == .done ? "checkmark" : look.symbol).font(.body.weight(.semibold)).foregroundStyle(done ? Color(.systemGray) : look.tint).frame(width: 26)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(s.title).font(.body.weight(.semibold)).foregroundStyle(done ? Color.secondary : Color.primary).lineLimit(2)
                            HStack(spacing: 6) {
                                Text(model.stopTime(s, on: board.brief.day)).monospacedDigit()
                                if let p = s.place, !p.isEmpty { Text(p).lineLimit(1) }
                            }
                            .font(.subheadline).foregroundStyle(s.state == .late ? Color.red : Color.secondary).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        if s.state == .current { Text("いま").font(.footnote.weight(.bold)).foregroundStyle(.white).padding(.horizontal, 9).padding(.vertical, 4).background(look.tint == .orange ? Color.orangeFill : look.tint, in: Capsule()) }
                    }
                }
            }
            .buttonStyle(PressableStyle())
            .contextMenu { RefMenu(ref: s.ref, model: model, router: router) }
        }
    }
}

/// 時間軸の1行。線は上下の行とすき間なくつながる
private struct AxisRow<Content: View>: View {
    enum Rail { case item(Color), travel, gap }
    var time: String
    var rail: Rail
    var height: Double
    var share: Double?
    var over: Bool
    /// 同時に進むもの：元の線を左に残して、もう1本を並べる
    var base: Color?
    @ViewBuilder var content: Content

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text(time).font(.system(.subheadline, design: .rounded).weight(.semibold)).monospacedDigit().foregroundStyle(share != nil ? Color.primary : Color.secondary)
                .frame(width: 52, alignment: .trailing).lineLimit(1).minimumScaleFactor(0.7).padding(.top, 9)
            HStack(spacing: 4) {
            if let base { Rectangle().fill(over ? base.opacity(0.35) : base).frame(width: 14) }
            ZStack(alignment: .top) {
                switch rail {
                case .item(let c): Rectangle().fill(over ? c.opacity(0.35) : c)
                case .travel: Rectangle().fill(over ? Color.blue.opacity(0.35) : Color.blue).overlay { FlowArrows(way: .down, tint: .white, step: 13, size: 7, line: 2.2, moving: !over) }
                case .gap:
                    Canvas { ctx, s in
                        var p = Path(); p.move(to: CGPoint(x: s.width / 2, y: 5)); p.addLine(to: CGPoint(x: s.width / 2, y: s.height))
                        ctx.stroke(p, with: .color(Color(.systemGray3)), style: StrokeStyle(lineWidth: 4, lineCap: .round, dash: [0.1, 9]))
                    }
                }
                // いまの位置
                if let share {
                    GeometryReader { g in
                        Circle().fill(.white).overlay { Circle().strokeBorder(Color.red, lineWidth: 5) }.frame(width: 20, height: 20)
                            .position(x: g.size.width / 2, y: min(g.size.height - 10, max(10, g.size.height * share)))
                            .animation(Motion.value, value: share)
                    }
                }
            }
            .frame(width: 14)
            }
            .frame(maxHeight: .infinity)
            content.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 8)
        }
        .frame(minHeight: height, alignment: .top)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.leading, 6).padding(.trailing, 16)
        .contentShape(Rectangle())
    }
}
