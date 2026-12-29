import SwiftUI
import MapKit
import MyTimeCore

/// 経路を入れる画面。上に出発と到着、時刻、行き方の目安。下に区間の図（押すと直せる）と、乗り物を足すボタン。
struct RouteEditor: View {
    var item: SubItem
    /// 予定の始まりと長さ（分）
    var base: EpochMs
    var total: Int
    var isNew: Bool
    /// 予定の場所など、出発・到着の候補
    var nearby: [PlaceValue] = []
    var onSave: (SubItem) -> Void
    var onDelete: () -> Void

    enum Anchor: Hashable { case depart, arrive }
    private enum End: String, Identifiable { case from, to; var id: String { rawValue } }

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var loaded = false
    @State private var legs: [RouteLeg] = []
    @State private var from = PlaceValue(name: "")
    @State private var to = PlaceValue(name: "")
    @State private var title = ""
    @State private var fare: Int?
    @State private var anchor: Anchor = .depart
    /// 選んだ時刻（予定の始まりからの分。出発か到着か）
    @State private var at = 0
    @State private var picking: End?
    @State private var editing: RouteLeg?
    @State private var estimates: [AppleMaps.Mode: Int] = [:]
    @State private var estimating = false
    @State private var drafting: AppleMaps.Mode?
    @State private var replacing: AppleMaps.Mode?
    @State private var message: String?
    @State private var stops: [String] = []
    @State private var confirmDelete = false
    /// 経路の並べ替え中は、外側のスクロールを止める
    @State private var reordering = false
    @FocusState private var typing: Bool

