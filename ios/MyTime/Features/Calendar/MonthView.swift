import SwiftUI
import MyTimeCore

/// 月の表示（純正カレンダーと同じ操作）。
/// 上下にスクロールして月をまたぐ／ピンチで行の高さを連続で変え、高さに合わせて詳しく（点→名前→時刻→場所）／
/// 予定をタップで予定の詳細、日をタップで選ぶ、日をダブルタップでその日の表示へ（その場所から広がる）／
/// 日を長押しでメニュー（新しい予定・この日の予定を複数の日にコピー）。今日は赤い丸、月の名前は1日の上に。
struct MonthView: View {
    @Environment(\.myTimeBeta) private var beta
    @Binding var selected: Date
    /// 「今日」ボタンを押すたびに増える（今日の月へスクロール）
    var todayTick: Int
    /// 画面の一番上に見えている月（見出しに出す）。外から変えるとその月へスクロール
    @Binding var visibleMonth: Date
    /// 日を開く（タップした位置。画面に対する割合。そこから日の表示が広がる）
    var onOpenDay: (EpochMs, UnitPoint) -> Void

    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    /// 1週の行の高さ（ピンチで連続して変わる）
    @AppStorage("calendar.monthRowHeight2") private var rowHeight: Double = 128
    @AppStorage(Prefs.monthShowRoutine) private var showRoutine = false
    @State private var pinchBase: Double?
    /// ピンチ中の行の高さ（指を離すまで保存しない。保存すると毎フレーム画面全体が描き直されて重くなる）
    @State private var liveRow: Double?
    /// 月ごとの札の並び・週の位置（描き直しのたびに計算し直さない）
    @State private var cache = MonthCache()
    @State private var level = 0
    @State private var openTick = 0
    static let minRow: Double = 48, maxRow: Double = 280
    @State private var copyDay: EpochMs?
    @State private var shownOffset = 0
    /// 画面の一番上に実際にある月（上の大きな見出しと重なるので、その月の名前だけ見えなくする）
    @State private var topOffset = 0
    /// 自分でスクロールして見出しを変えたとき（外から変えたときと区別する）
    @State private var settingFromScroll = false

    private var cal: Calendar { model.time.calendar }
    private let range = -24...24

    private func monthStart(_ offset: Int) -> Date {
        let base = cal.date(from: cal.dateComponents([.year, .month], from: model.time.date(model.now)))!
        return cal.date(byAdding: .month, value: offset, to: base)!
    }

    /// いまの行の高さ（ピンチ中は指に合わせた値）
    private var row: Double { liveRow ?? rowHeight }

