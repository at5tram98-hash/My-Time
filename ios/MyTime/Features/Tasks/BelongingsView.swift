import SwiftUI
import MyTimeCore

struct BelongingGroup: Identifiable {
    enum Source { case everyday(day: String), event(occurrenceId: String, masterId: String, key: String), task(String), outing(BelongingsCheckContext) }
    var id: String
    var title: String
    var when: EpochMs?
    var leaveAt: EpochMs?
    var place: String?
    var source: Source
    var items: [BelongingDisplayItem]
    var done: Int { items.filter(\.done).count }
    var left: Int { items.count - done }
    var symbol: String { if case .event = source { return "calendar" }; return "bag.fill" }
}

/// Compatibility entry points used by Today, the timeline and life-task cards.
@MainActor
enum BelongingsList {
    static func eventItems(_ event: MTEvent) -> [String] {
        let d = event.extra?["spec"]?["details"]
        let values = (event.extra?["bring"]?.arrayValue ?? []) + (d?["bring"]?.arrayValue ?? []) + (d?["packing"]?.arrayValue ?? [])
        var seen = Set<String>()
        return values.compactMap { $0.stringValue ?? $0["name"]?.stringValue ?? $0["title"]?.stringValue }.filter { !$0.isEmpty && seen.insert($0).inserted }
    }
    static func eventItems(_ event: MTEvent, model: AppModel, key: String? = nil) -> [String] { model.eventBelongings(event, key: key).map(\.name) }
    static func key(_ occurrence: EventOccurrence) -> String { occurrence.originalStart.map(String.init) ?? "one" }
    static func checked(_ event: MTEvent, key: String) -> Set<String> {
        Set((event.extra?["bringChecked"]?[key]?.arrayValue ?? []).compactMap(\.stringValue))
    }
    static func checked(_ event: MTEvent, key: String, model: AppModel) -> Set<String> {
        let book = model.belongingsBook
        let ids = book.checks["event:\(event.id):\(key)"]?.checkedIDs ?? []
        return Set(ids.compactMap { book.item($0)?.name })
    }
    static func checkedCount(_ event: MTEvent, key: String, model: AppModel) -> Int {
        let checked = model.belongingsBook.checks["event:\(event.id):\(key)"]?.checkedIDs ?? []
        return model.eventBelongings(event, key: key).filter { checked.contains($0.id) }.count
    }
    static func everyday(model: AppModel) -> [String] { model.everydayBring.enabled ? model.belongingsSelection(source: "everyday").map(\.name) : [] }
    static func items(model: AppModel) -> [BelongingGroup] {
        (0...1).compactMap { offset in
            let day = model.time.addDays(model.time.startOfDay(model.now), offset)
            let context = model.belongingsContext(for: day)
            let items = model.belongingsItems(for: context)
            guard !items.isEmpty else { return nil }
            return BelongingGroup(id: context.id, title: offset == 0 ? context.title : "明日の持ち物", when: day, leaveAt: nil, place: nil, source: .outing(context), items: items)
        }
    }
    static func leftCount(model: AppModel) -> (left: Int, groups: Int) {
        let groups = items(model: model); return (groups.reduce(0) { $0 + $1.left }, groups.count)
    }
    static func frequent(model: AppModel) -> [String] {
        let book = model.belongingsBook
        return book.items.filter { $0.archivedAt == nil }.sorted { a, b in
            book.links.values.filter { $0.contains(a.id) }.count > book.links.values.filter { $0.contains(b.id) }.count
        }.prefix(12).map(\.name)
    }
}

/// Shared, ID-based checks. A morning run opens a dedicated outing, never changes its preparation time.
struct BelongingsView: View {
    @Environment(\.myTimeBeta) private var beta
    var checkContext: BelongingsCheckContext? = nil
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var selectedContext: BelongingsCheckContext?
    @State private var onlyLeft = false
    @State private var catalog = false
    @State private var everyday = false
    @State private var feedback = 0

    private var context: BelongingsCheckContext { selectedContext ?? checkContext ?? model.belongingsContext(for: model.now) }
    private var items: [BelongingDisplayItem] { model.belongingsItems(for: context) }
    private var checkedCount: Int { items.filter(\.done).count }
    private var completed: Bool { checkedCount == items.count && model.belongingsBook.checks[context.id]?.completedAt != nil }

    var body: some View {
        if beta {
            BetaBelongingsCenter(checkContext: checkContext)
                .onAppear { _ = model.ensureBelongingsCatalog() }
        } else {
            original
        }
    }

