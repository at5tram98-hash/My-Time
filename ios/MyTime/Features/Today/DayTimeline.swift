import SwiftUI
import MyTimeCore

/// 1日の時刻軸。`mainFraction` を渡すと左（予定）と右（タスク）のレーンに分ける。nil なら1列（カレンダーの日表示）。
///
/// Web 版の時間軸と同じ操作：
/// - 空白を長押し → 指で上下になぞって範囲を選び、離すと作成画面（左のレーン＝予定、右のレーン＝タスク）
/// - 予定・タスクを長押し → 上下に動かすと15分刻みで移動（離したときだけ保存。他と重なると赤く示す）
/// - 予定・タスクの上端・下端を長押し → 上下に動かすと開始・終了だけを15分刻みで変更
/// - 予定・タスクを長押しして動かさずに離す → 操作メニュー（開く・編集・複製・削除）
/// - 繰り返し予定を動かしたときは「この回のみ」を確認してから変更（ほかの回は変えない）
/// - 縦スクロールとピンチ（時刻の間隔の拡大・縮小）はこの領域の中だけ。赤い線と時刻は今日だけ。
struct DayTimeline: View {
    static let gutter: CGFloat = 44
    static let snap: EpochMs = 15
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.myTimeBeta) private var beta
    var day: EpochMs
    var now: EpochMs
    var events: [EventOccurrence]
    var tasks: [MTTask]
    var mainFraction: CGFloat?
    /// 計画のレーン（右端・灰色）の幅の割合。nil なら出さない
    var tomorrowFraction: CGFloat? = nil
    var calendarJump: CalendarTimeJump? = nil
    var betaMorning: MorningCalendarEntry? = nil
    /// 鍵を閉めている間は、動かす・伸び縮み・長押しでの作成をしない
    var locked = false
    /// 閉めている間に動かそうとした
    var onBlocked: () -> Void = {}
    /// 計画のレーンの空白を長押し→その時間で計画を作る
    var onPlanCreate: ((EpochMs, EpochMs) -> Void)? = nil
    /// 計画をタップ
    var onPlanTap: ((String) -> Void)? = nil
    /// 左右になぞって日を変える（-1：次の日へ＝左へなぞった、1：前の日へ）
    var onSwipeDay: ((Int) -> Void)? = nil

    @State private var hourHeight: CGFloat = 56
    /// ピンチで決めた時刻の間隔（次に開いたときも同じ）
    @AppStorage("calendar.hourHeight") private var savedHourHeight: Double = 56
    @State private var pinchBase: CGFloat?
    /// ピンチしている間だけ true（途中で取り消されても必ず false に戻る）
    @GestureState private var pinching = false
    /// ピンチを始めたときに指の下にあった時刻（0時から何時間か）と、画面の中の指の高さ
    @State private var pinchHold: PinchHold?
    /// 中身の上端の位置（スクロールで毎フレーム変わるので、描き直しを起こさない入れ物に）
    @State private var scrollTrack = ScrollTrack()
    @State private var pinchLimit = 0
    /// ほかの人の細い帯を押したときの中身
    @State private var peek: EventOccurrence?
    /// 空白の長押しで作る新規の仮範囲（分）
    @State private var creating: Creating?
    /// 予定・タスクを長押しで動かしている間（そのあいだは縦のスクロールを止める）
    @State private var dragging = false
    @State private var createFeedback = 0
    @State private var createSnap = 0
    /// 動かさない長押しで開くメニュー
    @State private var menuFor: Block?
    /// 繰り返しの1回を変えるときの確認待ち
    @State private var pendingOccurrence: PendingOccurrence?
    @State private var confirmDelete: Block?

    private struct PinchHold { var hours: CGFloat; var y: CGFloat }
    private final class ScrollTrack { var top: CGFloat = 0 }

    struct Creating: Equatable {
        var lane: Int
        var anchorMin: Int
        var curMin: Int
        var lo: Int { min(anchorMin, curMin) }
        var hi: Int { max(anchorMin, curMin) }
    }

    struct PendingOccurrence: Identifiable {
        var id: String { block.id }
        var block: Block
        var start: EpochMs
        var end: EpochMs
        var verb: String
    }

    struct Block: Identifiable, Equatable {
        enum Kind { case event, task, check, session }
        var id: String
        var kind: Kind
        /// 予定は回の ID（`master@start`）、タスク・確認はタスク ID、作業枠は親のタスク ID
        var refId: String
        var title: String
        var start: EpochMs
        var end: EpochMs
        /// 遅れて現在まで延ばして見せているときも、伸縮は本来の終了から
        var plannedEnd: EpochMs
        var color: Color
        var symbol: String
        var lane: Int
        var placed: PlacedItem
        var faded: Bool
        var running: Bool
        /// 場所・持ち物・メモなど（余裕があればアイコン付きで表示）
        var meta: [Meta] = []
        /// 翌日計画（灰色。この画面では動かさない）
        var tomorrow = false
        /// 遅れている（予定の終わりを過ぎても終わっていない）
        var late = false
        /// シフトの調整中
        var pending = false
        /// 取り消した予定（灰色にして取り消し線を引くだけ。札や×印は付けない）
        var struck = false
        /// ほかの人（「自分」以外のカレンダー）の予定なら、その人。札の右上に人のしるしを付ける
        var person: MTCalendar? = nil
        /// 予定の前の移動時間（分）。札の上に「移動」の帯を出す
        var travel: Int? = nil
        var actual = false
        var plannedOutline = false
        /// 残りを添えるか（休憩・食事などは数えない）
        var counted = true
        var movable: Bool { !tomorrow && !actual && (kind == .event || kind == .task) }
        static func == (a: Block, b: Block) -> Bool { a.id == b.id && a.start == b.start && a.end == b.end && a.placed == b.placed && a.faded == b.faded && a.running == b.running && a.title == b.title && a.meta == b.meta && a.late == b.late && a.pending == b.pending && a.struck == b.struck && a.person?.id == b.person?.id && a.travel == b.travel && a.actual == b.actual && a.plannedOutline == b.plannedOutline }
    }

    struct Meta: Equatable, Hashable {
        var symbol: String
        var text: String
    }

    /// 札の並びなど、時刻の間隔に関係しない計算の覚え（変えても画面を描き直さない入れ物）
    private final class Still {
        var revision = -1
        var key = ""
        var day: EpochMs = 0
        var blocks: [Block] = []
        var wakes: [Checkpoint] = []
        var gaps: [(EpochMs, EpochMs)] = []
        var others: [(EventOccurrence, Int)] = []
    }
    @State private var still = Still()
    /// ピンチ・なぞって作る・札を動かしている間は、並びの計算を1回で済ませる（指の動きのたびに全部の札を組み立て直さない）。
    /// 途中で保存や同期が入ったら作り直す
    private func refreshStill() {
        let revision = model.departureRevision
        let moving = pinchBase != nil || creating != nil || dragging
        if moving && still.revision == revision && still.day == day { return }
        // 起床の線は、起床の補正が読み直しなしで変わることがあるので毎回
        still.wakes = beta ? [] : wakeMarks
        // 読み直しも分の変わり目もなければ、並びは同じ（15秒ごと・メニューの開閉などの描き直しで、全部の札を組み立て直さない）。
        // 組み立てない回も、変わったら描き直せるように、もとのデータは見張っておく
        _ = (model.tasks, model.events, model.subtasks, model.settings, model.belongingsCatalog, model.wakeRule)
        let key = "\(model.dataRevision)|\(revision)|\(day)|\(now / MINUTE)|\(mainFraction == nil)|\(tomorrowFraction == nil)|\(Prefs.string(Prefs.otherPeople, "faint"))"
        if !beta && still.key == key { return }
        still.key = key
        still.others = minimizedOthers()
        still.blocks = makeBlocks()
        still.gaps = beta ? [] : freeGaps()
        still.revision = revision
        still.day = day
    }

    var body: some View {
        let _ = refreshStill()
        let blocks = still.blocks
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                ZStack(alignment: .topLeading) {
                    grid
                    // ピンチの間だけ、画面の上端に来るべき所に置く目印（ここへ合わせると、指の下の時刻が動かない）
                    if let hold = pinchHold {
                        VStack(spacing: 0) {
                            Color.clear.frame(width: 1, height: max(0, hold.hours * hourHeight - hold.y))
                            Color.clear.frame(width: 1, height: 1).id("pinchTop")
                        }
                        .allowsHitTesting(false)
                    }
                    GeometryReader { geo in
                        let width = geo.size.width - Self.gutter
                        ZStack(alignment: .topLeading) {
                            emptyArea(width: width)
                            if mainFraction != nil {
                                Rectangle().fill(Color(.separator)).frame(width: 0.5, height: hourHeight * 24).offset(x: Self.gutter + laneX(1, width)).allowsHitTesting(false)
                            }
                            if tomorrowFraction != nil {
                                // 翌日計画のレーン：薄い灰色の帯
                                Rectangle().fill(Color(.secondarySystemFill).opacity(0.5))
                                    .frame(width: laneWidth(2, width), height: hourHeight * 24)
                                    .overlay(alignment: .leading) { Rectangle().fill(Color(.separator)).frame(width: 0.5) }
                                    .offset(x: Self.gutter + laneX(2, width)).allowsHitTesting(false)
                            }
                            if beta && model.time.isSameDay(day, now) { nowLine(width: geo.size.width) }
                            if !beta {
                                // 過ぎた時間はほんの少し暗く（これからの時間が目に入りやすい）
                                if model.time.isSameDay(day, now) {
                                    Rectangle().fill(Color.primary.opacity(0.035))
                                        .frame(width: width, height: max(0, CGFloat(model.time.minutesOfDay(now)) / 60 * hourHeight))
                                        .offset(x: Self.gutter)
                                        .allowsHitTesting(false)
                                }
                                // 空き時間（1時間以上）：押すとその時間で予定を作る
                                ForEach(still.gaps, id: \.0) { g in
                                    FreeGapChip(minutes: Int((g.1 - g.0) / MINUTE)) {
                                        if locked { onBlocked(); return }
                                        router.open(.editor(EditorSeed(kind: .event, start: g.0, end: min(g.1, g.0 + HOUR))))
                                    }
                                    .frame(width: max(40, laneWidth(0, width) - 6))
                                    .offset(x: Self.gutter + laneX(0, width) + 3,
                                            y: CGFloat(model.time.minutesOfDay(g.0) + Int((g.1 - g.0) / MINUTE) / 2) / 60 * hourHeight - 20)
                                    .transition(.scale(scale: 0.9).combined(with: .opacity))
                                }
                            }
                            ForEach(blocks) { b in
                                let cardWidth = max(8, laneWidth(b.lane, width) / CGFloat(b.placed.columns) - 3)
                                TimelineBlock(
                                    block: b, hourHeight: hourHeight, cardWidth: cardWidth, locked: locked, onBlocked: onBlocked,
                                    conflicts: { s, e in blocks.contains { o in o.id != b.id && o.lane == b.lane && !o.faded && !o.struck && o.person == nil && o.kind != .session && o.start < e && s < o.end } },
                                    onMove: { move(b, to: $0) },
                                    onResize: { s, e in resize(b, start: s, end: e) },
                                    onTap: { open(b) },
                                    // 動かさずに長押し：小さなカード（中身・ずらす・開始・複製・削除。そこからさらに詳しく）
                                    onMenu: { if b.tomorrow { open(b) } else { menuFor = b } },
                                    onDragging: { dragging = $0 },
                                    onSwipeDay: onSwipeDay
                                )
                                .frame(width: cardWidth, height: max(beta ? 2 : 22, CGFloat(b.placed.height) / 60 * hourHeight - 2))
                                .modifier(BlockZoom(block: b))
                                .offset(x: Self.gutter + laneX(b.lane, width) + laneWidth(b.lane, width) * CGFloat(b.placed.column) / CGFloat(b.placed.columns) + 1, y: CGFloat(b.placed.top) / 60 * hourHeight + 1)
                                // 日を開いたとき、朝から順に札がふわっと出る（ベータだけ。日をめくるたびに出直すとちらつく）
                                .modifier(BetaAppear(enabled: beta, delay: min(0.25, Double(b.placed.top) / 1440 * 0.35)))
                            }
                            // ほかの人の予定を「小さく」：予定のレーンの右端に、人の色の細い帯（押すと中身）
                            ForEach(still.others, id: \.0.id) { o, col in
                                let top = CGFloat(max(0, Int((max(o.start, day) - day) / MINUTE))) / 60 * hourHeight
                                let bottom = CGFloat(min(24 * 60, Int((min(o.end, model.time.addDays(day, 1)) - day) / MINUTE))) / 60 * hourHeight
                                OtherSlimBar(occurrence: o, height: max(14, bottom - top - 2)) { peek = o }
                                    .offset(x: Self.gutter + laneX(0, width) + laneWidth(0, width) + 2 + CGFloat(col) * 9, y: top + 1)
                                    .popover(isPresented: Binding(get: { peek?.id == o.id }, set: { if !$0 { peek = nil } }), arrowEdge: .leading) {
                                        OtherPeek(occurrence: o) { peek = nil; router.open(.event(o.id)) }
                                            .presentationCompactAdaptation(.popover)
                                    }
                            }
                            if let c = creating { creatingGhost(c, width: width) }
                            // 出発の時刻：チェックポイントと同じ位置（時刻の列）に「8:35 ◆」だけを出す（移動時間のある予定）
                            ForEach(blocks.filter { $0.travel != nil && !$0.tomorrow }) { b in
                                let leave = b.start - EpochMs(b.travel ?? 0) * MINUTE
                                if model.time.isSameDay(leave, day) {
                                    DepartureMark(leave: leave, minutes: b.travel ?? 0, tint: b.color) { open(b) }
                                        .offset(x: 1, y: CGFloat(model.time.minutesOfDay(leave)) / 60 * hourHeight - 9)
                                }
                            }
                            // チェックポイント：予定のレーンにオレンジの固定の線
                            ForEach(model.checkpoints(on: day)) { c in
                                // 現在時刻の札と重なるときは、札を時刻の列の右へよける
                                let nearNow = model.time.isSameDay(day, now) && abs(CGFloat(c.at - now) / CGFloat(HOUR) * hourHeight) < 20
                                CheckpointLine(checkpoint: c, width: max(40, laneWidth(0, width)), gutter: Self.gutter, nearNow: nearNow) { router.open(.checkpoint(c)) }
                                    .offset(y: CGFloat(model.time.minutesOfDay(c.at)) / 60 * hourHeight - 9)
                            }
                            // 起床アラーム：その曜日に鳴るアラームを「起床」の線で。押すと朝の画面
                            ForEach(beta ? wakeMarks : still.wakes, id: \.id) { c in
                                let nearNow = beta && model.time.isSameDay(day, now) && abs(CGFloat(c.at - now) / CGFloat(HOUR) * hourHeight) < 20
                                CheckpointLine(checkpoint: c, width: max(40, laneWidth(0, width)), gutter: Self.gutter, nearNow: nearNow, tint: beta ? .orange : .yellow, symbol: "alarm.fill") {
                                    router.openTasks(model.morning.active != nil ? .morningRun : .morning)
                                }
                                .offset(y: CGFloat(model.time.minutesOfDay(c.at)) / 60 * hourHeight - 9)
                            }
                            if !beta && model.time.isSameDay(day, now) { nowLine(width: geo.size.width) }
                        }
                    }
                }
                .frame(height: hourHeight * 24 + 8)
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named("dayScroll")).minY } action: { scrollTrack.top = $0 }
            }
            .coordinateSpace(name: "dayScroll")
            .guardsTaps()
            .dockTabBarOnScroll()
            .modifier(HeaderFoldTracker(enabled: !beta))
            // 下に浮かぶ「今日」などに、最後の時間が隠れないように
            // 浮かぶタブバー・ボタンの下に 23時台が隠れないよう、どちらの見た目でも余白をとる
            .contentMargins(.bottom, 140, for: .scrollContent)
            // 下に引っぱって最新に（予定・朝・ChatGPT・ロック画面）
            .refreshable { await model.refreshAll() }
            .scrollIndicators(.hidden)
            .sheet(item: $menuFor) { b in
                quickLook(b)
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
            }
            .confirmationDialog("削除しますか？", isPresented: Binding(get: { confirmDelete != nil }, set: { if !$0 { confirmDelete = nil } }), presenting: confirmDelete) { b in
                deleteButtons(b)
            }
            // 長押しで作る・動かす間だけスクロールを止める（ふだんは上下になぞってスクロールできる）
            .scrollDisabled(creating != nil || dragging || pinching)
            .onAppear {
                if !beta { hourHeight = CGFloat(min(150, max(28, savedHourHeight))) }
                // ほかの画面から「この時刻を見る」で来たとき
                if !beta, let j = calendarJump {
                    DispatchQueue.main.async {
                        withAnimation(reduceMotion ? nil : .smooth(duration: 0.45)) { proxy.scrollTo("h\(min(23, max(0, j.minute / 60)))", anchor: .top) }
                    }
                    return
                }
                // はじめの位置：今日は「いま」を画面の上から3割ほどに。ほかの日は最初の予定（なければ8時）が上の方に来るように
                if beta, let initial = betaInitialHour {
                    proxy.scrollTo("h\(initial)", anchor: .top)
                } else if model.time.isSameDay(day, now) {
                    proxy.scrollTo("h\(model.time.minutesOfDay(now) / 60)", anchor: UnitPoint(x: 0.5, y: 0.3))
                } else {
                    let d1 = model.time.addDays(day, 1)
                    let first = events.filter { !$0.event.allDay && $0.start >= day && $0.start < d1 }.map(\.start).min()
                    let h = first.map { model.time.minutesOfDay($0) / 60 } ?? 8
                    proxy.scrollTo("h\(max(0, h - 1))", anchor: .top)
                }
            }
            .onChange(of: calendarJump) { _, request in
                guard let request else { return }
                withAnimation(reduceMotion ? nil : .smooth(duration: 0.38)) {
                    proxy.scrollTo("h\(min(23, max(0, request.minute / 60)))", anchor: .top)
                }
            }
            .simultaneousGesture(
                MagnifyGesture()
                    .updating($pinching) { _, on, _ in on = true }
                    .onChanged { v in
                        let base = pinchBase ?? hourHeight
                        if pinchBase == nil {
                            pinchBase = base
                            let y = v.startLocation.y
                            pinchHold = PinchHold(hours: (y - scrollTrack.top) / base, y: y)
                        }
                        let raw = base * v.magnification
                        // 端（いちばん広い・狭い）に来たら軽く知らせる
                        if (raw >= 150 || raw <= 28) && hourHeight > 28 && hourHeight < 150 { pinchLimit += 1 }
                        hourHeight = min(150, max(28, raw))
                    }
                    .onEnded { _ in endPinch() }
            )
            // 間隔が変わるたびに、指の下の時刻が指の下に残るように送る（1フレームごとに指に付いて動く）
            .onChange(of: hourHeight) { _, _ in
                guard pinchHold != nil else { return }
                var t = Transaction(); t.disablesAnimations = true
                withTransaction(t) { proxy.scrollTo("pinchTop", anchor: .top) }
            }
            // 動かしている途中・範囲を決めている途中で鍵を閉めたら、その操作はやめる（スクロールも戻す）
            .onChange(of: locked) { _, on in
                if on { creating = nil; dragging = false }
            }
            // 離したとき・取り消されたとき
            .onChange(of: pinching) { _, on in
                if !on { endPinch() }
            }
        }
        .sensoryFeedback(.impact(weight: .medium), trigger: createFeedback)
        .sensoryFeedback(.impact(weight: .light), trigger: pinchLimit)
        .sensoryFeedback(.selection, trigger: createSnap)
        // 確認は画面の中央に（吹き出しの矢印がずれない）
        .alert("繰り返しの予定です", isPresented: Binding(get: { pendingOccurrence != nil }, set: { if !$0 { pendingOccurrence = nil } }), presenting: pendingOccurrence) { p in
            Button("この回のみ\(p.verb)") { commitOccurrence(p) }
            Button("キャンセル", role: .cancel) { pendingOccurrence = nil }
        } message: { p in
            Text("\(model.hm(p.start))〜\(model.hm(p.end))に\(p.verb)します。ほかの回は変わりません。")
        }
    }

    private func endPinch() {
        guard pinchBase != nil else { return }
        pinchBase = nil; pinchHold = nil
        if !beta { savedHourHeight = Double(hourHeight) }
    }

    // MARK: 背景（時刻の目盛り・現在線）

    private var grid: some View {
        VStack(spacing: 0) {
            ForEach(0..<24, id: \.self) { h in
                HStack(alignment: .top, spacing: 6) {
                    // 今日の過ぎた時刻は薄く（これからの時刻が目に入る）
                    Text("\(h):00").font(.caption2).monospacedDigit()
                        .foregroundStyle(model.time.isSameDay(day, now) && (h + 1) * 60 <= model.time.minutesOfDay(now) ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.secondary))
                        .frame(width: Self.gutter - 8, alignment: .trailing)
                        .offset(y: -6)
                        // 0時と、「いま」の赤い時刻と重なる時刻は出さない（重なって読めなくならないように）
                        .opacity(h == 0 && !beta ? 0 : !beta && nearNowLabel(h) ? 0 : 1)
                    Rectangle().fill(Color(.separator).opacity(0.6)).frame(height: 0.5)
                }
                .frame(height: hourHeight, alignment: .top)
                // 広げたときは30分の目盛りをうすく（時刻を読み取りやすく）
                .overlay(alignment: .leading) {
                    if hourHeight >= 72 {
                        HStack(spacing: 6) {
                            // 30分ごとの時刻（12:30 など）。正時より小さく薄く。「いま」の赤い時刻と重なるときは出さない
                            Text("\(h):30").font(.system(size: 10)).monospacedDigit().foregroundStyle(.tertiary)
                                .frame(width: Self.gutter - 8, alignment: .trailing)
                                .opacity(!beta && nearNowLabel(h, 30) ? 0 : 1)
                            Rectangle().fill(Color(.separator).opacity(0.25)).frame(height: 0.5)
                        }
                        .transition(.opacity)
                    }
                }
                .id(beta ? "h\(h)" : "grid-\(h)")
                .id("h\(h)")
            }
        }
        .accessibilityHidden(true)
    }

    private func nearNowLabel(_ h: Int, _ m: Int = 0) -> Bool {
        guard model.time.isSameDay(day, now) else { return false }
        return abs(h * 60 + m - model.time.minutesOfDay(now)) < Int(14 * 60 / hourHeight) + 1
    }

    /// 自分の予定のない時間（1時間以上）。7時〜23時、今日はいまから先だけ
    private func freeGaps() -> [(EpochMs, EpochMs)] {
        let d1 = model.time.addDays(day, 1)
        var cursor = day + 7 * HOUR
        if model.time.isSameDay(day, now) { cursor = max(cursor, ((now / (15 * MINUTE)) + 1) * 15 * MINUTE) }
        let end = day + 23 * HOUR
        guard cursor < end else { return [] }
        let mine = events.filter { !$0.event.allDay && !$0.isStruck && !model.isOtherPerson($0.event.calendarId) && $0.start < d1 && $0.end > day }
        let busy = (mine.map { ($0.departureTime ?? $0.start, max($0.end, shownSpan($0, now: now).end)) }
            + tasks.compactMap { t in t.isDone ? nil : shownSpan(t, now: now).map { ($0.start, $0.end) } })
            .filter { $0.0 < end && $0.1 > cursor }
            .sorted { $0.0 < $1.0 }
        var out: [(EpochMs, EpochMs)] = []
        for b in busy {
            if b.0 - cursor >= HOUR { out.append((cursor, b.0)) }
            cursor = max(cursor, b.1)
        }
        if end - cursor >= HOUR { out.append((cursor, end)) }
        return out
    }

    /// 「小さく」にしたほかの人の予定と、細い帯の何本目か（重なると横に並べる）
    private func minimizedOthers() -> [(EventOccurrence, Int)] {
        guard !beta, Prefs.minimizeOthers else { return [] }
        let d1 = model.time.addDays(day, 1)
        let list = events.filter { !$0.event.allDay && $0.start < d1 && $0.end > day && model.isOtherPerson($0.event.calendarId) }
            .sorted { $0.start < $1.start }
        var colEnds: [EpochMs] = []
        return list.map { o in
            if let i = colEnds.firstIndex(where: { $0 <= o.start }) { colEnds[i] = o.end; return (o, i) }
            colEnds.append(o.end); return (o, colEnds.count - 1)
        }
    }

    /// 細い帯の分だけ、予定のレーンの右を空ける
    private var slimReserve: CGFloat {
        let n = (still.others.map(\.1).max() ?? -1) + 1
        return n == 0 ? 0 : CGFloat(n) * 9 + 4
    }

    private func nowLine(width: CGFloat) -> some View {
        let y = CGFloat(model.time.minutesOfDay(now)) / 60 * hourHeight
        return ZStack(alignment: .leading) {
            Rectangle().fill(Color.red).frame(height: 1.5).padding(.leading, Self.gutter)
            if !beta { NowPulse().offset(x: Self.gutter - 4) }
            Text(model.hm(now)).font(.caption2.weight(.bold)).monospacedDigit().foregroundStyle(.white)
                .padding(.horizontal, 4).padding(.vertical, 1)
                .background(Capsule().fill(Color.red))
                .frame(width: Self.gutter, alignment: .trailing)
        }
        .frame(width: width, alignment: .leading)
        .offset(y: y - 8)
        .allowsHitTesting(false)
        .accessibilityLabel("現在 \(model.hm(now))")
    }

    /// 予定とタスクに使える幅（翌日計画のレーンを除く）
    private func mainWidth(_ width: CGFloat) -> CGFloat { width * (1 - (tomorrowFraction ?? 0)) }
    private func laneX(_ lane: Int, _ width: CGFloat) -> CGFloat {
        if lane == 2 { return mainWidth(width) }
        guard let f = mainFraction else { return 0 }
        return lane == 0 ? 0 : mainWidth(width) * f
    }
    private func laneWidth(_ lane: Int, _ width: CGFloat) -> CGFloat {
        if lane == 2 { return width * (tomorrowFraction ?? 0) }
        guard let f = mainFraction else { return mainWidth(width) - slimReserve }
        return lane == 0 ? mainWidth(width) * f - slimReserve : mainWidth(width) * (1 - f)
    }

    // MARK: 空白の長押しで作成

    private func minute(atY y: CGFloat) -> Int {
        Int(max(0, min(24 * 60, y / hourHeight * 60)))
    }

    /// 予定・タスクのない所。長押しで仮の範囲が現れ、なぞって長さを決め、離すと作成画面へ
    private func emptyArea(width: CGFloat) -> some View {
        Color.clear
            .contentShape(Rectangle())
            .frame(width: Self.gutter + width, height: hourHeight * 24)
            // 長押し→上下になぞって範囲を決める（UIKit のジェスチャーなので、ふだんの上下スクロールを邪魔しない）
            .overlay {
                // 予定の追加は少し長めの長押し（スクロールや札のつかみ損ねで出ないように）
                PressDragRecognizer(
                    minimumDuration: 0.75,
                    onBegan: { p in
                        if locked { onBlocked(); return }
                        updateCreating(start: p, current: p, moved: false, width: width)
                    },
                    onChanged: { p, t in
                        // 鍵を閉めて始めた・途中で閉めた長押しでは、範囲を出さない
                        guard !locked, creating != nil else { return }
                        updateCreating(start: CGPoint(x: p.x - t.width, y: p.y - t.height), current: p, moved: abs(t.height) > 6, width: width)
                    },
                    onEnded: { _, _ in finishCreating() },
                    onCancelled: { creating = nil },
                    onSwipe: onSwipeDay.map { f in { n in if creating == nil { f(n) } } }
                )
            }
            .accessibilityElement()
            .accessibilityLabel("時間軸の空き")
            .accessibilityHint("長押しして上下になぞると、その時間で新しく追加できます")
            .accessibilityAction(named: "この日に予定を追加") {
                let d0 = model.time.startOfDay(day)
                let s = model.time.isSameDay(day, now) ? ((now / (15 * MINUTE)) + 1) * 15 * MINUTE : d0 + 9 * HOUR
                router.open(.editor(EditorSeed(kind: .event, start: s, end: s + HOUR)))
            }
    }

    private func updateCreating(start: CGPoint, current: CGPoint, moved: Bool, width: CGFloat) {
        let x = start.x - Self.gutter
        let lane = tomorrowFraction != nil && x >= laneX(2, width) ? 2 : (mainFraction.map { _ in x >= laneX(1, width) ? 1 : 0 } ?? 0)
        let anchor = minute(atY: start.y) / Int(Self.snap) * Int(Self.snap)
        let m = Int((Double(minute(atY: current.y)) / Double(Self.snap)).rounded()) * Int(Self.snap)
        let cur = !moved ? anchor + 60 : (m <= anchor ? min(m, anchor - Int(Self.snap)) : max(m, anchor + Int(Self.snap)))
        let next = Creating(lane: creating?.lane ?? lane, anchorMin: anchor, curMin: max(0, min(24 * 60, cur)))
        if creating == nil { createFeedback += 1 }
        // 始めた瞬間は上の1回だけ（目盛りの触覚は、なぞって動いたときに）
        if let c = creating, c.curMin != next.curMin { createSnap += 1 }
        if reduceMotion { creating = next } else { withAnimation(.interactiveSpring()) { creating = next } }
    }

    private func finishCreating() {
        guard let c = creating else { return }
        creating = nil
        let d0 = model.time.startOfDay(day)
        let s = d0 + EpochMs(c.lo) * MINUTE, e = d0 + EpochMs(c.hi) * MINUTE
        let kind: EditorSeed.Kind = (mainFraction != nil && c.lane == 1) || c.lane == 2 ? .task : .event
        // 計画のレーンでは、この日の計画（下書き）に入れる
        if c.lane == 2 { onPlanCreate?(s, e); return }
        router.open(.editor(EditorSeed(kind: kind, start: s, end: e)))
    }

    private func creatingGhost(_ c: Creating, width: CGFloat) -> some View {
        let d0 = model.time.startOfDay(day)
        let isTask = (mainFraction != nil && c.lane == 1) || c.lane == 2
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        return VStack(alignment: .leading, spacing: 1) {
            Text(c.lane == 2 ? "計画に追加" : isTask ? "新しいタスク" : "新しい予定").font(.caption.weight(.semibold))
            Text("\(model.hm(d0 + EpochMs(c.lo) * MINUTE))〜\(model.hm(d0 + EpochMs(c.hi) * MINUTE))").font(.caption2).monospacedDigit()
        }
        .foregroundStyle(Color.accentColor)
        .padding(.horizontal, 6).padding(.vertical, 3)
        .frame(width: max(8, laneWidth(c.lane, width) - 3), height: max(18, CGFloat(c.hi - c.lo) / 60 * hourHeight - 2), alignment: .topLeading)
        .background(shape.fill(Color.accentColor.opacity(0.18)))
        .overlay(shape.strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 1.5, dash: [5, 3])))
        .offset(x: Self.gutter + laneX(c.lane, width) + 1, y: CGFloat(c.lo) / 60 * hourHeight + 1)
        .allowsHitTesting(false)
        .transition(.opacity)
    }

    // MARK: 予定・タスク・確認・作業枠の配置

    /// この日に鳴る起床アラーム（時刻の線として出す）。30分以内に続くアラームは1本にまとめる
    private var betaInitialHour: Int? {
        let morning = betaMorning ?? model.calendarMorning(on: day)
        guard let first = ([morning.preparation].compactMap { $0 } + morning.alarms.prefix(1).map(\.at)).min() else { return nil }
        if model.time.isSameDay(day, now), now > first + 2 * HOUR { return nil }
        return max(0, model.time.calendar.component(.hour, from: model.time.date(first)) - 1)
    }

    private var wakeMarks: [Checkpoint] {
        let d0 = model.time.startOfDay(day)
        if beta {
            let alarms = (betaMorning ?? model.calendarMorning(on: d0)).alarms
            var visible: [Checkpoint] = []
            let minimumGap = EpochMs((19 * 60 / hourHeight).rounded(.up)) * MINUTE
            for mark in alarms {
                if let last = visible.last, mark.at - last.at < minimumGap { continue }
                visible.append(mark)
            }
            return visible
        }
        let times = model.morning.alarms.filter(\.enabled)
            .filter { $0.weekdays.isEmpty || $0.weekdays.contains(model.time.weekday(d0)) }
            .map { $0.hour * 60 + $0.minute }
            // 自動の起床（その日の予定に合わせた時刻）
            + model.autoWakeAlarms.filter { model.time.isSameDay($0.at, d0) }.map { model.time.minutesOfDay($0.at) }
        let sortedTimes = Array(Set(times)).sorted()
        var groups: [[Int]] = []
        for m in sortedTimes {
            if let last = groups.last?.last, m - last <= 30 { groups[groups.count - 1].append(m) } else { groups.append([m]) }
        }
        return groups.map { g in
            Checkpoint(id: "wake-\(g[0])", title: g.count > 1 ? "起床（アラーム\(g.count)つ）" : "起床", at: d0 + EpochMs(g[0]) * MINUTE)
        }
    }

    private func makeBlocks() -> [Block] {
        let d0 = model.time.startOfDay(day), d1 = model.time.addDays(d0, 1)
        /// 配置前の下書き（配置は layoutDay がレーンごとに決める）
        struct Draft { var item: TimedItem; var make: (PlacedItem) -> Block }
        var mains: [Draft] = []
        var details: [Draft] = []
        func add(_ lane: Int, _ d: Draft) { if lane == 0 { mains.append(d) } else { details.append(d) } }
        let taskLane = mainFraction == nil ? 0 : 1
        let minimize = !beta && Prefs.minimizeOthers
        for e in events where !e.event.allDay && e.start < d1 && e.end > d0 && !(minimize && model.isOtherPerson(e.event.calendarId)) {
            let color = Color(hex: model.eventColor(e.event))
            let symbol = e.event.specType.flatMap { SPEC_BY_ID[$0]?.symbol } ?? "calendar"
            let id = "event:\(e.id)"
            // 実際の時間を記録した回は、その時間で
            let span = beta ? ShownSpan(start: e.start, end: e.end, actual: false) : shownSpan(e, now: now)
            let late = !beta && e.event.isManualRun && !span.actual && !e.isStruck && e.start <= now && now < e.end
            add(0, Draft(item: TimedItem(id: id, start: span.start, end: span.end)) { p in
                Block(id: id, kind: .event, refId: e.id, title: e.title, start: span.start, end: span.end, plannedEnd: span.end, color: color, symbol: symbol, lane: 0, placed: p, faded: span.end <= now, running: false, meta: planMeta(span, e.start, e.end) + eventMeta(e.event), late: late, pending: isShiftPending(e.event), struck: e.isStruck, person: model.isOtherPerson(e.event.calendarId) ? model.calendar(e.event.calendarId) : nil, travel: e.isStruck || span.actual ? nil : e.departureLead, actual: span.actual)
            })
        }
        let byId = Dictionary(tasks.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        // 実際に朝の準備をした（している）日：予定の朝の札は出さず、実際の札1枚にまとめる（二重にしない）
        let morningRuns = model.morning.history.filter { $0.finishedAt != nil } + (model.morning.active.map { [$0] } ?? [])
        let morningRunTasks = Set(morningRuns.compactMap(\.taskID))
        let morningRunDays = Set(morningRuns.map { model.time.startOfDay($0.startedAt) })
        func replacedByRun(_ t: MTTask) -> Bool {
            guard !beta, t.specType == .morning || t.isAutoMorning else { return false }
            if morningRunTasks.contains(t.id) { return true }
            guard let s = t.plannedStart ?? t.actualStart else { return false }
            return morningRunDays.contains(model.time.startOfDay(s))
        }
        for t in tasks {
            if beta && t.specType == .morning && t.isArchived { continue }
            if replacedByRun(t) { continue }
            // 朝のあとに持ち物チェック（その日の出発の持ち物の数と、確認した数）
            let bag: (total: Int, left: Int)? = {
                guard t.specType == .morning || t.isAutoMorning else { return nil }
                // ほかの日の朝の分は数えない（札に出ない）
                guard t.status == .running || [t.plannedStart, t.plannedEnd, t.actualStart, t.actualEnd].contains(where: { $0.map { $0 >= d0 - DAY && $0 < d1 + DAY } ?? false }) else { return nil }
                let items = model.belongingsItems(for: model.belongingsContext(for: t.plannedEnd ?? t.plannedStart ?? d0))
                return items.isEmpty ? nil : (items.count, items.filter { !$0.done }.count)
            }()
            let bagMeta = bag.map { [Meta(symbol: $0.left == 0 ? "checkmark.circle.fill" : "bag.fill", text: $0.left == 0 ? "持ち物OK" : "持ち物 \($0.total - $0.left)/\($0.total)")] } ?? []
            if t.kind == .do && !beta {
                // 前の札（予定の時間に1枚。遅れていれば今まで伸ばす）
                if let span = shownSpan(t, now: now), span.actual {
                    // 始めたら、実際の時間で（10.6）
                    guard span.start < d1, span.end > d0 else { continue }
                    let id = "task:\(t.id)", over = t.status == .running && (expectedEnd(t) ?? .max) < now
                    add(taskLane, Draft(item: TimedItem(id: id, start: span.start, end: span.end)) { p in
                        Block(id: id, kind: .task, refId: t.id, title: model.shownTitle(t), start: span.start, end: span.end, plannedEnd: span.end, color: taskColor(t), symbol: IconMap.symbol(t.icon), lane: taskLane, placed: p, faded: t.status == .done, running: t.status == .running,
                              meta: (over ? [Meta(symbol: "clock.badge.exclamationmark", text: "予定より延長")] : []) + planMeta(span, t.plannedStart, t.plannedEnd) + bagMeta + taskMeta(t), actual: true, counted: t.runStyle.clock != .quiet)
                    })
                } else if let s = t.plannedStart, let e = t.plannedEnd, s < d1, e > d0 {
                    // 伸ばすのは、実行中か、予定が今日のものだけ（きのうの未着手の札が、いまの時刻まで伸びて画面を埋めないように）
                    let delayed = delayInfo(t, now: now).delayed && t.status != .running
                    // 朝は持ち物の確認まで（見た目だけ。動かす・伸ばすときは保存してある終わりを使う）
                    let full = model.shownEnd(t) ?? e
                    let end = delayed && !t.isAutoStart && model.time.isSameDay(s, now) ? max(full, now) : full
                    let id = "task:\(t.id)"
                    add(taskLane, Draft(item: TimedItem(id: id, start: s, end: end)) { p in
                        Block(id: id, kind: .task, refId: t.id, title: model.shownTitle(t), start: s, end: end, plannedEnd: e, color: taskColor(t), symbol: IconMap.symbol(t.icon), lane: taskLane, placed: p, faded: t.status == .done, running: t.status == .running, meta: bagMeta + taskMeta(t), late: delayed, counted: t.runStyle.clock != .quiet)
                    })
                }
            } else if t.kind == .do {
                for span in beta ? betaCalendarSpans(t, day: d0, now: now, time: model.time) : taskTimeSpans(t, now: now)
                    where span.start < d1 && max(span.end, span.start + MINUTE) > d0 {
                    let actual = span.source == .actual
                    let id = "task:\(span.id)"
                    add(taskLane, Draft(item: TimedItem(id: id, start: span.start, end: span.end)) { p in
                        Block(id: id, kind: .task, refId: t.id, title: beta && t.specType == .morning ? "朝" : t.title, start: span.start, end: span.end,
                              plannedEnd: span.end, color: taskColor(t), symbol: beta && t.specType == .morning ? "sunrise.fill" : actual ? "clock.fill" : "calendar",
                              lane: taskLane, placed: p, faded: actual && t.isDone, running: actual && span.running,
                              meta: bagMeta + [Meta(symbol: actual ? "clock" : "calendar", text: actual ? "実績" : "予定")] + taskMeta(t),
                              late: !actual && t.status == .notStarted && span.start < now,
                              actual: actual, plannedOutline: !actual)
                    })
                }
            } else if t.kind == .check, let c = t.checkAt, c >= d0, c < d1 {
                let id = "check:\(t.id)"
                add(taskLane, Draft(item: TimedItem(id: id, start: c, end: c + 15 * MINUTE)) { p in
                    Block(id: id, kind: .check, refId: t.id, title: t.title, start: c, end: c + 15 * MINUTE, plannedEnd: c + 15 * MINUTE, color: .checkTask, symbol: t.checked ? "checkmark.circle.fill" : "circle", lane: taskLane, placed: p, faded: t.checked, running: false)
                })
            }
        }
        // 作業枠：日時を決めたサブタスク（タップで親のタスクを開く。動かすのは親の詳細から）
        for s in model.subtasks {
            guard let st = s.plannedStart, let en = s.plannedEnd, st < d1, en > d0, let parent = byId[s.taskId] else { continue }
            let id = "session:\(s.id)"
            add(taskLane, Draft(item: TimedItem(id: id, start: st, end: en)) { p in
                Block(id: id, kind: .session, refId: parent.id, title: "\(parent.title)・\(s.title)", start: st, end: en, plannedEnd: en, color: .accentColor, symbol: "square.stack", lane: taskLane, placed: p, faded: s.done || parent.status == .done, running: false)
            })
        }
        // 朝の準備：実際に準備した時間（履歴）と、いま準備中の時間をタスクのレーンに。押すと朝の画面
        let mr = model.morning
        var runs = mr.history.filter { $0.finishedAt != nil }
        if let a = mr.active { runs.append(a) }
        for r in runs {
            let st = r.startedAt, en = beta ? (r.finishedAt ?? r.pausedAt ?? now) : (r.finishedAt ?? max(now, r.startedAt + 5 * MINUTE))
            guard st < d1, en > d0 else { continue }
            let id = "morning:\(r.id)"
            let running = r.finishedAt == nil && (!beta || r.pausedAt == nil)
            // 朝のタスクを実行中なら、そのタスクの札で見せる（同じものを2つ並べない）
            if beta, let taskID = r.taskID, model.tasks.contains(where: { $0.id == taskID && $0.actualStart != nil }) { continue }
            // 予定の朝の札はこの実際の札にまとめている（上の replacedByRun）。持ち物チェックの数もこちらに
            let bagRun: [Meta] = {
                guard !beta else { return [] }
                let items = model.belongingsItems(for: model.belongingsContext(for: en))
                guard !items.isEmpty else { return [] }
                let left = items.filter { !$0.done }.count
                return [Meta(symbol: left == 0 ? "checkmark.circle.fill" : "bag.fill", text: left == 0 ? "持ち物OK" : "持ち物 \(items.count - left)/\(items.count)")]
            }()
            let shown = beta ? en : max(en, st + 15 * MINUTE)
            add(taskLane, Draft(item: TimedItem(id: id, start: st, end: shown)) { p in
                Block(id: id, kind: .session, refId: "morning:", title: beta ? (r.pausedAt != nil && r.finishedAt == nil ? "朝（一時停止）" : "朝") : running ? "朝 \(r.index + 1)/\(r.steps.count)" : "朝 " + formatSeconds(r.elapsed(now: en)),
                      start: st, end: shown, plannedEnd: en, color: .orange, symbol: "sunrise.fill", lane: taskLane, placed: p,
                      faded: !running, running: running, meta: running ? [Meta(symbol: "arrow.turn.down.right", text: r.current?.name ?? "")] + bagRun : bagRun, actual: beta)
            })
        }
        // 計画：前の日に立てたこの日の計画（承認済みなら承認した時点のまま）を灰色で並べる
        var tomorrowDrafts: [Draft] = []
        if tomorrowFraction != nil, let plan = model.dayPlan(d0) {
            for it in plan.items where it.start < d1 && it.end > d0 {
                let id = "plan:\(it.id)"
                let s = max(it.start, d0), en = min(it.end, d1)
                tomorrowDrafts.append(Draft(item: TimedItem(id: id, start: s, end: en)) { p in
                    Block(id: id, kind: it.kind == .event ? .event : .task, refId: it.id, title: it.title.isEmpty ? "（無題）" : it.title, start: s, end: en, plannedEnd: en, color: .gray, symbol: it.kind == .event ? "calendar" : "checklist", lane: 2, placed: p, faded: false, running: false, tomorrow: true)
                })
            }
        }
        func place(_ list: [Draft]) -> [Block] {
            let placed = Dictionary(layoutDay(list.map(\.item), day: d0, minMinutes: beta ? 1 : 15, time: model.time).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            return list.compactMap { d in placed[d.item.id].map(d.make) }
        }
        return place(mains) + place(details) + place(tomorrowDrafts)
    }

    /// 予定の時刻と違うときだけ、もとの時刻を添える
    private func planMeta(_ span: ShownSpan, _ start: EpochMs?, _ end: EpochMs?) -> [Meta] {
        guard span.actual, let start, let end, abs(span.start - start) >= 5 * MINUTE || abs(span.end - end) >= 5 * MINUTE else { return [] }
        return [Meta(symbol: "calendar", text: "予定 \(model.hm(start))〜\(model.hm(end))")]
    }

    private func taskColor(_ t: MTTask) -> Color {
        if let c = t.extra?["color"]?.stringValue { return Color(hex: c) }
        return t.specType.flatMap { SPEC_BY_ID[$0]?.tint } ?? .accentColor
    }

    private func firstLine(_ s: String) -> String? {
        let l = s.split(whereSeparator: \.isNewline).first.map(String.init)?.trimmingCharacters(in: .whitespaces)
        return l?.isEmpty == false ? l : nil
    }

    private func eventMeta(_ e: MTEvent) -> [Meta] {
        var m: [Meta] = []
        if let r = e.classInfo?["room"]?.stringValue, !r.isEmpty { m.append(Meta(symbol: "door.left.hand.open", text: compactRoom(r))) }
        // その日に小テストがあれば目立たせる
        if let q = ClassQuiz.on(e, day: day, time: model.time) {
            let scope = q.scope
            m.insert(Meta(symbol: "pencil.and.list.clipboard", text: "小テスト" + (scope.map { "・\($0)" } ?? "")), at: 0)
        }
        // 詳細スケジュール：件数と最初の予定（予定の中の予定）
        let subs = SubSchedule.items(e.extra)
        if let f = subs.first { m.append(Meta(symbol: "list.bullet.indent", text: subs.count == 1 ? f.title : "\(f.title) ほか\(subs.count - 1)件")) }
        if let p = e.placeName, !p.isEmpty { m.append(Meta(symbol: "mappin", text: p)) }
        else if e.extra?["meetingUrl"]?.stringValue != nil { m.append(Meta(symbol: "video", text: "オンライン")) }
        // 持ち物・メモは予定の詳細で見る（時刻軸の札には出さず、すっきりさせる）
        return m
    }

    private func taskMeta(_ t: MTTask) -> [Meta] {
        var m: [Meta] = []
        if let p = PlaceValue(t.extra?["place"])?.name ?? t.location, !p.isEmpty { m.append(Meta(symbol: "mappin", text: p)) }
        let b = model.belongingsSelection(source: "task:\(t.id)").map(\.name)
        if !b.isEmpty { m.append(Meta(symbol: "bag", text: b.joined(separator: "・"))) }
        if let n = firstLine(t.notes) { m.append(Meta(symbol: "note.text", text: n)) }
        let subs = model.subtasks(of: t.id)
        if !subs.isEmpty { m.append(Meta(symbol: "checklist", text: "\(subs.filter(\.done).count)/\(subs.count)")) }
        return m
    }

    // MARK: 操作

    private func open(_ b: Block) {
        if b.tomorrow { onPlanTap?(b.refId); return }
        switch b.kind {
        case .event: router.openZooming(.event(b.refId))
        case .session where b.refId == "morning:":
            router.openTasks(model.morning.active != nil ? .morningRun : .morning)
        case .task, .check: router.openZooming(.task(b.refId))
        case .session: router.open(.task(b.refId))
        }
    }

    /// 保存したら true（繰り返しの確認待ち・失敗は false。札は元の位置へ戻る）
    @discardableResult
    private func move(_ b: Block, to newStart: EpochMs) -> Bool {
        let len = b.plannedEnd - b.start
        switch b.kind {
        case .event:
            if parseOccurrenceId(b.refId) != nil {
                pendingOccurrence = PendingOccurrence(block: b, start: newStart, end: newStart + len, verb: "移動")
                return false
            }
            let old = b.start
            return model.perform("\(model.hm(newStart))に移動しました", undo: { try model.repo.moveEvent(b.refId, newStart: old) }) { try model.repo.moveEvent(b.refId, newStart: newStart) }
        case .task:
            let old = b.start
            return model.perform("\(model.hm(newStart))に移動しました", undo: { try model.repo.moveTask(b.refId, newStart: old) }) { try model.repo.moveTask(b.refId, newStart: newStart) }
        case .check, .session:
            return false
        }
    }

    private func resize(_ b: Block, start: EpochMs, end: EpochMs) -> Bool {
        let msg = "\(model.hm(start))〜\(model.hm(end))にしました"
        let oldStart = b.start, oldEnd = b.plannedEnd
        switch b.kind {
        case .event:
            if parseOccurrenceId(b.refId) != nil {
                pendingOccurrence = PendingOccurrence(block: b, start: start, end: end, verb: "変更")
                return false
            }
            return model.perform(msg, undo: { try model.repo.resizeEvent(b.refId, start: oldStart, end: oldEnd) }) { try model.repo.resizeEvent(b.refId, start: start, end: end) }
        case .task:
            return model.perform(msg, undo: { try model.repo.resizeTask(b.refId, start: oldStart, end: oldEnd) }) { try model.repo.resizeTask(b.refId, start: start, end: end) }
        case .check, .session:
            return false
        }
    }

    private func commitOccurrence(_ p: PendingOccurrence) {
        pendingOccurrence = nil
        guard let o = parseOccurrenceId(p.block.refId), let snapshot = model.events.first(where: { $0.id == o.masterId }) else { return }
        model.perform("この回のみ\(model.hm(p.start))〜\(model.hm(p.end))にしました", undo: { try model.repo.saveEvent(snapshot, isNew: false) }) {
            try model.repo.editOccurrence(masterId: o.masterId, originalStart: o.originalStart, start: p.start, end: p.end)
        }
    }

    // MARK: 長押しのカード（タップ＝詳細、長押し＝このカード → さらに詳しく）

    private func quickLook(_ source: Block) -> some View {
        // 遅れて現在まで伸ばした札でも、カードには本来の終了を出す
        let b: Block = {
            var x = source
            x.end = x.plannedEnd
            if x.kind == .task, let t = model.tasks.first(where: { $0.id == x.refId }), t.specType == .morning, let end = model.shownEnd(t) { x.end = end }
            return x
        }()
        let master = parseOccurrenceId(b.refId)?.masterId ?? b.refId
        let event = b.kind == .event ? model.events.first { $0.id == master } : nil
        let task = b.kind != .event ? model.tasks.first { $0.id == b.refId } : nil
        let minutes = Int((b.end - b.start) / MINUTE)
        let kindText: String = {
            switch b.kind {
            case .event: return event?.specType.flatMap { SPEC_BY_ID[$0]?.name } ?? "予定"
            case .task: return task?.specType.flatMap { SPEC_BY_ID[$0]?.name } ?? "タスク"
            case .check: return "確認"
            case .session: return b.refId == "morning:" ? "朝の記録" : "作業枠"
            }
        }()
        let bagContext: BelongingsCheckContext? = event.flatMap { e in
            let key = parseOccurrenceId(b.refId).map { String($0.originalStart) } ?? "one"
            return model.eventBelongings(e, key: key).isEmpty ? nil
                : .event(masterID: e.id, key: key, at: b.start, title: b.title)
        }
        let place = event?.placeName ?? task?.location
        return NavigationStack {
            List {
                // 中身（見出し）
                Section {
                    HStack(alignment: .top, spacing: 14) {
                        Image(systemName: b.symbol).font(.title3.weight(.semibold)).foregroundStyle(b.color.inkOnFill)
                            .frame(width: 44, height: 44)
                            .background(b.color.gradient, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        VStack(alignment: .leading, spacing: 3) {
                            Text(b.title).font(.title3.weight(.bold)).lineLimit(2)
                            Text("\(model.time.dayLabel(b.start)) \(model.hm(b.start))〜\(model.hm(b.end))・\(durationText(minutes))")
                                .font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                            Text(kindText).font(.caption.weight(.semibold)).foregroundStyle(.primary)
                                .padding(.horizontal, 8).padding(.vertical, 2)
                                .background(b.color.opacity(0.22), in: Capsule())
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 4)
                    ForEach(b.meta, id: \.self) { m in
                        Label(m.text, systemImage: m.symbol).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                    }
                }
                // さらに詳しく（押すと次の画面へ）
                Section {
                    Button { menuFor = nil; open(b) } label: {
                        quickRow("詳しく見る", symbol: "doc.text.magnifyingglass", tint: .blue, chevron: true)
                    }
                    if let bagContext {
                        NavigationLink { BelongingsView(checkContext: bagContext) } label: {
                            quickRow("持ち物を確認", symbol: "bag.fill", tint: .brown, chevron: false)
                        }
                    }
                    if let place, !place.isEmpty,
                       let url = URL(string: "maps://?daddr=" + (place.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "")) {
                        Link(destination: url) { quickRow("\(place)への経路", symbol: "map.fill", tint: .green, chevron: true) }
                    }
                    if b.kind == .event || b.kind == .task || b.kind == .check {
                        Button {
                            menuFor = nil
                            router.open(.editor(EditorSeed(kind: b.kind == .event ? .event : .task, taskId: b.kind == .event ? nil : b.refId, eventId: b.kind == .event ? master : nil)))
                        } label: { quickRow("編集", symbol: "pencil", tint: .orange, chevron: true) }
                    }
                }
                // すぐできること
                if let task, task.kind == .do, task.status != .done, !task.usesRoutineScreen, !task.followsClock {
                    Section {
                        if task.status == .notStarted || task.status == .paused {
                            Button { menuFor = nil; model.startTask(task, router: router) } label: {
                                quickRow(task.status == .paused ? "再開" : "開始", symbol: "play.fill", tint: .blue, chevron: false)
                            }
                        }
                        Button {
                            menuFor = nil
                            model.perform("完了しました", undo: { if task.status == .notStarted && task.specType != .morning { try model.repo.saveTask(task, isNew: false) } else { try model.repo.taskAction(task.id, .undoFinish) } }) {
                                if task.status == .notStarted { try model.repo.taskAction(task.id, .start) }
                                try model.repo.taskAction(task.id, .finish)
                            }
                        } label: { quickRow("完了にする", symbol: "checkmark.circle.fill", tint: .green, chevron: false) }
                    }
                }
                // 予定の実際の時間：押した時刻をカレンダーに出す
                if b.kind == .event, !b.struck, !b.tomorrow, !beta, let o = events.first(where: { $0.id == b.refId }), model.time.isSameDay(o.start, now) || b.actual {
                    let record = o.event.actual(originalStart: o.originalStart)
                    Section {
                        if record?.end == nil, o.event.runStyle.clock != .quiet, now >= o.start - 30 * MINUTE, now < o.end + 30 * MINUTE {
                            if record?.start == nil {
                                Button { menuFor = nil; model.eventBegan(o) } label: { quickRow("いま始まった", symbol: "play.fill", tint: .green, chevron: false) }
                            }
                            if now > (record?.start ?? o.start) + MINUTE {
                                Button { menuFor = nil; model.eventEnded(o) } label: { quickRow("いま終わった", symbol: "stop.fill", tint: .orange, chevron: false) }
                            }
                        }
                        if record != nil {
                            Button { menuFor = nil; model.eventAsPlanned(o) } label: { quickRow("予定の時刻に戻す", symbol: "arrow.uturn.backward", tint: .gray, chevron: false) }
                        }
                    }
                }
                if b.movable && b.kind != .session {
                    Section {
                        Button { menuFor = nil; router.open(.shift(b.kind == .event ? .event(b.refId) : .task(b.refId))) } label: {
                            quickRow("時間をずらす", symbol: "arrow.left.arrow.right", tint: .teal, chevron: true)
                        }
                    }
                }
                if b.kind == .event || b.kind == .task {
                    Section {
                        if b.kind == .event {
                            Button { menuFor = nil; duplicateEvent(b) } label: { quickRow("すぐ後ろに複製", symbol: "plus.square.on.square", tint: .indigo, chevron: false) }
                        }
                        if b.kind == .event {
                            Button { menuFor = nil; model.convertToTask(occurrenceId: b.refId, router: router) } label: { quickRow("タスクに変える", symbol: "checklist.checked", tint: .cyan, chevron: false) }
                        } else if let task, ConversionRule.refusal(task) == nil, ConversionRule.times(task, time: model.time) != nil {
                            Button { menuFor = nil; model.convertToEvent(taskId: task.id, router: router) } label: { quickRow("予定に変える", symbol: "calendar", tint: .cyan, chevron: false) }
                        }
                        Button(role: .destructive) {
                            menuFor = nil
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { confirmDelete = b }
                        } label: { quickRow("削除", symbol: "trash.fill", tint: .red, chevron: false, destructive: true) }
                    }
                }
            }
            .listSectionSpacing(.compact)
            .navigationTitle(kindText)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("閉じる") { menuFor = nil } } }
        }
        .accessibilityIdentifier("timeline.quickLook")
    }

    private func quickRow(_ title: String, symbol: String, tint: Color, chevron: Bool, destructive: Bool = false) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).font(.footnote.weight(.bold)).foregroundStyle(.white)
                .frame(width: 28, height: 28)
                .background(tint.gradient, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            Text(title).foregroundStyle(destructive ? Color.red : Color.primary)
            Spacer()
            if chevron { Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary) }
        }
        .frame(minHeight: 36)
        .contentShape(Rectangle())
    }

    private func durationText(_ m: Int) -> String {
        m < 60 ? "\(m)分" : m % 60 == 0 ? "\(m / 60)時間" : m % 60 == 30 ? "\(m / 60)時間半" : "\(m / 60)時間\(m % 60)分"
    }

    @ViewBuilder
    private func menuButtons(_ b: Block) -> some View {
        Button("開く") { open(b) }
        switch b.kind {
        case .event:
            let master = parseOccurrenceId(b.refId)?.masterId ?? b.refId
            Button("編集") { router.open(.editor(EditorSeed(kind: .event, eventId: master))) }
            Button("複製") { duplicateEvent(b) }
            Button("削除", role: .destructive) { confirmDelete = b }
        case .task:
            Button("編集") { router.open(.editor(EditorSeed(kind: .task, taskId: b.refId))) }
            Button("削除", role: .destructive) { confirmDelete = b }
        case .check:
            Button("編集") { router.open(.editor(EditorSeed(kind: .task, taskId: b.refId))) }
        case .session:
            EmptyView()
        }
        Button("キャンセル", role: .cancel) {}
    }

    @ViewBuilder
    private func deleteButtons(_ b: Block) -> some View {
        if b.kind == .event, let o = parseOccurrenceId(b.refId) {
            Button("この回のみ削除", role: .destructive) {
                guard let snapshot = model.events.first(where: { $0.id == o.masterId }) else { return }
                model.perform("この回を削除しました", undo: { try model.repo.saveEvent(snapshot, isNew: false) }) { try model.repo.cancelOccurrence(masterId: o.masterId, originalStart: o.originalStart) }
            }
            Button("すべての回を削除", role: .destructive) { deleteEvent(o.masterId) }
        } else if b.kind == .event {
            Button("削除", role: .destructive) { deleteEvent(b.refId) }
        } else if b.kind == .task {
            Button("削除", role: .destructive) {
                guard let snap = model.tasks.first(where: { $0.id == b.refId }) else { return }
                model.perform("削除しました", undo: { try model.repo.restoreDeletedTask(snap) }) { try model.repo.deleteTask(b.refId) }
            }
        }
        Button("キャンセル", role: .cancel) {}
    }

    private func deleteEvent(_ id: String) {
        guard let snap = model.events.first(where: { $0.id == id }) else { return }
        model.perform("削除しました", undo: { try model.repo.saveEvent(snap, isNew: true) }) { try model.repo.deleteEvent(id) }
    }

    /// 予定の複製：同じ内容の単発の予定を、すぐ後ろの時間に作る（繰り返しは引き継がない）
    private func duplicateEvent(_ b: Block) {
        let master = parseOccurrenceId(b.refId)?.masterId ?? b.refId
        guard let src = model.events.first(where: { $0.id == master }) else { return }
        let len = b.end - b.start
        var copy = MTEvent.make(title: src.title, calendarId: src.calendarId, start: b.end, end: b.end + len, now: model.now, id: model.repo.newId())
        copy.notes = src.notes
        // 中止の印・TimeTree の情報・「済み」は引き継がず、授業の情報は引き継ぐ（詳細の複製と同じ）
        copy.extra = src.extraForCopy(total: max(1, Int(len / MINUTE)), newId: model.repo.newId)
        copy.employerId = src.employerId
        copy.classInfo = src.classInfo
        copy.hideAfterEnd = src.hideAfterEnd
        let newId = copy.id
        model.perform("複製しました（\(model.hm(copy.start))〜）", undo: { try model.repo.deleteEvent(newId) }) { try model.repo.saveEvent(copy, isNew: true) }
    }
}