    var body: some View {
        VStack(spacing: 0) {
            weekdayHeader
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(range, id: \.self) { m in
                            StillMonth(key: monthKey(m)) { monthBlock(m) }
                                .equatable()
                                .id(m)
                                // 行の高さを変えている間に、出入りする月が薄く重なって見えないように
                                .transition(.identity)
                                .background {
                                    GeometryReader { g in
                                        Color.clear.preference(key: MonthTopKey.self, value: [m: g.frame(in: .named("monthScroll")).minY])
                                    }
                                }
                        }
                    }
                    .padding(.bottom, 120)
                }
                // ピンチの間はスクロールしない（2本の指の中心が動いて、週が指の下から逃げないように）
                .scrollDisabled(pinchBase != nil)
                .coordinateSpace(name: "monthScroll")
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { cache.viewHeight = $0 }
                // ピンチ：指の動きに合わせて行が縦に伸び縮みする（指の下の週は指の下のまま。離すと段階にそろえる）
                .simultaneousGesture(
                    MagnifyGesture(minimumScaleDelta: 0.01)
                        .onChanged { v in pinchChanged(v, proxy: proxy) }
                        .onEnded { _ in pinchEnded(proxy: proxy) }
                )
                .dockTabBarOnScroll()
                .scrollIndicators(.hidden)
                .guardsTaps()
                .refreshable { await model.refreshAll() }
                // 一番上に見えている月を見出しへ
                .onPreferenceChange(MonthTopKey.self) { tops in
                    guard let m = tops.filter({ $0.value <= 60 }).max(by: { $0.value < $1.value })?.key ?? tops.min(by: { $0.value < $1.value })?.key else { return }
                    if m != topOffset { topOffset = m }
                    // 「今日」などでアプリが動かしている間は、通りすぎる月を見出しに出さない
                    guard m != shownOffset, Date() >= cache.quietUntil else { return }
                    shownOffset = m
                    settingFromScroll = true
                    visibleMonth = monthStart(m)
                }
                .onAppear {
                    scrollToWeek(model.time.ms(selected), proxy: proxy, animated: false)
                    visibleMonth = monthStart(monthOffset(model.time.ms(selected)))
                }
                // 「今日」・日付の指定：選んだ日のある週へ
                .onChange(of: todayTick) { _, _ in scrollToWeek(model.time.ms(selected), proxy: proxy, animated: true) }
                // 年の表示で月を選んだとき：その月へ
                .onChange(of: visibleMonth) { _, m in
                    if settingFromScroll { settingFromScroll = false; return }
                    // 「今日」と同時に変わったときは、週へ送る動き（上）だけにする
                    if cache.tick != todayTick { return }
                    let off = monthOffset(model.time.ms(m))
                    guard off != shownOffset else { return }
                    shownOffset = off
                    proxy.scrollTo(off, anchor: .top)
                }
            }
        }
        .sensoryFeedback(.selection, trigger: level)
        .sensoryFeedback(.impact(weight: .medium), trigger: openTick)
        .onAppear { level = detailLevel(rowHeight) }
        .sheet(item: Binding(get: { copyDay.map(CopySource.init) }, set: { copyDay = $0?.day })) { src in
            CopyToDaysSheet(sourceDay: src.day).environment(model)
        }
    }

    struct CopySource: Identifiable { var day: EpochMs; var id: EpochMs { day } }

    // MARK: ピンチ

    private func pinchChanged(_ v: MagnifyGesture.Value, proxy: ScrollViewProxy) {
        if pinchBase == nil {
            // 始めた所の週と、その週の中の指の位置（割合）を覚える
            pinchBase = row
            let y = v.startLocation.y
            let hit = cache.weekTops.first { y >= $0.value && y < $0.value + row }
            cache.pinchWeek = hit?.key
            cache.pinchY = y
            cache.pinchFraction = hit.map { (y - $0.value) / row } ?? 0.5
        }
        let base = pinchBase ?? row
        let next = min(Self.maxRow, max(Self.minRow, base * v.magnification))
        guard abs(next - row) >= 0.5 else { return }
        var t = Transaction(); t.disablesAnimations = true
        withTransaction(t) {
            liveRow = next
            keepPinchedWeek(proxy: proxy, row: next)
        }
        let l = detailLevel(next)
        if l != level { level = l }
    }

    private func pinchEnded(proxy: ScrollViewProxy) {
        guard pinchBase != nil else { return }
        pinchBase = nil
        let stops: [Double] = [56, 96, 128, 200, 280]
        let current = row
        let target = stops.min { abs($0 - current) < abs($1 - current) } ?? 128
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.22)) {
            liveRow = target
            keepPinchedWeek(proxy: proxy, row: target)
        }
        level = detailLevel(target)
        // 保存は最後に1回だけ
        rowHeight = target
        liveRow = nil
        cache.pinchWeek = nil
    }

    /// 指の下の週が、指の下にとどまるようにスクロールする
    private func keepPinchedWeek(proxy: ScrollViewProxy, row: Double) {
        guard let w = cache.pinchWeek, cache.viewHeight > row + 1 else { return }
        // 週の上端をここに置きたい
        let top = cache.pinchY - cache.pinchFraction * row
        // scrollTo の anchor は「週の a の位置」と「画面の a の位置」をそろえる：top + a*row = a*H
        let a = top / (cache.viewHeight - row)
        proxy.scrollTo(w, anchor: UnitPoint(x: 0.5, y: a))
    }

    private func monthOffset(_ day: EpochMs) -> Int {
        let date = model.time.date(day)
        // 1日どうしで比べる（月の途中の日と比べると、過去の月が1つ先に切り捨てられる）
        let first = cal.dateInterval(of: .month, for: date)?.start ?? date
        return max(range.lowerBound, min(range.upperBound, cal.dateComponents([.month], from: monthStart(0), to: first).month ?? 0))
    }

    private var weekdayHeader: some View {
        HStack(spacing: 0) {
            ForEach(0..<7, id: \.self) { i in
                Text(DomainTime.weekdayJa[i]).font(.caption2.weight(.medium))
                    // 日曜は赤、土曜は青（日本のカレンダーの見慣れた色を淡く）
                    .foregroundStyle(i == 0 ? Color.red.opacity(0.75) : i == 6 ? Color.blue.opacity(0.75) : .secondary)
                    .frame(maxWidth: .infinity)
            }
        }
        .padding(.bottom, 6)
        .overlay(alignment: .bottom) { Rectangle().fill(Color(.separator)).frame(height: 0.5) }
    }

    /// その日のある週へ（行が高いときも、選んだ日が画面に入るように）
    private func scrollToWeek(_ day: EpochMs, proxy: ScrollViewProxy, animated: Bool) {
        let m = monthOffset(day)
        let first = model.time.ms(monthStart(m))
        let w = (model.time.weekday(first) + cal.component(.day, from: model.time.date(day)) - 1) / 7
        let key = "w\(m)-\(w)"
        // その週を画面の上から3割ほどの所へ（前の週も少し見えて、先の週が多く見える、ちょうどいい位置）
        let spot = UnitPoint(x: 0.5, y: 0.3)
        let motion: Animation? = animated && !reduceMotion ? .snappy : nil
        shownOffset = m
        cache.tick = todayTick
        cache.quietUntil = Date().addingTimeInterval(animated ? 0.7 : 0.4)
        // 週がもう描かれていれば、そこへ1回だけ動かす。まだなら、動かさずに月へ移り、描かれてから週へ寄せる
        let ready = animated && cache.weekTops[key] != nil
        if ready { withAnimation(motion) { proxy.scrollTo(key, anchor: spot) } } else { proxy.scrollTo(m, anchor: .top) }
        Task { @MainActor in
            if !ready {
                try? await Task.sleep(for: .milliseconds(60))
                withAnimation(motion) { proxy.scrollTo(key, anchor: spot) }
            }
            // 行が高いと、1回では届かないことがある：動き終わってから確かめ、週が見えていないときだけ直す
            try? await Task.sleep(for: .milliseconds(animated ? 600 : 180))
            if animated, let top = cache.weekTops[key], top > -CGFloat(row) / 2, top < cache.viewHeight - CGFloat(row) / 2 { return }
            proxy.scrollTo(key, anchor: spot)
        }
    }

    // MARK: 1か月

    /// 月の見た目を決めるもの。これが同じ月は、見出しの月が変わっても描き直さない
    private func monthKey(_ m: Int) -> String {
        "\(m)|\(row)|\(m == topOffset)|\(colorScheme == .dark)|\(beta)|\(showRoutine)|\(Prefs.string(Prefs.otherPeople, "faint"))|\(model.departureRevision)|\(model.now / MINUTE)"
    }

    private func monthBlock(_ offset: Int) -> some View {
        let start = monthStart(offset)
        let first = model.time.ms(start)
        let lead = model.time.weekday(first)
        let days = cal.range(of: .day, in: .month, for: start)?.count ?? 30
        let weeks = Int(ceil(Double(lead + days) / 7))
        let isCurrent = offset == 0
        let last = model.time.addDays(first, days)
        let byDay = items(offset, first: first, last: last)
        return VStack(alignment: .leading, spacing: 0) {
            // 月の名前（今の月は赤）。いちばん上の月は上の大きな見出しと重なるので見せない
            // （高さはいつも同じにする。月の境目で行が跳ねたり、見出しの判定が行き来したりしないように）
            Text(cal.component(.month, from: start) == 1 ? start.formatted(.dateTime.year().month(.wide)) : start.formatted(.dateTime.month(.wide)))
                .font(.title3.weight(.bold))
                .foregroundStyle(isCurrent ? Color.red : Color.primary)
                .padding(.leading, 16)
                .padding(.top, 18).padding(.bottom, 6)
                .opacity(offset == topOffset && offset != range.lowerBound ? 0 : 1)
                .accessibilityAddTraits(.isHeader)
            ForEach(0..<weeks, id: \.self) { w in
                HStack(spacing: 0) {
                    ForEach(0..<7, id: \.self) { i in
                        let idx = w * 7 + i - lead
                        if idx >= 0 && idx < days {
                            let d = model.time.addDays(first, idx)
                            dayCell(d, items: byDay[d] ?? [])
                        } else {
                            Color.clear.frame(maxWidth: .infinity)
                        }
                    }
                }
                .frame(height: row)
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named("monthScroll")).minY } action: { cache.weekTops["w\(offset)-\(w)"] = $0 }
                // 見えなくなった週は外す（古い位置で、ピンチした週を取り違えないように）
                .onDisappear { cache.weekTops["w\(offset)-\(w)"] = nil }
                // 純正と同じく、週の上に細い線だけ（升目の線は引かない）
                .overlay(alignment: .top) { Rectangle().fill(Color(.separator).opacity(0.5)).frame(height: 0.5) }
                .id("w\(offset)-\(w)")
            }
        }
    }


    /// その月の日ごとの札（予定とタスク）。データが変わらない間は覚えておいて使い回す（ピンチ・スクロールを軽く）
    private func items(_ offset: Int, first: EpochMs, last: EpochMs) -> [EpochMs: [CellItem]] {
        // 読み直すたびに増える番号・表示の設定・いまの分（実行中のタスクの長さが変わる）が同じなら、前の結果を使う
        let key = "\(model.departureRevision)|\(showRoutine)|\(Prefs.hideOthers)|\(Prefs.minimizeOthers)|\(model.now / MINUTE)"
        if cache.key != key { cache.key = key; cache.months = [:] }
        if let hit = cache.months[offset] { return hit }
        let events = model.visibleEvents(from: first, to: last, includeStruck: true).map { $0.shown(now: model.now) }
        var byDay: [EpochMs: [CellItem]] = [:]
        for o in events {
            var d = model.time.startOfDay(max(o.start, first))
            let end = min(o.end, last)
            while d < end { byDay[d, default: []].append(.event(o)); d = model.time.addDays(d, 1) }
        }
        // タスク（純正のリマインダーと同じく、丸の札で）：時刻のあるもの・日付だけのもの・確認
        // 毎日の朝・夜・持ち物チェック（自動で置く生活のタスク）は既定で月には出さない（日・週で見る）
        for t in model.listTasks {
            if !showRoutine, t.isAutoMorning || t.isAutoNight || t.specType == .morning || t.specType == .belongings { continue }
            if let span = shownSpan(t, now: model.now) {
                var day = model.time.startOfDay(max(first, span.start))
                let end = min(last, max(span.end, span.start + MINUTE))
                while day < end {
                    byDay[day, default: []].append(.task(t, max(day, span.start)))
                    day = model.time.addDays(day, 1)
                }
                continue
            }
            let at = t.kind == .check ? t.checkAt : (t.actualStart ?? t.plannedStart ?? t.onDay)
            guard let a = at, a >= first, a < last else { continue }
            byDay[model.time.startOfDay(a), default: []].append(.task(t, a))
        }
        for k in byDay.keys { byDay[k]?.sort(by: CellItem.order) }
        cache.months[offset] = byDay
        return byDay
    }

    /// 日の中に並べるもの（予定とタスク）
    enum CellItem: Identifiable {
        case event(EventOccurrence), task(MTTask, EpochMs)
        var id: String {
            switch self {
            case .event(let o): return "e:" + o.id
            case .task(let t, _): return "t:" + t.id
            }
        }
        /// 終日 → 時刻順（タスクは同じ時刻なら後ろ）。取り消し・ほかの人の予定は後ろ
        static func order(_ a: CellItem, _ b: CellItem) -> Bool { a.key < b.key }
        private var key: (Int, Int, EpochMs, Int) {
            switch self {
            case .event(let o): return (o.isStruck ? 1 : 0, o.event.allDay ? 0 : 1, o.start, 0)
            case .task(let t, let a): return (t.isDone ? 1 : 0, 1, a, 1)
            }
        }
    }

    /// 0：点だけ／1：名前／2：名前と時刻／3：名前・時刻・場所や教室
    private func detailLevel(_ h: Double) -> Int { h < 70 ? 0 : h < 110 ? 1 : h < 200 ? 2 : 3 }

    private func dayCell(_ d: EpochMs, items all: [CellItem]) -> some View {
        // ほかの人の予定を「小さく」：札にせず、日付の下に人の色の点だけ（自分の予定の場所を取らない）
        let isOther: (CellItem) -> Bool = { if case .event(let o) = $0 { return model.isOtherPerson(o.event.calendarId) } else { return false } }
        let others = Prefs.minimizeOthers ? all.filter(isOther) : []
        let items = Prefs.minimizeOthers ? all.filter { !isOther($0) } : all
        let today = model.time.isSameDay(d, model.now)
        let wd = model.time.weekday(d)
        let n = cal.component(.day, from: model.time.date(d))
        let lv = detailLevel(row)
        let past = d < model.time.startOfDay(model.now)
        // 札の高さ：時刻つきの予定は2〜3行、終日・タスク・ほかの人の予定は1行
        let room = CGFloat(row) - 38
        var used: CGFloat = 0
        var shown: [CellItem] = []
        for it in items {
            let h = chipHeight(it, level: lv) + 2
            if used + h > room - (it.id == items.last?.id ? 0 : 14) { break }
            used += h; shown.append(it)
        }
        let hidden = items.count - shown.count
        return VStack(spacing: 3) {
            Text("\(n)")
                .font(.system(size: 17, weight: today ? .bold : (wd == 0 || wd == 6) ? .regular : .medium)).monospacedDigit()
                // 過ぎた日はさらに薄く、土日は少し薄く（今日から先の平日がいちばん目に入る）
                .foregroundStyle(today ? AnyShapeStyle(Color.white) : past ? AnyShapeStyle(.tertiary) : (wd == 0 || wd == 6) ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
                .frame(width: 28, height: 28)
                .background { if today { Circle().fill(Color.red).popIn() } }
                .padding(.top, 5)
                .overlay(alignment: .trailing) {
                    if !others.isEmpty {
                        VStack(spacing: 2) {
                            ForEach(Array(others.prefix(3).enumerated()), id: \.offset) { _, it in
                                Circle().fill(personColor(it)).frame(width: 4, height: 4)
                            }
                        }
                        .offset(x: 7, y: 2)
                        .accessibilityLabel("ほかの人の予定 \(others.count)件")
                    }
                }
            if lv >= 1 {
                VStack(spacing: 1.5) {
                    // 終わった予定・過ぎた日の札はうすく（これからの予定が目に入りやすい）
                    ForEach(shown) { it in chip(it, level: lv, past: past, day: d) }
                    if hidden > 0 {
                        Text("+\(hidden)").font(.system(size: 9, weight: .medium)).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 4)
                    }
                }
                .padding(.horizontal, 1.5)
                .frame(maxWidth: .infinity)
            } else if !items.isEmpty {
                HStack(spacing: 2) {
                    ForEach(items.prefix(3)) { it in Circle().fill(dotColor(it)).frame(width: 5, height: 5) }
                    // 4件以上は、点の横に小さな「+」（多い日が一目でわかる）
                    if items.count > 3 { Image(systemName: "plus").font(.system(size: 6, weight: .heavy)).foregroundStyle(.secondary) }
                }
                .padding(.top, 2)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        // 今日のマスは、ごく淡い赤で包む（どこが今日か一目で）
        .background {
            if today {
                RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.red.opacity(0.08))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.red.opacity(0.25), lineWidth: 0.8))
                    .padding(2)
            }
        }
        .clipped()
        .contentShape(Rectangle())
        // タップ：その日へ（押した所から日の表示が広がる。純正と同じ）
        .onTapGesture(coordinateSpace: .global) { p in
            openTick += 1
            selected = model.time.date(d)
            let size = UIScreen.main.bounds.size
            onOpenDay(d, UnitPoint(x: p.x / max(1, size.width), y: p.y / max(1, size.height)))
        }
        .contextMenu {
            Button("この日を開く", systemImage: "calendar.day.timeline.left") { onOpenDay(d, .center) }
            // 今日なら次のちょうどの時刻から（ほかの日は9時）
            Button("新しい予定", systemImage: "plus") {
                let s = model.defaultStart(on: d)
                router.open(.editor(EditorSeed(kind: .event, start: s, end: s + HOUR)))
            }
            Button("新しいタスク", systemImage: "checklist") {
                let s = model.defaultStart(on: d)
                router.open(.editor(EditorSeed(kind: .task, start: s, end: s + HOUR)))
            }
            // その日のタスクだけを一覧で（完了の丸を押せる）
            let taskCount = items.filter { if case .task = $0 { return true } else { return false } }.count
            if taskCount > 0 {
                Button("この日のタスク（\(taskCount)件）", systemImage: "checklist.checked") { router.open(.dayTasks(d)) }
            }
            Button("チェックポイント", systemImage: "flag.checkered") {
                router.open(.checkpoint(Checkpoint(id: model.repo.newId(), title: "", at: d + 8 * HOUR)))
            }
            if items.contains(where: { if case .event = $0 { return true } else { return false } }) {
                Divider()
                Button("この日の予定を複数の日にコピー…", systemImage: "doc.on.doc") { copyDay = d }
            }
        } preview: {
            DayPreview(day: d, events: items.compactMap { if case .event(let o) = $0 { return o } else { return nil } }).environment(model)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(model.time.dayLabel(d) + (today ? "、今日" : "") + (items.isEmpty ? "" : "、\(items.count)件"))
        .accessibilityHint("タップでその日を開きます。長押しでメニュー")
        .accessibilityAction(named: "この日を開く") { onOpenDay(d, .center) }
    }

    /// その予定の人の色（ほかの人の点に使う）
    private func personColor(_ it: CellItem) -> Color {
        if case .event(let o) = it, let c = model.calendar(o.event.calendarId) { return Color(hex: c.color) }
        return .secondary
    }

    private func dotColor(_ it: CellItem) -> Color {
        switch it {
        case .event(let o): return model.dimOther(o.event.calendarId) ? Color.secondary.opacity(0.5) : model.occurrenceColor(o)
        case .task: return .secondary
        }
    }

    private func chipHeight(_ it: CellItem, level: Int) -> CGFloat {
        switch it {
        case .event(let o):
            if o.event.allDay || model.dimOther(o.event.calendarId) || o.isStruck { return 15 }
            return level >= 3 ? 38 : level >= 2 ? 28 : 15
        case .task: return 15
        }
    }

    @ViewBuilder
    private func chip(_ it: CellItem, level: Int, past: Bool, day: EpochMs) -> some View {
        switch it {
        case .event(let o): eventChip(o, level: level, ended: past || o.end <= model.now, day: day)
        case .task(let t, let at): taskChip(t, at: at).opacity(past ? 0.6 : 1)
        }
    }

    /// 予定の札（純正と同じ）：時刻のある予定は淡い色の角丸に名前（2行まで）と時刻、終日は丸い札。
    /// ほかの人（みお）の予定は目立たせない：色を付けず、灰色の細い札に小さな人の点だけ
    /// 文字はふつうの文字色で読みやすく、色は面で見せる。終わった予定だけ、文字も面も薄くする
    private func eventChip(_ o: EventOccurrence, level: Int, ended: Bool, day: EpochMs) -> some View {
        let c = model.occurrenceColor(o)
        let other = model.dimOther(o.event.calendarId)
        let ink: Color = other || o.isStruck || ended ? .secondary : .primary
        let fill: Double = ended ? 0.16 : colorScheme == .dark ? 0.48 : 0.3
        let compact = o.event.allDay || other || o.isStruck || level < 2
        let room = o.event.classInfo?["room"]?.stringValue.flatMap { $0.isEmpty ? nil : compactRoom($0) }
        let sub = room ?? o.event.placeName
        return Group {
            if compact {
                HStack(spacing: 3) {
                    if other {
                        Circle().fill(c.opacity(0.45)).frame(width: 5, height: 5)
                    } else if o.event.allDay {
                        Image(systemName: "circle.fill").font(.system(size: 5.5)).foregroundStyle(c)
                    }
                    Text(o.title).font(.system(size: 9.5, weight: other ? .regular : .semibold)).tracking(-0.2)
                        .lineLimit(1).truncationMode(.tail)
                        .strikethrough(o.isStruck)
                }
                .foregroundStyle(ink)
                .padding(.leading, 3).padding(.trailing, 2)
                .frame(maxWidth: .infinity, minHeight: 15, maxHeight: 15, alignment: .leading)
                .background {
                    if other || o.isStruck { Color.clear }
                    else if o.event.allDay { Capsule().fill(Color(.tertiarySystemFill)) }
                    else { RoundedRectangle(cornerRadius: 3.5, style: .continuous).fill(c.opacity(fill)) }
                }
                .opacity(other ? 0.75 : 1)
                .clipped()
            } else {
                // 名前1行・時刻1行（文字の大きさに引っぱられて札からはみ出さないように、高さは決めて中で切る）
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 2) {
                        if isShiftPending(o.event) { Image(systemName: "hourglass").font(.system(size: 7, weight: .bold)) }
                        Text(o.title).font(.system(size: 10, weight: .semibold)).tracking(-0.2)
                            .lineLimit(1).truncationMode(.tail)
                    }
                    Text(chipTime(o, on: day)).font(.system(size: 9, weight: .regular)).monospacedDigit().opacity(0.75)
                        .lineLimit(1)
                    if level >= 3, let sub, !sub.isEmpty {
                        Text(sub).font(.system(size: 8.5)).lineLimit(1).truncationMode(.tail).opacity(0.65)
                    }
                }
                .foregroundStyle(ink)
                .padding(.leading, 3).padding(.trailing, 2)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .frame(height: level >= 3 ? 38 : 28)
                .background(RoundedRectangle(cornerRadius: 3.5, style: .continuous).fill(c.opacity(fill)))
                // 進行中の予定は、予定の色のふち（日・週・検索の「いま」とそろえる）
                .overlay {
                    if !other && !o.isStruck && o.start <= model.now && model.now < o.end {
                        RoundedRectangle(cornerRadius: 3.5, style: .continuous).strokeBorder(c, lineWidth: 1.2)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 3.5, style: .continuous))
            }
        }
        .contentShape(Rectangle())
        .chipTap { router.open(.event(o.id)) }
        .accessibilityElement(children: .combine)
        .accessibilityAction { router.open(.event(o.id)) }
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel((o.isStruck ? "取り消し、" : "") + (other ? "\(model.calendar(o.event.calendarId)?.name ?? "")の予定、" : "") + "\(o.title)、\(o.event.allDay ? "終日" : model.hm(o.start))")
    }

    /// 札の時刻。前の日から続く予定は、始まりではなく終わる時刻（「〜7:00」）を出す
    private func chipTime(_ o: EventOccurrence, on day: EpochMs) -> String {
        guard o.start < day else { return model.hm(o.start) }
        return o.end > model.time.addDays(day, 1) ? "続き" : "〜" + model.hm(o.end)
    }

    /// タスクの札（純正のリマインダーと同じ、丸と名前）
    private func taskChip(_ t: MTTask, at: EpochMs) -> some View {
        let tint = t.kind == .check ? Color.checkTask : Color.doTask
        return HStack(spacing: 3) {
            Image(systemName: t.isDone ? "checkmark.circle.fill" : "circle").font(.system(size: 7.5, weight: .bold)).foregroundStyle(tint)
            Text(t.displayTitle(beta: beta)).font(.system(size: 9.5, weight: .medium)).tracking(-0.2).lineLimit(1).truncationMode(.tail).strikethrough(t.isDone)
        }
        .foregroundStyle(t.isDone ? Color.secondary : Color.primary)
        .padding(.leading, 3).padding(.trailing, 2)
        .frame(maxWidth: .infinity, minHeight: 15, maxHeight: 15, alignment: .leading)
        .background(Capsule().fill(Color(.quaternarySystemFill)))
        .clipShape(Capsule())
        .contentShape(Rectangle())
        .chipTap { router.open(.task(t.id)) }
        .accessibilityElement(children: .combine)
        .accessibilityAction { router.open(.task(t.id)) }
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel("タスク、\(model.shownTitle(t))\(t.isDone ? "、済み" : "")")
    }
}

