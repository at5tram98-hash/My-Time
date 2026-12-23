import SwiftUI
import MyTimeCore

// MARK: - 種類ごとの設定（一覧）

struct SpecSettingsListView: View {
    @Environment(AppModel.self) private var model
    @State private var query = ""

    var body: some View {
        List {
            ForEach(SpecGroup.allCases, id: \.self) { g in
                let defs = SPEC_PICKABLE.filter { $0.group == g && (query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) || $0.blurb.localizedCaseInsensitiveContains(query)) }
                if !defs.isEmpty {
                    Section(g.label) {
                        ForEach(defs) { d in
                            NavigationLink { SpecSettingsView(type: d.id) } label: { row(d) }
                        }
                    }
                }
            }
        }
        .searchable(text: $query, prompt: "種類を探す")
        .navigationTitle("種類ごとの設定")
    }

    private func row(_ d: SpecDef) -> some View {
        let s = model.specSetting(d.id)
        return HStack(spacing: 12) {
            Image(systemName: model.specSymbol(d.id)).font(.system(size: 14, weight: .semibold)).foregroundStyle(model.specTint(d.id).inkOnFill)
                .frame(width: 30, height: 30).background(model.specTint(d.id).gradient, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .opacity(s.enabled ? 1 : 0.4)
                .saturation(s.enabled ? 1 : 0)
                .animation(Motion.pop, value: s.enabled)
            VStack(alignment: .leading, spacing: 1) {
                Text(d.name).foregroundStyle(s.enabled ? .primary : .secondary)
                Text(s.enabled ? d.blurb : "オフ（種類の選択に出しません）").font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
    }
}

// MARK: - 種類ごとの設定（1つ）

struct SpecSettingsView: View {
    var type: SpecTypeId
    @Environment(AppModel.self) private var model
    @State private var s = SpecSettings()
    @State private var loaded = false

    private static let symbols = ["briefcase.fill", "graduationcap.fill", "book.fill", "pencil", "doc.text.fill", "target", "star.fill", "cart.fill", "heart.fill", "airplane", "tram.fill", "sun.max.fill", "sunrise.fill", "sparkles", "bubbles.and.sparkles.fill", "frying.pan.fill", "figure.run", "laptopcomputer", "creditcard.fill", "music.note", "yensign.circle.fill", "person.3.fill", "lightbulb.fill", "calendar"]
    private static let colors = ["#FF453A", "#FF9F0A", "#FFD60A", "#34C759", "#30B0C7", "#64D2FF", "#0A84FF", "#5E5CE6", "#BF5AF2", "#FF375F", "#A2845E", "#8E8E93"]

    var body: some View {
        let def = SPEC_BY_ID[type]!
        Form {
            Section {
                Toggle(isOn: $s.enabled) { Label("この種類を使う", systemImage: "checkmark.circle") }
            } footer: { Text("オフにすると種類の選択に出しません。すでにある予定・タスクはそのまま残ります。") }

            if type == .cleaning || type == .morning || type == .shift || type == .payday {
                Section("専用の画面") {
                    switch type {
                    case .cleaning: NavigationLink { CleaningHomeView() } label: { Label("清掃の場所・頻度・履歴", systemImage: "bubbles.and.sparkles.fill") }
                    case .morning: NavigationLink { MorningHomeView() } label: { Label("起床アラーム・顔と髪の工程", systemImage: "sunrise.fill") }
                    default: NavigationLink { EmployersView() } label: { Label("勤務先と給与", systemImage: "yensign.circle.fill") }
                    }
                }
            }

            Section("見た目") {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach([def.symbol] + Self.symbols.filter { $0 != def.symbol }, id: \.self) { sym in
                            Button { s.symbol = sym == def.symbol ? nil : sym } label: {
                                Image(systemName: sym).frame(width: 36, height: 36)
                                    .background(Circle().fill((s.symbol ?? def.symbol) == sym ? model.specTint(type).opacity(0.25) : Color(.tertiarySystemFill)))
                            }
                            .buttonStyle(.plain).accessibilityLabel(sym)
                        }
                    }
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 2) {
                        ForEach([def.color] + Self.colors.filter { $0 != def.color }, id: \.self) { c in
                            Button { s.color = c == def.color ? nil : c } label: {
                                Circle().fill(Color(hex: c)).frame(width: 24, height: 24)
                                    .overlay { if (s.color ?? def.color) == c { Image(systemName: "checkmark").font(.caption2.bold()).foregroundStyle(Color(hex: c).inkOnFill) } }
                                    .frame(width: 36, height: 36).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain).accessibilityLabel("色 \(c)")
                        }
                    }
                }
            }

            Section {
                Picker("既定の所要時間", selection: $s.defaultMinutes) {
                    Text("指定しない").tag(Int?.none)
                    ForEach([15, 30, 45, 60, 90, 120, 180, 240], id: \.self) { m in Text(m < 60 ? "\(m)分" : "\(m / 60)時間\(m % 60 == 0 ? "" : "\(m % 60)分")").tag(Optional(m)) }
                }
                Picker("通知", selection: $s.notifyBefore) {
                    Text("指定しない").tag(Int?.none)
                    ForEach([0, 5, 10, 15, 30, 60, 1440], id: \.self) { m in Text(NotifyPicker.label(m)).tag(Optional(m)) }
                }
                Picker("繰り返し", selection: $s.repeatRule) {
                    Text("指定しない").tag(String?.none)
                    Text("毎日").tag(Optional("daily")); Text("毎週").tag(Optional("weekly")); Text("毎月").tag(Optional("monthly"))
                }
                if !def.isEvent && type != .morning && type != .cleaning {
                    Toggle(isOn: $s.autoStart) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text("時刻になったら自動で開始")
                            Text("開始の時刻に実行中にします（タスクごとに変えられます）").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .tint(.green)
                }
                Picker("カレンダーへの表示", selection: $s.calendarDisplay) {
                    Text("ふつう").tag("normal"); Text("薄く").tag("quiet"); Text("出さない").tag("hidden")
                }
            } header: { Text("新しく作るときの既定") } footer: { Text("この種類を選んだときに、所要時間・通知・繰り返しを自動で入れます。") }

            if !def.fields.isEmpty {
                Section {
                    ForEach(def.fields, id: \.key) { f in
                        Toggle(f.label, isOn: Binding(get: { !s.hiddenFields.contains(f.key) }, set: { on in if on { s.hiddenFields.remove(f.key) } else { s.hiddenFields.insert(f.key) } }))
                    }
                } header: { Text("専門項目") } footer: { Text("オフにした項目は入力画面に出しません（保存済みの値は消えません）。") }
            }

            Section {
                if s.templates.isEmpty { Text("入力画面の「テンプレートとして保存」で追加できます").font(.subheadline).foregroundStyle(.secondary) }
                ForEach(s.templates) { t in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(t.name)
                        Text(t.title + (t.minutes.map { "・\($0)分" } ?? "")).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .onDelete { s.templates.remove(atOffsets: $0) }
            } header: { Text("テンプレート") }

            historySection(def)

            Section {
                Button("既定に戻す", role: .destructive) { s = SpecSettings() }
            }
        }
        .navigationTitle(def.name)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { if !loaded { s = model.specSetting(type); loaded = true } }
        .onChange(of: s) { _, v in model.saveSpecSetting(type, v) }
    }

    @ViewBuilder
    private func historySection(_ def: SpecDef) -> some View {
        let now = model.now
        let monthAgo = model.time.addDays(now, -30)
        let tasks = model.tasks.filter { $0.specType == type }
        let events = model.events.filter { $0.specType == type }
        let done = tasks.filter(\.isDone)
        let worked = done.reduce(EpochMs(0)) { $0 + workedMs($1, at: now) }
        let recent = tasks.filter { ($0.plannedStart ?? $0.createdAt) >= monthAgo }.count + events.filter { $0.start >= monthAgo }.count
        Section {
            LabeledContent("登録した数", value: "予定 \(events.count)・タスク \(tasks.count)")
            LabeledContent("完了したタスク", value: "\(done.count)件")
            if worked > 0 { LabeledContent("完了までの作業時間", value: formatDuration(worked)) }
            LabeledContent("最近30日", value: "\(recent)件")
            if type == .cleaning { LabeledContent("清掃の記録", value: "\(model.cleaning.history.count)回") }
            if type == .morning { LabeledContent("朝の記録", value: "\(model.morning.history.count)回") }
        } header: { Text("履歴・実績") }
    }
}

