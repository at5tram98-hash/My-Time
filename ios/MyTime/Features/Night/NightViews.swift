import SwiftUI
import MyTimeCore

// MARK: - 夜のホーム（工程・始める時刻・Device Control）

struct NightHomeView: View {
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @State private var newStep = ""
    @State private var editingStep: MorningStep?
    /// 夜の画面の行から開く詳細（nil：夜の画面）
    var only: Part?
    enum Part { case time, steps, history }
    private let names = ["日", "月", "火", "水", "木", "金", "土"]

    var body: some View {
        let n = model.night
        List {
            if only == nil {
            Section { hero(n) }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            // 1段目は値だけ。時刻・工程・履歴は進んだ先で
            Section {
                NavigationLink { NightHomeView(only: .time) } label: {
                    LayerRow(title: "始める時刻", symbol: "clock.fill", tint: .indigo, value: n.startMinute.map { model.hm(model.time.startOfDay(model.now) + EpochMs($0) * MINUTE) } ?? "知らせない")
                }
                NavigationLink { NightHomeView(only: .steps) } label: {
                    LayerRow(title: "工程の計画", symbol: "list.number", tint: .orange, value: "\(n.enabledSteps.count)工程・約\(n.estimateMinutes())分")
                }
                if !n.history.isEmpty {
                    NavigationLink { NightHomeView(only: .history) } label: {
                        LayerRow(title: "最近の夜", symbol: "chart.bar.fill", tint: .teal, value: "\(min(14, n.history.count))回")
                    }
                }
            }
            }
            if only == .time {
            Section {
                Toggle(isOn: Binding(get: { n.startMinute != nil }, set: { on in var r = n; r.startMinute = on ? (r.startMinute ?? 22 * 60) : nil; model.saveNight(r) })) {
                    rowLabel("始める時刻に知らせる", "bell.fill", .indigo)
                }
                if let m = n.startMinute {
                    DatePicker(selection: Binding(get: { model.time.date(model.time.startOfDay(model.now) + EpochMs(m) * MINUTE) },
                                                  set: { d in var r = n; r.startMinute = model.time.minutesOfDay(model.time.ms(d)); model.saveNight(r) }),
                               displayedComponents: .hourAndMinute) {
                        rowLabel("始める時刻", "clock.fill", .indigo)
                    }
                    HStack(spacing: 6) {
                        ForEach(0..<7, id: \.self) { d in
                            let on = n.weekdays.contains(d)
                            Button {
                                var r = n
                                if on { r.weekdays.remove(d) } else { r.weekdays.insert(d) }
                                model.saveNight(r)
                            } label: {
                                Text(names[d]).font(.subheadline.weight(.semibold))
                                    .frame(maxWidth: .infinity).frame(height: 34)
                                    .foregroundStyle(on ? .white : d == 0 ? .red : d == 6 ? .blue : .primary)
                                    .background(Circle().fill(on ? AnyShapeStyle(Color.indigo.gradient) : AnyShapeStyle(Color(.tertiarySystemFill))))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
            }
            if only == nil {
            Section {
                Toggle(isOn: Binding(get: { n.lockPhone }, set: { v in
                    if v { FocusMode.shared.activateFromNow(model: model) }
                    var r = n; r.lockPhone = v; model.saveNight(r)
                    if v { Task { await FocusMode.shared.requestAccess() } }
                })) { LayerRow(title: "Device Control", symbol: "lock.iphone", tint: .red) }
                .tint(.red)
                if n.lockPhone { DeviceControlLink() }
            } footer: { Text("始める時刻から、作業完了までアプリを制限します。") }
            }
            if only == .steps {
            Section {
                ForEach(n.steps) { s in
                    Button { editingStep = s } label: {
                        HStack(spacing: 12) {
                            Image(systemName: s.enabled ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(s.enabled ? Color.indigo : .secondary).font(.title3)
                                // 押せる範囲だけ44ptに広げる（見た目の位置と行の高さは変えない）
                                .frame(width: 44, height: 44).contentShape(Rectangle())
                                .onTapGesture { toggle(s) }
                                .padding(.horizontal, -10).padding(.vertical, -8)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(s.name).foregroundStyle(s.enabled ? .primary : .secondary)
                                Text(s.group).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if let m = s.plannedMinutes { Text("\(m)分").font(.subheadline).foregroundStyle(.secondary).monospacedDigit() }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .onMove { from, to in var r = n; r.steps.move(fromOffsets: from, toOffset: to); model.saveNight(r) }
                .onDelete { idx in var r = n; r.steps.remove(atOffsets: idx); model.saveNight(r, message: "工程を消しました") }
                HStack(spacing: 12) {
                    Image(systemName: "plus.circle.fill").foregroundStyle(.indigo).font(.title3)
                    TextField("工程を足す（例：洗濯物をたたむ）", text: $newStep).submitLabel(.done).onSubmit(add)
                }
            } footer: { Text("左の丸で今夜やるかを切り替え、押すと目安の時間を変えられます。") }
            }
            if only == .history {
                Section {
                    let recent = Array(n.history.prefix(14))
                    let longest = max(1, recent.map { $0.elapsed(now: model.now) }.max() ?? 1)
                    ForEach(recent, id: \.id) { r in
                        NavigationLink { MorningRecordView(run: r, night: true) } label: { HStack(spacing: 10) {
                            Text(model.time.dayLabel(n.nightDay(of: r.startedAt, time: model.time))).frame(width: 96, alignment: .leading)
                            GeometryReader { g in
                                Capsule().fill(Color.indigo.gradient.opacity(r.cancelledAt != nil ? 0.4 : 1))
                                    .frame(width: max(6, g.size.width * CGFloat(r.elapsed(now: model.now)) / CGFloat(longest)))
                            }
                            .frame(height: 8)
                            Text(r.cancelledAt != nil ? "中断" : "\(Int(r.elapsed(now: model.now) / MINUTE))分" + (r.steps.isEmpty ? "" : "・\(r.measuredCount)/\(r.steps.count)"))
                                .font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                        } }
                    }
                }
            }
        }
        .navigationTitle(only == .time ? "始める時刻" : only == .steps ? "工程の計画" : only == .history ? "最近の夜" : "夜")
        .navigationBarTitleDisplayMode(only == nil ? .automatic : .inline)
        .toolbar { if only == .steps { EditButton() } }
        .sheet(item: $editingStep) { s in
            NightStepEditor(step: s) { updated in
                var r = model.night
                if let i = r.steps.firstIndex(where: { $0.id == updated.id }) { r.steps[i] = updated; model.saveNight(r) }
            }
            .presentationDetents([.medium])
        }
    }

    /// 朝の「今朝の準備」と同じ形（輪・工程の粒・大きなボタン）。色だけ夜の藍
    private func hero(_ n: NightRoutine) -> some View {
        let run = n.active
        let done = n.finishedTonight(now: model.now, time: model.time) && run == nil
        let steps = run?.steps ?? n.enabledSteps
        let idx = run?.index ?? 0
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                ZStack {
                    Circle().stroke(Color(.tertiarySystemFill), lineWidth: 7)
                    Circle().trim(from: 0, to: done ? 1 : steps.isEmpty ? 0 : Double(idx) / Double(steps.count))
                        .stroke(Color.green.gradient, style: StrokeStyle(lineWidth: 7, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Image(systemName: done ? "checkmark" : "moon.stars.fill")
                        .font(.title3.weight(.bold)).foregroundStyle(done ? Color.green : Color.indigo)
                }
                .frame(width: 62, height: 62)
                VStack(alignment: .leading, spacing: 2) {
                    Text(run != nil ? "準備中 \(min(idx + 1, steps.count))/\(steps.count)" : done ? "今夜の準備は済みました" : "今夜の準備")
                        .font(.caption.weight(.bold)).foregroundStyle(.indigo)
                    Text(run?.current?.name ?? "\(steps.count)工程").font(.title3.weight(.bold)).lineLimit(1)
                    Text("約\(n.estimateMinutes())分" + (n.startMinute.map { "・\(model.hm(model.time.startOfDay(model.now) + EpochMs($0) * MINUTE))から" } ?? ""))
                        .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                }
                Spacer(minLength: 0)
            }
            if !steps.isEmpty && !done {
                HStack(spacing: 4) {
                    ForEach(Array(steps.enumerated()), id: \.offset) { i, _ in
                        Capsule().fill(i < idx ? Color.indigo : i == idx && run != nil ? Color.indigo.opacity(0.6) : Color.indigo.opacity(0.15))
                            .frame(height: i == idx && run != nil ? 8 : 5)
                    }
                }
                .frame(height: 8)
            }
            Button {
                model.startNight()
                router.tasksPath = [.nightRun]
            } label: {
                Label(run != nil ? "夜の準備を続ける" : done ? "もう一度始める" : "夜の準備を始める",
                      systemImage: run != nil ? "arrow.forward.circle.fill" : "play.fill")
                    .font(.headline).frame(maxWidth: .infinity, minHeight: 50)
                    .foregroundStyle(.white)
                    .background(Color.indigo.gradient, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .buttonStyle(PressableStyle())
            .disabled(run == nil && n.enabledSteps.isEmpty)
        }
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private func rowLabel(_ t: String, _ s: String, _ c: Color) -> some View {
        HStack(spacing: 12) { RowIcon(symbol: s, tint: c); Text(t) }
    }
    private func toggle(_ s: MorningStep) {
        var r = model.night
        if let i = r.steps.firstIndex(where: { $0.id == s.id }) { r.steps[i].enabled.toggle(); model.saveNight(r) }
    }
    private func add() {
        let t = newStep.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        var r = model.night
        r.steps.append(MorningStep(name: t, group: "その他", plannedMinutes: 5))
        model.saveNight(r)
        newStep = ""
    }
}

private struct NightStepEditor: View {
    @State var step: MorningStep
    var onSave: (MorningStep) -> Void
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            Form {
                TextField("名前", text: $step.name)
                TextField("まとまり（例：入浴）", text: $step.group)
                Stepper(value: Binding(get: { step.plannedMinutes ?? 5 }, set: { step.plannedMinutes = $0 }), in: 1...120) {
                    LabeledContent("目安", value: "\(step.plannedMinutes ?? 5)分")
                }
                if let a = model.night.average(step) {
                    LabeledContent("実測の平均", value: "\(formatSeconds(a.ms))（\(a.count)回）")
                    Text("見込みの時間は、実測があればそちらを使います。").font(.footnote).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("工程").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("キャンセル") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    // 名前が空のままだと一覧の行が見えなくなるので、保存できないようにする
                    Button("保存") { onSave(step); dismiss() }
                        .disabled(step.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}

// MARK: - 夜の実行

struct NightRunView: View {
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var feedback = 0
    @State private var confirmStop = false
    @State private var stoppingID: String?
    /// この画面が出ている間だけ true（遅れて動く処理が、閉じたあとにタブバーを隠さないように）
    @State private var onScreen = false

    var body: some View {
        Group {
            if let run = model.night.active {
                TimelineView(.periodic(from: .now, by: 1)) { ctx in
                    running(run, now: model.time.ms(ctx.date))
                }
            } else {
                done
            }
        }
        .navigationTitle("夜の準備")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(model.night.active != nil && model.night.lockPhone)
        .toolbar {
            if model.night.active != nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("準備の操作", systemImage: "ellipsis.circle") { stoppingID = model.night.active?.id; confirmStop = true }
                }
            }
        }
        .confirmationDialog("夜の準備", isPresented: $confirmStop, titleVisibility: .visible) {
            if let id = stoppingID, let run = model.night.active, run.id == id {
                Button(run.isPaused ? "一時停止のまま閉じる" : "一時停止して閉じる") {
                    guard model.night.active?.id == id else { return }
                    if !run.isPaused { model.controlNight { $0.pause(now: model.now) } }
                    if model.night.active?.isPaused == true { dismiss() }
                }
                Button("中止して未着手に戻す", role: .destructive) { if model.cancelNight(expected: id) { dismiss() } }
                Button("今回だけ外す", role: .destructive) { if model.cancelNight(remove: true, expected: id) { dismiss() } }
            }
            Button("戻る", role: .cancel) {}
        } message: {
            Text("中止した記録は残ります。今回だけ外すと、この回のタスクも削除します。")
        }
        .sensoryFeedback(.success, trigger: feedback)
        .onAppear {
            onScreen = true
            keepAwake()
            hideTabBar()
        }
        // 終えたら画面を自動で消せるように戻す（「おやすみなさい」のまま一晩つけっぱなしにしない）
        .onChange(of: model.night.active?.id) { _, _ in keepAwake() }
        // アプリに戻るとタブバーが出し直されるので、もう一度隠す
        .onChange(of: scenePhase) { _, phase in if phase == .active && onScreen { hideTabBar() } }
        .onDisappear {
            onScreen = false
            UIApplication.shared.isIdleTimerDisabled = false
            withAnimation(DockTabBar.motion) { router.tabBarHidden = false }
        }
    }

    private func keepAwake() {
        UIApplication.shared.isIdleTimerDisabled = model.night.lockPhone && model.night.active != nil
    }

    /// 実行中は下のタブを隠して、工程だけに集中する（画面の切り替えで出し直されるので少し後で）
    private func hideTabBar() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            guard onScreen else { return }
            withAnimation(DockTabBar.motion) { router.tabBarHidden = true }
        }
    }

    /// 朝の準備の画面と同じ並び（工程目・進み具合・現在の工程・次・完了・戻る／一時停止／スキップ）。色だけ夜の藍
    private func running(_ run: MorningRun, now: EpochMs) -> some View {
        VStack(spacing: 20) {
            VStack(spacing: 6) {
                Text("全\(run.steps.count)工程中 \(min(run.steps.count, run.index + 1))工程目").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                ProgressView(value: Double(run.doneCount), total: Double(max(1, run.steps.count))).tint(.green)
                    .animation(Motion.value, value: run.doneCount)
            }
            Spacer(minLength: 0)
            if let cur = run.current {
                VStack(spacing: 8) {
                    Text(run.isPaused ? "一時停止中" : "現在").font(.caption.weight(.bold)).foregroundStyle(.indigo)
                    Text(cur.name).font(.system(size: 40, weight: .bold, design: .rounded)).multilineTextAlignment(.center)
                        .minimumScaleFactor(0.5).lineLimit(2)
                        .id(cur.id)
                        .transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: 8)), removal: .identity))
                    Text(clock(run.stepElapsed(now: now))).font(.system(size: 30, weight: .medium, design: .rounded)).monospacedDigit()
                        .foregroundStyle(run.isPaused ? .secondary : .primary)
                    if let m = cur.plannedMinutes { Text("目安 \(m)分").font(.caption).foregroundStyle(.secondary) }
                }
                .modifier(FollowsRunDrag(canGoBack: run.index > 0))
                if let n = run.next {
                    Label("次：\(n.name)", systemImage: "arrow.turn.down.right").font(.headline).foregroundStyle(.secondary)
                }
            }
            if run.needsReview(now: now) {
                Label("前回から時間が空いています。続けるか、右上からやめてください", systemImage: "clock.badge.exclamationmark")
                    .font(.footnote).foregroundStyle(.orange)
            }
            Spacer(minLength: 0)
            Text(run.isPaused ? "止めている間は数えません" : "左へなぞると完了・右へなぞると前の工程").font(.footnote).foregroundStyle(.secondary)
            Text("準備の経過 \(clock(run.elapsed(now: now)))").font(.subheadline).monospacedDigit().foregroundStyle(.secondary)
            RunControls(run: run, now: now, tint: .indigo, finishTitle: "夜の準備を完了",
                        onComplete: { complete() },
                        onBack: { model.controlNight { $0.back(now: model.now) } },
                        onTogglePause: { model.controlNight { r in if r.isPaused { r.resume(now: model.now) } else { r.pause(now: model.now) } } },
                        onSkip: { withAnimation(.snappy) { _ = model.advanceNight(skipped: true) } })
        }
        .padding()
        .modifier(RunSwipeArea(paused: run.isPaused) { t in
            guard !run.isPaused, abs(t.width) > abs(t.height) * 1.5 else { return }
            if t.width < 0 { complete() } else if run.index > 0 { model.controlNight { $0.back(now: model.now) } }
        })
        .background(alignment: .top) {
            // 進むほど上から夜の色が広がる（朝の朝日と対になる）
            LinearGradient(colors: [Color.indigo.opacity(0.2), .clear], startPoint: .top, endPoint: .bottom)
                .frame(height: 120 + 380 * CGFloat(run.doneCount) / CGFloat(max(1, run.steps.count)))
                .ignoresSafeArea()
                .animation(Motion.value, value: run.doneCount)
                .allowsHitTesting(false)
        }
        .animation(.easeOut(duration: 0.2), value: run.current?.id)
    }

    private func complete() {
        feedback += 1
        withAnimation(.snappy) { _ = model.advanceNight() }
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

    private var done: some View {
        VStack(spacing: 14) {
            // 0時をまたいで終えても、今夜の分の記録を出す。やめた夜は「中断しました」
            let last = model.night.lastTonight(now: model.now, time: model.time)
            let stopped = last?.cancelledAt != nil
            Image(systemName: stopped ? "moon.fill" : "moon.zzz.fill").font(.system(size: 56)).foregroundStyle(.indigo)
                .symbolEffect(.bounce, value: feedback)
            Text(stopped ? "夜の準備を中断しました" : "おやすみなさい").font(.title.weight(.bold))
            if let last, !stopped {
                Text("\(Int(last.elapsed(now: model.now) / MINUTE))分で\(last.measuredCount)工程").font(.headline).foregroundStyle(.secondary).monospacedDigit()
            }
            Button("閉じる") { dismiss() }.font(.headline).padding(.top, 6)
            if let last, !stopped, !last.steps.isEmpty {
                Button("最後の工程に戻る") {
                    var r = model.night
                    guard r.active == nil, let i = r.history.firstIndex(where: { $0.id == last.id }) else { return }
                    var run = r.history.remove(at: i)
                    // 終えてから戻るまでの時間は、準備の経過に入れない
                    if let end = run.finishedAt { run.pausedTotal += max(0, model.now - end) }
                    run.back(now: model.now)
                    r.active = run
                    guard model.saveNight(r) else { return }
                    model.nightTaskAction(.undoFinish, startedAt: run.startedAt)
                    model.nightTaskAction(.resume, startedAt: run.startedAt)
                }
                .font(.subheadline)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemGroupedBackground))
    }

    private func clock(_ ms: EpochMs) -> String {
        let s = Int(ms / 1000)
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, (s / 60) % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }
}


/// カレンダーの「夜の準備」を押したときの詳細：朝のタスクの詳細と同じく、夜の見出しと大きなボタンだけ
struct NightTaskDetail: View {
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(\.dismiss) private var dismiss
    let task: MTTask

    var body: some View {
        let n = model.night
        let run = n.active
        let tonight = n.nightDay(of: model.now, time: model.time)
        let isTonight = task.plannedStart.map { model.time.isSameDay($0, tonight) } == true
        List {
            Section {
                VStack(spacing: 12) {
                    ZStack {
                        Circle().fill(Color.indigo.opacity(0.14))
                        Image(systemName: task.isDone ? "checkmark" : "moon.stars.fill").font(.system(size: 30, weight: .bold))
                            .foregroundStyle(task.isDone ? Color.green : Color.indigo)
                    }
                    .frame(width: 76, height: 76)
                    Text("夜の準備").font(.title2.weight(.bold))
                    if let s = task.plannedStart, let e = task.plannedEnd {
                        Text("\(model.time.dayLabel(s)) \(model.hm(s))〜\(model.hm(e))").font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                    }
                    Text("\(n.enabledSteps.count)工程・約\(n.estimateMinutes())分").font(.caption).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            }
            .listRowBackground(Color.clear)
            if isTonight && !task.isDone && !task.isCancelled {
                Section {
                    Button { model.startTask(task, router: router) } label: {
                        Label(run != nil ? "夜の準備を続ける" : "夜の準備を始める",
                              systemImage: run != nil ? "arrow.forward.circle.fill" : "play.fill")
                            .font(.headline).frame(maxWidth: .infinity, minHeight: 50)
                            .foregroundStyle(.white)
                            .background(Color.indigo.gradient, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(PressableStyle())
                    .disabled(run == nil && n.enabledSteps.isEmpty)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                }
            }
            Section {
                Button {
                    dismiss()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { router.openTasks(.night) }
                } label: { Label("工程と時刻を編集", systemImage: "slider.horizontal.3") }
            }
        }
    }
}