    /// 出発・到着の名前を入れて、つながりを整えた経路
    private var route: SubRoute {
        var xs = legs
        if let i = xs.indices.first, xs[i].from.isEmpty { xs[i].from = from.name }
        if let i = xs.indices.last, xs[i].to.isEmpty { xs[i].to = to.name }
        return SubRoute(legs: xs, fare: fare)
    }
    private var startMin: Int { anchor == .depart ? at : at - route.minutes }
    private var start: EpochMs { base + EpochMs(startMin) * MINUTE }
    /// 予定の始まりより前・終わりより後にはみ出す分
    private var early: Int { max(0, -startMin) }
    private var late: Int { max(0, startMin + route.minutes - total) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    endpoints
                    timeRow
                    if !from.name.isEmpty && !to.name.isEmpty { ways }
                    if legs.isEmpty {
                        if from.name.isEmpty || to.name.isEmpty {
                            Text("出発と到着を選ぶか、乗る物を足してください").font(.subheadline).foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity).padding(.top, 4)
                        }
                    } else {
                        RouteSummary(route: route.tidied(), start: start)
                        if early > 0 || late > 0 { warning }
                        RouteTimeline(route: shown, start: start, onTap: { leg in typing = false; editing = legs.first { $0.id == leg.id } },
                                      onMove: { from, to in reorder(from: from, to: to) },
                                      onDragging: { reordering = $0 })
                            .padding(.leading, 6).padding(.trailing, 8).padding(.vertical, 12)
                            .card()
                    }
                    adder
                    if !legs.isEmpty { extras }
                    if !isNew {
                        Button(role: .destructive) { confirmDelete = true } label: {
                            Text("経路を外す").font(.body.weight(.medium)).frame(maxWidth: .infinity, minHeight: 48).card()
                        }
                        .buttonStyle(PressableStyle())
                    }
                }
                .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 32)
                .animation(Motion.value, value: legs)
            }
            .scrollDismissesKeyboard(.interactively)
            .scrollDisabled(reordering)
            .background(Color(.systemGroupedBackground))
            .navigationTitle(isNew ? "経路を追加" : "経路")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("キャンセル") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isNew ? "追加" : "保存", action: save).fontWeight(.semibold).disabled(legs.isEmpty || startMin >= total)
                }
            }
            .sheet(item: $picking) { end in
                RoutePlacePicker(title: end == .from ? "出発" : "到着", suggestions: suggestions) { p in set(p, for: end) }.environment(model)
            }
            .sheet(item: $editing) { leg in legEditor(leg) }
            .confirmationDialog("いまの区間を入れ替えますか？", isPresented: Binding(get: { replacing != nil }, set: { if !$0 { replacing = nil } }), titleVisibility: .visible) {
                Button("入れ替える", role: .destructive) { if let m = replacing { Task { await draft(m) } } }
            }
            .confirmationDialog("この経路を外しますか？", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("外す", role: .destructive) { onDelete(); dismiss() }
            }
            .onAppear(perform: load)
            .task(id: "\(from.name)|\(from.address)|\(to.name)|\(to.address)") { await estimate() }
            .sensoryFeedback(.selection, trigger: legs.count)
        }
        .interactiveDismissDisabled(isNew ? !legs.isEmpty : legs != (item.route?.legs ?? []))
    }

    /// 図に出す形（名前の空きだけをとなりから埋める。区間はまとめない）
    private var shown: SubRoute {
        var r = route
        for i in r.legs.indices {
            if r.legs[i].from.isEmpty, i > 0 { r.legs[i].from = r.legs[i - 1].to }
            // 先頭の行き先が空のときは、次が出発地と同じなら埋めない（車を先頭に足した直後）
            if r.legs[i].to.isEmpty, i + 1 < r.legs.count {
                let next = r.legs[i + 1].from
                if !(i == 0 && (next.isEmpty || next == from.name)) { r.legs[i].to = next }
            }
        }
        return r
    }

    // MARK: 出発と到着

    private var endpoints: some View {
        HStack(spacing: 12) {
            VStack(spacing: 5) {
                Circle().strokeBorder(Color.primary, lineWidth: 4).frame(width: 15, height: 15)
                ForEach(0..<3, id: \.self) { _ in Circle().fill(Color(.systemGray3)).frame(width: 4, height: 4) }
                Image(systemName: "mappin.circle.fill").font(.system(size: 19)).foregroundStyle(.white, Color.red)
            }
            .frame(width: 22)
            VStack(spacing: 0) {
                field(from.name, "出発", .from)
                Divider()
                field(to.name, "到着", .to)
            }
            Button {
                withAnimation(Motion.pop) { swap(&from, &to); legs = SubRoute(legs: legs).reversed().legs }
            } label: {
                Image(systemName: "arrow.up.arrow.down").font(.body.weight(.semibold)).frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(PressableStyle())
            .disabled(from.name.isEmpty && to.name.isEmpty)
            .accessibilityIdentifier("route.swap")
        }
        .padding(.leading, 14).padding(.trailing, 6).padding(.vertical, 4)
        .card()
    }

    private func field(_ name: String, _ prompt: String, _ end: End) -> some View {
        Button { typing = false; picking = end } label: {
            Text(name.isEmpty ? prompt : name).font(.body.weight(name.isEmpty ? .regular : .semibold))
                .foregroundStyle(name.isEmpty ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary)).lineLimit(1)
                .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("route.\(end.rawValue)")
    }

    // MARK: 時刻

    private var timeRow: some View {
        HStack(spacing: 10) {
            GlassSegmented(items: [.init(value: Anchor.depart, title: "出発"), .init(value: .arrive, title: "到着")], selection: Binding(get: { anchor }, set: { a in
                guard a != anchor else { return }
                // 選び方を変えても、経路の時刻は動かさない
                at = a == .arrive ? startMin + route.minutes : startMin
                anchor = a
            }))
            .frame(maxWidth: 190)
            Spacer(minLength: 0)
            DatePicker("時刻", selection: Binding(get: { model.time.date(base + EpochMs(at) * MINUTE) }, set: { at = minutes(of: $0) }), displayedComponents: .hourAndMinute)
                .labelsHidden()
        }
    }

    /// 選んだ時刻を、予定の始まりからの分に（日をまたぐ予定では、予定の中に入る日を選ぶ）
    private func minutes(of d: Date) -> Int {
        let m = Int((model.time.ms(d) - base) / MINUTE)
        if m < 0 && m + 1440 <= total { return m + 1440 }
        if m > total && m - 1440 >= 0 { return m - 1440 }
        return m
    }

    private var warning: some View {
        Label(early > 0 ? "予定の始まり（\(model.hm(base))）より\(durationLabel(early))早く出ます" : "予定の終わり（\(model.hm(base + EpochMs(total) * MINUTE))）を\(durationLabel(late))過ぎます", systemImage: "exclamationmark.triangle.fill")
            .font(.footnote.weight(.medium)).foregroundStyle(.orange).monospacedDigit()
    }

    // MARK: 行き方の目安（Apple マップの所要時間）

    private var ways: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                ForEach(AppleMaps.Mode.allCases) { m in
                    Button { if legs.isEmpty { Task { await draft(m) } } else { replacing = m } } label: {
                        VStack(spacing: 3) {
                            if drafting == m { ProgressView().frame(height: 22) }
                            else { Image(systemName: m.symbol).font(.title3.weight(.semibold)).frame(height: 22) }
                            Text(estimates[m].map(durationLabel) ?? (estimating ? "…" : "–")).font(.subheadline.weight(.semibold)).monospacedDigit().contentTransition(.numericText())
                        }
                        .foregroundStyle(estimates[m] == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
                        .frame(maxWidth: .infinity, minHeight: 62)
                        .card(radius: 14)
                    }
                    .buttonStyle(PressableStyle())
                    .disabled(estimates[m] == nil || drafting != nil)
                    .accessibilityIdentifier("route.way.\(m.rawValue)")
                }
            }
            if let message { Text(message).font(.footnote).foregroundStyle(.secondary) }
        }
    }

    // MARK: 乗り物を足す

    private var adder: some View {
        VStack(alignment: .leading, spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach([RouteLeg.Mode.walk, .bus, .subway, .train, .car, .bike, .plane, .ship], id: \.self) { m in
                        Button { add(m) } label: {
                            Label(m.label, systemImage: m.symbol).font(.subheadline.weight(.semibold))
                                .padding(.horizontal, 14).frame(minHeight: 42)
                                .background(Color(.secondarySystemGroupedBackground), in: Capsule())
                        }
                        .buttonStyle(PressableStyle())
                        .accessibilityIdentifier("route.add.\(m.rawValue)")
                    }
                }
                .padding(.horizontal, 16)
            }
            .padding(.horizontal, -16)
        }
    }

    private var extras: some View {
        VStack(spacing: 0) {
            HStack {
                Text("名前")
                TextField(route.title, text: $title).multilineTextAlignment(.trailing).focused($typing)
            }
            .frame(minHeight: 48)
            Divider()
            HStack(spacing: 4) {
                Text("運賃")
                TextField("なし", value: $fare, format: .number).keyboardType(.numberPad).multilineTextAlignment(.trailing).focused($typing)
                if fare != nil { Text("円").foregroundStyle(.secondary) }
            }
            .frame(minHeight: 48)
        }
        .padding(.horizontal, 14)
        .card()
        .toolbar { ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("閉じる") { typing = false } } }
    }

    private func legEditor(_ leg: RouteLeg) -> some View {
        let i = legs.firstIndex { $0.id == leg.id } ?? 0
        let times = route.times()
        // 前の区間が着く時刻（最初の区間では経路の始まり）
        let ready = start + EpochMs(i > 0 && i <= times.count ? times[i - 1].arrive : 0) * MINUTE
        var x = shown.legs.first { $0.id == leg.id } ?? leg
        x.id = leg.id
        return RouteLegEditor(leg: x, ready: ready, isFirst: i == 0, isLast: i == legs.count - 1, stops: stops, lines: usedLines,
                              onSave: { replace($0) },
                              onMove: { step in move(leg.id, step) },
                              onDelete: { legs.removeAll { $0.id == leg.id } })
            .environment(model)
    }

    // MARK: 操作

    private func load() {
        guard !loaded else { return }
        loaded = true
        let r = item.route
        legs = r?.legs ?? []
        fare = r?.fare
        title = r != nil && item.title == r?.title ? "" : item.title
        at = item.startMin
        if let r { from = RoutePins.place(named: r.from); to = RoutePins.place(named: r.to) }
        else if let p = nearby.first { from = p }
    }

    private func set(_ p: PlaceValue, for end: End) {
        withAnimation(Motion.pop) {
            if end == .from { from = p; if let i = legs.indices.first { legs[i].from = p.name } }
            else { to = p; if let i = legs.indices.last { legs[i].to = p.name } }
        }
    }

    private func add(_ mode: RouteLeg.Mode) {
        // 足した区間は最後へ。順番は灰色の三本線で変える
        if let last = legs.indices.last, legs[last].to == to.name { legs[last].to = "" }
        let fromName = legs.last.map { $0.to.isEmpty ? $0.from : $0.to } ?? from.name
        let leg = RouteLeg(id: model.repo.newId(), mode: mode, from: fromName, to: to.name, minutes: mode == .walk ? 5 : 10)
        withAnimation(Motion.pop) { legs.append(leg) }
        editing = leg
    }

    /// 直した区間を入れる。乗る所・降りる所は、となりの区間とそろえる
    private func replace(_ leg: RouteLeg) {
        guard let i = legs.firstIndex(where: { $0.id == leg.id }) else { return }
        withAnimation(Motion.pop) {
            legs[i] = leg
            // 空の名前では、となりの区間を消さない（先頭に足した直後の「完了」）
            if i > 0 {
                if !leg.from.isEmpty { legs[i - 1].to = leg.from }
            } else if !leg.from.isEmpty, leg.from != from.name { from = RoutePins.place(named: leg.from) }
            if i + 1 < legs.count {
                if !leg.to.isEmpty { legs[i + 1].from = leg.to }
            } else if !leg.to.isEmpty, leg.to != to.name { to = RoutePins.place(named: leg.to) }
        }
    }

    private func move(_ id: String, _ step: Int) {
        guard let i = legs.firstIndex(where: { $0.id == id }) else { return }
        reorder(from: i, to: i + step)
    }

    /// 区間の順番を変え、乗る所・降りる所をとなりとつなぎ直す
    private func reorder(from: Int, to: Int) {
        guard legs.indices.contains(from), legs.indices.contains(to), from != to else { return }
        withAnimation(Motion.pop) {
            let item = legs.remove(at: from)
            legs.insert(item, at: to)
            stitchLegs()
        }
    }

    /// 先頭は出発、最後は到着。あいだは前の区間の着く所へつなぐ
    private func stitchLegs() {
        guard !legs.isEmpty else { return }
        if !from.name.isEmpty { legs[0].from = from.name }
        for i in 1..<legs.count where !legs[i - 1].to.isEmpty {
            legs[i].from = legs[i - 1].to
        }
        if !to.name.isEmpty { legs[legs.count - 1].to = to.name }
    }

    private func save() {
        var r = route
        // 名前を消したときは、行き先の名前に戻す
        r.legs = shown.legs
        var x = item
        x.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        onSave(x.routed(r, startMin: startMin, total: total))
        dismiss()
    }

    // MARK: 候補と目安

    private var suggestions: [PlaceValue] {
        var out: [PlaceValue] = []
        for p in nearby + [AppleMaps.home, AppleMaps.school].compactMap(\.self) + FavoritePlaces.all.map(\.place) where !p.name.isEmpty && !out.contains(where: { $0.name == p.name }) { out.append(p) }
        return out
    }

    /// 前に入れた路線（多い順）
    private var usedLines: [RouteLeg.Mode: [String]] {
        var count: [RouteLeg.Mode: [String: Int]] = [:]
        for e in model.events {
            for l in SubSchedule.items(e.extra).flatMap({ $0.route?.legs ?? [] }) + SubRoute(travel: TravelPlan.legs(e.extra)).legs {
                if let n = l.line { count[l.mode, default: [:]][n, default: 0] += 1 }
            }
        }
        return count.mapValues { $0.sorted { ($1.value, $0.key) < ($0.value, $1.key) }.map(\.key) }
    }

    private func estimate() async {
        estimates = [:]; message = nil
        guard loaded, !from.name.isEmpty, !to.name.isEmpty, from.name != to.name else { return }
        estimating = true
        defer { estimating = false }
        let a = from, b = to, when = model.time.date(base + EpochMs(max(0, at)) * MINUTE)
        for m in AppleMaps.Mode.allCases {
            let v = await AppleMaps.minutes(from: a, to: b, mode: m, arrival: when)
            if Task.isCancelled { return }
            if let v { withAnimation(Motion.value) { estimates[m] = v } }
        }
        var names: [String] = []
        for p in [a, b] { names += await AppleMaps.nearbyStops(p).prefix(6).map(\.name) }
        if Task.isCancelled { return }
        var seen = Set<String>()
        stops = names.filter { seen.insert($0).inserted }
        if estimates.isEmpty { message = "Apple マップで所要時間を調べられませんでした。乗る物を足して入れてください" }
    }

    /// 選んだ行き方で区間を入れる。電車・バスは、乗る所と所要の目安まで（系統と時刻は Apple マップが渡さない）
    private func draft(_ mode: AppleMaps.Mode) async {
        guard drafting == nil else { return }
        drafting = mode
        defer { drafting = nil }
        let a = from, b = to
        var next: [RouteLeg] = []
        if mode == .transit {
            let when = model.time.date(base + EpochMs(max(0, anchor == .arrive ? at : at + (estimates[.transit] ?? 30))) * MINUTE)
            guard let xs = await AppleMaps.draftLegs(from: a, to: b, arrival: when, newId: { model.repo.newId() }) else {
                message = "Apple マップで経路を調べられませんでした。乗る物を足して入れてください"; return
            }
            next = SubRoute(travel: xs).legs
        } else if let m = estimates[mode] {
            next = [RouteLeg(id: model.repo.newId(), mode: mode == .walking ? .walk : .car, from: a.name, to: b.name, minutes: m)]
        }
        guard !next.isEmpty, from == a, to == b else { return }
        withAnimation(Motion.pop) { legs = next }
        message = mode == .transit && next.contains(where: \.mode.isRide) ? "目安です。区間を押して、系統と時刻を入れてください" : nil
    }
}