/// 時刻軸の1つの予定・タスク。
/// 本体を長押し→上下で移動、上端・下端を長押し→上下で伸縮、動かさずに離す→メニュー
struct TimelineBlock: View {
    @Environment(\.myTimeBeta) private var beta
    @Environment(\.colorScheme) private var colorScheme
    var block: DayTimeline.Block
    var hourHeight: CGFloat
    /// 札の幅（重なって細くなったときは、名前を「…」だけにせず記号と時刻だけにする）
    var cardWidth: CGFloat
    /// 鍵を閉めている間は、移動・伸び縮みをしない（押して開く・長押しのカードはそのまま）
    var locked = false
    var onBlocked: () -> Void = {}
    /// 仮の位置が他と重なるか（重なっても保存はできる。赤い枠で知らせるだけ）
    var conflicts: (EpochMs, EpochMs) -> Bool
    /// 保存したら true を返す（false なら札はばねで元の位置へ戻る）
    var onMove: (EpochMs) -> Bool
    var onResize: (EpochMs, EpochMs) -> Bool
    var onTap: () -> Void
    var onMenu: () -> Void
    /// 長押しで動かし始めた／終えた（親がスクロールを止める）
    var onDragging: (Bool) -> Void = { _ in }
    /// 札の上から左右になぞっても日を変える（-1：次の日へ、1：前の日へ）
    var onSwipeDay: ((Int) -> Void)? = nil
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// 予定がいま進行中か（取り消し・翌日の計画は除く）
    private var ongoing: Bool {
        block.kind == .event && !block.struck && !block.tomorrow && block.start <= model.now && model.now < block.end
    }