    private var original: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 12) {
                    Label(completed ? "出発の準備ができました" : "忘れ物なく、出発。", systemImage: completed ? "checkmark.circle.fill" : "bag")
                        .font(.title2.weight(.bold)).foregroundStyle(completed ? Color.green : Color.primary)
                    Text(context.title).font(.subheadline).foregroundStyle(.secondary)
                    ProgressView(value: Double(checkedCount), total: Double(max(1, items.count))).tint(completed ? .green : .blue)
                    HStack { Text("持ち物を確認"); Spacer(); Text("\(checkedCount) / \(items.count)").monospacedDigit() }
                        .font(.caption).foregroundStyle(.secondary)
                }
                .padding(.vertical, 8)
            }
            .listRowBackground(Color.clear)
            if items.isEmpty {
                ContentUnavailableView("持ち物はありません", systemImage: "bag", description: Text("予定・タスクや勤務先で選んだ持ち物をここで確認できます。"))
                if !completed {
                    Button("確認を完了", systemImage: "checkmark") {
                        if model.completeBelongings(context) { feedback += 1 }
                    }
                }
            } else {
                Section {
                    ForEach(items.filter { !onlyLeft || !$0.done }) { item in
                        Button {
                            if model.checkBelongings([item.id], on: !item.done, context: context) { feedback += 1 }
                        } label: {
                            HStack(spacing: 13) {
                                Image(systemName: item.done ? "checkmark.circle.fill" : "circle")
                                    .font(.title2).foregroundStyle(item.done ? Color.green : Color.secondary)
                                    .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(item.name).foregroundStyle(item.done ? Color.secondary : Color.primary)
                                    Text(item.sources.joined(separator: "・")).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 0)
                            }
                            .frame(minHeight: 44).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(item.name)
                        .accessibilityValue(item.done ? "確認済み" : "未確認")
                        .swipeActions(edge: item.done ? .trailing : .leading) {
                            Button(item.done ? "未確認に戻す" : "確認", systemImage: item.done ? "arrow.uturn.backward" : "checkmark") {
                                if model.checkBelongings([item.id], on: !item.done, context: context) { feedback += 1 }
                            }.tint(item.done ? .orange : .green)
                        }
                    }
                } footer: { Text("同じ持ち物は一度の確認でまとめます。出発や日付が変わると、確認は別に記録します。") }
                Section {
                    Button(completed ? "確認済み" : "確認を完了", systemImage: "checkmark") {
                        if model.completeBelongings(context) { feedback += 1 }
                    }.disabled(checkedCount != items.count || completed)
                    if checkedCount > 0 {
                        Button("この出発の確認をやり直す", role: .destructive) {
                            _ = model.checkBelongings(items.map(\.id), on: false, context: context)
                        }
                    }
                }
            }
            Section("持ち物の設定") {
                Button("持ち物センター", systemImage: "bag.badge.plus") { catalog = true }
                Button("いつもの持ち物", systemImage: "house") { everyday = true }
                Button("新しい持ち物チェックのタスク", systemImage: "plus.circle") { router.open(.editor(EditorSeed(kind: .task, spec: .belongings))) }
            }
        }
        .listStyle(.insetGrouped)
        .accessibilityIdentifier("belongings.center")
        .navigationTitle(checkContext == nil ? "持ち物センター" : "持ち物チェック")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Toggle("未確認だけ表示", isOn: $onlyLeft)
                    Button("今日の持ち物") { selectedContext = model.belongingsContext(for: model.now) }
                    Button("明日の持ち物") { selectedContext = model.belongingsContext(for: model.time.addDays(model.now, 1)) }
                    Button("新しい出発として確認", systemImage: "figure.walk") {
                        selectedContext = .init(id: "outing:\(UUID().uuidString)", at: model.now, title: "\(model.hm(model.now))からの出発")
                    }
                } label: { Image(systemName: "ellipsis.circle") }
            }
        }
        .sheet(isPresented: $catalog) { NavigationStack { BelongingsCatalogView().toolbar { ToolbarItem(placement: .confirmationAction) { Button("完了") { catalog = false } } } }.environment(model) }
        .sheet(isPresented: $everyday) { EverydayBringEditor().environment(model) }
        .onAppear { _ = model.ensureBelongingsCatalog() }
        .sensoryFeedback(.selection, trigger: feedback)
        .animation(reduceMotion ? nil : Motion.pop, value: checkedCount)
    }
}

/// Reused by every event/task editor and workplace/everyday settings. No save occurs here.
struct BelongingsEditor: View {
    @Environment(\.myTimeBeta) private var beta
    @Binding var selection: [BelongingItem]
    var spec: SpecTypeId? = nil
    @Environment(AppModel.self) private var model

