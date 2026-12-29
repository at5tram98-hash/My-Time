import SwiftUI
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
            Image(systemName: leg.mode.symbol).font(large ? .caption.weight(.bold) : .system(size: 9, weight: .bold))
            Text(leg.badge).font(large ? .subheadline.weight(.bold) : .caption.weight(.bold)).monospacedDigit().lineLimit(1)
        }
        .foregroundStyle(leg.paint.inkOnFill)
        .padding(.horizontal, large ? 8 : 6).padding(.vertical, large ? 4 : 2.5)
        .background(leg.paint, in: RoundedRectangle(cornerRadius: large ? 7 : 5, style: .continuous))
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

    @Environment(AppModel.self) private var model
    @State private var opened: Set<String> = []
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
                segment(l, depart: times[i].depart, arrive: times[i].arrive)
            }
            if let last = route.legs.last {
                node(name: last.to, placeholder: "着く所", arrive: times.last?.arrive, depart: nil, wait: 0, platform: nil, above: last, below: nil,
                     past: false, tap: onTap.map { f in { f(last) } })
            }
        }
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

    private func segment(_ l: RouteLeg, depart: Int, arrive: Int) -> some View {
        let now = minute.map { $0 >= depart && $0 < arrive } ?? false
        let share = minute.map { min(1, max(0, Double($0 - depart) / Double(max(1, arrive - depart)))) } ?? 0
        let open = opened.contains(l.id)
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
        }
        .fixedSize(horizontal: false, vertical: true)
        .opacity(passed(arrive) ? 0.55 : 1)
    }

    private func ride(_ l: RouteLeg, now: Bool, left: Int, open: Bool) -> some View {
        let between = l.between
        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 7) {
                RouteBadge(leg: l, large: true)
                if let o = l.operatorName { Text(o).font(.subheadline.weight(.medium)) }
                if let h = l.headsign { Text("\(h)行き").font(.subheadline).foregroundStyle(.secondary).lineLimit(1) }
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
        .padding(.horizontal, 11).padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(l.paint.opacity(now ? 0.2 : 0.11), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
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
            RouteStrip(route: route, large: true)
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
