import SwiftUI
import MyTimeCore

/// 週の時刻軸。日の表示と同じ時刻軸を、日ごとの列にして並べる。
/// 左右になぞると指に付いて動き、離すと勢いのまま日の境目にそろう（動いている途中でもつかみ直せる）。ピンチで3日表示⇄7日表示。
/// 予定・タスクをタップで開く、空いている所を長押しでその時刻に新しい予定。
struct WeekTimeline: View {
    @Binding var selected: Date
    var now: EpochMs
    /// 鍵を閉めている間は、長押しで作らない
    var locked = false
    var onBlocked: () -> Void = {}
    var onOpenDay: (EpochMs) -> Void

    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.myTimeBeta) private var beta
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage("calendar.weekVisible") private var visible = 3
    /// 一番左に見えている日（はじめは今日。週の区切りに関係なく、日をまたいで続けて流れる）
    @State private var leftDay: EpochMs?
    /// 前後にあらかじめ並べておく日数（指を離すまでに見える分）
    private let pad = 7
    /// 横のずれ。body では読まない（なぞる間、全部の列を計算し直さないように。読むのは WeekSlideOffset だけ）
    @State private var slide = WeekSlide()
    /// 日ごとの予定・タスクと並び（データが変わらない間は使い回す）
    @State private var cache = DayCache()
    @State private var hourHeight: CGFloat = 52
    /// 縦の位置（描き直しを起こさない入れ物）
    @State private var spot = Spot()
    private final class Spot { var top: CGFloat = 0; var height: CGFloat = 0 }
    @State private var tick = 0
    static let gutter: CGFloat = 44
    /// 縦に広げたときの1時間の高さ
    static let tall: CGFloat = 92

    /// 並べる最初の日（一番左の日の pad 日前）
    private var base: EpochMs {
        let l = leftDay ?? model.time.startOfDay(now)
        return model.time.addDays(l, -pad)
    }
    private var columns: Int { visible + pad * 2 }
    /// 並べる日。番号ではなく日付で見分ける（横へめくったとき、重なる日の列は作り直さずにそのまま使う）
    private var dayList: [EpochMs] { let b = base; return (0..<columns).map { model.time.addDays(b, $0) } }

    var body: some View {
        GeometryReader { geo in
            let w = max(1, geo.size.width - Self.gutter)
            let colW = w / CGFloat(visible)
            let x = -CGFloat(pad) * colW
            VStack(spacing: 0) {
                header(colW: colW, width: w, x: x)
                ScrollViewReader { proxy in
                    ScrollView(.vertical, showsIndicators: false) {
                        HStack(alignment: .top, spacing: 0) {
                            gutterColumn
                            ZStack(alignment: .topLeading) {
                                HStack(spacing: 0) {
                                    ForEach(dayList, id: \.self) { d in
                                        dayColumn(d, width: colW)
                                    }
                                }
                                .modifier(WeekSlideOffset(base: x, slide: slide))
                            }
                            .frame(width: w, height: hourHeight * 24, alignment: .topLeading)
                            .clipped()
                        }
                        .background(alignment: .topLeading) { gridLines }
                        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named("weekScroll")).minY } action: { spot.top = $0 }
                    }
                    .coordinateSpace(name: "weekScroll")
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { spot.height = $0 }
                    // 縦の倍率が変わっても、まん中に見ていた時刻のまま
                    .onChange(of: hourHeight) { old, _ in
                        let h = Int(((spot.height / 2 - spot.top) / old).rounded(.down))
                        withAnimation(reduceMotion ? nil : .spring(response: 0.4, dampingFraction: 0.85)) { proxy.scrollTo("w\(max(0, min(23, h)))", anchor: .center) }
                    }
                    // 浮かぶタブバー・ボタンの下に 23時台が隠れないように
                    .contentMargins(.bottom, 140, for: .scrollContent)
                    .guardsTaps()
                    .dockTabBarOnScroll()
                    .refreshable { await model.refreshAll() }
                    .onAppear {
                        // はじめは今日を一番左に（別の日を選んでいたら、その日を一番左に）
                        // 「表示と動き」で「日曜から」にしたときは、その週の日曜を一番左に
                        if leftDay == nil {
                            let d = model.time.startOfDay(model.time.ms(selected))
                            leftDay = Prefs.bool(Prefs.weekFromToday, true) ? d : model.time.addDays(d, -model.time.weekday(d))
                        }
                        // 「いま」を画面の上から3割ほどに
                        let h = model.time.minutesOfDay(now) / 60
                        proxy.scrollTo("w\(max(0, min(23, h)))", anchor: UnitPoint(x: 0.5, y: 0.3))
                    }
                }
            }
            .contentShape(Rectangle())
            .simultaneousGesture(
                MagnifyGesture().onEnded { v in
                    // 7日 → 3日 → 3日（縦に広げて30分ごとの時刻）の3段。ピンチで1段ずつ
                    let open = v.magnification > 1
                    withAnimation(reduceMotion ? nil : .spring(response: 0.4, dampingFraction: 0.85)) {
                        if visible == 7 { if open { visible = 3 } }
                        else if open { hourHeight = Self.tall }
                        else if hourHeight == Self.tall { hourHeight = 52 }
                        else { visible = 7 }
                    }
                }
            )
            // 「今日」や日付の選び直しで、見えていない日になったら、その日を一番左へ（その向きにすべって入る）
            .onChange(of: selected) { _, d in
                let sd = model.time.startOfDay(model.time.ms(d))
                let l = leftDay ?? sd
                guard sd < l || sd >= model.time.addDays(l, visible) else { return }
                let days = Int((Double(sd - l) / Double(DAY)).rounded())
                shift(to: sd, slideX: CGFloat(max(-pad, min(pad, days))) * colW)
                slide.glide(velocity: 0, animated: !reduceMotion)
            }
        }
        .sensoryFeedback(.selection, trigger: tick)
    }

    /// 横になぞっている間：列を指に付ける
    private func pan(_ dx: CGFloat, colW: CGFloat) { slide.pan(dx, limit: CGFloat(pad) * colW) }

    /// 指を離したら、勢いに合わせて列の境目にそろえる（最大7日）。
    /// 並びは離した時点で進めておき、見た目のずれだけを 0 へ戻す（続けてなぞっても元の位置へ飛ばない）
    private func settle(predicted: CGFloat, colW: CGFloat) {
        slide.endPan()
        let n = max(-pad, min(pad, Int((-(slide.x + predicted * 0.6) / colW).rounded())))
        if n != 0 {
            let day = model.time.addDays(leftDay ?? model.time.startOfDay(now), n)
            shift(to: day, slideX: slide.x + CGFloat(n) * colW)
            selected = model.time.date(day)
            tick += 1
        }
        // predicted は 0.15 秒先までの移動量（PressDragRecognizer）
        slide.glide(velocity: predicted / 0.15, animated: !reduceMotion)
    }

    /// 一番左の日を変え、同時に見た目の位置をずらしておく（この時点では画面は動かない）
    private func shift(to day: EpochMs, slideX: CGFloat) {
        var t = Transaction(); t.disablesAnimations = true
        withTransaction(t) {
            leftDay = day
            slide.place(slideX)
        }
    }

    /// 今日を一番左へ（「今日」ボタン）
    func goToday() { leftDay = model.time.startOfDay(now) }

    // MARK: 見出し（日付・終日の予定）

    private func header(colW: CGFloat, width: CGFloat, x: CGFloat) -> some View {
        HStack(spacing: 0) {
            Button { withAnimation(beta && reduceMotion ? nil : beta ? .smooth(duration: 0.3) : .snappy) { visible = visible == 3 ? 7 : 3; hourHeight = 52 } } label: {
                Text(visible == 3 ? "3日" : "7日").font(.caption2.weight(.bold)).foregroundStyle(Color.accentColor)
                    .frame(width: Self.gutter - 6, height: 26)
                    .glass(Capsule(), interactive: true)
            }
            .buttonStyle(.plain)
            .frame(width: Self.gutter)
            .accessibilityLabel(visible == 3 ? "7日表示にする" : "3日表示にする")
            HStack(spacing: 0) {
                ForEach(dayList, id: \.self) { d in
                    let i = model.time.weekday(d)
                    let today = model.time.isSameDay(d, now)
                    let allDay = dayData(d).allDay
                    DayPressButton { onOpenDay(d) } onHold: { router.open(.dashboard(d)) } label: {
                        VStack(spacing: 2) {
                            HStack(spacing: 3) {
                                Text(DomainTime.weekdayJa[i]).font(.caption2.weight(.semibold))
                                    .foregroundStyle(i == 0 ? .red : i == 6 ? .blue : .secondary)
                                Text("\(model.time.calendar.component(.day, from: model.time.date(d)))")
                                    .font(.subheadline.weight(today ? .bold : .semibold)).monospacedDigit()
                                    .foregroundStyle(today ? Color.white : Color.primary)
                                    .padding(.horizontal, today ? 6 : 0).padding(.vertical, 1)
                                    .background { if today { Capsule().fill(Color.red.gradient) } }
                            }
                            ForEach(allDay.prefix(visible == 3 ? 2 : 1), id: \.id) { o in
                                let quiet = o.isStruck || model.dimOther(o.event.calendarId)
                                Text(o.title).font(.system(size: 10, weight: .semibold)).lineLimit(1).strikethrough(o.isStruck)
                                    .foregroundStyle(quiet ? Color.secondary : Color.primary)
                                    .padding(.horizontal, 4).padding(.vertical, 1)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(RoundedRectangle(cornerRadius: 4).fill(model.occurrenceColor(o).opacity(quiet ? 0.12 : tintOpacity)))
                            }
                        }
                        .padding(.horizontal, 2).padding(.vertical, 4)
                        .frame(width: colW, alignment: .top)
                        .frame(minHeight: beta ? 44 : nil, alignment: .top)
                        .contentShape(Rectangle())
                    }
                    .accessibilityLabel("\(model.time.dayLabel(d))を日の表示で開く")
                }
            }
            .modifier(WeekSlideOffset(base: x, slide: slide))
            .frame(width: width, alignment: .leading)
            .clipped()
        }
        .padding(.vertical, 2)
        .background(.bar)
        .overlay(alignment: .bottom) { Divider() }
    }

    // MARK: 目盛り

    private var gutterColumn: some View {
        VStack(spacing: 0) {
            ForEach(0..<24, id: \.self) { h in
                Text("\(h):00").font(.caption2).foregroundStyle(.secondary).monospacedDigit()
                    .frame(width: Self.gutter - 6, height: hourHeight, alignment: .topTrailing)
                    .offset(y: -6)
                    .opacity(h == 0 ? 0 : 1)
                    .overlay(alignment: .topTrailing) {
                        if hourHeight == Self.tall {
                            Text("\(h):30").font(.system(size: 10)).foregroundStyle(.tertiary).monospacedDigit()
                                .offset(y: hourHeight / 2 - 6).transition(.opacity)
                        }
                    }
                    .id("w\(h)")
            }
        }
        .frame(width: Self.gutter)
    }

    private var gridLines: some View {
        VStack(spacing: 0) {
            ForEach(0..<24, id: \.self) { _ in
                Rectangle().fill(Color(.separator).opacity(0.5)).frame(height: 0.5)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .frame(height: hourHeight)
                    .overlay { if hourHeight == Self.tall { Rectangle().fill(Color(.separator).opacity(0.25)).frame(height: 0.5) } }
            }
        }
        .padding(.leading, Self.gutter)
        .allowsHitTesting(false)
    }

    // MARK: 1日の列

    private struct Item: Identifiable {
        var id: String
        var title: String
        var start: EpochMs
        var end: EpochMs
        var color: Color
        var isEvent: Bool
        var done: Bool
        var pending: Bool
        var open: SheetRoute
        var symbol: String = "calendar"
        /// 教室・場所など（余裕があれば表示）
        var sub: String? = nil
        /// 予定の前の移動時間（分）。出発の ◆ を出す
        var travel: Int? = nil
        /// ほかの人（みお）の予定：塗らずに目立たせない
        var other = false
        var actual = false
    }

    private struct DayData {
        var allDay: [EventOccurrence]
        var items: [Item]
        var placed: [String: PlacedItem]
    }
    /// 日ごとの覚え書き（変えても画面を描き直さない入れ物）
    private final class DayCache {
        var key = ""
        var days: [EpochMs: DayData] = [:]
    }

    /// その日の中身と並び。読み直した番号・ほかの人の見せ方・いまの分が同じなら、前の結果を使う
    private func dayData(_ d: EpochMs) -> DayData {
        let key = "\(model.departureRevision)|\(beta)|\(Prefs.hideOthers)|\(Prefs.dimOthers)|\(Prefs.minimizeOthers)|\(now / MINUTE)"
        if cache.key != key { cache.key = key; cache.days = [:] }
        if let hit = cache.days[d] { return hit }
        // 並ぶ日をまとめて1回だけ展開し、1日分はそこから切り出す
        if cache.days.isEmpty || d < base || d >= model.time.addDays(base, columns) { _ = model.visibleEvents(from: base, to: model.time.addDays(base, columns)) }
        let events = model.visibleEvents(from: d, to: model.time.addDays(d, 1), includeStruck: true)
        let list = items(d, events: beta ? events : events.map { $0.shown(now: now) })
        let timed = list.map { TimedItem(id: $0.id, start: $0.start, end: $0.end) }
        let laid = layoutDay(timed, day: d, minMinutes: beta ? 1 : 15, time: model.time)
        let placed = Dictionary(laid.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let made = DayData(allDay: events.filter(\.event.allDay), items: list, placed: placed)
        cache.days[d] = made
        return made
    }

    private func items(_ d: EpochMs, events: [EventOccurrence]) -> [Item] {
        let d1 = model.time.addDays(d, 1)
        var out: [Item] = events.filter { !$0.event.allDay && $0.start < d1 && $0.end > d }.map { o in
            Item(id: "e:\(o.id)", title: o.title, start: max(o.start, d), end: min(o.end, d1), color: o.isStruck ? .gray : Color(hex: model.eventColor(o.event)), isEvent: true, done: o.isStruck, pending: isShiftPending(o.event), open: .event(o.id),
                 symbol: o.event.specType.flatMap { SPEC_BY_ID[$0]?.symbol } ?? (model.calendar(o.event.calendarId)?.kind == .class ? "graduationcap.fill" : model.calendar(o.event.calendarId)?.kind == .job ? "briefcase.fill" : "calendar"),
                 sub: o.isStruck ? nil : (o.event.classInfo?["room"]?.stringValue.flatMap { $0.isEmpty ? nil : compactRoom($0) } ?? o.event.placeName),
                 travel: o.isStruck || o.start < d ? nil : o.departureLead,
                 other: model.dimOther(o.event.calendarId))
        }
        for t in model.listTasks {
            if beta && t.specType == .morning && t.isArchived { continue }
            if t.kind == .do && !beta {
                // 前の札（予定の時間に1枚）
                let span = shownSpan(t, now: now)
                if let s = span?.start, s < d1, let p = span?.end, p > d - DAY, let e = span?.actual == true ? p : model.shownEnd(t), e > d {
                    out.append(Item(id: "t:\(t.id)", title: model.shownTitle(t), start: max(s, d), end: min(e, d1), color: t.extra?["color"]?.stringValue.map { Color(hex: $0) } ?? .accentColor, isEvent: false, done: t.isDone, pending: false, open: .task(t.id), symbol: IconMap.symbol(t.icon), sub: PlaceValue(t.extra?["place"])?.name))
                }
            } else if t.kind == .do {
                for span in beta ? betaCalendarSpans(t, day: d, now: now, time: model.time) : taskTimeSpans(t, now: now)
                    where span.start < d1 && max(span.end, span.start + MINUTE) > d {
                    let actual = span.source == .actual
                    let morning = beta && t.specType == .morning
                    out.append(Item(id: "t:\(span.id)", title: morning ? "朝" : (actual ? "実績 " : "予定 ") + t.title,
                                    start: max(span.start, d), end: min(span.end, d1),
                                    color: t.extra?["color"]?.stringValue.map { Color(hex: $0) } ?? .accentColor,
                                    isEvent: false, done: actual && t.isDone, pending: false, open: .task(t.id),
                                    symbol: morning ? "sunrise.fill" : actual ? "clock.fill" : "calendar", sub: PlaceValue(t.extra?["place"])?.name, actual: actual))
                }
            } else if t.kind == .check, let c = t.checkAt, c >= d, c < d1 {
                out.append(Item(id: "c:\(t.id)", title: t.title, start: c, end: c + 15 * MINUTE, color: .checkTask, isEvent: false, done: t.checked, pending: false, open: .task(t.id), symbol: "checkmark.circle"))
            }
        }
        return out
    }

    private func dayColumn(_ d: EpochMs, width: CGFloat) -> some View {
        let data = dayData(d)
        let list = data.items
        let placed = data.placed
        let today = model.time.isSameDay(d, now)
        return ZStack(alignment: .topLeading) {
            // 空いている所：長押しでその時刻に新しい予定
            Rectangle().fill(today ? Color.accentColor.opacity(0.04) : Color.clear)
                .contentShape(Rectangle())
                // 長押しで新しい予定・左右になぞって日を動かす（UIKit のジェスチャー：上下のスクロールを邪魔しない）
                .overlay {
                    PressDragRecognizer(
                        minimumDuration: 0.75,
                        onEnded: { p, t in
                            guard abs(t.width) < 10 && abs(t.height) < 10 else { return }
                            if locked { onBlocked(); return }
                            // 一番下（24時の近く）を押しても、その日の 23:45 までに収める
                            let m = min(23 * 60 + 45, max(0, Int(p.y / hourHeight * 60) / 15 * 15))
                            let s = d + EpochMs(m) * MINUTE
                            router.open(.editor(EditorSeed(kind: .event, start: s, end: s + HOUR)))
                        },
                        onHorizontalPan: { dx in pan(dx, colW: width) },
                        onHorizontalPanEnded: { dx, predicted in settle(predicted: predicted - dx, colW: width) }
                    )
                }
            // 日の境目の線はごく薄く（目立つ縦線にしない）
            Rectangle().fill(Color(.separator).opacity(0.18)).frame(width: 0.5).frame(maxHeight: .infinity).allowsHitTesting(false)
            ForEach(list) { it in
                if let p = placed[it.id] {
                    let cw = (width - 4) / CGFloat(p.columns)
                    block(it, height: max(beta ? 2 : 20, CGFloat(p.height) / 60 * hourHeight - 2), width: cw - 2, colW: width)
                        // 前の日から続く札は、始まりの日の札だけを広がる元にする
                        .modifier(WeekZoom(route: it.start >= d ? it.open : nil))
                        .offset(x: 2 + cw * CGFloat(p.column), y: CGFloat(p.top) / 60 * hourHeight + 1)
                }
            }
            // 出発の時刻（◆だけ。列の左に）
            ForEach(list.filter { $0.travel != nil && !$0.done }) { it in
                let leave = it.start - EpochMs(it.travel ?? 0) * MINUTE
                if leave >= d {
                    Text("◆").font(.system(size: 9, weight: .bold)).foregroundStyle(it.color)
                        .offset(x: 1, y: CGFloat(model.time.minutesOfDay(leave)) / 60 * hourHeight - 6)
                        .accessibilityLabel("出発 \(model.hm(leave))")
                        .allowsHitTesting(false)
                }
            }
            ForEach(model.checkpoints(on: d)) { c in
                CheckpointLine(checkpoint: c, width: width) { router.open(.checkpoint(c)) }
                    .offset(y: CGFloat(model.time.minutesOfDay(c.at)) / 60 * hourHeight - 9)
            }
            if today {
                let y = CGFloat(model.time.minutesOfDay(now)) / 60 * hourHeight
                ZStack(alignment: .leading) {
                    Rectangle().fill(Color.red).frame(height: 1.5)
                    Circle().fill(Color.red).frame(width: 8, height: 8).offset(x: -4)
                }
                .offset(y: y - 0.75)
                .allowsHitTesting(false)
            }
        }
        .frame(width: width, height: hourHeight * 24, alignment: .topLeading)
    }

    /// これからの予定の面の濃さ（暗い画面では文字が白なので、少し濃く）
    private var tintOpacity: Double { colorScheme == .dark ? 0.5 : 0.32 }

    private func block(_ it: Item, height: CGFloat, width: CGFloat, colW: CGFloat) -> some View {
        // 文字はふつうの文字色で読みやすく、色は面と左の帯で見せる。終わった予定・済んだもの・ほかの人の予定だけ引っ込める
        let past = it.isEvent && it.end <= now
        let quiet = it.other || it.done || past
        let ink: Color = it.actual ? it.color.inkOnFill : quiet ? .secondary : .primary
        let symbolTint: Color = it.isEvent || it.actual || quiet ? ink : it.color
        let fill: Double = it.other ? 0 : it.actual ? 0.8 : !it.isEvent ? (beta ? 0.06 : 0.12) : quiet ? 0.16 : tintOpacity
        let barred = it.isEvent && !it.other
        // 重なって細い列（約60pt未満）：記号と場所をやめ、名前を折り返して見せる
        let slim = width < 60 && visible != 7
        let lines = slim ? max(1, Int((height - 14) / 12)) : height > 44 ? 2 : 1
        return VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 2) {
                    if it.pending { Image(systemName: "hourglass").font(.system(size: 8, weight: .bold)) }
                    if !(slim && it.isEvent) { Image(systemName: !it.isEvent && it.done ? "checkmark.circle.fill" : it.symbol).font(.system(size: visible == 7 ? 6.5 : 8, weight: .bold)).foregroundStyle(symbolTint) }
                    Text(it.title).tracking(-0.2).lineLimit(lines).truncationMode(.tail).strikethrough(beta ? it.done && it.isEvent : it.done)
                }
                .font(.system(size: visible == 7 ? 8.5 : 10.5, weight: .semibold))
                if height > 30 {
                    Text(visible == 3 && !slim ? "\(model.hm(it.start))〜\(model.hm(it.end))" : model.hm(it.start)).font(.system(size: visible == 7 ? 7.5 : 9)).monospacedDigit().opacity(0.75).lineLimit(1)
                }
                if height > 48, !slim, let sub = it.sub, !sub.isEmpty {
                    HStack(spacing: 2) {
                        Image(systemName: "mappin").font(.system(size: 6.5))
                        Text(sub).lineLimit(1).truncationMode(.tail)
                    }
                    .font(.system(size: visible == 7 ? 7.5 : 8.5)).opacity(0.7)
                }
            }
            .padding(.leading, barred ? (slim ? 5 : 6) : 4).padding(.trailing, slim ? 1 : 2).padding(.vertical, 3)
            .frame(width: max(8, width), height: height, alignment: .topLeading)
            .foregroundStyle(ink)
            .background {
                ZStack(alignment: .leading) {
                    Rectangle().fill(it.color.opacity(fill))
                    if barred { Rectangle().fill(it.color.opacity(quiet ? 0.5 : 1)).frame(width: 3) }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(it.other ? Color(.separator) : it.isEvent || it.actual ? .clear : it.color.opacity(beta ? 0.6 : 0.45), style: StrokeStyle(lineWidth: 0.8, dash: it.other || (beta && !it.isEvent && !it.actual) ? [3, 2] : [])))
            .opacity(it.done ? 0.75 : it.other ? 0.7 : 1)
            // 進行中の予定：予定の色のふちで「いま」を示す（日の表示の白いふちと同じ考え）
            .overlay {
                if it.isEvent && !it.done && !it.other && it.start <= now && now < it.end {
                    RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(it.color, lineWidth: 1.5)
                }
            }
            .clipped()
            .overlay(alignment: .topLeading) {
                if height < 22 && beta {
                    Text(it.title).font(.caption2.weight(.medium)).lineLimit(1)
                        .strikethrough(it.done && it.isEvent)
                        .foregroundStyle(it.other ? Color.secondary : it.color)
                        .offset(y: height + 1).allowsHitTesting(false)
                }
            }
            .overlay {
                if height < 44 && beta {
                    Button { router.open(it.open) } label: { Color.clear.frame(height: 44).contentShape(Rectangle()) }
                        .buttonStyle(.plain).accessibilityHidden(true)
                }
            }
        .contentShape(Rectangle())
        // タップで開く・左右になぞると、空いている所と同じように列が動く（上下のスクロールは邪魔しない）
        .overlay {
            PressDragRecognizer(
                onTap: { if Date().timeIntervalSince(slide.lastPan) > 0.4 { router.openZooming(it.open) } },
                onHorizontalPan: { dx in pan(dx, colW: colW) },
                onHorizontalPanEnded: { dx, predicted in settle(predicted: predicted - dx, colW: colW) }
            )
        }
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { router.open(it.open) }
        .accessibilityLabel("\(it.isEvent ? "予定" : "タスク") \(it.title)、\(model.hm(it.start))〜\(model.hm(it.end))")
    }
}

