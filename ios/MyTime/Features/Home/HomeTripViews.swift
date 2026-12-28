import SwiftUI
import MyTimeCore

// 移動中：道を走る乗り物・弧の上を進む印・区間の一覧

/// 移動中の長押し
struct TripMenu: View {
    var trip: DashboardBrief.Transit
    var model: AppModel
    var router: Router

    var body: some View {
        if trip.phase == .moving {
            Button(trip.returning ? "家に着いた" : "着いた", systemImage: "checkmark") { change { model.tripArrived(trip.key) } }
            Button(trip.returning ? "まだ帰らない" : "まだ出ていない", systemImage: "pause.fill") { change { model.tripHeld(trip.key) } }
            Button("いま出発した", systemImage: "figure.walk") { change { model.tripLeft(trip.key) } }
        }
        if !trip.returning { RefMenu(ref: trip.ref, model: model, router: router) }
    }
    private func change(_ run: () -> Void) { withAnimation(Motion.value) { run() } }
}

// MARK: - 乗り物

/// 斜め後ろから見た乗り物。バス・電車・車は箱に、徒歩・自転車は台座に人を立てる
struct TripVehicle: View {
    var mode: TravelLeg.Mode
    var size: CGFloat

    var body: some View {
        Group {
            if mode == .walk || mode == .bike { StopPuck(symbol: mode.symbol, tint: .blue, size: size, current: true) } else { box }
        }
        .accessibilityHidden(true)
    }

    private var paint: Color {
        switch mode {
        case .bus: return .green
        case .train: return .blue
        case .subway: return .indigo
        default: return .teal
        }
    }

    private var box: some View {
        Canvas { ctx, s in
            let w = s.width, h = s.height
            func poly(_ p: [(CGFloat, CGFloat)]) -> Path {
                var path = Path(); path.addLines(p.map { CGPoint(x: $0.0 * w, y: $0.1 * h) }); path.closeSubpath(); return path
            }
            let car = mode == .car, rail = mode == .train || mode == .subway
            let top: CGFloat = car ? 0.52 : 0.26, bottom: CGFloat = 0.86, l: CGFloat = 0.08, r: CGFloat = 0.68
            let dx: CGFloat = 0.24, dy: CGFloat = car ? 0.12 : 0.17
            let glass = Color(white: 0.16)
            // 影
            ctx.fill(poly([(l - 0.03, 0.93), (r + 0.04, 0.93), (r + dx + 0.07, 0.8), (l + dx, 0.8)]), with: .color(.black.opacity(0.18)))
            // タイヤ（線路の乗り物は台車）
            for x in [l + 0.05, r - 0.17] { ctx.fill(Path(roundedRect: CGRect(x: x * w, y: 0.8 * h, width: 0.12 * w, height: (rail ? 0.09 : 0.13) * h), cornerRadius: w * 0.02), with: .color(Color(white: 0.12))) }
            func solid(_ y0: CGFloat, _ y1: CGFloat, _ x0: CGFloat, _ x1: CGFloat, _ ox: CGFloat, _ oy: CGFloat, _ color: Color) {
                let side = poly([(x1, y0), (x1 + ox, y0 - oy), (x1 + ox, y1 - oy), (x1, y1)]), roof = poly([(x0, y0), (x0 + ox, y0 - oy), (x1 + ox, y0 - oy), (x1, y0)])
                let back = poly([(x0, y0), (x1, y0), (x1, y1), (x0, y1)])
                let edge = StrokeStyle(lineWidth: w * 0.05, lineJoin: .round)
                for (p, shade, white) in [(side, 0.28, 0.0), (roof, 0.0, 0.35), (back, 0.0, 0.0)] {
                    ctx.fill(p, with: .color(color)); ctx.stroke(p, with: .color(color), style: edge)
                    if shade > 0 { ctx.fill(p, with: .color(.black.opacity(shade))); ctx.stroke(p, with: .color(.black.opacity(shade)), style: edge) }
                    if white > 0 { ctx.fill(p, with: .color(.white.opacity(white))) }
                }
            }
            if car {
                // 屋根のある所 → 車体
                solid(0.36, 0.56, l + 0.07, r - 0.05, 0.17, 0.09, paint)
                ctx.fill(poly([(l + 0.1, 0.4), (r - 0.08, 0.4), (r - 0.05, 0.54), (l + 0.07, 0.54)]), with: .color(glass))
                solid(0.58, 0.82, l, r, dx, dy, paint)
            } else {
                solid(top, 0.8, l, r, dx, dy, paint)
                // 後ろの窓と、横に並ぶ窓
                ctx.fill(Path(roundedRect: CGRect(x: (l + 0.06) * w, y: (top + 0.05) * h, width: (r - l - 0.12) * w, height: 0.21 * h), cornerRadius: w * 0.03), with: .color(glass))
                for i in 0..<3 {
                    let a = CGFloat(i) / 3 + 0.05, b = a + 0.24
                    ctx.fill(poly([(r + 0.02 + dx * a, top + 0.06 - dy * a), (r + 0.02 + dx * b, top + 0.06 - dy * b), (r + 0.02 + dx * b, top + 0.25 - dy * b), (r + 0.02 + dx * a, top + 0.25 - dy * a)]), with: .color(glass))
                }
                ctx.fill(poly([(l, 0.6), (r, 0.6), (r, 0.635), (l, 0.635)]), with: .color(.white.opacity(0.85)))
            }
            // 尾灯
            for x in [l + 0.02, r - 0.11] {
                ctx.fill(Path(roundedRect: CGRect(x: x * w, y: (bottom - 0.17) * h, width: 0.09 * w, height: 0.06 * h), cornerRadius: w * 0.015), with: .color(.red))
            }
        }
        .frame(width: size, height: size * 1.12)
    }
}

