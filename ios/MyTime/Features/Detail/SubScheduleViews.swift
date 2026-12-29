import SwiftUI
import MyTimeCore

// MARK: - 予定の詳細の中の「詳細スケジュール」（縦の流れ）

/// 実行中は現在と次の項目だけを表示。それ以外は先頭3件を表示。
/// 項目の丸を押すと済みになり、ほかの所を押すと詳細スケジュールを開く。
struct SubFlowCard: View {
    var event: MTEvent
    /// 繰り返しの予定の、どの回か（規則上の開始）。単発なら nil
    var originalStart: EpochMs?
    var start: EpochMs
    var end: EpochMs
    var tint: Color
    var open: () -> Void
    var toggle: (SubItem) -> Void

    @Environment(AppModel.self) private var model
    /// 押した経路（詳しい画面を開く）
    @State private var routing: SubItem?

    var body: some View {
        // 並べ替えは予定が変わったときだけ。時計が進んだときは、選び直すだけ
        let items = SubSchedule.items(of: event, originalStart: originalStart)
        TimelineView(.periodic(from: .now, by: 60)) { ctx in
            card(items, minute: Int(floor(Double(model.time.ms(ctx.date) - start) / Double(MINUTE))))
        }
    }

    private func card(_ items: [SubItem], minute: Int) -> some View {
        let total = Int((end - start) / MINUTE)
        let live = minute >= 0 && minute < total
        let running = live ? items.filter { $0.startMin <= minute && minute < $0.endMin && !$0.done } : []
        let next = minute < total ? items.first { $0.startMin > minute && !$0.done } : nil
        let done = items.filter(\.done).count
        let shown = live ? Array(running.prefix(2)) + [next].compactMap { $0 } : Array(items.prefix(3))
        return VStack(alignment: .leading, spacing: 10) {
            DetailCardHeader(title: "詳細スケジュール", symbol: "list.bullet", tint: .teal,
                             trailing: done > 0 ? "\(done)/\(items.count) 済み" : "\(items.count)件")
                .contentShape(Rectangle()).onTapGesture(perform: open)
            if shown.isEmpty {
                Text(done == items.count ? "すべて済みました" : "このあとの予定はありません")
                    .font(.subheadline).foregroundStyle(.secondary).onTapGesture(perform: open)
            } else {
                ForEach(shown) { it in
                    let active = running.contains { $0.id == it.id }
                    if active, let route = it.route, let guide = route.guide(minute: minute - it.startMin) {
                        Button { routing = it } label: {
                            HStack(spacing: 10) {
                                Image(systemName: guide.leg.mode.symbol).foregroundStyle(guide.leg.paint.inkOnFill)
                                    .frame(width: 34, height: 34).background(guide.leg.paint, in: Circle())
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(guide.text).font(.headline).lineLimit(2)
                                    Text(clock(it.startMin + guide.at)).font(.subheadline).foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 4)
                                Text("あと\(durationLabel(max(1, it.startMin + guide.at - minute)))")
                                    .font(.subheadline.bold()).foregroundStyle(tint).fixedSize()
                            }.monospacedDigit().contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityIdentifier("detail.route.now")
                    } else {
                        row(it, now: active, minute: minute, live: live)
                    }
                }
            }
            if running.count > 2 { more("同じ時間にほか\(running.count - 2)件").onTapGesture(perform: open) }
            if !live && items.count > shown.count { more("ほか\(items.count - shown.count)件").onTapGesture(perform: open) }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
        .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .animation(Motion.value, value: running.first?.id)
        .animation(Motion.pop, value: done)
        .sensoryFeedback(.selection, trigger: done)
        .sheet(item: $routing) { it in
            RouteDetailSheet(item: it, base: start, total: Int((end - start) / MINUTE), nearby: [AppleMaps.place(of: event)].compactMap(\.self),
                             save: { x in write { xs in xs.map { $0.id == x.id ? x : $0 } } },
                             delete: { write { xs in xs.filter { $0.id != it.id } } }).environment(model)
        }
    }

    // MARK: 流れ

    private func row(_ it: SubItem, now: Bool, minute: Int, live: Bool) -> some View {
        let dim = it.done || it.endMin <= minute
        return HStack(spacing: 10) {
            VStack(spacing: 2) {
                if live {
                    Text(now ? "いま" : "次").font(.caption.bold())
                        .foregroundStyle(now ? tint : .secondary)
                }
                Text(clock(it.startMin)).font(.subheadline).monospacedDigit().foregroundStyle(.secondary)
            }.frame(width: 46).onTapGesture(perform: open)
            mark(it, now: now, dim: dim).frame(width: 30)
            Button {
                if it.route != nil { routing = it } else { open() }
            } label: {
                HStack(spacing: 6) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(it.title).font(now ? .headline : .body).lineLimit(2)
                            .strikethrough(it.done).foregroundStyle(dim ? Color.secondary : .primary)
                        if let p = it.place, !p.isEmpty { Text(p).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                        if let route = it.route {
                            Text(route.summary).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }.multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                    Text(now ? "あと\(durationLabel(it.endMin - minute))" : durationLabel(it.minutes))
                        .font(.caption).foregroundStyle(now ? tint : .secondary).monospacedDigit().fixedSize()
                }.frame(minHeight: 44).contentShape(Rectangle())
            }.buttonStyle(.plain)
        }
    }

    /// 予定は点、タスクは押して済みにする丸
    @ViewBuilder
    private func mark(_ it: SubItem, now: Bool, dim: Bool) -> some View {
        let color = it.color.map { Color(hex: $0) } ?? tint
        if it.lane == .task {
            Button { toggle(it) } label: {
                Image(systemName: it.done ? "checkmark.circle.fill" : "circle").font(.title3)
                    .foregroundStyle(it.done ? Color.green : now ? color : Color.secondary)
                    .background(Circle().fill(Color(.secondarySystemGroupedBackground)))
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 30, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        } else if let ride = it.route?.legs.first(where: \.mode.isRide) ?? it.route?.legs.first {
            Image(systemName: ride.mode.symbol).font(.system(size: 11, weight: .bold)).foregroundStyle(dim ? Color.white : ride.paint.inkOnFill)
                .frame(width: 24, height: 24).background(Circle().fill(dim ? Color(.systemGray3) : ride.paint))
                .padding(2).background(Circle().fill(Color(.secondarySystemGroupedBackground)))
        } else {
            Circle().fill(dim ? Color(.systemGray4) : color)
                .frame(width: now ? 13 : 9, height: now ? 13 : 9)
                .padding(3).background(Circle().fill(Color(.secondarySystemGroupedBackground)))
        }
    }

    /// いま保存されている並びに、経路の変更だけを重ねる
    private func write(_ change: ([SubItem]) -> [SubItem]) {
        guard let e = model.events.first(where: { $0.id == event.id }) else { return }
        var n = e
        n.extra = SubSchedule.write(change(SubSchedule.items(of: e, originalStart: originalStart)), to: e, originalStart: originalStart)
        model.perform("経路を変えました", undo: { try model.repo.saveEvent(e, isNew: false) }) { try model.repo.saveEvent(n, isNew: false) }
    }

    private func more(_ text: String) -> some View {
        Text(text).font(.caption).foregroundStyle(.secondary).monospacedDigit()
            .padding(.leading, 96).frame(minHeight: 26)
    }

    private func clock(_ minute: Int) -> String { model.hm(start + EpochMs(minute) * MINUTE) }
}

// MARK: - 詳細スケジュール（予定の中の予定。5分ごと、予定とタスクのレーン）

/// 予定の時間を5分ごとの目盛りで表示し、その中に予定・タスクを置く。
/// 空いた所を押す（15分）・長押しして上下になぞる（好きな長さ）で追加。札は長押しで動かす（左右でレーンも変わる）、下の端で長さ、押すと編集。
/// 2本指でつまむと目盛りの幅が変わる。
struct SubScheduleView: View {
    var eventId: String
    /// 繰り返しの予定の、どの回か（規則上の開始）。「済み」はこの回だけに付く
    var originalStart: EpochMs?
    var start: EpochMs
    var end: EpochMs

    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// 5分あたりの高さ
    @State private var useGrid = false
    @State private var unit: CGFloat = 16
    @State private var pinchBase: CGFloat?
    @State private var creating: (lane: SubItem.Lane, a: Int, b: Int)?
    @State private var naming: SubItem?
    @State private var draftTitle = ""
    @State private var editing: SubItem?
    @State private var dragging = false
    @State private var createTick = 0
    @State private var snapTick = 0
    @State private var confirmClear = false
    /// 下のよく使う名前から足すレーン
    @State private var quickLane: SubItem.Lane = .event
    @State private var addTick = 0
    @State private var adding: SubItem?
    /// 経路：詳しく見る・直す・足す
    @State private var viewing: SubItem?
    @State private var routing: SubItem?

    static let gutter: CGFloat = 52

    private var event: MTEvent? { model.events.first { $0.id == eventId } }
    private var total: Int { max(SubSchedule.step, Int((end - start) / MINUTE)) }
    private var items: [SubItem] { event.map { SubSchedule.items(of: $0, originalStart: originalStart) } ?? [] }
    private var tint: Color { event.map { Color(hex: model.eventColor($0)) } ?? .accentColor }

    var body: some View {
        VStack(spacing: 0) {
            Picker("表示", selection: $useGrid) {
                Text("一覧").tag(false)
                Text("時間軸").tag(true)
            }.pickerStyle(.segmented).padding(.horizontal, 18).padding(.vertical, 8)
            if useGrid { timeline } else { agenda }
        }
        .background(Color(.systemBackground))
        .navigationTitle("詳細スケジュール")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) { if useGrid { quickBar } }
        .toolbar {
            // ＋：時刻を選んで追加
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button("予定", systemImage: "calendar") { addWithTime() }
                    Button("タスク", systemImage: "checkmark.circle") { addWithTime(); adding?.lane = .task }
                    Button("経路", systemImage: "tram.fill") { addRoute() }
                } label: { Image(systemName: "plus") }.accessibilityLabel("詳細に追加")
            }
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button("次の空いた時間に追加", systemImage: "text.badge.plus") { addNext() }
                    Button("隙間なく詰める", systemImage: "rectangle.compress.vertical") { pack() }.disabled(items.isEmpty)
                    // 同じ名前のほかの予定（前の回など）の詳細スケジュールを、そのまま入れる
                    if let src = previousSource {
                        Button("前回と同じにする（\(model.time.dayLabel(src.start))）", systemImage: "doc.on.doc") {
                            write(SubSchedule.copy(SubSchedule.items(src.extra), total: total, newId: { model.repo.newId() }), message: "前回と同じにしました")
                        }
                    }
                    // 繰り返しの予定では項目がすべての回で共通なので、この回で済んでもほかの回から消さない
                    if event?.recurrence == nil {
                        Button("済んだタスクを外す", systemImage: "checkmark.circle") {
                            write(items.filter { !($0.lane == .task && $0.done) }, message: "済んだタスクを外しました")
                        }
                        .disabled(!items.contains { $0.lane == .task && $0.done })
                    }
                    Divider()
                    Button("すべて外す", systemImage: "trash", role: .destructive) { confirmClear = true }.disabled(items.isEmpty)
                } label: { Image(systemName: "ellipsis") }
                .accessibilityLabel("詳細スケジュールの操作")
            }
        }
        .confirmationDialog("詳細スケジュールをすべて外しますか？", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("すべて外す", role: .destructive) { write([], message: "詳細スケジュールを外しました") }
        } message: { Text("iPhone を振ると元に戻せます。") }
        .sensoryFeedback(.impact(weight: .medium), trigger: createTick)
        .sensoryFeedback(.selection, trigger: snapTick)
        .alert("名前を入れてください", isPresented: Binding(get: { naming != nil }, set: { if !$0 { naming = nil } })) {
            TextField("例：受付・移動・休憩", text: $draftTitle)
            Button("追加") {
                if var it = naming {
                    it.title = draftTitle.trimmingCharacters(in: .whitespaces).isEmpty ? (it.lane == .event ? "予定" : "やること") : draftTitle
                    save(adding: it)
                }
                naming = nil
            }
            Button("キャンセル", role: .cancel) { naming = nil }
        } message: {
            if let it = naming { Text("\(it.lane.label)・\(model.hm(start + EpochMs(it.startMin) * MINUTE))〜\(model.hm(start + EpochMs(it.endMin) * MINUTE))") }
        }
        .sheet(item: $adding) { it in
            SubItemEditor(item: it, base: start, total: total, tint: tint,
                          onSave: { save(adding: $0) }, onDelete: {}, isNew: true)
                .environment(model)
                .presentationDetents([.medium, .large])
        }
        .sheet(item: $viewing) { it in
            RouteDetailSheet(item: it, base: start, total: total, nearby: nearbyPlaces(before: it),
                             save: { save(replacing: $0) }, delete: { delete(it) }).environment(model)
        }
        .sheet(item: $routing) { it in
            RouteEditor(item: it, base: start, total: total, isNew: true, nearby: nearbyPlaces(before: it),
                        onSave: { save(replacing: $0) }, onDelete: { delete(it) }).environment(model)
        }
        .sheet(item: $editing) { it in
            SubItemEditor(item: it, base: start, total: total, tint: tint,
                          onSave: { save(replacing: $0) }, onDelete: { delete(it) },
                          onDuplicate: { x in DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { save(adding: x) } })
                .environment(model)
                .presentationDetents([.medium, .large])
        }
    }

    // MARK: 見出し（レーンの名前と、予定の時間）


    private var timeline: some View {
        VStack(spacing: 0) {
            laneHeader
            ScrollViewReader { proxy in
                ScrollView {
                    GeometryReader { g in
                        let laneW = (g.size.width - Self.gutter - 8) / 2
                        ZStack(alignment: .topLeading) {
                            grid
                            // 予定の時間：レーンごとにうすい下地（左＝予定、右＝タスク）
                            ForEach(SubItem.Lane.allCases, id: \.self) { l in
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(l == .event ? tint.opacity(0.08) : Color(.secondarySystemFill).opacity(0.5))
                                    .frame(width: laneW, height: CGFloat(total / SubSchedule.step) * unit)
                                    .offset(x: Self.gutter + laneX(l, laneW), y: 0)
                            }
                            emptyArea(laneW: laneW)
                            let cols = SubSchedule.columns(items)
                            ForEach(items) { it in
                                let c = cols[it.id] ?? (0, 1)
                                SubBlock(item: it, unit: unit, laneW: laneW, total: total, base: start, tint: tint,
                                         onTap: { if it.route == nil { editing = it } else { viewing = it } },
                                         onToggle: { toggleDone(it) },
                                         onCommit: { save(replacing: $0) },
                                         onDragging: { dragging = $0 })
                                    .frame(width: max(10, laneW / CGFloat(c.of) - 3), height: max(14, CGFloat(it.minutes) / CGFloat(SubSchedule.step) * unit - 2))
                                    .offset(x: Self.gutter + laneX(it.lane, laneW) + laneW * CGFloat(c.col) / CGFloat(c.of) + 1,
                                            y: CGFloat(it.startMin) / CGFloat(SubSchedule.step) * unit + 1)
                            }
                            if let c = creating { ghost(c, laneW: laneW) }
                            if items.isEmpty && creating == nil {
                                // 何もないときの案内（最初の1回だけ目に入る位置に、うすく）
                                VStack(spacing: 6) {
                                    Image(systemName: "hand.tap").font(.title2)
                                    Text("空いた所を押すと15分で追加\n長押しして上下になぞると好きな長さ\n下のよく使う名前からも追加できます")
                                        .font(.footnote).multilineTextAlignment(.center)
                                }
                                // 初めての操作に必要な案内なので、読める濃さにする
                                .foregroundStyle(.secondary)
                                .frame(width: laneW * 2)
                                .offset(x: Self.gutter, y: min(120, CGFloat(total / SubSchedule.step) * unit / 2 - 40))
                                .allowsHitTesting(false)
                            }
                            nowLine(width: g.size.width)
                        }
                    }
                    .frame(height: CGFloat(total / SubSchedule.step) * unit + 24)
                    .padding(.top, 10)
                }
                .scrollDisabled(creating != nil || dragging)
                .simultaneousGesture(
                    MagnifyGesture()
                        .onChanged { v in
                            let b = pinchBase ?? unit
                            pinchBase = b
                            unit = min(40, max(8, b * v.magnification))
                        }
                        .onEnded { _ in pinchBase = nil }
                )
                .onAppear {
                    let m = Int((model.now - start) / MINUTE)
                    if m > 0 && m < total { proxy.scrollTo("m\(max(0, m / 15 * 15 - 15))", anchor: .top) }
                }
            }
        }
    }

    private var agenda: some View {
        TimelineView(.periodic(from: .now, by: 30)) { clock in
            let now = model.time.ms(clock.date)
            let minute = Int(floor(Double(now - start) / Double(MINUTE)))
            let rows = items
            let active = SubSchedule.current(rows.filter { !$0.done }, minute: minute)
            List {
                if rows.isEmpty {
                    Section {
                        Button("予定を追加", systemImage: "calendar.badge.plus") { addWithTime() }
                        Button("タスクを追加", systemImage: "checkmark.circle") { addWithTime(); adding?.lane = .task }
                        Button("経路を追加", systemImage: "tram.fill") { addRoute() }
                    } header: { Text("予定の中ですること") }
                } else {
                    Section {
                        ForEach(rows) { it in
                            agendaRow(it, minute: minute)
                        }
                    } header: {
                        Text("\(model.hm(start))〜\(model.hm(end))  ・  \(rows.count)件")
                    }
                }
            }
            .listStyle(.insetGrouped)
            .contentMargins(.top, 8, for: .scrollContent)
            .accessibilityIdentifier(active == nil ? "schedule.agenda" : "schedule.active")
        }
    }

    private func agendaRow(_ it: SubItem, minute: Int) -> some View {
        let active = !it.done && it.startMin <= minute && minute < it.endMin
        let past = it.endMin <= minute || it.done
        let color = it.color.map { Color(hex: $0) } ?? tint
        return HStack(spacing: 12) {
            if it.lane == .task {
                Button { toggleDone(it) } label: {
                    Image(systemName: it.done ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(it.done ? Color.green : color).font(.title2)
                }.buttonStyle(.borderless)
            } else {
                Image(systemName: it.route?.legs.first(where: { $0.mode.isRide })?.mode.symbol ?? (it.route == nil ? "calendar" : "figure.walk"))
                    .foregroundStyle(color).frame(width: 24)
            }
            Button {
                if it.route == nil { editing = it } else { viewing = it }
            } label: {
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text("\(model.hm(start + EpochMs(it.startMin) * MINUTE))〜\(model.hm(start + EpochMs(it.endMin) * MINUTE))")
                        Spacer()
                        Text(active ? "あと\(durationLabel(it.endMin - minute))" : durationLabel(it.minutes))
                    }.font(.caption.weight(.medium)).monospacedDigit().foregroundStyle(active ? color : Color.secondary)
                    Text(it.title).font(.headline).strikethrough(it.done).foregroundStyle(past ? Color.secondary : Color.primary)
                    if let r = it.route {
                        Text(active ? r.guide(minute: minute - it.startMin)?.text ?? r.summary : r.summary)
                            .font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                    } else if let place = it.place, !place.isEmpty {
                        Text(place).font(.subheadline).foregroundStyle(.secondary)
                    }
                    if active { ProgressView(value: Double(minute - it.startMin), total: Double(max(1, it.minutes))).tint(color) }
                }.padding(.vertical, 5).contentShape(Rectangle())
            }.buttonStyle(.plain)
        }
        .listRowBackground(active ? color.opacity(0.11) : Color(.secondarySystemGroupedBackground))
        .swipeActions(allowsFullSwipe: false) {
            Button("外す", systemImage: "trash", role: .destructive) { delete(it) }
        }
    }

    private var laneHeader: some View {
        VStack(spacing: 6) {
            if let e = event {
                HStack(spacing: 8) {
                    RoundedRectangle(cornerRadius: 2).fill(tint).frame(width: 4, height: 30)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(e.title).font(.headline).lineLimit(1)
                        Text("\(model.time.dayLabel(start)) \(model.hm(start))〜\(model.hm(end))").font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    }
                    Spacer()
                    // 予定の時間のうち、まだ何も入れていない時間（あるときだけ）
                    let used = Set(items.filter { $0.lane == .event }.flatMap { Array(stride(from: $0.startMin, to: $0.endMin, by: SubSchedule.step)) }).count * SubSchedule.step
                    if !items.isEmpty, total - used > 0 {
                        Text("空き \(durationLabel(total - used))").font(.caption.weight(.semibold)).foregroundStyle(tint).monospacedDigit()
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background(Capsule().fill(tint.opacity(0.12)))
                    }
                }
            }
            nowBar
            // レーンの見出し（下の列とそろえる。押せる物に見えないよう、文字だけ）
            HStack(spacing: 4) {
                Color.clear.frame(width: Self.gutter - 16)
                ForEach(SubItem.Lane.allCases, id: \.self) { l in
                    let xs = items.filter { $0.lane == l }
                    HStack(spacing: 4) {
                        Image(systemName: l == .event ? "calendar" : "checklist").font(.caption2.weight(.bold)).foregroundStyle(l == .event ? tint : .secondary)
                        Text(l.label).font(.caption.weight(.semibold))
                        Text(l == .event ? "\(xs.count)" : "\(xs.filter(\.done).count)/\(xs.count)").font(.caption).foregroundStyle(.secondary).monospacedDigit()
                        Spacer(minLength: 0)
                    }
                    .padding(.leading, 6)
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 8).padding(.bottom, 6)
        .fixedSize(horizontal: false, vertical: true)
        .background(.bar)
    }

    /// 予定の最中：いまの項目・残り・次（予定の前は、最初の項目まで）
    @ViewBuilder
    private var nowBar: some View {
        let m = Int((model.now - start) / MINUTE)
        let xs = items.filter { $0.lane == .event || !$0.done }
        if m >= -60 && m < total && !xs.isEmpty {
            let cur = SubSchedule.current(xs, minute: m)
            let next = xs.first { $0.startMin > m }
            HStack(spacing: 10) {
                if let c = cur {
                    ZStack {
                        Circle().stroke(tint.opacity(0.25), lineWidth: 3)
                        Circle().trim(from: 0, to: CGFloat(m - c.startMin) / CGFloat(max(1, c.minutes)))
                            .stroke(tint, style: StrokeStyle(lineWidth: 3, lineCap: .round)).rotationEffect(.degrees(-90))
                    }
                    .frame(width: 22, height: 22)
                    VStack(alignment: .leading, spacing: 0) {
                        // 経路の最中は、いますること（どこで乗る・降りる）
                        Text(c.route?.guide(minute: m - c.startMin)?.text ?? "いま：\(c.title)").font(.subheadline.weight(.semibold)).lineLimit(1)
                        Text("あと\(c.endMin - m)分" + (next.map { "・次：\($0.title) \(model.hm(start + EpochMs($0.startMin) * MINUTE))" } ?? ""))
                            .font(.caption).foregroundStyle(.secondary).lineLimit(1).monospacedDigit()
                    }
                } else if let n = next {
                    Image(systemName: "arrow.turn.down.right").foregroundStyle(tint)
                    Text("次：\(n.title) \(model.hm(start + EpochMs(n.startMin) * MINUTE))・あと\(n.startMin - m)分")
                        .font(.subheadline.weight(.semibold)).lineLimit(1).monospacedDigit()
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(tint.opacity(0.1)))
        }
    }

    /// 同じ名前で、詳細スケジュールが入っているほかの予定（いちばん新しいもの）
    private var previousSource: MTEvent? {
        guard let e = event else { return nil }
        return model.events.filter { $0.id != e.id && $0.title == e.title && !SubSchedule.items($0.extra).isEmpty }.max { $0.start < $1.start }
    }

    /// よく使う名前（押すと、選んだレーンの最後の後ろに15分で足す）
    private var quickBar: some View {
        let names = quickNames
        return HStack(spacing: 8) {
            // 足すレーン（予定／タスク）
            HStack(spacing: 2) {
                ForEach(SubItem.Lane.allCases, id: \.self) { l in
                    Button { withAnimation(.snappy(duration: 0.2)) { quickLane = l } } label: {
                        Image(systemName: l == .event ? "calendar" : "checklist")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(quickLane == l ? .white : .secondary)
                            .frame(width: 36, height: 32)
                            .background { if quickLane == l { Capsule().fill(l == .event ? tint : Color.gray) } }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(l.label)
                }
            }
            .padding(2)
            .background(Capsule().fill(Color(.tertiarySystemFill)))
            .padding(.leading, 12)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    Button { addRoute() } label: {
                        Label("経路", systemImage: "tram.fill").font(.subheadline.weight(.semibold))
                            .foregroundStyle(tint.inkOnFill)
                            .padding(.horizontal, 13).padding(.vertical, 7)
                            .background(tint, in: Capsule())
                    }
                    .buttonStyle(PressableStyle())
                    .accessibilityIdentifier("sub.addRoute")
                    ForEach(names, id: \.self) { n in
                        Button { quickAdd(n) } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "plus").font(.caption.weight(.bold)).foregroundStyle(quickLane == .event ? tint : .secondary)
                                Text(n).font(.subheadline)
                            }
                            .padding(.horizontal, 12).padding(.vertical, 7)
                            .glass(Capsule(), interactive: true)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.trailing, 12)
            }
        }
        .padding(.vertical, 8)
        .background(.bar)
        .sensoryFeedback(.success, trigger: addTick)
    }

    /// 前に使った名前（ほかの予定の詳細スケジュールから）と、よくある名前
    private final class UsedNames { var revision = -1; var names: [SubItem.Lane: [String]] = [:] }
    @State private var usedNames = UsedNames()
    private var quickNames: [String] {
        // この予定にもうある名前（「発表（2人目）」など、その回だけの名前）は出さない。休憩などの決まった名前は出す
        let here = Set(items.map(\.title))
        _ = model.events   // 覚えた分を使うときも見張る
        if usedNames.revision != model.dataRevision {
            // ほかの予定の中身は、読み直したときだけ数える（ピンチの間、毎回すべての予定を読み直さない）
            var count: [SubItem.Lane: [String: Int]] = [:]
            for e in model.events where e.id != eventId { for it in SubSchedule.items(e.extra) where !it.title.isEmpty { count[it.lane, default: [:]][it.title, default: 0] += 1 } }
            usedNames.names = count.mapValues { $0.sorted { ($1.value, $0.key) < ($0.value, $1.key) }.map(\.key) }
            usedNames.revision = model.dataRevision
        }
        let used = (usedNames.names[quickLane] ?? []).filter { !here.contains($0) }
        let base = quickLane == .event ? ["移動", "受付", "準備", "休憩", "昼ごはん", "片付け", "振り返り"] : ["資料を開く", "メモを取る", "質問する", "写真を撮る", "提出する", "連絡する"]
        var seen = Set<String>()
        return (used + base).filter { seen.insert($0).inserted }.prefix(12).map { $0 }
    }

    private func quickAdd(_ name: String) {
        let last = items.filter { $0.lane == quickLane }.map(\.endMin).max() ?? 0
        let len = name == "休憩" ? 10 : 15
        // 予定の終わりまで埋まっているときは、黙って何もしないのではなく知らせる
        guard last < total else { model.errorMessage = "\(quickLane.label)のレーンは予定の終わりまで埋まっています。「隙間なく詰める」か、長押しで好きな所に入れてください"; return }
        let r = SubSchedule.clamp(last, last + len, total: total)
        save(adding: SubItem(id: model.repo.newId(), lane: quickLane, title: name, startMin: r.0, endMin: r.1))
        addTick += 1
    }

    /// レーンごとに、最初から隙間なく並べ直す（長さは保つ。入りきらない分は最後に詰める）
    private func pack() {
        var out: [SubItem] = []
        for lane in SubItem.Lane.allCases {
            var t = 0
            for var it in items.filter({ $0.lane == lane }).sorted(by: { $0.startMin < $1.startMin }) {
                if let route = it.route {
                    // 経路の長さは区間で決まる（5分にそろえない）
                    it = it.routed(route, startMin: t, total: total)
                } else {
                    let r = SubSchedule.clamp(t, t + it.minutes, total: total)
                    it.startMin = r.0; it.endMin = r.1
                }
                t = it.endMin
                out.append(it)
            }
        }
        write(out, message: "隙間なく詰めました")
    }

    // MARK: 目盛り（5分ごとの線。15分ごとに時刻、正時は太く）

    private var grid: some View {
        VStack(spacing: 0) {
            ForEach(0...(total / SubSchedule.step), id: \.self) { i in
                let m = i * SubSchedule.step
                let t = start + EpochMs(m) * MINUTE
                let mod = model.time.minutesOfDay(t) % 60
                let hour = mod == 0
                // 時計の15分ごと（0:00・0:15…）に時刻。広げたときは5分ごとにも。始まりの時刻はいつも出す
                let quarter = mod % 15 == 0
                // いまの時刻の赤い札と重なる時刻は出さない
                let nowM = Int((model.now - start) / MINUTE)
                let nearNow = nowM >= 0 && nowM < total && CGFloat(abs(m - nowM)) / 5 * unit < 15
                // 始まりの時刻は、すぐ下の15分の時刻と詰まるときは出さない
                let startLabel = m == 0 && CGFloat((15 - mod % 15) % 15) / 5 * unit >= 26
                let label = (quarter || startLabel || unit >= 26) && !nearNow
                HStack(alignment: .top, spacing: 6) {
                    Text(label ? model.hm(t) : "")
                        .font(hour ? .caption.weight(.semibold) : quarter || m == 0 ? .caption2 : .system(size: 9))
                        .foregroundStyle(hour ? .primary : quarter || m == 0 ? .secondary : .tertiary).monospacedDigit()
                        .frame(width: Self.gutter - 8, alignment: .trailing)
                        .offset(y: -7)
                    Rectangle().fill(Color(.separator).opacity(hour ? 0.9 : quarter ? 0.45 : 0.15)).frame(height: hour ? 0.8 : 0.5)
                }
                .frame(height: unit, alignment: .top)
                .id("m\(m)")
            }
        }
        .accessibilityHidden(true)
    }

    private func laneX(_ l: SubItem.Lane, _ laneW: CGFloat) -> CGFloat { l == .event ? 0 : laneW + 4 }

    private func minute(atY y: CGFloat) -> Int { Int(y / unit * CGFloat(SubSchedule.step)) }

    // MARK: 追加（押す・長押しして上下になぞる）

    private func emptyArea(laneW: CGFloat) -> some View {
        Color.clear
            .contentShape(Rectangle())
            .frame(width: Self.gutter + laneW * 2 + 8, height: CGFloat(total / SubSchedule.step) * unit)
            .overlay {
                PressDragRecognizer(
                    minimumDuration: 0.35,
                    onTapAt: { p in
                        let lane: SubItem.Lane = p.x - Self.gutter > laneW ? .task : .event
                        let a = minute(atY: p.y) / 15 * 15
                        let r = SubSchedule.clamp(a, a + 15, total: total)
                        naming = SubItem(id: model.repo.newId(), lane: lane, title: "", startMin: r.0, endMin: r.1)
                        draftTitle = ""
                    },
                    onBegan: { p in
                        let lane: SubItem.Lane = p.x - Self.gutter > laneW ? .task : .event
                        let a = minute(atY: p.y) / SubSchedule.step * SubSchedule.step
                        createTick += 1
                        withAnimation(reduceMotion ? nil : .interactiveSpring()) { creating = (lane, a, a + 15) }
                    },
                    onChanged: { p, _ in
                        guard let c = creating else { return }
                        let m = Int((Double(minute(atY: p.y)) / Double(SubSchedule.step)).rounded()) * SubSchedule.step
                        let b = max(c.a + SubSchedule.step, min(total, m))
                        if b != c.b { snapTick += 1; creating = (c.lane, c.a, b) }
                    },
                    onEnded: { _, _ in
                        guard let c = creating else { return }
                        creating = nil
                        let r = SubSchedule.clamp(c.a, c.b, total: total)
                        naming = SubItem(id: model.repo.newId(), lane: c.lane, title: "", startMin: r.0, endMin: r.1)
                        draftTitle = ""
                    },
                    onCancelled: { creating = nil }
                )
            }
            .accessibilityElement()
            .accessibilityLabel("詳細スケジュールの空き")
            .accessibilityAction(named: "次の空いた時間に追加") { addNext() }
    }

    private func ghost(_ c: (lane: SubItem.Lane, a: Int, b: Int), laneW: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        return VStack(alignment: .leading, spacing: 1) {
            Text(c.lane == .event ? "新しい予定" : "新しいタスク").font(.caption.weight(.semibold))
            Text("\(model.hm(start + EpochMs(c.a) * MINUTE))〜\(model.hm(start + EpochMs(c.b) * MINUTE))・\(c.b - c.a)分").font(.caption2).monospacedDigit()
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 6).padding(.vertical, 3)
        .frame(width: laneW - 3, height: max(16, CGFloat(c.b - c.a) / CGFloat(SubSchedule.step) * unit - 2), alignment: .topLeading)
        .background(shape.fill(tint.opacity(0.16)))
        .overlay(shape.strokeBorder(tint, style: StrokeStyle(lineWidth: 1.5, dash: [5, 3])))
        .offset(x: Self.gutter + laneX(c.lane, laneW) + 1, y: CGFloat(c.a) / CGFloat(SubSchedule.step) * unit + 1)
        .allowsHitTesting(false)
    }

    @ViewBuilder
    private func nowLine(width: CGFloat) -> some View {
        let m = Double(model.now - start) / Double(MINUTE)
        if m >= 0 && m < Double(total) {
            HStack(spacing: 0) {
                Text(model.hm(model.now)).font(.caption2.weight(.bold)).foregroundStyle(.white).monospacedDigit()
                    .padding(.horizontal, 4).padding(.vertical, 1).background(Capsule().fill(.red))
                    .frame(width: Self.gutter - 2, alignment: .trailing)
                Rectangle().fill(.red).frame(height: 1.5)
            }
            .frame(width: width)
            .offset(y: CGFloat(m / Double(SubSchedule.step)) * unit - 7)
            .allowsHitTesting(false)
        }
    }

    // MARK: 保存

    private func write(_ xs: [SubItem], message: String?) {
        guard let e = event else { return }
        var n = e
        n.extra = SubSchedule.write(xs, to: e, originalStart: originalStart)
        model.perform(message, undo: { try model.repo.saveEvent(e, isNew: false) }) { try model.repo.saveEvent(n, isNew: false) }
    }

    private func save(adding it: SubItem) { write(items + [it], message: nil) }

    private func save(replacing it: SubItem) {
        var xs = items
        if let i = xs.firstIndex(where: { $0.id == it.id }) { xs[i] = it } else { xs.append(it) }
        write(xs, message: nil)
    }

    private func delete(_ it: SubItem) { write(items.filter { $0.id != it.id }, message: "「\(it.title)」を外しました") }

    private func toggleDone(_ it: SubItem) {
        var x = it
        x.done.toggle()
        save(replacing: x)
    }

    /// ＋：今（予定の最中なら）か、予定のレーンの最後の後に15分を下書きして、時刻を選ぶ画面を開く
    private func addWithTime() {
        let nowMin = Int((model.now - start) / MINUTE) / SubSchedule.step * SubSchedule.step
        let last = items.filter { $0.lane == .event }.map(\.endMin).max() ?? 0
        let s0 = nowMin > 0 && nowMin < total ? nowMin : last
        let r = SubSchedule.clamp(s0, s0 + 15, total: total)
        adding = SubItem(id: model.repo.newId(), lane: .event, title: "", startMin: r.0, endMin: r.1)
    }

    /// 経路を足す：始まりが空いていれば先頭。そうでなければ、いまか最後の予定のすぐ後
    private func addRoute() {
        let events = items.filter { $0.lane == .event }
        let first = events.map(\.startMin).min() ?? total
        let nowMin = Int((model.now - start) / MINUTE)
        let last = events.map(\.endMin).max() ?? 0
        let s: Int
        if first > 0 { s = 0 }
        else if nowMin > last && nowMin < total { s = nowMin }
        else if last < total { s = last }
        else { s = 0 }
        routing = SubItem(id: model.repo.newId(), lane: .event, title: "", startMin: s, endMin: s + 1)
    }

    /// 出発の候補：その前の経路の到着・項目の場所・予定の場所
    private func nearbyPlaces(before it: SubItem) -> [PlaceValue] {
        let before = items.filter { $0.id != it.id && $0.startMin <= it.startMin }.reversed()
        let names = before.compactMap { x in x.route.map(\.to) ?? x.place }.filter { !$0.isEmpty }
        return names.map(RoutePins.place(named:)) + [event.flatMap(AppleMaps.place(of:))].compactMap(\.self)
    }

    /// 予定のレーンで最後の札のすぐ後（なければ最初）に15分
    private func addNext() {
        let last = items.filter { $0.lane == .event }.map(\.endMin).max() ?? 0
        let r = SubSchedule.clamp(last, last + 15, total: total)
        naming = SubItem(id: model.repo.newId(), lane: .event, title: "", startMin: r.0, endMin: r.1)
        draftTitle = ""
    }
}

