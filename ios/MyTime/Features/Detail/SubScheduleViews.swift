import SwiftUI
import MyTimeCore

// MARK: - 予定の詳細の上のプレビュー（純正「カレンダー」の予定の詳細と同じ、時刻の目盛りに予定の札を置いた小さな日の表示）

/// 予定の前後の時間を目盛りで表示し、予定の札の中に詳細スケジュール（予定・タスク）を名前と時刻まで並べる。
/// - 前後の予定は出さない（この予定と、その中の詳細スケジュールだけ）
/// - 今の時刻の赤い線、進行中のものは白く浮かせ、終わったタスクは灰色に取り消し線
/// - 押すと詳細スケジュールを開く
struct EventDayPreview: View {
    var event: MTEvent
    /// 繰り返しの予定の、どの回か（規則上の開始）。単発なら nil
    var originalStart: EpochMs?
    var start: EpochMs
    var end: EpochMs
    var tint: Color
    var struck = false

    @Environment(AppModel.self) private var model
    private let gutter: CGFloat = 44

    /// 表示する時間の範囲：予定の15分前〜15分後を、30分ごとにそろえる（2〜9時間）。上下の余白を作りすぎない
    private var window: (start: EpochMs, end: EpochMs) {
        let half = 30 * MINUTE
        let ws = (start - 15 * MINUTE) / half * half
        var we = (end + 15 * MINUTE + half - 1) / half * half
        we = min(ws + 9 * HOUR, max(ws + 2 * HOUR, we))
        return (ws, we)
    }

    /// 上下の目盛りの文字が切れないための余白
    private let pad: CGFloat = 9

