import SwiftUI
import MyTimeCore

// MARK: - 朝のホーム（アラーム・工程・出発の目安）

struct MorningHomeView: View {
    @Environment(\.myTimeBeta) private var beta
    @Environment(AppModel.self) private var model
    @State private var running = false
    @State private var choosingSteps = false
    @State private var editingAlarm: MorningAlarm?
    @State private var addingStep = false
    @State private var newStepName = ""
    @State private var newStepGroup = "顔"
    @State private var awake = 0
    @AppStorage(AppModel.autoWakeKey) private var autoWake = true
    @State private var customizing = false
    /// 出すまとまり（「朝をカスタマイズ」で選ぶ）
    @AppStorage("morning.showDeparture") private var showDeparture = true
    @AppStorage("morning.showAlarms") private var showAlarms = true
    @AppStorage("morning.showHistory") private var showHistory = true
    @AppStorage("morning.historyDays") private var historyDays = 7
    @AppStorage(Prefs.bringAlarm) private var bringAlarm = true
    @AppStorage(Prefs.bringAlarmLead) private var bringAlarmLead = 10
    @AppStorage(Prefs.bringLayers) private var bringLayers = true
    @AppStorage(Prefs.morningNudge) private var morningNudge = true
    @AppStorage(WakeProof.key) private var wakeProof = WakeProof.shake.rawValue
    @AppStorage(Prefs.morningShake) private var morningShake = true
    @AppStorage(Prefs.morningAssistant) private var morningAssistant = true
    @AppStorage(Prefs.morningCountdown) private var morningCountdown = true
    @AppStorage(Prefs.myClock) private var myClock = true
    @AppStorage(Prefs.morningFlip) private var morningFlip = true
    @AppStorage(Prefs.morningSpeak) private var morningSpeak = false
    @AppStorage(FocusMode.morningKey) private var lockMorning = true
    /// 自動の起床アラームを編集している日
    @State private var editingWakeDay: EpochMs?
    /// 起床アラームだけを出す（朝の画面の「起床アラーム」の行から開く詳細）
    var alarmsOnly = false
    /// 朝の画面の行から開く詳細（工程の計画・最近の朝）
    var only: Part?
    enum Part { case steps, history }
    private var detail: Bool { alarmsOnly || only != nil }

