import SwiftUI
import MyTimeCore

// 「家を出るまで」：残りの時間の中に、自由な時間・準備・余裕・移動がどう入るかを1本の弧で見せる

extension DashboardBrief.LeaveTimeline.Part {
    var label: String {
        switch self {
        case .free: return "自由"
        case .prep: return "準備"
        case .margin: return "余裕"
        case .travel: return "移動"
        }
    }
    var symbol: String {
        switch self {
        case .free: return "cup.and.saucer.fill"
        case .prep: return "tshirt.fill"
        case .margin: return "leaf.fill"
        case .travel: return "tram.fill"
        }
    }
    var tint: Color {
        switch self {
        case .free: return .teal
        case .prep: return .orange
        case .margin: return .yellow
        case .travel: return .blue
        }
    }
}

/// 半円の弧。左がいま、右が着く時刻。白い丸が家を出る所
struct LeaveArc: View, Animatable {
    var timeline: DashboardBrief.LeaveTimeline
    var line: CGFloat = 18
    /// どこまで描いたか（出てくるときに 0 → 1）
    var grow = 1.0
    var animatableData: Double { get { grow } set { grow = newValue } }

    var body: some View {
        let shares = timeline.shares(minimum: 0.07)
        Canvas { ctx, size in
            // 上と両端・下の丸い印が、枠で切れない大きさにする
            let edge = line * 0.72 + 3
            let r = min(size.width / 2, size.height - edge) - edge
            let c = CGPoint(x: size.width / 2, y: size.height - edge)
            func arc(_ from: Double, _ to: Double) -> Path {
                var p = Path()
                p.addArc(center: c, radius: r, startAngle: .degrees(180 + 180 * from), endAngle: .degrees(180 + 180 * to), clockwise: false)
                return p
            }
            func point(_ at: Double) -> CGPoint { CGPoint(x: c.x + r * CGFloat(cos(.pi * (1 + at))), y: c.y + r * CGFloat(sin(.pi * (1 + at)))) }
            ctx.stroke(arc(0, 1), with: .color(Color(.tertiarySystemFill)), style: StrokeStyle(lineWidth: line, lineCap: .round))
            var at = 0.0
            var leave: Double?
            for (i, seg) in timeline.segments.enumerated() where i < shares.count {
                let end = at + shares[i]
                if seg.part == .travel { leave = at }
                let gap = i + 1 < shares.count ? 0.008 : 0
                // 両端だけ丸く、間はまっすぐ切る
                if i == 0 { ctx.fill(dot(point(0), line / 2), with: .color(seg.part.tint)) }
                if i == shares.count - 1, grow >= 0.999 { ctx.fill(dot(point(1), line / 2), with: .color(seg.part.tint)) }
                if grow > at { ctx.stroke(arc(at, max(at, min(grow, end - gap))), with: .color(seg.part.tint), style: StrokeStyle(lineWidth: line, lineCap: .butt)) }
                at = end
            }
            // 出発の印は、線が届いたところで立つ
            if let leave, grow > leave {
                let p = point(leave), k = line * 0.72 * min(1, max(0.01, (grow - leave) / min(0.12, max(0.01, 1 - leave))))
                ctx.fill(dot(p, k + 2), with: .color(.black.opacity(0.14)))
                ctx.fill(dot(p, k), with: .color(.white))
                var icon = ctx.resolve(Text(Image(systemName: "figure.walk")).font(.system(size: k * 1.15, weight: .bold)))
                icon.shading = .color(Color.orangeFill)
                ctx.draw(icon, at: p)
            }
        }
        .accessibilityHidden(true)
    }

    private func dot(_ c: CGPoint, _ r: CGFloat) -> Path { Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)) }
}

/// 弧と、真ん中の大きな数字（カードと詳しい画面で共通）
struct LeaveGauge: View {
    var timeline: DashboardBrief.LeaveTimeline
    var today: Bool
    var now: EpochMs
    var height: CGFloat = 156
    @Environment(AppModel.self) private var model
    @State private var grow = 0.0