    enum Edge { case top, bottom }
    struct DragInfo: Equatable { var active = false; var edge: Edge?; var dy: CGFloat = 0 }
    @State private var drag = DragInfo()
    @State private var pickedUp = 0
    @State private var snapped = 0
    /// 目盛りをまたいだ回数（離して 0 に戻すときは鳴らさない）
    @State private var snapTick = 0
    /// 持ち上がった見た目（少し大きく・影）。位置とは別にして、離したら置いた場所でふわっと下ろす
    @State private var lifted = false
    /// 長押しが始まった時刻（長押しのあとに離したときは、タップとして詳細を開かない）
    @State private var lastPress = Date.distantPast
    /// この長押しで動かしてよいか（鍵が開いているときに始めた長押しだけ。途中で閉めたら false）
    @State private var armed = false
    /// 閉めている間に動かそうとしたことを、この長押しでもう知らせたか
    @State private var refused = false

    private var stepMinutes: Int { Int((drag.dy / hourHeight * 60 / CGFloat(DayTimeline.snap)).rounded()) * Int(DayTimeline.snap) }

    /// 指の位置から決まる仮の開始・終了（移動は長さを保つ。伸縮は15分の目盛りにそろえ、最短15分）
    private var ghost: (start: EpochMs, end: EpochMs) {
        let d = EpochMs(stepMinutes) * MINUTE
        let snap = DayTimeline.snap * MINUTE
        switch drag.edge {
        case nil: return (block.start + d, block.plannedEnd + d)
        case .bottom:
            let e = ((block.plannedEnd + d) / snap) * snap
            return (block.start, max(block.start + snap, e))
        case .top:
            let s = ((block.start + d + snap / 2) / snap) * snap
            return (min(block.plannedEnd - snap, s), block.plannedEnd)
        }
    }

