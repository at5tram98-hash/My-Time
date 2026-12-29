import SwiftUI
import MyTimeCore

struct BetaBelongingsCenter: View {
    let checkContext: BelongingsCheckContext?
    @Environment(AppModel.self) private var model
    @State private var tomorrow = false
    @State private var custom: BelongingsCheckContext?
    @State private var filter = Filter.all
    @State private var query = ""
    @State private var searchVisible = false
    @State private var showRestart = false
    @State private var feedback = 0
    @State private var lastChange: Change?

    private enum Filter: String, CaseIterable, Identifiable {
        case all = "すべて", left = "未確認", done = "確認済み"
        var id: String { rawValue }
        func includes(_ item: BelongingDisplayItem) -> Bool {
            switch self {
            case .all: true
            case .left: !item.done
            case .done: item.done
            }
        }
    }

    private struct Change: Equatable {
        let id: String
        let name: String
        let checked: Bool
        let context: BelongingsCheckContext
    }

    private var context: BelongingsCheckContext {
        if let checkContext { return checkContext }
        if let custom { return custom }
        return model.belongingsContext(for: model.time.addDays(model.now, tomorrow ? 1 : 0))
    }

    var body: some View {
        let context = context
        let items = model.belongingsItems(for: context)
        let done = items.filter(\.done).count
        let completed = model.belongingsBook.checks[context.id]?.completedAt != nil && done == items.count
        let visible = items.filter { item in
            filter.includes(item) && (query.isEmpty || item.name.localizedStandardContains(query) ||
                                      item.sources.contains { $0.localizedStandardContains(query) })
        }
        List {
            Section {
                VStack(alignment: .leading, spacing: 12) {
                    Label(completed ? "出発の準備ができました" : "忘れ物なく、出発。", systemImage: completed ? "checkmark.circle.fill" : "bag")
                        .font(.title2.weight(.bold)).foregroundStyle(completed ? Color.green : Color.primary)
                    Text(tomorrow && custom == nil && checkContext == nil ? "明日の持ち物" : context.title).font(.subheadline).foregroundStyle(.secondary)
                    ProgressView(value: Double(done), total: Double(max(1, items.count))).tint(completed ? .green : .blue)
                    HStack {
                        Text(done == items.count ? "持ち物を確認" : "残り\(items.count - done)点")
                        Spacer()
                        Text("\(done) / \(items.count)").monospacedDigit()
                    }.font(.caption).foregroundStyle(.secondary)
                }
                .padding(.vertical, 8)
            }
            .listRowBackground(Color.clear)
            .betaAnimation(value: context.id)
            .betaAnimation(value: completed)
            .betaAnimation(value: items.isEmpty)
            CashToBring(day: context.at)
            if !items.isEmpty {
                Section {
                    if searchVisible {
                        TextField("持ち物を絞り込む", text: $query)
                            .clearSearch(query: $query)
                            .transition(.betaReveal)
                    }
                    ForEach(visible) { item in
                        checkRow(item, context: context)
                            .transition(.asymmetric(insertion: .betaReveal, removal: .opacity))
                    }
                    if visible.isEmpty {
                        Label(query.isEmpty ? filter == .left ? "未確認の持ち物はありません" : "確認済みの持ち物はありません" : "一致する持ち物がありません",
                              systemImage: query.isEmpty ? "checkmark.circle" : "magnifyingglass")
                            .foregroundStyle(.secondary)
                            .transition(.betaReveal)
                    }
                }
                .betaAnimation(value: filter)
                .betaAnimation(value: searchVisible)
                .betaAnimation(value: visible.map(\.id))
            } else {
                Section {
                    DailyRow(title: "この出発の持ち物はありません", icon: "bag", detail: "いつもの持ち物や予定で追加できます", tint: .secondary)
                }
                .transition(.betaReveal)
            }
            if !items.isEmpty {
                Section {
                    Button(completed ? "確認済み" : "確認を完了", systemImage: "checkmark") {
                        if model.completeBelongings(context) { feedback += 1 }
                    }
                    .disabled(completed || done < items.count)
                    .accessibilityIdentifier("beta.belongings.complete")
                    if let lastChange, lastChange.context == context {
                        Button {
                            if model.checkBelongings([lastChange.id], on: !lastChange.checked, context: context) {
                                self.lastChange = nil
                                feedback += 1
                            }
                        } label: { DailyRow(title: "直前の確認を元に戻す", icon: "arrow.uturn.backward", detail: lastChange.name, tint: .brown) }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("beta.belongings.undo")
                        .transition(.betaReveal)
                    }
                    if done > 0 {
                        Button("確認をやり直す", systemImage: "arrow.counterclockwise") { showRestart = true }
                            .transition(.betaReveal)
                    }
                }
                .betaAnimation(value: lastChange)
                .betaAnimation(value: done > 0)
            }
            if checkContext == nil {
                Section("持ち物の設定") {
                    NavigationLink { BetaBelongingsSettings() } label: {
                        Label("持ち物を管理", systemImage: "bag.badge.plus")
                    }.accessibilityIdentifier("beta.belongings.settings")
                }
            }
        }
        .listStyle(.insetGrouped)
        .contentMargins(.bottom, 62, for: .scrollContent)
        .navigationTitle(checkContext == nil ? "持ち物センター" : "持ち物チェック")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("belongings.center")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    if checkContext == nil {
                        Button("今日の持ち物") { custom = nil; tomorrow = false }
                        Button("明日の持ち物") { custom = nil; tomorrow = true }
                        Button("新しい出発として確認", systemImage: "figure.walk") {
                            custom = .init(id: "outing:\(UUID().uuidString)", at: model.now, title: "\(model.hm(model.now))の出発")
                        }
                    }
                    if !items.isEmpty {
                    Picker("表示する持ち物", selection: $filter) {
                        ForEach(Filter.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.menu)
                        Button(searchVisible ? "検索を閉じる" : "持ち物を検索", systemImage: "magnifyingglass") {
                            searchVisible.toggle()
                            if !searchVisible { query = "" }
                        }
                    }
                } label: { Image(systemName: "ellipsis.circle") }
                .accessibilityLabel("持ち物の表示")
            }
        }
        .confirmationDialog("この日の確認をやり直しますか？", isPresented: $showRestart, titleVisibility: .visible) {
            Button("すべて未確認にする", role: .destructive) {
                if model.checkBelongings(items.map(\.id), on: false, context: context) { lastChange = nil }
            }
        } message: {
            Text("この一覧にある持ち物は、同じ日の朝や予定でも未確認に戻ります。")
        }
        .onChange(of: context.id) {
            filter = .all
            query = ""
            lastChange = nil
        }
        .sensoryFeedback(.selection, trigger: feedback)
    }

    private func checkRow(_ item: BelongingDisplayItem, context: BelongingsCheckContext) -> some View {
        Button {
            change(item, context: context)
        } label: {
            HStack(spacing: 13) {
                Image(systemName: item.done ? "checkmark.circle.fill" : "circle")
                    .font(.title2).foregroundStyle(item.done ? Color.green : Color.secondary)
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.name).foregroundStyle(item.done ? Color.secondary : Color.primary)
                    if !item.sources.isEmpty { Text(item.sources.joined(separator: "・")).font(.caption).foregroundStyle(.secondary) }
                }
                Spacer(minLength: 0)
            }
            .frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.name)
        .accessibilityIdentifier("beta.belongings.item.\(item.id)")
        .accessibilityValue(item.done ? "確認済み" : "未確認")
        .swipeActions(edge: .leading) {
            Button(item.done ? "未確認に戻す" : "確認", systemImage: item.done ? "arrow.uturn.backward" : "checkmark") {
                change(item, context: context)
            }
            .tint(item.done ? .orange : .green)
        }
    }

    private func change(_ item: BelongingDisplayItem, context: BelongingsCheckContext) {
        if model.checkBelongings([item.id], on: !item.done, context: context) {
            lastChange = Change(id: item.id, name: item.name, checked: !item.done, context: context)
            feedback += 1
        }
    }
}

