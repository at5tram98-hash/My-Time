import SwiftUI
import MyTimeCore

/// カレンダー。上にガラスの「日・週・月・一覧」と週の帯、下にそれぞれの表示。
/// 日：今日の画面と同じ時刻軸（予定が主、右にタスクの細いレーン）／週：日ごとの列を左右になぞって1週間／
/// 月：純正カレンダーと同じ操作の月表示／一覧：30日分
struct CalendarScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.myTimeBeta) private var beta
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var jump: CalendarTimeJump?
    @State private var selected = Date()
    @AppStorage("calendarMode") private var mode = "day"
    @State private var swipeEdge: Edge = .trailing
    @State private var todayTick = 0
    /// 月から日へ広がるときの起点（タップした位置）
    @State private var zoomAnchor: UnitPoint = .center
    /// 外へ（日→週→月→年）動いているときは true。表示の入れ替わり方（縮む・広がる）を決める
    @State private var zoomingOut = false

    /// 月の表示で、いま画面の一番上に見えている月（大きな見出しに出す）
    @State private var visibleMonth = Date()
    /// 年の表示（純正カレンダーの「< 2026年」）
    @State private var showYear = false
    @State private var searching = false
    /// 日付を指定して移動するシート
    @State private var pickingDate = false
    @State private var showCalendars = false
    @AppStorage("calendar.showTodayFocus") private var showTodayFocus = true
    @AppStorage("today.showTomorrow") private var showPlan = false
    @State private var editingPlan: PlanItem?
    @State private var planNotice = false
    /// 月の表示の密度（純正の「コンパクト・スタック・詳細」）。月の表示の行の高さと同じ値
    @AppStorage("calendar.monthRowHeight2") private var monthRow: Double = 128
    @Namespace private var zoom

    var body: some View {
        NavigationStack {
            let day = model.time.startOfDay(model.time.ms(selected))
            let morning = beta && mode == "day" ? model.calendarMorning(on: day) : nil
            TimelineView(.periodic(from: .now, by: 15)) { ctx in
                let now = model.time.ms(ctx.date)
                VStack(spacing: 6) {
                    // 日・週・月・一覧の切り替えは右上のボタンへ（純正と同じく、画面の上を空ける）
                    // 見出しの行：左に月（日の表示は日付）、右に日・週・月の切り替え（純正と同じく1回で切り替える）
                    // 月の表示だけ、純正と同じ大きな月の名前（日・週は、日付をナビゲーションバーの真ん中に出す）
                    if !beta && !showYear && mode == "month" {
                        monthTitle
                            .transition(.opacity)
                    }
                    if !beta && mode == "day" && !showYear {
                        // 純正と同じ上の形：週の帯 → 日付の行 → 今日なら「いま・次」の1行
                        CalendarDayHeader(selected: Binding(get: { selected }, set: { go(to: $0) }), now: now, showToday: showTodayFocus)
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }
                    if !beta && mode == "list" && !showYear {
                        WeekStrip(selected: $selected, compact: true)
                            .padding(.horizontal)
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }
                    if mode == "day" && !showYear {
                        // 終日の予定はベータ以外では日の中身と一緒にすべらせる（上の高さを変えない）
                        if beta { allDayChips(day) }
                        if beta, let morning {
                            BetaCalendarDayControls(day: day, now: now, entry: morning, selected: $selected,
                                                    showActions: showTodayFocus) { at in
                                let components = model.time.calendar.dateComponents([.hour, .minute], from: model.time.date(at))
                                jump = CalendarTimeJump(minute: (components.hour ?? 0) * 60 + (components.minute ?? 0))
                            }
                            .transition(.betaReveal)
                        }
                    }
                    Group {
                        if showYear {
                            YearView(year: model.time.calendar.component(.year, from: visibleMonth), now: now) { m in
                                // 今月を選んだら今日の週へ（今日の場所をとらえる）
                                let isThisMonth = model.time.calendar.isDate(m, equalTo: Date(), toGranularity: .month)
                                visibleMonth = isThisMonth ? Date() : m
                                selected = isThisMonth ? Date() : m
                                steer(.spring(response: 0.45, dampingFraction: 0.86)) { showYear = false }
                            }
                            .transition(beta ? .asymmetric(insertion: .scale(scale: 1.15).combined(with: .opacity), removal: .scale(scale: 1.15).combined(with: .opacity)) : zoomTransition(level: 3))
                        } else {
                            switch mode {
                            case "week":
                                WeekTimeline(selected: $selected, now: now) { d in open(d, from: .center) }
                                    .transition(beta ? .opacity : zoomTransition(level: 1))
                            case "month":
                                MonthView(selected: $selected, todayTick: todayTick, visibleMonth: $visibleMonth) { d, p in open(d, from: p) }
                                    // 日へ行くとき：月はタップした所へ吸い込まれるように拡大して消える
                                    .transition(beta ? .opacity : zoomingOut ? zoomTransition(level: 2) : .asymmetric(insertion: .scale(scale: 0.92).combined(with: .opacity), removal: .scale(scale: 2.2, anchor: zoomAnchor).combined(with: .opacity)))
                            case "list":
                                AgendaList(from: day, days: 30, now: now, selected: day, hideEmpty: true) { selected = model.time.date($0) }
                            default:
                                dayView(day: day, now: now, morning: morning)
                                    // 月から来たとき：タップした日の位置から「ひゅっ」と広がる。週へ出るときは奥へ縮む
                                    .transition(beta ? .betaReveal : zoomingOut ? zoomTransition(level: 0) : .asymmetric(insertion: .scale(scale: 0.08, anchor: zoomAnchor).combined(with: .opacity), removal: .scale(scale: 0.9).combined(with: .opacity)))
                            }
                        }
                    }
                    .frame(maxHeight: .infinity)
                }
                .padding(.top, 2)
            }
            .background(Color(.systemBackground))
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            // 左下に「今日」、右下にカレンダーと未割当（純正と同じ位置。タブバーが隠れると一緒に下へ）
            .overlay(alignment: .bottom) { if !beta { bottomControls(day).followsTabBar() } }
            .sheet(isPresented: $showCalendars) { CalendarsSheet().environment(model) }
            .toolbar {
                // 左上：戻る（年・月）と「今日」（下に浮かべず、バーの空いている所に）
                if beta {
                    ToolbarItem(placement: .principal) { betaDateControl(day) }
                } else {
                    // 左上「< 11月」：押すたびに 日 → 週 → 月 → 年 と外へ（真ん中には何も出さない）
                    ToolbarItem(placement: .topBarLeading) { backButton }
                }
                ToolbarItem(placement: .topBarLeading) {
                    if beta && !isShowingToday(day) {
                        Button { goToday() } label: {
                            Text("今日").font(.body.weight(.semibold)).foregroundStyle(Color.red)
                        }
                        .accessibilityLabel("今日へ移動")
                        .transition(.opacity)
                    }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if !beta {
                        modeMenu
                        // 誰の予定を出すか・ほかの人の予定の見せ方（「…」に詰め込まず1つ独立）
                        if model.calendars.count > 1 { PeopleMenu() }
                    }
                    Button { searching = true } label: { Image(systemName: "magnifyingglass") }
                        .accessibilityLabel("検索")
                }
                MainToolbar(addKind: .event)
            }
            .sheet(isPresented: $searching) { CalendarSearchView().environment(model).environment(router) }
            .sheet(isPresented: $pickingDate) {
                JumpToDateSheet(initial: selected) { d in
                    aim(at: d)
                    steer(Motion.sheet) {
                        showYear = false
                        selected = d
                        visibleMonth = d
                        todayTick += 1
                    }
                }
                .environment(model)
            }
            .sheet(item: $editingPlan) { item in
                let day = model.time.startOfDay(item.start)
                let plan = model.dayPlan(day) ?? DayPlan()
                PlanItemEditor(item: item, isNew: !plan.items.contains { $0.id == item.id }, locked: plan.isApproved) { result in
                    var p = plan
                    p.items.removeAll { $0.id == item.id }
                    if let result { p.items.append(result) }
                    p.items.sort { $0.start < $1.start }
                    model.saveDayPlan(day, p.isEmpty ? nil : p)
                }.environment(model)
            }
            .alert("この日の計画は承認済みです", isPresented: $planNotice) {
                Button("OK", role: .cancel) {}
            } message: { Text("追加する内容は、予定・タスクのレーンに入れられます。") }
            .onChange(of: router.calendarDayRequest, initial: true) { _, requested in
                guard let requested else { return }
                // タスクから「カレンダーで見る」：その時刻まで送る
                let time = router.calendarTimeRequest
                router.calendarDayRequest = nil
                router.calendarTimeRequest = nil
                aim(at: model.time.date(requested))
                steer(.spring(response: 0.45, dampingFraction: 0.86)) {
                    selected = model.time.date(requested)
                    showYear = false; mode = "day"
                    todayTick += 1
                    // 日と同じ描画で渡す（先に渡すと、消えていく前の日の方が動いてしまう）
                    if let time { jump = CalendarTimeJump(minute: max(0, model.time.minutesOfDay(time) - 30)) }
                }
                if time != nil {
                    // 1回送ったら忘れる（あとで日をめくったときに、毎回その時刻へ飛ばないように）
                    if !beta { DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { jump = nil } }
                }
            }
            .onChange(of: router.calendarAgendaRequest, initial: true) { _, request in
                guard beta, request > 0 else { return }
                showYear = false
                mode = "list"
                router.calendarAgendaRequest = 0
            }
            .sensoryFeedback(.selection, trigger: mode)
            .sensoryFeedback(.impact(weight: .light), trigger: showYear)
            // 開いたまま日付が変わったら、昨日（それまでの今日）を見ていた表示を新しい今日へ送る
            .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: RunLoop.main)) { _ in
                let today = model.time.startOfDay(model.time.ms(Date()))
                let shown = model.time.startOfDay(model.time.ms(selected))
                guard shown == model.time.addDays(today, -1) else { return }
                aim(at: Date())
                DispatchQueue.main.async {
                    withAnimation(reduceMotion ? nil : Motion.sheet) {
                        selected = Date()
                        if model.time.calendar.isDate(visibleMonth, equalTo: model.time.date(shown), toGranularity: .month) { visibleMonth = Date() }
                        todayTick += 1
                    }
                }
            }
        }
    }

    private func betaDateControl(_ day: EpochMs) -> some View {
        let date = model.time.date(day)
        let label: String
        if showYear {
            label = visibleMonth.formatted(.dateTime.year())
        } else {
            switch mode {
            case "month": label = visibleMonth.formatted(.dateTime.month(.wide))
            case "week": label = date.formatted(.dateTime.month().day()) + "の週"
            case "list": label = "予定一覧"
            default: label = model.time.isSameDay(day, model.now) ? "今日" : date.formatted(.dateTime.month().day())
            }
        }
        let icon = switch mode {
        case "week": "calendar.badge.clock"
        case "month": "calendar"
        case "list": "list.bullet"
        default: "calendar.day.timeline.left"
        }
        return Button {
            withAnimation(reduceMotion ? nil : .smooth(duration: 0.3)) {
                if showYear { showYear = false; return }
                switch mode {
                case "day": mode = "week"
                case "week":
                    visibleMonth = selected
                    mode = "month"
                case "month":
                    if !model.time.calendar.isDate(selected, equalTo: visibleMonth, toGranularity: .month) {
                        selected = model.time.calendar.dateInterval(of: .month, for: visibleMonth)?.start ?? visibleMonth
                    }
                    mode = "day"
                default: mode = "day"
                }
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: icon).imageScale(.small).contentTransition(.symbolEffect(.replace))
                Text(label).fontWeight(.semibold).contentTransition(.numericText())
                    .lineLimit(1).minimumScaleFactor(0.75)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(BetaPressStyle())
        .accessibilityIdentifier("beta.calendar.dateControl")
        .accessibilityLabel(label)
        .accessibilityValue(showYear ? "年の表示" : mode == "week" ? "週の表示" : mode == "month" ? "月の表示" : mode == "list" ? "一覧表示" : "日の表示")
        .accessibilityHint("押すたびに日、週、月の表示が切り替わります")
        .contextMenu {
            Button("今日へ移動", systemImage: "calendar.badge.clock") { goToday() }
            Button("日付を指定して移動", systemImage: "arrowshape.turn.up.right") { pickingDate = true }
            Button("年の表示", systemImage: "calendar") {
                visibleMonth = mode == "month" ? visibleMonth : selected
                mode = "month"
                withAnimation(reduceMotion ? nil : .smooth(duration: 0.26)) { showYear = true }
            }
        }
        .betaAnimation(value: label)
    }

    /// 今日のカード（今日の画面のカードと同じ。上下に重ねず1枚だけ）
    private func todayCard(now: EpochMs) -> some View {
        let d0 = model.time.startOfDay(now)
        let events = model.myEvents(from: d0, to: model.time.addDays(d0, 2))
        let next = nextAction(events: events, tasks: model.tasks, now: now, time: model.time)
        return NowCard(next: next, now: now, occurrences: events)
    }

    /// 月の表示の上の大きな月の名前（今月は赤。押すと今月へ）
    private var monthTitle: some View {
        let isNow = model.time.calendar.isDate(visibleMonth, equalTo: Date(), toGranularity: .month)
        return HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(visibleMonth.formatted(.dateTime.month(.wide)))
                .font(.system(size: 28, weight: .bold))
                .foregroundStyle(isNow ? Color.red : Color.primary)
                .contentTransition(.numericText())
                .onTapGesture { if !isNow { goToday() } }
            if !model.time.calendar.isDate(visibleMonth, equalTo: Date(), toGranularity: .year) {
                Text(visibleMonth.formatted(.dateTime.year())).font(.headline).foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(.horizontal, 16)
        .frame(height: 38)
        .animation(reduceMotion ? nil : .snappy, value: visibleMonth)
        .accessibilityAddTraits(.isHeader)
    }

    /// ナビゲーションバーの真ん中の日付。押すたびに 日 → 週 → 月 と切り替わる（長押しで今日・年・リスト）
    @ViewBuilder
    private func titleControl(_ day: EpochMs) -> some View {
        if mode != "month" && !showYear {
            let date = model.time.date(day)
            let isToday = model.time.isSameDay(day, model.now)
            // 左上の戻るボタンに月が出るので、ここは短く（「29日（日）」）
            let label: String = mode == "week" ? date.formatted(.dateTime.month(.wide)) + "の週"
                : mode == "list" ? "一覧"
                : date.formatted(.dateTime.day()) + "（" + date.formatted(.dateTime.weekday(.abbreviated)) + "）"
            Button {
                withAnimation(reduceMotion ? nil : Motion.sheet) {
                    switch mode {
                    case "day": mode = "week"
                    case "week": visibleMonth = selected; mode = "month"
                    default: mode = "day"
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(label).font(.headline).monospacedDigit()
                        .foregroundStyle(mode == "day" && isToday ? Color.red : Color.primary)
                        .contentTransition(.numericText())
                        .lineLimit(1).minimumScaleFactor(0.8)
                    Image(systemName: "chevron.down").font(.caption2.weight(.bold)).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 8).frame(minHeight: 36)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .animation(reduceMotion ? nil : .snappy, value: day)
            .accessibilityLabel(mode == "day" ? date.formatted(.dateTime.month().day().weekday(.wide)) : label)
            .accessibilityValue(mode == "week" ? "週の表示" : mode == "list" ? "一覧" : "日の表示")
            .accessibilityHint("押すたびに日、週、月の表示が切り替わります")
            .contextMenu {
                Button("今日", systemImage: "calendar.badge.clock") { goToday() }
                Button("日", systemImage: "calendar.day.timeline.left") { withAnimation(Motion.sheet) { mode = "day" } }
                Button("週", systemImage: "calendar.badge.clock") { withAnimation(Motion.sheet) { mode = "week" } }
                Button("月", systemImage: "calendar") { visibleMonth = selected; withAnimation(Motion.sheet) { mode = "month" } }
                Button("リスト", systemImage: "list.bullet") { withAnimation(Motion.sheet) { mode = "list" } }
            }
        }
    }

    /// 見出しの行。月：大きな月の名前（今月は赤）／週：月の名前／日：2026年11月21日・土曜日。右に日・週・月の切り替え
    private func headerRow(day: EpochMs) -> some View {
        let isNow = model.time.calendar.isDate(visibleMonth, equalTo: Date(), toGranularity: .month)
        let stack = beta && dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 8))
        return stack {
            Group {
                switch mode {
                case "month":
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        // 月の名前を押すと今月（今日の週）へ戻る
                        Text(visibleMonth.formatted(.dateTime.month(.wide)))
                            .onTapGesture { if !isNow { goToday() } }
                            .font(.system(size: 28, weight: .bold))
                            .foregroundStyle(isNow ? Color.red : Color.primary)
                            .contentTransition(.numericText())
                        if !model.time.calendar.isDate(visibleMonth, equalTo: Date(), toGranularity: .year) {
                            Text(visibleMonth.formatted(.dateTime.year())).font(.headline).foregroundStyle(.secondary)
                        }
                    }
                case "week":
                    Text(selected.formatted(.dateTime.year().month(.wide)))
                        .font(.title3.weight(.bold))
                default:
                    Text(model.time.date(day).formatted(.dateTime.month().day()) + " " + model.time.date(day).formatted(.dateTime.weekday(.wide)))
                        .font(.title3.weight(.bold))
                        .foregroundStyle(model.time.isSameDay(day, model.now) ? Color.red : Color.primary)
                        .contentTransition(.numericText())
                }
            }
            .lineLimit(beta && dynamicTypeSize.isAccessibilitySize ? 2 : 1)
            .minimumScaleFactor(0.8)
            if !beta || !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 8) }
            ModeSwitch(mode: Binding(get: { mode }, set: { v in
                showYear = false
                if v == "month" { visibleMonth = selected }
                withAnimation(reduceMotion ? nil : Motion.sheet) { mode = v }
            }))
        }
        .padding(.horizontal, 16)
        .frame(height: beta ? nil : 38)
        .frame(minHeight: beta ? 44 : nil)
        .animation(reduceMotion ? nil : .snappy, value: visibleMonth)
        .animation(reduceMotion ? nil : .snappy, value: day)
        .accessibilityAddTraits(.isHeader)
    }

    /// 左上の戻るボタン。押すたびに外へ：日 →（< 11月）週 →（< 11月）月 →（< 2026年）年。
    /// 文字は数字だけ入れ替わり、表示は手前のものが奥へ縮み、次のものが外から寄ってくる
    @ViewBuilder
    private var backButton: some View {
        if !showYear {
            let label = mode == "month" ? visibleMonth.formatted(.dateTime.year()) : selected.formatted(.dateTime.month(.wide))
            Button { zoomOut() } label: {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.left").font(.body.weight(.semibold))
                        .symbolEffect(.bounce, value: mode + (showYear ? "y" : ""))
                    Text(label).font(.body.weight(.medium)).monospacedDigit()
                        .contentTransition(.numericText(countsDown: true))
                }
                .padding(.horizontal, 4)
                .animation(reduceMotion ? nil : .snappy, value: label)
            }
            .accessibilityLabel(mode == "day" ? "週の表示へ" : mode == "month" ? "年の表示へ" : "月の表示へ")
            .accessibilityValue(label)
            .contextMenu {
                Button("今日", systemImage: "calendar.badge.clock") { goToday() }
                Button("日", systemImage: "calendar.day.timeline.left") { switchMode("day") }
                Button("週", systemImage: "calendar.badge.clock") { switchMode("week") }
                Button("月", systemImage: "calendar") { switchMode("month") }
                Button("年", systemImage: "square.grid.3x3") { switchMode("year") }
            }
        }
    }

    /// 1つ外の表示へ（日→週→月→年）
    private func zoomOut() {
        let next: String = showYear ? "year" : mode == "day" ? "week" : mode == "week" || mode == "list" ? "month" : "year"
        switchMode(next)
    }

    /// 表示を切り替える。外へ行くか内へ行くかで、縮む・広がるの向きを変える
    private func switchMode(_ target: String) {
        let order = ["day": 0, "list": 0, "week": 1, "month": 2, "year": 3]
        let from = showYear ? 3 : order[mode] ?? 0
        let to = order[target] ?? 0
        guard from != to || (target != mode && target != "year") else { return }
        zoomingOut = to > from
        zoomAnchor = .center
        // 表示を変えたら、畳んだ Smart HDR とタブバーを戻す
        router.calendarHeaderFolded = false
        if router.tabBarHidden { withAnimation(DockTabBar.motion) { router.tabBarHidden = false } }
        // 表示を切り替えるときは、いつも今日の場所をとらえる（年・月・週・日のどれでも今日が見える）
        selected = Date()
        visibleMonth = Date()
        // 向きを先に描き直してから動かす（消える側の動きも新しい向きにするため）
        DispatchQueue.main.async {
            withAnimation(reduceMotion ? nil : .spring(response: 0.46, dampingFraction: 0.88)) {
                if target == "year" {
                    if mode != "month" { mode = "month" }
                    showYear = true
                } else {
                    showYear = false
                    mode = target
                }
            }
        }
    }

    /// 日（0）・週（1）・月（2）・年（3）の入れ替わり。外へ：手前が奥へ縮んで消え、次が少し大きい所から寄る。内へ：その逆
    private func zoomTransition(level: Int) -> AnyTransition {
        if reduceMotion { return .opacity }
        return zoomingOut
            ? .asymmetric(insertion: .scale(scale: 1.08).combined(with: .opacity), removal: .scale(scale: 0.88).combined(with: .opacity))
            : .asymmetric(insertion: .scale(scale: 0.88).combined(with: .opacity), removal: .scale(scale: 1.08).combined(with: .opacity))
    }

    /// 下に浮かぶ操作：左「今日」（今日を見ていないときだけ）、右「カレンダー」「未割当」
    private func bottomControls(_ day: EpochMs) -> some View {
        HStack(alignment: .bottom) {
            if !isShowingToday(day) {
                Button { goToday() } label: {
                    Text("今日").font(.body.weight(.semibold))
                        .padding(.horizontal, 20).frame(height: 46)
                        .glass(Capsule(), interactive: true)
                }
                .buttonStyle(PressableStyle())
                .popIn(delay: 0.05)
                .transition(.scale(scale: 0.7, anchor: .bottomLeading).combined(with: .opacity))
                .accessibilityLabel("今日へ移動")
            }
            Spacer(minLength: 0)
            HStack(spacing: 0) {
                // アシスタント：「明日10時からゼミ」と書くだけで入る
                Button { router.open(.quickAdd) } label: {
                    Image(systemName: "sparkles").font(.title3.weight(.semibold))
                        .foregroundStyle(LinearGradient(colors: [Color(hex: "#6E5BF0"), Color(hex: "#3D8BFF")], startPoint: .topLeading, endPoint: .bottomTrailing))
                        .frame(width: 50, height: 46)
                }
                .accessibilityLabel("アシスタント")
                .accessibilityIdentifier("calendar.assistant")
                Button { showCalendars = true } label: {
                    Image(systemName: "calendar").font(.title3).frame(width: 50, height: 46)
                }
                .accessibilityLabel("カレンダー")
                Button { router.open(.inbox) } label: {
                    Image(systemName: "tray").font(.title3).frame(width: 50, height: 46)
                        .overlay(alignment: .topTrailing) {
                            if !model.inbox.isEmpty {
                                Text("\(min(99, model.inbox.count))").font(.caption2.weight(.bold)).foregroundStyle(.white)
                                    .padding(.horizontal, 4).frame(minWidth: 16, minHeight: 16)
                                    .background(Capsule().fill(Color.red)).offset(x: -6, y: 6)
                                    .contentTransition(.numericText())
                                    // 数が変わったら、小さくはねる
                                    .keyframeAnimator(initialValue: 1.0, trigger: model.inbox.count) { v, s in v.scaleEffect(s) } keyframes: { _ in
                                        SpringKeyframe(1.35, duration: 0.15); SpringKeyframe(1.0, duration: 0.3)
                                    }
                            }
                        }
                }
                .accessibilityLabel("未割当のタスク \(model.inbox.count)件")
            }
            .foregroundStyle(.primary)
            .glass(Capsule(), interactive: true)
        }
        .padding(.horizontal, 16).padding(.bottom, 10)
        .animation(reduceMotion ? nil : .spring(response: 0.38, dampingFraction: 0.8), value: isShowingToday(day))
    }

    /// 「…」のメニュー：表示（日・週・月・リスト）、月の密度（月のときだけ）、カレンダーと未割当。
    /// 細かい表示の設定は「その他 › 表示と動き」へ（メニューを短く）
    private var modeMenu: some View {
        Menu {
            Section {
                modeButton("日", "calendar.day.timeline.left", "day")
                modeButton("週", "calendar.badge.clock", "week")
                modeButton("月", "calendar", "month")
                modeButton("リスト", "list.bullet", "list")
                if !beta { modeButton("年", "square.grid.3x3", "year") }
            }
            Section {
                Button("日付を指定して移動", systemImage: "arrowshape.turn.up.right") { pickingDate = true }
            }
            if mode == "month" {
                Section("月の表示") {
                    densityButton("コンパクト", "rectangle.compress.vertical", 56)
                    densityButton("スタック", "rectangle.split.1x2", 96)
                    densityButton("詳細", "rectangle.grid.1x2", 128)
                }
            }
        } label: {
            Image(systemName: "list.bullet.below.rectangle")
        }
        .accessibilityLabel("表示の切り替え")
    }

    /// 月の表示で、その密度にする（今の表示が月でなければ月へ）
    private func densityButton(_ title: String, _ symbol: String, _ h: Double) -> some View {
        let on = mode == "month" && abs(monthRow - h) < 20 || (h == 128 && mode == "month" && monthRow > 148)
        return Button {
            showYear = false
            withAnimation(reduceMotion ? nil : .spring(response: 0.4, dampingFraction: 0.86)) { mode = "month"; monthRow = h }
        } label: {
            Label(title, systemImage: on ? "checkmark" : symbol)
        }
    }

    private func modeButton(_ title: String, _ symbol: String, _ m: String) -> some View {
        Button {
            if beta {
                showYear = false
                if m == "month" { visibleMonth = selected }
                withAnimation(reduceMotion ? nil : Motion.sheet) { mode = m }
            } else { switchMode(m) }
        } label: {
            Label(title, systemImage: (m == "year" ? showYear : mode == m && !showYear) ? "checkmark" : symbol)
        }
    }

    private func isShowingToday(_ day: EpochMs) -> Bool {
        if showYear { return false }
        if mode == "month" { return model.time.calendar.isDate(visibleMonth, equalTo: Date(), toGranularity: .month) }
        return model.time.isSameDay(day, model.now)
    }

    private func goToday() {
        router.calendarHeaderFolded = false
        aim(at: Date())
        steer(Motion.sheet) {
            showYear = false
            selected = Date()
            visibleMonth = Date()
            todayTick += 1
        }
    }

    /// 内へ動く表示の切り替え。向きと起点を先に描き直してから動かす（消える側の動きも新しい向きにするため）
    private func steer(from anchor: UnitPoint = .center, _ animation: Animation, _ change: @escaping () -> Void) {
        zoomingOut = false
        zoomAnchor = anchor
        DispatchQueue.main.async { withAnimation(reduceMotion ? nil : animation) { change() } }
    }

    /// 日をめくる向きを、いまの日との前後で決める（先の日は右から、前の日は左から入る）
    private func aim(at date: Date) {
        let from = model.time.startOfDay(model.time.ms(selected)), to = model.time.startOfDay(model.time.ms(date))
        if from != to { swipeEdge = to < from ? .leading : .trailing }
    }

    /// 日の表示で別の日へ（週の帯・左右のスワイプ）
    private func go(to date: Date) {
        aim(at: date)
        DispatchQueue.main.async { withAnimation(reduceMotion ? nil : Motion.sheet) { selected = date } }
    }

    private func title(_ day: EpochMs) -> String {
        switch mode {
        case "month": return "カレンダー"
        case "week":
            // 純正と同じく、週の表示の見出しは月の名前だけ
            return model.time.date(day).formatted(.dateTime.month(.wide))
        default: return model.dayTitle(day)
        }
    }

    /// 週・月から日の表示へ（月からは、タップした所から広がる）
    private func open(_ d: EpochMs, from anchor: UnitPoint) {
        selected = model.time.date(d)
        steer(from: anchor, beta ? .smooth(duration: 0.25) : .spring(response: 0.48, dampingFraction: 0.82)) { mode = "day" }
    }

    /// 終日の予定（ガラスの札）
    @ViewBuilder
    private func allDayChips(_ day: EpochMs) -> some View {
        let allDay = model.visibleEvents(from: day, to: model.time.addDays(day, 1), includeStruck: true).filter { $0.event.allDay }
        if !allDay.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                GlassGroup(spacing: 6) {
                    HStack(spacing: 6) {
                        ForEach(allDay.prefix(allDay.count > 2 ? 1 : 2)) { o in
                            Button { router.open(.event(o.id)) } label: {
                                HStack(spacing: 5) {
                                    // 自分の予定は色の点、ほかの人の予定は人のしるし（一覧とそろえる）
                                    if o.isStruck || !model.isOtherPerson(o.event.calendarId) { Circle().fill(model.occurrenceColor(o)).frame(width: 8, height: 8) }
                                    else { PersonAvatar(calendar: model.calendar(o.event.calendarId), size: 14) }
                                    Text(o.title).strikethrough(o.isStruck).font(.caption.weight(.semibold)).lineLimit(beta ? 2 : 1)
                                        .frame(maxWidth: beta ? 175 : nil, alignment: .leading)
                                }
                                .foregroundStyle(.primary)
                                .padding(.horizontal, 10).padding(.vertical, 6)
                                .frame(minHeight: beta ? 38 : nil)
                                .glass(Capsule(), interactive: true)
                            }
                            .buttonStyle(.plain)
                        }
                        // 4件以上は「ほか N件」にまとめる（時刻のある予定の場所を取らない）
                        if allDay.count > 2 {
                            Menu {
                                ForEach(allDay.dropFirst(1)) { o in
                                    Button(o.title) { router.open(.event(o.id)) }
                                }
                            } label: {
                                Text("ほか\(allDay.count - 1)件").font(.caption.weight(.semibold))
                                    .padding(.horizontal, 10).padding(.vertical, 6)
                                    .glass(Capsule(), interactive: true)
                            }
                            .accessibilityLabel("終日の予定 ほか\(allDay.count - 1)件")
                        }
                    }
                }
                .padding(.horizontal)
            }
        }
    }

    /// 日の表示：予定が主、右にタスクの細いレーン（今日の画面より細く）
    private func dayView(day: EpochMs, now: EpochMs, morning: MorningCalendarEntry?) -> some View {
        let occ = model.visibleEvents(from: model.time.addDays(day, -1), to: model.time.addDays(day, 2), includeStruck: true)
        let focus = model.settings.laneFocus
        let fraction: CGFloat = focus == "detail" ? 0.34 : focus == "both" ? 0.52 : beta ? 0.64 : 0.7
        let plan = model.dayPlan(day)
        // 純正と同じく、見出しの行（予定・タスク）は出さずに時間軸を広く
        let isToday = model.time.isSameDay(day, now)
        return VStack(spacing: 0) {
            // 上の見出しの下に線があるので、ここでは重ねない
            if beta { Divider() }
            // 日ごとに変わるもの（終日・Smart HDR・時間軸）はまとめて1枚としてすべらせる。上の週の帯は動かさない
            VStack(spacing: 0) {
            if !beta {
                allDayChips(day).padding(.top, 6)
                if isToday && showTodayFocus {
                    SmartHDR(now: now, folded: router.calendarHeaderFolded)
                        .padding(.horizontal, 12).padding(.top, 8).padding(.bottom, 8)
                }
            }
            DayTimeline(day: day, now: now, events: occ, tasks: model.tasks, mainFraction: fraction,
                        tomorrowFraction: showPlan ? 0.24 : nil,
                        calendarJump: jump,
                        betaMorning: morning,
                        onPlanCreate: { s, e in
                            if plan?.isApproved == true { planNotice = true }
                            else { editingPlan = PlanItem(id: model.repo.newId(), kind: .task, title: "", start: s, end: e) }
                        }, onPlanTap: { id in editingPlan = plan?.items.first { $0.id == id } }, onSwipeDay: { n in
                go(to: model.time.calendar.date(byAdding: .day, value: n < 0 ? 1 : -1, to: selected) ?? selected)
            })
            }
            .animation(reduceMotion ? nil : .spring(response: 0.45, dampingFraction: 0.88), value: router.calendarHeaderFolded)
            .id(day)
            .transition(reduceMotion ? .opacity : beta ? .betaReveal : .push(from: swipeEdge))
        }
    }
}

