import MyTimeCore
import SwiftUI

struct HistoryView: View {
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @State private var query = ""
    @State private var scope = Scope.all
    @State private var period = Period.all
    @State private var limit = 150

    private enum Scope: String, CaseIterable, Identifiable {
        case all = "すべて", event = "予定", task = "タスク", data = "データ管理"
        var id: String { rawValue }

        func includes(_ entry: Entry) -> Bool {
            switch self {
            case .all: return true
            case .event: return entry.entity == "event"
            case .task: return entry.entity == "task" || entry.entity == "subtask"
            case .data: return entry.entity != "event" && entry.entity != "task" && entry.entity != "subtask" || entry.action == "import-device"
            }
        }
    }

    private enum Period: String, CaseIterable, Identifiable {
        case today = "今日", week = "直近7日", month = "直近30日", all = "すべての期間"
        var id: String { rawValue }

        var lookBack: Int? {
            switch self {
            case .today: return 0
            case .week: return 6
            case .month: return 29
            case .all: return nil
            }
        }
    }

    private struct Entry: Identifiable {
        let id: Int
        let entity: String
        let action: String
        let title: String
        let at: EpochMs?
        let detail: JSONValue?
        let route: SheetRoute?

        var source: String? {
            if detail?["via"]?.stringValue == "text" { return "文章から追加" }
            if detail?["proposal"] != nil { return "計画の支援" }
            return nil
        }

        var glyph: String {
            switch entity {
            case "event": return "calendar"
            case "subtask": return "list.bullet.indent"
            case "task": return "checklist"
            case "settings": return "gearshape"
            default: return "clock.arrow.circlepath"
            }
        }

        var label: String { HistoryView.actionLabel(action) }
    }

