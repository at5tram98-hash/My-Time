import SwiftUI
import MyTimeCore

// MARK: - 朝のホーム（アラーム・工程・出発の目安）

struct MorningHomeView: View {
    @Environment(\.myTimeBeta) private var beta
    @Environment(AppModel.self) private var model
    @State private var running = false
    @State private var editingAlarm: MorningAlarm?
    @State private var addingStep = false
    @State private var newStepName = ""
    @State private var newStepGroup = "顔"
    @State private var awake = 0
    @AppStorage(AppModel.autoWakeKey) private var autoWake = true

    var body: some View {

        let r = model.morning
        return List {
            Section {
                Button { start() } label: {
                    Label(beta ? (r.active == nil ? "朝を始める" : "朝を続ける") : (r.active != nil ? "朝の準備を続ける" : "朝の準備を始める"), systemImage: r.active != nil ? "arrow.forward.circle.fill" : "play.fill")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .foregroundStyle(.white)
                        .background(Color.orange.gradient, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(PressableStyle())
                .accessibilityIdentifier("morning.start")
                .disabled(r.active == nil && r.enabledSteps.isEmpty)
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            } footer: {
                Text("押すと工程を1つずつ案内します。ロック画面とダイナミックアイランドからも「完了」できます。")
            }

            departureSection(r)

            Section {
                // カレンダーの朝と同じ計算結果から予約する。
                Toggle(isOn: Binding(get: { autoWake }, set: { v in
                    autoWake = v
                    model.scheduleNotifications()
                })) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("予定に合わせて自動で鳴らす")
                        Text("予定・タスク、移動、持ち物2分、準備の見込みから計算").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .tint(.orange)
                if beta {
                    NavigationLink { BetaWakeSettings() } label: {
                        Label("曜日・予告時刻の設定", systemImage: "alarm")
                    }
                    .accessibilityIdentifier("beta.morning.wake")
                }
                if autoWake && !beta {
                    let wakes = model.autoWakeAlarms.filter { !$0.first }.prefix(4)
                    if wakes.isEmpty {
                        Label("時刻を確定できる朝がありません", systemImage: "moon.zzz")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    ForEach(Array(wakes), id: \.key) { w in
                        HStack {
                            Text(model.time.dayLabel(w.day)).font(.subheadline).foregroundStyle(.secondary)
                            Spacer()
                            Text("\(model.hm(w.at - EpochMs(max(0, MorningAuto.firstAlarmLead)) * MINUTE))・\(model.hm(w.at))")
                                .font(.title3.weight(.semibold)).monospacedDigit()
                                .contentTransition(.numericText())
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                ForEach(r.alarms) { a in
                    Button { editingAlarm = a } label: { alarmRow(a) }
                        .buttonStyle(.plain)
                        .swipeActions { Button("削除", systemImage: "trash", role: .destructive) { deleteAlarm(a) } }
                        // 右へなぞってオン・オフ
                        .swipeActions(edge: .leading, allowsFullSwipe: true) {
                            Button {
                                var x = model.morning
                                if let i = x.alarms.firstIndex(where: { $0.id == a.id }) { x.alarms[i].enabled.toggle() }
                                model.saveMorning(x, message: a.enabled ? "アラームをオフにしました" : "アラームをオンにしました")
                            } label: { Label(a.enabled ? "オフ" : "オン", systemImage: a.enabled ? "alarm" : "alarm.fill") }
                            .tint(a.enabled ? .gray : .orange)
                        }
                }
                if r.alarms.count < MorningRoutine.maxAlarms {
                    Button("アラームを追加", systemImage: "plus.circle.fill") {
                        let last = r.alarms.last
                        let m = (last.map { $0.hour * 60 + $0.minute + 5 } ?? 7 * 60)
                        editingAlarm = MorningAlarm(hour: (m / 60) % 24, minute: m % 60, label: "第\(r.alarms.count + 1)アラーム")
                    }
                }
                if !r.alarms.isEmpty {
                    Button { Task { await AlarmService.markAwake(model: model); awake += 1 } } label: {
                        Label("起床完了（今日の残りのアラームを止める）", systemImage: "sun.max.fill")
                    }
                }
            } header: {
                Text("起床アラーム（最大3つ）")
            } footer: {
                Text(alarmFooter)
            }

            Section {
                ForEach(r.steps) { s in
                    NavigationLink { MorningStepEditor(stepId: s.id) } label: { stepRow(s, routine: r) }
                        // 右へなぞると、その工程を今朝から使う・使わない（削除はしない）
                        .swipeActions(edge: .leading, allowsFullSwipe: true) {
                            Button {
                                var x = model.morning
                                if let i = x.steps.firstIndex(where: { $0.id == s.id }) { x.steps[i].enabled.toggle() }
                                model.saveMorning(x, message: s.enabled ? "「\(s.name)」を使わないようにしました" : "「\(s.name)」を使うようにしました")
                            } label: { Label(s.enabled ? "使わない" : "使う", systemImage: s.enabled ? "pause.circle" : "play.circle") }
                            .tint(s.enabled ? .gray : .orange)
                        }
                }
                .onMove { from, to in
                    var x = model.morning
                    x.steps.move(fromOffsets: from, toOffset: to)
                    model.saveMorning(x, message: "工程を並べ替えました")
                }
                .onDelete { idx in
                    var x = model.morning
                    x.steps.remove(atOffsets: idx)
                    model.saveMorning(x, message: "工程を削除しました")
                }
                Button("工程を追加", systemImage: "plus") { newStepName = ""; addingStep = true }
            } header: {
                HStack {
                    Text("工程（\(r.enabledSteps.count)）")
                    Spacer()
                    EditButton().font(.caption).textCase(nil)
                }
            } footer: {
                Text("「編集」で並べ替え（ドラッグ）、左へなぞって削除。オフにした工程は飛ばします。平均は実際に計った時間だけで出し、目安は実測として扱いません。")
            }

            if !r.history.isEmpty {
                Section("最近の朝") {
                    let recent = Array(r.history.prefix(7))
                    let maxMs = max(1, recent.map { $0.elapsed(now: $0.finishedAt ?? $0.cancelledAt ?? $0.startedAt) }.max() ?? 1)
                    ForEach(recent) { run in
                        let ms = run.elapsed(now: run.finishedAt ?? run.cancelledAt ?? run.startedAt)
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(model.time.dayLabel(run.startedAt))
                                if run.cancelledAt != nil { Text("中断").foregroundStyle(.orange) }
                            }.font(.caption).foregroundStyle(.secondary).frame(width: 92, alignment: .leading)
                            GeometryReader { g in
                                Capsule().fill(Color.orange.gradient).frame(width: max(6, g.size.width * CGFloat(ms) / CGFloat(maxMs)))
                            }
                            .frame(height: 8)
                            Text(formatSeconds(ms)).font(.caption.weight(.semibold)).monospacedDigit().frame(width: 64, alignment: .trailing)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }

            Section {
                GlassSlider(value: Binding(get: { r.bufferMinutes }, set: { v in var x = model.morning; x.bufferMinutes = v; model.saveMorning(x) }),
                            steps: Array(stride(from: 0, through: 60, by: 5)), label: { $0 == 0 ? "ちょうど" : "\($0)分前" },
                            tint: .orange, symbol: "door.left.hand.open", title: "準備を終える（出発の）")
            }
        }
        .navigationTitle("朝")
        .refreshable { await model.refreshAll() }
        .navigationDestination(isPresented: $running) { MorningRunView() }
        .sheet(item: $editingAlarm) { a in MorningAlarmEditor(alarm: a).environment(model) }
        .alert("工程を追加", isPresented: $addingStep) {
            TextField("例：ヘアオイル", text: $newStepName)
            Button("顔に追加") { addStep("顔") }
            Button("髪に追加") { addStep("髪") }
            Button("その他に追加") { addStep("その他") }
            Button("キャンセル", role: .cancel) {}
        }
        .sensoryFeedback(.success, trigger: awake)
    }

    private var alarmFooter: String {
        let st = AlarmService.stateText
        if st == "許可済み" { return "時計アプリと同じアラームで鳴らします。マナーモードでも鳴ります。" }
        return "アラームの許可：\(st)。許可が無いときは通知で知らせます（マナーモードでは鳴らないことがあります）。"
    }

    @ViewBuilder
    private func departureSection(_ routine: MorningRoutine) -> some View {
        let anchor = model.nextMorningAnchor
        let day = beta ? model.now : (anchor?.start ?? model.now)
        let result = model.morningPlanning(on: day)
        let estimate = routine.estimate()
        Section("朝の時間") {
            if let plan = result.plan {
                LabeledContent(plan.anchor.kind == .task ? "基準のタスク" : "基準の予定", value: plan.anchor.title)
                LabeledContent("開始", value: model.hm(plan.anchor.start))
                LabeledContent(beta ? "準備（" + model.calendarMorning(on: day).status(at: model.now) + "）" : "準備", value: "\(model.hm(plan.start))〜\(model.hm(plan.end))")
                LabeledContent("移動開始", value: model.hm(plan.leaveAt))
                Text("持ち物確認2分・余裕\(plan.bufferMinutes)分を含めて配置します")
                    .font(.footnote).foregroundStyle(.secondary)
            } else if let issue = result.issue {
                Label(issue.message, systemImage: issue == .noAnchor ? "calendar" : "exclamationmark.circle")
                    .font(.subheadline).foregroundStyle(issue == .noAnchor ? Color.secondary : Color.orange)
            }
            LabeledContent("準備の見込み", value: estimate.unknown == 0 ? "約\(estimate.minutes)分" : "\(estimate.unknown)工程が未入力")
                .monospacedDigit()
        }
    }

    private func alarmRow(_ a: MorningAlarm) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(String(format: "%d:%02d", a.hour, a.minute)).font(.system(size: 34, weight: .light, design: .rounded)).monospacedDigit()
                    .foregroundStyle(a.enabled ? Color.primary : Color.secondary)
                Text((a.label.isEmpty ? "アラーム" : a.label) + "・" + (a.weekdays.isEmpty ? "毎日" : a.weekdays.map { DomainTime.weekdayJa[$0] }.joined()) + (a.snoozeMinutes > 0 ? "・スヌーズ\(a.snoozeMinutes)分" : ""))
                    .font(.caption).foregroundStyle(.secondary)
                if let n = a.next(after: model.now, time: model.time) {
                    Label(nextText(n), systemImage: "alarm").font(.caption2.weight(.semibold)).foregroundStyle(.orange)
                } else {
                    Text("オフ（鳴りません）").font(.caption2).foregroundStyle(.secondary)
                }
            }
            .opacity(a.enabled ? 1 : 0.55)
            .animation(Motion.pop, value: a.enabled)
            Spacer()
            Toggle("", isOn: Binding(get: { a.enabled }, set: { v in
                var x = model.morning
                if let i = x.alarms.firstIndex(where: { $0.id == a.id }) { x.alarms[i].enabled = v }
                model.saveMorning(x)
            }))
            .labelsHidden()
            .tint(.orange)
        }
        .foregroundStyle(.primary)
    }

    /// 「今日 7:00」「明日 7:00」「11月20日(金) 7:00」
    private func nextText(_ n: EpochMs) -> String {
        let t = model.time
        let d = t.isSameDay(n, model.now) ? "今日" : t.isSameDay(n, t.addDays(model.now, 1)) ? "明日" : t.dayLabel(n)
        return "次は\(d) \(model.hm(n))"
    }

    private func stepRow(_ s: MorningStep, routine: MorningRoutine) -> some View {
        HStack(spacing: 10) {
            Text(s.group).font(.caption2.weight(.bold)).foregroundStyle(.orange)
                .padding(.horizontal, 6).padding(.vertical, 2).background(Capsule().fill(Color.orange.opacity(0.14)))
            Text(s.name).foregroundStyle(s.enabled ? .primary : .secondary).strikethrough(!s.enabled)
            Spacer()
            if let a = routine.average(stepId: s.id) {
                Text("平均 \(formatSeconds(a.ms))").font(.caption).monospacedDigit().foregroundStyle(.secondary)
            } else if let p = s.plannedMinutes {
                Text("目安 \(p)分").font(.caption).foregroundStyle(.tertiary)
            }
        }
    }

    private func start() {
        if (beta && model.morning.active != nil) || model.startMorning() { running = true }
    }

    private func addStep(_ group: String) {
        var x = model.morning
        let name = newStepName.trimmingCharacters(in: .whitespaces)
        x.steps.append(MorningStep(name: name.isEmpty ? "新しい工程" : name, group: group))
        model.saveMorning(x, message: "工程を追加しました")
    }

    private func deleteAlarm(_ a: MorningAlarm) {
        var x = model.morning
        x.alarms.removeAll { $0.id == a.id }
        model.saveMorning(x, message: "アラームを削除しました")
    }
}

func formatSeconds(_ ms: EpochMs) -> String {
    let s = Int(ms / 1000)
    return s < 60 ? "\(s)秒" : "\(s / 60)分\(s % 60 == 0 ? "" : "\(s % 60)秒")"
}

// MARK: - アラームの編集

struct MorningAlarmEditor: View {
    @State var alarm: MorningAlarm
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let isNew = !model.morning.alarms.contains { $0.id == alarm.id }
        NavigationStack {
            Form {
                Section {
                    DatePicker("時刻", selection: Binding(get: {
                        Calendar.current.date(bySettingHour: alarm.hour, minute: alarm.minute, second: 0, of: Date()) ?? Date()
                    }, set: { d in
                        let c = Calendar.current.dateComponents([.hour, .minute], from: d)
                        alarm.hour = c.hour ?? 7; alarm.minute = c.minute ?? 0
                    }), displayedComponents: .hourAndMinute)
                    .datePickerStyle(.wheel)
                    .labelsHidden()
                    .frame(maxWidth: .infinity)
                }
                Section("繰り返し（選ばなければ毎日）") { WeekdayChips(selection: $alarm.weekdays) }
                Section {
                    TextField("ラベル", text: $alarm.label)
                    Picker("サウンド", selection: $alarm.sound) {
                        ForEach(AlarmService.sounds, id: \.label) { s in Text(s.label).tag(s.name) }
                    }
                    Button("音を試しに聞く", systemImage: "speaker.wave.2") { SoundPreview.play(alarm.sound) }
                    GlassSlider(value: $alarm.snoozeMinutes, steps: [0, 3, 5, 9, 10, 15], label: { $0 == 0 ? "なし" : "\($0)分" },
                                tint: .orange, symbol: "zzz", title: "スヌーズ")
                    Toggle("オン", isOn: $alarm.enabled).tint(.orange)
                }
                if !isNew {
                    Section {
                        Button("アラームを削除", role: .destructive) {
                            var x = model.morning
                            x.alarms.removeAll { $0.id == alarm.id }
                            model.saveMorning(x, message: "アラームを削除しました")
                            dismiss()
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
            }
            .navigationTitle(isNew ? "アラームを追加" : "アラームを編集")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("キャンセル") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("保存") { save(isNew: isNew) }.fontWeight(.semibold) }
            }
        }
    }

    private func save(isNew: Bool) {
        var x = model.morning
        if let i = x.alarms.firstIndex(where: { $0.id == alarm.id }) { x.alarms[i] = alarm }
        else if !x.addAlarm(alarm) { model.errorMessage = "アラームは3つまでです"; return }
        model.saveMorning(x, message: isNew ? "アラームを追加しました" : "アラームを変更しました")
        Task {
            if await !TaskAlarms.requestAuthorization() { _ = await NotificationScheduler.requestAuthorization() }
            await AlarmService.sync(model: model)
            model.scheduleNotifications()
        }
        dismiss()
    }
}

// MARK: - 工程の編集

struct MorningStepEditor: View {
    var stepId: String
    @Environment(AppModel.self) private var model

    var body: some View {
        let r = model.morning
        if let i = r.steps.firstIndex(where: { $0.id == stepId }) {
            let s = r.steps[i]
            Form {
                Section {
                    TextField("工程の名前", text: Binding(get: { s.name }, set: { v in update { $0.steps[i].name = v } }))
                    Picker("まとまり", selection: Binding(get: { s.group }, set: { v in update { $0.steps[i].group = v } })) {
                        ForEach(Array(Set(["顔", "髪", "その他", s.group])).sorted(), id: \.self) { Text($0).tag($0) }
                    }
                    Toggle("この工程を行う", isOn: Binding(get: { s.enabled }, set: { v in update { $0.steps[i].enabled = v } })).tint(.orange)
                }
                Section {
                    GlassSlider(value: Binding(get: { s.plannedMinutes ?? 0 }, set: { v in update { $0.steps[i].plannedMinutes = v == 0 ? nil : v } }),
                                steps: [0, 1, 2, 3, 4, 5, 7, 10, 12, 15, 20, 25, 30, 45, 60], label: { $0 == 0 ? "未設定" : "\($0)分" },
                                tint: .orange, symbol: "timer", title: "目安の時間")
                    if let a = r.average(stepId: s.id) {
                        LabeledContent("実測の平均", value: "\(formatSeconds(a.ms))（\(a.count)回）")
                    } else {
                        LabeledContent("実測の平均", value: "まだ記録がありません")
                    }
                } footer: { Text("出発の目安は実測の平均を優先し、記録が無いときだけ目安を使います。") }
            }
            .navigationTitle(s.name)
            .navigationBarTitleDisplayMode(.inline)
        } else {
            ContentUnavailableView("工程が見つかりません", systemImage: "questionmark")
        }
    }

    private func update(_ f: (inout MorningRoutine) -> Void) {
        var x = model.morning
        f(&x)
        model.saveMorning(x)
    }
}

// MARK: - 実行中の朝

struct MorningRunView: View {
    @Environment(\.myTimeBeta) private var beta
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .largeTitle) private var predictionSize = 54
    @State private var feedback = 0
    @State private var finished: MorningRun?
    @State private var belongingsRun: MorningRun?
    @State private var confirmPause = false

    var body: some View {
        Group {
            if let run = model.morning.active {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    let now = model.time.ms(context.date)
                    running(run, now: now)
                }
            } else if let finished {
                summary(finished)
            } else {
                ContentUnavailableView("実行中の準備はありません", systemImage: "sun.max",
                                       description: Text("朝の画面から準備を始められます。過去の記録は「最近の朝」から確認できます。"))
            }
        }
        .navigationTitle(beta ? "朝" : "朝の準備")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(beta ? .hidden : .automatic, for: .tabBar)
        .toolbar {
            if model.morning.active != nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("閉じる", systemImage: "ellipsis.circle") { confirmPause = true }
                        .accessibilityLabel("準備を一時停止して閉じる")
                }
            }
        }
        .confirmationDialog("準備を一時停止しますか？", isPresented: $confirmPause, titleVisibility: .visible) {
            Button("一時停止して閉じる") {
                if let run = model.morning.active,
                   model.controlMorning(runID: run.id, index: run.index, action: .pause) { dismiss() }
            }
            Button("続ける", role: .cancel) {}
        }
        .navigationDestination(item: $belongingsRun) { run in
            if let end = run.finishedAt {
                BelongingsView(checkContext: .morning(runID: run.id, finishedAt: end))
            }
        }
        .sensoryFeedback(.success, trigger: feedback)
    }