/// 押すとそのまま詳細へ広がる札
private struct WeekZoom: ViewModifier {
    var route: SheetRoute?
    func body(content: Content) -> some View {
        if let route { content.zoomSource(route, radius: 4) } else { content }
    }
}

// MARK: 横のすべり

/// 週の列の横のずれ。指の動きと、離したあとのばねを1つの値で動かす。
/// いまの位置と速さをいつも持っているので、動いている途中でつかんでも、その場所から指に付いて動く
@Observable
final class WeekSlide {
    private(set) var x: CGFloat = 0
    /// 最後に横へなぞった時刻（なぞった直後のタップで予定を開かない）
    @ObservationIgnored private(set) var lastPan = Date.distantPast
    @ObservationIgnored private var panning = false
    @ObservationIgnored private var origin: CGFloat = 0
    @ObservationIgnored private var velocity: CGFloat = 0
    @ObservationIgnored private var link: CADisplayLink?

    deinit { link?.invalidate() }

    /// なぞっている間。はじめの1回で、いまの見た目の位置を起点にする
    func pan(_ dx: CGFloat, limit: CGFloat) {
        if !panning { panning = true; stop(); origin = x }
        lastPan = Date()
        x = max(-limit, min(limit, origin + dx))
    }

    func endPan() { panning = false; lastPan = Date() }