/// 詳細スケジュールの札。押すと編集、長押しして動かす（上下で時刻、左右でレーン）、下の端をなぞって長さ
private struct SubBlock: View {
    var item: SubItem
    var unit: CGFloat
    var laneW: CGFloat
    var total: Int
    var base: EpochMs
    var tint: Color
    var onTap: () -> Void
    var onToggle: () -> Void
    var onCommit: (SubItem) -> Void
    var onDragging: (Bool) -> Void

    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dy: CGFloat = 0
    @State private var dx: CGFloat = 0
    @State private var resizing = false
    @State private var active = false
    @State private var picked = 0
    @State private var snap = 0

    private var stepMinutes: Int { Int((dy / unit).rounded()) * SubSchedule.step }
    private var ghost: SubItem {
        var x = item
        if resizing {
            x.endMin = max(x.startMin + SubSchedule.step, min(total, item.endMin + stepMinutes))
        } else if active {
            let len = item.minutes
            let s = max(0, min(total - len, item.startMin + stepMinutes))
            x.startMin = s; x.endMin = s + len
            if abs(dx) > laneW / 2 { x.lane = item.lane == .event ? .task : .event }
        }
        return x
    }

    var body: some View {
        let g = ghost
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        let isEvent = g.lane == .event
        let color = item.color.map { Color(hex: $0) } ?? item.route?.legs.first { $0.mode.isRide }?.paint ?? tint
        let h = CGFloat(item.minutes) / CGFloat(SubSchedule.step) * unit
        // いま最中の予定だけ色を塗って目立たせる。ほかは純正カレンダーのような、うすい色＋左の色の帯
        let nowMin = Int((model.now - base) / MINUTE)
        // 経路は路線の色が読めるように、最中でも塗らない
        let isNow = isEvent && item.route == nil && item.startMin <= nowMin && nowMin < item.endMin
        let isPast = isEvent && item.endMin <= nowMin
        face(g, isEvent: isEvent, color: color, h: h, isNow: isNow, isPast: isPast, shape: shape)
        .padding(.bottom, resizing ? -(CGFloat(g.endMin - item.endMin) / CGFloat(SubSchedule.step) * unit) : 0)
        .overlay {
            PressDragRecognizer(
                minimumDuration: 0.3,
                onTap: onTap,
                onBegan: { _ in picked += 1; withAnimation(.snappy) { active = true }; onDragging(true) },
                onChanged: { _, t in
                    let before = ghost
                    dy = t.height; dx = t.width
                    if ghost != before { snap += 1 }
                },
                onEnded: { _, _ in finish() },
                onCancelled: { reset() }
            )
        }
        .overlay(alignment: .topLeading) {
            // タスクの丸：札全体の認識器より手前で受け取る（丸の絵は face にある）
            if item.lane == .task {
                Button(action: onToggle) {
                    Color.clear.frame(width: 34).frame(maxHeight: .infinity).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(item.done ? "済み" : "まだ")
            }
        }
        .overlay(alignment: .bottom) {
            // 下の端：なぞって長さを変える（経路の長さは区間で決まるので変えない）
            if item.route == nil { Color.clear.frame(height: 12).frame(maxWidth: .infinity).contentShape(Rectangle())
                .overlay(alignment: .bottom) {
                    if h >= 52 || resizing || active {
                        Capsule().fill(isNow ? color.inkOnFill.opacity(resizing ? 0.95 : 0.55) : color.opacity(resizing ? 0.9 : 0.45)).frame(width: resizing ? 30 : 20, height: 3).padding(.bottom, 3)
                    }
                }
                .overlay {
                    PressDragRecognizer(
                        minimumDuration: 0.15,
                        onBegan: { _ in picked += 1; resizing = true; onDragging(true) },
                        onChanged: { _, t in
                            let before = ghost
                            dy = t.height
                            if ghost != before { snap += 1 }
                        },
                        onEnded: { _, _ in finish() },
                        onCancelled: { reset() }
                    )
                }
                .accessibilityHidden(true)
            }
        }
        .offset(x: active && !resizing ? (abs(dx) > laneW / 2 ? (item.lane == .event ? laneW + 4 : -(laneW + 4)) : dx * 0.2) : 0,
                y: active && !resizing ? CGFloat(g.startMin - item.startMin) / CGFloat(SubSchedule.step) * unit : 0)
        .scaleEffect(active && !resizing && !reduceMotion ? 1.04 : 1)
        .shadow(color: .black.opacity(active ? 0.2 : 0), radius: 8, y: 4)
        .zIndex(active || resizing ? 10 : 0)
        .animation(reduceMotion ? nil : .interactiveSpring(), value: g)
        .sensoryFeedback(.impact(weight: .medium), trigger: picked)
        .sensoryFeedback(.selection, trigger: snap)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(item.lane.label) \(item.title)、\(model.hm(base + EpochMs(item.startMin) * MINUTE))から\(item.minutes)分" + (item.done ? "、済み" : ""))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { onTap() }
        .accessibilityAction(named: "5分遅らせる") { var x = item; let r = SubSchedule.clamp(x.startMin + 5, x.endMin + 5, total: total); x.startMin = r.0; x.endMin = r.1; onCommit(x) }
        .accessibilityAction(named: "5分早める") { var x = item; let r = SubSchedule.clamp(x.startMin - 5, x.endMin - 5, total: total); x.startMin = r.0; x.endMin = r.1; onCommit(x) }
        .accessibilityAction(named: "5分延ばす") { var x = item; x.endMin = min(total, x.endMin + 5); onCommit(x) }
    }

    /// 札の見た目（名前・時刻・場所と、下地）
    private func face(_ g: SubItem, isEvent: Bool, color: Color, h: CGFloat, isNow: Bool, isPast: Bool, shape: RoundedRectangle) -> some View {
        let ink = color.inkOnFill
        return HStack(alignment: .top, spacing: 0) {
            if let route = item.route { RouteRail(route: route, minutes: item.minutes, dim: isPast) }
            else if isEvent && !isNow { Rectangle().fill(color.opacity(isPast ? 0.5 : 1)).frame(width: 3.5) }
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    if !isEvent {
                        Image(systemName: item.done ? "checkmark.circle.fill" : "circle").foregroundStyle(item.done ? .green : color)
                            .contentTransition(.symbolEffect(.replace))
                    }
                    Text(item.title).lineLimit(h > 40 ? 2 : 1).strikethrough(item.done)
                        .foregroundStyle(isNow ? AnyShapeStyle(ink) : AnyShapeStyle(.primary))
                }
                .font(.caption.weight(.semibold))
                if h > 26 || active || resizing {
                    Text("\(model.hm(base + EpochMs(g.startMin) * MINUTE))〜\(model.hm(base + EpochMs(g.endMin) * MINUTE))・\(g.minutes)分")
                        .font(.caption2).monospacedDigit()
                        .foregroundStyle(isNow ? AnyShapeStyle(ink.opacity(0.85)) : AnyShapeStyle(.secondary))
                }
                if let route = item.route, h > 48 {
                    Text(route.summary).font(.caption2).lineLimit(1)
                        .foregroundStyle(isNow ? AnyShapeStyle(ink.opacity(0.85)) : AnyShapeStyle(.secondary))
                }
                if h > 44, let p = item.place, !p.isEmpty {
                    Label(p, systemImage: "mappin").labelStyle(CompactLabel()).font(.caption2).lineLimit(1)
                        .foregroundStyle(isNow ? AnyShapeStyle(ink.opacity(0.85)) : AnyShapeStyle(.secondary))
                }
            }
            .padding(.horizontal, 7).padding(.vertical, h > 22 ? 4 : 1)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: h > 22 ? .topLeading : .leading)
        .foregroundStyle(Color.primary)
        .opacity((item.done && !isEvent) || isPast ? 0.6 : 1)
        .background {
            // 予定＝うすい色の札（いま最中だけ塗る）、タスク＝背景色の札にふちどり（チェックで済みにできる物）
            if isEvent {
                if isNow { shape.fill(color.gradient) }
                else { shape.fill(Color(.systemBackground)).overlay(shape.fill(color.opacity(0.2))) }
            }
            else { shape.fill(Color(.systemBackground)).overlay(shape.fill(color.opacity(item.done ? 0.05 : 0.12))) }
        }
        .overlay { if !isEvent { shape.strokeBorder(color.opacity(item.done ? 0.2 : 0.45), lineWidth: 0.8) } }
        .clipShape(shape)
    }

    private func finish() {
        let g = ghost
        reset()
        if g != item { onCommit(g) }
    }

    private func reset() {
        withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.8)) { active = false; resizing = false; dy = 0; dx = 0 }
        onDragging(false)
    }
}