/// 月の表示の覚え書き（変えても画面を描き直さない入れ物）
final class MonthCache {
    var key = ""
    var months: [Int: [EpochMs: [MonthView.CellItem]]] = [:]
    /// 週の上端の位置（スクロールの中の座標）
    var weekTops: [String: CGFloat] = [:]
    var viewHeight: CGFloat = 0
    /// 「今日」などで最後に動かした回数（todayTick）と、その動きが終わるころの時刻
    var tick = 0
    var quietUntil = Date.distantPast
    /// ピンチを始めた週・指の位置・週の中の指の割合
    var pinchWeek: String?
    var pinchY: CGFloat = 0
    var pinchFraction: CGFloat = 0.5
}

/// 月ごとの見出しの位置（一番上に見えている月を求める）
private struct MonthTopKey: PreferenceKey {
    static let defaultValue: [Int: CGFloat] = [:]
    static func reduce(value: inout [Int: CGFloat], nextValue: () -> [Int: CGFloat]) { value.merge(nextValue(), uniquingKeysWith: { $1 }) }
}

/// 日を長押ししたときのプレビュー（その日の予定）
struct DayPreview: View {
    var day: EpochMs
    var events: [EventOccurrence]
    @Environment(AppModel.self) private var model
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(model.time.dayLabel(day)).font(.headline)
            if events.isEmpty { Text("予定はありません").foregroundStyle(.secondary) }
            ForEach(events.prefix(8), id: \.id) { o in
                HStack(spacing: 8) {
                    RoundedRectangle(cornerRadius: 2).fill(model.occurrenceColor(o)).frame(width: 4, height: 28)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(o.title).strikethrough(o.isStruck).font(.subheadline.weight(.medium)).lineLimit(1)
                        Text(o.event.allDay ? "終日" : "\(model.hm(o.start))〜\(model.hm(o.end))").font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    }
                }
            }
        }
        .padding(16)
        .frame(width: 280, alignment: .leading)
    }
}

