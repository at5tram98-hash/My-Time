import SwiftUI
import UIKit
import MyTimeCore

extension RouteLeg {
    var paint: Color { Color(hex: tint) }
}

// MARK: - 部品（路線の札・要約の1列）

/// 路線の札（路線の色の角丸に、乗り物の絵と系統・路線名）
struct RouteBadge: View {
    var leg: RouteLeg
    var large = false

    var body: some View {
        HStack(spacing: large ? 5 : 3) {
            Image(systemName: leg.mode.symbol).font(large ? .caption2.weight(.bold) : .system(size: 8, weight: .bold))
            Text(leg.badge).font(large ? .caption.weight(.semibold) : .caption2.weight(.semibold)).monospacedDigit().lineLimit(1)
        }
        .foregroundStyle(leg.paint.inkOnFill)
        .padding(.horizontal, large ? 6 : 5).padding(.vertical, large ? 2.5 : 2)
        .background(leg.paint, in: RoundedRectangle(cornerRadius: large ? 6 : 4, style: .continuous))
    }
}

/// 経路の要約：徒歩5 › 46 › 烏丸線 › 徒歩3（入りきらなければ折り返す）
struct RouteStrip: View {
    var route: SubRoute
    var large = false

    var body: some View {
        FlowLayout(spacing: large ? 6 : 4) {
            ForEach(Array(route.legs.enumerated()), id: \.element.id) { i, l in
                HStack(spacing: large ? 6 : 4) {
                    if l.mode.isRide {
                        RouteBadge(leg: l, large: large)
                    } else {
                        HStack(alignment: .lastTextBaseline, spacing: 1) {
                            Image(systemName: l.mode.symbol).font(large ? .body : .footnote)
                            Text("\(l.minutes)").font(large ? .footnote.weight(.semibold) : .caption2.weight(.semibold)).monospacedDigit()
                        }
                        .foregroundStyle(l.mode == .walk ? Color.secondary : l.paint)
                        .padding(.vertical, large ? 3 : 1)
                    }
                    if i < route.legs.count - 1 { Image(systemName: "chevron.right").font(.system(size: large ? 10 : 8, weight: .bold)).foregroundStyle(.tertiary) }
                }
            }
        }
    }
}

// MARK: - 経路の図（縦の線に、乗る所・降りる所・乗り換え）

/// 時刻・線・場所の3列。線は路線の色、歩きは点線。いまの位置に印を出す。
struct RouteTimeline: View {
    var route: SubRoute
    /// 経路の始まり
    var start: EpochMs
    /// いまの分（経路の始まりから）。出さないときは nil
    var minute: Int?
    /// 区間を押したとき（編集画面）
    var onTap: ((RouteLeg) -> Void)?
    /// 区間を並べ替えるとき（編集画面。from の区間を to の位置へ）
    var onMove: ((Int, Int) -> Void)?
    /// 並べ替えのドラッグ中（外側のスクロールを止める）
    var onDragging: ((Bool) -> Void)?

    @Environment(AppModel.self) private var model
    @State private var opened: Set<String> = []
    /// 並べ替え中の区間と、指の上下
    @State private var draggingId: String?
    @State private var dragY: CGFloat = 0
    @State private var dragAnchor: CGFloat = 0
    @State private var dragLocationY: CGFloat = 0
    @State private var legFrames: [String: CGRect] = [:]
    private static let timeWidth: CGFloat = 46
    private static let railWidth: CGFloat = 28

