import SwiftUI
import MyTimeCore

// ホームと「この日」から押して進む、詳しい画面。

/// 時間の使い方：空いている時間・休める所・入るもの
struct DayTimeDetail: View {
    var day: EpochMs
    @Environment(AppModel.self) private var model

    var body: some View {
        let now = model.now
        let b = model.dayBoard(day, now: now).brief
        List {
            Section {
                VStack(spacing: 14) {
                    LayerHero(value: durationLabel(b.phase == .past ? b.load.busyMinutes : b.freeMinutes),
                              caption: b.phase == .past ? "予定とタスクに使った時間" : b.phase == .today ? "これから使える時間" : "使える時間")
                    DayLoadBar(spans: b.load.spans, day: b.day, now: b.phase == .today ? now : nil)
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
                Section { ForEach(b.fits) { FitRow(fit: $0) } } header: { Text("空きに入るもの") } footer: {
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

/// 食事：決めたもの、これから食べられる時間
struct DayMealsDetail: View {
    var day: EpochMs
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router

    var body: some View {
        let b = model.dayBoard(day, now: model.now).brief
        List {
            Section {
                ForEach(b.meals) { m in
                    Button { open(m, day: b.day) } label: {
                        HStack(spacing: 12) {
                            RowIcon(symbol: model.specSymbol(m.type), tint: model.specTint(m.type))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(m.name).foregroundStyle(Color.primary)
                                Text(line(m)).font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                            }
                            Spacer(minLength: 8)
                            if m.ref != nil {
                                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                            } else if m.state != .passed {
                                Text("追加").font(.subheadline.weight(.semibold)).foregroundStyle(.blue)
                            }
                        }
                        .frame(minHeight: 48).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(m.ref == nil && m.state == .passed)
                }
            } footer: { Text("予定とタスクの間で、食べる時間がとれる所を出しています。") }
        }
        .navigationTitle("食事")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func line(_ m: DashboardBrief.Meal) -> String {
        let name = m.title.flatMap { $0 == m.name ? nil : $0 }
        switch m.state {
        case .done: return ["食べました", name].compactMap { $0 }.joined(separator: "・")
        case .planned(let at): return [at.map { "\(model.hm($0))から" } ?? "時刻は未定", name].compactMap { $0 }.joined(separator: "・")
        case .open(let s): return "\(model.hm(s.start))ごろに食べられます"
        case .tight: return "食べる時間がとりにくい日です"
        case .passed: return "記録はありません"
        }
    }

    private func open(_ m: DashboardBrief.Meal, day: EpochMs) {
        if let ref = m.ref { router.open(ref.route); return }
        if case .open(let s) = m.state {
            router.open(.editor(EditorSeed(kind: .task, start: s.start, end: s.end, spec: m.type)))
        } else {
            let s = model.defaultStart(on: day)
            router.open(.editor(EditorSeed(kind: .task, start: s, end: s + 30 * MINUTE, spec: m.type)))
        }
    }
}

/// 勤務と給料：この日の勤務、今月の見込み、次の支給
struct DayWorkDetail: View {
    var day: EpochMs
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router

    var body: some View {
        let board = model.dayBoard(day, now: model.now)
        List {
            Section("この日の勤務") {
                if board.shifts.isEmpty { Text("勤務はありません").foregroundStyle(.secondary) }
                ForEach(board.shifts) { s in
                    Button { router.open(.event(s.id)) } label: {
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
                }
            }
            Section("給料") {
                LayerRow(title: "今月の見込み", symbol: "yensign", tint: .green, value: yen(board.monthPay), strong: true)
                if let p = board.payday {
                    LayerRow(title: "\(p.employer.name)の支給", symbol: "calendar", tint: .blue,
                             value: "\(model.time.dayLabel(p.period.payday))・\(yen(p.confirmed ?? p.amount))")
                }
                Button { router.closeAll(); router.openMore(.payroll) } label: { Text("給与の画面を開く").foregroundStyle(.blue) }
            }
        }
        .navigationTitle("勤務と給料")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// 次の朝の準備：起床・寝る時刻・最初の予定・持ち物
struct DayPrepDetail: View {
    var day: EpochMs
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router

    var body: some View {
        let board = model.dayBoard(day, now: model.now)
        let b = board.brief
        List {
            if let p = b.prep {
                Section {
                    LayerHero(value: p.wake.map(model.hm) ?? "—", caption: p.wake == nil ? "起床アラームはありません" : "起床")
                }
                Section {
                    if let bed = p.bedtime {
                        LayerRow(title: "寝ておきたい時刻", symbol: "bed.double.fill", tint: .indigo, value: model.hm(bed), valueTint: p.shortNight ? .orange : nil)
                    }
                    if let f = p.first {
                        if let leave = f.leaveAt { LayerRow(title: "出発", symbol: "figure.walk", tint: .orange, value: model.hm(leave)) }
                        Button { router.open(f.ref.route) } label: {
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
                    if b.phase == .today && board.tomorrowBelongings > 0 {
                        LayerRow(title: "まだ確認していない持ち物", symbol: "bag.fill", tint: .brown, value: "\(board.tomorrowBelongings)個")
                    }
                    jump("朝の準備を開く", .morning)
                    jump("夜の準備を開く", .night)
                    jump("持ち物を開く", .belongings)
                }
            }
        }
        .navigationTitle(b.phase == .today ? "明日の準備" : "朝の準備")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func jump(_ title: String, _ route: TasksRoute) -> some View {
        Button { router.closeAll(); router.openTasks(route) } label: { Text(title).foregroundStyle(.blue) }
    }
}

/// この日の予定とタスク
struct DayItemsDetail: View {
    var day: EpochMs
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router

    var body: some View {
        let board = model.dayBoard(day, now: model.now)
        let d0 = board.brief.day, d1 = model.time.addDays(d0, 1)
        List {
            Section("予定") {
                if board.events.isEmpty { Text("予定はありません").foregroundStyle(.secondary) }
                ForEach(board.events, id: \.id) { o in
                    Button { router.open(.event(o.id)) } label: { eventRow(o, d0, d1) }.buttonStyle(.plain)
                }
            }
            Section("タスク") {
                if board.tasks.isEmpty { Text("タスクはありません").foregroundStyle(.secondary) }
                ForEach(board.tasks, id: \.id) { TaskRow(task: $0) }
            }
            Section {
                Button { router.openCalendar(at: max(d0 + 8 * HOUR, board.events.first?.start ?? 0), model: model) } label: {
                    Text("カレンダーで見る").foregroundStyle(.blue)
                }
            }
        }
        .navigationTitle("予定とタスク")
        .navigationBarTitleDisplayMode(.inline)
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
