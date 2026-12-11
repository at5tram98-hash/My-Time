import SwiftUI
import MyTimeCore

// MARK: - 夜のホーム（工程・始める時刻・スマホをロックする）

struct NightHomeView: View {
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @State private var newStep = ""
    @State private var editingStep: MorningStep?
    private let names = ["日", "月", "火", "水", "木", "金", "土"]

    var body: some View {
        let n = model.night
        List {
            Section { hero(n) }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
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
            } header: { Text("時刻") }
            Section {
                Toggle(isOn: Binding(get: { n.lockPhone }, set: { v in var r = n; r.lockPhone = v; model.saveNight(r) })) {
                    VStack(alignment: .leading, spacing: 2) {
                        rowLabel("スマホをロックする", "lock.iphone", .red)
                        Text("始める時刻から、始めるまで数分おきに鳴らします。始めたら終わるまで、この画面を全面に出します。")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                .tint(.red)
            }
            Section {
                ForEach(n.steps) { s in
                    Button { editingStep = s } label: {
                        HStack(spacing: 12) {
                            Image(systemName: s.enabled ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(s.enabled ? Color.indigo : .secondary).font(.title3)
                                .onTapGesture { toggle(s) }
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
            } header: { Text("工程") } footer: { Text("左の丸で今夜やるかを切り替え、押すと目安の時間を変えられます。") }
            if !n.history.isEmpty {
                Section("最近の夜") {
                    ForEach(n.history.prefix(5), id: \.id) { r in
                        HStack {
                            Text(model.time.dayLabel(r.startedAt))
                            Spacer()
                            Text(r.cancelledAt != nil ? "中断" : "\(Int(r.elapsed(now: model.now) / MINUTE))分・\(r.measuredCount)/\(r.steps.count)工程")
                                .foregroundStyle(.secondary).monospacedDigit()
                        }
                    }
                }
            }
        }
        .navigationTitle("夜")
        .toolbar { EditButton() }
        .sheet(item: $editingStep) { s in
            NightStepEditor(step: s) { updated in
                var r = model.night
                if let i = r.steps.firstIndex(where: { $0.id == updated.id }) { r.steps[i] = updated; model.saveNight(r) }
            }
            .presentationDetents([.medium])
        }
    }

    private func hero(_ n: NightRoutine) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(n.startedToday(now: model.now, time: model.time) ? "今夜は済みました" : "今夜の準備").font(.subheadline.weight(.semibold)).foregroundStyle(.white.opacity(0.8))
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text("約\(n.estimateMinutes())").font(.system(size: 44, weight: .bold, design: .rounded)).monospacedDigit()
                        Text("分").font(.title3.weight(.semibold))
                    }
                    .foregroundStyle(.white)
                    Text("\(n.enabledSteps.count)工程" + (n.startMinute.map { "・\(model.hm(model.time.startOfDay(model.now) + EpochMs($0) * MINUTE))から" } ?? ""))
                        .font(.subheadline).foregroundStyle(.white.opacity(0.85)).monospacedDigit()
                }
                Spacer()
                Image(systemName: "moon.stars.fill").font(.system(size: 40)).foregroundStyle(.white.opacity(0.9))
                    .symbolEffect(.pulse, options: .repeating.speed(0.4))
            }
            Button {
                model.startNight()
                router.tasksPath = [.nightRun]
            } label: {
                Label(n.active != nil ? "続ける" : "夜の準備を始める", systemImage: "play.fill")
                    .font(.headline).frame(maxWidth: .infinity).frame(height: 50)
                    .foregroundStyle(.indigo)
                    .background(Capsule().fill(.white))
            }
            .buttonStyle(PressableStyle())
            .disabled(n.enabledSteps.isEmpty)
        }
        .padding(20)
        .background(RoundedRectangle(cornerRadius: 24, style: .continuous)
            .fill(LinearGradient(colors: [Color(red: 0.16, green: 0.14, blue: 0.42), .indigo], startPoint: .topLeading, endPoint: .bottomTrailing)))
        .padding(.horizontal, 16)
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
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            Form {
                TextField("名前", text: $step.name)
                TextField("まとまり（例：入浴）", text: $step.group)
                Stepper(value: Binding(get: { step.plannedMinutes ?? 5 }, set: { step.plannedMinutes = $0 }), in: 1...120) {
                    LabeledContent("目安", value: "\(step.plannedMinutes ?? 5)分")
                }
            }
            .navigationTitle("工程").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("キャンセル") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("保存") { onSave(step); dismiss() } }
            }
        }
    }
}

// MARK: - 夜の実行

