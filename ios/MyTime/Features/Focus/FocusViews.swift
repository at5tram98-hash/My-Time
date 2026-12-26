import FamilyControls
import SwiftUI
import MyTimeCore

/// 集中モードの全面の画面：対象・経過時間・制限の状態・作業完了
struct FocusCover: View {
    var onMinimize: () -> Void
    /// 朝・夜：工程の画面へ（制限は続く）
    var onSteps: () -> Void
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var confirm = false
    @State private var breathe = false
    private let focus = FocusMode.shared

    var body: some View {
        let target = focus.currentTarget(model: model)
        let tint = target?.tint ?? .blue
        ZStack {
            Color.black.ignoresSafeArea()
            RadialGradient(colors: [tint.opacity(0.55), .clear], center: .init(x: 0.5, y: 0.36), startRadius: 10, endRadius: 420)
                .opacity(breathe ? 1 : 0.65).ignoresSafeArea()
                .animation(reduceMotion || Motion.calm ? nil : .easeInOut(duration: 3.2).repeatForever(autoreverses: true), value: breathe)
            if let target {
                VStack(spacing: 0) {
                    HStack {
                        Label("集中モード", systemImage: "lock.fill").font(.subheadline.weight(.semibold)).foregroundStyle(.white.opacity(0.75))
                        Spacer()
                        Button(action: onMinimize) {
                            Image(systemName: "chevron.down").font(.body.weight(.semibold)).foregroundStyle(.white.opacity(0.85))
                                .frame(width: 44, height: 44).background(Circle().fill(.white.opacity(0.12)))
                        }
                        .buttonStyle(PressableStyle())
                        .accessibilityLabel("画面を小さくする").accessibilityIdentifier("focusMinimize")
                    }
                    Spacer(minLength: 12)
                    dial(target)
                    Text(target.title).font(.title.weight(.bold)).foregroundStyle(.white)
                        .multilineTextAlignment(.center).lineLimit(3).minimumScaleFactor(0.7).padding(.top, 32)
                    Text("\(model.hm(target.since))〜\(model.hm(target.until))の予定").font(.subheadline).foregroundStyle(.white.opacity(0.65)).monospacedDigit().padding(.top, 6)
                    Spacer(minLength: 12)
                    shield
                    if hasSteps(target) {
                        Button(action: onSteps) {
                            Text("工程を進める").font(.headline).frame(maxWidth: .infinity).frame(height: 52).foregroundStyle(.white)
                                .background(Capsule().fill(.white.opacity(0.16)))
                        }
                        .buttonStyle(PressableStyle()).accessibilityIdentifier("focusSteps").padding(.top, 20)
                    }
                    Button { confirm = true } label: {
                        Label("作業完了", systemImage: "checkmark").font(.title3.weight(.bold))
                            .frame(maxWidth: .infinity).frame(height: 60).foregroundStyle(.black)
                            .background(Capsule().fill(.white))
                    }
                    .buttonStyle(PressableStyle())
                    .accessibilityIdentifier("focusComplete")
                    .padding(.top, hasSteps(target) ? 10 : 20)
                }
                .padding(.horizontal, 24).padding(.top, 8).padding(.bottom, 20)
            }
        }
        .preferredColorScheme(.dark)
        .interactiveDismissDisabled()
        .onAppear { breathe = true }
        .sensoryFeedback(.success, trigger: focus.records.count)
        .confirmationDialog("作業は終わりましたか？", isPresented: $confirm, titleVisibility: .visible) {
            Button("完了して制限を解除") { focus.complete(model: model) }
            Button("まだ続ける", role: .cancel) {}
        }
        // 保存できなかったとき：制限は続いたまま、理由をこの画面で伝える
        .alert("できませんでした", isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
            Button("OK", role: .cancel) { model.errorMessage = nil }
        } message: { Text(model.errorMessage ?? "") }
    }

    private func hasSteps(_ t: FocusTarget) -> Bool {
        switch t.kind { case .morning, .night: return true; default: return false }
    }