    /// 位置だけを置き直す（並べ直しと同時に使う）
    func place(_ v: CGFloat) { x = v }

    /// 0（列の境目）へ、離したときの速さを引きついで戻る
    func glide(velocity v: CGFloat, animated: Bool) {
        stop()
        guard !panning else { return }
        guard animated else { x = 0; return }
        velocity = max(-4000, min(4000, v))
        let ticker = SlideTicker { [weak self] dt in self?.step(dt) }
        let l = CADisplayLink(target: ticker, selector: #selector(SlideTicker.tick(_:)))
        l.add(to: .main, forMode: .common)
        link = l
    }

    private func stop() { link?.invalidate(); link = nil; velocity = 0 }

    /// ばね（周期0.42秒・減衰0.9）を細かく刻んで進める
    private func step(_ dt: CGFloat) {
        let omega = 2 * CGFloat.pi / 0.42
        let h = min(dt, 1.0 / 30) / 4
        var p = x, v = velocity
        for _ in 0..<4 {
            v += (-omega * omega * p - 2 * 0.9 * omega * v) * h
            p += v * h
        }
        if abs(p) < 0.3 && abs(v) < 8 { stop(); x = 0 } else { velocity = v; x = p }
    }
}

/// 画面の書き換えごとに呼ばれる受け口（CADisplayLink は相手をつかみ続けるので、WeekSlide とは分ける）
private final class SlideTicker: NSObject {
    private let onTick: (CGFloat) -> Void
    init(onTick: @escaping (CGFloat) -> Void) { self.onTick = onTick }
    @objc func tick(_ link: CADisplayLink) { onTick(CGFloat(link.targetTimestamp - link.timestamp)) }
}

/// 横のずれを付ける。ずれを読むのはここだけなので、動いている間に描き直すのは位置だけで済む
private struct WeekSlideOffset: ViewModifier {
    var base: CGFloat
    var slide: WeekSlide
    func body(content: Content) -> some View { content.offset(x: base + slide.x) }
}