    var body: some View {
        // 予定が始まったあとは、残りも遅れも数えず、出発の時刻だけ
        let today = self.today && now < timeline.arriveAt
        let target = timeline.departs ? timeline.leaveAt : timeline.arriveAt
        let left = Int((target - now + MINUTE - 1) / MINUTE)
        let late = today && timeline.departs && left <= 0
        VStack(spacing: 6) {
            ZStack(alignment: .bottom) {
                LeaveArc(timeline: timeline, grow: grow)
                    .onAppear { withAnimation(Motion.draw) { grow = 1 } }
                VStack(spacing: 0) {
                    Text(today ? (left > 0 ? lateText(left) : timeline.departs ? "出発" : "いま") : model.hm(target))
                        .font(.system(size: 36, weight: .bold, design: .rounded)).monospacedDigit()
                        .foregroundStyle(late ? Color.red : today && left <= 15 ? Color.orange : Color.primary)
                        .contentTransition(.numericText()).animation(Motion.value, value: left)
                    Text(timeline.departs ? (late && left < 0 ? "\(lateText(-left))すぎています" : today ? "\(model.hm(target)) に出発" : "に出発") : "\(model.hm(target)) から")
                        .font(.subheadline.weight(.medium)).monospacedDigit().foregroundStyle(late ? Color.red : Color.secondary)
                }
                .lineLimit(1).minimumScaleFactor(0.6)
                .padding(.horizontal, 64).padding(.bottom, 12)
            }
            .frame(maxWidth: 320).frame(height: height)
            HStack {
                Text(today ? "いま" : model.hm(timeline.from))
                Spacer()
                Text(model.hm(timeline.arriveAt))
            }
            .font(.caption.weight(.medium)).monospacedDigit().foregroundStyle(.secondary)
            .frame(maxWidth: 320)
        }
        .frame(maxWidth: .infinity)
    }
}

/// 弧の色の見方：記号と分だけ
private struct LeaveLegend: View {
    var timeline: DashboardBrief.LeaveTimeline

    var body: some View {
        HStack(spacing: 8) {
            ForEach(timeline.segments.filter { $0.part != .free }) { s in
                HStack(spacing: 5) {
                    Image(systemName: s.part.symbol).font(.footnote.weight(.semibold)).foregroundStyle(s.part.tint)
                    Text("\(s.minutes)分").font(.subheadline.weight(.semibold)).monospacedDigit()
                }
                .lineLimit(1).minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, minHeight: 34)
                .background(s.part.tint.opacity(0.12), in: Capsule())
            }
        }
    }
}

struct LeaveCard: View {
    var board: DayBoard
    var timeline: DashboardBrief.LeaveTimeline
    var next: DashboardBrief.Next
    var now: EpochMs
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(HomeNavigator.self) private var nav

    var body: some View {
        let today = board.brief.phase == .today
        Button { nav.go(.leave(board.brief.day, nil)) } label: {
            VStack(spacing: 12) {
                HomeCardHead(.leave, title: timeline.departs ? (next.chained ? "出るまで" : nil) : today ? "次の予定まで" : "最初の予定", value: next.title)
                LeaveGauge(timeline: timeline, today: today, now: now)
                if timeline.departs { LeaveLegend(timeline: timeline) }
            }
            .padding(16)
            .card(radius: 22)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .accessibilityIdentifier("dash.event")
        .homeCard(.leave) { LeaveMenu(next: next, model: model, router: router) }
    }
}

/// 出発の長押し：予定の操作と、身支度の長さ
private struct LeaveMenu: View {
    var next: DashboardBrief.Next
    var model: AppModel
    var router: Router

    var body: some View {
        RefMenu(ref: next.ref, model: model, router: router)
        if next.leaveAt != nil, case .event(let id) = next.ref { Button("出発した", systemImage: "figure.walk") { withAnimation(Motion.value) { model.tripLeft(id) } } }
        if next.leaveAt != nil, !next.chained { PrepPicker() }
    }
}

/// 出る前の身支度の長さ（朝の準備の計画が無い外出で使う）
private struct PrepPicker: View {
    @AppStorage(HomePrefs.outPrep) private var minutes = HomePrefs.outPrepDefault

    var body: some View {
        Picker(selection: $minutes) {
            ForEach([0, 5, 10, 15, 20, 30, 45, 60], id: \.self) { Text($0 == 0 ? "なし" : "\($0)分").tag($0) }
        } label: { Label("身支度の長さ", systemImage: "tshirt") }
            .pickerStyle(.menu)
    }
}

// MARK: - 詳しい画面

struct DayLeaveDetail: View {
    var day: EpochMs
    var ref: DashboardBrief.Ref?
    var tick = Date.distantPast
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(HomeNavigator.self) private var nav
    /// 描き直しを起こすために見ておく（計算は model.leaveTimeline の中）
    @AppStorage(HomePrefs.outPrep) private var prep = HomePrefs.outPrepDefault