    /// 予定の長さに対する進み（輪）と、経過時間
    private func dial(_ target: FocusTarget) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let now = model.time.ms(ctx.date), begin = EpochMs(focus.session?.startedAt ?? Double(target.since))
            let ratio = min(1, max(0, Double(now - begin) / Double(max(MINUTE, target.until - begin))))
            let over = Int((now - target.until) / MINUTE)
            ZStack {
                Circle().stroke(.white.opacity(0.12), lineWidth: 12)
                Circle().trim(from: 0, to: ratio)
                    .stroke(target.tint.gradient, style: StrokeStyle(lineWidth: 12, lineCap: .round)).rotationEffect(.degrees(-90))
                    .animation(reduceMotion ? nil : .smooth, value: ratio)
                VStack(spacing: 6) {
                    Image(systemName: target.symbol).font(.title2.weight(.semibold)).foregroundStyle(target.tint).brightness(0.15)
                    Text(FocusTime.clock(now - begin)).font(.system(size: 52, weight: .semibold, design: .rounded)).monospacedDigit()
                        .foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.5).contentTransition(.numericText())
                        .accessibilityIdentifier("focusElapsed")
                    Text(over > 0 ? "予定を\(durationLabel(over))過ぎています" : "経過").font(.footnote).foregroundStyle(.white.opacity(0.6)).monospacedDigit()
                }
                .padding(28)
            }
            .frame(width: 272, height: 272)
        }
    }

    /// 制限の状態。できていないことを、できているように見せない
    private var shield: some View {
        VStack(spacing: 10) {
            if focus.canShield {
                if !focus.selection.applicationTokens.isEmpty {
                    HStack(spacing: 6) {
                        ForEach(Array(focus.selection.applicationTokens.prefix(7)), id: \.self) { Label($0).labelStyle(.iconOnly) }
                    }
                }
                Label("\(focus.selectedCount)件を作業完了まで制限中", systemImage: "hand.raised.fill").foregroundStyle(.white.opacity(0.85))
            } else {
                Label(FocusShared.isEntitled ? "アプリの制限は未設定です" : "この署名ではアプリを制限できません", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.yellow)
            }
        }
        .font(.subheadline.weight(.medium))
    }
}

enum FocusTime {
    static func clock(_ ms: EpochMs) -> String {
        let s = max(0, Int(ms / 1000))
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }
}

/// 集中モードの画面を小さくしているときの1行（押すと戻る）
struct FocusBar: View {
    @Environment(AppModel.self) private var model
    private let focus = FocusMode.shared
    var body: some View {
        if let s = focus.session, focus.minimized {
            Button { withAnimation(.snappy) { focus.minimized = false } } label: {
                HStack(spacing: 10) {
                    Image(systemName: "lock.fill").font(.footnote.weight(.bold))
                    Text(s.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                    Spacer(minLength: 8)
                    TimelineView(.periodic(from: .now, by: 1)) { ctx in
                        Text(FocusTime.clock(model.time.ms(ctx.date) - EpochMs(s.startedAt))).font(.subheadline.weight(.semibold)).monospacedDigit()
                    }
                    Image(systemName: "chevron.up").font(.caption.weight(.bold)).opacity(0.7)
                }
                .foregroundStyle(.white).padding(.horizontal, 16).frame(height: 44)
                .background(Capsule().fill((focus.currentTarget(model: model)?.tint ?? .blue).gradient))
                .padding(.horizontal, 12).padding(.vertical, 4)
            }
            .buttonStyle(PressableStyle())
            .accessibilityIdentifier("focusBar")
            .transition(.move(edge: .top).combined(with: .opacity))
        }
    }
}

/// Device Control の設定：制限するアプリ・許可・次の予定・記録
struct DeviceControlView: View {
    @Environment(AppModel.self) private var model
    @AppStorage(FocusMode.morningKey) private var morning = true
    @State private var picking = false
    @State private var draft = FamilyActivitySelection()
    private let focus = FocusMode.shared