    var body: some View {
        let times = route.times()
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(route.legs.enumerated()), id: \.element.id) { i, l in
                node(name: l.from, placeholder: i == 0 ? "出発する所" : l.mode.isRide ? "乗る所" : "降りる所",
                     arrive: i > 0 ? times[i - 1].arrive : nil, depart: times[i].depart, wait: i > 0 ? l.wait : 0,
                     platform: l.platform, above: i > 0 ? route.legs[i - 1] : nil, below: l,
                     past: passed(times[i].depart), tap: onTap.map { f in { f(l) } })
                segment(l, index: i, depart: times[i].depart, arrive: times[i].arrive)
            }
            if let last = route.legs.last {
                node(name: last.to, placeholder: "着く所", arrive: times.last?.arrive, depart: nil, wait: 0, platform: nil, above: last, below: nil,
                     past: false, tap: onTap.map { f in { f(last) } })
            }
        }
        .onPreferenceChange(RouteLegFrameKey.self) { legFrames = $0 }
        .animation(Motion.value, value: opened)
    }

    private func clock(_ m: Int) -> String { model.hm(start + EpochMs(m) * MINUTE) }
    private func passed(_ m: Int) -> Bool { minute.map { $0 >= m } ?? false }

    // MARK: 乗る所・降りる所

    private func node(name: String, placeholder: String, arrive: Int?, depart: Int?, wait: Int, platform: String?, above: RouteLeg?, below: RouteLeg?,
                      past: Bool, tap: (() -> Void)?) -> some View {
        let end = above == nil || below == nil
        return HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .trailing, spacing: 1) {
                // 着いてから待つときだけ、着く時刻と出る時刻を両方出す
                if let arrive, depart == nil || arrive != depart {
                    Text(clock(arrive)).font(depart == nil ? .subheadline.weight(.bold) : .caption).foregroundStyle(depart == nil ? .primary : .secondary)
                }
                if let depart { Text(clock(depart)).font(.subheadline.weight(.bold)) }
            }
            .monospacedDigit().fixedSize().frame(width: Self.timeWidth, alignment: .trailing)
            ZStack {
                VStack(spacing: 0) {
                    rail(above).frame(maxHeight: .infinity)
                    rail(below).frame(maxHeight: .infinity)
                }
                if below == nil {
                    Image(systemName: "mappin.circle.fill").font(.system(size: 24)).symbolRenderingMode(.palette)
                        .foregroundStyle(.white, Color.red)
                } else {
                    let ring = above.map { $0.mode.isRide ? $0 : below ?? $0 } ?? below
                    Circle().fill(Color(.systemBackground)).frame(width: end ? 16 : 14, height: end ? 16 : 14)
                        .overlay(Circle().strokeBorder(end ? Color.primary : ring?.paint ?? .gray, lineWidth: end ? 4 : 3))
                }
            }
            .frame(width: Self.railWidth)
            VStack(alignment: .leading, spacing: 3) {
                Text(name.isEmpty ? placeholder : name).font(.body.weight(.semibold)).lineLimit(2)
                    .foregroundStyle(name.isEmpty ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.primary))
                if wait > 0 || platform != nil {
                    HStack(spacing: 6) {
                        if let platform {
                            Text(platform).font(.caption.weight(.semibold)).padding(.horizontal, 6).padding(.vertical, 2)
                                .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                        }
                        if wait > 0 { Label("\(wait)分待つ", systemImage: "clock").labelStyle(CompactLabel()).font(.caption).foregroundStyle(.secondary) }
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .frame(minHeight: 44)
        .fixedSize(horizontal: false, vertical: true)
        .opacity(past ? 0.55 : 1)
        .contentShape(Rectangle())
        .onTapGesture { tap?() }
        .allowsHitTesting(tap != nil)
    }

    // MARK: 乗っている間・歩いている間

    private func segment(_ l: RouteLeg, index: Int, depart: Int, arrive: Int) -> some View {
        let now = minute.map { $0 >= depart && $0 < arrive } ?? false
        let share = minute.map { min(1, max(0, Double($0 - depart) / Double(max(1, arrive - depart)))) } ?? 0
        let open = opened.contains(l.id)
        let canReorder = onMove != nil && route.legs.count > 1
        return HStack(alignment: .center, spacing: 10) {
            Color.clear.frame(width: Self.timeWidth, height: 1)
            rail(l).frame(width: Self.railWidth).frame(maxHeight: .infinity)
                .overlay {
                    // いまの位置
                    if now {
                        GeometryReader { g in
                            Circle().fill(Color.blue).frame(width: 16, height: 16)
                                .overlay(Circle().strokeBorder(.white, lineWidth: 3))
                                .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
                                .position(x: g.size.width / 2, y: 6 + (g.size.height - 12) * share)
                        }
                    }
                }
            Group {
                if l.mode.isRide { ride(l, now: now, left: arrive - (minute ?? arrive), open: open) } else { walk(l, now: now, left: arrive - (minute ?? arrive)) }
            }
            .padding(.vertical, 6)
            if canReorder { reorderHandle(l, index: index) }
        }
        .fixedSize(horizontal: false, vertical: true)
        .opacity(draggingId == l.id ? 0.92 : (passed(arrive) ? 0.55 : 1))
        .background {
            GeometryReader { g in
                Color.clear.preference(key: RouteLegFrameKey.self, value: [l.id: g.frame(in: .global)])
            }
        }
        .offset(y: draggingId == l.id ? dragY : 0)
        .zIndex(draggingId == l.id ? 1 : 0)
        .background(draggingId != nil && hoverId(at: dragLocationY) == l.id && draggingId != l.id ? Color.accentColor.opacity(0.08) : Color.clear,
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    /// 灰色の三本線。つかんで上下に動かすと並べ替える
    private func reorderHandle(_ l: RouteLeg, index: Int) -> some View {
        ReorderPanHandle(
            active: draggingId == l.id,
            identifier: "route.reorder.\(index)",
            onBegan: {
                draggingId = l.id
                dragAnchor = 0
                onDragging?(true)
            },
            onMoved: { y, dy in
                draggingId = l.id
                dragY = dy
                dragLocationY = y
            },
            onEnded: { y, commit in
                if commit, let onMove,
                   let from = route.legs.firstIndex(where: { $0.id == l.id }),
                   let to = hoverIndex(at: y), from != to {
                    onMove(from, to)
                }
                draggingId = nil
                dragY = 0
                dragAnchor = 0
                dragLocationY = 0
                onDragging?(false)
            }
        )
        .frame(width: 28, height: 44)
        .accessibilityAction(named: "上へ") { if index > 0 { onMove?(index, index - 1) } }
        .accessibilityAction(named: "下へ") { if index + 1 < route.legs.count { onMove?(index, index + 1) } }
    }

    private func hoverIndex(at y: CGFloat) -> Int? {
        route.legs.indices.min { a, b in
            abs((legFrames[route.legs[a].id]?.midY ?? 0) - y) < abs((legFrames[route.legs[b].id]?.midY ?? 0) - y)
        }
    }

    private func hoverId(at y: CGFloat) -> String? {
        hoverIndex(at: y).map { route.legs[$0].id }
    }

    private func ride(_ l: RouteLeg, now: Bool, left: Int, open: Bool) -> some View {
        let between = l.between
        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 7) {
                RouteBadge(leg: l, large: true)
                if let o = l.operatorName { Text(o).font(.caption.weight(.medium)) }
                if let h = l.headsign { Text("\(h)行き").font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                Spacer(minLength: 0)
                if onTap != nil { Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary) }
            }
            let facts = [l.stops.map { "\($0)\(l.mode == .bus ? "停留所" : "駅")" }, durationLabel(l.minutes), now ? "あと\(durationLabel(max(1, left)))" : nil].compactMap(\.self).joined(separator: "・")
            HStack(spacing: 4) {
                Text(facts).font(.footnote.weight(now ? .semibold : .regular)).foregroundStyle(now ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary)).monospacedDigit()
                if !between.isEmpty && onTap == nil {
                    Image(systemName: "chevron.down").font(.caption2.weight(.bold)).foregroundStyle(.secondary).rotationEffect(.degrees(open ? 180 : 0))
                }
            }
            if open {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(between, id: \.self) { s in
                        HStack(spacing: 7) {
                            Circle().strokeBorder(l.paint, lineWidth: 2).frame(width: 7, height: 7)
                            Text(s).font(.footnote)
                        }
                    }
                }
                .transition(.opacity)
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(l.paint.opacity(now ? 0.14 : 0.07), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture {
            if let onTap { onTap(l) }
            else if open { opened.remove(l.id) } else { opened.insert(l.id) }
        }
        .allowsHitTesting(onTap != nil || !between.isEmpty)
    }

    private func walk(_ l: RouteLeg, now: Bool, left: Int) -> some View {
        HStack(spacing: 7) {
            Image(systemName: l.mode.symbol).font(.subheadline).foregroundStyle(l.mode == .walk ? .secondary : l.paint).frame(width: 20)
            Text("\(l.mode.label) \(durationLabel(l.minutes))" + (now ? "・あと\(durationLabel(max(1, left)))" : ""))
                .font(.subheadline.weight(now ? .semibold : .regular)).foregroundStyle(now ? .primary : .secondary).monospacedDigit()
            Spacer(minLength: 0)
            if onTap != nil { Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary) }
        }
        .padding(.leading, 2).frame(minHeight: 40)
        .contentShape(Rectangle())
        .onTapGesture { onTap?(l) }
        .allowsHitTesting(onTap != nil)
    }

    @ViewBuilder
    private func rail(_ l: RouteLeg?) -> some View {
        if let l {
            if l.mode == .walk {
                DotLine().stroke(Color(.systemGray3), style: StrokeStyle(lineWidth: 5, lineCap: .round, dash: [0.01, 9])).frame(width: 5)
            } else {
                Rectangle().fill(l.paint).frame(width: 7)
            }
        } else {
            Color.clear.frame(width: 7)
        }
    }

    private struct DotLine: Shape {
        func path(in r: CGRect) -> Path { Path { p in p.move(to: CGPoint(x: r.midX, y: r.minY + 4)); p.addLine(to: CGPoint(x: r.midX, y: r.maxY)) } }
    }
}