    var body: some View {

        let r = model.morning
        return List {
            if detail {
                // 詳細：下のそれぞれのまとまりだけ
            } else if !beta {
                // 今朝のようす：進み具合・いまの工程・終わる時刻の見込み・出発までの余裕・始める／続けるボタン
                Section {
                    MorningTodayHero(onStart: start)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }
            } else {
            Section {
                Button { start() } label: {
                    Label(beta ? (r.active == nil ? "朝を始める" : "朝を続ける") : (r.active != nil ? "朝の準備を続ける" : "朝の準備を始める"), systemImage: r.active != nil ? "arrow.forward.circle.fill" : "play.fill")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .foregroundStyle(.white)
                        .background(Color.orangeFill.gradient, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(PressableStyle())
                .accessibilityIdentifier("morning.start")
                .disabled(r.active == nil && r.enabledSteps.isEmpty)
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            } footer: {
                Text("押すと工程を1つずつ案内します。ロック画面とダイナミックアイランドからも「完了」できます。")
            }
            }

            if !detail && (beta || showDeparture) { departureSection(r) }
            if !detail {
                // 1段目は値だけ。アラーム・工程・履歴の中身は進んだ先で
                Section {
                    if !beta && showAlarms {
                        NavigationLink { MorningHomeView(alarmsOnly: true) } label: { alarmSummaryRow(r) }
                    }
                    if !beta {
                        NavigationLink { MorningHomeView(only: .steps) } label: {
                            let e = r.estimate()
                            LayerRow(title: "工程の計画", symbol: "list.number", tint: .orange,
                                     value: "\(r.enabledSteps.count)工程" + (e.unknown == 0 && !r.enabledSteps.isEmpty ? "・約\(e.minutes)分" : ""))
                        }
                    }
                    if r.active == nil {
                        Button { choosingSteps = true } label: { LayerRow(title: "日付を選んで工程を決める", symbol: "checklist", tint: .blue,
                                                                                  value: model.morningDaySteps.ids(on: model.now, time: model.time) == nil ? nil : "今日 \(model.morning(on: model.now).enabledSteps.count)工程") }
                            .disabled(r.enabledSteps.isEmpty)
                            .accessibilityIdentifier("morning.chooseSteps")
                    }
                    NavigationLink { MorningWeekView() } label: { LayerRow(title: "今後の朝を確認", symbol: "calendar", tint: .indigo) }
                    if !beta && !r.history.isEmpty && showHistory {
                        NavigationLink { MorningHomeView(only: .history) } label: {
                            LayerRow(title: "最近の朝", symbol: "chart.bar.fill", tint: .teal, value: "\(min(historyDays, r.history.count))回")
                        }
                    }
                }
            }
            if !detail {
                Section {
                    Toggle(isOn: $lockMorning) { LayerRow(title: "Device Control", symbol: "lock.iphone", tint: .red) }
                        .tint(.red)
                        .onChange(of: lockMorning) { _, on in
                            FocusMode.shared.reconcile(model: model); model.scheduleNotifications()
                            if on { Task { await FocusMode.shared.requestAccess() } }
                        }
                    if lockMorning { DeviceControlLink() }
                } footer: { Text("準備を始める時刻から、作業完了までアプリを制限します。") }
            }
            if alarmsOnly || beta {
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
                } else {
                    NavigationLink { MorningWakeOptionsView() } label: {
                        Label("自動アラームの曜日と予告", systemImage: "calendar.badge.clock")
                    }
                    .accessibilityIdentifier("morning.wake.options")
                }
                if autoWake && !beta {
                    // 自動の計算（補正の前）を日ごとに。押すと「この回だけ」時刻を変える・オフにできる
                    let computed = model.autoWakeAlarmsComputed
                    let applied = model.autoWakeAlarms
                    let days = Array(Set(computed.map(\.day))).sorted().prefix(4)
                    if days.isEmpty {
                        Label("時刻を確定できる朝がありません", systemImage: "moon.zzz")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    ForEach(Array(days), id: \.self) { day in
                        let pair = computed.filter { $0.day == day }
                        Button { editingWakeDay = day } label: {
                            HStack {
                                Text(model.time.dayLabel(day)).font(.subheadline).foregroundStyle(.secondary)
                                Spacer()
                                Text(pair.sorted { $0.at < $1.at }.map { w in
                                    let a = applied.first { $0.stableKey == w.stableKey }
                                    return a.map { model.hm($0.at) + ($0.adjusted ? "＊" : "") } ?? "オフ"
                                }.joined(separator: "・"))
                                    .font(.title3.weight(.semibold)).monospacedDigit()
                                    .foregroundStyle(.primary)
                                    .contentTransition(.numericText())
                                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityElement(children: .combine)
                        .accessibilityHint("押すと、この日の起床アラームを変えられます")
                    }
                    if applied.contains(where: \.adjusted) || computed.count != applied.count {
                        Text("＊はこの回だけ時刻を変えたアラームです").font(.caption).foregroundStyle(.secondary)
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
                if !r.alarms.isEmpty || autoWake {
                    Button { Task { await AlarmService.markAwake(model: model); awake += 1 } } label: {
                        let stopped = model.wakeRule.awakeAt.map { model.time.isSameDay($0, model.now) } == true
                        Label(stopped ? "起床完了済み" : "起床完了（今日の残りのアラームを止める）", systemImage: "sun.max.fill")
                    }
                    .disabled(model.wakeRule.awakeAt.map { model.time.isSameDay($0, model.now) } == true)
                }
            } header: {
                Text("起床アラーム（最大3つ）")
            } footer: {
                Text(alarmFooter)
            }
            }

            if only == .steps || (beta && !detail) {
            Section {
                let starts = stepStarts(r)
                ForEach(r.steps) { s in
                    NavigationLink { MorningStepEditor(stepId: s.id) } label: {
                        if beta { stepRow(s, routine: r) } else { stepTimelineRow(s, routine: r, start: starts[s.id], last: s.id == r.steps.last?.id) }
                    }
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
                    Text("工程の計画（\(r.enabledSteps.count)）")
                    // 合計の見込み（実測の平均か目安）
                    if !beta {
                        let e = r.estimate()
                        Text(e.unknown == 0 ? "・約\(e.minutes)分" : "")
                            .monospacedDigit().contentTransition(.numericText())
                    }
                    Spacer()
                    EditButton().font(.caption).textCase(nil)
                }
            } footer: {
                Text("左の時刻と長さは、次の朝の計画上の見込みです（今回の実績ではありません。実績は「最近の朝」で見られます）。「編集」で並べ替え（ドラッグ）、左へなぞって削除。オフにした工程は飛ばします。平均は実際に計った時間だけで出し、目安は実測として扱いません。")
            }
            }

            if !r.history.isEmpty && (only == .history || (beta && !detail)) {
                Section(beta ? "最近の朝" : "最近の朝（\(historyDays)回）") {
                    let recent = Array(r.history.prefix(beta ? 7 : historyDays))
                    let maxMs = max(1, recent.map { $0.elapsed(now: $0.finishedAt ?? $0.cancelledAt ?? $0.startedAt) }.max() ?? 1)
                    ForEach(recent) { run in
                        let ms = run.elapsed(now: run.finishedAt ?? run.cancelledAt ?? run.startedAt)
                        NavigationLink {
                            MorningRecordView(run: run)
                        } label: {
                            HStack(spacing: 10) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(model.time.dayLabel(run.startedAt))
                                    if run.cancelledAt != nil { Text("中断").foregroundStyle(.orange) }
                                    else if run.skippedCount > 0 { Text("\(run.skippedCount)工程スキップ").foregroundStyle(.secondary) }
                                }.font(.caption).foregroundStyle(.secondary)
                                GeometryReader { g in
                                    Capsule().fill(Color.orange.gradient.opacity(run.cancelledAt != nil ? 0.4 : 1))
                                        .frame(width: min(g.size.width, max(6, g.size.width * CGFloat(ms) / CGFloat(maxMs))))
                                }
                                .frame(height: 8)
                                Text(formatSeconds(ms)).font(.caption.weight(.semibold)).monospacedDigit()
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
            }

            // 出発の何分前に終えるか（ベータ以外は右上の「朝をカスタマイズ」へ）
            if beta {
            Section {
                GlassSlider(value: Binding(get: { r.bufferMinutes }, set: { v in var x = model.morning; x.bufferMinutes = v; model.saveMorning(x) }),
                            steps: Array(stride(from: 0, through: 60, by: 5)), label: { $0 == 0 ? "ちょうど" : "\($0)分前" },
                            tint: .orange, symbol: "door.left.hand.open", title: "準備を終える（出発の）")
            }
            }
        }
        .navigationTitle(alarmsOnly ? "起床アラーム" : only == .steps ? "工程の計画" : only == .history ? "最近の朝" : "朝")
        .navigationBarTitleDisplayMode(detail ? .inline : .automatic)
        .toolbar {
            if !beta && !detail {
                ToolbarItem(placement: .primaryAction) {
                    Button { customizing = true } label: { Image(systemName: "slider.horizontal.3") }
                        .accessibilityLabel("朝をカスタマイズ")
                }
            }
        }
        .sheet(isPresented: $customizing) {
            NavigationStack {
                Form {
                    Section("出すもの") {
                        Toggle(isOn: $showDeparture) { Label("出発と準備の見込み", systemImage: "figure.walk.departure") }
                        Toggle(isOn: $showAlarms) { Label("起床アラーム", systemImage: "alarm") }
                        Toggle(isOn: $showHistory) { Label("最近の朝", systemImage: "chart.bar.fill") }
                    }
                    if showHistory {
                        Picker("最近の朝の回数", selection: $historyDays) { Text("7回").tag(7); Text("14回").tag(14); Text("30回").tag(30) }
                    }
                    Section {
                        Toggle(isOn: $morningShake) { Label("振ると次の工程へ", systemImage: "iphone.radiowaves.left.and.right") }
                        Toggle(isOn: $morningFlip) { Label("画面を伏せると次の工程へ", systemImage: "iphone.gen3.slash") }
                        Toggle(isOn: $morningSpeak) { Label("工程の名前を読み上げる", systemImage: "speaker.wave.2.fill") }
                    } header: { Text("さわらずに進める") } footer: {
                        Text("手がぬれている・ふさがっているときに。朝の準備の画面で使えます。読み上げは「音声案内」がオンで、イヤホンがつながっているときだけ話します。")
                    }
                    Section {
                        Toggle(isOn: $morningAssistant) { Label("Morning Assistant", systemImage: "bell.and.waves.left.and.right.fill") }
                        Toggle(isOn: $myClock) { Label("My Clock", systemImage: "clock.badge.fill") }
                    } header: { Text("時間どおりに") } footer: {
                        Text("Morning Assistant：準備中、出発の30・20・15・10・5・3・1分前と出発の時刻にチャイムと声で知らせ、工程が目安を過ぎたら教えます（スピーカーでも鳴ります）。My Clock：朝・夜・持ち物確認の5分前から画面の下で秒を数え、10秒前からカチッと鳴らします。")
                    }
                    Section {
                        Toggle(isOn: $morningCountdown) { Label("10分前からアイランドで数え下げ・チャイム", systemImage: "timer") }
                        Picker(selection: $wakeProof) {
                            ForEach(WakeProof.allCases, id: \.rawValue) { Text($0.label).tag($0.rawValue) }
                        } label: { Label("起きたかの確認", systemImage: "sun.max") }
                        .onChange(of: wakeProof) { _, _ in model.scheduleNotifications() }
                        Toggle(isOn: $morningNudge) { Label("始めていなければもう一度知らせる", systemImage: "bell.badge") }
                        Toggle(isOn: $bringAlarm) { Label("持ち物確認アラーム", systemImage: "bag.badge.questionmark") }
                        if bringAlarm {
                            Picker("出発の何分前", selection: $bringAlarmLead) { Text("5分前").tag(5); Text("10分前").tag(10); Text("15分前").tag(15); Text("30分前").tag(30) }
                            Toggle(isOn: $bringLayers) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Label("前の晩と出発の時刻にも", systemImage: "bell.badge")
                                    Text("前の晩21時・出発の時刻にも、まだの持ち物を知らせます").font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    } header: { Text("起きられない・忘れないために") } footer: {
                        Text("起床アラームを止めたあと、起きたと確かめるまで5分後と10分後にもう一度鳴らします。朝の準備を始める時刻を10分・20分過ぎても始めていないとき、出発前に持ち物の確認がまだのときに知らせます。")
                    }
                    Section {
                        GlassSlider(value: Binding(get: { model.morning.bufferMinutes }, set: { v in var x = model.morning; x.bufferMinutes = v; model.saveMorning(x) }),
                                    steps: Array(stride(from: 0, through: 60, by: 5)), label: { $0 == 0 ? "ちょうど" : "\($0)分前" },
                                    tint: .orange, symbol: "door.left.hand.open", title: "準備を終える（出発の）")
                    }
                }
                .navigationTitle("朝をカスタマイズ")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完了") { customizing = false } } }
            }
            .presentationDetents([.medium, .large])
            .environment(model)
        }
        .animation(.snappy, value: [showDeparture, showAlarms, showHistory])
        .onChange(of: [bringAlarm, morningNudge, bringLayers]) { _, _ in model.scheduleNotifications() }
        .onChange(of: bringAlarmLead) { _, _ in model.scheduleNotifications() }
        .refreshable { await model.refreshAll() }
        .navigationDestination(isPresented: $running) { MorningRunView() }
        .sheet(isPresented: $choosingSteps) { MorningStepSelectionView { running = true } }
        .sheet(item: $editingAlarm) { a in MorningAlarmEditor(alarm: a).environment(model) }
        .sheet(item: Binding(get: { editingWakeDay.map(WakeDayID.init) }, set: { editingWakeDay = $0?.day })) { d in WakeDayEditor(day: d.day).environment(model) }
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
        if !TaskAlarms.wakeBreaksSilent { return "消音モードやおやすみモードのときは鳴りません。起床だけ鳴らすには「通知と音 › 音」で変えられます。" }
        let st = AlarmService.stateText
        if st == "許可済み" { return "時計アプリと同じアラームで鳴らします。マナーモードでも鳴ります。" }
        return "アラームの許可：\(st)。許可が無いときは通知で知らせます（マナーモードでは鳴らないことがあります）。"
    }

    @ViewBuilder
    private func departureSection(_ routine: MorningRoutine) -> some View {
        let anchor = model.nextMorningAnchor
        let day = beta ? model.now : (anchor?.start ?? model.now)
        let result = model.morningPlanning(on: day)
        let estimate = model.morning(on: day).estimate()
        if beta {
        Section("朝の時間") {
            if let plan = result.plan {
                LabeledContent(plan.anchor.kind == .task ? "基準のタスク" : "基準の予定", value: plan.anchor.title)
                LabeledContent("開始", value: model.hm(plan.anchor.start))
                LabeledContent(beta ? "準備（" + model.calendarMorning(on: day).status(at: model.now) + "）" : "準備", value: "\(model.hm(plan.start))〜\(model.hm(plan.end))")
                if plan.departs { LabeledContent("移動開始", value: model.hm(plan.leaveAt)) }
                Text("持ち物確認2分・余裕\(plan.bufferMinutes)分を含めて配置します")
                    .font(.footnote).foregroundStyle(.secondary)
            } else if let issue = result.issue {
                Label(issue.message, systemImage: issue == .noAnchor ? "calendar" : "exclamationmark.circle")
                    .font(.subheadline).foregroundStyle(issue == .noAnchor ? Color.secondary : Color.orange)
            }
            LabeledContent("準備の見込み", value: estimate.unknown == 0 ? "約\(estimate.minutes)分" : "\(estimate.unknown)工程が未入力")
                .monospacedDigit()
        }
        } else {
            // 準備 → 出発 → 予定 を縦の3行で（横にめくらずに、時刻の関係を一度に見られる）
            Section {
                let a = result.plan?.anchor ?? anchor
                let dayPrefix: (EpochMs) -> String = { model.time.isSameDay($0, model.now) ? "" : model.time.dayLabel($0) + " " }
                flowRow(symbol: "timer", tint: .blue, title: "準備",
                        value: result.plan.map { "\(dayPrefix($0.start))\(model.hm($0.start))〜\(model.hm($0.end))" } ?? (estimate.unknown == 0 ? "約\(estimate.minutes)分" : "—"),
                        note: estimate.unknown > 0 ? "\(estimate.unknown)工程は時間が未入力" : "見込み 約\(estimate.minutes)分・持ち物2分・余裕\(result.plan?.bufferMinutes ?? routine.bufferMinutes)分",
                        warn: estimate.unknown > 0)
                flowRow(symbol: "figure.walk.departure", tint: .orange, title: "出発の目安",
                        value: result.plan.map { $0.departs ? "\(dayPrefix($0.leaveAt))\(model.hm($0.leaveAt))" : "なし" } ?? "—",
                        note: result.plan.map { p in (p.anchor.travelMinutes ?? 0) > 0 ? "移動 \(MorningTodayHero.span(p.anchor.travelMinutes ?? 0))" : "出かける予定はありません" }
                            ?? (result.issue.map { $0 == .noAnchor ? "予定に移動時間を入れると出ます" : $0.message } ?? "予定に移動時間を入れると出ます"),
                        warn: result.plan == nil && result.issue != nil && result.issue != .noAnchor)
                flowRow(symbol: "calendar", tint: .red, title: a?.kind == .task ? "基準のタスク" : "最初の予定",
                        value: a.map { "\(dayPrefix($0.start))\(model.hm($0.start))" } ?? "—",
                        note: a?.title ?? "予定はありません", warn: false)
            }
        }
    }

    private func flowRow(symbol: String, tint: Color, title: String, value: String, note: String, warn: Bool) -> some View {
        HStack(spacing: 12) {
            RowIcon(symbol: symbol, tint: tint)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.subheadline)
                Text(note).font(.caption).foregroundStyle(warn ? Color.orange : Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Text(value).font(.headline).monospacedDigit().multilineTextAlignment(.trailing)
        }
        .accessibilityElement(children: .combine)
    }

    private func alarmRow(_ a: MorningAlarm) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(String(format: "%d:%02d", a.hour, a.minute)).font(.system(size: 34, weight: .light, design: .rounded)).monospacedDigit()
                    .foregroundStyle(a.enabled ? Color.primary : Color.secondary)
                Text((a.label.isEmpty ? "アラーム" : a.label) + "・" + alarmWeekdays(a) + (a.snoozeMinutes > 0 ? "・スヌーズ\(a.snoozeMinutes)分" : ""))
                    .font(.caption).foregroundStyle(.secondary)
                if let n = a.next(after: model.now, suppressingDay: beta ? nil : model.wakeRule.awakeAt, time: model.time) {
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

    private func alarmWeekdays(_ alarm: MorningAlarm) -> String {
        if alarm.weekdays.isEmpty { return "毎日" }
        let days = Set(alarm.weekdays).sorted().filter(DomainTime.weekdayJa.indices.contains)
        return days.isEmpty ? "曜日を確認" : days.map { DomainTime.weekdayJa[$0] }.joined()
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

    /// 起床アラームの1行：次に鳴る時刻（大きく）・自動かどうか・数
    private func alarmSummaryRow(_ r: MorningRoutine) -> some View {
        let next = (r.alarms.filter(\.enabled).compactMap { $0.next(after: model.now, suppressingDay: model.wakeRule.awakeAt, time: model.time) }
                    + (autoWake ? model.autoWakeAlarms.map(\.at).filter { $0 > model.now } : [])).min()
        return HStack(spacing: 12) {
            RowIcon(symbol: "alarm.fill", tint: .orange)
                .symbolEffect(.bounce, value: next)
            VStack(alignment: .leading, spacing: 1) {
                Text("起床アラーム").font(.subheadline)
                Text((autoWake ? "予定に合わせて自動" : "自動はオフ") + "・アラーム\(r.alarms.filter(\.enabled).count)件")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if let next {
                VStack(alignment: .trailing, spacing: 0) {
                    Text(model.time.isSameDay(next, model.now) ? "今日" : model.time.isSameDay(next, model.time.addDays(model.now, 1)) ? "明日" : model.time.dayLabel(next))
                        .font(.caption2).foregroundStyle(.secondary)
                    Text(model.hm(next)).font(.headline).monospacedDigit().contentTransition(.numericText())
                }
            } else {
                Text("なし").font(.headline).foregroundStyle(.secondary)
            }
        }
        .frame(minHeight: 44)
    }

    /// 工程の始まる時刻（次の朝の計画の開始から、見込みを足していく。計画がなければ nil）
    private func stepStarts(_ r: MorningRoutine) -> [String: EpochMs] {
        guard let anchor = model.nextMorningAnchor, let plan = model.morningPlanning(on: anchor.start).plan else { return [:] }
        var t = plan.start
        var out: [String: EpochMs] = [:]
        for s in r.steps where s.enabled {
            out[s.id] = t
            t += r.estimatedDuration(of: s) ?? 0
        }
        return out
    }

    /// 工程を時間の図のように：左に始まる時刻、真ん中に線と点（まとまりの色）、右に名前と長さの棒
    private func stepTimelineRow(_ s: MorningStep, routine: MorningRoutine, start: EpochMs?, last: Bool) -> some View {
        let tint: Color = s.group == "顔" ? .orange : s.group == "髪" ? .pink : .teal
        let dur = routine.estimatedDuration(of: s)
        let minutes = dur.map { max(1, Int($0 / MINUTE)) }
        return HStack(spacing: 10) {
            Text(start.map(model.hm) ?? "").font(.caption.weight(.semibold)).monospacedDigit().foregroundStyle(.secondary)
                .frame(width: 40, alignment: .trailing)
            ZStack {
                Rectangle().fill(tint.opacity(0.25)).frame(width: 2).padding(.bottom, last ? 22 : -12).padding(.top, -12)
                Circle().fill(s.enabled ? tint : Color.secondary.opacity(0.4)).frame(width: 11, height: 11)
                    .overlay(Circle().strokeBorder(Color(.secondarySystemGroupedBackground), lineWidth: 2))
                    .popIn(delay: 0.05 + 0.03 * Double(routine.steps.firstIndex(where: { $0.id == s.id }) ?? 0))
            }
            .frame(width: 14)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(s.name).foregroundStyle(s.enabled ? .primary : .secondary).strikethrough(!s.enabled)
                    Text(s.group).font(.caption2.weight(.bold)).foregroundStyle(tint)
                }
                if let minutes, s.enabled {
                    HStack(spacing: 6) {
                        // 長さの棒（30分で最大）
                        Capsule().fill(tint.gradient).frame(width: CGFloat(min(30, minutes)) / 30 * 120, height: 5)
                        Text("\(minutes)分" + (routine.average(stepId: s.id) != nil ? "（平均）" : "（目安）"))
                            .font(.caption2).foregroundStyle(.secondary).monospacedDigit()
                    }
                }
                // 時間が無い工程は、行ごとに「未入力」を並べない（見出しのカードで1回だけ知らせる）
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 2)
    }

    private func start() {
        if (beta && model.morning.active != nil) || model.startMorning() { running = true }
    }

    private func addStep(_ group: String) {
        var x = model.morning
        let name = newStepName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...100).contains(name.count) else {
            model.errorMessage = "工程の名前は1〜100文字で入力してください"
            return
        }
        x.steps.append(MorningStep(name: name, group: group))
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
        guard model.saveMorning(x, message: isNew ? "アラームを追加しました" : "アラームを変更しました") else { return }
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
    @Environment(\.dismiss) private var dismiss
    @State private var draft: MorningStep?
    @State private var original: MorningStep?

    var body: some View {
        Group {
            if let step = Binding($draft) {
                let s = step.wrappedValue
                Form {
                Section {
                    TextField("工程の名前", text: step.name)
                    Picker("まとまり", selection: step.group) {
                        ForEach(Array(Set(["顔", "髪", "その他", s.group])).sorted(), id: \.self) { Text($0).tag($0) }
                    }
                    Toggle("この工程を行う", isOn: step.enabled).tint(.orange)
                }
                Section {
                    GlassSlider(value: Binding(get: { step.wrappedValue.plannedMinutes ?? 0 }, set: { v in step.wrappedValue.plannedMinutes = v == 0 ? nil : v }),
                                steps: [0, 1, 2, 3, 4, 5, 7, 10, 12, 15, 20, 25, 30, 45, 60], label: { $0 == 0 ? "未設定" : "\($0)分" },
                                tint: .orange, symbol: "timer", title: "目安の時間")
                    if let a = model.morning.average(stepId: s.id) {
                        LabeledContent("実測の平均", value: "\(formatSeconds(a.ms))（\(a.count)回）")
                    } else {
                        LabeledContent("実測の平均", value: "まだ記録がありません")
                    }
                } footer: { Text("出発の目安は実測の平均を優先し、記録が無いときだけ目安を使います。") }
                }
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("保存") { save(s) }.disabled(s == original || !(1...100).contains(s.name.trimmingCharacters(in: .whitespacesAndNewlines).count))
                    }
                }
            } else {
                ContentUnavailableView("工程が見つかりません", systemImage: "questionmark")
            }
        }
        .navigationTitle(original?.name ?? "工程を編集")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            guard original == nil else { return }
            original = model.morning.steps.first { $0.id == stepId }
            draft = original
        }
    }

    private func save(_ edited: MorningStep) {
        var current = model.morning
        guard let index = current.steps.firstIndex(where: { $0.id == stepId }), current.steps[index] == original else {
            model.errorMessage = "この工程は開いている間に変わりました。開き直して編集してください"
            return
        }
        var updated = edited
        updated.name = edited.name.trimmingCharacters(in: .whitespacesAndNewlines)
        current.steps[index] = updated
        if model.saveMorning(current, message: "朝の工程を保存しました") { dismiss() }
    }
}

// MARK: - 実行中の朝

struct MorningRunView: View {
    @Environment(\.myTimeBeta) private var beta
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .largeTitle) private var predictionSize = 54
    // 工程名・経過も文字サイズの設定に合わせて大きくする（固定の 40pt / 30pt にしない）
    @ScaledMetric(relativeTo: .largeTitle) private var stepNameSize = 40
    @ScaledMetric(relativeTo: .title) private var stepClockSize = 30
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var feedback = 0
    @State private var finished: MorningRun?
    @State private var belongingsRun: MorningRun?
    @State private var confirmPause = false

    var body: some View {
        Group {
            if let run = model.morning.active {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    let now = model.time.ms(context.date)
                    Group {
                        if beta { running(run, now: now) } else { classicRunning(run, now: now) }
                    }
                    .background { MorningAssistantDriver(run: run, now: now) }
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
        // さわらずに進める：振る・伏せる・読み上げ
        .modifier(MorningHandsFree(enabled: !beta && model.morning.active != nil,
                                   stepIndex: model.morning.active?.index ?? -1,
                                   stepName: model.morning.active?.current?.name) {
            if let run = model.morning.active, !run.isPaused { completeCurrent(run) }
        })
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
            // ポップオーバーでも「続ける」が見えるように、取り消しのボタンとは別に置く
            Button("続ける（計測はそのまま）") {}
        } message: {
            Text("一時停止を選ぶまで、準備の時間は進み続けます")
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
                    // 移動時間が未入力（場所はある）のときは 0分として計算しない
                    if let travel = anchor.travelMinutes {
                        let target = anchor.start - EpochMs(travel + MorningAuto.belongingsMinutes + routine.bufferMinutes) * MINUTE
                        let margin = Int((target - end) / MINUTE)
                        LabeledContent(anchor.kind == .task ? "次のタスクまで" : "次の予定まで") {
                            Text(margin >= 0 ? "余裕\(margin)分" : "\(-margin)分不足")
                                .foregroundStyle(margin >= 0 ? Color.secondary : Color.orange)
                        }
                    } else {
                        LabeledContent(anchor.kind == .task ? "次のタスクまで" : "次の予定まで") {
                            Text("移動時間を設定すると見込みを表示").foregroundStyle(.secondary)
                        }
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
                .buttonStyle(.borderedProminent).controlSize(.large).tint(.orangeFill)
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

    // MARK: 前の実行中の画面（1工程ずつ大きく。左へなぞると完了・右へなぞると前の工程。進むほど上から朝日の色）

    @ViewBuilder
    private func classicRunning(_ run: MorningRun, now: EpochMs) -> some View {
        let r = model.morning
        let forecast = r.forecast(run: run, now: now)
        VStack(spacing: 20) {
            VStack(spacing: 6) {
                Text("全\(run.steps.count)工程中 \(min(run.steps.count, run.index + 1))工程目").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                // 進み具合は落ち着いた緑（朝の橙は分類の色にとどめる）
                ProgressView(value: Double(run.doneCount), total: Double(max(1, run.steps.count))).tint(.green)
                    .animation(Motion.value, value: run.doneCount)
            }
            Spacer(minLength: 0)
            if let cur = run.current {
                VStack(spacing: 8) {
                    Text(run.isPaused ? "一時停止中" : "現在").font(.caption.weight(.bold)).foregroundStyle(.orange)
                    // 工程名は番号・次の工程と同じ状態から描く。前の名前は残さずすぐ消し、新しい名前だけを短く出す
                    // （続けて進めても古い名前が重ならず、最新の工程へそろう）
                    Text(cur.name).font(.system(size: stepNameSize, weight: .bold, design: .rounded)).multilineTextAlignment(.center)
                        .minimumScaleFactor(typeSize.isAccessibilitySize ? 0.8 : 0.5).lineLimit(typeSize.isAccessibilitySize ? 4 : 2)
                        .id(cur.id)
                        .transition(.asymmetric(insertion: reduceMotion ? .opacity : .opacity.combined(with: .offset(y: 8)), removal: .identity))
                        .accessibilityAddTraits(.isHeader)
                    Text(clock(run.stepElapsed(now: now))).font(.system(size: stepClockSize, weight: .medium, design: .rounded)).monospacedDigit()
                        .foregroundStyle(run.isPaused ? .secondary : .primary)
                    if let a = r.average(stepId: cur.id) { Text("いつもは \(formatSeconds(a.ms))").font(.caption).foregroundStyle(.secondary) }
                    else if let estimate = r.estimatedDuration(of: cur) {
                        Text("目安 \(formatSeconds(estimate))").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .modifier(FollowsRunDrag(canGoBack: run.index > 0))
                if let n = run.next {
                    Label("次：\(n.name)", systemImage: "arrow.turn.down.right").font(.headline).foregroundStyle(.secondary)
                }
            }
            if run.skippedCount > 0 {
                Text("\(run.measuredCount)工程を記録・\(run.skippedCount)工程をスキップ")
                    .font(.caption).foregroundStyle(.secondary)
            }
            // 終わりの予測（新しい仕組み）を1行で
            if let end = forecast.estimatedFinishAt {
                // 終わりの見込みと残りを分けて、どちらも省略しない
                HStack(spacing: 16) {
                    VStack(spacing: 1) {
                        Text("終了見込み").font(.caption2).foregroundStyle(.indigo)
                        Text(model.hm(end)).font(.headline).monospacedDigit().contentTransition(.numericText())
                    }
                    VStack(spacing: 1) {
                        Text("残り").font(.caption2).foregroundStyle(.secondary)
                        Text("約\(forecast.remainingMinutes)分").font(.headline).monospacedDigit().contentTransition(.numericText())
                    }
                }
                .accessibilityElement(children: .combine)
            }
            if run.needsReview(now: now) {
                Label("前回から時間が空いています。続けるか、閉じてください", systemImage: "clock.badge.exclamationmark")
                    .font(.footnote).foregroundStyle(.orange)
            }
            Spacer(minLength: 0)
            Text(run.isPaused ? "止めている間は数えません" : "左へなぞると完了・右へなぞると前の工程").font(.footnote).foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Text("準備の経過 \(clock(run.elapsed(now: now)))").font(.subheadline).monospacedDigit().foregroundStyle(.secondary)
            RunControls(run: run, now: now, tint: .orange, finishTitle: "準備を完了", primaryID: "morning.completeStep", fill: .orangeFill,
                        onComplete: { completeCurrent(run) },
                        onBack: { if model.controlMorning(runID: run.id, index: run.index, action: .back) { feedback += 1 } },
                        onTogglePause: { _ = model.controlMorning(runID: run.id, index: run.index, action: run.isPaused ? .resume : .pause) },
                        onSkip: { if let step = run.current, let result = model.advanceMorning(runID: run.id, stepID: step.id, skipped: true) { didAdvance(result) } })
        }
        .padding()
        // 画面のどこでも：左へなぞると完了、右へなぞると前の工程へ
        .modifier(RunSwipeArea(paused: run.isPaused) { t in
            // 止めているときはなぞっても進めない（再開を押してから）
            guard !run.isPaused, abs(t.width) > abs(t.height) * 1.5 else { return }
            if t.width < 0 { completeCurrent(run) }
            else if run.index > 0, model.controlMorning(runID: run.id, index: run.index, action: .back) { feedback += 1 }
        })
        .background(alignment: .top) {
            // 進むほど上から暖かい色が広がる（朝日のイメージ）
            LinearGradient(colors: [Color.orange.opacity(0.18), .clear], startPoint: .top, endPoint: .bottom)
                .frame(height: 120 + 380 * CGFloat(run.doneCount) / CGFloat(max(1, run.steps.count)))
                .ignoresSafeArea()
                .animation(Motion.value, value: run.doneCount)
                .allowsHitTesting(false)
        }
        // 画面全体は動かさない（工程名だけを短く切り替える。1秒ごとの更新と重ねない）
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: run.current?.id)
    }

    private func completeCurrent(_ run: MorningRun) {
        if let step = run.current {
            if let result = model.advanceMorning(runID: run.id, stepID: step.id) { didAdvance(result) }
        } else if let result = model.completeMorning(runID: run.id) { didAdvance(result) }
    }

    private func small(_ title: String, _ symbol: String, disabled: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: symbol).font(.title3)
                Text(title).font(.caption.weight(.semibold))
            }
            .frame(maxWidth: .infinity, minHeight: 56)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(PressableStyle())
        .disabled(disabled)
        .opacity(disabled ? 0.4 : 1)
    }

    private func clock(_ ms: EpochMs) -> String {
        let s = Int(ms / 1000)
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, (s / 60) % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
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
                VStack(spacing: 6) {
                    Image(systemName: "sun.max.fill").font(.system(size: 48)).foregroundStyle(.orange)
                        .symbolEffect(.bounce, options: .nonRepeating, value: run.id)
                    Text("準備ができました").font(.title3.weight(.bold))
                    let total = run.elapsed(now: run.finishedAt ?? run.startedAt)
                    Text("合計 \(formatSeconds(total))").foregroundStyle(.secondary)
                    if let median = model.morning.comparableMedian(for: run) {
                        let diff = total - median
                        Text(abs(diff) < 1_000 ? "同じ工程の過去記録とほぼ同じ" : "同じ工程の中央値より\(formatSeconds(abs(diff)))\(diff > 0 ? "長い" : "短い")")
                            .font(.subheadline.weight(.semibold)).foregroundStyle(diff > 0 ? .orange : .green)
                    }
                }
                .frame(maxWidth: .infinity).padding(.vertical, 8)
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
                    LabeledContent(record.name, value: record.skipped ? "スキップ" : formatSeconds(record.ms))
                }
            }
            Section { Button("閉じる") { dismiss() } }
        }
        .listStyle(.insetGrouped)
    }
}


/// 朝の一番上：今朝のようす。
/// - 準備中：輪（済んだ工程の割合）・いまの工程・「7:58ごろ終わる見込み」（その日の進み具合から毎分計算）・工程の粒
/// - まだ：いま始めたら何時に終わるか・出発までの余裕
/// - 済み：何時に終わったか・かかった時間
struct MorningTodayHero: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var onStart: () -> Void
    /// 輪がはじめに0から描かれる
    @State private var drawn = false
    @State private var blink = false
    /// 準備は済んだが持ち物が残っている朝（その朝の持ち物確認を開く）
    @State private var bagRun: MorningRun?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 15)) { ctx in
            let now = model.time.ms(ctx.date)
            let r = model.morning(on: now)
            let run = r.active
            let todayDone = r.history.first { $0.finishedAt.map { model.time.isSameDay($0, now) } ?? false }
            let f = r.forecast(run: run, now: now)
            let steps = run?.steps ?? r.enabledSteps
            let done = run?.index ?? 0
            let plan = model.morningPlanning(on: now).plan
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 14) {
                    ZStack {
                        // 進み具合・済みは落ち着いた緑。朝の橙は分類（見出しとアイコン）にとどめる
                        Circle().stroke(Color(.tertiarySystemFill), lineWidth: 7)
                        Circle().trim(from: 0, to: drawn ? (todayDone != nil && run == nil ? 1 : steps.isEmpty ? 0 : Double(done) / Double(steps.count)) : 0)
                            .stroke(Color.green.gradient, style: StrokeStyle(lineWidth: 7, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                        Image(systemName: todayDone != nil && run == nil ? "checkmark" : "sunrise.fill")
                            .font(.title3.weight(.bold)).foregroundStyle(todayDone != nil && run == nil ? Color.green : Color.orange)
                            .contentTransition(.symbolEffect(.replace))
                            .symbolEffect(.bounce, value: done)
                    }
                    .frame(width: 62, height: 62)
                    .animation(reduceMotion ? nil : .spring(response: 0.5, dampingFraction: 0.75), value: done)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(run != nil ? "準備中 \(min(done + 1, steps.count))/\(steps.count)" : todayDone != nil ? "今朝の準備は済みました" : "今朝の準備")
                            .font(.caption.weight(.bold)).foregroundStyle(.orange)
                        Text(run?.current?.name ?? (todayDone.map { "\(model.hm($0.finishedAt ?? now))に完了" } ?? "\(steps.count)工程"))
                            .font(.title3.weight(.bold)).lineLimit(1)
                            .contentTransition(.interpolate)
                        forecastLine(f: f, run: run, done: todayDone, now: now)
                    }
                    Spacer(minLength: 0)
                }
                // 工程の粒：済み（塗り）・いま（大きく）・これから（うすく）
                if !steps.isEmpty && (run != nil || todayDone == nil) {
                    HStack(spacing: 4) {
                        ForEach(Array(steps.enumerated()), id: \.offset) { i, _ in
                            Capsule().fill(i < done ? Color.orange : i == done && run != nil ? Color.orange.opacity(blink ? 0.85 : 0.4) : Color.orange.opacity(0.15))
                                .frame(height: i == done && run != nil ? 8 : 5)
                                // 粒は左から順にのびる
                                .scaleEffect(x: drawn ? 1 : 0.2, anchor: .leading)
                                .animation(reduceMotion ? nil : .spring(response: 0.5, dampingFraction: 0.8).delay(0.03 * Double(i)), value: drawn)
                        }
                    }
                    .frame(height: 8)
                    .animation(reduceMotion ? nil : .spring(response: 0.4, dampingFraction: 0.8), value: done)
                    .accessibilityLabel("\(steps.count)工程中 \(done)工程済み")
                }
                if let plan, run != nil || todayDone == nil, let finish = f.estimatedFinishAt ?? (run == nil ? now + f.remainingMs : nil) {
                    slackLine(plan: plan, finish: finish, now: now, running: run != nil)
                }
                // 準備は済んだが、その朝の持ち物がまだ残っていれば、持ち物の確認をいちばん大きな操作にする
                // 今日の持ち物の確認（持ち物センター・タイルと同じ数え方）がそろっていれば、残りは出さない
                let bagLeft = BelongingsList.leftCount(model: model).left == 0 ? 0 : todayDone.flatMap { d in d.finishedAt.map { end in
                    model.belongingsItems(for: .morning(runID: d.id, finishedAt: end)).filter { !$0.done }.count } } ?? 0
                if run == nil, let d = todayDone, bagLeft > 0 {
                    primary("持ち物を確認・あと\(bagLeft)個", symbol: "bag.fill") { bagRun = d }
                    Button("もう一度始める", systemImage: "arrow.counterclockwise", action: onStart)
                        .font(.subheadline).frame(maxWidth: .infinity, minHeight: 44)
                        .disabled(r.enabledSteps.isEmpty)
                } else {
                    primary(run != nil ? "朝の準備を続ける" : todayDone != nil ? "もう一度始める" : "朝の準備を始める",
                            symbol: run != nil ? "arrow.forward.circle.fill" : "play.fill", action: onStart)
                        .accessibilityIdentifier("morning.start")
                        .disabled(run == nil && r.enabledSteps.isEmpty)
                }
            }
            .padding(16)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .animation(reduceMotion ? nil : .smooth(duration: 0.35), value: run?.id)
        }
        .sheet(item: $bagRun) { d in
            NavigationStack {
                if let end = d.finishedAt { BelongingsView(checkContext: .morning(runID: d.id, finishedAt: end)) }
            }
        }
        .onAppear {
            withAnimation(reduceMotion ? nil : .spring(response: 0.9, dampingFraction: 0.85).delay(0.1)) { drawn = true }
            // いまの工程の粒がゆっくり明滅する
            if !reduceMotion { withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) { blink = true } }
        }
    }