struct AgendaList: View {
    @Environment(\.myTimeBeta) private var beta
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    let from: EpochMs
    let days: Int
    let now: EpochMs
    let selected: EpochMs
    var hideEmpty = false
    let select: (EpochMs) -> Void
    /// 下の「さらに先を表示」で足した日数
    @State private var more = 0

    private enum Item: Identifiable {
        case event(EventOccurrence), task(MTTask, EpochMs), due(MTTask, EpochMs), others([EventOccurrence])
        var id: String {
            switch self {
            case .others(let l): return "o:\(l.first?.id ?? "")"
            case .event(let o): return "e:\(o.id)"
            case .task(let t, _): return "t:\(t.id)"
            case .due(let t, _): return "d:\(t.id)"
            }
        }
        var at: EpochMs {
            switch self {
            case .event(let o): return o.event.allDay ? o.start - 1 : o.start
            case .task(_, let a), .due(_, let a): return a
            case .others: return .max
            }
        }
    }

    var body: some View {
        let total = days + more
        let to = model.time.addDays(from, total)
        let occ = model.visibleEvents(from: from, to: to, includeStruck: true)
        let dayList = (0..<total).map { model.time.addDays(from, $0) }
        let allEmpty = hideEmpty && dayList.allSatisfy { items(on: $0, occ: occ).isEmpty }
        ScrollViewReader { proxy in
            List {
                // 空の日を隠していて、どの日にも何もないとき：何もない画面にしない
                if allEmpty {
                    ContentUnavailableView {
                        Label("予定はありません", systemImage: "calendar")
                    } description: {
                        Text("\(model.time.dayLabel(from))〜\(model.time.dayLabel(model.time.addDays(to, -1)))\n（\(total)日間）")
                    } actions: {
                        let st = model.defaultStart(on: from)
                        Button("予定を追加") { router.open(.editor(EditorSeed(kind: .event, start: st, end: st + HOUR))) }
                            .buttonStyle(.borderedProminent)
                    }
                    .listRowBackground(Color.clear)
                }
                ForEach(dayList, id: \.self) { d in
                    let items = items(on: d, occ: occ)
                    if !(hideEmpty && items.isEmpty) {
                        Section {
                            if items.isEmpty {
                                // 空の日：その日に予定を追加できる
                                // 今日なら次のちょうどの時刻から、それ以外の日は9時から
                                let st = model.defaultStart(on: d)
                                Button { router.open(.editor(EditorSeed(kind: .event, start: st, end: st + HOUR))) } label: {
                                    HStack {
                                        Text("予定はありません").foregroundStyle(.tertiary)
                                        Spacer()
                                        Label("追加", systemImage: "plus").font(.subheadline.weight(.semibold))
                                    }
                                    .font(.subheadline)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("\(model.time.dayLabel(d))に予定を追加")
                            }
                            ForEach(items) { row($0) }.tint(.primary)
                        } header: {
                            Button { select(d) } label: {
                                HStack {
                                    // 純正の一覧と同じ見出し：今日は赤
                                    Text(model.time.dayLabel(d)).font(.subheadline.weight(.semibold))
                                        .foregroundStyle(model.time.isSameDay(d, now) ? Color.red : .primary)
                                    if model.time.isSameDay(d, now) { Text("今日").font(.caption.weight(.bold)).foregroundStyle(Color.red) }
                                    else if model.time.isSameDay(d, model.time.addDays(model.time.startOfDay(now), 1)) { Text("明日").font(.caption.weight(.bold)).foregroundStyle(.secondary) }
                                }
                            }
                            .buttonStyle(.plain)
                        }
                        .id(d)
                    }
                }
                // さらに先を表示（30日ずつ。最大1年）
                if total < 365 {
                    Section {
                        Button {
                            withAnimation(.snappy) { more += 30 }
                        } label: {
                            Label("さらに30日先まで表示", systemImage: "chevron.down.circle")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity)
                        }
                    } footer: {
                        Text("\(model.time.dayLabel(model.time.addDays(to, -1)))まで表示しています").frame(maxWidth: .infinity)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .dockTabBarOnScroll()
            .refreshable { await model.refreshAll() }
            .onAppear { proxy.scrollTo(selected, anchor: .top) }
        }
    }

    private func items(on d: EpochMs, occ: [EventOccurrence]) -> [Item] {
        let d1 = model.time.addDays(d, 1)
        let dayOcc = occ.filter { $0.start < d1 && $0.end > d && ($0.event.allDay || model.time.isSameDay($0.start, d) || $0.start < d) }
        // ほかの人の予定を「小さく」：その日の分を1行にまとめる（押すと開いて中身）
        let minimize = Prefs.minimizeOthers
        var out: [Item] = dayOcc.filter { !(minimize && model.isOtherPerson($0.event.calendarId)) }.map { .event($0) }
        let others = minimize ? dayOcc.filter { model.isOtherPerson($0.event.calendarId) } : []
        if !others.isEmpty { out.append(.others(others)) }
        for t in model.tasks {
            if t.kind == .do {
                let spans = taskTimeSpans(t, now: now)
                let relevant = spans.last(where: { $0.start < d1 && max($0.end, $0.start + MINUTE) > d })
                if let relevant { out.append(.task(t, max(d, relevant.start))) }
                else if let onDay = t.onDay, onDay >= d, onDay < d1 { out.append(.task(t, onDay)) }
            }
            else if t.kind == .check, let c = t.checkAt, c >= d, c < d1 { out.append(.task(t, c)) }
            if let due = t.deadline, due >= d, due < d1, !t.isDone { out.append(.due(t, due)) }
        }
        return out.sorted { $0.at < $1.at }
    }

    @ViewBuilder
    private func row(_ item: Item) -> some View {
        switch item {
        case .event(let o):
            Button { router.open(.event(o.id)) } label: {
                HStack(spacing: 10) {
                    // ほかの人の予定には人のしるし（取り消した予定は灰色）
                    // ほかの人の予定は小さく・うすく（自分の予定を目立たせる）
                    let other = model.dimOther(o.event.calendarId)
                    // 終わった予定は少し引っ込める（純正と同じ）
                    let past = !o.event.allDay && o.end <= now
                    if model.isOtherPerson(o.event.calendarId) {
                        PersonAvatar(calendar: model.calendar(o.event.calendarId), size: other ? 18 : 24)
                            .saturation(o.isStruck || other ? 0.2 : 1).opacity(o.isStruck ? 0.5 : other ? 0.6 : 1)
                            .frame(width: 24)
                    } else {
                        // 自分の予定は、日・週・月と同じ色の帯で見分ける（同じ人のしるしを全部の行に並べない）
                        Capsule().fill(o.isStruck ? Color.secondary : model.occurrenceColor(o))
                            .frame(width: 4, height: 34).opacity(o.isStruck || past ? 0.45 : 1)
                            .frame(width: 24)
                    }
                    let live = !o.event.allDay && o.start <= now && o.end > now && !o.isStruck
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(o.title).strikethrough(o.isStruck).foregroundStyle(o.isStruck || past || model.dimOther(o.event.calendarId) ? .secondary : .primary).lineLimit(1)
                                .font(model.dimOther(o.event.calendarId) ? .subheadline : .body)
                            // 今まさに行われている予定
                            if live {
                                Text("いま").font(.caption2.weight(.bold)).foregroundStyle(.white)
                                    .padding(.horizontal, 6).padding(.vertical, 1)
                                    .background(Capsule().fill(Color.red))
                            }
                        }
                        HStack(spacing: 6) {
                            Text(o.event.allDay ? "終日" : "\(model.hm(o.start))〜\(model.hm(o.end))").monospacedDigit()
                            // 長さ（1時間30分 など）
                            if !o.event.allDay, o.end > o.start { Text(lateText(Int((o.end - o.start) / MINUTE))).monospacedDigit().foregroundStyle(.tertiary) }
                            if let p = o.event.placeName, !p.isEmpty { Label(p, systemImage: "mappin").labelStyle(CompactLabel()).lineLimit(1) }
                            if o.event.recurrence != nil { Image(systemName: "repeat").accessibilityLabel("繰り返し") }
                            if isShiftPending(o.event) { PendingBadge() }
                        }
                        .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .contextMenu {
                Button("開く", systemImage: "arrow.up.forward.app") { router.open(.event(o.id)) }
                Button("編集", systemImage: "pencil") { router.open(.editor(EditorSeed(kind: .event, eventId: o.masterId))) }
                Divider()
                Button(o.isOccurrence ? "この回を削除" : "削除", systemImage: "trash", role: .destructive) { deleteEvent(o) }
            }
            // 純正カレンダー・リマインダーと同じく、左へなぞると削除（取り消せる）
            .swipeActions(edge: .trailing) {
                Button(role: .destructive) { deleteEvent(o) } label: {
                    Label(o.isOccurrence ? "この回を削除" : "削除", systemImage: "trash")
                }
            }
            // 右へなぞると取り消す（灰色と線だけ。削除はしない）・もう一度なぞると戻す
            .swipeActions(edge: .leading, allowsFullSwipe: true) {
                Button {
                    let snap = o.event
                    model.perform(o.isStruck ? "中止を戻しました" : "予定を中止にしました", undo: { try model.repo.saveEvent(snap, isNew: false) }) {
                        try model.repo.setStruck(eventId: o.masterId, originalStart: o.originalStart, struck: !o.isStruck)
                    }
                } label: { Label(o.isStruck ? "戻す" : "中止", systemImage: o.isStruck ? "arrow.uturn.backward" : "strikethrough") }
                .tint(o.isStruck ? .blue : .gray)
            }
        case .task(let t, let at):
            taskButton(t, at: at)
                .swipeActions(edge: .trailing) {
                    Button(role: .destructive) { deleteTask(t) } label: { Label("削除", systemImage: "trash") }
                }
                // 右へなぞると完了（確認のタスクは確認済み）
                .swipeActions(edge: .leading, allowsFullSwipe: true) {
                    Button {
                        if t.kind == .check {
                            model.perform(t.checked ? "未確認に戻しました" : "確認しました", undo: { try model.repo.toggleCheck(t.id) }) { try model.repo.toggleCheck(t.id) }
                        } else if t.status != .done {
                            model.perform("完了しました", undo: { if t.specType == .morning { try model.repo.taskAction(t.id, .undoFinish) } else { try model.repo.saveTask(t, isNew: false) } }) {
                                if t.status == .notStarted && t.specType != .morning { try model.repo.taskAction(t.id, .start) }
                                try model.repo.taskAction(t.id, .finish)
                            }
                        }
                    } label: { Label(t.isDone ? "済み" : "完了", systemImage: "checkmark") }
                    .tint(.green)
                }
        case .others(let list):
            OthersAgendaRow(list: list)
        case .due(let t, let at):
            dueRow(t, at: at)
                .swipeActions(edge: .leading, allowsFullSwipe: true) {
                    Button { model.perform("完了しました", undo: { if t.specType == .morning { try model.repo.taskAction(t.id, .undoFinish) } else { try model.repo.saveTask(t, isNew: false) } }) {
                        if t.status == .notStarted && t.specType != .morning { try model.repo.taskAction(t.id, .start) }
                        try model.repo.taskAction(t.id, .finish)
                    } } label: {
                        Label("完了", systemImage: "checkmark")
                    }.tint(.green)
                }
                .swipeActions(edge: .trailing) {
                    // 締切を1日のばす（予定の種類の締切 dueAt を動かす）
                    Button {
                        var x = t
                        var spec = x.extra?["spec"]?.objectValue ?? [:]
                        var det = spec["details"]?.objectValue ?? [:]
                        det["dueAt"] = .number(Double(at + DAY))
                        spec["details"] = .object(det)
                        x.extra = (x.extra ?? .object([:])).merging(.object(["spec": .object(spec)]))
                        model.perform("締切を1日のばしました", undo: { try model.repo.saveTask(t, isNew: false) }) { try model.repo.saveTask(x, isNew: false) }
                    } label: { Label("1日のばす", systemImage: "calendar.badge.plus") }.tint(.orange)
                }
        }
    }

    private func deleteEvent(_ o: EventOccurrence) {
        guard let snapshot = model.repo.event(o.masterId) else { return }
        if let os = o.originalStart, snapshot.recurrence != nil {
            model.perform("この回を削除しました", undo: { try model.repo.saveEvent(snapshot, isNew: false) }) { try model.repo.cancelOccurrence(masterId: o.masterId, originalStart: os) }
        } else {
            model.perform("削除しました", undo: { try model.repo.saveEvent(snapshot, isNew: true) }) { try model.repo.deleteEvent(o.masterId) }
        }
    }

    private func deleteTask(_ t: MTTask) {
        let snapshot = t
        model.perform("削除しました", undo: { try model.repo.restoreDeletedTask(snapshot) }) { try model.repo.deleteTask(t.id) }
    }

    private func taskButton(_ t: MTTask, at: EpochMs) -> some View {
            Button { router.open(.task(t.id)) } label: {
                HStack(spacing: 10) {
                    // 実行中は緑の計測のしるし
                    Image(systemName: t.isDone ? "checkmark.circle.fill" : t.status == .running ? "timer" : t.kind == .check ? "circle" : "play.circle")
                        .foregroundStyle(t.isDone || t.status == .running ? .green : .secondary).frame(width: 4 + 18)
                        .symbolEffect(.pulse, isActive: t.status == .running)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(t.displayTitle(beta: beta)).foregroundStyle(t.isDone ? .secondary : .primary).strikethrough(t.isDone).lineLimit(1)
                        if t.kind == .check {
                            Text("\(model.hm(at)) 確認").font(.caption).foregroundStyle(.secondary).monospacedDigit()
                        } else {
                            ForEach(taskTimeSpans(t, now: now)) { span in
                                Text("\(span.source == .actual ? "実績" : "予定") \(model.hm(span.start))〜\(model.hm(span.end))")
                                    .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                            }
                        }
                    }
                }
            }
    }

    private func dueRow(_ t: MTTask, at: EpochMs) -> some View {
            Button { router.open(.task(t.id)) } label: {
                HStack(spacing: 10) {
                    Image(systemName: "flag.fill").foregroundStyle(.red).frame(width: 22)
                    Text("締切：\(t.title)").foregroundStyle(.primary).lineLimit(1)
                    Spacer()
                    // 過ぎていれば赤、24時間以内なら残りを添える
                    let left = Int((at - now) / MINUTE)
                    Text(model.hm(at) + (left < 0 ? " 過ぎ" : left < 24 * 60 ? "・あと\(lateText(max(1, left)))" : ""))
                        .font(.caption.weight(left < 0 ? .semibold : .regular)).foregroundStyle(left < 0 ? Color.red : .secondary).monospacedDigit()
                }
            }
    }
}


/// ナビゲーションバーの「人」のボタン。押すと自分・みおの予定を出す／隠すを選べる（予定は消えない）
struct PeopleMenu: View {
    @Environment(AppModel.self) private var model
    @AppStorage(Prefs.otherPeople) private var otherPeople = "faint"

    @AppStorage(Prefs.monthShowRoutine) private var monthShowRoutine = false

    var body: some View {
        let shown = model.calendars.filter(\.visible)
        Menu {
            // ほかの人の予定の見せ方（ここで1回で切り替え。自分の予定を広く見せたいときは「小さく」）
            Picker(selection: Binding(get: { otherPeople }, set: { v in
                withAnimation(.spring(response: 0.4, dampingFraction: 0.86)) { otherPeople = v; model.reload() }
            })) {
                Label("ふつう", systemImage: "person.2.fill").tag("normal")
                Label("うすく", systemImage: "person.2").tag("faint")
                Label("小さく（右端に細く）", systemImage: "sidebar.right").tag("mini")
                Label("出さない", systemImage: "person.slash").tag("hidden")
            } label: {
                Label("ほかの人の予定", systemImage: "person.2.badge.gearshape")
            }
            .pickerStyle(.menu)
            Section("表示する人") {
                ForEach(model.calendars, id: \.id) { c in
                    Toggle(isOn: Binding(get: { c.visible }, set: { v in
                        // 全員を隠すことはしない（何も出ない画面にしない）
                        if !v && shown.count <= 1 { return }
                        model.setCalendarVisible(c.id, v)
                    })) {
                        Label(c.name, systemImage: c.visible ? "person.crop.circle.fill" : "person.crop.circle")
                    }
                }
            }
            Section("月の表示") {
                Toggle(isOn: $monthShowRoutine) { Label("朝・夜・持ち物チェックを出す", systemImage: "sunrise") }
            }
            Section {
                Button("全員を表示", systemImage: "person.2.fill") {
                    for c in model.calendars where !c.visible { model.setCalendarVisible(c.id, true) }
                }
                .disabled(shown.count == model.calendars.count)
            }
        } label: {
            // 出している人のしるしを重ねて見せる（全員なら2人、片方ならその人）
            HStack(spacing: -6) {
                ForEach(shown.prefix(2), id: \.id) { c in
                    PersonAvatar(calendar: c, size: 22)
                        .overlay(Circle().strokeBorder(Color(.systemBackground), lineWidth: 1.5))
                }
            }
            .padding(.horizontal, 2)
        }
        .accessibilityLabel("表示する人：" + shown.map(\.name).joined(separator: "・"))
    }
}


/// カレンダーの一覧（純正の「カレンダー」と同じ形：人ごとに色の丸のチェック、押して出す・隠す）
struct CalendarsSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(model.calendars, id: \.id) { c in
                        Button {
                            // 全員を隠すことはしない
                            if c.visible && model.calendars.filter(\.visible).count <= 1 { return }
                            model.setCalendarVisible(c.id, !c.visible)
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: c.visible ? "checkmark.circle.fill" : "circle")
                                    .font(.title2)
                                    .foregroundStyle(Color(hex: c.color))
                                    .contentTransition(.symbolEffect(.replace))
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(c.name).foregroundStyle(.primary)
                                    Text(c.id == MTCalendar.selfId ? "今日の画面にも出ます" : "カレンダーにだけ、うすく出ます")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                PersonAvatar(calendar: c, size: 26)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        // 左へなぞると「この人だけ」
                        .swipeActions(edge: .trailing) {
                            Button {
                                for x in model.calendars { model.setCalendarVisible(x.id, x.id == c.id) }
                            } label: { Label("この人だけ", systemImage: "person.crop.circle.badge.checkmark") }
                            .tint(Color(hex: c.color))
                        }
                    }
                } header: {
                    Text("人")
                } footer: {
                    Text("チェックを外した人の予定は、カレンダーに出しません（予定は消えません）。")
                }
                Section {
                    Button("すべて表示") {
                        for c in model.calendars where !c.visible { model.setCalendarVisible(c.id, true) }
                    }
                    .disabled(model.calendars.allSatisfy(\.visible))
                }
            }
            .navigationTitle("カレンダー")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }.accessibilityLabel("閉じる")
                }
            }
            .sensoryFeedback(.selection, trigger: model.calendars.map(\.visible))
        }
        .presentationDetents([.medium, .large])
    }
}