private struct RouteLegFrameKey: PreferenceKey {
    static var defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { $1 })
    }
}

/// 灰色の三本線。ScrollView の中でも縦のドラッグを拾う
private struct ReorderPanHandle: UIViewRepresentable {
    var active: Bool
    var identifier: String
    var onBegan: () -> Void
    var onMoved: (CGFloat, CGFloat) -> Void
    var onEnded: (CGFloat, Bool) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onBegan: onBegan, onMoved: onMoved, onEnded: onEnded) }

    func makeUIView(context: Context) -> UIView {
        let box = HandleView()
        box.backgroundColor = .clear
        box.isAccessibilityElement = true
        box.accessibilityIdentifier = identifier
        box.accessibilityLabel = "区間を並べ替え"
        box.accessibilityHint = "上下に動かして順番を変えます"
        box.accessibilityTraits = .button
        box.coordinator = context.coordinator
        let image = UIImageView(image: UIImage(systemName: "line.3.horizontal"))
        image.tintColor = .tertiaryLabel
        image.translatesAutoresizingMaskIntoConstraints = false
        image.tag = 7
        box.addSubview(image)
        NSLayoutConstraint.activate([
            image.centerXAnchor.constraint(equalTo: box.centerXAnchor),
            image.centerYAnchor.constraint(equalTo: box.centerYAnchor),
        ])
        let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.pan(_:)))
        pan.maximumNumberOfTouches = 1
        pan.cancelsTouchesInView = true
        pan.delegate = context.coordinator
        box.addGestureRecognizer(pan)
        context.coordinator.pan = pan
        return box
    }

    func updateUIView(_ box: UIView, context: Context) {
        context.coordinator.onBegan = onBegan
        context.coordinator.onMoved = onMoved
        context.coordinator.onEnded = onEnded
        box.accessibilityIdentifier = identifier
        (box.viewWithTag(7) as? UIImageView)?.tintColor = active ? .secondaryLabel : .tertiaryLabel
        context.coordinator.attach(from: box)
        // 並べ替え中は、親のスクロールを止める
        context.coordinator.setScrollEnabled(!active && !context.coordinator.panning, from: box)
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var onBegan: () -> Void
        var onMoved: (CGFloat, CGFloat) -> Void
        var onEnded: (CGFloat, Bool) -> Void
        var panning = false
        weak var pan: UIPanGestureRecognizer?
        init(onBegan: @escaping () -> Void, onMoved: @escaping (CGFloat, CGFloat) -> Void, onEnded: @escaping (CGFloat, Bool) -> Void) {
            self.onBegan = onBegan; self.onMoved = onMoved; self.onEnded = onEnded
        }
        func attach(from box: UIView) {
            var view: UIView? = box
            while let current = view {
                if let scroll = current as? UIScrollView {
                    scroll.delaysContentTouches = false
                }
                view = current.superview
            }
        }
        func setScrollEnabled(_ on: Bool, from box: UIView) {
            var view: UIView? = box
            while let current = view {
                if let scroll = current as? UIScrollView { scroll.isScrollEnabled = on }
                view = current.superview
            }
        }
        /// 三本線の上の縦ドラッグは、外側のスクロールより先に取る
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            otherGestureRecognizer is UIPanGestureRecognizer && otherGestureRecognizer !== gestureRecognizer
        }
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            false
        }
        @objc func pan(_ g: UIPanGestureRecognizer) {
            let y = g.location(in: nil).y
            let dy = g.translation(in: nil).y
            switch g.state {
            case .began:
                panning = true
                if let box = g.view { setScrollEnabled(false, from: box) }
                onBegan()
            case .changed:
                onMoved(y, dy)
            case .ended:
                panning = false
                if let box = g.view { setScrollEnabled(true, from: box) }
                onEnded(y, true)
            case .cancelled, .failed:
                panning = false
                if let box = g.view { setScrollEnabled(true, from: box) }
                onEnded(y, false)
            default: break
            }
        }
    }

    /// 三本線に触れた時点で外側のスクロールを止め、並べ替えを優先する
    final class HandleView: UIView {
        weak var coordinator: Coordinator?
        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
            coordinator?.setScrollEnabled(false, from: self)
            super.touchesBegan(touches, with: event)
        }
        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
            if coordinator?.panning != true { coordinator?.setScrollEnabled(true, from: self) }
            super.touchesEnded(touches, with: event)
        }
        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
            if coordinator?.panning != true { coordinator?.setScrollEnabled(true, from: self) }
            super.touchesCancelled(touches, with: event)
        }
    }
}