// MARK: - 区間を直す

struct RouteLegEditor: View {
    @State var leg: RouteLeg
    /// 前の区間が着く時刻
    var ready: EpochMs
    var isFirst: Bool
    var isLast: Bool
    var stops: [String]
    var lines: [RouteLeg.Mode: [String]]
    var onSave: (RouteLeg) -> Void
    var onMove: (Int) -> Void
    var onDelete: () -> Void

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @FocusState private var typing: Bool

    private var depart: EpochMs { ready + EpochMs(leg.wait) * MINUTE }
    private var arrive: EpochMs { depart + EpochMs(leg.minutes) * MINUTE }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    modes.listRowInsets(EdgeInsets(top: 10, leading: 0, bottom: 10, trailing: 0))
                    if leg.mode.isRide {
                        HStack(spacing: 10) {
                            TextField(linePrompt, text: text(\.line)).font(.body.weight(.semibold)).focused($typing)
                            if leg.line?.isEmpty == false { RouteBadge(leg: leg, large: true) }
                        }
                        if !lineChips.isEmpty { chips(lineChips, selected: leg.line) { leg.line = $0 } }
                    }
                }
                Section {
                    stopField(leg.mode.isRide ? "乗る所" : "出る所", $leg.from)
                    stopField(leg.mode.isRide ? "降りる所" : "着く所", $leg.to)
                }
                Section {
                    DatePicker(leg.mode.isRide ? "発" : "出る", selection: Binding(get: { model.time.date(depart) }, set: { d in
                        // 降りる時刻はそのまま、待つ分と乗る分を合わせる
                        let end = arrive
                        leg.wait = gap(from: ready, to: d)
                        let left = Int((end - (ready + EpochMs(leg.wait) * MINUTE)) / MINUTE)
                        if left >= 1 { leg.minutes = left }
                    }), displayedComponents: .hourAndMinute)
                    DatePicker(leg.mode.isRide ? "着" : "着く", selection: Binding(get: { model.time.date(arrive) }, set: { d in leg.minutes = max(1, gap(from: depart, to: d)) }), displayedComponents: .hourAndMinute)
                    Stepper(value: $leg.minutes, in: 1...1440) { LabeledContent(leg.mode.isRide ? "乗る時間" : "かかる時間", value: durationLabel(leg.minutes)) }
                    if leg.wait > 0 { LabeledContent("待つ時間", value: durationLabel(leg.wait)) }
                }
                .monospacedDigit()
                if leg.mode.isRide {
                    Section {
                        row("行き先", "例：竹田", \.headsign)
                        row("のりば", "例：1番線", \.platform)
                        if leg.between.isEmpty {
                            Stepper(value: Binding(get: { leg.stops ?? 0 }, set: { leg.stops = $0 > 0 ? $0 : nil }), in: 0...99) {
                                LabeledContent(leg.mode == .bus ? "停留所の数" : "駅の数", value: leg.stops.map { "\($0)" } ?? "なし")
                            }
                        } else {
                            LabeledContent("駅の数", value: "\(leg.between.count + 1)")
                        }
                    }
                }
                Section {
                    if !isFirst { Button("1つ前へ", systemImage: "arrow.up") { commit(); onMove(-1); dismiss() } }
                    if !isLast { Button("1つ後へ", systemImage: "arrow.down") { commit(); onMove(1); dismiss() } }
                    Button("この区間を外す", systemImage: "trash", role: .destructive) { onDelete(); dismiss() }.foregroundStyle(.red)
                }
            }
            .animation(Motion.value, value: leg.mode)
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(leg.mode.label)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("キャンセル") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("完了") { commit(); dismiss() }.fontWeight(.semibold) }
                ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("閉じる") { typing = false } }
            }
        }
        .presentationDetents([.large])
    }

    private func commit() { onSave(SubRoute(legs: [leg]).tidied().legs.first ?? leg) }

    /// 時計で選んだ時刻までの分（前の時刻より前を選んだら、待ちなしにする。0時をまたぐときは次の日）
    private func gap(from a: EpochMs, to d: Date) -> Int {
        let m = Int((Double(model.time.ms(d) - a) / Double(MINUTE)).rounded())
        return m < -720 ? m + 1440 : min(1440, max(0, m))
    }

    private var modes: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach([RouteLeg.Mode.walk, .bus, .subway, .train, .car, .bike, .plane, .ship], id: \.self) { m in
                    let on = leg.mode == m
                    let color = RouteLeg(id: "", mode: m, minutes: 1).paint
                    Button { withAnimation(Motion.pop) { if !on { leg.mode = m; leg.line = nil; leg.color = nil } } } label: {
                        VStack(spacing: 4) {
                            Image(systemName: m.symbol).font(.body.weight(.semibold)).frame(width: 46, height: 46)
                                .foregroundStyle(on ? color.inkOnFill : Color.primary)
                                .background(on ? color : Color(.tertiarySystemFill), in: Circle())
                            Text(m.label).font(.caption.weight(on ? .bold : .regular)).foregroundStyle(on ? .primary : .secondary)
                        }
                        .frame(width: 58)
                    }
                    .buttonStyle(PressableStyle())
                }
            }
            .padding(.horizontal, 12)
        }
        .sensoryFeedback(.selection, trigger: leg.mode)
    }

    private var linePrompt: String {
        switch leg.mode {
        case .bus: return "系統（例：市バス46系統）"
        case .subway: return "路線（例：地下鉄烏丸線）"
        case .plane, .ship: return "便名"
        default: return "路線（例：阪急京都線）"
        }
    }

    private var lineChips: [String] {
        let known: [String]
        switch leg.mode {
        case .bus: known = ["市バス", "京都バス"]
        case .subway: known = ["地下鉄烏丸線", "地下鉄東西線"]
        case .train: known = ["JR京都線", "JR奈良線", "JR嵯峨野線", "阪急京都線", "京阪本線", "近鉄京都線", "叡山電鉄", "嵐電", "新幹線"]
        default: known = []
        }
        var seen = Set<String>()
        return ((lines[leg.mode] ?? []).prefix(6) + known).filter { seen.insert($0).inserted }
    }

    @ViewBuilder
    private func stopField(_ title: String, _ value: Binding<String>) -> some View {
        LabeledContent(title) { TextField("名前", text: value).multilineTextAlignment(.trailing).focused($typing) }
        // 駅の並びが分かる路線では駅を、ほかでは近くの乗り場を出す
        let options = KyotoSubway.stations(of: leg.line) ?? (leg.mode.isRide || value.wrappedValue.isEmpty ? stops : [])
        if !options.isEmpty { chips(options, selected: value.wrappedValue) { value.wrappedValue = $0 } }
    }

    private func row(_ title: String, _ prompt: String, _ key: WritableKeyPath<RouteLeg, String?>) -> some View {
        LabeledContent(title) { TextField(prompt, text: text(key)).multilineTextAlignment(.trailing).focused($typing) }
    }

    private func text(_ key: WritableKeyPath<RouteLeg, String?>) -> Binding<String> {
        Binding(get: { leg[keyPath: key] ?? "" }, set: { leg[keyPath: key] = $0.isEmpty ? nil : $0; if key == \.line { leg.color = nil } })
    }

    private func chips(_ names: [String], selected: String?, pick: @escaping (String) -> Void) -> some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(names, id: \.self) { n in
                        let on = n == selected
                        Button { typing = false; withAnimation(Motion.pop) { pick(n) } } label: {
                            Text(n).font(.subheadline.weight(on ? .semibold : .regular))
                                .foregroundStyle(on ? leg.paint.inkOnFill : Color.primary)
                                .padding(.horizontal, 11).padding(.vertical, 7)
                                .background(on ? leg.paint : Color(.tertiarySystemFill), in: Capsule())
                        }
                        .buttonStyle(PressableStyle()).id(n)
                    }
                }
                .padding(.horizontal, 16)
            }
            .onAppear { if let selected, names.contains(selected) { proxy.scrollTo(selected, anchor: .center) } }
        }
        .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 8, trailing: 0))
    }
}