// MARK: - 弧

/// 出発から到着までの弧。乗り物の印が、いまの所まで進む
struct TripArc: View, Animatable {
    var trip: DashboardBrief.Transit
    var symbol: String
    var line: CGFloat = 18
    var share: Double
    var animatableData: Double { get { share } set { share = newValue } }

    var body: some View {
        Canvas { ctx, size in
            let k = line * 0.95, edge = k + 3
            let r = min(size.width / 2, size.height - edge) - edge, c = CGPoint(x: size.width / 2, y: size.height - edge)
            func arc(_ a: Double, _ b: Double) -> Path {
                var p = Path(); p.addArc(center: c, radius: r, startAngle: .degrees(180 + 180 * a), endAngle: .degrees(180 + 180 * b), clockwise: false); return p
            }
            func point(_ a: Double) -> CGPoint { CGPoint(x: c.x + r * CGFloat(cos(.pi * (1 + a))), y: c.y + r * CGFloat(sin(.pi * (1 + a)))) }
            func dot(_ p: CGPoint, _ r: CGFloat) -> Path { Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)) }
            ctx.stroke(arc(0, 1), with: .color(Color(.tertiarySystemFill)), style: StrokeStyle(lineWidth: line, lineCap: .round))
            ctx.stroke(arc(0, max(0.001, share)), with: .color(.blue), style: StrokeStyle(lineWidth: line, lineCap: .round))
            // 乗り換えの所
            let total = Double(max(1, trip.arriveAt - trip.leftAt))
            for l in trip.legs.dropLast() {
                let a = Double(l.end - trip.leftAt) / total
                if a > 0.02, a < 0.98 { ctx.fill(dot(point(a), line * 0.2), with: .color(a <= share ? .white : Color(.systemGray))) }
            }
            let p = point(share)
            ctx.fill(dot(p, k + 2), with: .color(.black.opacity(0.14)))
            ctx.fill(dot(p, k), with: .color(.white))
            var icon = ctx.resolve(Text(Image(systemName: symbol)).font(.system(size: k * 1.05, weight: .bold)))
            icon.shading = .color(.blue)
            ctx.draw(icon, at: p)
        }
        .accessibilityHidden(true)
    }
}

struct TripGauge: View {
    var trip: DashboardBrief.Transit
    var now: EpochMs
    var height: CGFloat = 160
    @Environment(AppModel.self) private var model
    @State private var share = 0.0

    var body: some View {
        let left = trip.minutesLeft(at: now), target = trip.share(at: now)
        VStack(spacing: 6) {
            ZStack(alignment: .bottom) {
                TripArc(trip: trip, symbol: trip.mode(at: now).symbol, share: share)
                VStack(spacing: 0) {
                    Text(lateText(left)).font(.system(size: 36, weight: .bold, design: .rounded)).monospacedDigit()
                        .contentTransition(.numericText()).animation(Motion.value, value: left)
                    Text(trip.late > 0 ? "\(trip.late)分遅れて到着" : "で到着").font(.subheadline.weight(.medium)).foregroundStyle(trip.late > 0 ? Color.red : Color.secondary)
                }
                .lineLimit(1).minimumScaleFactor(0.6)
                .padding(.horizontal, 64).padding(.bottom, 14)
            }
            .frame(maxWidth: 320).frame(height: height)
            HStack {
                Text(model.hm(trip.leftAt)); Spacer(); Text(model.hm(trip.arriveAt))
            }
            .font(.caption.weight(.medium)).monospacedDigit().foregroundStyle(.secondary).frame(maxWidth: 320)
        }
        .frame(maxWidth: .infinity)
        .onAppear { withAnimation(Motion.draw) { share = target } }
        .onChange(of: target) { _, v in withAnimation(Motion.draw) { share = v } }
    }
}