// MARK: 複数の日にコピー

/// 予定を、選んだいくつもの日に同じ時刻でコピーする（繰り返しにせず、1つずつの予定として作る）
struct CopyToDaysSheet: View {
    /// その日の予定をまとめてコピーするとき
    var sourceDay: EpochMs?
    /// 1つの予定（回）をコピーするとき
    var occurrence: EventOccurrence?

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var dates: Set<DateComponents> = []
    @State private var chosen: Set<String> = []
    @State private var done = 0

    private var sources: [EventOccurrence] {
        if let occurrence { return [occurrence] }
        guard let d = sourceDay else { return [] }
        return model.visibleEvents(from: d, to: model.time.addDays(d, 1), includeStruck: true).filter { model.time.isSameDay($0.start, d) || $0.event.allDay }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(sources, id: \.id) { o in
                        Button {
                            if chosen.contains(o.id) { chosen.remove(o.id) } else { chosen.insert(o.id) }
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: chosen.contains(o.id) ? "checkmark.circle.fill" : "circle")
                                    .font(.title3).foregroundStyle(chosen.contains(o.id) ? Color.accentColor : .secondary)
                                RoundedRectangle(cornerRadius: 2).fill(model.occurrenceColor(o)).frame(width: 4, height: 30)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(o.title).strikethrough(o.isStruck).foregroundStyle(.primary)
                                    Text(o.event.allDay ? "終日" : "\(model.hm(o.start))〜\(model.hm(o.end))").font(.caption).foregroundStyle(.secondary).monospacedDigit()
                                }
                                Spacer()
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                } header: { Text("コピーする予定") }

