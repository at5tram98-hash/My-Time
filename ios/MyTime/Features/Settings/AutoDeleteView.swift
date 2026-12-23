import MyTimeCore
import SwiftUI

struct AutoDeleteView: View {
    @Environment(AppModel.self) private var model
    @State private var preview: CleanupPreview?

    private var settings: AutoDeletePrefs { model.autoDeletePrefs }

    private func bind<T>(_ keyPath: WritableKeyPath<AutoDeletePrefs, T>) -> Binding<T> {
        Binding(get: { settings[keyPath: keyPath] }, set: { value in
            var edited = settings
            edited[keyPath: keyPath] = value
            model.saveAutoDeletePrefs(edited)
        })
    }

    var body: some View {
        let plan = AutoCleanup.plan(model: model, prefs: settings, now: model.now, preview: true)
        Form {
            Section("自動で片づける条件") {
                Toggle("自動で片づける", isOn: bind(\.enabled))
                Picker("終わってから", selection: bind(\.days)) {
                    let choices = Set([2, 3, 5, 7, 10, 14, 21, 30, 60, 90, settings.days]).sorted()
                    ForEach(choices, id: \.self) { Text("\($0)日後").tag($0) }
                }
                Toggle("未着手・未完了のタスクも含める", isOn: bind(\.includeUnfinishedTasks))
                Toggle("過ぎた単発のチェックポイントを削除", isOn: bind(\.includeCheckpoints))
                Toggle("保管から30日を過ぎたら完全に削除", isOn: bind(\.purgeArchived))
            }
            Section("片づけの候補") {
                LabeledContent("予定", value: "\(plan.events.count)件")
                LabeledContent("タスク", value: "\(plan.tasks.count)件")
                LabeledContent("チェックポイント", value: "\(plan.checkpoints.count)件")
                Button("対象を確認して片づける", systemImage: "list.bullet.clipboard") {
                    preview = CleanupPreview(eligible: plan)
                }.disabled(plan.isEmpty)
            }
            Section {
                NavigationLink {
                    ArchivedRecordsView()
                } label: {
                    LabeledContent("保管中の予定とタスク", value: "\(model.archivedEvents.count + model.archivedTasks.count)件")
                }
            } footer: {
                Text("保管中の予定とタスクは1件ずつ元に戻せます。戻した記録には7日間の猶予が付きます。")
            }
        }
        .navigationTitle("自動削除")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $preview) { plan in
            CleanupPreviewView(eligible: plan.eligible)
        }
    }

    private struct CleanupPreview: Identifiable {
        let id = UUID()
        let eligible: AutoCleanup.Plan
    }
}

private struct CleanupPreviewView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let eligible: AutoCleanup.Plan
    @State private var chosenEvents: Set<String> = []
    @State private var chosenTasks: Set<String> = []
    @State private var chosenCheckpoints: Set<String> = []
    @State private var confirm = false
    @State private var result: AutoCleanup.Plan?
    @State private var initialized = false

    var body: some View {
        NavigationStack {
            if let result {
                List {
                    Section("片づけ結果") {
                        LabeledContent("保管した予定", value: "\(result.events.count)件")
                        LabeledContent("保管したタスク", value: "\(result.tasks.count)件")
                        LabeledContent("削除したチェックポイント", value: "\(result.checkpoints.count)件")
                    }
                }
                .navigationTitle("片づけ結果")
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完了") { dismiss() } } }
            } else {
                List {
                    let events = model.events.filter { eligible.events.contains($0.id) }
                    let tasks = model.tasks.filter { eligible.tasks.contains($0.id) }
                    let checkpoints = model.checkpoints.filter { eligible.checkpoints.contains($0.id) }
                    if !events.isEmpty {
                        Section("保管する予定") {
                            ForEach(events.sorted { ($0.end, $0.id) < ($1.end, $1.id) }) { event in
                                toggle(event.title, at: event.end, id: event.id, selection: $chosenEvents)
                            }
                        }
                    }
                    if !tasks.isEmpty {
                        Section("保管するタスク") {
                            ForEach(tasks.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }) { task in
                                toggle(task.title, at: AutoDeleteRules.taskEnd(task), id: task.id, selection: $chosenTasks)
                            }
                        }
                    }
                    if !checkpoints.isEmpty {
                        Section {
                            ForEach(checkpoints) { point in
                                toggle(point.title, at: point.at, id: point.id, selection: $chosenCheckpoints)
                            }
                        } header: { Text("削除するチェックポイント") }
                        footer: { Text("選んだチェックポイントは完全に削除します。") }
                    }
                }
                .navigationTitle("片づける対象")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("キャンセル") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("片づける") {
                            if chosenCheckpoints.isEmpty { apply() } else { confirm = true }
                        }
                        .disabled(chosenEvents.isEmpty && chosenTasks.isEmpty && chosenCheckpoints.isEmpty)
                    }
                }
                .confirmationDialog("チェックポイントを完全に削除しますか？", isPresented: $confirm, titleVisibility: .visible) {
                    Button("\(chosenCheckpoints.count)件を削除して片づける", role: .destructive, action: apply)
                }
            }
        }
        .onAppear {
            guard !initialized else { return }
            initialized = true
            chosenEvents = Set(eligible.events)
            chosenTasks = Set(eligible.tasks)
        }
    }

    private func toggle(_ title: String, at: EpochMs?, id: String, selection: Binding<Set<String>>) -> some View {
        Toggle(isOn: Binding(get: { selection.wrappedValue.contains(id) }, set: { value in
            if value { selection.wrappedValue.insert(id) } else { selection.wrappedValue.remove(id) }
        })) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title.isEmpty ? "（無題）" : title)
                if let at { Text(model.time.dayLabel(at)).font(.caption).foregroundStyle(.secondary) }
            }
        }
    }

    private func apply() {
        let requested = AutoCleanup.Plan(events: Array(chosenEvents), tasks: Array(chosenTasks),
                                         checkpoints: Array(chosenCheckpoints))
        let applied = AutoCleanup.run(model: model, requested: requested)
        if !applied.isEmpty { result = applied }
    }
}