private extension View {
    func clearSearch(query: Binding<String>) -> some View {
        HStack {
            self
            if !query.wrappedValue.isEmpty {
                Button("消去", systemImage: "xmark.circle.fill") { query.wrappedValue = "" }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .accessibilityLabel("検索をクリア")
            }
        }
    }
}

struct BetaBelongingsSettings: View {
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @State private var history = false

    var body: some View {
        List {
            // いつもの：毎日・勤務先ごと・授業ごと（純正の設定のように、行を押してその一覧を開く）
            Section {
                NavigationLink { SourceBelongingsEditor.everyday } label: {
                    DailyRow(title: "毎日", icon: "house.fill",
                              detail: model.everydayBring.enabled ? "どの出発にも入れる" : "オフ",
                              value: "\(model.belongingsSelection(source: "everyday").count)点", tint: .brown)
                }
            } header: { Text("いつもの持ち物") } footer: {
                Text("いつもの持ち物は、出発の確認に毎回入ります。今回だけの物は、持ち物チェックの「今回だけの持ち物を追加」で足せます。")
            }
            if !model.employers.isEmpty {
                Section("勤務先ごと") {
                    ForEach(model.employers, id: \.id) { e in
                        NavigationLink {
                            SourceBelongingsEditor(source: "workplace:\(e.id)", title: e.name, icon: "briefcase.fill", tint: .orange)
                        } label: {
                            DailyRow(title: e.name, icon: "briefcase.fill", detail: "勤務の日に入れる",
                                     value: count("workplace:\(e.id)"), tint: .orange)
                        }
                    }
                }
            }
            Section {
                NavigationLink {
                    SourceBelongingsEditor(source: "class:all", title: "授業すべて", icon: "graduationcap.fill", tint: .indigo)
                } label: {
                    DailyRow(title: "授業すべて", icon: "graduationcap.fill", detail: "どの授業の日にも入れる", value: count("class:all"), tint: .indigo)
                }
                ForEach(model.classTitles, id: \.self) { t in
                    let key = Repository.classBelongingsSource(t)
                    NavigationLink {
                        SourceBelongingsEditor(source: key, title: t, icon: "book.closed.fill", tint: .purple)
                    } label: {
                        DailyRow(title: t, icon: "book.closed.fill", value: count(key), tint: .purple)
                    }
                }
            } header: { Text("授業ごと") } footer: {
                if model.classTitles.isEmpty { Text("「大学の授業」の予定を作ると、授業ごとに決められます。") }
            }
            Section {
                NavigationLink { BelongingsCatalogView() } label: {
                    DailyRow(title: "持ち物の一覧", icon: "tray.full", detail: "名前・分類を編集", tint: .gray)
                }
                if !model.belongingsBook.checks.isEmpty {
                    NavigationLink { BelongingsHistoryView() } label: {
                        DailyRow(title: "確認の履歴", icon: "clock.arrow.circlepath", detail: "いつ・何を確認したか", tint: .gray)
                    }
                }
                Button { router.open(.editor(EditorSeed(kind: .task, spec: .belongings))) } label: {
                    DailyRow(title: "持ち物リストを作る", icon: "checklist", detail: "旅行や特定の日の確認", tint: .blue, arrow: true)
                }.buttonStyle(.plain)
            } header: { Text("一覧と記録") }
        }
        .navigationTitle("持ち物の管理")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("belongings.settings")
        .betaAnimation(value: model.everydayBring.enabled)
    }

