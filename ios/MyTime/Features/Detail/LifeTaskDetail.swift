import SwiftUI
import MyTimeCore

// MARK: - 種類ごとのタスクの詳細（朝・清掃）
//
// 進み具合の輪・実績の％・遅れ・作業した時間は出さない（朝や清掃には合わない）。
// その種類でいま知りたいことだけを、上から順に：
// - 朝：予定・タスクを基準にした配置・終了予測・工程・共通の実績時刻
// - 清掃：やっていない場所（目標日を過ぎた順）・場所ごとの達成・前回の清掃

/// 朝のタスクの詳細。準備画面と同じ関連ID・見込み・実績を表示する。
struct MorningTaskDetail: View {
    @Environment(\.myTimeBeta) private var beta
    var task: MTTask
    var onDelete: () -> Void
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router

    var body: some View {
        let routine = model.morning
        let est = routine.estimate()
        let result = model.morningPlanning(on: task.plannedStart ?? task.actualStart ?? model.now)
        let run = routine.active.flatMap { $0.taskID == task.id ? $0 : nil }
        let wakes = model.autoWakeAlarms.filter { model.time.isSameDay($0.day, task.plannedStart ?? model.now) }
        return List {
            // 見出し：朝日の丸・名前・時刻（前と同じ形）
            Section {
                VStack(spacing: 10) {
                    Image(systemName: "sunrise.fill").font(.system(size: 34, weight: .semibold)).foregroundStyle(.white)
                        .frame(width: 72, height: 72)
                        .background(Circle().fill(Color.orange.gradient))
                        .popIn()
                    Text(task.title).font(.title2.weight(.bold))
                    if let s = task.plannedStart {
                        Text("\(model.time.dayLabel(s)) \(model.hm(s))〜\(task.plannedEnd.map(model.hm) ?? "")").font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                    }
                    if let a = task.actualStart {
                        Text("実際は \(model.hm(a))〜\(task.actualEnd.map(model.hm) ?? "")").font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    }
                    if task.isAutoMorning, !task.isDone, let plan = result.plan {
                        Label("\(model.hm(plan.anchor.start))の「\(plan.anchor.title)」に合わせて自動で置きました", systemImage: "wand.and.stars")
                            .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
            }
            .listRowBackground(Color.clear)

            if !task.isDone {
                Section {
                    BigActionButton(title: run != nil ? "朝の準備を続ける" : "朝の準備を始める",
                                    symbol: run != nil ? "arrow.forward.circle.fill" : "play.fill", tint: .orange, prominent: true) {
                        if let active = routine.active, active.taskID != task.id { router.closeAll(); router.openTasks(.morningRun) }
                        else { model.startTask(task, router: router) }
                    }
                    .disabled(run == nil && routine.enabledSteps.isEmpty)
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            } else if let completed = routine.history.first(where: { $0.taskID == task.id }), let end = completed.finishedAt {
                Section {
                    NavigationLink { BelongingsView(checkContext: .morning(runID: completed.id, finishedAt: end)) } label: {
                        Label("この朝の持ち物チェック", systemImage: "bag")
                    }
                }
            }

            // 実行中：いまの工程と、何工程目か・終わりの見込み
            if let run, let c = run.current {
                Section("いま") {
                    HStack {
                        Text(c.name).font(.headline)
                        Spacer()
                        Text("\(run.index + 1) / \(run.steps.count)").font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(.orange)
                    }
                    TimelineView(.periodic(from: .now, by: 15)) { context in
                        let forecast = routine.forecast(run: run, now: model.time.ms(context.date))
                        LabeledContent("終わる見込み", value: forecast.estimatedFinishAt.map(model.hm) ?? (run.isPaused ? "一時停止中" : "未確定")).monospacedDigit()
                    }
                }
            }

            // 朝のまとめ（出発・起床・準備の見込み）を横にめくるカードに
            if !task.isDone {
                Section {
                    CardCarousel(count: 3, height: 128) { i in
                        switch i {
                        case 0:
                            CarouselCard(title: "出発の目安", symbol: "figure.walk.departure", tint: .orange) {
                                if let plan = result.plan {
                                    Text("\(model.hm(plan.leaveAt))に出発").font(.title2.weight(.bold)).monospacedDigit()
                                    Text("\(model.hm(plan.anchor.start)) \(plan.anchor.title)").font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                                } else {
                                    Text(result.issue?.message ?? "この日は予定がありません").font(.subheadline).foregroundStyle(.secondary)
                                }
                            }
                        case 1:
                            CarouselCard(title: "起床アラーム", symbol: "alarm.fill", tint: .orange) {
                                if wakes.isEmpty {
                                    Text(routine.alarms.contains(where: \.enabled) ? "自分で決めたアラームで鳴らします" : "鳴らすアラームはありません")
                                        .font(.subheadline).foregroundStyle(.secondary)
                                } else {
                                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                                        ForEach(wakes, id: \.key) { w in
                                            VStack(alignment: .leading, spacing: 0) {
                                                Text(model.hm(w.at)).font(.title2.weight(.bold)).monospacedDigit()
                                                Text(w.first ? "1つ目" : "起きる時刻").font(.caption2).foregroundStyle(.secondary)
                                            }
                                        }
                                    }
                                    Text("予定に合わせて自動").font(.caption2).foregroundStyle(.tertiary)
                                }
                            }
                        default:
                            CarouselCard(title: "準備にかかる見込み", symbol: "timer", tint: .blue) {
                                Text(est.minutes > 0 && est.unknown == 0 ? "約\(est.minutes)分" : "—").font(.title2.weight(.bold)).monospacedDigit()
                                Text(est.unknown > 0 ? "時間の分からない工程が\(est.unknown)つ" : "工程 \(routine.enabledSteps.count)つ")
                                    .font(.subheadline).foregroundStyle(.secondary)
                                if let plan = result.plan { Text("\(model.hm(plan.start))〜\(model.hm(plan.end))に準備").font(.caption2).foregroundStyle(.tertiary) }
                            }
                        }
                    }
                    .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 0))
                    .listRowBackground(Color.clear)
                }
            }

            // 工程（見込みの時間つき）
            Section {
                ForEach(run?.steps ?? routine.enabledSteps) { step in
                    HStack {
                        Text(step.name)
                        Spacer()
                        if let d = routine.estimatedDuration(of: step) {
                            Text("約\(max(1, Int((d + MINUTE - 1) / MINUTE)))分").foregroundStyle(.secondary).monospacedDigit()
                        }
                    }
                    .font(.subheadline)
                }
                Button("工程とアラームを編集", systemImage: "slider.horizontal.3") { router.closeAll(); router.openTasks(.morning) }
            } header: {
                Text("工程（\(routine.enabledSteps.count)）")
            }

            Section {
                Button(role: .destructive, action: onDelete) { Text("この朝を外す").frame(maxWidth: .infinity) }
            } footer: {
                if task.isAutoMorning { Text("外した日は、自動で置き直しません。") }
            }
        }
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
