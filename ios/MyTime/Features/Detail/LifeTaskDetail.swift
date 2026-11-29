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
        let result = model.morningPlanning(on: task.plannedStart ?? task.actualStart ?? model.now)
        let run = routine.active.flatMap { $0.taskID == task.id ? $0 : nil }
        return List {
            Section {
                Label(beta ? "朝" : task.title, systemImage: "sun.max.fill").font(.title2.weight(.semibold)).foregroundStyle(.orange)
                if let start = task.plannedStart {
                    LabeledContent("予定", value: "\(model.hm(start))〜\(task.plannedEnd.map(model.hm) ?? "—")").monospacedDigit()
                }
                if let start = task.actualStart { LabeledContent("実際の開始", value: model.hm(start)).monospacedDigit() }
                if let end = task.actualEnd { LabeledContent("準備・タスク終了", value: model.hm(end)).monospacedDigit() }
                if task.isAutoMorning, !task.isDone {
                    Label(MorningAuto.canReposition(task) ? "予定・タスクと準備の見込みから自動配置" : "開始済み・手動調整した時刻を保持しています", systemImage: "wand.and.stars")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            if !task.isDone {
                Section {
                    if beta {
                        Button {
                            if let active = routine.active, active.taskID != task.id {
                                router.closeAll()
                                router.openTasks(.morningRun)
                            } else { model.startTask(task, router: router) }
                        } label: {
                            Label(run == nil ? "朝を始める" : "朝を続ける", systemImage: run == nil ? "play.fill" : "arrow.forward.circle.fill")
                                .font(.headline).foregroundStyle(.white)
                                .frame(maxWidth: .infinity, minHeight: 50)
                                .background(Color.orange.gradient, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .buttonStyle(PressableStyle())
                        .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
                    } else {
                        Button {
                            model.startTask(task, router: router)
                        } label: {
                            Label(run != nil ? "準備を続ける" : "準備を始める", systemImage: run != nil ? "arrow.forward.circle" : "play.fill")
                                .frame(maxWidth: .infinity, minHeight: 36)
                        }
                        .buttonStyle(.borderedProminent).controlSize(.large).tint(.orange)
                    }
                }
            } else if let completed = routine.history.first(where: { $0.taskID == task.id }), let end = completed.finishedAt {
                Section {
                    NavigationLink { BelongingsView(checkContext: .morning(runID: completed.id, finishedAt: end)) } label: {
                        Label("この朝の持ち物チェック", systemImage: "bag")
                    }
                }
            }
            if let run {
                Section("進行中") {
                    if let current = run.current { LabeledContent("いまの準備", value: current.name) }
                    LabeledContent("完了した工程", value: "\(run.doneCount) / \(run.steps.count)")
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        let forecast = routine.forecast(run: run, now: model.time.ms(context.date))
                        LabeledContent("終了予測", value: forecast.estimatedFinishAt.map(model.hm) ?? (run.isPaused ? "一時停止中" : "未確定"))
                            .monospacedDigit()
                    }
                }
            }
            if !task.isDone {
                Section("準備の計画") {
                    if let plan = result.plan {
                        LabeledContent(plan.anchor.kind == .task ? "基準のタスク" : "基準の予定", value: plan.anchor.title)
                        LabeledContent("基準の開始", value: model.hm(plan.anchor.start))
                        LabeledContent("移動開始", value: model.hm(plan.leaveAt))
                        Text("持ち物2分・余裕\(plan.bufferMinutes)分を確保します").font(.footnote).foregroundStyle(.secondary)
                    } else if let issue = result.issue {
                        Text(issue.message).font(.subheadline).foregroundStyle(.secondary)
                    }
                    let alarms = model.autoWakeAlarms.filter { model.time.isSameDay($0.day, task.plannedStart ?? model.now) }
                    ForEach(alarms, id: \.key) { alarm in
                        LabeledContent(alarm.first ? "1つ目のアラーム" : "起床アラーム", value: model.hm(alarm.at)).monospacedDigit()
                    }
                }
            }
            Section("準備の工程") {
                ForEach(run?.steps ?? routine.enabledSteps) { step in
                    LabeledContent(step.name) {
                        if let duration = routine.estimatedDuration(of: step) {
                            Text("約\(max(1, Int((duration + MINUTE - 1) / MINUTE)))分").monospacedDigit()
                        } else { Text("時間を設定").foregroundStyle(.secondary) }
                    }
                }
                Button("工程とアラームを編集", systemImage: "slider.horizontal.3") { router.closeAll(); router.openTasks(.morning) }
            }
            Section {
                Button("この朝を外す", role: .destructive, action: onDelete)
            } footer: {
                if task.isAutoMorning { Text("外した日は、自動で置き直しません。") }
            }
        }
        .listStyle(.insetGrouped)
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