    private func running(_ run: MorningRun, now: EpochMs) -> some View {
        let routine = model.morning
        let forecast = routine.forecast(run: run, now: now)
        return List {
            Section {
                HStack(alignment: .center, spacing: 20) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(forecast.isPaused ? "再開後の残り" : "終了予測").font(.subheadline).foregroundStyle(.secondary)
                        if let end = forecast.estimatedFinishAt {
                            Text(model.hm(end)).font(.system(size: predictionSize, weight: .light)).monospacedDigit()
                                .contentTransition(.numericText()).minimumScaleFactor(0.65).lineLimit(1)
                            Text("あと約\(forecast.remainingMinutes)分").font(.subheadline).foregroundStyle(.orange)
                        } else if forecast.unknownSteps > 0 {
                            Text("未確定").font(.largeTitle.weight(.light))
                            Text("\(forecast.unknownSteps)工程の時間が未入力").font(.footnote).foregroundStyle(.secondary)
                        } else {
                            Text("約\(forecast.remainingMinutes)分").font(.largeTitle.weight(.light)).monospacedDigit()
                            Text("一時停止中").font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 0)
                    ZStack {
                        Circle().stroke(.quaternary, lineWidth: 5)
                        Circle().trim(from: 0, to: Double(run.doneCount) / Double(max(1, run.steps.count)))
                            .stroke(.orange, style: StrokeStyle(lineWidth: 5, lineCap: .round)).rotationEffect(.degrees(-90))
                        Text("\(run.doneCount)/\(run.steps.count)").font(.headline).monospacedDigit()
                    }
                    .frame(width: 66, height: 66)
                    .accessibilityLabel("\(run.steps.count)工程中\(run.doneCount)工程が完了")
                }
                .padding(.vertical, 8)
                LabeledContent("準備の経過", value: formatSeconds(run.elapsed(now: now))).monospacedDigit()
                if let anchor = model.nextMorningAnchor, let end = forecast.estimatedFinishAt {
                    let target = anchor.start - EpochMs((anchor.travelMinutes ?? 0) + MorningAuto.belongingsMinutes + routine.bufferMinutes) * MINUTE
                    let margin = Int((target - end) / MINUTE)
                    LabeledContent(anchor.kind == .task ? "次のタスクまで" : "次の予定まで") {
                        Text(margin >= 0 ? "余裕\(margin)分" : "\(-margin)分不足")
                            .foregroundStyle(margin >= 0 ? Color.secondary : Color.orange)
                    }
                }
            }
            if run.needsReview(now: now) {
                Section {
                    Label("前回から長く時間が空いています。記録を確認して、再開または終了してください。", systemImage: "clock.badge.exclamationmark")
                        .font(.subheadline).foregroundStyle(.orange)
                }
            }
            Section("準備のステップ") {
                ForEach(Array(run.steps.enumerated()), id: \.element.id) { index, step in
                    HStack(spacing: 12) {
                        Image(systemName: index < run.index ? "checkmark.circle.fill" : index == run.index ? "circle.inset.filled" : "circle")
                            .foregroundStyle(index < run.index ? Color.green : index == run.index ? Color.orange : Color.secondary)
                            .font(.title3)
                            .symbolEffect(.bounce, value: run.doneCount)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(step.name).font(index == run.index ? .headline : .body)
                                .foregroundStyle(index < run.index ? .secondary : .primary)
                            if index == run.index {
                                Text(run.isPaused ? "一時停止中" : "いまの準備").font(.caption).foregroundStyle(.orange)
                            }
                        }
                        Spacer(minLength: 8)
                        if index < run.index { Text("完了").font(.caption).foregroundStyle(.secondary) }
                        else if let duration = routine.estimatedDuration(of: step) {
                            Text("約\(max(1, Int((duration + MINUTE - 1) / MINUTE)))分").font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                        }
                    }
                    .padding(.vertical, index == run.index ? 6 : 0)
                    .accessibilityElement(children: .combine)
                }
                if run.steps.isEmpty { Text("準備の工程がありません").foregroundStyle(.secondary) }
            }
        }
        .listStyle(.insetGrouped)
        .animation(reduceMotion ? nil : .snappy(duration: 0.35), value: run.index)
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 10) {
                Button {
                    if let step = run.current {
                        if let result = model.advanceMorning(runID: run.id, stepID: step.id) { didAdvance(result) }
                    } else if let result = model.completeMorning(runID: run.id) { didAdvance(result) }
                } label: {
                    Label(run.next == nil ? "準備を完了" : "このステップを完了", systemImage: "checkmark")
                        .frame(maxWidth: .infinity, minHeight: 28)
                }
                .buttonStyle(.borderedProminent).controlSize(.large).tint(.orange)
                .accessibilityIdentifier("morning.completeStep")
                HStack {
                    Button("戻る", systemImage: "chevron.backward") {
                        _ = model.controlMorning(runID: run.id, index: run.index, action: .back)
                    }.disabled(run.index == 0)
                    Spacer()
                    Button(run.isPaused ? "再開" : "一時停止", systemImage: run.isPaused ? "play.fill" : "pause.fill") {
                        _ = model.controlMorning(runID: run.id, index: run.index, action: run.isPaused ? .resume : .pause)
                    }
                    Spacer()
                    Button("スキップ", systemImage: "forward.end") {
                        if let step = run.current, let result = model.advanceMorning(runID: run.id, stepID: step.id, skipped: true) { didAdvance(result) }
                    }.disabled(run.current == nil)
                }
                .font(.subheadline).buttonStyle(.borderless).controlSize(.regular)
                .frame(minHeight: 32)
            }
            .padding(.horizontal, 20).padding(.vertical, 12)
            .background(.regularMaterial)
        }
    }

    private func didAdvance(_ run: MorningRun) {
        feedback += 1
        guard let end = run.finishedAt else { return }
        finished = run
        let context = BelongingsCheckContext.morning(runID: run.id, finishedAt: end)
        let hasItems = !model.belongingsItems(for: context).isEmpty
        // claim を保存できた時だけ自動遷移。戻る・再描画・再起動では再実行しない。
        if let claimed = model.consumeMorningBelongings(runID: run.id), hasItems { belongingsRun = claimed }
    }

    private func summary(_ run: MorningRun) -> some View {
        List {
            Section {
                VStack(spacing: 10) {
                    Image(systemName: "checkmark.circle.fill").font(.largeTitle).foregroundStyle(.green)
                    Text("準備が整いました").font(.title2.weight(.semibold))
                    Text("合計 \(formatSeconds(run.elapsed(now: run.finishedAt ?? run.startedAt)))").foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity).padding(.vertical)
                if let end = run.finishedAt {
                    LabeledContent("準備終了", value: model.hm(end)).monospacedDigit()
                    if let taskID = run.taskID, let task = model.repo.task(taskID), let taskEnd = task.actualEnd {
                        LabeledContent("タスク終了", value: model.hm(taskEnd)).monospacedDigit()
                    }
                }
            }
            if let end = run.finishedAt {
                Section {
                    NavigationLink {
                        BelongingsView(checkContext: .morning(runID: run.id, finishedAt: end))
                    } label: { Label("持ち物を確認", systemImage: "bag") }
                }
            }
            Section("工程の記録") {
                ForEach(run.records, id: \.stepId) { record in
                    LabeledContent(record.name, value: record.skipped ? "未計測" : formatSeconds(record.ms))
                }
            }
            Section { Button("閉じる") { dismiss() } }
        }
        .listStyle(.insetGrouped)
    }
}