    private func count(_ key: String) -> String {
        let n = model.belongingsSelection(source: key).count
        return n == 0 ? "なし" : "\(n)点"
    }
}

/// 勤務先・授業ごとの持ち物を選ぶ（その場で保存）
struct SourceBelongingsEditor: View {
    let source: String
    let title: String
    let icon: String
    let tint: Color
    @Environment(AppModel.self) private var model
    @State private var selection: [BelongingItem] = []
    @State private var enabled = true
    @State private var loaded = false

    /// 毎日の持ち物（ほかの「いつもの持ち物」と同じ画面）
    static var everyday: SourceBelongingsEditor { .init(source: "everyday", title: "毎日の持ち物", icon: "house.fill", tint: .brown) }

    var body: some View {
        Form {
            Section {
                HStack(spacing: 14) {
                    Image(systemName: icon).font(.title2).foregroundStyle(.white)
                        .frame(width: 52, height: 52)
                        .background(tint.gradient, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(title).font(.title3.weight(.bold))
                        Text(selection.isEmpty ? "まだありません" : "\(selection.count)点・毎回の確認に入ります").font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 4)
                if source == "everyday" {
                    Toggle("出発の確認に毎回入れる", isOn: $enabled)
                }
            }
            Section("持ち物") { BelongingsEditor(selection: $selection, spec: source.hasPrefix("class:") ? .class : source.hasPrefix("workplace:") ? .shift : nil) }
                .betaAnimation(value: selection.map(\.id))
        }
        .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
        .onAppear { if !loaded { selection = model.belongingsSelection(source: source); enabled = model.everydayBring.enabled; loaded = true } }
        .onChange(of: selection.map(\.id)) { _, _ in save() }
        .onChange(of: enabled) { _, _ in save() }
    }

    private func save() {
        guard loaded else { return }
        if source == "everyday" {
            _ = model.perform { try model.repo.saveEverydayBelongings(selection, enabled: enabled) }
        } else if source.hasPrefix("workplace:"), let e = model.employer(String(source.dropFirst("workplace:".count))) {
            _ = model.perform { try model.repo.updateEmployer(e.id, name: e.name, pay: e.pay, belongings: selection) }
        } else {
            _ = model.perform { try model.repo.saveBelongingsSelection(selection, source: source) }
        }
    }
}