    var body: some View {
        Group {
            if beta && CGFloat(block.placed.height) / 60 * hourHeight < 22 { shortMarker }
            else { blockCard }
        }
            // 動かしている途中で鍵を閉めたら、保存せずに元の位置へ戻す
            .onChange(of: locked) { _, on in
                guard on else { return }
                if armed { refused = true }
                armed = false; snapped = 0; lifted = false
                if drag.active { drag = DragInfo() }
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(accessibilityText)
            .accessibilityAddTraits(.isButton)
            // 読み上げのダブルタップで開く
            .accessibilityAction { onTap() }
            .accessibilityAction(named: "操作メニュー") { onMenu() }
            .accessibilityAction(named: "15分遅らせる") { if block.movable && !locked { _ = onMove(block.start + 15 * MINUTE) } }
            .accessibilityAction(named: "15分早める") { if block.movable && !locked { _ = onMove(block.start - 15 * MINUTE) } }
            .accessibilityAction(named: "終了を15分延ばす") { if block.movable && !locked { _ = onResize(block.start, block.plannedEnd + 15 * MINUTE) } }
            .accessibilityAction(named: "終了を15分縮める") {
                guard block.movable, !locked, block.plannedEnd - block.start > 15 * MINUTE else { return }
                _ = onResize(block.start, block.plannedEnd - 15 * MINUTE)
            }
    }

    /// A short task keeps its true duration mark; the separate invisible hit target remains 44 pt.
    private var shortMarker: some View {
        let height = max(2, CGFloat(block.placed.height) / 60 * hourHeight - 2)
        let muted = block.struck || block.tomorrow || (block.person != nil && Prefs.dimOthers)
        let color = muted ? Color.secondary : block.color
        let offset = drag.active && block.movable ? CGFloat(ghost.start - block.start) / CGFloat(HOUR) * hourHeight : 0
        return RoundedRectangle(cornerRadius: 2)
            .fill(block.plannedOutline || muted ? color.opacity(0.15) : color)
            .overlay { if block.plannedOutline || muted { RoundedRectangle(cornerRadius: 2).strokeBorder(color, lineWidth: 1) } }
            .frame(height: height)
            .overlay(alignment: .topLeading) {
                if beta && block.symbol == "sunrise.fill" {
                    Label("朝", systemImage: "sun.horizon.fill")
                        .labelStyle(.titleAndIcon)
                        .font(.caption2.weight(.semibold))
                        .lineLimit(1)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .foregroundStyle(.primary)
                        .background(.regularMaterial, in: Capsule())
                        .overlay { Capsule().strokeBorder(block.color.opacity(0.5), lineWidth: 0.7) }
                        .offset(y: -4)
                        .allowsHitTesting(false)
                } else if !beta || height >= 13 {
                    Text("\(block.actual ? "実績 " : "")\(block.title)")
                        .font(beta ? .system(size: 9, weight: .semibold) : .caption2.weight(.medium))
                        .lineLimit(1)
                        .padding(.horizontal, 4)
                        .frame(height: beta ? height : nil, alignment: .center)
                        .offset(y: beta ? 0 : height + 1)
                        .strikethrough(block.struck)
                        .foregroundStyle(beta && block.actual && !muted ? color.betaTimelineInk(in: colorScheme) : muted ? .secondary : .primary)
                        .allowsHitTesting(false)
                }
            }
            .overlay(alignment: .top) {
                pressRecognizer(edge: nil).frame(height: 44).accessibilityHidden(true)
            }
            .offset(y: offset)
            .betaAnimation(.snappy(duration: 0.22), value: drag.active)
            .onChange(of: drag.active) { _, active in onDragging(active) }
            .zIndex(drag.active ? 10 : 0)
    }

    private var blockCard: some View {
        let shape = RoundedRectangle(cornerRadius: block.kind == .check ? 10 : 7, style: .continuous)
        let g = ghost
        let changed = drag.active && (g.start != block.start || g.end != block.plannedEnd)
        let clash = changed && conflicts(g.start, g.end)
        let px: (EpochMs) -> CGFloat = { CGFloat($0) / CGFloat(MINUTE) / 60 * hourHeight }
        let topShift = drag.active ? px(g.start - block.start) : 0
        let bottomShift = drag.active ? px(g.end - block.plannedEnd) : 0
        let h = CGFloat(block.placed.height) / 60 * hourHeight
        // 予定＝色で塗った札、タスク＝白い札に色の帯、確認＝丸い札、翌日計画＝灰色
        // 取り消した予定は計画と同じく灰色（塗らずに枠だけ）
        // ほかの人の予定は塗らずに、うすい枠だけ（自分の予定より目立たせない）
        let filled = (block.kind == .event || block.actual) && !block.tomorrow && !block.struck && !(block.person != nil && Prefs.dimOthers)
        let filledInk: Color = beta ? block.color.betaTimelineInk(in: colorScheme) : block.color.inkOnFill
        // 終わった予定は面が淡いので、白い文字ではなくふつうの文字色に
        let fadedFill = filled && block.faded
        let gray = block.tomorrow || block.struck
        let fg: Color = gray ? .secondary : fadedFill ? .primary : filled ? filledInk : .primary
        let sub: Color = gray ? Color.secondary.opacity(0.8) : fadedFill ? Color.primary.opacity(0.7) : filled ? filledInk.opacity(0.85) : .secondary
        let symbolTint: Color = block.tomorrow ? .secondary : fadedFill ? Color.primary.opacity(0.7) : filled ? filledInk
            : block.running ? .green : block.late ? .red : block.color
        // 取り消した予定・横に並んで細い札は、名前と時刻だけ（場所などは出さない）
        let metaRows = block.struck || block.placed.columns > 1 ? 0 : max(0, Int((h - 36) / 15))
        // 短い札（30分未満などで高さが足りない）は、名前と時刻を1行にまとめて、文字を小さく詰める
        let compact = h < 32 && !drag.active
        // 横に並んで細い札（約50pt未満）：名前は入らないので、記号と開始の時刻だけを縦に
        let narrow = cardWidth > 0 && cardWidth < 50 && !drag.active
        // 3つ以上並んだ札（約90pt未満）：記号をやめて名前に幅をゆずり、時刻は始まりだけにする
        let slim = !narrow && cardWidth > 0 && cardWidth < 90 && block.placed.columns > 1 && !drag.active
        // 右上の人のしるしの分だけ、題名の行の右を空ける
        let badgeRoom: CGFloat = block.person != nil && h >= 22 && !narrow ? (h >= 40 ? 16 : 12) : 0
        let content = HStack(alignment: compact ? .center : .top, spacing: 0) {
            if !filled && block.kind != .check {
                Rectangle().fill(block.tomorrow || block.struck ? Color.gray.opacity(0.5) : block.late ? Color.red : block.color).frame(width: 4)
            }
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    if !(slim && block.kind == .event) {
                        Image(systemName: statusSymbol).imageScale(.small)
                            .foregroundStyle(symbolTint)
                    }
                    if !narrow {
                        Text(block.title).lineLimit(slim ? max(1, Int((h - 18) / 16)) : h > 60 ? 2 : 1)
                            .strikethrough((block.faded && block.kind != .event && !block.actual) || block.struck)
                            .layoutPriority(1)
                    }
                    if compact && !narrow {
                        Text(model.hm(block.start)).font(.caption2).monospacedDigit().foregroundStyle(sub).lineLimit(1)
                    }
                    // 小テストの回：補足が入らない短い札でも分かるよう、題名の横に橙の印
                    if block.meta.contains(where: { $0.symbol == "pencil.and.list.clipboard" }) && (compact || metaRows == 0) {
                        Text("小テスト").font(.system(size: 9, weight: .heavy)).foregroundStyle(.white)
                            .padding(.horizontal, 4).padding(.vertical, 1)
                            .background(Capsule().fill(Color.orange))
                            .fixedSize()
                    }
                    if block.pending { PendingBadge(compact: h < 40) }
                }
                .font(compact ? .caption2.weight(.semibold) : .caption.weight(.semibold))
                .padding(.trailing, badgeRoom)
                if (narrow || slim) && !compact {
                    Text(model.hm(block.start)).font(.system(size: narrow ? 9 : 11, weight: .medium)).monospacedDigit()
                        .foregroundStyle(block.late ? Color.red : sub).lineLimit(1).minimumScaleFactor(0.7)
                } else if !compact {
                    Text((block.actual && beta ? "実績 " : block.plannedOutline ? "予定 " : "") + "\(model.hm(drag.active ? g.start : block.start))〜\(model.hm(drag.active ? g.end : block.end))" + (block.late ? "・未開始" : "") + runningLeft)
                        .font(.caption2).monospacedDigit().lineLimit(beta && h < 50 ? 1 : nil).minimumScaleFactor(beta ? 0.82 : 1).foregroundStyle(block.late ? Color.red : sub)
                }
                // 場所・持ち物・メモ（入る分だけ）
                ForEach(Array(block.meta.prefix(metaRows).enumerated()), id: \.offset) { _, m in
                    if m.symbol == "pencil.and.list.clipboard" {
                        // 小テストは目立つ橙の札で
                        Label(m.text, systemImage: m.symbol)
                            .labelStyle(CompactLabel())
                            .font(.caption2.weight(.bold)).foregroundStyle(.white).lineLimit(1)
                            .padding(.horizontal, 5).padding(.vertical, 1)
                            .background(Capsule().fill(Color.orange))
                    } else {
                        Label(m.text, systemImage: m.symbol)
                            .labelStyle(CompactLabel())
                            .font(.caption2).foregroundStyle(sub).lineLimit(1)
                    }
                }
                if clash {
                    Label("重なり", systemImage: "exclamationmark.triangle.fill").font(.caption2.weight(.bold)).foregroundStyle(filled && !fadedFill ? filledInk : Color.red)
                }
            }
            .padding(.horizontal, narrow ? 3 : 6).padding(.vertical, compact ? 0 : 3)
            Spacer(minLength: 0)
        }
        // 札は時間の長さいっぱいに広げる（中身の高さに縮まないように）
        let decorated = content.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .foregroundStyle(fg)
        .background {
            if block.plannedOutline {
                shape.fill(block.color.opacity(0.06))
            } else if block.tomorrow || block.struck {
                shape.fill(Color(.tertiarySystemFill))
            } else if filled {
                shape.fill(block.color.gradient.opacity(block.faded ? 0.45 : 0.92))
            } else {
                shape.fill(Color(.secondarySystemGroupedBackground))
                    .shadow(color: .black.opacity(drag.active ? 0.2 : 0.08), radius: drag.active ? 8 : 2, y: 1)
            }
        }
        .overlay {
            if clash { shape.strokeBorder(Color.red, lineWidth: 2) }
            else if block.plannedOutline { shape.strokeBorder(block.color.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [4, 3])) }
            else if block.running { shape.strokeBorder(Color.green, lineWidth: 2) }
            // 進行中の予定：文字と同じ色（白・明るい札は黒）のふちで「いま」をはっきり
            else if ongoing && filled { shape.strokeBorder(filledInk.opacity(0.85), lineWidth: 1.5) }
            else if block.tomorrow { shape.strokeBorder(Color.gray.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [4, 3])) }
            else if !filled { shape.strokeBorder(Color(.separator).opacity(0.6), style: StrokeStyle(lineWidth: 0.5, dash: block.kind == .session ? [3, 2] : [])) }
        }
        .opacity(block.faded && !filled ? 0.55 : block.person != nil && Prefs.dimOthers ? 0.6 : 1)
        .clipShape(shape)
        // 進行中の予定：右下に「いま」の札
        .overlay(alignment: .bottomTrailing) {
            if ongoing && filled && h >= 40 {
                Text("いま").font(.system(size: 10, weight: .heavy)).foregroundStyle(block.color.onWhite)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Capsule().fill(.white))
                    .padding(5)
                    .allowsHitTesting(false)
            }
        }
        // ほかの人の予定：右上に人のしるし（自分の予定には付けない）
        .overlay(alignment: .topTrailing) {
            if let p = block.person, h >= 22 {
                PersonAvatar(calendar: p, size: h >= 40 ? 18 : 14)
                    .saturation(block.struck || block.tomorrow ? 0 : 1)
                    .padding(3)
                    .allowsHitTesting(false)
            }
        }
        // 伸縮中は、つかんだ端だけを伸ばして見せる（移動中は全体をずらす）
        return decorated.padding(.top, drag.edge == .top ? -topShift : 0)
        .padding(.bottom, drag.edge == .bottom ? -bottomShift : 0)
        // 本体：タップで開く、長押し→上下で移動、動かさずに離すとメニュー
        .overlay { pressRecognizer(edge: nil) }
        // 短い札には端のつまみを付けない（つまみが札を覆って押せなくなる）
        // 日をまたいで切れている端は、本当の開始・終了ではないのでつかませない
        .overlay(alignment: .top) { if block.movable && !compact && !block.placed.clippedStart { handle(.top) } }
        .overlay(alignment: .bottom) { if block.movable && !compact && !block.placed.clippedEnd { handle(.bottom) } }
        .scaleEffect(lifted && !reduceMotion ? 1.03 : 1)
        .shadow(color: .black.opacity(lifted || drag.active ? 0.18 : 0), radius: 8, y: 4)
        .animation(reduceMotion ? nil : Motion.pop, value: lifted)
        .offset(y: drag.active && drag.edge == nil ? topShift : 0)
        .zIndex(drag.active ? 10 : 0)
        .animation(reduceMotion ? nil : Motion.pop, value: drag.active)
        .contentShape(shape)
        .onChange(of: drag.active) { _, a in onDragging(a) }
        .sensoryFeedback(.impact(weight: .medium), trigger: pickedUp)
        .sensoryFeedback(.selection, trigger: snapTick)
    }

    /// 実行中のタスクは、終わりまでの残りを添える
    private var runningLeft: String {
        guard block.running, block.counted, !drag.active, block.end > model.now else { return "" }
        return "・あと\(lateText(Int((block.end - model.now) / MINUTE) + 1))"
    }

    /// 状態が一目で分かる印（実行中・遅れ・完了・確認）
    private var statusSymbol: String {
        if block.tomorrow { return "list.clipboard" }
        switch block.kind {
        case .event: return block.symbol
        case .check: return block.faded ? "checkmark.circle.fill" : "circle"
        case .session: return block.symbol
        case .task:
            if block.faded { return "checkmark.circle.fill" }
            if block.running { return "play.circle.fill" }
            if block.late { return "exclamationmark.circle.fill" }
            return block.symbol
        }
    }

    private var accessibilityText: String {
        let kind: String
        switch block.kind {
        case .event: kind = "予定"
        case .task: kind = "タスク"
        case .check: kind = "確認"
        case .session: kind = "作業枠"
        }
        var text = block.struck ? "取り消した" : ""
        if let person = block.person { text += "\(person.name)の" }
        if block.tomorrow { text += "計画の" }
        if block.actual { text += "実績の" }
        if block.plannedOutline { text += "予定時刻の" }
        text += "\(kind) \(block.title)、\(model.hm(block.start))〜\(model.hm(block.end))"
        if block.late { text += "、遅れ" }
        if block.pending { text += "、調整中" }
        for entry in block.meta { text += "、\(entry.text)" }
        return text
    }

    /// 上端・下端のつかむ所（見た目は細い線、触れる範囲は高さ12）
    private func handle(_ edge: Edge) -> some View {
        let h: CGFloat = min(12, max(6, CGFloat(block.placed.height) / 60 * hourHeight / 4))
        return Color.clear
            .frame(height: h)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
            .overlay(alignment: edge == .top ? .top : .bottom) {
                if drag.active && drag.edge == edge {
                    Capsule().fill(block.color).frame(width: 28, height: 4).padding(edge == .top ? .top : .bottom, 1)
                }
            }
            .overlay { pressRecognizer(edge: edge) }
            .accessibilityHidden(true)
    }

    /// 長押し（0.4秒、端は0.3秒）→ 上下のドラッグ。動かさずに離せばメニュー
    private func pressRecognizer(edge: Edge?) -> some View {
        PressDragRecognizer(
            minimumDuration: edge == nil ? 0.4 : 0.3,
            // 上下の端（伸縮のつかみ）を軽くたたいたときも、札と同じく詳細を開く
            onTap: { if Date().timeIntervalSince(lastPress) > 0.6 { onTap() } },
            onBegan: { _ in
                lastPress = Date()
                armed = !locked; refused = false
                guard armed else { return }
                pickedUp += 1
                drag = DragInfo(active: block.movable || edge == nil, edge: block.movable ? edge : nil, dy: 0)
                lifted = edge == nil
            },
            onChanged: { _, t in
                lastPress = Date()
                guard armed, !locked else {
                    if locked, block.movable, !refused, hypot(t.width, t.height) > 10 { refused = true; onBlocked() }
                    return
                }
                guard block.movable else { return }
                // 15分の目盛りをまたいだときだけ書く（間の動きでは見た目が変わらないのに、毎回札を組み立て直さない）
                let m = Int((t.height / hourHeight * 60 / CGFloat(DayTimeline.snap)).rounded())
                if m != snapped { snapped = m; snapTick += 1; drag.dy = t.height }
            },
            onEnded: { _, t in
                lastPress = Date()
                snapped = 0
                // 閉めている間は、動かさずに離したときのカードだけ
                guard armed, !locked else {
                    if !refused, hypot(t.width, t.height) < 6 { onMenu() }
                    return
                }
                armed = false
                let dy = t.height
                let m = Int((dy / hourHeight * 60 / CGFloat(DayTimeline.snap)).rounded()) * Int(DayTimeline.snap)
                // 動かさずに離した：メニュー
                if abs(dy) < 6 || m == 0 || !block.movable {
                    drag = DragInfo(); lifted = false
                    if abs(dy) < 6 { onMenu() }
                    return
                }
                let delta = EpochMs(m) * MINUTE
                let snap = DayTimeline.snap * MINUTE
                // 保存できたら、札の新しい位置とずらしの解除を同じ描画でまとめる（移動先からさらに飛んで見えないように）
                var still = Transaction(); still.disablesAnimations = true
                let saved = withTransaction(still) { () -> Bool in
                    let ok: Bool
                    switch edge {
                    case nil: ok = onMove(block.start + delta)
                    case .bottom: ok = onResize(block.start, max(block.start + snap, ((block.plannedEnd + delta) / snap) * snap))
                    case .top: ok = onResize(min(block.plannedEnd - snap, ((block.start + delta + snap / 2) / snap) * snap), block.plannedEnd)
                    }
                    if ok { drag = DragInfo() }
                    return ok
                }
                if saved {
                    // 置いた場所で、持ち上がりだけをふわっと下ろす
                    DispatchQueue.main.async { lifted = false }
                } else {
                    // 繰り返しの確認待ちなど：ばねで元の位置へ
                    drag = DragInfo(); lifted = false
                }
            },
            onCancelled: { armed = false; drag = DragInfo(); lifted = false; snapped = 0 },
            // つかんで動かしている間は、日をめくらない
            onSwipe: onSwipeDay.map { f in { n in if !drag.active { f(n) } } },
            // 札そのものが指に付いて動くので、移動量は画面の座標で測る
            windowTranslation: true
        )
    }
}