    var body: some View {
        let w = window
        let hours = Double(w.end - w.start) / Double(HOUR)
        // 小さめに（予定の詳細の中の見本。詳しくは押して開く）
        let hourH: CGFloat = min(64, max(38, 230 / CGFloat(hours)))
        let items = SubSchedule.items(of: event, originalStart: originalStart)
        let total = max(1, Int((end - start) / MINUTE))
        let now = model.now
        let nowMin = Int((now - start) / MINUTE)
        let current = now >= start && now < end ? SubSchedule.current(items, minute: nowMin) : nil
        let y: (EpochMs) -> CGFloat = { pad + CGFloat(max(w.start, min(w.end, $0)) - w.start) / CGFloat(HOUR) * hourH }
        let showNow = now >= w.start && now < w.end && !struck
        VStack(alignment: .leading, spacing: 8) {
            GeometryReader { g in
                let width = g.size.width - gutter
                ZStack(alignment: .topLeading) {
                    grid(window: w, y: y, width: g.size.width)
                    // この予定の札
                    let top = y(start), h = max(30, y(end) - top)
                    eventBlock(items: items, total: total, current: current, width: width, height: h, hourH: hourH,
                               nowY: now > start && now < end && !struck ? y(now) - top : nil)
                        .offset(x: gutter, y: top)
                    if showNow {
                        // 今の時刻：時刻の欄に赤い札、札の上は細い線（日の表示とそろえる）
                        Rectangle().fill(.red).frame(width: width, height: 1.2)
                            .offset(x: gutter, y: y(now) - 0.6)
                            .allowsHitTesting(false)
                        Text(model.hm(now)).font(.system(size: 10, weight: .bold)).monospacedDigit().foregroundStyle(.white)
                            .padding(.horizontal, 4).padding(.vertical, 1.5)
                            .background(Capsule().fill(.red))
                            .frame(width: gutter - 3, alignment: .trailing)
                            .offset(y: y(now) - 8)
                            .allowsHitTesting(false)
                    }
                }
                .frame(width: g.size.width, height: g.size.height, alignment: .topLeading)
            }
            .frame(height: pad * 2 + hourH * CGFloat(hours))
            // 今と次（あるときだけ。説明の文は出さない）
            if !struck, let line = nowNext(items: items, nowMin: nowMin, current: current) {
                Label(line.text, systemImage: line.symbol).labelStyle(CompactLabel())
                    .font(.footnote.weight(.semibold)).foregroundStyle(line.current ? tint : .secondary)
                    .lineLimit(1)
                    .padding(.leading, gutter)
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText(items))
        .accessibilityHint("詳細スケジュールを開きます")
    }

    /// 正時の線と時刻（範囲の中の正時だけ）。30分の線はごくうすく
    private func grid(window w: (start: EpochMs, end: EpochMs), y: @escaping (EpochMs) -> CGFloat, width: CGFloat) -> some View {
        let half: EpochMs = 30 * MINUTE
        let first: EpochMs = (w.start + half - 1) / half * half
        let marks: [EpochMs] = Array(stride(from: first, through: w.end, by: Int(half)))
        return ZStack(alignment: .topLeading) {
            ForEach(marks, id: \.self) { t in
                let hour = model.time.minutesOfDay(t) % 60 == 0
                if hour {
                    Text("\(model.time.minutesOfDay(t) / 60):00").font(.caption2).foregroundStyle(.secondary).monospacedDigit()
                        .frame(width: gutter - 8, alignment: .trailing)
                        .offset(y: y(t) - 7)
                }
                Rectangle().fill(Color(.separator).opacity(hour ? 0.6 : 0.22)).frame(width: width - gutter, height: 0.5)
                    .offset(x: gutter, y: y(t))
            }
        }
        .accessibilityHidden(true)
    }

    /// 予定の札。詳細スケジュールがあれば、その中に名前と時刻を並べる（左＝予定、右＝タスク）
    @ViewBuilder
    private func eventBlock(items: [SubItem], total: Int, current: SubItem?, width: CGFloat, height: CGFloat, hourH: CGFloat, nowY: CGFloat? = nil) -> some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        let fill: AnyShapeStyle = struck ? AnyShapeStyle(Color(.tertiarySystemFill)) : AnyShapeStyle(tint.gradient)
        // 明るい色の予定では黒い文字にする
        let ink = struck ? Color.primary : tint.inkOnFill
        let fg: Color = struck ? .secondary : ink
        ZStack(alignment: .topLeading) {
            shape.fill(fill)
            if let nowY {
                // 過ぎた時間は少し暗く
                Rectangle().fill(Color.black.opacity(0.16)).frame(width: width, height: max(0, nowY))
            }
            if items.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    Text(event.title).font(.subheadline.weight(.bold)).lineLimit(2).strikethrough(struck)
                    Text("\(model.hm(start))–\(model.hm(end))").font(.caption).monospacedDigit().opacity(0.9)
                    if let p = event.placeName, !p.isEmpty, height > 64 {
                        Label(p, systemImage: "location").labelStyle(CompactLabel()).font(.caption).lineLimit(1).opacity(0.9)
                    }
                    if !struck, height > 84 {
                        Spacer(minLength: 0)
                        Label("詳細スケジュールを作る", systemImage: "plus").labelStyle(CompactLabel())
                            .font(.caption.weight(.semibold)).opacity(0.75)
                    }
                }
                .foregroundStyle(fg)
                .padding(.horizontal, 10).padding(.vertical, 6)
                .frame(width: width, height: height, alignment: .topLeading)
            } else {
                let cols = SubSchedule.columns(items)
                let inset: CGFloat = 4
                let laneW = (width - inset * 3) / 2
                // 表示の範囲より長い予定は、左の目盛りと同じ縮尺で置く（範囲の外は切れる）
                let scale = max(height / CGFloat(total), hourH / 60)
                ForEach(items) { it in
                    let c = cols[it.id] ?? (0, 1)
                    let x = inset + (it.lane == .event ? 0 : laneW + inset) + laneW * CGFloat(c.col) / CGFloat(c.of)
                    let h = max(4, CGFloat(it.minutes) * scale - 2)
                    subRow(it, isCurrent: current?.id == it.id, height: h, ink: ink)
                        .frame(width: max(8, laneW / CGFloat(c.of) - (c.of > 1 ? 2 : 0)), height: h)
                        .offset(x: x, y: CGFloat(it.startMin) * scale + 1)
                }
            }
        }
        .frame(width: width, height: height, alignment: .topLeading)
        .clipShape(shape)
    }

    /// 詳細スケジュールの1件（札いっぱいに色を敷き、高さに入るだけ：名前→時刻）
    private func subRow(_ it: SubItem, isCurrent: Bool, height: CGFloat, ink: Color) -> some View {
        let shape = RoundedRectangle(cornerRadius: 5, style: .continuous)
        let isTask = it.lane == .task
        let dim = struck || it.done
        let fill: AnyShapeStyle = dim ? AnyShapeStyle(ink.opacity(0.10))
            : isCurrent ? AnyShapeStyle(ink)
            : AnyShapeStyle(ink.opacity(isTask ? 0.14 : 0.24))
        return ZStack(alignment: .topLeading) {
            shape.fill(fill)
            if isTask && !dim && !isCurrent {
                shape.strokeBorder(ink.opacity(0.45), style: StrokeStyle(lineWidth: 0.8, dash: [3, 2]))
            }
            if height >= 13 {
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    if isTask {
                        Image(systemName: it.done ? "checkmark.circle.fill" : "circle").font(.system(size: 8.5, weight: .bold))
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        Text(it.title).font(.system(size: 11, weight: .semibold)).lineLimit(height >= 36 ? 2 : 1).strikethrough(it.done)
                        if height >= 28 {
                            Text(model.hm(start + EpochMs(it.startMin) * MINUTE)).font(.system(size: 9, weight: .medium)).monospacedDigit().opacity(0.8)
                        }
                    }
                }
                .padding(.horizontal, 5)
                .padding(.vertical, height >= 22 ? 3 : 0)
                .frame(maxHeight: .infinity, alignment: height >= 22 ? .topLeading : .leading)
            }
        }
        .foregroundStyle(dim ? ink.opacity(0.6) : isCurrent ? tint : ink)
        .shadow(color: isCurrent ? .black.opacity(0.2) : .clear, radius: 3, y: 1)
    }

    private func nowNext(items: [SubItem], nowMin: Int, current: SubItem?) -> (text: String, symbol: String, current: Bool)? {
        if let c = current {
            return ("いま：\(c.title)（\(model.hm(start + EpochMs(c.endMin) * MINUTE))まで）", "dot.radiowaves.left.and.right", true)
        }
        if let n = items.filter({ $0.startMin >= max(0, nowMin) && !$0.done }).min(by: { $0.startMin < $1.startMin }), nowMin < Int((end - start) / MINUTE) {
            return ("次：\(model.hm(start + EpochMs(n.startMin) * MINUTE)) \(n.title)", "arrow.forward.circle", false)
        }
        return nil
    }

    private func accessibilityText(_ items: [SubItem]) -> String {
        var s = "\(event.title)、\(model.hm(start))から\(model.hm(end))"
        if !items.isEmpty {
            s += "、詳細スケジュール\(items.count)件：" + items.sorted { $0.startMin < $1.startMin }.prefix(6)
                .map { "\(model.hm(start + EpochMs($0.startMin) * MINUTE)) \($0.title)\($0.done ? "（済み）" : "")" }.joined(separator: "、")
        }
        return s
    }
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

    static let gutter: CGFloat = 52

    private var event: MTEvent? { model.events.first { $0.id == eventId } }
    private var total: Int { max(SubSchedule.step, Int((end - start) / MINUTE)) }
    private var items: [SubItem] { event.map { SubSchedule.items(of: $0, originalStart: originalStart) } ?? [] }
    private var tint: Color { event.map { Color(hex: model.eventColor($0)) } ?? .accentColor }

    var body: some View {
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
                                         onTap: { editing = it },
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
        .background(Color(.systemBackground))
        .navigationTitle("詳細スケジュール")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) { quickBar }
        .toolbar {
            // ＋：時刻を選んで追加
            ToolbarItem(placement: .primaryAction) {
                Button { addWithTime() } label: { Image(systemName: "plus") }
                    .accessibilityLabel("時刻を選んで追加")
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
        .sheet(item: $editing) { it in
            SubItemEditor(item: it, base: start, total: total, tint: tint,
                          onSave: { save(replacing: $0) }, onDelete: { delete(it) },
                          onDuplicate: { x in DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { save(adding: x) } })
                .environment(model)
                .presentationDetents([.medium, .large])
        }
    }

    // MARK: 見出し（レーンの名前と、予定の時間）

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
                        Text("いま：\(c.title)").font(.subheadline.weight(.semibold)).lineLimit(1)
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
                let r = SubSchedule.clamp(t, t + it.minutes, total: total)
                it.startMin = r.0; it.endMin = r.1
                t = r.1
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
        let color = item.color.map { Color(hex: $0) } ?? tint
        let h = CGFloat(item.minutes) / CGFloat(SubSchedule.step) * unit
        // いま最中の予定だけ色を塗って目立たせる。ほかは純正カレンダーのような、うすい色＋左の色の帯
        let nowMin = Int((model.now - base) / MINUTE)
        let isNow = isEvent && item.startMin <= nowMin && nowMin < item.endMin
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
            // 下の端：なぞって長さを変える
            Color.clear.frame(height: 12).frame(maxWidth: .infinity).contentShape(Rectangle())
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
            if isEvent && !isNow { Rectangle().fill(color.opacity(isPast ? 0.5 : 1)).frame(width: 3.5) }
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