                Section {
                    MultiDatePicker("コピー先の日", selection: $dates)
                        .tint(.accentColor)
                } header: {
                    Text("コピー先の日（いくつでも）")
                } footer: {
                    Text("同じ時刻で、選んだ日それぞれに新しい予定を作ります。間違えたときは iPhone を振ると元に戻せます。")
                }
            }
            .navigationTitle("複数の日にコピー")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("キャンセル") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("コピー") { copy() }.fontWeight(.semibold).disabled(dates.isEmpty || chosen.isEmpty)
                }
            }
            .safeAreaInset(edge: .top) {
                if !dates.isEmpty && !chosen.isEmpty {
                    GlassPill(text: "\(dates.count)日 × \(chosen.count)件 = \(dates.count * chosen.count)件を作ります", symbol: "doc.on.doc", tint: .accentColor)
                        .padding(.vertical, 4)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .animation(.snappy, value: dates.count * chosen.count)
            .onAppear { chosen = Set(sources.map(\.id)) }
            .sensoryFeedback(.success, trigger: done)
        }
        .presentationDetents([.large])
    }

    private func copy() {
        let targets = dates.compactMap { model.time.calendar.date(from: $0) }.map { model.time.startOfDay(model.time.ms($0)) }
        let picks = sources.filter { chosen.contains($0.id) }
        var made: [String] = []
        let ok = model.perform("\(targets.count * picks.count)件をコピーしました", undo: {
            for id in made { try model.repo.deleteEvent(id) }
        }) {
            for t in targets {
                for o in picks {
                    let shift = t - model.time.startOfDay(o.start)
                    var e = MTEvent.make(title: o.title, calendarId: o.event.calendarId, start: o.start + shift, end: o.end + shift, now: model.now, id: model.repo.newId())
                    e.notes = o.event.notes
                    e.extra = o.event.extraForCopy(total: max(1, Int((o.end - o.start) / MINUTE)), newId: model.repo.newId)
                    e.employerId = o.event.employerId
                    e.classInfo = o.event.classInfo
                    e.hideAfterEnd = o.event.hideAfterEnd
                    try model.repo.saveEvent(e, isNew: true)
                    made.append(e.id)
                }
            }
        }
        if ok { done += 1; dismiss() }
    }
}


/// 月の表示の札を押したとき：ボタンにして、日のタップより先に受け取り、予定・タスクの詳細を開く。
/// スクロールの邪魔をしない（ボタンはスクロールと取り合わない）。押している間はうすく
private struct ChipPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.5 : 1)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

extension View {
    fileprivate func chipTap(_ action: @escaping () -> Void) -> some View {
        Button {
            guard Date().timeIntervalSince(TapGuard.lastScroll) >= TapGuard.quiet else { return }
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            action()
        } label: { self }
        .buttonStyle(ChipPressStyle())
    }
}

/// 1か月分の入れ物。鍵が同じ間は、中身を作り直さない（月の境目を越えるたびに全部の月のマスを描き直さない）
private struct StillMonth<Content: View>: View, Equatable {
    var key: String
    @ViewBuilder var content: () -> Content
    static func == (a: Self, b: Self) -> Bool { a.key == b.key }
    var body: some View { content() }
}