/// 経路の札の左の帯：区間の長さに合わせて、路線の色で塗り分ける（歩き・待ちはうすい灰色）
private struct RouteRail: View {
    var route: SubRoute
    var minutes: Int
    var dim: Bool
    var body: some View {
        Canvas { ctx, size in
            let whole = Double(max(1, minutes))
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(.systemGray4)))
            for (l, t) in zip(route.legs, route.times()) where l.mode != .walk {
                let y = size.height * Double(t.depart) / whole, h = size.height * Double(t.arrive - t.depart) / whole
                ctx.fill(Path(CGRect(x: 0, y: y, width: size.width, height: h)), with: .color(l.paint))
            }
        }
        .frame(width: 7).opacity(dim ? 0.5 : 1)
    }
}

/// 詳細スケジュールの1件を編集する（名前・レーン・開始と長さのスライダー・済み・場所）
struct SubItemEditor: View {
    @State var item: SubItem
    var base: EpochMs
    var total: Int
    var tint: Color
    var onSave: (SubItem) -> Void
    var onDelete: () -> Void
    var onDuplicate: ((SubItem) -> Void)? = nil
    /// ＋から新しく足すとき
    var isNew = false

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    private func date(_ m: Int) -> Date { model.time.date(base + EpochMs(m) * MINUTE) }
    /// 選んだ時刻を予定の始まりからの分に（5分ごとにそろえる）
    private func minute(_ d: Date) -> Int {
        let m = Int((model.time.ms(d) - base) / MINUTE)
        return max(0, min(total, (m + SubSchedule.step / 2) / SubSchedule.step * SubSchedule.step))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("名前", text: $item.title).font(.title3.weight(.medium))
                    Picker("レーン", selection: $item.lane) {
                        ForEach(SubItem.Lane.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }
                Section {
                    // 時刻はiOSの時刻の選択で（予定の時間の中、5分ごと）
                    DatePicker("開始", selection: Binding(get: { date(item.startMin) }, set: { d in
                        let len = item.minutes
                        let s = minute(d)
                        let r = SubSchedule.clamp(s, s + len, total: total)
                        item.startMin = r.0; item.endMin = r.1
                    }), in: date(0)...date(max(0, total - SubSchedule.step)), displayedComponents: .hourAndMinute)
                    DatePicker("終了", selection: Binding(get: { date(item.endMin) }, set: { d in
                        item.endMin = max(item.startMin + SubSchedule.step, min(total, minute(d)))
                    }), in: date(min(total, item.startMin + SubSchedule.step))...date(total), displayedComponents: .hourAndMinute)
                    GlassSlider(value: Binding(get: { item.minutes }, set: { m in item.endMin = min(total, item.startMin + m) }),
                                steps: Array(stride(from: SubSchedule.step, through: max(SubSchedule.step, total - item.startMin), by: SubSchedule.step)),
                                label: { durationLabel($0) }, tint: tint, symbol: "hourglass", title: "長さ")
                } footer: { Text("予定の時間（\(model.hm(base))〜\(model.hm(base + EpochMs(total) * MINUTE))）の中で、5分ごとにそろえます。") }
                Section {
                    if item.lane == .task { Toggle("済み", isOn: $item.done) }
                    HStack(spacing: 12) {
                        RowIcon(symbol: "mappin.and.ellipse", tint: .red)
                        TextField("場所（任意）", text: Binding(get: { item.place ?? "" }, set: { item.place = $0.isEmpty ? nil : $0 }))
                    }
                }
                Section("色") {
                    HStack(spacing: 10) {
                        ForEach([nil] + ["#FF3B30", "#FF9500", "#34C759", "#30B0C7", "#0A84FF", "#5E5CE6", "#8E8E93"].map(Optional.some), id: \.self) { c in
                            Button { item.color = c } label: {
                                Circle().fill(c.map { Color(hex: $0) } ?? tint).frame(width: 28, height: 28)
                                    .overlay { if item.color == c { Image(systemName: "checkmark").font(.caption.weight(.bold)).foregroundStyle(.white) } }
                                    .overlay { if c == nil { Circle().strokeBorder(.white.opacity(0.6), lineWidth: 1) } }
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(c == nil ? "予定と同じ色" : "色")
                        }
                    }
                }
                if !isNew { Section {
                    Button("すぐ後に複製", systemImage: "plus.square.on.square") {
                        var x = item
                        x.id = UUID().uuidString.lowercased()
                        let r = SubSchedule.clamp(item.endMin, item.endMin + item.minutes, total: total)
                        x.startMin = r.0; x.endMin = r.1
                        onSave(item); onDuplicate?(x); dismiss()
                    }
                    Button("外す", role: .destructive) { onDelete(); dismiss() }
                } }
            }
            .navigationTitle(isNew ? "追加" : item.lane == .event ? "予定" : "タスク")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("キャンセル") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isNew ? "追加" : "保存") {
                        if item.title.trimmingCharacters(in: .whitespaces).isEmpty { item.title = item.lane == .event ? "予定" : "やること" }
                        onSave(item); dismiss()
                    }.fontWeight(.semibold)
                }
            }
        }
    }
}
