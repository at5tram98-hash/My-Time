import SwiftUI
import MyTimeCore

// MARK: - 種類ごとのタスクの詳細（朝・清掃）
//
// 進み具合の輪・実績の％・遅れ・作業した時間は出さない（朝や清掃には合わない）。
// その種類でいま知りたいことだけを、上から順に：
// - 朝：予定・タスクを基準にした配置・終了予測・工程・共通の実績時刻
// - 清掃：やっていない場所（目標日を過ぎた順）・場所ごとの達成・前回の清掃

/// 朝のタスクの詳細（カレンダーから開く）。朝の画面と同じ大きな数字・図・カードで、その日の朝だけを見せる。
struct MorningTaskDetail: View {
    var task: MTTask
    var onDelete: () -> Void
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @State private var choosingSteps = false
    @State private var editingWake = false

    var body: some View {
        let board = model.morningBoard(task: task, now: model.now)
        let day = board.day
        let wakes = model.autoWakeAlarms.filter { $0.day == day }.sorted { $0.at < $1.at }
        List {
            Section {
                MorningHero(task: task, onStart: start)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            } header: {
                Text(when).font(.subheadline.weight(.semibold)).monospacedDigit().textCase(nil)
            }
            Section {
                NavigationLink { MorningHomeView(only: .steps) } label: { MorningStepsCard(board: board) }
                if !task.isDone, board.run == nil {
                    Button { choosingSteps = true } label: {
                        LayerRow(title: "この日の工程", symbol: "checklist", tint: .blue,
                                 value: model.morningDaySteps.ids(on: day, time: model.time) == nil ? "いつもどおり" : "\(board.routine.enabledSteps.count)工程")
                    }
                    .disabled(model.morning.enabledSteps.isEmpty)
                }
            }
            Section {
                if let done = board.done, let end = done.finishedAt {
                    NavigationLink { BelongingsView(checkContext: .morning(runID: done.id, finishedAt: end)) } label: { bagRow(board) }
                    NavigationLink { MorningRecordView(run: done) } label: {
                        LayerRow(title: "この朝の記録", symbol: "clock.fill", tint: .teal, value: formatSeconds(done.finishedDuration))
                    }
                } else {
                    NavigationLink { BelongingsView(checkContext: model.belongingsContext(for: day)) } label: { bagRow(board) }
                }
                if !task.isDone {
                    NavigationLink { MorningHomeView(alarmsOnly: true) } label: {
                        LayerRow(title: "起床アラーム", symbol: "alarm.fill", tint: .indigo,
                                 value: wakes.isEmpty ? (board.routine.alarms.contains(where: \.enabled) ? "自分で設定" : "なし") : wakes.map { model.hm($0.at) }.joined(separator: "・"))
                    }
                    .contextMenu {
                        if !wakes.isEmpty { Button("この日の起床だけ変える", systemImage: "alarm") { editingWake = true } }
                    }
                }
                // 自動で置いた朝の基準（出発の時刻の元）
                if let anchor = board.plan?.anchor, !anchor.id.hasPrefix("manual:") {
                    LayerRow(title: anchor.title, symbol: "calendar", tint: .red, value: model.hm(anchor.start))
                }
            }
            Section {
                Button(role: .destructive, action: onDelete) { Text("この朝を外す").frame(maxWidth: .infinity) }
            } footer: {
                if task.isAutoMorning { Text("外した日は、自動で置き直しません。") }
            }
        }
        .sheet(isPresented: $choosingSteps) {
            MorningStepSelectionView(day: day) { router.closeAll(); router.openTasks(.morningRun) }
        }
        .sheet(isPresented: $editingWake) { WakeDayEditor(day: day).environment(model) }
    }

    /// 日付と時刻（終わりは持ち物の確認まで。済んだ朝は実際の時刻）
    private var when: String {
        let name = model.shownTitle(task) == "朝" ? "" : task.title + "・"
        if let a = task.actualStart { return name + "\(model.time.dayLabel(a)) \(model.hm(a))〜\(task.actualEnd.map(model.hm) ?? "")" }
        guard let s = task.plannedStart else { return name + "時刻なし" }
        return name + "\(model.time.dayLabel(s)) \(model.hm(s))〜\(model.shownEnd(task).map(model.hm) ?? "")"
    }

    private func bagRow(_ b: MorningBoard) -> some View {
        LayerRow(title: "持ち物", symbol: "bag.fill", tint: .brown,
                 value: b.bag.map { $0.left == 0 ? "そろいました" : "\($0.total - $0.left)/\($0.total)" } ?? "なし",
                 strong: b.bag != nil, valueTint: b.bag?.left == 0 ? .green : nil)
    }