    var body: some View {
        NavigationLink { BelongingsPicker(selection: $selection, spec: spec) } label: {
            if beta {
                DailyRow(title: "持ち物を選ぶ", icon: "bag", value: selection.isEmpty ? "未登録" : "\(selection.count)点", tint: .indigo)
            } else {
                HStack {
                    Label("持ち物を選ぶ", systemImage: "bag")
                    Spacer()
                    Text(selection.isEmpty ? "なし" : "\(selection.count)点").foregroundStyle(.secondary)
                }.frame(minHeight: 44)
            }
        }
        ForEach(selection) { item in
            HStack {
                Text(model.belongingsBook.item(item.id)?.name ?? item.name)
                Spacer()
                Button { selection.removeAll { $0.id == item.id } } label: { Image(systemName: "minus.circle.fill").foregroundStyle(.red) }
                    .buttonStyle(.plain).accessibilityLabel("\(item.name)をこの一覧から外す")
            }
            .frame(minHeight: beta ? 44 : 36)
            .transition(beta ? .betaReveal : .identity)
        }
    }
}

private struct BelongingsPicker: View {
    @Binding var selection: [BelongingItem]
    var spec: SpecTypeId?
    @Environment(AppModel.self) private var model
    @State private var query = ""
    private var trimmed: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var candidates: [BelongingItem] {
        let selected = Set(selection.map(\.id))
        return (selection + model.belongingsBook.items.filter { !selected.contains($0.id) && $0.archivedAt == nil })
            .filter { trimmed.isEmpty || $0.name.localizedCaseInsensitiveContains(trimmed) || ($0.category?.localizedCaseInsensitiveContains(trimmed) ?? false) }
    }
    var body: some View {
        List {
            if !trimmed.isEmpty {
                Section {
                    Button("「\(trimmed)」を新しい持ち物として追加", systemImage: "plus") {
                        selection.append(.init(name: trimmed)); query = ""
                    }
                } footer: { Text("同じ名前でも別の持ち物として登録できます。既存の物を使うときは下の一覧から選びます。") }
            }
            Section {
                ForEach(candidates) { item in
                    let on = selection.contains { $0.id == item.id }
                    Button {
                        if on { selection.removeAll { $0.id == item.id } } else { selection.append(item) }
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: on ? "checkmark.circle.fill" : "circle").foregroundStyle(on ? Color.accentColor : .secondary)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(model.belongingsBook.item(item.id)?.name ?? item.name).foregroundStyle(.primary)
                                Text([item.category, model.belongingUsage(item.id)].compactMap { $0 }.joined(separator: "・")).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                        }.frame(minHeight: 44)
                    }.buttonStyle(.plain)
                    .accessibilityValue(on ? "選択済み" : "未選択")
                }
            } header: { Text("共通の持ち物") }
            if trimmed.isEmpty {
                Section("新しく用意する物の候補") {
                    ForEach(BelongingSuggest.forSpec(spec), id: \.self) { name in
                        Button(name, systemImage: "plus") { query = name }
                    }
                }
            }
        }
        .searchable(text: $query, prompt: "持ち物を検索・新規追加")
        .navigationTitle("持ち物を選ぶ").navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) { Text("\(selection.count)点を選択中・元の画面で保存すると反映").font(.footnote).foregroundStyle(.secondary).padding().frame(maxWidth: .infinity).background(.bar) }
    }
}

struct BelongingsCatalogView: View {
    @Environment(\.myTimeBeta) private var beta
    @Environment(AppModel.self) private var model
    @State private var query = ""
    @State private var editing: BelongingItem?
    @State private var adding = false
    @State private var showArchived = false
    private var visible: [BelongingItem] {
        model.belongingsBook.items.filter { item in
            (showArchived || item.archivedAt == nil) &&
            (query.isEmpty || item.name.localizedCaseInsensitiveContains(query) ||
             (item.category?.localizedCaseInsensitiveContains(query) ?? false))
        }
    }

