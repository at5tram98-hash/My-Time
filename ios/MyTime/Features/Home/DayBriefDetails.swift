import Charts
import SwiftUI
import MyTimeCore

// ホームと「この日」から押して進む、詳しい画面。

/// 時間の使い方：空いている時間・休める所・入るもの
struct DayTimeDetail: View {
    var day: EpochMs
    var tick = Date.distantPast
    @Environment(AppModel.self) private var model

    var body: some View {
        let now = model.now
        let b = model.dayBoard(day, now: now).brief
        List {
            Section {
                VStack(spacing: 14) {
                    LayerHero(value: durationLabel(b.phase == .past ? b.load.busyMinutes : b.freeMinutes),
                              caption: b.phase == .past ? "予定とタスクに使った時間" : b.phase == .today ? "これから使える時間" : "使える時間")
                    DayLoadBar(spans: b.load.spans, day: b.day, now: b.phase == .today ? now : nil, height: 24)
                }
                .padding(.vertical, 6)
            }
            Section {
                LayerRow(title: "この日の負担", symbol: "gauge.with.dots.needle.33percent", tint: b.load.level.tint, value: b.load.level.label, strong: true)
                LayerRow(title: "予定とタスク", symbol: "calendar", tint: .blue, value: durationLabel(b.load.busyMinutes))
                if let l = b.load.longest { LayerRow(title: "いちばん長く続く所", symbol: "arrow.left.and.right", tint: .orange, value: span(l)) }
                if let r = b.load.rest { LayerRow(title: "いちばん長い休み", symbol: "cup.and.saucer.fill", tint: .teal, value: span(r)) }
            } footer: { Text(b.load.message) }
            if !b.fits.isEmpty {
                Section { ForEach(b.fits) { FitRow(fit: $0, day: b.day) } } header: { Text("空きに入るもの") } footer: {
                    if b.fits.contains(where: \.guessed) { Text("所要時間を決めていないタスクは、30分として計算しています。") }
                }
            }
            if b.phase != .past {
                Section("空き時間") {
                    if b.slots.isEmpty { Text("空いている時間はありません").foregroundStyle(.secondary) }
                    ForEach(b.slots, id: \.start) { s in
                        HStack {
                            Text("\(model.hm(s.start))〜\(model.hm(s.end))")
                            Spacer()
                            Text(durationLabel(Int((s.end - s.start) / MINUTE))).foregroundStyle(.secondary)
                        }
                        .monospacedDigit()
                    }
                }
            }
        }
        .navigationTitle(b.phase == .past ? "使った時間" : "空き時間")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func span(_ s: TimeSlot) -> String { "\(model.hm(s.start))〜\(model.hm(s.end))" }
}

/// 勤務と給料：今月の見込みと週ごとの棒、この日の勤務、次の支給
struct DayWorkDetail: View {
    var day: EpochMs
    var tick = Date.distantPast
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(HomeNavigator.self) private var nav