/// 押すとそのまま詳細へ広がる札（計画の灰色の札と、親を開く作業枠は除く）
private struct BlockZoom: ViewModifier {
    var block: DayTimeline.Block
    func body(content: Content) -> some View {
        switch block.kind {
        case .event where !block.tomorrow: content.zoomSource(.event(block.refId), radius: 7)
        case .task where !block.tomorrow, .check where !block.tomorrow: content.zoomSource(.task(block.refId), radius: 7)
        default: content
        }
    }
}

/// 出発の時刻のしるし（時刻と ◆ だけ。押すとその予定を開く）
struct DepartureMark: View {
    var leave: EpochMs
    var minutes: Int
    var tint: Color
    var onTap: () -> Void
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 1.5) {
            // 時刻の列に収める（右の札の名前に重ならないように、印は小さく先に置く）
            Text("◆").font(.system(size: 6, weight: .bold))
            Text(model.hm(leave)).font(.system(size: 10.5, weight: .bold)).monospacedDigit()
        }
        .foregroundStyle(tint.inkOnFill)
        .padding(.horizontal, 3.5).padding(.vertical, 1.5)
        .background(Capsule().fill(tint))
        .fixedSize()
        .frame(height: 18)
        .contentShape(Rectangle())
        .overlay { PressDragRecognizer(onTap: onTap) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("出発 \(model.hm(leave))、移動\(minutes)分")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { onTap() }
    }
}

