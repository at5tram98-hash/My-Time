import SwiftUI
import MyTimeCore

/// My Work のタイル。並び順は「タスクの設定」で変えられる
enum LifeTile: String, CaseIterable, Identifiable {
    case morning, night, cleaning, belongings, focus, job
    var id: String { rawValue }
    var title: String {
        switch self {
        case .morning: return "朝"
        case .night: return "夜"
        case .cleaning: return "清掃"
        case .belongings: return "持ち物"
        case .focus: return "集中"
        case .job: return "勤務"
        }
    }
    var symbol: String {
        switch self {
        case .morning: return "sunrise.fill"
        case .night: return "moon.stars.fill"
        case .cleaning: return "bubbles.and.sparkles.fill"
        case .belongings: return "bag.fill"
        case .focus: return "scope"
        case .job: return "briefcase.fill"
        }
    }
    var tint: Color {
        switch self {
        case .morning: return .orange
        case .night: return .indigo
        case .cleaning: return .teal
        case .belongings: return .brown
        case .focus: return .red
        case .job: return .green
        }
    }
    /// 保存した並び（知らない名前は捨て、足りないものは後ろへ）
    static func ordered(_ saved: String) -> [LifeTile] {
        var out: [LifeTile] = []
        for t in saved.split(separator: ",").compactMap({ LifeTile(rawValue: String($0)) }) where !out.contains(t) { out.append(t) }
        return out + allCases.filter { !out.contains($0) }
    }
}

/// My Work の1週間（日曜〜土曜）の結果。朝・夜・清掃は「終えた日」、集中と勤務は時間
struct MyWorkWeek {
    var days: [EpochMs]
    var morning: [EpochMs: MorningRun] = [:]
    var night: [EpochMs: MorningRun] = [:]
    var cleaning: [EpochMs: Int] = [:]
    var focus: [EpochMs: Int] = [:]
    var workMinutes = 0
    var shifts = 0

    @MainActor
    init(model: AppModel, containing at: EpochMs) {
        let t = model.time
        let day = t.startOfDay(at)
        let first = t.addDays(day, -t.weekday(day))
        days = (0..<7).map { t.addDays(first, $0) }
        let end = t.addDays(first, 7)
        for r in model.morning.history where r.cancelledAt == nil && r.finishedAt != nil && r.startedAt >= first && r.startedAt < end {
            // 同じ日に何度かしたときは、いちばん長くした回を使う
            let d = t.startOfDay(r.startedAt)
            if r.elapsed(now: 0) > (morning[d]?.elapsed(now: 0) ?? -1) { morning[d] = r }
        }
        let n = model.night
        for r in n.history where r.cancelledAt == nil && r.finishedAt != nil {
            let d = n.nightDay(of: r.startedAt, time: t)
            if d >= first && d < end, r.elapsed(now: 0) > (night[d]?.elapsed(now: 0) ?? -1) { night[d] = r }
        }
        for s in model.cleaning.history {
            guard let e = s.endedAt, e >= first, e < end else { continue }
            let done = s.results.values.filter { $0 == .yes }.count
            if done > 0 { cleaning[t.startOfDay(e), default: 0] += done }
        }
        for r in FocusMode.shared.records where EpochMs(r.endedAt) >= first && EpochMs(r.endedAt) < end {
            focus[t.startOfDay(EpochMs(r.endedAt)), default: 0] += r.minutes
        }
        for o in model.myEvents(from: first, to: end) where o.event.specType == .shift && !o.event.allDay && o.end <= model.now && o.start >= first {
            shifts += 1; workMinutes += Int((o.end - o.start) / MINUTE)
        }
    }

    var focusMinutes: Int { focus.values.reduce(0, +) }
    /// 1行で：「朝5日・夜4日・清掃2日」
    var summary: String {
        let parts = [("朝", morning.count), ("夜", night.count), ("清掃", cleaning.count)].filter { $0.1 > 0 }.map { "\($0.0)\($0.1)日" }
        return parts.isEmpty ? "まだ記録なし" : parts.joined(separator: "・")
    }
}

/// 1週間のふり返り：曜日ごとの表 → それぞれの詳しい数字
struct MyWorkReviewView: View {
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var back = 0
    @State private var opened: OpenedDay?
    private struct OpenedDay: Identifiable { var id: EpochMs }