    var body: some View {
        let next = focus.targets(model: model, from: model.now, to: model.now + 7 * DAY)
        List {
            Section {
                if FocusShared.isEntitled {
                    Button { pick() } label: {
                        HStack {
                            LayerRow(title: "制限するアプリ", symbol: "apps.iphone", tint: .red, value: focus.selectedCount == 0 ? "選ぶ" : "\(focus.selectedCount)件")
                            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                        }
                    }
                    .accessibilityIdentifier("focusPick")
                    LayerRow(title: "スクリーンタイム", symbol: "hourglass", tint: .indigo, value: focus.approved ? "許可済み" : "未許可", valueTint: focus.approved ? nil : .red)
                } else {
                    LayerRow(title: "アプリの制限", symbol: "apps.iphone", tint: .gray, value: "使えません")
                }
                LayerRow(title: "アラーム", symbol: "alarm.fill", tint: .orange, value: AlarmService.stateText)
                if !TaskAlarms.systemAlarmsActive || (FocusShared.isEntitled && !focus.approved) {
                    Button("許可する") {
                        // 一度断ったあとは、もう聞けない。設定アプリを開く
                        if AlarmService.stateText == "許可されていません", !FocusShared.isEntitled || focus.approved, let u = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(u)
                        } else {
                            Task { await focus.requestAccess(); model.scheduleNotifications() }
                        }
                    }
                }
            } footer: {
                Text(focus.accessError ?? (FocusShared.isEntitled
                    ? "時刻になると、選んだアプリを「作業完了」まで制限します。MyTime と、連絡に使うアプリは選ばないでください。iOS の設定でスクリーンタイムの許可を取り消すと、制限は外れます。"
                    : "アプリの制限には、有料の Apple Developer Program の署名で入れ直す必要があります。いまは、アラーム・集中モードの画面・記録だけが動きます。"))
            }
            Section("使う場面") {
                Toggle(isOn: $morning) { LayerRow(title: "朝の準備", symbol: "sunrise.fill", tint: .orange) }
                    .onChange(of: morning) { _, on in if on { focus.activateFromNow(model: model) }; changed() }
                Toggle(isOn: Binding(get: { model.night.lockPhone }, set: { v in if v { focus.activateFromNow(model: model) }; var r = model.night; r.lockPhone = v; model.saveNight(r); changed() })) {
                    LayerRow(title: "夜の準備", symbol: "moon.stars.fill", tint: .indigo)
                }
            }
            Section {
                if next.isEmpty { Text("予定はありません").foregroundStyle(.secondary) }
                // 毎日の朝・夜は次の1回だけ（同じ名前で埋めない）
                ForEach(next.enumerated().filter { i, t in !next[..<i].contains { $0.title == t.title } }.map(\.element).prefix(5)) { t in
                    LayerRow(title: t.title, symbol: t.symbol, tint: t.tint, value: (model.time.isSameDay(t.since, model.now) ? "" : model.time.dayLabel(t.since) + " ") + model.hm(t.since))
                }
            } header: { Text("次に始まる") } footer: { Text("予定・タスクは、作成画面の「Device Control」をオンにすると加わります。") }
            if !focus.records.isEmpty {
                Section {
                    NavigationLink { FocusRecordsView() } label: {
                        let week = focus.records.filter { $0.endedAt > Double(model.now - 7 * DAY) }.reduce(0) { $0 + $1.minutes }
                        LayerRow(title: "記録", symbol: "chart.bar.fill", tint: .green, value: "7日で\(durationLabel(week))")
                    }
                    .accessibilityIdentifier("focusRecords")
                }
            }
        }
        .navigationTitle("Device Control")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { focus.refreshAccess() }
        .familyActivityPicker(isPresented: $picking, selection: $draft)
        .onChange(of: picking) { _, open in
            guard !open else { return }
            focus.save(selection: draft); changed()
        }
    }

    private func pick() {
        Task {
            await focus.requestAccess()
            guard focus.approved else { return }
            draft = focus.selection
            picking = true
        }
    }
    private func changed() { focus.reconcile(model: model); model.scheduleNotifications() }
}

/// 集中モードの記録（終えた日ごと）
struct FocusRecordsView: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        let groups = Dictionary(grouping: FocusMode.shared.records) { model.time.startOfDay(EpochMs($0.endedAt)) }.sorted { $0.key > $1.key }
        List {
            ForEach(groups, id: \.key) { day, items in
                Section {
                    ForEach(items) { r in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(r.title).lineLimit(1)
                                Text("\(model.hm(EpochMs(r.startedAt)))〜\(model.hm(EpochMs(r.endedAt)))に完了").font(.caption).foregroundStyle(.secondary).monospacedDigit()
                            }
                            Spacer()
                            Text(durationLabel(r.minutes)).font(.body.weight(.semibold)).monospacedDigit()
                        }
                    }
                } header: { Text(model.time.dayLabel(day)) }
            }
        }
        .overlay { if groups.isEmpty { ContentUnavailableView("集中の記録はまだありません", systemImage: "scope") } }
        .navigationTitle("集中の記録")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Device Control をオンにした場所から、制限するアプリの設定へ進む1行
struct DeviceControlLink: View {
    var body: some View {
        NavigationLink { DeviceControlView() } label: { LayerRow(title: "制限するアプリ", symbol: "apps.iphone", tint: .red, value: FocusMode.shared.statusText) }
            .accessibilityIdentifier("deviceControlLink")
    }
}