    var body: some View {
        let board = model.dayBoard(day, now: model.now)
        List {
            Section {
                VStack(spacing: 14) {
                    LayerHero(value: yen(board.monthPay), caption: "今月の見込み")
                    if !board.payWeeks.isEmpty { chart(board.payWeeks) }
                    HStack(spacing: 18) {
                        amount("終わった勤務", board.payDone, .green)
                        amount("これから", board.payPlanned, .green.opacity(0.4))
                    }
                }
                .padding(.vertical, 8)
            }
            Section("この日の勤務") {
                if board.shifts.isEmpty { Text("勤務はありません").foregroundStyle(.secondary) }
                ForEach(board.shifts) { shift($0, board.brief.day) }
            }
            if let next = board.nextShift, !board.shifts.contains(where: { $0.id == next.id }) {
                Section("次の勤務") {
                    LayerRow(title: next.title, symbol: "briefcase.fill", tint: .blue, value: "\(model.time.dayLabel(next.start)) \(model.hm(next.start))")
                }
            }
            Section {
                if let p = board.payday {
                    LayerRow(title: "\(p.employer.name)の支給", symbol: "calendar", tint: .blue,
                             value: "\(model.time.dayLabel(p.period.payday))・\(yen(p.confirmed ?? p.amount))")
                }
                Button("給与の画面を開く") { router.closeAll(); router.openMore(.payroll) }
            }
        }
        .navigationTitle("勤務と給料")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func chart(_ weeks: [DashboardBrief.PayWeek]) -> some View {
        Chart {
            ForEach(weeks) { w in
                BarMark(x: .value("週", label(w.start)), y: .value("円", w.done)).foregroundStyle(Color.green)
                BarMark(x: .value("週", label(w.start)), y: .value("円", w.planned)).foregroundStyle(Color.green.opacity(0.35))
            }
            .cornerRadius(4)
        }
        .chartYAxis {
            AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { v in
                AxisGridLine()
                AxisValueLabel { if let n = v.as(Int.self) { Text(n >= 10_000 ? String(format: "%g万", Double(n) / 10_000) : "\(n)") } }
            }
        }
        .frame(height: 170)
    }

    private func label(_ t: EpochMs) -> String {
        let c = model.time.calendar.dateComponents([.month, .day], from: model.time.date(t))
        return "\(c.month ?? 0)/\(c.day ?? 0)〜"
    }

    private func amount(_ title: String, _ value: Int, _ tint: Color) -> some View {
        VStack(spacing: 2) {
            HStack(spacing: 5) {
                Circle().fill(tint).frame(width: 8, height: 8)
                Text(title).font(.footnote).foregroundStyle(.secondary)
            }
            Text(yen(value)).font(.system(.title3, design: .rounded).weight(.semibold)).monospacedDigit()
        }
        .lineLimit(1).minimumScaleFactor(0.8)
        .frame(maxWidth: .infinity)
    }

    private func shift(_ s: ShiftLine, _ day: EpochMs) -> some View {
        Button { nav.go(.item(day, .event(s.id))) } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(s.title).foregroundStyle(Color.primary).lineLimit(1)
                    Text("\(model.hm(s.start))〜\(model.hm(s.end))・実働\(durationLabel(s.planned.workMinutes))")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Text(yen(s.planned.total)).font(.body.weight(.semibold)).foregroundStyle(Color.primary)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .monospacedDigit().frame(minHeight: 48).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu { RefMenu(ref: .event(s.id), model: model, router: router) }
    }
}

/// 次の朝の準備：夜から朝の帯・寝る時刻・起床・出発・持ち物
struct DayPrepDetail: View {
    var day: EpochMs
    var tick = Date.distantPast
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(HomeNavigator.self) private var nav