    private func primary(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.headline)
                .contentTransition(.symbolEffect(.replace))
                .frame(maxWidth: .infinity, minHeight: 50)
                .foregroundStyle(.white)
                .background(Color.orangeFill.gradient, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(PressableStyle())
    }

    /// 準備の終わりまでの余裕。遠いときは「準備の予定」と「開始まで」に分け、時間は人の感覚の単位で
    @ViewBuilder
    private func slackLine(plan: MorningPlan, finish: EpochMs, now: EpochMs, running: Bool) -> some View {
        let slack = Int((plan.end - finish) / MINUTE)
        let untilStart = Int((plan.start - now) / MINUTE)
        if !running && now >= plan.leaveAt {
            // 出発の時刻も過ぎた日中・夜に「12時間おくれそう」と赤く出さない
            Label(plan.departs ? "今日の出発の目安 \(model.hm(plan.leaveAt)) は過ぎました" : "今日の開始 \(model.hm(plan.anchor.start)) は過ぎました", systemImage: "clock")
                .font(.footnote.weight(.semibold)).monospacedDigit().foregroundStyle(.secondary)
        } else if !running && untilStart > 90 {
            Label("準備の予定 \(model.hm(plan.start))〜\(model.hm(plan.end))・開始まで約\(Self.span(untilStart))",
                  systemImage: "clock")
                .font(.footnote.weight(.semibold)).monospacedDigit().foregroundStyle(.secondary)
        } else {
            Label(slack >= 0 ? "準備の終わり \(model.hm(plan.end))まで余裕 \(Self.span(slack))" : "準備の終わり \(model.hm(plan.end))より \(Self.span(-slack))おくれそう",
                  systemImage: slack >= 0 ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .font(.footnote.weight(.semibold)).monospacedDigit()
                .foregroundStyle(slack >= 0 ? Color.green : Color.red)
                .contentTransition(.numericText())
        }
    }

    /// 596分 → 9時間56分
    static func span(_ m: Int) -> String {
        m < 60 ? "\(m)分" : m % 60 == 0 ? "\(m / 60)時間" : "\(m / 60)時間\(m % 60)分"
    }

    @ViewBuilder
    private func forecastLine(f: MorningForecast, run: MorningRun?, done: MorningRun?, now: EpochMs) -> some View {
        if let d = done, run == nil {
            Text("かかった時間 " + formatSeconds(d.elapsed(now: d.finishedAt ?? now))).font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
        } else if f.isPaused {
            Label("一時停止中", systemImage: "pause.circle").font(.subheadline).foregroundStyle(.secondary)
        } else if let end = f.estimatedFinishAt ?? (run == nil && f.unknownSteps == 0 ? now + f.remainingMs : nil) {
            // 終了見込みと残りを2つに分けて、どちらも省略しない（見込みは藍）
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(run == nil ? "いま始めると終了見込み" : "終了見込み").foregroundStyle(.indigo)
                    Text(model.hm(end)).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                        .contentTransition(.numericText())
                }
                Text("あと約\(max(1, Int(f.remainingMs / MINUTE)))分")
            }
            .font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
            .fixedSize(horizontal: false, vertical: true)
        } else if f.unknownSteps > 0 {
            // 時間の分からない工程があるときも、分かる分だけは出す（工程の行で目安を入れると見込みが出る）
            VStack(alignment: .leading, spacing: 1) {
                if f.remainingMs > 0 {
                    Text("分かる工程だけで あと約\(max(1, Int(f.remainingMs / MINUTE)))分").font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                }
                Label("\(f.unknownSteps)工程は時間が未入力", systemImage: "clock.badge.questionmark").font(.caption).foregroundStyle(.orange)
            }
        }
    }
}