/// 日・週・月の小さな切り替え（見出しの行の右。押すとすぐ切り替わる）
struct ModeSwitch: View {
    @Environment(\.myTimeBeta) private var beta
    @Binding var mode: String
    @Namespace private var ns
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let items = [("day", "日"), ("week", "週"), ("month", "月")]

    var body: some View {
        HStack(spacing: 0) {
            ForEach(items, id: \.0) { item in
                let on = mode == item.0
                Button { mode = item.0 } label: {
                    Text(item.1)
                        .font(.subheadline.weight(on ? .semibold : .regular))
                        .foregroundStyle(on ? Color.primary : Color.secondary)
                        .frame(width: beta ? 44 : 38, height: beta ? 40 : 28)
                        .background {
                            if on {
                                // 明るい画面では白、暗い画面では一段明るい灰色（純正の切り替えと同じ）
                                Capsule().fill(Color(.tertiarySystemBackground))
                                    .shadow(color: .black.opacity(0.12), radius: 2, y: 1)
                                    .matchedGeometryEffect(id: "pill", in: ns)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(item.1 + "の表示")
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(2)
        .background(Capsule().fill(Color(.tertiarySystemFill)))
        .animation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.85), value: mode)
        .sensoryFeedback(.selection, trigger: mode)
    }
}


/// 一覧で、ほかの人のその日の予定を1行にまとめたもの（押すと開いて1件ずつ）
struct OthersAgendaRow: View {
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    var list: [EventOccurrence]
    @State private var open = false

    var body: some View {
        DisclosureGroup(isExpanded: $open) {
            ForEach(list) { o in
                Button { router.open(.event(o.id)) } label: {
                    HStack(spacing: 8) {
                        Text(o.event.allDay ? "終日" : model.hm(o.start)).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                            .frame(width: 40, alignment: .leading)
                        Text(o.title).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
            }
        } label: {
            HStack(spacing: 8) {
                HStack(spacing: -5) {
                    ForEach(Array(Set(list.map(\.event.calendarId))).sorted().prefix(3), id: \.self) { id in
                        if let c = model.calendar(id) { PersonAvatar(calendar: c, size: 18) }
                    }
                }
                Text("ほかの人の予定 \(list.count)件").font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .tint(.secondary)
    }
}

/// 日付を指定して移動（大きなカレンダーで日を選ぶ。よく使う先は上のボタンで）
private struct JumpToDateSheet: View {
    var initial: Date
    var onPick: (Date) -> Void
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var day = Date()

    var body: some View {
        NavigationStack {
            VStack(spacing: 14) {
                HStack(spacing: 8) {
                    quick("今日", 0); quick("来週", 7); quick("2週間後", 14); quick("来月", 30)
                }
                .padding(.horizontal)
                DatePicker("日付", selection: $day, displayedComponents: .date)
                    .datePickerStyle(.graphical)
                    .padding(.horizontal)
                Text(gapText).font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                Spacer(minLength: 0)
            }
            .navigationTitle("日付へ移動")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("キャンセル") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("移動") { onPick(day); dismiss() }.fontWeight(.semibold)
                }
            }
            .onAppear { day = initial }
        }
        .presentationDetents([.large])
    }

    /// 今日から何日か（「今日から12日後」）
    private var gapText: String {
        let today = model.time.startOfDay(model.now)
        let d = model.time.startOfDay(model.time.ms(day))
        let n = Int(((Double(d - today) / Double(DAY))).rounded())
        return n == 0 ? "今日" : n > 0 ? "今日から\(n)日後" : "今日の\(-n)日前"
    }

    private func quick(_ title: String, _ days: Int) -> some View {
        Button(title) {
            let base = model.time.startOfDay(model.now)
            day = model.time.date(days == 30 ? model.time.ms(model.time.calendar.date(byAdding: .month, value: 1, to: model.time.date(base)) ?? Date()) : model.time.addDays(base, days))
        }
        .buttonStyle(.bordered)
        .font(.subheadline.weight(.semibold))
        .frame(maxWidth: .infinity)
    }
}