struct TripCard: View {
    var board: DayBoard
    var trip: DashboardBrief.Transit
    var now: EpochMs
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(HomeNavigator.self) private var nav

    var body: some View {
        Button { nav.go(.leave(board.brief.day, trip.ref)) } label: {
            VStack(spacing: 12) {
                HomeCardHead(.leave, title: trip.returning ? "帰り道" : "移動中", value: trip.to, look: (trip.mode(at: now).symbol, .blue))
                TripGauge(trip: trip, now: now)
                if trip.legs.count > 1 { chips }
            }
            .padding(16)
            .card(radius: 22)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .accessibilityIdentifier("dash.moving")
        .homeCard(.leave) { TripMenu(trip: trip, model: model, router: router) }
    }

    /// 区間：いまの所だけ色を付ける
    private var chips: some View {
        let here = trip.leg(at: now)?.id
        return HStack(spacing: 6) {
            ForEach(trip.legs.prefix(5)) { l in
                let on = l.id == here
                HStack(spacing: 4) {
                    Image(systemName: l.mode.symbol).font(.footnote.weight(.semibold))
                    Text("\(Int((l.end - l.start) / MINUTE))分").font(.subheadline.weight(.semibold)).monospacedDigit()
                }
                .foregroundStyle(on ? Color.white : now >= l.end ? Color.secondary : Color.primary)
                .lineLimit(1).minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, minHeight: 34)
                .background(on ? Color.blue : Color(.tertiarySystemFill), in: Capsule())
            }
        }
        .animation(Motion.value, value: here)
    }
}

/// 詳しい画面の中身（移動中）
struct TripSections: View {
    var trip: DashboardBrief.Transit
    var now: EpochMs
    var day: EpochMs
    @Environment(AppModel.self) private var model
    @Environment(HomeNavigator.self) private var nav

    var body: some View {
        Section { TripGauge(trip: trip, now: now, height: 176).padding(.vertical, 10) }
        Section {
            LayerRow(title: trip.from.isEmpty ? "出発" : trip.from, symbol: "circle.circle", tint: .gray, value: model.hm(trip.leftAt))
            ForEach(trip.legs) { l in
                LayerRow(title: [l.mode.label, l.line].compactMap { $0?.isEmpty == false ? $0 : nil }.joined(separator: "・") + (l.to.isEmpty ? "" : "　\(l.to)まで"), symbol: l.mode.symbol,
                         tint: l.id == trip.leg(at: now)?.id ? .blue : .gray, value: model.hm(l.start), strong: l.id == trip.leg(at: now)?.id)
            }
            LayerRow(title: trip.to, symbol: "flag.fill", tint: .indigo, value: model.hm(trip.arriveAt), strong: true)
        }
        Section {
            Button(trip.returning ? "家に着いた" : "着いた", systemImage: "checkmark") { withAnimation(Motion.value) { model.tripArrived(trip.key) }; if trip.returning { back() } }
                .accessibilityIdentifier("trip.arrived")
            Button(trip.returning ? "まだ帰らない" : "まだ出ていない", systemImage: "pause.fill") { withAnimation(Motion.value) { model.tripHeld(trip.key) }; if trip.returning { back() } }
                .accessibilityIdentifier("trip.held")
            if !trip.returning, case .event(let id) = trip.ref, let o = model.boardEvent(id, on: day), let place = AppleMaps.place(of: o.event) {
                Button("経路を見る", systemImage: "map.fill") { Task { await AppleMaps.openDirections(to: place) } }
            }
        } footer: { Text("出発の時刻と移動時間から計算しています。") }
        if !trip.returning {
            Section { Button("この予定を見る", systemImage: "calendar") { nav.go(.item(day, trip.ref)) } }
        }
    }
    private func back() { if !nav.path.isEmpty { nav.path.removeLast() } }
}