    var body: some View {
        let entries = historyEntries()
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let today = model.time.startOfDay(model.now)
        let from = period.lookBack.map { model.time.addDays(today, -$0) }
        let filtered = entries.filter { item in
            let inPeriod = from.map { lowerBound in item.at.map { $0 >= lowerBound } ?? false } ?? true
            return scope.includes(item) && inPeriod
                && (text.isEmpty || item.title.localizedStandardContains(text) || item.label.localizedStandardContains(text)
                    || item.source?.localizedStandardContains(text) == true)
        }
        let groups = Dictionary(grouping: filtered) { $0.at.map(model.time.startOfDay) }
        List {
            if let toast = model.toast, toast.undo != nil {
                Section {
                    Button {
                        model.toast = nil
                        toast.undo?()
                    } label: {
                        Label("直前の操作を元に戻す", systemImage: "arrow.uturn.backward.circle.fill")
                    }
                }
            }
            Section {
                Picker("種類", selection: $scope) {
                    ForEach(Scope.allCases) { item in Text(item.rawValue).tag(item) }
                }
                Picker("期間", selection: $period) {
                    ForEach(Period.allCases) { item in Text(item.rawValue).tag(item) }
                }
            }
            if filtered.isEmpty {
                ContentUnavailableView(
                    entries.isEmpty ? "まだ操作はありません" : "一致する履歴がありません",
                    systemImage: entries.isEmpty ? "clock.arrow.circlepath" : "magnifyingglass"
                )
            }
            ForEach(groups.keys.sorted { ($0 ?? .min) > ($1 ?? .min) }, id: \.self) { day in
                Section(day.map { model.time.date($0).formatted(date: .abbreviated, time: .omitted) } ?? "日時が分からない操作") {
                    ForEach(groups[day] ?? []) { entry in
                        row(entry)
                    }
                }
            }
            if entries.count >= limit {
                Button("以前の履歴も表示", systemImage: "clock") { limit += 150 }
            }
        }
        .searchable(text: $query, prompt: "名前や操作で検索")
        .navigationTitle("操作履歴")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func historyEntries() -> [Entry] {
        let tasks = Dictionary(model.analysisTasks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let events = Dictionary(model.analysisEvents.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let subtasks = Dictionary(model.subtasks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return model.repo.history(limit: limit).enumerated().map { index, log in
            let entity = log["entity"]?.stringValue ?? ""
            let id = log["entityId"]?.stringValue ?? ""
            let action = log["action"]?.stringValue ?? ""
            let detail = log["detail"]
            let snapshot = detail?["snapshot"]?["title"]?.stringValue
            let title: String
            let route: SheetRoute?
            switch entity {
            case "event":
                let event = events[id]
                title = snapshot ?? event?.title ?? "削除した予定"
                route = event.map { .event($0.id) }
            case "task" where action != "import-device":
                let task = tasks[id]
                title = snapshot ?? task?.title ?? "削除したタスク"
                route = task.map { .task($0.id) }
            case "subtask":
                let subtask = subtasks[id]
                title = snapshot ?? subtask?.title ?? "作業枠・サブタスク"
                route = subtask.flatMap { tasks[$0.taskId] }.map { .task($0.id) }
            case "calendar":
                title = model.calendar(id)?.name ?? "カレンダー"
                route = nil
            case "employer":
                title = model.employer(id)?.name ?? "勤務先"
                route = nil
            default:
                title = action == "import-device" ? "移行ファイル" : "アプリのデータ"
                route = nil
            }
            return Entry(id: index, entity: entity, action: action, title: title,
                         at: log["at"]?.intValue, detail: detail, route: route)
        }
    }

    private func row(_ entry: Entry) -> some View {
        DisclosureGroup {
            if let at = entry.at {
                LabeledContent("操作した時刻", value: model.time.date(at).formatted(date: .abbreviated, time: .standard))
            }
            if let source = entry.source { LabeledContent("変更元", value: source) }
            if let start = (entry.detail?["snapshot"]?["plannedStart"] ?? entry.detail?["snapshot"]?["start"])?.intValue {
                LabeledContent("変更前の開始", value: model.time.date(start).formatted(date: .abbreviated, time: .shortened))
            }
            if entry.action == "import-device", let added = entry.detail?["added"]?.intValue {
                LabeledContent("取り込んだ件数", value: "\(added)件")
            }
            if let route = entry.route {
                Button("詳細を開く", systemImage: "arrow.up.right") { router.open(route) }
            } else {
                Text("この操作の対象は履歴から確認できます。").font(.footnote).foregroundStyle(.secondary)
            }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: entry.glyph).foregroundStyle(.secondary).frame(width: 22)
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.title).lineLimit(2)
                    Text([entry.label, entry.source].compactMap { $0 }.joined(separator: "・"))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                if let at = entry.at {
                    Text(model.hm(at)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
        }
    }

    static func actionLabel(_ action: String) -> String {
        switch action {
        case "create": return "追加"
        case "update", "occurrence-edit": return "編集"
        case "delete": return "削除"
        case "move": return "時間を移動"
        case "resize": return "時間の長さを変更"
        case "plan": return "計画を変更"
        case "start": return "開始"
        case "pause": return "一時停止"
        case "resume": return "再開"
        case "finish": return "完了"
        case "undoFinish": return "完了を取り消し"
        case "undoStart": return "開始を取り消し"
        case "undoResume": return "再開を取り消し"
        case "check", "complete": return "チェック"
        case "uncheck", "uncomplete": return "チェックを外す"
        case "occurrence-cancel": return "この回だけ削除"
        case "import", "import-device": return "読み込み"
        case "archive": return "アーカイブ"
        case "restore", "undoDelete": return "復元"
        case "purge": return "完全に削除"
        case "undo": return "元に戻す"
        case "correctActualStart": return "実際の開始時刻を訂正"
        case "progress": return "進み具合を記録"
        case "moveCalendar", "consolidate": return "カレンダーを移動"
        case "belonging-rename": return "持ち物の名前を変更"
        case "reconcileMorning", "preserveLegacyMorning": return "朝の予定を更新"
        case "show": return "表示する"
        case "hide": return "表示から外す"
        default: return "変更"
        }
    }
}