// MARK: 日の表示の小さな部品

/// 空き時間の札（うすい点線の枠に「空き 2時間」。押すとその時間で予定を作る）
struct FreeGapChip: View {
    var minutes: Int
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: "plus").font(.caption2.weight(.bold))
                Text("空き " + (minutes >= 60 ? (minutes % 60 == 0 ? "\(minutes / 60)時間" : "\(minutes / 60)時間\(minutes % 60)分") : "\(minutes)分"))
                    .font(.caption2.weight(.medium)).monospacedDigit()
            }
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity).frame(height: 22)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.secondary.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [3, 3])))
            // 見た目は細いまま、押せる高さは40ptに
            .padding(.vertical, 9)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .accessibilityLabel("空き時間 \(minutes)分。押すと予定を追加")
    }
}

/// 現在線の左端で、ゆっくり脈打つ赤い点（時間が進んでいることが分かる）
struct NowPulse: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var on = false
    var body: some View {
        ZStack {
            Circle().fill(Color.red.opacity(0.35)).frame(width: 14, height: 14)
                .scaleEffect(on ? 1.25 : 0.6).opacity(on ? 0 : 0.9)
            Circle().fill(Color.red).frame(width: 8, height: 8)
        }
        .frame(width: 8, height: 8)
        .onAppear {
            guard !reduceMotion, !Motion.calm else { return }
            withAnimation(.easeOut(duration: 1.6).repeatForever(autoreverses: false)) { on = true }
        }
        .accessibilityHidden(true)
    }
}

