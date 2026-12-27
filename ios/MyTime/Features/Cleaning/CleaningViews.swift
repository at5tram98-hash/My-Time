import SwiftUI
import MyTimeCore

// MARK: - 清掃のホーム

struct CleaningHomeView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.myTimeBeta) private var beta
    /// 「長く清掃していない場所」だけを出す（清掃の画面の行から開く詳細）
    var neglectedOnly = false
    @State private var choosing = false
    @State private var running = false
    @State private var planning = false
    @State private var displayMapState = true
    /// マップ・リストのどちらを出すか（次に開いたときも同じ）
    @AppStorage("cleaning.displayMap") private var displayMapSaved = true
    @State private var selectedArea: CleaningArea?
    @State private var customizing = false
    @State private var cleanedFeedback = 0
    /// 達成の輪がはじめに0から描かれる
    @State private var ringDrawn = false
    /// 「長く清掃していない場所」に出す数・並び
    @AppStorage("cleaning.neglectedOrder") private var neglectedOrder = "overdue"
    @AppStorage("cleaning.showNeglected") private var showNeglected = true
    private var displayMap: Bool { beta ? displayMapState : displayMapSaved }
    private var displayBinding: Binding<Bool> {
        beta ? $displayMapState : Binding(get: { displayMapSaved }, set: { displayMapSaved = $0 })
    }

    var body: some View {
        let book = model.cleaning
        let now = model.now
        let neglectedAll = book.neglected(now: now, time: model.time)
        let dueCount = CleaningPlan.dueItems(in: book, at: now, time: model.time).count
        let positions = Dictionary(book.areas.enumerated().map { ($0.element.id, $0.offset) }, uniquingKeysWith: { first, _ in first })
        let neglected = neglectedOrder == "area" ? neglectedAll.sorted { a, b in
            (positions[a.area.id] ?? 0) < (positions[b.area.id] ?? 0)
        } : neglectedAll
        List {
            if !neglectedOnly {
            // 一番上に今のようす（達成率の輪・清掃の要る箇所・前回）と「清掃を始める」
            if !beta { hero(book, dueCount: dueCount) }
            if !beta && book.active == nil { nextUp(book) }
            if book.active == nil {
                Section {
                    Button("空き時間でできる清掃", systemImage: "timer") { planning = true }
                        .disabled(dueCount == 0)
                        .accessibilityIdentifier("cleaning.plan")
                }
                .listSectionSpacing(.compact)
            }
            Section {
                Picker("表示", selection: displayBinding.animation(.snappy)) { Text("マップ").tag(true); Text("リスト").tag(false) }.pickerStyle(.segmented)
                    .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
            }.listRowBackground(Color.clear).listSectionSpacing(.compact)
            if beta { primaryAction(book) }
            if displayMap && !dynamicTypeSize.isAccessibilitySize {
                if beta {
                    BetaCleaningMapSection { id in selectedArea = book.areas.first { $0.id == id } }
                } else {
                    CleaningMapSection { id in selectedArea = book.areas.first { $0.id == id } }
                }
            }
            if beta && dynamicTypeSize.isAccessibilitySize {
                NavigationLink { BetaCleaningLayoutEditor() } label: { Label("間取りを編集", systemImage: "square.and.pencil") }
            }

            }
            if !neglected.isEmpty && (neglectedOnly || (beta && (!displayMap || dynamicTypeSize.isAccessibilitySize))) {
                Section {
                    ForEach(Array(neglected.prefix(beta ? 5 : 60).enumerated()), id: \.element.item.id) { idx, x in
                        Button { selectedArea = x.area } label: {
                            HStack {
                                Image(systemName: x.area.symbol).foregroundStyle(.teal).frame(width: 24)
                                Text("\(x.area.name)・\(x.item.name)").foregroundStyle(.primary)
                                Spacer()
                                Text(x.overdue.map { "\($0)日過ぎ" } ?? "記録なし").font(.caption.weight(.semibold)).foregroundStyle(x.overdue == nil ? Color.secondary : Color.orange)
                                    .monospacedDigit()
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .appearIn(delay: 0.04 * Double(min(idx, 8)), rise: 4)
                        // 右へなぞって「いま清掃した」（前回の日を今日に）
                        .swipeActions(edge: .leading, allowsFullSwipe: true) {
                            Button("済み", systemImage: "checkmark") { markCleaned(areaId: x.area.id, itemId: x.item.id) }.tint(.teal)
                        }
                    }
                } header: {
                    HStack {
                        Text(neglectedOnly ? (neglectedOrder == "area" ? "場所の順" : "過ぎた日数の長い順") : "長く清掃していない場所")
                        Spacer()
                        if !beta { Text("\(neglectedAll.count)").monospacedDigit().contentTransition(.numericText()) }
                    }
                } footer: { if !beta { Text("右へなぞると、いま清掃したことにできます。") } }
            }

            if !neglectedOnly {
            if !displayMap || dynamicTypeSize.isAccessibilitySize {
            if book.areas.isEmpty {
                ContentUnavailableView("清掃する場所を追加してください", systemImage: "house")
            }
            ForEach(book.areas) { a in
                Section {
                    ForEach(a.items) { i in
                        Button { selectedArea = a } label: { itemRow(i).foregroundStyle(.primary) }.buttonStyle(.plain)
                            .swipeActions(edge: .leading, allowsFullSwipe: true) {
                                if !beta { Button("済み", systemImage: "checkmark") { markCleaned(areaId: a.id, itemId: i.id) }.tint(.teal) }
                            }
                    }
                } header: {
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Label(a.name, systemImage: a.symbol).foregroundStyle(.teal)
                            Spacer()
                            if let r = book.areaAchievement(a, now: now, time: model.time) {
                                Text("達成 \(Int((r * 100).rounded()))%").font(.caption.weight(.semibold)).monospacedDigit()
                            }
                        }
                        // 達成率の細い線（場所ごとの進み具合がひと目で分かる）
                        if !beta, let r = book.areaAchievement(a, now: now, time: model.time) {
                            Capsule().fill(Color.teal.opacity(0.15)).frame(height: 3)
                                .overlay(alignment: .leading) { GeometryReader { g in Capsule().fill(Color.teal.gradient).frame(width: g.size.width * r) } }
                        }
                    }
                    .textCase(nil)
                }
            }
            }

            Section {
                if !beta && showNeglected && !neglectedAll.isEmpty {
                    NavigationLink { CleaningHomeView(neglectedOnly: true) } label: {
                        LayerRow(title: "長く清掃していない場所", symbol: "exclamationmark", tint: .orange, value: "\(neglectedAll.count)")
                    }
                }
                NavigationLink { CleaningAgendaView() } label: { LayerRow(title: "清掃の目標日", symbol: "calendar", tint: .red) }
                NavigationLink { CleaningHistoryView() } label: { LayerRow(title: "清掃の履歴", symbol: "clock.arrow.circlepath", tint: .gray) }
                NavigationLink { CleaningAreasEditor() } label: { LayerRow(title: "場所と箇所を編集", symbol: "square.and.pencil", tint: .teal) }
            }
            }
        }
        .listSectionSpacing(beta ? .compact : .default)
        .contentMargins(.bottom, beta ? 16 : 0, for: .scrollContent)
        .navigationBarTitleDisplayMode(neglectedOnly ? .inline : .automatic)
        .navigationTitle(neglectedOnly ? "長く清掃していない場所" : beta && displayMap && !dynamicTypeSize.isAccessibilitySize ? "清掃マップ" : "清掃")
        .toolbar {
            if !beta && !neglectedOnly {
                ToolbarItem(placement: .primaryAction) {
                    Button { customizing = true } label: { Image(systemName: "slider.horizontal.3") }
                        .accessibilityLabel("清掃をカスタマイズ")
                }
            }
        }
        .sheet(isPresented: $customizing) {
            NavigationStack {
                Form {
                    Picker("はじめの表示", selection: $displayMapSaved) { Text("マップ").tag(true); Text("リスト").tag(false) }
                    Section("長く清掃していない場所") {
                        Toggle("出す", isOn: $showNeglected)
                        Picker("並び", selection: $neglectedOrder) { Text("過ぎた日数の順").tag("overdue"); Text("場所の順").tag("area") }
                    }
                }
                .navigationTitle("清掃をカスタマイズ")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完了") { customizing = false } } }
            }
            .presentationDetents([.medium])
        }
        .sensoryFeedback(.success, trigger: cleanedFeedback)
        .animation(.snappy, value: showNeglected)
        .betaAnimation(value: displayMap)
        .betaAnimation(value: book.active?.id)
        .sheet(isPresented: $choosing) { CleaningStartSheet { running = true }.environment(model) }
        .sheet(isPresented: $planning) { CleaningQuickPlanSheet { running = true }.environment(model) }
        .sheet(item: $selectedArea) { CleaningAreaSheet(areaID: $0.id).environment(model) }
        .navigationDestination(isPresented: $running) { CleaningSessionView() }
    }

    /// いま清掃した（前回の日を今日にする）。取り消せる
    private func markCleaned(areaId: String, itemId: String) {
        withAnimation(Motion.pop) {
            if model.markCleaned(areaID: areaId, itemID: itemId) { cleanedFeedback += 1 }
        }
    }

    /// 一番上：全体の達成率の輪・清掃の要る箇所・前回の清掃・「清掃を始める／続ける」
    private func hero(_ book: CleaningBook, dueCount: Int) -> some View {
        let progress = book.overallAchievement(now: model.now, time: model.time)
        let overall = progress ?? 0
        let hasItems = book.areas.contains { !$0.items.isEmpty }
        let last = book.history.first?.endedAt
        return Section {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 14) {
                    ZStack {
                        Circle().stroke(Color.teal.opacity(0.16), lineWidth: 7)
                        Circle().trim(from: 0, to: ringDrawn ? (book.active.map { CleaningSession.completion($0.statuses(in: book.areas).map(\.status)).ratio ?? 0 } ?? overall) : 0)
                            .stroke(Color.teal.gradient, style: StrokeStyle(lineWidth: 7, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                        Image(systemName: dueCount == 0 && progress != nil && book.active == nil ? "checkmark" : "bubbles.and.sparkles.fill")
                            .font(.title3.weight(.bold)).foregroundStyle(.teal)
                            .contentTransition(.symbolEffect(.replace))
                            .symbolEffect(.bounce, value: cleanedFeedback)
                    }
                    .frame(width: 62, height: 62)
                    .animation(.spring(response: 0.5, dampingFraction: 0.75), value: overall)
                    VStack(alignment: .leading, spacing: 2) {
                        if let s = book.active {
                            let c = CleaningSession.completion(s.statuses(in: book.areas).map(\.status))
                            Text("清掃中").font(.caption.weight(.bold)).foregroundStyle(.teal)
                            Text("\(c.done)/\(c.total)箇所").font(.title3.weight(.bold)).monospacedDigit().contentTransition(.numericText())
                            Text("\(model.hm(s.startedAt))から").font(.subheadline).foregroundStyle(.secondary)
                        } else {
                            if progress != nil {
                                Text("達成 \(Int((overall * 100).rounded()))%").font(.caption.weight(.bold)).foregroundStyle(.teal).monospacedDigit()
                                    .contentTransition(.numericText())
                                Text(dueCount == 0 ? "すべて目標どおり" : "今日までの清掃 \(dueCount)箇所").font(.title3.weight(.bold))
                                    .contentTransition(.numericText())
                            } else {
                                Text(hasItems ? "清掃の頻度は設定されていません" : "清掃する場所と箇所を追加").font(.title3.weight(.bold))
                            }
                            Text(last.map { "前回の清掃 \(model.time.dayLabel($0))" } ?? "まだ清掃の記録はありません").font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 0)
                }
                Button { if book.active != nil { running = true } else { choosing = true } } label: {
                    Label(book.active != nil ? "清掃を続ける" : "清掃を始める", systemImage: book.active != nil ? "arrow.forward.circle.fill" : "play.fill")
                        .font(.headline)
                        .contentTransition(.symbolEffect(.replace))
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .foregroundStyle(.white)
                        .background(Color.tealFill.gradient, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(PressableStyle())
                .disabled(!hasItems && book.active == nil)
                .accessibilityIdentifier("cleaning.start")
            }
            .padding(16)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
            .onAppear { withAnimation(.spring(response: 0.9, dampingFraction: 0.85).delay(0.1)) { ringDrawn = true } }
        }
    }

    /// 次にやる場所：いちばん長く空いている1か所を、やり方とすぐ始めるボタンつきで
    @ViewBuilder
    private func nextUp(_ book: CleaningBook) -> some View {
        let due = CleaningPlan.dueItems(in: book, at: model.now, time: model.time)
        if let first = due.first {
            let guide = CleaningGuide.of(first.item, areaName: first.areaName)
            let area = book.areas.first { $0.id == first.areaID }
            Section("次にやる場所") {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 12) {
                        RowIcon(symbol: area?.symbol ?? "sparkles", tint: .teal)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(first.areaName)・\(first.item.name)").font(.headline)
                            Text("\(first.timing.label)・約\(first.item.planningMinutes)分").font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                        }
                        Spacer(minLength: 8)
                        Button("始める") {
                            if model.startCleaning(areaIDs: [first.areaID], itemIDs: [first.item.id], linkedTaskID: nil) { running = true }
                        }
                        .font(.subheadline.weight(.semibold)).buttonStyle(.borderedProminent).buttonBorderShape(.capsule).tint(.tealFill)
                        .accessibilityIdentifier("cleaning.next.start")
                    }
                    if let guide { CleaningGuideLines(guide: guide) }
                }
                .padding(.vertical, 4)
            }
        }
    }

    private func primaryAction(_ book: CleaningBook) -> some View {
        Section {
            if let s = book.active {
                let c = CleaningSession.completion(s.statuses(in: book.areas).map(\.status))
                Button { running = true } label: {
                    HStack(spacing: 12) {
                        ProgressRing(value: c.ratio ?? 0, ideal: nil, symbol: "bubbles.and.sparkles.fill", tint: .teal, size: 44, done: c.ratio == 1)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("清掃の途中です").font(.headline).foregroundStyle(.primary)
                            Text("\(c.done)/\(c.total)箇所・\(model.hm(s.startedAt))から").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: beta ? 4 : nil)
                        if beta {
                            Image(systemName: "chevron.right").accessibilityHidden(true)
                        } else {
                            Text("続ける").font(.subheadline.weight(.semibold))
                        }
                    }
                }
            } else {
                Button { choosing = true } label: {
                    Label("清掃を始める", systemImage: "play.fill").font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .foregroundStyle(.white)
                        .background((beta ? Color(hex: "#08786E") : .tealFill).gradient, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .accessibilityIdentifier(beta ? "beta.cleaning.start" : "cleaning.start")
                .buttonStyle(PressableStyle())
                .listRowInsets(beta ? EdgeInsets(top: 5, leading: 0, bottom: 5, trailing: 0) : EdgeInsets())
                .listRowBackground(Color.clear)
            }
        }
    }

    private func itemRow(_ i: CleaningItem) -> some View {
        let due = i.nextDue(time: model.time)
        let overdue = i.overdueDays(now: model.now, time: model.time) ?? 0
        return HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(i.name)
                Text(i.frequency?.label ?? "頻度なし").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(i.lastDone.map { "前回 \(model.time.dayLabel($0))" } ?? "未記録").font(.caption).foregroundStyle(.secondary)
                if let due {
                    Text(overdue > 0 ? "\(overdue)日過ぎ" : "次 \(model.time.dayLabel(due))").font(.caption.weight(.semibold))
                        .foregroundStyle(overdue > 0 ? Color.white : Color.teal)
                        .padding(.horizontal, 7).padding(.vertical, 2)
                        .background(Capsule().fill(overdue > 0 ? AnyShapeStyle(Color.orangeFill.gradient) : AnyShapeStyle(Color.teal.opacity(0.12))))
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - 始める前：場所を選ぶ

struct CleaningStartSheet: View {
    var onStart: () -> Void
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(\.dismiss) private var dismiss
    @State private var selected: Set<String> = []
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        NavigationStack {
            ScrollView {
                HStack {
                    Text("今回清掃する場所を選んでください").font(.subheadline).foregroundStyle(.secondary)
                    Spacer()
                    Button(selected == available ? "すべて外す" : "すべて選ぶ") {
                        selected = selected == available ? [] : available
                    }
                    .font(.subheadline.weight(.semibold))
                    .disabled(available.isEmpty)
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: typeSize.isAccessibilitySize ? 1 : 2), spacing: 12) {
                    ForEach(book.areas) { a in
                        let on = selected.contains(a.id)
                        let due = dueItems.filter { $0.areaID == a.id }.count
                        Button {
                            if on { selected.remove(a.id) } else { selected.insert(a.id) }
                        } label: {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Image(systemName: a.symbol).font(.title2).foregroundStyle(on ? .white : .teal)
                                    Spacer()
                                    Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.title3).foregroundStyle(on ? .white : .secondary)
                                        .contentTransition(.symbolEffect(.replace))
                                }
                                Text(a.name).font(.headline).foregroundStyle(on ? .white : .primary)
                                Text("\(a.items.count)箇所" + (due > 0 ? "・今日までに\(due)箇所" : ""))
                                    .font(.caption).foregroundStyle(on ? .white.opacity(0.85) : .secondary).lineLimit(2).multilineTextAlignment(.leading)
                            }
                            .padding(14)
                            .frame(maxWidth: .infinity, minHeight: 120, alignment: .topLeading)
                            .background(on ? AnyShapeStyle(Color.tealFill.gradient) : AnyShapeStyle(Color(.secondarySystemGroupedBackground)), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        }
                        .buttonStyle(PressableStyle())
                        .accessibilityAddTraits(on ? .isSelected : [])
                        .disabled(a.items.isEmpty)
                        .accessibilityIdentifier("cleaning.pick.\(a.id)")
                    }
                }
                if !selected.isEmpty {
                    let items = book.areas.filter { selected.contains($0.id) }.flatMap(\.items)
                    Text("\(items.count)箇所・約\(items.reduce(0) { $0 + $1.planningMinutes })分")
                        .font(.subheadline.weight(.medium)).monospacedDigit()
                }
            }
            .padding()
            .background(Color(.systemGroupedBackground))
            .navigationTitle("清掃する場所")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("キャンセル") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("開始") {
                        start()
                    }
                    .fontWeight(.semibold)
                    .disabled(available.isDisjoint(with: selected) || book.active != nil)
                }
            }
        }
        .presentationDetents([.large])
    }

    /// 清掃の回とタスクの開始を1回の保存で（どちらかだけが始まった状態を作らない。失敗したらこの画面のまま）
    private func start() {
        guard model.startCleaning(areaIDs: selected.intersection(available), itemIDs: nil, linkedTaskID: router.cleaningTaskID) else { return }
        router.cleaningTaskID = nil
        dismiss(); onStart()
    }

    private var book: CleaningBook { model.cleaning }
    private var available: Set<String> { Set(book.areas.filter { !$0.items.isEmpty }.map(\.id)) }
    private var dueItems: [CleaningPlan.Entry] { CleaningPlan.dueItems(in: book, at: model.now, time: model.time) }
}

