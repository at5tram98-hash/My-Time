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
    @State private var customizing = false
    /// 出すまとまり（「朝をカスタマイズ」で選ぶ）
    @AppStorage("morning.showDeparture") private var showDeparture = true
    @AppStorage("morning.showAlarms") private var showAlarms = true
    @AppStorage("morning.showHistory") private var showHistory = true
    @AppStorage("morning.historyDays") private var historyDays = 7
    @AppStorage(Prefs.bringAlarm) private var bringAlarm = true
    @AppStorage(Prefs.bringAlarmLead) private var bringAlarmLead = 10
    @AppStorage(Prefs.morningNudge) private var morningNudge = true
    @AppStorage(Prefs.morningShake) private var morningShake = true
    @AppStorage(Prefs.morningFlip) private var morningFlip = true
    @AppStorage(Prefs.morningSpeak) private var morningSpeak = false
    /// 起床アラームだけを出す（朝の画面の「起床アラーム」の行から開く詳細）
    var alarmsOnly = false

    var body: some View {

        let r = model.morning
        return List {
            if alarmsOnly {
                // 詳細：下のアラームのまとまりだけ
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
            }

            if !alarmsOnly && (beta || showDeparture) { departureSection(r) }

            // 起床アラーム：朝の画面では1行（押すと詳細）。詳細の画面とベータでは中身をそのまま
            if !beta && !alarmsOnly && showAlarms {
                Section {
                    NavigationLink { MorningHomeView(alarmsOnly: true) } label: { alarmSummaryRow(r) }
                }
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
            }

            if !alarmsOnly {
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
                    Text("工程（\(r.enabledSteps.count)）")
                    // 合計の見込み（実測の平均か目安）
                    if !beta {
                        let e = r.estimate()
                        Text(e.unknown == 0 ? "・約\(e.minutes)分" : "・\(e.unknown)工程は未入力")
                            .monospacedDigit().contentTransition(.numericText())
                    }
                    Spacer()
                    EditButton().font(.caption).textCase(nil)
                }
            } footer: {
                Text("「編集」で並べ替え（ドラッグ）、左へなぞって削除。オフにした工程は飛ばします。平均は実際に計った時間だけで出し、目安は実測として扱いません。")
            }
            }

            if !alarmsOnly && !r.history.isEmpty && (beta || showHistory) {
                Section(beta ? "最近の朝" : "最近の朝（\(historyDays)回）") {
                    let recent = Array(r.history.prefix(beta ? 7 : historyDays))
                    let maxMs = max(1, recent.map { $0.elapsed(now: $0.finishedAt ?? $0.cancelledAt ?? $0.startedAt) }.max() ?? 1)
                    ForEach(recent) { run in
                        let ms = run.elapsed(now: run.finishedAt ?? run.cancelledAt ?? run.startedAt)
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(model.time.dayLabel(run.startedAt))
                                if run.cancelledAt != nil { Text("中断").foregroundStyle(.orange) }
                            }.font(.caption).foregroundStyle(.secondary).frame(width: 92, alignment: .leading)
                            GeometryReader { g in
                                Capsule().fill(Color.orange.gradient.opacity(run.cancelledAt != nil ? 0.4 : 1)).frame(width: max(6, g.size.width * CGFloat(ms) / CGFloat(maxMs)))
                                    // はじめて見たとき、左から順にのびる
                                    .appearIn(delay: 0.04 * Double(recent.firstIndex(where: { $0.id == run.id }) ?? 0), rise: 0)
                            }
                            .frame(height: 8)
                            Text(formatSeconds(ms)).font(.caption.weight(.semibold)).monospacedDigit().frame(width: 64, alignment: .trailing)
                        }
                        .accessibilityElement(children: .combine)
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
        .navigationTitle(alarmsOnly ? "起床アラーム" : "朝")
        .toolbar {
            if !beta && !alarmsOnly {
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
                        Text("手がぬれている・ふさがっているときに。朝の準備の画面で使えます。")
                    }
                    Section {
                        Toggle(isOn: $morningNudge) { Label("始めていなければもう一度知らせる", systemImage: "bell.badge") }
                        Toggle(isOn: $bringAlarm) { Label("持ち物確認アラーム", systemImage: "bag.badge.questionmark") }
                        if bringAlarm {
                            Picker("出発の何分前", selection: $bringAlarmLead) { Text("5分前").tag(5); Text("10分前").tag(10); Text("15分前").tag(15); Text("30分前").tag(30) }
                        }
                    } header: { Text("起きられない・忘れないために") } footer: {
                        Text("朝の準備を始める時刻を10分・20分過ぎても始めていないとき、出発前に持ち物の確認がまだのときに知らせます。")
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
        .onChange(of: [bringAlarm, morningNudge]) { _, _ in model.scheduleNotifications() }
        .onChange(of: bringAlarmLead) { _, _ in model.scheduleNotifications() }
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
        if beta {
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
        } else {
            // 前と同じ、横にめくるカード（基準の予定・出発・準備）。時刻は新しい朝の計算から
            Section {
                CardCarousel(count: 3, height: 112) { i in
                    switch i {
                    case 0:
                        let a = result.plan?.anchor ?? anchor
                        CarouselCard(title: a?.kind == .task ? "基準のタスク" : "最初の予定", symbol: "calendar", tint: .red) {
                            if let a {
                                Text("\(model.time.isSameDay(a.start, model.now) ? "" : model.time.dayLabel(a.start) + " ")\(model.hm(a.start))")
                                    .font(.title2.weight(.bold)).monospacedDigit()
                                Text(a.title).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                            } else {
                                Text("予定はありません").font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                    case 1:
                        CarouselCard(title: "出発の目安", symbol: "figure.walk.departure", tint: .orange) {
                            if let plan = result.plan {
                                Text(model.hm(plan.leaveAt)).font(.title2.weight(.bold)).monospacedDigit()
                                Text("\(model.hm(plan.start))〜\(model.hm(plan.end))に準備").font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                            } else {
                                Text(result.issue.map { $0 == .noAnchor ? "予定に移動時間を入れると出ます" : $0.message } ?? "予定に移動時間を入れると出ます")
                                    .font(.subheadline).foregroundStyle(result.issue == nil || result.issue == .noAnchor ? Color.secondary : Color.orange)
                                    .lineLimit(3).minimumScaleFactor(0.9)
                            }
                        }
                    default:
                        CarouselCard(title: "準備にかかる見込み", symbol: "timer", tint: .blue) {
                            Text(estimate.unknown == 0 ? "約\(estimate.minutes)分" : "—").font(.title2.weight(.bold)).monospacedDigit()
                            Text(estimate.unknown > 0 ? "\(estimate.unknown)工程は時間が分かりません" : "持ち物2分・余裕\(result.plan?.bufferMinutes ?? routine.bufferMinutes)分を含めて配置")
                                .font(.caption).foregroundStyle(estimate.unknown > 0 ? .orange : .secondary)
                        }
                    }
                }
                .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 0))
                .listRowBackground(Color.clear)
            }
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

    /// 起床アラームの1行：次に鳴る時刻（大きく）・自動かどうか・数
    private func alarmSummaryRow(_ r: MorningRoutine) -> some View {
        let next = (r.alarms.filter(\.enabled).compactMap { $0.next(after: model.now, time: model.time) }
                    + (autoWake ? model.autoWakeAlarms.map(\.at).filter { $0 > model.now } : [])).min()
        return HStack(spacing: 12) {
            Image(systemName: "alarm.fill").font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                .symbolEffect(.bounce, value: next)
                .frame(width: 32, height: 32).background(Color.orange.gradient, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                Text("起床アラーム")
                Text((autoWake ? "予定に合わせて自動" : "自動はオフ") + "・アラーム\(r.alarms.filter(\.enabled).count)件")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if let next {
                VStack(alignment: .trailing, spacing: 0) {
                    Text(model.time.isSameDay(next, model.now) ? "今日" : model.time.isSameDay(next, model.time.addDays(model.now, 1)) ? "明日" : model.time.dayLabel(next))
                        .font(.caption2).foregroundStyle(.secondary)
                    Text(model.hm(next)).font(.title3.weight(.semibold)).monospacedDigit().contentTransition(.numericText())
                }
            } else {
                Text("なし").foregroundStyle(.secondary)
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
                } else if s.enabled {
                    Label("時間が未入力", systemImage: "clock.badge.questionmark").font(.caption2).foregroundStyle(.orange)
                }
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
                    if beta { running(run, now: now) } else { classicRunning(run, now: now) }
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

    // MARK: 前の実行中の画面（1工程ずつ大きく。左へなぞると完了・右へなぞると前の工程。進むほど上から朝日の色）

    @ViewBuilder
    private func classicRunning(_ run: MorningRun, now: EpochMs) -> some View {
        let r = model.morning
        let forecast = r.forecast(run: run, now: now)
        VStack(spacing: 20) {
            VStack(spacing: 6) {
                Text("全\(run.steps.count)工程中 \(min(run.steps.count, run.index + 1))工程目").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                ProgressView(value: Double(run.doneCount), total: Double(max(1, run.steps.count))).tint(.orange)
                    .animation(Motion.value, value: run.doneCount)
            }
            Spacer(minLength: 0)
            if let cur = run.current {
                VStack(spacing: 8) {
                    Text(run.isPaused ? "一時停止中" : "現在").font(.caption.weight(.bold)).foregroundStyle(.orange)
                    Text(cur.name).font(.system(size: 40, weight: .bold, design: .rounded)).multilineTextAlignment(.center)
                        .minimumScaleFactor(0.5).lineLimit(2)
                        .id(cur.id)
                        .transition(reduceMotion ? .opacity : .asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity), removal: .move(edge: .leading).combined(with: .opacity)))
                    Text(clock(run.stepElapsed(now: now))).font(.system(size: 30, weight: .medium, design: .rounded)).monospacedDigit()
                        .foregroundStyle(run.isPaused ? .secondary : .primary)
                    if let a = r.average(stepId: cur.id) { Text("いつもは \(formatSeconds(a.ms))").font(.caption).foregroundStyle(.secondary) }
                }
                if let n = run.next {
                    Label("次：\(n.name)", systemImage: "arrow.turn.down.right").font(.headline).foregroundStyle(.secondary)
                }
            }
            // 終わりの予測（新しい仕組み）を1行で
            if let end = forecast.estimatedFinishAt {
                Label("\(model.hm(end))ごろ終わる見込み・あと約\(forecast.remainingMinutes)分", systemImage: "flag.checkered")
                    .font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                    .contentTransition(.numericText())
            }
            if run.needsReview(now: now) {
                Label("前回から時間が空いています。続けるか、閉じてください", systemImage: "clock.badge.exclamationmark")
                    .font(.footnote).foregroundStyle(.orange)
            }
            Spacer(minLength: 0)
            Text("左へなぞると完了・右へなぞると前の工程").font(.caption2).foregroundStyle(.tertiary)
            Text("準備の経過 \(clock(run.elapsed(now: now)))" + (run.isPaused ? "（一時停止中）" : "")).font(.subheadline).monospacedDigit().foregroundStyle(.secondary)
            Button { completeCurrent(run) } label: {
                Label(run.next == nil ? "準備を完了" : "完了", systemImage: "checkmark").font(.title3.weight(.bold))
                    .symbolEffect(.bounce, value: run.index)
                    .frame(maxWidth: .infinity, minHeight: 60)
                    .foregroundStyle(.white)
                    .background(Color.orange.gradient, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
            .buttonStyle(PressableStyle())
            .accessibilityIdentifier("morning.completeStep")
            HStack(spacing: 10) {
                small("戻る", "chevron.backward", disabled: run.index == 0) {
                    if model.controlMorning(runID: run.id, index: run.index, action: .back) { feedback += 1 }
                }
                small(run.isPaused ? "再開" : "一時停止", run.isPaused ? "play.fill" : "pause.fill") {
                    _ = model.controlMorning(runID: run.id, index: run.index, action: run.isPaused ? .resume : .pause)
                }
                small("スキップ", "forward.end.fill", disabled: run.current == nil) {
                    if let step = run.current, let result = model.advanceMorning(runID: run.id, stepID: step.id, skipped: true) { didAdvance(result) }
                }
            }
        }
        .padding()
        // 画面のどこでも：左へなぞると完了、右へなぞると前の工程へ
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 40).onEnded { v in
            guard abs(v.translation.width) > abs(v.translation.height) * 1.5 else { return }
            if v.translation.width < 0 { completeCurrent(run) }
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
        .animation(reduceMotion ? nil : .snappy, value: run.index)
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
                    // 実測の平均からの見込みとの差（実測が無い工程があるときは比べない）
                    let est = model.morning.estimate()
                    if est.unknown == 0 && est.planned == 0 && est.minutes > 0 {
                        let diff = Int(total / MINUTE) - est.minutes
                        Text(diff == 0 ? "いつもどおり" : diff > 0 ? "いつもより\(diff)分長い" : "いつもより\(-diff)分短い")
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
                    LabeledContent(record.name, value: record.skipped ? "未計測" : formatSeconds(record.ms))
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

    var body: some View {
        TimelineView(.periodic(from: .now, by: 15)) { ctx in
            let now = model.time.ms(ctx.date)
            let r = model.morning
            let run = r.active
            let todayDone = r.history.first { $0.finishedAt.map { model.time.isSameDay($0, now) } ?? false }
            let f = r.forecast(run: run, now: now)
            let steps = run?.steps ?? r.enabledSteps
            let done = run?.index ?? 0
            let plan = model.morningPlanning(on: now).plan
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 14) {
                    ZStack {
                        Circle().stroke(Color.orange.opacity(0.18), lineWidth: 7)
                        Circle().trim(from: 0, to: drawn ? (todayDone != nil && run == nil ? 1 : steps.isEmpty ? 0 : Double(done) / Double(steps.count)) : 0)
                            .stroke(Color.orange.gradient, style: StrokeStyle(lineWidth: 7, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                        Image(systemName: todayDone != nil && run == nil ? "checkmark" : "sunrise.fill")
                            .font(.title3.weight(.bold)).foregroundStyle(.orange)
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
                    // 出発（準備を終える時刻）までの余裕
                    let slack = Int((plan.end - finish) / MINUTE)
                    Label(slack >= 0 ? "準備の終わり \(model.hm(plan.end))まで余裕 \(slack)分" : "準備の終わり \(model.hm(plan.end))より \(-slack)分おくれそう",
                          systemImage: slack >= 0 ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .font(.footnote.weight(.semibold)).monospacedDigit()
                        .foregroundStyle(slack >= 0 ? Color.green : Color.red)
                        .contentTransition(.numericText())
                }
                Button(action: onStart) {
                    Label(run != nil ? "朝の準備を続ける" : todayDone != nil ? "もう一度始める" : "朝の準備を始める",
                          systemImage: run != nil ? "arrow.forward.circle.fill" : "play.fill")
                        .font(.headline)
                        .contentTransition(.symbolEffect(.replace))
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .foregroundStyle(.white)
                        .background(Color.orange.gradient, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(PressableStyle())
                .accessibilityIdentifier("morning.start")
                .disabled(run == nil && r.enabledSteps.isEmpty)
            }
            .padding(16)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .animation(reduceMotion ? nil : .smooth(duration: 0.35), value: run?.id)
        }
        .onAppear {
            withAnimation(reduceMotion ? nil : .spring(response: 0.9, dampingFraction: 0.85).delay(0.1)) { drawn = true }
            // いまの工程の粒がゆっくり明滅する
            if !reduceMotion { withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) { blink = true } }
        }
    }

    @ViewBuilder
    private func forecastLine(f: MorningForecast, run: MorningRun?, done: MorningRun?, now: EpochMs) -> some View {
        if let d = done, run == nil {
            Text("かかった時間 " + formatSeconds(d.elapsed(now: d.finishedAt ?? now))).font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
        } else if f.isPaused {
            Label("一時停止中", systemImage: "pause.circle").font(.subheadline).foregroundStyle(.secondary)
        } else if let end = f.estimatedFinishAt ?? (run == nil && f.unknownSteps == 0 ? now + f.remainingMs : nil) {
            HStack(spacing: 4) {
                Text(run == nil ? "いま始めると" : "")
                Text("\(model.hm(end))ごろ").font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                    .contentTransition(.numericText())
                Text("終わる見込み・あと約\(max(1, Int(f.remainingMs / MINUTE)))分")
            }
            .font(.subheadline).foregroundStyle(.secondary).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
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