/// ほかの人の予定を「小さく」したときの細い帯（人の色。上に小さな人のしるし）
struct OtherSlimBar: View {
    @Environment(AppModel.self) private var model
    var occurrence: EventOccurrence
    var height: CGFloat
    var action: () -> Void
    var body: some View {
        let cal = model.calendar(occurrence.event.calendarId)
        let color = cal.map { Color(hex: $0.color) } ?? .secondary
        Button(action: action) {
            Capsule().fill(color.opacity(occurrence.isStruck ? 0.25 : 0.7))
                .frame(width: 6, height: height)
                .overlay(alignment: .top) {
                    if height >= 30, let cal {
                        PersonAvatar(calendar: cal, size: 12).offset(y: -2)
                    }
                }
                .frame(width: 9, height: height, alignment: .top)
                // 細くても押しやすく（見た目は細いまま、触れる幅は広く）
                .contentShape(Rectangle().inset(by: -8))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(cal?.name ?? "ほかの人")の予定：\(occurrence.title)、\(model.hm(occurrence.start))から\(model.hm(occurrence.end))")
    }
}

/// 細い帯を押したときの小さな吹き出し（だれ・何・いつ・どこ。「開く」で詳細）
struct OtherPeek: View {
    @Environment(AppModel.self) private var model
    var occurrence: EventOccurrence
    var open: () -> Void
    var body: some View {
        let cal = model.calendar(occurrence.event.calendarId)
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                if let cal { PersonAvatar(calendar: cal, size: 18) }
                Text(cal?.name ?? "ほかの人").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            }
            Text(occurrence.title).font(.headline).lineLimit(2)
            Label("\(model.hm(occurrence.start))〜\(model.hm(occurrence.end))", systemImage: "clock")
                .font(.subheadline).monospacedDigit().foregroundStyle(.secondary)
            if let p = occurrence.event.placeName, !p.isEmpty {
                Label(p, systemImage: "mappin").font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            }
            Button("開く", action: open).font(.subheadline.weight(.semibold)).padding(.top, 2)
        }
        .padding(14)
        .frame(width: 230, alignment: .leading)
    }
}