private struct CleaningQuickPlanSheet: View {
    var onStart: () -> Void
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(\.dismiss) private var dismiss
    @State private var budget = 15

    var body: some View {
        let due = CleaningPlan.dueItems(in: model.cleaning, at: model.now, time: model.time)
        let plan = CleaningPlan.fitting(due, minutes: budget)
        NavigationStack {
            List {
                Section {
                    Picker("使える時間", selection: $budget) {
                        ForEach([5, 10, 15, 30, 60], id: \.self) { Text("\($0)分").tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("cleaning.minutes")
                } header: { Text("使える時間") }

                if plan.entries.isEmpty {
                    ContentUnavailableView("この時間に入る清掃はありません", systemImage: "timer",
                                           description: Text("使える時間を長くすると候補が出ます。"))
                } else {
                    Section {
                        ForEach(plan.entries) { entry in
                            LabeledContent {
                                Text("約\(entry.item.planningMinutes)分")
                            } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(entry.item.name)
                                    Text("\(entry.areaName)・\(entry.timing.label)")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    } header: {
                        Text("\(plan.entries.count)箇所・約\(plan.totalMinutes)分")
                    } footer: {
                        Text("目標日を過ぎた箇所や、まだ記録がない箇所から選びます。時間の設定がない箇所は5分を目安にします。")
                    }
                }
            }
            .navigationTitle("空き時間で清掃")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("キャンセル") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("開始") {
                        if model.startCleaning(areaIDs: Set(plan.entries.map(\.areaID)), itemIDs: Set(plan.entries.map(\.item.id)),
                                               linkedTaskID: router.cleaningTaskID) {
                            router.cleaningTaskID = nil
                            dismiss()
                            onStart()
                        }
                    }
                    .disabled(plan.entries.isEmpty || model.cleaning.active != nil)
                }
            }
        }
    }

}

// MARK: - 清掃中：箇所ごとのカード（Yes／No／対象外）

struct CleaningSessionView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var summary: CleaningSession?
    @State private var tap = 0
    @State private var confirmCancel = false
    @State private var confirmFinish = false
    @State private var onlyRemaining = false
    @State private var lastChange: Change?