    var body: some View {
        List {
            Section {
                if beta {
                    Button { adding = true } label: { DailyRow(title: "新しい持ち物", icon: "plus", tint: .indigo) }
                } else {
                    Button("新しい持ち物", systemImage: "plus") { adding = true }
                }
                Toggle("候補から外した物も表示", isOn: $showArchived)
            }
            Section {
                if beta && visible.isEmpty {
                    DailyRow(title: query.isEmpty ? "持ち物がありません" : "一致する持ち物がありません", icon: query.isEmpty ? "bag" : "magnifyingglass", tint: .secondary)
                        .transition(.betaReveal)
                }
                ForEach(visible) { item in
                    Button { editing = item } label: {
                        if beta {
                            DailyRow(title: item.name, icon: item.archivedAt == nil ? "bag" : "archivebox",
                                     detail: item.archivedAt == nil ? model.belongingUsage(item.id) : "候補から除外中",
                                     value: item.category, tint: .indigo, arrow: true)
                        } else {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(item.name).foregroundStyle(item.archivedAt == nil ? Color.primary : .secondary)
                            Text(item.archivedAt == nil ? [item.category, model.belongingUsage(item.id)].compactMap { $0 }.joined(separator: "・") : "候補から除外・既存の参照と履歴は保持").font(.caption).foregroundStyle(.secondary)
                        }.frame(minHeight: 44)
                        }
                    }
                    .swipeActions {
                        if item.archivedAt == nil {
                            Button("候補から外す", systemImage: "archivebox") { _ = model.perform { try model.repo.archiveBelonging(item.id) } }.tint(.orange)
                        } else {
                            Button("候補に戻す", systemImage: "arrow.uturn.backward") { _ = model.perform { try model.repo.setBelongingArchived(item.id, archived: false) } }.tint(.blue)
                        }
                    }
                }
            } footer: { Text("名前の変更は同じ持ち物を使う予定・タスク・勤務先に反映されます。確認済みの履歴は残ります。") }
        }
        .betaAnimation(value: visible.map(\.id))
        .navigationTitle("持ち物の管理").searchable(text: $query, prompt: "持ち物を検索")
        .sheet(item: $editing) { BelongingNameEditor(item: $0).environment(model) }
        .sheet(isPresented: $adding) { BelongingNameEditor(item: nil).environment(model) }
    }
}

private struct BelongingNameEditor: View {
    var item: BelongingItem?
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var category = ""
    var body: some View {
        NavigationStack {
            Form {
                TextField("持ち物の名前", text: $name)
                TextField("分類（任意）", text: $category)
            }
                .navigationTitle(item == nil ? "新しい持ち物" : "持ち物を編集").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("キャンセル") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("保存") {
                            let ok = model.perform {
                                if let item { try model.repo.updateBelonging(item.id, name: name, category: category) }
                                else { try model.repo.addBelongingToCatalog(.init(name: name, category: category.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : category)) }
                            }
                            if ok { dismiss() }
                        }.disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }.onAppear { name = item?.name ?? ""; category = item?.category ?? "" }
        }
    }
}

struct EverydayBringEditor: View {
    @Environment(\.myTimeBeta) private var beta
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var selection: [BelongingItem] = []
    @State private var enabled = true
    @State private var loaded = false
    var body: some View {
        NavigationStack {
            Form {
                if beta {
                    Section {
                        Toggle(isOn: $enabled) {
                            DailyRow(title: "毎日の確認に含める", icon: "bag.fill", tint: .indigo)
                        }
                        DailyRow(title: "登録した持ち物", icon: "list.bullet", value: "\(selection.count)点", tint: .indigo)
                    }
                    .betaAnimation(value: enabled)
                    Section("選ぶ・追加する") { BelongingsEditor(selection: $selection) }
                        .betaAnimation(value: selection.map(\.id))
                } else {
                    Toggle("いつもの持ち物を確かめる", isOn: $enabled)
                    Section("持ち物") { BelongingsEditor(selection: $selection) }
                }
            }
            .navigationTitle("いつもの持ち物").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("キャンセル") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        let ok = model.perform { try model.repo.saveEverydayBelongings(selection, enabled: enabled) }
                        if ok { dismiss() }
                    }
                }
            }
            .onAppear { if !loaded { selection = model.belongingsSelection(source: "everyday"); enabled = model.everydayBring.enabled; loaded = true } }
        }
    }
}

struct EventBelongingsScreen: View {
    var occurrenceId: String
    var masterId: String
    var key: String
    var start: EpochMs
    @Environment(AppModel.self) private var model
    var body: some View {
        BelongingsView(checkContext: .event(masterID: masterId, key: key, at: start, title: model.events.first { $0.id == masterId }?.title ?? "予定の持ち物"))
    }
}

extension AppModel {
    func belongingUsage(_ id: String) -> String {
        let sourceKeys = belongingsBook.links.filter { $0.value.contains(id) }.map(\.key).sorted()
        let labels = sourceKeys.compactMap { key -> String? in
            if key == "everyday" { return "いつもの持ち物" }
            if key.hasPrefix("event:") { return events.first { "event:\($0.id)" == key }?.title }
            if key.hasPrefix("occurrence:") {
                return events.first { key.hasPrefix("occurrence:\($0.id):") }.map { "\($0.title)の指定回" }
            }
            if key.hasPrefix("task:") { return tasks.first { "task:\($0.id)" == key }?.title }
            if key.hasPrefix("workplace:") { return employers.first { "workplace:\($0.id)" == key }.map { "\($0.name)の既定" } }
            return nil
        }
        return labels.isEmpty ? "共通の持ち物" : labels.prefix(3).joined(separator: "・")
    }
}
