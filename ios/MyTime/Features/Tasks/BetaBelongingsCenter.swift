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
        .confirmationDialog("この出発の確認をやり直しますか？", isPresented: $showRestart) {
            Button("すべて未確認にする", role: .destructive) {
                if model.checkBelongings(items.map(\.id), on: false, context: context) { lastChange = nil }
            }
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
    @State private var everyday = false

    var body: some View {
        List {
            Section {
                Button { everyday = true } label: {
                    DailyRow(title: "いつもの持ち物", icon: "house",
                              detail: model.everydayBring.enabled ? "毎日の確認に含める" : "毎日の確認ではオフ",
                              value: "\(model.belongingsSelection(source: "everyday").count)点", tint: .brown, arrow: true)
                }.buttonStyle(.plain)
                NavigationLink { BelongingsCatalogView() } label: {
                    DailyRow(title: "持ち物の管理", icon: "tray.full", detail: "名前・分類・候補を編集", tint: .brown)
                }
            }
            Section {
                Button { router.open(.editor(EditorSeed(kind: .task, spec: .belongings))) } label: {
                    DailyRow(title: "確認タスクを作る", icon: "checklist", detail: "特定の日や出発用の確認", tint: .brown, arrow: true)
                }.buttonStyle(.plain)
            }
        }
        .navigationTitle("持ち物の設定")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $everyday) { EverydayBringEditor() }
        .betaAnimation(value: model.everydayBring.enabled)
    }
}
