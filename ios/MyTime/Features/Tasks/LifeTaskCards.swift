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

    private let columns = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]

    /// マイワーク：朝・夜・清掃・持ち物を2列のタイルで。押すと開く、長押しで始める・設定などのメニュー
    var body: some View {
        let m = model.morning
        let b = model.cleaning
        let n = model.night
        let bring = BelongingsList.leftCount(model: model)
        LazyVGrid(columns: columns, spacing: 10) {
            if showMorning {
                tile(title: "朝", symbol: "sunrise.fill", tint: .orange, line: morningLine(m), running: m.active != nil,
                     progress: m.active.map { Double($0.doneCount) / Double(max(1, $0.steps.count)) }) {
                    router.tasksPath = [m.active != nil ? .morningRun : .morning]
                } menu: {
                    if m.active == nil {
                        Button("朝の準備を始める", systemImage: "play.fill") {
                            if model.startMorning() { router.tasksPath = [.morningRun] }
                        }
                    } else {
                        Button("進行中の朝を開く", systemImage: "sunrise.fill") { router.tasksPath = [.morningRun] }
                    }
                    Button("工程とアラーム", systemImage: "list.bullet") { router.tasksPath = [.morning] }
                    Button("朝の持ち物チェック", systemImage: "bag") { router.tasksPath = [.belongings] }
                }
            }
            if showNight {
                tile(title: "夜", symbol: "moon.stars.fill", tint: .indigo, line: nightLine(n), running: n.active != nil,
                     progress: n.active.map { Double($0.doneCount) / Double(max(1, $0.steps.count)) }) {
                    router.tasksPath = [n.active != nil ? .nightRun : .night]
                } menu: {
                    if n.active == nil {
                        Button("夜の準備を始める", systemImage: "play.fill") { model.startNight(); router.tasksPath = [.nightRun] }
                    } else {
                        Button("進行中の夜を開く", systemImage: "moon.stars.fill") { router.tasksPath = [.nightRun] }
                    }
                    Button("工程と時刻", systemImage: "list.bullet") { router.tasksPath = [.night] }
                }
            }
            if showCleaning {
                tile(title: "清掃", symbol: "bubbles.and.sparkles.fill", tint: .teal, line: cleaningLine(b), running: b.active != nil,
                     progress: b.active.map { CleaningSession.completion($0.statuses(in: b.areas).map(\.status)).ratio ?? 0 }) {
                    router.tasksPath = [b.active != nil ? .cleaningRun : .cleaning]
                } menu: {
                    if b.active != nil {
                        Button("進行中の清掃を開く", systemImage: "bubbles.and.sparkles") { router.tasksPath = [.cleaningRun] }
                    }
                    Button("清掃する箇所・記録", systemImage: "map") { router.tasksPath = [.cleaning] }
                }
            }
            if showBelongings {
                tile(title: "持ち物", symbol: "bag.fill", tint: .brown,
                     line: bring.groups == 0 ? "いつもの・予定の持ち物" : bring.left == 0 ? "すべてそろいました" : "まだ \(bring.left)個",
                     running: false, progress: nil) {
                    router.tasksPath = [.belongings]
                } menu: {
                    Button("今日の持ち物を確認", systemImage: "checkmark.circle") { router.tasksPath = [.belongings] }
                }
            }
        }
        .padding(.vertical, 2)
    }

    private func tile<M: View>(title: String, symbol: String, tint: Color, line: String, running: Bool, progress: Double?,
                               action: @escaping () -> Void, @ViewBuilder menu: () -> M) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 9, style: .continuous).fill(tint.gradient)
                        Image(systemName: symbol).font(.system(size: 16, weight: .semibold)).foregroundStyle(.white)
                            .symbolEffect(.pulse, options: .repeating, isActive: running)
                    }
                    .frame(width: 34, height: 34)
                    Spacer(minLength: 0)
                    if let p = progress {
                        ZStack {
                            Circle().stroke(tint.opacity(0.2), lineWidth: 3)
                            Circle().trim(from: 0, to: p).stroke(tint, style: StrokeStyle(lineWidth: 3, lineCap: .round)).rotationEffect(.degrees(-90))
                        }
                        .frame(width: 22, height: 22)
                        .animation(Motion.value, value: p)
                    } else {
                        Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(.tertiary)
                    }
                }
                HStack(spacing: 6) {
                    Text(title).font(.headline).foregroundStyle(.primary)
                    if running {
                        Text("進行中").font(.caption2.weight(.bold)).foregroundStyle(tint)
                            .padding(.horizontal, 6).padding(.vertical, 1)
                            .background(Capsule().fill(tint.opacity(0.14)))
                    }
                }
                // いつも2行分の高さを取り、4枚の札の高さと上端をそろえる
                Text(line).font(.caption).foregroundStyle(.secondary).lineLimit(2, reservesSpace: true).multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(12)
            .frame(maxWidth: .infinity, minHeight: 112, alignment: .topLeading)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(PressableStyle())
        .contextMenu {
            Button("開く", systemImage: "arrow.up.forward.app", action: action)
            menu()
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("tasks.life.\(symbol)")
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
        if n.finishedTonight(now: model.now, time: model.time) { return "今夜は済みました・\(n.enabledSteps.count)工程" }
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

}