    private func start() {
        if let active = model.morning.active, active.taskID != task.id { router.closeAll(); router.openTasks(.morningRun) }
        else { model.startTask(task, router: router) }
    }
}

/// 清掃のタスクの詳細
struct CleaningTaskDetail: View {
    var task: MTTask
    var onDelete: () -> Void
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router

    var body: some View {
        let b = model.cleaning
        let now = model.now
        let neglected = b.neglected(now: now, time: model.time)
        List {
            Section {
                VStack(spacing: 10) {
                    Image(systemName: "sparkles").font(.system(size: 32, weight: .semibold)).foregroundStyle(.white)
                        .frame(width: 72, height: 72)
                        .background(Circle().fill(Color.teal.gradient))
                    Text(task.title).font(.title2.weight(.bold)).multilineTextAlignment(.center)
                    if let s = task.plannedStart {
                        Text("\(model.time.dayLabel(s)) \(model.hm(s))〜\(task.plannedEnd.map(model.hm) ?? "")").font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
            }
            .listRowBackground(Color.clear)

            Section {
                BigActionButton(title: b.active != nil ? "清掃を続ける" : "清掃を始める",
                                symbol: b.active != nil ? "arrow.forward.circle.fill" : "play.fill", tint: .teal, prominent: true) {
                    model.startTask(task, router: router)
                }
            }
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets())

            // やっていない場所（目標日を過ぎた順。上から5つ）
            Section {
                Button {
                    router.closeAll(); router.openTasks(.cleaning)
                } label: { Label("清掃マップを開く", systemImage: "map") }
                if neglected.isEmpty {
                    Label("どの場所も目標どおりです", systemImage: "checkmark.seal.fill").foregroundStyle(.green)
                } else {
                    ForEach(0..<min(5, neglected.count), id: \.self) { i in
                        let n = neglected[i]
                        HStack(spacing: 12) {
                            Image(systemName: n.area.symbol).foregroundStyle(.teal).frame(width: 24)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(n.item.name)
                                Text(n.area.name).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(n.overdue.map { "\($0)日過ぎ" } ?? "まだ一度も").font(.caption.weight(.semibold))
                                .foregroundStyle(n.overdue == nil ? Color.secondary : Color.orange)
                        }
                        .appearIn(delay: 0.05 * Double(i), rise: 6)
                    }
                }
            } header: { Text("今日やるとよい所") }

            // 場所ごとの達成：横にめくるカード（輪が目標どおりの割合まで伸びる）
            Section {
                CardCarousel(count: max(1, b.areas.count), height: 118) { i in
                    if b.areas.indices.contains(i) {
                        let a = b.areas[i]
                        let v = b.areaAchievement(a, now: now, time: model.time)
                        CarouselCard(title: a.name, symbol: a.symbol, tint: .teal, action: { router.closeAll(); router.openTasks(.cleaning) }) {
                            HStack(spacing: 14) {
                                AchievementRing(value: v ?? 0, tint: .teal).frame(width: 58, height: 58)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(v.map { "\(Int(($0 * 100).rounded()))%" } ?? "—").font(.title2.weight(.bold)).monospacedDigit()
                                    Text("目標どおり・\(a.items.count)項目").font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    } else {
                        CarouselCard(title: "場所", symbol: "house", tint: .teal) { Text("場所がありません").foregroundStyle(.secondary) }
                    }
                }
                .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 0))
                .listRowBackground(Color.clear)
            } header: { Text("場所") }

            if let last = b.history.first {
                Section("前回") {
                    LabeledContent("日にち", value: "\(model.time.dayLabel(last.startedAt)) \(model.hm(last.startedAt))")
                    let st = last.statuses(in: b.areas).map(\.status)
                    let c = CleaningSession.completion(st)
                    if c.total > 0 { LabeledContent("できた所", value: "\(c.done) / \(c.total)").monospacedDigit() }
                }
            }

            Section {
                Button(role: .destructive, action: onDelete) { Text("このタスクを削除").frame(maxWidth: .infinity) }
            }
        }
    }
}


/// 達成の輪（表示されたときに0から伸びる）
struct AchievementRing: View {
    var value: Double
    var tint: Color
    var lineWidth: CGFloat = 8
    @State private var shown = 0.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        ZStack {
            Circle().stroke(tint.opacity(0.15), lineWidth: lineWidth)
            Circle().trim(from: 0, to: shown).stroke(tint.gradient, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)).rotationEffect(.degrees(-90))
        }
        .onAppear { withAnimation(reduceMotion ? nil : .spring(response: 0.8, dampingFraction: 0.85).delay(0.1)) { shown = value } }
        .onChange(of: value) { _, v in withAnimation(.snappy) { shown = v } }
        .accessibilityHidden(true)
    }
}