// MARK: - 経路の詳細

/// 詳細スケジュールの中の経路を開いた画面：所要・要約・いますること・地図・区間の図
struct RouteDetailSheet: View {
    @State var item: SubItem
    /// 予定の始まりと長さ（分）
    var base: EpochMs
    var total: Int
    var nearby: [PlaceValue] = []
    var save: (SubItem) -> Void
    var delete: () -> Void
    @State private var editing = false
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    private var start: EpochMs { base + EpochMs(item.startMin) * MINUTE }

    var body: some View {
        let route = item.route ?? SubRoute(legs: [])
        NavigationStack {
            ScrollView {
                TimelineView(.periodic(from: .now, by: 20)) { ctx in
                    let minute = Int(floor(Double(model.time.ms(ctx.date) - start) / Double(MINUTE)))
                    VStack(alignment: .leading, spacing: 14) {
                        RouteSummary(route: route, start: start)
                        if minute >= -30, let g = route.guide(minute: minute) { RouteGuide(guide: g, minute: minute, start: start) }
                        RouteMap(route: route)
                        RouteTimeline(route: route, start: start, minute: minute >= 0 && minute < route.minutes ? minute : nil)
                            .padding(.leading, 6).padding(.trailing, 12).padding(.vertical, 12)
                            .card()
                    }
                }
                .padding(.horizontal, 16).padding(.bottom, 24)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle(item.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("閉じる") { dismiss() } }
                ToolbarItem(placement: .primaryAction) { Button("編集") { editing = true } }
            }
            .sheet(isPresented: $editing) {
                RouteEditor(item: item, base: base, total: total, isNew: false, nearby: nearby,
                            onSave: { item = $0; save($0) }, onDelete: { delete(); dismiss() }).environment(model)
            }
        }
    }
}