struct NightRunView: View {
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(\.dismiss) private var dismiss
    @State private var feedback = 0
    @State private var finished = false
    @State private var confirmStop = false

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.07, green: 0.06, blue: 0.2), Color(red: 0.16, green: 0.14, blue: 0.42)], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
            if let run = model.night.active {
                TimelineView(.periodic(from: .now, by: 1)) { ctx in
                    running(run, now: model.time.ms(ctx.date))
                }
            } else {
                done
            }
        }
        .preferredColorScheme(.dark)
        .navigationBarBackButtonHidden(model.night.active != nil && model.night.lockPhone)
        .toolbar {
            if model.night.active != nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("やめる", systemImage: "xmark") { confirmStop = true }
                }
            }
        }
        .confirmationDialog("夜の準備をやめますか？", isPresented: $confirmStop, titleVisibility: .visible) {
            Button("やめる（記録は中断として残す）", role: .destructive) { model.cancelNight() }
            Button("続ける", role: .cancel) {}
        }
        .sensoryFeedback(.success, trigger: feedback)
        // スマホをロックする：終わるまで画面を消さない
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = model.night.lockPhone && model.night.active != nil
            // 実行中は下のタブを隠して、工程だけに集中する（画面の切り替えで出し直されるので少し後で）
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { withAnimation(DockTabBar.motion) { router.tabBarHidden = true } }
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            withAnimation(DockTabBar.motion) { router.tabBarHidden = false }
        }
    }

    private func running(_ run: MorningRun, now: EpochMs) -> some View {
        let total = max(1, run.steps.count)
        let progress = Double(run.doneCount) / Double(total)
        return VStack(spacing: 22) {
            HStack {
                Text("夜の準備").font(.headline).foregroundStyle(.white.opacity(0.8))
                Spacer()
                Text("\(min(run.index + 1, total)) / \(total)").font(.headline).monospacedDigit().foregroundStyle(.white.opacity(0.8))
            }
            ZStack {
                Circle().stroke(.white.opacity(0.12), lineWidth: 14)
                Circle().trim(from: 0, to: progress).stroke(Color.indigo.gradient, style: StrokeStyle(lineWidth: 14, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.smooth, value: progress)
                VStack(spacing: 6) {
                    if let cur = run.current {
                        Text(cur.group).font(.subheadline.weight(.semibold)).foregroundStyle(Color(red: 0.72, green: 0.7, blue: 1))
                        Text(cur.name).font(.system(size: 34, weight: .bold, design: .rounded)).foregroundStyle(.white)
                            .multilineTextAlignment(.center).minimumScaleFactor(0.6).lineLimit(2)
                            .contentTransition(.opacity)
                        Text(clock(run.stepElapsed(now: now))).font(.system(size: 26, weight: .medium, design: .rounded)).monospacedDigit()
                            .foregroundStyle(run.isPaused ? .white.opacity(0.4) : .white.opacity(0.9))
                            .contentTransition(.numericText())
                        if let m = cur.plannedMinutes { Text("目安 \(m)分").font(.caption).foregroundStyle(.white.opacity(0.6)) }
                    }
                }
                .padding(30)
            }
            .frame(width: 280, height: 280)
            if let next = run.next {
                Label("次：\(next.name)", systemImage: "arrow.turn.down.right").font(.subheadline).foregroundStyle(.white.opacity(0.7))
            } else {
                Label("これで最後です", systemImage: "moon.zzz.fill").font(.subheadline).foregroundStyle(.white.opacity(0.7))
            }
            Spacer(minLength: 0)
            Button {
                feedback += 1
                withAnimation(.snappy) { model.advanceNight() }
            } label: {
                Label(run.next == nil ? "終わり・おやすみ" : "できた", systemImage: "checkmark")
                    .font(.title3.weight(.bold)).frame(maxWidth: .infinity).frame(height: 60)
                    .foregroundStyle(.white)
                    .background(Capsule().fill(Color.indigo.gradient))
            }
            .buttonStyle(PressableStyle())
            HStack(spacing: 28) {
                Button("戻る", systemImage: "chevron.backward") { model.controlNight { $0.back(now: model.now) } }
                    .disabled(run.index == 0)
                Button(run.isPaused ? "再開" : "一時停止", systemImage: run.isPaused ? "play.fill" : "pause.fill") {
                    model.controlNight { r in if r.isPaused { r.resume(now: model.now) } else { r.pause(now: model.now) } }
                }
                Button("スキップ", systemImage: "forward.end") { withAnimation(.snappy) { model.advanceNight(skipped: true) } }
            }
            .font(.subheadline).foregroundStyle(.white.opacity(0.8)).buttonStyle(.borderless)
        }
        .padding(.horizontal, 24).padding(.bottom, 24).padding(.top, 8)
    }

    private var done: some View {
        VStack(spacing: 16) {
            Image(systemName: "moon.zzz.fill").font(.system(size: 64)).foregroundStyle(.white)
                .symbolEffect(.bounce, value: feedback)
            Text("おやすみなさい").font(.largeTitle.weight(.bold)).foregroundStyle(.white)
            if let last = model.night.history.first, model.time.isSameDay(last.startedAt, model.now) {
                Text("\(Int(last.elapsed(now: model.now) / MINUTE))分で\(last.measuredCount)工程").font(.headline).foregroundStyle(.white.opacity(0.75)).monospacedDigit()
            }
            Button("閉じる") { dismiss() }.font(.headline).foregroundStyle(.white).padding(.top, 8)
        }
    }

    private func clock(_ ms: EpochMs) -> String {
        let s = Int(ms / 1000)
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}