private struct ArchivedRecordsView: View {
    @Environment(AppModel.self) private var model
    @State private var query = ""
    @State private var filter = Filter.all
    @State private var confirmRestore = false

    private enum Filter: String, CaseIterable, Identifiable {
        case all = "すべて", events = "予定", tasks = "タスク"
        var id: String { rawValue }
    }

    var body: some View {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let events = filter == .tasks ? [] : model.archivedEvents
            .filter { query.isEmpty || $0.title.localizedStandardContains(query) }
            .sorted { (archiveDate($0.extra) ?? 0, $0.id) > (archiveDate($1.extra) ?? 0, $1.id) }
        let tasks = filter == .events ? [] : model.archivedTasks
            .filter { query.isEmpty || $0.title.localizedStandardContains(query) }
            .sorted { (archiveDate($0.extra) ?? 0, $0.id) > (archiveDate($1.extra) ?? 0, $1.id) }
        List {
            Section {
                Picker("表示する記録", selection: $filter) {
                    ForEach(Filter.allCases) { item in Text(item.rawValue).tag(item) }
                }.pickerStyle(.segmented)
            }
            if events.isEmpty && tasks.isEmpty {
                ContentUnavailableView("表示できる保管中の記録はありません", systemImage: "archivebox")
            }
            if !events.isEmpty {
                Section("予定") {
                    ForEach(events) { event in
                        row(event.title, archived: archiveDate(event.extra), kept: event.employerId != nil || event.specType == .shift) {
                            _ = AutoCleanup.restore(model: model, events: [event.id], tasks: [])
                        }
                    }
                }
            }
            if !tasks.isEmpty {
                Section("タスク") {
                    ForEach(tasks) { task in
                        row(task.title, archived: archiveDate(task.extra)) {
                            _ = AutoCleanup.restore(model: model, events: [], tasks: [task.id])
                        }
                    }
                }
            }
        }
        .searchable(text: $query, prompt: "保管中の記録を検索")
        .navigationTitle("保管中")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !events.isEmpty || !tasks.isEmpty {
                ToolbarItem(placement: .primaryAction) {
                    Button("表示中を戻す") { confirmRestore = true }
                }
            }
        }
        .confirmationDialog("表示中の\(events.count + tasks.count)件を元に戻しますか？", isPresented: $confirmRestore) {
            Button("元に戻す") { _ = AutoCleanup.restore(model: model, events: events.map(\.id), tasks: tasks.map(\.id)) }
        }
    }

    private func archiveDate(_ extra: JSONValue?) -> EpochMs? { extra?["archivedAt"]?.intValue }

    private func row(_ title: String, archived: EpochMs?, kept: Bool = false, restore: @escaping () -> Void) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                if let archived {
                    Text("\(model.time.dayLabel(archived))に保管").font(.caption).foregroundStyle(.secondary)
                    if kept {
                        Text("給与の計算に使うため残します").font(.caption).foregroundStyle(.secondary)
                    } else if model.autoDeletePrefs.enabled && model.autoDeletePrefs.purgeArchived {
                        let expiry = archived + EpochMs(AutoDeleteRules.retentionDays) * DAY
                        Text("\(model.time.dayLabel(expiry))以降に削除").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            Spacer()
            Button("戻す", systemImage: "arrow.uturn.backward", action: restore)
                .buttonStyle(.bordered)
        }
    }
}