/// 所要（大きく）・時刻・要約・乗り換えと運賃
struct RouteSummary: View {
    var route: SubRoute
    var start: EpochMs
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(durationLabel(route.minutes)).font(.system(size: 34, weight: .bold, design: .rounded)).monospacedDigit()
                    .contentTransition(.numericText())
                Spacer(minLength: 8)
                Text("\(model.hm(start)) – \(model.hm(start + EpochMs(route.minutes) * MINUTE))").font(.title3.weight(.semibold)).monospacedDigit()
                    .contentTransition(.numericText())
            }
            .lineLimit(1).minimumScaleFactor(0.7)
            RouteStrip(route: route)
            if !facts.isEmpty { Text(facts).font(.subheadline).foregroundStyle(.secondary).monospacedDigit() }
        }
        .animation(Motion.value, value: route.minutes)
        .padding(.top, 4)
    }

    private var facts: String {
        var out: [String] = []
        if route.legs.contains(where: \.mode.isRide) { out.append(route.transfers == 0 ? "乗り換えなし" : "乗り換え\(route.transfers)回") }
        if route.walkMinutes > 0 { out.append("徒歩\(route.walkMinutes)分") }
        if let f = route.fare { out.append("\(f.formatted())円") }
        return out.joined(separator: "・")
    }
}

/// いますること（どこで何に乗る・どこで降りる・あと何分）
struct RouteGuide: View {
    var guide: (text: String, leg: RouteLeg, at: Int)
    var minute: Int
    var start: EpochMs
    @Environment(AppModel.self) private var model

    var body: some View {
        let ink = guide.leg.paint.inkOnFill
        HStack(spacing: 12) {
            Image(systemName: guide.leg.mode.symbol).font(.title2.weight(.semibold)).frame(width: 34)
            VStack(alignment: .leading, spacing: 1) {
                Text(guide.text).font(.headline).lineLimit(2)
                Text(model.hm(start + EpochMs(guide.at) * MINUTE)).font(.subheadline.weight(.medium)).opacity(0.85)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 0) {
                Text("あと").font(.caption.weight(.semibold)).opacity(0.85)
                Text(durationLabel(max(1, guide.at - minute))).font(.title2.weight(.bold)).contentTransition(.numericText())
            }
        }
        .monospacedDigit()
        .foregroundStyle(ink)
        .padding(.horizontal, 14).padding(.vertical, 12)
        .background(guide.leg.paint, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}
