import SwiftUI
import MyTimeCore

/// タスクタブの「生活」：朝・清掃・持ち物センター。設定アプリと同じ、アイコン＋名前＋ひとことの行。
/// どれを出すかは「タスクの設定」で選べる
struct LifeTaskRows: View {
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @AppStorage("life.showMorning") private var showMorning = true
    @AppStorage("life.showCleaning") private var showCleaning = true
    @AppStorage("life.showBelongings") private var showBelongings = true
    @AppStorage("life.showNight") private var showNight = true

    var body: some View {
        let m = model.morning
        let b = model.cleaning
        let bring = BelongingsList.leftCount(model: model)
        if showMorning {
        row(title: "朝", symbol: "sunrise.fill", tint: .orange, line: morningLine(m), running: m.active != nil,
            progress: m.active.map { Double($0.doneCount) / Double(max(1, $0.steps.count)) }) {
            router.tasksPath = [m.active != nil ? .morningRun : .morning]
        }
        }
        if showNight {
        let n = model.night
        row(title: "夜", symbol: "moon.stars.fill", tint: .indigo, line: nightLine(n), running: n.active != nil,
            progress: n.active.map { Double($0.doneCount) / Double(max(1, $0.steps.count)) }) {
            router.tasksPath = [n.active != nil ? .nightRun : .night]
        }
        }
        if showCleaning {
        row(title: "清掃", symbol: "bubbles.and.sparkles.fill", tint: .teal, line: cleaningLine(b), running: b.active != nil,
            progress: b.active.map { CleaningSession.completion($0.statuses(in: b.areas).map(\.status)).ratio ?? 0 }) {
            router.tasksPath = [b.active != nil ? .cleaningRun : .cleaning]
        }
        }
        if showBelongings {
        row(title: "持ち物センター", symbol: "bag.fill", tint: .brown,
            line: bring.groups == 0 ? "いつもの持ち物・今日と明日の予定の持ち物" : bring.left == 0 ? "すべてそろいました" : "まだ \(bring.left)個（\(bring.groups)件）",
            running: false, progress: nil) {
            router.tasksPath = [.belongings]
        }
        }
    }

    private func morningLine(_ m: MorningRoutine) -> String {
        if let r = m.active, let c = r.current {
            // その日の進み具合から、終わる時刻の見込み
            let f = m.forecast(run: r, now: model.now)
            return "準備中 \(r.index + 1)/\(r.steps.count)・\(c.name)" + (f.estimatedFinishAt.map { "・\(model.hm($0))に終わる見込み" } ?? "")
        }
        if let n = m.alarms.compactMap({ $0.next(after: model.now, time: model.time) }).min() {
            let t = model.time
            let d = t.isSameDay(n, model.now) ? "今日" : t.isSameDay(n, t.addDays(model.now, 1)) ? "明日" : t.dayLabel(n)
            return "起床 \(d) \(model.hm(n))・\(m.enabledSteps.count)工程"
        }
        return "\(m.enabledSteps.count)工程・アラームなし"
    }

    private func nightLine(_ n: NightRoutine) -> String {
        if let r = n.active, let c = r.current { return "進行中 \(r.index + 1)/\(r.steps.count)・\(c.name)" }
        if n.startedToday(now: model.now, time: model.time) { return "今夜は済みました・\(n.enabledSteps.count)工程" }
        if let at = n.nextStart(after: model.now, time: model.time) {
            let t = model.time
            let d = t.isSameDay(at, model.now) ? "今夜" : t.isSameDay(at, t.addDays(model.now, 1)) ? "明日の夜" : t.dayLabel(at)
            return "\(d) \(model.hm(at))から・\(n.enabledSteps.count)工程・約\(n.estimateMinutes())分"
        }
        return "\(n.enabledSteps.count)工程・約\(n.estimateMinutes())分"
    }

    private func cleaningLine(_ b: CleaningBook) -> String {
        if let s = b.active {
            let c = CleaningSession.completion(s.statuses(in: b.areas).map(\.status))
            return "清掃中 \(c.done)/\(c.total)"
        }
        let n = b.neglected(now: model.now, time: model.time).count
        return n > 0 ? "そろそろ清掃する箇所 \(n)" : "すべて目標どおり"
    }

    private func row(title: String, symbol: String, tint: Color, line: String, running: Bool, progress: Double?, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous).fill(tint.gradient)
                    Image(systemName: symbol).font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                        // 進行中は、記号がゆっくり脈打つ
                        .symbolEffect(.pulse, options: .repeating, isActive: running)
                }
                .frame(width: 32, height: 32)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(title).foregroundStyle(.primary)
                        if running {
                            Text("進行中").font(.caption2.weight(.bold)).foregroundStyle(tint)
                                .padding(.horizontal, 6).padding(.vertical, 1)
                                .background(Capsule().fill(tint.opacity(0.14)))
                        }
                    }
                    Text(line).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 4)
                if let p = progress {
                    ZStack {
                        Circle().stroke(tint.opacity(0.2), lineWidth: 3)
                        Circle().trim(from: 0, to: p).stroke(tint, style: StrokeStyle(lineWidth: 3, lineCap: .round)).rotationEffect(.degrees(-90))
                    }
                    .frame(width: 20, height: 20)
                    .animation(Motion.value, value: p)
                    .accessibilityLabel("進み具合 \(Int(p * 100))%")
                }
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint("開きます")
        .accessibilityIdentifier("tasks.life.\(symbol)")
    }
}