    var body: some View {
        let board = model.dayBoard(day, now: model.now)
        let b = board.brief
        List {
            if let p = b.prep {
                Section {
                    VStack(spacing: 14) {
                        LayerHero(value: p.wake.map(model.hm) ?? "—", caption: p.wake == nil ? "起床アラームはありません" : "起床")
                        if let band = board.night {
                            NightStrip(band: band, height: 34)
                            NightTimes(band: band, shortNight: p.shortNight)
                        }
                    }
                    .padding(.vertical, 8)
                }
                Section {
                    if let bed = p.bedtime {
                        LayerRow(title: "寝ておきたい時刻", symbol: "bed.double.fill", tint: .indigo, value: model.hm(bed), valueTint: p.shortNight ? .orange : nil)
                    }
                    if let f = p.first {
                        if let leave = f.leaveAt { LayerRow(title: "出発", symbol: "figure.walk", tint: .orange, value: model.hm(leave)) }
                        Button { nav.go(.item(p.day, f.ref)) } label: {
                            LayerRow(title: "最初の予定", symbol: "calendar", tint: .blue, value: "\(model.hm(f.start)) \(f.title)")
                        }
                        .buttonStyle(.plain)
                    } else {
                        LayerRow(title: "最初の予定", symbol: "calendar", tint: .blue, value: "予定なし")
                    }
                } footer: {
                    if p.shortNight { Text("前の日の終わりから起きるまでが短めです。早めに休みましょう。") }
                    else if p.bedtime != nil { Text("7時間眠れる時刻です。") }
                }
                Section {
                    Button { nav.go(.remind(p.day, .belongings)) } label: {
                        HStack {
                            LayerRow(title: "持ち物", symbol: "bag.fill", tint: .brown,
                                     value: b.phase == .today && board.tomorrowBelongings > 0 ? "残り\(board.tomorrowBelongings)" : nil)
                            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                Section {
                    jump("朝の準備を開く", .morning)
                    jump("夜の準備を開く", .night)
                }
            }
        }
        .navigationTitle(b.phase == .today ? "明日の準備" : "朝の準備")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func jump(_ title: String, _ route: TasksRoute) -> some View {
        Button(title) { router.closeAll(); router.openTasks(route) }
    }
}

/// この日の予定とタスク
struct DayItemsDetail: View {
    var day: EpochMs
    var tick = Date.distantPast
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(HomeNavigator.self) private var nav

    var body: some View {
        let board = model.dayBoard(day, now: model.now)
        let d0 = board.brief.day, d1 = model.time.addDays(d0, 1), p = board.progress
        List {
            Section {
                HStack(spacing: 24) {
                    ProgressRings(progress: p, size: 116)
                    VStack(alignment: .leading, spacing: 12) {
                        count("タスク", p.tasksDone, p.tasksTotal, .blue)
                        count("予定", p.eventsDone, p.eventsTotal, .indigo)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 8)
            }
            Section("予定") {
                if board.events.isEmpty { Text("予定はありません").foregroundStyle(.secondary) }
                ForEach(board.events, id: \.id) { o in
                    Button { nav.go(.item(d0, .event(o.id))) } label: { eventRow(o, d0, d1) }
                        .buttonStyle(.plain)
                        .contextMenu { RefMenu(ref: .event(o.id), model: model, router: router) }
                }
            }
            Section("タスク") {
                if board.tasks.isEmpty { Text("タスクはありません").foregroundStyle(.secondary) }
                ForEach(board.tasks, id: \.id) { HomeTaskRow(task: $0, day: d0) }
            }
            Section {
                Button("カレンダーで見る") { router.openCalendar(at: max(d0 + 8 * HOUR, board.events.first?.start ?? 0), model: model) }
            }
        }
        .navigationTitle("予定とタスク")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func count(_ title: String, _ done: Int, _ total: Int, _ tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(tint)
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text("\(done)").font(.system(.title, design: .rounded).weight(.bold)).contentTransition(.numericText())
                Text("/\(total)").font(.headline).foregroundStyle(.secondary)
            }
            .monospacedDigit()
        }
    }

    private func eventRow(_ o: EventOccurrence, _ d0: EpochMs, _ d1: EpochMs) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .trailing, spacing: 1) {
                if o.event.allDay { Text("終日").font(.subheadline.weight(.medium)) } else {
                    Text(o.start < d0 ? "前日〜" : model.hm(o.start)).font(.subheadline.weight(.semibold))
                    Text(o.end > d1 ? "翌日" : model.hm(o.end)).font(.caption).foregroundStyle(.secondary)
                }
            }
            .monospacedDigit().frame(width: 52, alignment: .trailing)
            Capsule().fill(model.occurrenceColor(o)).frame(width: 4, height: 34)
            VStack(alignment: .leading, spacing: 1) {
                Text(o.title).lineLimit(1)
                if let place = LiveActivityCoordinator.rawRoom(o.event) ?? o.event.placeName, !place.isEmpty {
                    Text(place).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
        }
        .foregroundStyle(o.end <= model.now ? Color.secondary : Color.primary)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }
}

/// AI からの助言。長押しで閉じる
struct DayAdviceDetail: View {
    var day: EpochMs
    var tick = Date.distantPast
    @Environment(AppModel.self) private var model

    var body: some View {
        let items = model.dayBoard(day, now: model.now).advice
        List {
            ForEach(items) { a in
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(a.title).font(.headline)
                        if !a.body.isEmpty { Text(a.body).foregroundStyle(.secondary) }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 4)
                    .contextMenu { close(a) }
                    .swipeActions { close(a).tint(.gray) }
                    if let url = a.url {
                        Button("この画面を開く") { NotificationCenter.default.post(name: .mytimeOpenLink, object: url) }
                    }
                }
            }
        }
        .overlay { if items.isEmpty { ContentUnavailableView("助言はありません", systemImage: "text.bubble") } }
        .navigationTitle("AI からの助言")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func close(_ a: AIAdvice) -> some View {
        Button("閉じる", systemImage: "xmark") { withAnimation(.snappy) { _ = model.perform { try model.repo.dismissAdvice(a.id) } } }
    }
}