    private struct Change {
        let sessionID: String
        let itemID: String
        let name: String
        let before: CleaningStatus
        let after: CleaningStatus
    }

    var body: some View {
        let book = model.cleaning
        Group {
            if let s = book.active {
                let st = s.statuses(in: book.areas)
                let c = CleaningSession.completion(st.map(\.status))
                ScrollView {
                    VStack(spacing: 16) {
                        HStack(spacing: 14) {
                            ProgressRing(value: c.ratio ?? 0, ideal: nil, symbol: "bubbles.and.sparkles.fill", tint: .teal, size: 60, done: c.ratio == 1)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(c.done) / \(c.total) 箇所").font(.title2.weight(.bold)).monospacedDigit()
                                    .contentTransition(.numericText())
                                    .animation(Motion.value, value: c.done)
                                Text("名前を押すと Yes。Yes＝清掃した・No＝まだ・対象外＝今回はしない（数えない）").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                                Text(Date(timeIntervalSince1970: Double(s.startedAt) / 1000), style: .timer).font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(.teal)
                            }
                            Spacer()
                        }
                        .padding(16)
                        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        Toggle("まだの箇所だけ表示", isOn: $onlyRemaining)
                            .tint(.teal)
                        if onlyRemaining && c.done == c.total {
                            ContentUnavailableView("未完了の箇所はありません", systemImage: "checkmark.circle")
                        }
                        ForEach(book.areas.filter { a in
                            s.items(in: a).contains { !onlyRemaining || (s.results[$0.id] ?? .no) == .no }
                        }) { a in
                            VStack(alignment: .leading, spacing: 10) {
                                let selected = s.items(in: a)
                                let ac = CleaningSession.completion(selected.map { s.results[$0.id] ?? .no })
                                HStack {
                                    Label(a.name, systemImage: a.symbol).font(.headline).foregroundStyle(.teal)
                                    Spacer()
                                    Text("\(ac.done)/\(ac.total)").font(.caption.weight(.semibold)).monospacedDigit().foregroundStyle(.secondary)
                                        .contentTransition(.numericText())
                                }
                                ProgressView(value: ac.ratio ?? 0).tint(.teal).animation(Motion.value, value: ac.done)
                                ForEach(selected.filter { !onlyRemaining || (s.results[$0.id] ?? .no) == .no }) { item in
                                    card(item, status: s.results[item.id] ?? .no, sessionID: s.id, area: a.name)
                                }
                            }
                        }
                    }
                    .padding()
                    // 「まだの箇所だけ」で済んだ行が消えるとき、下の行が飛ばずに詰まる
                    .animation(Motion.pop, value: s.results)
                    .animation(Motion.pop, value: onlyRemaining)
                }
                .background(Color(.systemGroupedBackground))
                .safeAreaInset(edge: .bottom) {
                    VStack(spacing: 8) {
                    // 押すたびに一覧がずれないよう、取り消しは下の操作のすぐ上に出す
                    if let lastChange, lastChange.sessionID == s.id, s.results[lastChange.itemID] == lastChange.after {
                        Button {
                            if model.setCleaningStatus(lastChange.before, itemID: lastChange.itemID, sessionID: s.id,
                                                       expected: lastChange.after) {
                                self.lastChange = nil
                                tap += 1
                            }
                        } label: {
                            Label("「\(lastChange.name)」を元に戻す", systemImage: "arrow.uturn.backward")
                                .font(.subheadline.weight(.semibold)).lineLimit(1)
                                .frame(maxWidth: .infinity, minHeight: 36)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).foregroundStyle(.teal)
                        .transition(.opacity)
                    }
                    HStack(spacing: 10) {
                        Button { dismiss() } label: {
                            Text("途中で保存").frame(maxWidth: .infinity, minHeight: 50)
                        }
                        .buttonStyle(.bordered)
                        Button {
                            // まだの箇所（No）が残っていれば、終えてよいか確かめる
                            if c.done < c.total { confirmFinish = true } else { finish() }
                        } label: {
                            Text("清掃を完了").fontWeight(.semibold).frame(maxWidth: .infinity, minHeight: 50)
                        }
                        .buttonStyle(.borderedProminent).tint(.tealFill)
                    }
                    }
                    .padding(.horizontal).padding(.vertical, 8)
                    .background(.bar)
                    .animation(Motion.pop, value: lastChange?.itemID)
                }
            } else if let summary {
                summaryView(summary)
            } else {
                ContentUnavailableView("清掃は終わりました", systemImage: "checkmark.circle", description: Text("「清掃を始める」から新しく始められます。"))
            }
        }
        .navigationTitle(model.cleaning.active != nil ? "清掃中" : "清掃の記録")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let s = model.cleaning.active {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("この清掃をやめる", systemImage: "xmark.circle", role: .destructive) { confirmCancel = true }
                    } label: { Image(systemName: "ellipsis.circle") }
                        .accessibilityLabel("清掃のメニュー")
                        .confirmationDialog("この清掃をやめますか？", isPresented: $confirmCancel, titleVisibility: .visible) {
                            if s.results.values.contains(.yes) { Button("済んだ分だけ記録する") { finish() } }
                            Button("記録せずにやめる", role: .destructive) { if model.cancelCleaning(sessionID: s.id) { dismiss() } }
                            Button("続ける", role: .cancel) {}
                        }
                }
            }
        }
        .sensoryFeedback(.selection, trigger: tap)
        .sensoryFeedback(.success, trigger: summary?.id)
        .confirmationDialog("まだの箇所があります", isPresented: $confirmFinish, titleVisibility: .visible) {
            Button("このまま終える") { finish() }
            Button("清掃を続ける", role: .cancel) {}
        } message: { Text("「No」の箇所は清掃していないものとして記録します。") }
    }

    private func card(_ i: CleaningItem, status: CleaningStatus, sessionID: String, area: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
        HStack(spacing: 10) {
            // 名前を押すだけで「Yes」（もう一度押すと「No」に戻す）
            Button { set(i, to: status == .yes ? .no : .yes, from: status, sessionID: sessionID) } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(i.name).font(.body.weight(.semibold)).strikethrough(status == .skip).foregroundStyle(status == .skip ? .secondary : .primary)
                    Text(i.lastDone.map { "前回 \(model.time.dayLabel($0))" } ?? "未記録").font(.caption).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("押すと清掃した（Yes）にします")
            Spacer(minLength: 4)
            HStack(spacing: 4) {
                ForEach(CleaningStatus.allCases, id: \.self) { x in
                    let on = x == status
                    Button { set(i, to: x, from: status, sessionID: sessionID) } label: {
                        Text(x.label).font(.caption.weight(.bold))
                            .frame(minWidth: x == .skip ? 50 : 44, minHeight: 44)
                            .scaleEffect(on ? 1.06 : 1)
                            .foregroundStyle(on ? .white : color(x))
                            .background(Capsule().fill(on ? AnyShapeStyle((x == .no ? Color.orangeFill : color(x)).gradient) : AnyShapeStyle(color(x).opacity(0.12))))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(i.name)を\(x.label)にする")
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
        }
        // やり方：まだの箇所だけ、押すと開く
        if status == .no, let guide = CleaningGuide.of(i, areaName: area) {
            DisclosureGroup {
                CleaningGuideLines(guide: guide).padding(.top, 6)
            } label: { Text("やり方").font(.subheadline.weight(.medium)) }
            .tint(.teal)
        }
        if let note = i.note, !note.isEmpty { Text(note).font(.caption).foregroundStyle(.secondary) }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(.secondarySystemGroupedBackground)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(status == .yes ? Color.green.opacity(0.6) : .clear, lineWidth: 1.5))
        .animation(.snappy, value: status)
    }

    private func color(_ x: CleaningStatus) -> Color { x == .yes ? .green : x == .no ? .orange : .gray }

    private func set(_ item: CleaningItem, to status: CleaningStatus, from previous: CleaningStatus, sessionID: String) {
        guard status != previous else { return }
        if model.setCleaningStatus(status, itemID: item.id, sessionID: sessionID, expected: previous) {
            lastChange = Change(sessionID: sessionID, itemID: item.id, name: item.name, before: previous, after: status)
            tap += 1
        }
    }

    /// 清掃の記録と、清掃のタスクの完了を1回の保存で（タスクから始めた回だけ。ほかのタスクは変えない）
    private func finish() {
        guard let active = model.cleaning.active, let result = model.finishCleaning(sessionID: active.id) else { return }
        withAnimation(.snappy) { summary = result }
    }

    private func summaryView(_ s: CleaningSession) -> some View {
        let mins = Int(((s.endedAt ?? s.startedAt) - s.startedAt) / MINUTE)
        return List {
            Section {
                VStack(spacing: 6) {
                    Image(systemName: "checkmark.seal.fill").font(.system(size: 48)).foregroundStyle(.teal)
                        .symbolEffect(.bounce, options: .nonRepeating, value: s.id)
                    Text("清掃を記録しました").font(.title3.weight(.bold))
                    Text(mins < 1 ? "開始からの経過 1分未満" : "開始からの経過 \(mins)分").foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity).padding(.vertical, 8)
            }
            CleaningResultSections(session: s)
            Section { Button("閉じる") { dismiss() } }
        }
    }
}

// MARK: - 履歴

struct CleaningHistoryView: View {
    @Environment(AppModel.self) private var model
    @State private var query = ""
    @State private var recentOnly = true

    var body: some View {
        let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let from = model.time.startOfDay(model.time.addDays(model.now, -29))
        let h = model.cleaning.history
            .filter { !recentOnly || ($0.endedAt ?? $0.startedAt) >= from }
            .filter { search.isEmpty || $0.names.values.contains { $0.localizedStandardContains(search) } }
            .sorted { (($0.endedAt ?? $0.startedAt), $0.id) > (($1.endedAt ?? $1.startedAt), $1.id) }
        List {
            Toggle("過去30日だけ", isOn: $recentOnly)
            if h.isEmpty {
                ContentUnavailableView(search.isEmpty ? "この期間に記録がありません" : "一致する清掃がありません",
                                       systemImage: search.isEmpty ? "clock" : "magnifyingglass")
            }
            ForEach(h) { s in
                let c = CleaningSession.completion(Array(s.results.values))
                NavigationLink {
                    List { CleaningResultSections(session: s) }
                        .navigationTitle("清掃の記録")
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text("\(model.time.dayLabel(s.startedAt)) \(model.hm(s.startedAt))").font(.subheadline.weight(.semibold))
                        Spacer()
                        Text(c.ratio.map { "\(Int(($0 * 100).rounded()))%" } ?? "-").font(.subheadline.weight(.bold)).monospacedDigit().foregroundStyle(.teal)
                    }
                    Text("清掃 \(c.done)・まだ \(c.total - c.done)・対象外 \(s.results.values.filter { $0 == .skip }.count)・\(Int(((s.endedAt ?? s.startedAt) - s.startedAt) / MINUTE))分")
                        .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .navigationTitle("清掃の履歴")
        .searchable(text: $query, prompt: "場所・箇所で検索")
    }
}

private struct CleaningResultSections: View {
    let session: CleaningSession

    var body: some View {
        resultSection("清掃した", status: .yes, symbol: "checkmark.circle.fill", tint: .green)
        resultSection("まだの箇所", status: .no, symbol: "circle", tint: .orange)
        resultSection("今回は対象外", status: .skip, symbol: "minus.circle", tint: .secondary)
    }

    @ViewBuilder private func resultSection(_ title: String, status: CleaningStatus, symbol: String, tint: Color) -> some View {
        let ids = session.results.keys.filter { session.results[$0] == status }
            .sorted { (session.names[$0] ?? "", $0) < (session.names[$1] ?? "", $1) }
        if !ids.isEmpty {
            Section("\(title)（\(ids.count)）") {
                ForEach(ids, id: \.self) { id in
                    Label(session.names[id] ?? "名前の記録なし", systemImage: symbol).foregroundStyle(tint)
                }
            }
        }
    }
}

// MARK: - 場所と箇所の編集（追加・削除・並べ替え・改名・頻度）

struct CleaningAreasEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var book = CleaningBook(areas: [])
    @State private var originalAreas: [CleaningArea] = []
    @State private var loaded = false
    @State private var addingArea = false
    @State private var newName = ""

    var body: some View {
        List {
            ForEach($book.areas) { $a in
                Section {
                    TextField("場所の名前", text: $a.name).font(.headline)
                    ForEach($a.items) { $i in
                        NavigationLink {
                            CleaningItemEditor(item: $i)
                        } label: {
                            HStack {
                                Text(i.name.isEmpty ? "（名前なし）" : i.name)
                                Spacer()
                                Text(i.frequency?.label ?? "頻度なし").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .onDelete { a.items.remove(atOffsets: $0) }
                    .onMove { a.items.move(fromOffsets: $0, toOffset: $1) }
                    Button("箇所を追加", systemImage: "plus") { a.items.append(CleaningItem(name: "新しい箇所", frequency: .weekly)) }
                } header: {
                    HStack {
                        Label(a.name, systemImage: a.symbol)
                        Spacer()
                        Button(role: .destructive) { book.areas.removeAll { $0.id == a.id } } label: { Image(systemName: "trash") }
                            .accessibilityLabel("\(a.name)を削除")
                    }
                }
            }
            .onMove { book.areas.move(fromOffsets: $0, toOffset: $1) }
            Section {
                Button("場所を追加", systemImage: "plus.circle.fill") { newName = ""; addingArea = true }
            } footer: { Text("「編集」で並べ替え、左へなぞって削除できます。変更は保存すると反映され、過去の清掃履歴は残ります。") }
        }
        .navigationTitle("場所と箇所")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { EditButton() }
            ToolbarItem(placement: .confirmationAction) {
                Button("保存") {
                    do {
                        var current = model.cleaning
                        try current.updateAreas(book.areas, basedOn: originalAreas)
                        if model.saveCleaning(current, message: "清掃の場所を変更しました") { dismiss() }
                    } catch { model.errorMessage = String(describing: error) }
                }
            }
        }
        .alert("場所を追加", isPresented: $addingArea) {
            TextField("例：洗面所", text: $newName)
            Button("追加") { book.areas.append(CleaningArea(name: newName.isEmpty ? "新しい場所" : newName, symbol: "house.fill", items: [])) }
            Button("キャンセル", role: .cancel) {}
        }
        .onAppear { if !loaded { book = model.cleaning; originalAreas = book.areas; loaded = true } }
    }
}

/// やり方と使う物（番号つきの短い行）
struct CleaningGuideLines: View {
    var guide: CleaningGuide
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !guide.tools.isEmpty {
                Label(guide.tools.joined(separator: "・"), systemImage: "basket").font(.caption.weight(.medium)).foregroundStyle(.teal)
            }
            ForEach(Array(guide.steps.enumerated()), id: \.offset) { i, text in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("\(i + 1)").font(.caption.weight(.bold)).monospacedDigit().foregroundStyle(.teal).frame(width: 14, alignment: .trailing)
                    Text(text).font(.subheadline).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct CleaningItemEditor: View {
    @Binding var item: CleaningItem

    /// 1行に1つずつ書く欄
    private func lines(_ path: WritableKeyPath<CleaningItem, [String]?>) -> Binding<String> {
        Binding(get: { (item[keyPath: path] ?? []).joined(separator: "\n") },
                set: { v in item[keyPath: path] = v.isEmpty ? nil : v.components(separatedBy: "\n") })
    }

    var body: some View {
        Form {
            Section { TextField("箇所の名前", text: $item.name) }
            Section {
                TextField("1行に1つずつ", text: lines(\.steps), axis: .vertical).lineLimit(3...10)
            } header: { Text("やり方") } footer: { Text("空のときは、よくある箇所の見本を出します。") }
            Section("使う物・メモ") {
                TextField("使う物（1行に1つずつ）", text: lines(\.tools), axis: .vertical).lineLimit(1...6)
                TextField("メモ", text: Binding(get: { item.note ?? "" }, set: { item.note = $0.isEmpty ? nil : $0 }), axis: .vertical).lineLimit(1...5)
            }
            Section("かかる時間") {
                Toggle("目安を設定", isOn: Binding(get: { item.estimatedMinutes != nil }, set: { item.estimatedMinutes = $0 ? 5 : nil }))
                if item.estimatedMinutes != nil {
                    Stepper("約\(item.planningMinutes)分", value: Binding(get: { item.planningMinutes }, set: { item.estimatedMinutes = $0 }), in: 1...180)
                } else {
                    Text("空き時間の提案では5分として計算します。").foregroundStyle(.secondary)
                }
            }
            Section {
                Toggle("頻度の目標", isOn: Binding(get: { item.frequency != nil }, set: { item.frequency = $0 ? .weekly : nil }))
                if let f = item.frequency {
                    Picker("単位", selection: Binding(get: { f.unit }, set: { item.frequency?.unit = $0 })) {
                        ForEach(CleanFrequency.Unit.allCases, id: \.self) { Text($0 == .day ? "日" : $0 == .week ? "週" : "月").tag($0) }
                    }
                    .pickerStyle(.segmented)
                    GlassSlider(value: Binding(get: { f.every }, set: { item.frequency?.every = max(1, $0) }), steps: Array(1...12), label: { "\($0)\(f.unit.label)ごと" }, tint: .teal, symbol: "repeat", title: "間隔")
                    Stepper("\(f.times)回", value: Binding(get: { f.times }, set: { item.frequency?.times = max(1, $0) }), in: 1...14)
                    LabeledContent("目標", value: item.frequency?.label ?? "")
                }
            } footer: { Text("例：浴槽は毎日、排水口は週2回、窓は月1回。清掃を記録すると次の目標日を計算し直します。") }
            Section {
                if let l = item.lastDone {
                    LabeledContent("前回", value: DomainTime.current.dayLabel(l))
                    if let d = item.nextDue() { LabeledContent("次の目標日", value: DomainTime.current.dayLabel(d)) }
                    Button("前回の記録を消す", role: .destructive) { item.lastDone = nil }
                } else {
                    Text("まだ記録がありません").foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle(item.name)
        .navigationBarTitleDisplayMode(.inline)
    }
}