// MARK: - Live Activity の設定

struct LiveActivitySettingsView: View {
    @AppStorage(Prefs.liveDuring) private var liveDuring = true
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @State private var p = LivePrefs()
    @State private var initialTimings = LivePrefs()
    @State private var loaded = false
    @State private var active: [String] = []
    @State private var confirmEnd = false
    @State private var result: String?
    @State private var checking = false
    @State private var lastChecked: Date?
    @State private var canDisplay = false

    private var kinds: [LiveKind] { LivePlanner.kindOrder(p.priorityOrder) }

    var body: some View {
        Form {
            Section {
                Toggle(isOn: $p.privacy) { Label("人前モード", systemImage: "eye.slash") }
            } footer: { Text("オンにすると、ロック画面とダイナミックアイランドに予定の名前・教室・場所を出さず「授業」「勤務」などだけを出します。") }
            Section {
                if let resume = p.pauseEnd(at: model.now) {
                    LabeledContent("再開の目安", value: "\(model.time.dayLabel(resume)) \(model.hm(resume))")
                    Button("表示を再開", systemImage: "play.fill") { p.pausedUntil = nil }
                } else {
                    Menu("表示を一時休止", systemImage: "pause.circle") {
                        Button("15分間") { p.pausedUntil = model.now + 15 * MINUTE }
                        Button("1時間") { p.pausedUntil = model.now + HOUR }
                        Button("今日いっぱい") { p.pausedUntil = model.time.addDays(model.time.startOfDay(model.now), 1) }
                    }
                    .accessibilityIdentifier("live.pause")
                }
            } footer: { Text("ロック画面とダイナミックアイランドの表示を一時的に休みます。") }
            // 1段目は値だけ。種類・出し始め・確認は進んだ先で
            Section {
                NavigationLink { layer("出す種類") {
            Section {
                Menu("表示する種類をまとめて選ぶ", systemImage: "line.3.horizontal.decrease.circle") {
                    Button("すべての種類") { p.disabled = [] }
                    Button("実行中の作業") {
                        p.disabled = Set(kinds).subtracting([.morning, .cleaning, .study, .task])
                    }
                    Button("時刻のある予定") {
                        p.disabled = Set(kinds).subtracting([.shift, .classNext, .transit, .checkpoint, .event])
                    }
                    Button("すべて非表示") { p.disabled = Set(kinds) }
                }
                .accessibilityIdentifier("live.kindPresets")
                ForEach(kinds, id: \.self) { k in
                    Toggle(k.label, isOn: Binding(get: { !p.disabled.contains(k) }, set: { on in if on { p.disabled.remove(k) } else { p.disabled.insert(k) } }))
                }
            }
            footer: { Text("通常は上の種類から選びます。急ぎのチェックポイントは優先度が上がります。") }
            Section {
                NavigationLink {
                    LivePriorityOrderView(order: $p.priorityOrder, disabled: p.disabled)
                } label: {
                    Label("表示の優先順位", systemImage: "arrow.up.arrow.down")
                }
                .accessibilityIdentifier("live.priorityOrder")
            }
                } } label: { LayerRow(title: "出す種類", symbol: "checklist", tint: .blue, value: "\(kinds.count - p.disabled.count)/\(kinds.count)") }
                    .accessibilityIdentifier("live.kinds")
                NavigationLink { layer("出し始める時刻") {
            Section {
                Picker("同時に出す数", selection: $p.maxConcurrent) { Text("1つ").tag(1); Text("2つ").tag(2) }
                GlassSlider(value: $p.classLeadMinutes, steps: timingChoices([0, 10, 15, 20, 30, 45, 60, 90, 120], including: initialTimings.classLeadMinutes), label: leadLabel, tint: .indigo, symbol: "graduationcap.fill", title: "授業：開始の")
                GlassSlider(value: $p.eventLeadMinutes, steps: timingChoices([0, 5, 10, 15, 20, 30, 45, 60], including: initialTimings.eventLeadMinutes), label: leadLabel, tint: .blue, symbol: "calendar", title: "予定：開始の")
                GlassSlider(value: $p.transitLeadMinutes, steps: timingChoices([0, 5, 10, 15, 20, 30, 45, 60], including: initialTimings.transitLeadMinutes), label: leadLabel, tint: .gray, symbol: "figure.walk", title: "移動：出発の")
                GlassSlider(value: $p.checkpointLeadMinutes, steps: timingChoices([5, 10, 15, 20, 30, 45, 60], including: initialTimings.checkpointLeadMinutes),
                            label: { $0 == 0 ? "事前表示なし" : leadLabel($0) }, tint: .orange, symbol: "flag.checkered", title: "チェックポイント：")
                NavigationLink { EmployersView() } label: { Text("バイト：勤務先ごとに設定") }
            } footer: {
                Text("予定・授業・バイトは始まる前から出します。iOS 26 以降は、これからの予定を近い順に予約しておき、アプリを開いていなくても時刻になると出ます。")
            }
                } } label: { LayerRow(title: "出し始める時刻", symbol: "clock.fill", tint: .orange, value: "予定 \(leadLabel(p.eventLeadMinutes))") }
                NavigationLink { layer("授業中・勤務中") {
            Section {
                Toggle(isOn: $liveDuring) { Label("すべての授業・バイト", systemImage: "timer") }
                let cals = liveDuring ? [] : model.calendars.filter { $0.kind == .class || $0.kind == .job || $0.id == MTCalendar.selfId }
                ForEach(cals, id: \.id) { c in
                    Toggle(isOn: Binding(get: { p.keepDuring.contains(c.id) }, set: { on in if on { p.keepDuring.insert(c.id) } else { p.keepDuring.remove(c.id) } })) {
                        Label(c.name, systemImage: c.kind == .class ? "graduationcap.fill" : c.kind == .job ? "briefcase.fill" : "calendar")
                    }
                }
            } footer: {
                Text("授業中・勤務中も、終わるまで「あと何分」をダイナミックアイランドに小さく出します。オフにすると、選んだカレンダーだけ出します。")
            }
                } } label: { LayerRow(title: "授業中・勤務中も出す", symbol: "timer", tint: .green, value: liveDuring ? "すべて" : p.keepDuring.isEmpty ? "オフ" : "一部") }
            }
            Section {
                NavigationLink { LivePreviewView() } label: { LayerRow(title: "表示の見本", symbol: "eye.fill", tint: .indigo) }
                    .accessibilityIdentifier("live.preview")
                NavigationLink { layer("いまの表示") {
            Section {
                LabeledContent("この iPhone") {
                    HStack(spacing: 6) {
                        Circle().fill(canDisplay ? Color.green : Color.orange).frame(width: 8, height: 8).accessibilityHidden(true)
                        Text(canDisplay ? "使えます" : "オフ")
                    }
                }
                if !canDisplay {
                    Button("iPhoneの設定を開く", systemImage: "gear") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }
                }
                if !active.isEmpty {
                    ForEach(Array(active.enumerated()), id: \.offset) { row in
                        Text(row.element).font(.subheadline)
                    }
                } else {
                    Text("いま表示・予約しているものはありません").foregroundStyle(.secondary)
                }
                if let lastChecked {
                    LabeledContent("最後に確認した時刻", value: lastChecked.formatted(date: .omitted, time: .shortened))
                }
            } footer: {
                Text("ロック画面とダイナミックアイランドに出します。どれをダイナミックアイランドに出すかは iPhone（OS）が決めるため、ここで決めるのは「どれを先に始めるか」です。")
            }
            Section {
                Button(checking ? "表示を確認中" : "いま照合する", systemImage: "arrow.triangle.2.circlepath") {
                    checking = true
                    Task {
                        defer { checking = false }
                        let r = await LiveActivityCoordinator.shared.reconcile(model: model, forgetDismissed: true)
                        active = LiveActivityCoordinator.shared.activeSummaries
                        lastChecked = r.at
                        result = r.failed > 0 ? "表示 \(r.active)・予約 \(r.scheduled)・失敗 \(r.failed)（くわしくは診断）" : "表示 \(r.active)件・予約 \(r.scheduled)件・終了 \(r.ended)件"
                    }
                }
                .accessibilityIdentifier("live.reconcile")
                .disabled(checking || !canDisplay)
                if let result { Text(result).font(.footnote).foregroundStyle(.secondary).transition(.opacity) }
                NavigationLink { DiagnosticsView() } label: { Label("診断", systemImage: "stethoscope") }
                Button("いま出ているものをすべて終える", systemImage: "xmark.circle", role: .destructive) { confirmEnd = true }
                    .disabled(active.isEmpty || checking)
            }
            .animation(Motion.pop, value: result)
                } } label: { LayerRow(title: "いまの表示", symbol: "iphone", tint: .gray, value: canDisplay ? "\(active.count)件" : "オフ", valueTint: canDisplay ? nil : .orange) }
                    .accessibilityIdentifier("live.status")
            }
        }
        .navigationTitle("ロック画面の表示")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if !loaded {
                p = model.livePrefs
                initialTimings = p
                loaded = true
            }
            refreshStatus()
        }
        .onChange(of: scenePhase) { _, phase in if phase == .active { refreshStatus() } }
        .onChange(of: p) { _, value in
            guard value != model.livePrefs else { return }
            if !model.saveLivePrefs(value) { p = model.livePrefs }
        }
        .task(id: p.pausedUntil) {
            guard let until = p.pauseEnd(at: model.now) else { return }
            do { try await Task.sleep(for: .milliseconds(until - model.now)) }
            catch { return }
            if p.pausedUntil == until && until <= model.now { p.pausedUntil = nil }
        }
        .confirmationDialog("ロック画面の表示をすべて終えますか？", isPresented: $confirmEnd, titleVisibility: .visible) {
            Button("すべて終える", role: .destructive) { Task { await LiveActivityCoordinator.shared.endAll(); active = []; result = "すべて終えました" } }
            Button("キャンセル", role: .cancel) {}
        } message: { Text("予定はそのままです。必要な表示は設定と時刻に合わせて再開します。") }
    }

    /// 進んだ先の画面（変更は親の onChange がその場で保存する）
    private func layer<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        Form { content() }.navigationTitle(title).navigationBarTitleDisplayMode(.inline)
    }

    private func timingChoices(_ defaults: [Int], including current: Int) -> [Int] {
        Set(defaults + [current]).sorted()
    }

    private func leadLabel(_ minutes: Int) -> String {
        minutes == 0 ? "時刻になったら" : "\(minutes)分前"
    }

    private func refreshStatus() {
        canDisplay = LiveActivityCoordinator.shared.activitiesEnabled
        active = LiveActivityCoordinator.shared.activeSummaries
    }
}

private struct LivePriorityOrderView: View {
    @Binding var order: [LiveKind]
    var disabled: Set<LiveKind>

    var body: some View {
        List {
            Section {
                ForEach(LivePlanner.kindOrder(order), id: \.self) { kind in
                    LabeledContent(kind.label) {
                        if disabled.contains(kind) { Text("非表示").foregroundStyle(.secondary) }
                    }
                }
                .onMove { offsets, destination in
                    var kinds = LivePlanner.kindOrder(order)
                    kinds.move(fromOffsets: offsets, toOffset: destination)
                    order = kinds
                }
            } footer: {
                Text("同じ時間に候補があるとき、上の種類から表示を始めます。順番は編集から変更できます。")
            }
            Section("順番を選ぶ") {
                Button("作業を先に表示") { order = LivePlanner.kindOrder([.morning, .cleaning, .study, .task]) }
                Button("時刻のある予定を先に表示") { order = LivePlanner.kindOrder([.shift, .classNext, .transit, .checkpoint]) }
                Button("最初の順番に戻す") { order = [] }.disabled(order.isEmpty)
            }
        }
        .navigationTitle("表示の優先順位")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .primaryAction) { EditButton() } }
    }
}