// MARK: - 出発・到着を選ぶ

struct RoutePlacePicker: View {
    var title: String
    var suggestions: [PlaceValue]
    var pick: (PlaceValue) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var completer = PlaceCompleter()
    @State private var choosing = false
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                        TextField("駅・停留所・場所", text: $query).focused($focused).submitLabel(.done).onSubmit { if !name.isEmpty { choose(PlaceValue(name: name)) } }
                        if !query.isEmpty {
                            Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary) }.buttonStyle(.plain)
                        }
                    }
                }
                let near = suggestions.filter { name.isEmpty || $0.name.localizedCaseInsensitiveContains(name) }
                if !near.isEmpty {
                    Section { ForEach(near, id: \.self) { p in row(p, p.name == "自宅" ? "house.fill" : FavoritePlaces.symbolGuess(p.name)) { choose(p) } } }
                }
                if !name.isEmpty {
                    Section {
                        row(PlaceValue(name: name, address: "この名前のまま使う"), "text.cursor") { choose(PlaceValue(name: name)) }
                        ForEach(completer.results, id: \.self) { c in
                            row(PlaceValue(name: c.title, address: c.subtitle), "mappin") {
                                guard !choosing else { return }
                                choosing = true
                                Task { choose(await completer.resolve(c)) }
                            }
                        }
                    }
                }
            }
            .scrollDismissesKeyboard(.immediately)
            .onChange(of: query) { _, q in completer.update(q) }
            .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("キャンセル") { dismiss() } } }
            .onAppear { focused = true }
        }
    }

    private var name: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private func choose(_ p: PlaceValue) { pick(p); dismiss() }

    private func row(_ p: PlaceValue, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: symbol == "star.fill" ? "mappin" : symbol).foregroundStyle(Color.accentColor).frame(width: 26)
                VStack(alignment: .leading, spacing: 1) {
                    Text(p.name).foregroundStyle(.primary)
                    if !p.address.isEmpty { Text(p.address).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