/// ベータのときだけ、ふわっと出る
struct BetaAppear: ViewModifier {
    var enabled: Bool
    var delay: Double
    func body(content: Content) -> some View {
        if enabled { content.appearIn(delay: delay, rise: 6) } else { content }
    }
}

/// カレンダーの Smart HDR の畳み・開き。
/// 指で下へ40pt送ると畳む。開くのは、相当上まで戻したとき（続けて上へ320pt）か、いちばん上に着いたときだけ
struct HeaderFoldTracker: ViewModifier {
    var enabled: Bool
    @Environment(Router.self) private var router
    /// スクロールの位置は毎フレーム変わるので、画面の書き直しを起こさない入れ物に覚える
    /// （@State だと1フレームごとに書き直しが走り、スクロールがカクつく原因になっていた）
    private final class Track { var anchor: CGFloat = 0; var last: CGFloat = 0; var byFinger = false }
    @State private var track = Track()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private func fold(_ on: Bool) { withAnimation(reduceMotion ? nil : SmartHDR.foldMotion) { router.calendarHeaderFolded = on } }

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *), enabled {
            content
                .onScrollGeometryChange(for: CGFloat.self) { g in g.contentOffset.y + g.contentInsets.top } action: { _, y in
                    let t = track
                    guard t.byFinger else { t.last = y; t.anchor = y; return }
                    let dy = y - t.last
                    t.last = y
                    if y <= 4 {
                        if router.calendarHeaderFolded { fold(false) }
                        t.anchor = y; return
                    }
                    if dy > 0 {
                        if router.calendarHeaderFolded { t.anchor = y } else if y - t.anchor >= 40 { fold(true); t.anchor = y }
                    } else if dy < 0 {
                        if !router.calendarHeaderFolded { t.anchor = y } else if t.anchor - y >= 320 { fold(false); t.anchor = y }
                    }
                }
                .onScrollPhaseChange { _, p in track.byFinger = p == .interacting || p == .decelerating }
        } else {
            content
        }
    }
}
