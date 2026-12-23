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
            morning[t.startOfDay(r.startedAt)] = r
        }
        let n = model.night
        for r in n.history where r.cancelledAt == nil && r.finishedAt != nil {
            let d = n.nightDay(of: r.startedAt, time: t)
            if d >= first && d < end { night[d] = r }
        }
        for s in model.cleaning.history {
            guard let e = s.endedAt, e >= first, e < end else { continue }
            let done = s.results.values.filter { $0 == .yes }.count
            if done > 0 { cleaning[t.startOfDay(e), default: 0] += done }
        }
        for r in FocusMode.shared.records where EpochMs(r.endedAt) >= first && EpochMs(r.endedAt) < end {
            focus[t.startOfDay(EpochMs(r.endedAt)), default: 0] += r.minutes
        }
        for o in model.myEvents(from: first, to: min(end, model.now)) where o.event.specType == .shift && !o.event.allDay && o.end <= model.now && o.start >= first {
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

    var body: some View {
        let t = model.time
        let w = MyWorkWeek(model: model, containing: t.addDays(t.startOfDay(model.now), -7 * back))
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
            routine("朝", runs: Array(w.morning.values), tile: .morning, planned: model.morning.enabledSteps, open: .morning)
            routine("夜", runs: Array(w.night.values), tile: .night, planned: model.night.enabledSteps, open: .night)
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
            }
        }
    }

    /// 朝・夜：平均の長さと、目安よりいちばん長くかかった工程（直すならここ、が分かる）
    @ViewBuilder
    private func routine(_ name: String, runs: [MorningRun], tile: LifeTile, planned: [MorningStep], open: TasksRoute) -> some View {
        if !runs.isEmpty {
            let mean = runs.reduce(0) { $0 + $1.elapsed(now: model.now) } / EpochMs(runs.count)
            let slow = slowest(runs, planned)
            Section(name) {
                Button { router.tasksPath.append(open) } label: {
                    LayerRow(title: "平均", symbol: "timer", tint: tile.tint, value: durationLabel(max(1, Int(mean / MINUTE))), strong: true)
                }
                if let slow {
                    LayerRow(title: "目安より長い工程", symbol: "tortoise.fill", tint: .orange, value: "\(slow.name) +\(slow.over)分")
                }
            }
        }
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