    var body: some View {
        let now = model.now
        let board = model.dayBoard(day, now: now)
        let next = target(board)
        let _ = prep
        List {
            if let trip = trip(board) {
                TripSections(trip: trip, now: now, day: board.brief.day)
            } else if let next {
                let t = model.leaveTimeline(for: next, on: board.brief.day, now: now)
                let today = board.brief.phase == .today
                Section {
                    LeaveGauge(timeline: t, today: today, now: now, height: 172).padding(.vertical, 10)
                }
                Section {
                    ForEach(t.segments) { s in
                        LayerRow(title: name(s.part), symbol: s.part.symbol, tint: s.part.tint, value: "\(model.hm(s.start))　\(durationLabel(s.minutes))")
                    }
                    LayerRow(title: next.place ?? next.title, symbol: "flag.fill", tint: .indigo, value: model.hm(next.start), strong: true)
                }
                if t.departs {
                    Section {
                        if today, let leave = next.leaveAt, abs(leave - model.now) <= 5 * MINUTE, case .event(let id) = next.ref { Button("出発した", systemImage: "figure.walk") { withAnimation(Motion.value) { model.tripLeft(id) } }.accessibilityIdentifier("trip.left") }
                        if let e = event(next.ref), let place = AppleMaps.place(of: e) {
                            Button("経路を見る", systemImage: "map.fill") { Task { await AppleMaps.openDirections(to: place) } }
                        }
                        if !next.chained { PrepPicker() }
                        Button { nav.go(.remind(board.brief.day, .belongings)) } label: {
                            HStack {
                                LayerRow(title: "持ち物", symbol: "bag.fill", tint: .brown,
                                         value: board.groups.first { $0.kind == .belongings }.map { "残り\($0.count)" } ?? "確認ずみ")
                                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                            }
                        }
                        .buttonStyle(.plain)
                    } footer: { if !next.chained { Text("朝の準備の計画がある日は、その時刻を使います。無いときは身支度の長さで計算します。") } }
                }
                Section {
                    Button("この予定を見る", systemImage: "calendar") { nav.go(.item(board.brief.day, next.ref)) }
                }
            } else {
                ContentUnavailableView("次に出かける予定はありません", systemImage: "house")
                    .listRowBackground(Color.clear)
            }
        }
        .navigationTitle(trip(board).map { $0.returning ? "帰り道" : "移動中" } ?? (next.map { $0.leaveAt == nil } == true ? "次の予定まで" : next?.chained == true ? "出るまで" : "家を出るまで"))
        .navigationBarTitleDisplayMode(.inline)
    }

    /// この画面で見ている予定への移動の途中か
    private func trip(_ board: DayBoard) -> DashboardBrief.Transit? {
        board.moving.flatMap { ref == nil || ref == $0.ref ? $0 : nil }
    }

    private func target(_ board: DayBoard) -> DashboardBrief.Next? {
        // 選んだ予定が消えたら、ほかの予定にすり替えない
        if case .event(let id)? = ref { return model.boardEvent(id, on: day).map { settled(DashboardBrief.nextOf($0), board) } }
        return board.brief.next.map { settled($0, board) }
    }

    /// もう着いているなら、出発は数えない
    private func settled(_ n: DashboardBrief.Next, _ board: DayBoard) -> DashboardBrief.Next {
        var n = n
        if let t = board.transit, t.phase == .arrived, t.ref == n.ref { n.leaveAt = nil }
        return n
    }

    private func event(_ ref: DashboardBrief.Ref) -> MTEvent? {
        guard case .event(let id) = ref else { return nil }
        let master = parseOccurrenceId(id)?.masterId ?? id
        return model.events.first { $0.id == master }
    }

    private func name(_ p: DashboardBrief.LeaveTimeline.Part) -> String {
        switch p {
        case .free: return "自由な時間"
        case .prep: return "準備を始める"
        case .margin: return "余裕"
        case .travel: return "出発"
        }
    }
}