// MARK: - 自動の起床アラームを、この回だけ変える

/// 自動で決まった起床アラームの、ある日の分を編集する（1つ目と起床を別々に）。
/// 「自動のまま」「この回の時刻を変える」「この回はオフ」。キャンセルでは何も変えない。
/// 時刻を変えても、基準の予定・準備のタスクの時刻は動かさない
struct WakeDayEditor: View {
    var day: EpochMs
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var drafts: [String: WakeOverride?] = [:]
    @State private var loaded = false

    var body: some View {
        let computed = model.autoWakeAlarmsComputed.filter { $0.day == day }.sorted { $0.at < $1.at }
        let plan = model.morningPlanning(on: day).plan
        NavigationStack {
            Form {
                if let plan {
                    Section("この日の基準") {
                        LabeledContent("最初の予定・タスク", value: plan.anchor.title)
                        LabeledContent("始まる時刻", value: model.hm(plan.anchor.start))
                        LabeledContent("準備の見込み", value: "\(plan.prepMinutes)分")
                        LabeledContent("移動・持ち物・余裕", value: "\(plan.anchor.travelMinutes ?? 0)分・\(plan.belongingsMinutes)分・\(plan.bufferMinutes)分")
                    }
                }
                ForEach(computed, id: \.stableKey) { w in
                    section(w)
                }
                if computed.isEmpty {
                    Text("この日の自動の起床アラームはありません").foregroundStyle(.secondary)
                }
                if !(UserDefaults.standard.object(forKey: AppModel.autoWakeKey) as? Bool ?? true) {
                    Text("「予定に合わせて自動で鳴らす」がオフの間は予約しません").font(.footnote).foregroundStyle(.secondary)
                }
            }
            .navigationTitle(model.time.dayLabel(day) + "の起床")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("キャンセル") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { save() }.fontWeight(.semibold)
                        .disabled(computed.isEmpty || invalidDraft)
                }
            }
            .onAppear {
                guard !loaded else { return }
                loaded = true
                for w in computed { drafts[w.stableKey] = .some(WakeOverrides.get(w.stableKey)) }
            }
        }
    }

    @ViewBuilder
    private func section(_ w: WakeAlarm) -> some View {
        let current: WakeOverride? = drafts[w.stableKey] ?? nil
        let mode = current?.mode
        Section {
            Picker("鳴らし方", selection: Binding(get: { mode == nil ? 0 : mode == .time ? 1 : 2 }, set: { v in
                switch v {
                case 1: drafts[w.stableKey] = .some(WakeOverride(mode: .time, at: current?.at ?? w.at, autoAtWhenSet: w.at, day: day))
                case 2: drafts[w.stableKey] = .some(WakeOverride(mode: .off, at: nil, autoAtWhenSet: w.at, day: day))
                default: drafts[w.stableKey] = .some(nil)
                }
            })) {
                Text("自動のまま").tag(0)
                Text("この回の時刻を変える").tag(1)
                Text("この回はオフ").tag(2)
            }
            .pickerStyle(.inline)
            .labelsHidden()
            if mode == .time {
                DatePicker("時刻", selection: Binding(get: { model.time.date(current?.at ?? w.at) }, set: { d in
                    drafts[w.stableKey] = .some(WakeOverride(mode: .time, at: model.time.ms(d), autoAtWhenSet: w.at, day: day))
                }), displayedComponents: .hourAndMinute)
                if let at = current?.at, at <= model.now {
                    Label("過ぎた時刻は予約できません", systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange)
                }
            }
            if let set = current?.autoAtWhenSet, set != w.at, mode != nil {
                Text("自動の時刻が \(model.hm(set)) から \(model.hm(w.at)) に変わりました。「自動のまま」にすると新しい時刻で鳴ります")
                    .font(.caption).foregroundStyle(.secondary)
            }
        } header: {
            Text(w.first ? "1つ目のアラーム" : "起床")
        } footer: {
            Text("自動の時刻 \(model.hm(w.at))。この日のこのアラームだけを変えます（ほかの日・もう一方のアラームは変わりません）")
        }
    }

    private var invalidDraft: Bool {
        let now = model.now
        return drafts.values.compactMap { $0 }.contains { value in
            guard value.mode == .time else { return false }
            guard let at = value.at else { return true }
            return at <= now || !model.time.isSameDay(at, day)
        }
    }

    private func save() {
        guard !invalidDraft else { return }
        let today = model.time.startOfDay(model.now)
        WakeOverrides.set(drafts, today: today)
        // 画面・本物のアラーム・代わりの通知を同じ時刻に合わせ直す（古い予約は消してから入れ直す）
        model.scheduleNotifications()
        dismiss()
    }
}

private struct WakeDayID: Identifiable { var day: EpochMs; var id: EpochMs { day } }