    var body: some View {
        let t = model.time
        let w = MyWorkWeek(model: model, containing: t.addDays(t.startOfDay(model.now), -7 * back))
        let before = MyWorkWeek(model: model, containing: t.addDays(w.days[0], -7))
        List {
            Section {
                VStack(spacing: 14) {
                    HStack {
                        Button { move(1) } label: { Image(systemName: "chevron.left").frame(width: 44, height: 36) }
                            .disabled(back >= 8).accessibilityIdentifier("review.prev")
                        Spacer()
                        Text(back == 0 ? "今週" : back == 1 ? "先週" : "\(t.dayLabel(w.days[0]))〜").font(.headline).contentTransition(.numericText())
                        Spacer()
                        Button { move(-1) } label: { Image(systemName: "chevron.right").frame(width: 44, height: 36) }
                            .disabled(back == 0)
                    }
                    .buttonStyle(.borderless).fontWeight(.semibold)
                    grid(w)
                }
                .padding(.vertical, 6)
            }
            routine("朝", runs: Array(w.morning.values), last: Array(before.morning.values), tile: .morning, planned: model.morning.enabledSteps, open: .morning)
            routine("夜", runs: Array(w.night.values), last: Array(before.night.values), tile: .night, planned: model.night.enabledSteps, open: .night)
            Section {
                Button { router.tasksPath.append(.cleaning) } label: {
                    LayerRow(title: "清掃した箇所", symbol: LifeTile.cleaning.symbol, tint: .teal, value: "\(w.cleaning.values.reduce(0, +))か所")
                }
                Button { router.tasksPath.append(.focusRecords) } label: {
                    LayerRow(title: "集中した時間", symbol: LifeTile.focus.symbol, tint: .red, value: durationLabel(w.focusMinutes))
                }
                if !model.employers.isEmpty {
                    Button { router.openMore(.payroll) } label: {
                        LayerRow(title: "勤務", symbol: LifeTile.job.symbol, tint: .green, value: w.shifts == 0 ? "なし" : "\(w.shifts)回・\(durationLabel(w.workMinutes))")
                    }
                }
            }
        }
        .sheet(item: $opened) { d in
            NavigationStack { MyWorkDayView(day: d.id) }
                .presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
                .presentationBackground(Color(.systemGroupedBackground))
        }
        .navigationTitle("ふり返り")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func move(_ n: Int) { withAnimation(reduceMotion ? nil : .snappy) { back = min(8, max(0, back + n)) } }

    private func grid(_ w: MyWorkWeek) -> some View {
        let today = model.time.startOfDay(model.now)
        let names = ["日", "月", "火", "水", "木", "金", "土"]
        return Grid(horizontalSpacing: 0, verticalSpacing: 10) {
            GridRow {
                Text("").frame(width: 44)
                ForEach(Array(w.days.enumerated()), id: \.offset) { i, d in
                    Text(names[i]).font(.caption2.weight(d == today ? .bold : .medium))
                        .foregroundStyle(d == today ? Color.accentColor : .secondary).frame(maxWidth: .infinity)
                }
            }
            line(.morning, w, today) { w.morning[$0].map { "\(max(1, Int($0.elapsed(now: model.now) / MINUTE)))" } }
            line(.night, w, today) { w.night[$0].map { "\(max(1, Int($0.elapsed(now: model.now) / MINUTE)))" } }
            line(.cleaning, w, today) { w.cleaning[$0].map { "\($0)" } }
            line(.focus, w, today) { w.focus[$0].map { "\($0)" } }
            GridRow {
                Text("")
                Text("朝・夜・集中は分、清掃は箇所の数").font(.caption2).foregroundStyle(.tertiary).gridCellColumns(7).frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
    }

    private func line(_ tile: LifeTile, _ w: MyWorkWeek, _ today: EpochMs, value: @escaping (EpochMs) -> String?) -> some View {
        GridRow {
            Text(tile.title).font(.caption.weight(.semibold)).frame(width: 44, alignment: .leading)
            ForEach(w.days, id: \.self) { d in
                let v = value(d)
                ZStack {
                    Circle().fill(v == nil ? AnyShapeStyle(Color(.tertiarySystemFill).opacity(d > today ? 0.35 : 1)) : AnyShapeStyle(tile.tint.gradient))
                    if let v { Text(v).font(.system(size: 12, weight: .bold, design: .rounded)).monospacedDigit().foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.5).padding(3) }
                }
                .frame(width: 32, height: 32).frame(maxWidth: .infinity)
                .contentShape(Rectangle())
                // 丸を押すと、その日の詳しい記録
                .onTapGesture { if d <= today { opened = OpenedDay(id: d) } }
                .accessibilityIdentifier("review.\(tile.rawValue).\(w.days.firstIndex(of: d) ?? 0)")
            }
        }
    }

    /// 朝・夜：平均の長さと、目安よりいちばん長くかかった工程（直すならここ、が分かる）
    @ViewBuilder
    private func routine(_ name: String, runs: [MorningRun], last: [MorningRun], tile: LifeTile, planned: [MorningStep], open: TasksRoute) -> some View {
        if !runs.isEmpty {
            let mean = average(runs), previous = last.isEmpty ? nil : average(last)
            let slow = slowest(runs, planned)
            Section(name) {
                Button { router.tasksPath.append(open) } label: {
                    LayerRow(title: "平均", symbol: "timer", tint: tile.tint, value: durationLabel(max(1, mean)), strong: true)
                }
                if let previous {
                    let d = mean - previous
                    LayerRow(title: "前の週とくらべて", symbol: d <= 0 ? "arrow.down.right" : "arrow.up.right", tint: d <= 0 ? .green : .orange,
                             value: d == 0 ? "同じ" : "\(durationLabel(abs(d)))\(d < 0 ? "短い" : "長い")")
                }
                if let slow {
                    LayerRow(title: "目安より長い工程", symbol: "tortoise.fill", tint: .orange, value: "\(slow.name) +\(slow.over)分")
                }
            }
        }
    }

    /// 平均（分）
    private func average(_ runs: [MorningRun]) -> Int {
        Int((runs.reduce(0) { $0 + $1.elapsed(now: model.now) } / EpochMs(max(1, runs.count)) + MINUTE / 2) / MINUTE)
    }

    private func slowest(_ runs: [MorningRun], _ planned: [MorningStep]) -> (name: String, over: Int)? {
        planned.compactMap { s -> (name: String, over: Int)? in
            guard let plan = s.plannedMinutes else { return nil }
            let xs = runs.flatMap(\.records).filter { $0.stepId == s.id && !$0.skipped && $0.ms > 0 }.map(\.ms)
            guard !xs.isEmpty else { return nil }
            let over = Int(xs.reduce(0, +) / EpochMs(xs.count) / MINUTE) - plan
            return over > 0 ? (s.name, over) : nil
        }.max { $0.over < $1.over }
    }
}

/// ふり返りの1日：その日にした朝・夜・清掃・集中・勤務
struct MyWorkDayView: View {
    let day: EpochMs
    @Environment(AppModel.self) private var model

    var body: some View {
        let t = model.time, end = t.addDays(day, 1), n = model.night
        let morning = model.morning.history.filter { $0.startedAt >= day && $0.startedAt < end }
        let night = n.history.filter { n.nightDay(of: $0.startedAt, time: t) == day }
        let cleaned = model.cleaning.history.filter { s in s.endedAt.map { $0 >= day && $0 < end } == true }
            .flatMap { s in s.results.filter { $0.value == .yes }.map { s.names[$0.key] ?? name(of: $0.key) } }.sorted()
        let focus = FocusMode.shared.records.filter { EpochMs($0.endedAt) >= day && EpochMs($0.endedAt) < end }
        let shifts = model.myEvents(from: day, to: end).filter { $0.event.specType == .shift && !$0.event.allDay && $0.start >= day && $0.end <= model.now }
        List {
            if morning.isEmpty && night.isEmpty && cleaned.isEmpty && focus.isEmpty && shifts.isEmpty {
                ContentUnavailableView("この日の記録はありません", systemImage: "calendar").listRowBackground(Color.clear)
            }
            if !(morning.isEmpty && night.isEmpty) {
                Section {
                    ForEach(morning) { r in NavigationLink { MorningRecordView(run: r) } label: { row(r, .morning) } }
                    ForEach(night) { r in NavigationLink { MorningRecordView(run: r, night: true) } label: { row(r, .night) } }
                }
            }
            if !cleaned.isEmpty {
                Section("清掃した箇所") { ForEach(Array(cleaned.enumerated()), id: \.offset) { Label($0.element, systemImage: "checkmark.circle.fill").foregroundStyle(.primary, .teal) } }
            }
            if !focus.isEmpty {
                Section("集中") { ForEach(focus) { LabeledContent($0.title, value: durationLabel($0.minutes)) } }
            }
            if !shifts.isEmpty {
                Section("勤務") { ForEach(shifts, id: \.id) { LabeledContent($0.title, value: "\(model.hm($0.start))〜\(model.hm($0.end))") } }
            }
        }
        .navigationTitle(t.dayLabel(day))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func row(_ r: MorningRun, _ tile: LifeTile) -> some View {
        LayerRow(title: tile.title, symbol: tile.symbol, tint: tile.tint,
                 value: r.cancelledAt != nil ? "中断" : durationLabel(max(1, Int(r.elapsed(now: model.now) / MINUTE))), strong: r.cancelledAt == nil)
    }
    private func name(of id: String) -> String {
        for a in model.cleaning.areas { if let i = a.items.first(where: { $0.id == id }) { return "\(a.name)・\(i.name)" } }
        return "消した箇所"
    }
}
