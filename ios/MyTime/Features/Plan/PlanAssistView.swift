import MyTimeCore
import SwiftUI

struct PlanAssistView: View {
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(\.dismiss) private var dismiss
    @State private var horizon = Horizon.week
    @State private var scope = Scope.all
    @State private var selectedCalendar = MTCalendar.selfId
    @State private var selectedPlanDay = PlanDay.today
    @State private var selectedProposal: Proposal?
    @State private var savedPlan: (calendarID: String, undo: ProposalUndo)?
    @State private var issueKind: PlanIssue.Kind?
    @State private var search = ""

    private enum Horizon: Int, CaseIterable, Identifiable {
        case today = 1, week = 7, twoWeeks = 14
        var id: Int { rawValue }
        var label: String { rawValue == 1 ? "今日" : "\(rawValue)日間" }
    }

    private enum Scope: String, CaseIterable, Identifiable {
        case all = "すべて", urgent = "要注意", actionable = "変更案あり"
        var id: String { rawValue }

        func includes(_ issue: PlanIssue) -> Bool {
            switch self {
            case .all: return true
            case .urgent: return issue.severity == .alert
            case .actionable: return !issue.proposals.isEmpty
            }
        }
    }

    private enum PlanDay: Int, CaseIterable, Identifiable {
        case today, tomorrow
        var id: Int { rawValue }
        var label: String { self == .today ? "今日" : "明日" }
    }

    var body: some View {
        let now = model.now
        let today = model.time.startOfDay(now)
        let to = model.time.addDays(today, horizon.rawValue)
        let planningDay = model.time.addDays(today, selectedPlanDay.rawValue)
        let events = expandAll(model.events, from: model.time.addDays(today, -1),
                               to: model.time.addDays(to, 3), time: model.time)
            .filter { $0.event.calendarId == selectedCalendar }
        let tasks = model.tasks.filter { ($0.calendarId ?? MTCalendar.selfId) == selectedCalendar }
        let issues = detectIssues(events: events, tasks: tasks, subtasks: model.subtasks, now: now,
                                  from: today, to: to, opts: model.planOptions, time: model.time)
        let kinds = Array(Set(issues.map(\.kind))).sorted { $0.label < $1.label }
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayed = issues.filter { issue in
            scope.includes(issue) && (issueKind == nil || issueKind == issue.kind) &&
                (query.isEmpty || issue.title.localizedStandardContains(query) || issue.reason.localizedStandardContains(query))
        }
        let replan = replanDay(planningDay, events: events, tasks: tasks, subtasks: model.subtasks,
                               now: now, opts: model.planOptions, time: model.time)
        NavigationStack {
            List {
                Section {
                    if model.calendars.count > 1 {
                        Picker("カレンダー", selection: $selectedCalendar) {
                            ForEach(model.calendars) { calendar in Text(calendar.name).tag(calendar.id) }
                        }
                    }
                    Picker("確認する期間", selection: $horizon) {
                        ForEach(Horizon.allCases) { item in Text(item.label).tag(item) }
                    }.pickerStyle(.segmented)
                    if !issues.isEmpty {
                        Picker("表示する項目", selection: $scope) {
                            ForEach(Scope.allCases) { item in Text(item.rawValue).tag(item) }
                        }.pickerStyle(.segmented)
                        Picker("項目の種類", selection: $issueKind) {
                            Text("すべての種類").tag(PlanIssue.Kind?.none)
                            ForEach(kinds, id: \.self) { kind in Text(kind.label).tag(Optional(kind)) }
                        }
                    }
                } header: { Text("予定とタスクの確認") }

                Section("タスクの組み直し") {
                    Picker("対象日", selection: $selectedPlanDay) {
                        ForEach(PlanDay.allCases) { item in Text(item.label).tag(item) }
                    }.pickerStyle(.segmented)
                    if replan.changes.isEmpty && replan.alternatives.isEmpty {
                        Text(replan.warnings.first ?? "組み直す必要があるタスクはありません。")
                            .foregroundStyle(.secondary)
                    } else {
                        if !replan.changes.isEmpty { proposalButton(replan) }
                        ForEach(replan.alternatives) { proposalButton($0) }
                    }
                    if let savedPlan, savedPlan.calendarID == selectedCalendar {
                        Button("直前の変更を元に戻す", systemImage: "arrow.uturn.backward") {
                            let undone = model.perform { try model.repo.undoProposal(savedPlan.undo) }
                            if undone { self.savedPlan = nil }
                        }
                    }
                }
                if displayed.isEmpty {
                    Section {
                        ContentUnavailableView(
                            issues.isEmpty ? "気になる点はありません" : "条件に合う項目はありません",
                            systemImage: issues.isEmpty ? "checkmark.seal" : "line.3.horizontal.decrease.circle",
                            description: Text(issues.isEmpty ? "\(horizon.label)の予定とタスクを確認しました。" : "表示する項目を切り替えると、ほかの結果を確認できます。")
                        )
                        if !issues.isEmpty {
                            Button("絞り込みを解除") {
                                search = ""
                                scope = .all
                                issueKind = nil
                            }
                        }
                    }
                } else {
                    Section("確認結果（\(displayed.count)件）") {
                        ForEach(displayed) { issue in
                            IssueRow(issue: issue, events: events, select: { selectedProposal = $0 }, open: router.replace)
                        }
                    }
                }
            }
            .navigationTitle("計画の支援")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $search, prompt: "確認結果を検索")
            .onChange(of: selectedCalendar) { issueKind = nil }
            .onChange(of: horizon) { issueKind = nil }
            .onChange(of: model.calendars.map(\.id)) {
                if !model.calendars.contains(where: { $0.id == selectedCalendar }) {
                    selectedCalendar = model.calendars.first?.id ?? MTCalendar.selfId
                }
            }
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("閉じる") { dismiss() } } }
            .sheet(item: $selectedProposal) { proposal in
                PlanProposalReview(proposal: proposal) {
                    apply(proposal)
                }
            }
        }
    }

    private func proposalButton(_ proposal: Proposal) -> some View {
        Button {
            selectedProposal = proposal
        } label: {
            Label(proposal.title, systemImage: "arrow.triangle.2.circlepath")
        }
    }

    private func apply(_ proposal: Proposal) -> Bool {
        let repo = model.repo
        var undo = ProposalUndo()
        let applied = model.perform("計画を変更しました", undo: { try repo.undoProposal(undo) }) {
            undo = try repo.applyProposal(proposal)
        }
        if applied { savedPlan = (selectedCalendar, undo) }
        return applied
    }
}

private extension PlanIssue.Kind {
    var label: String {
        switch self {
        case .overlap: return "重なり"
        case .duplicate: return "二重登録"
        case .travel: return "移動"
        case .lateRisk: return "遅れ"
        case .deadline: return "期限"
        case .unplanned: return "時間未定"
        case .overload: return "詰め込み"
        case .dependency: return "先に終えるタスク"
        }
    }
}

private struct IssueRow: View {
    @Environment(AppModel.self) private var model
    let issue: PlanIssue
    let events: [EventOccurrence]
    let select: (Proposal) -> Void
    let open: (SheetRoute) -> Void

    var body: some View {
        DisclosureGroup {
            Text(issue.reason).font(.subheadline).foregroundStyle(.secondary)
            ForEach(issue.taskIds, id: \.self) { id in
                if let task = model.tasks.first(where: { $0.id == id }) {
                    Button { open(.task(id)) } label: { Label(task.title, systemImage: "checklist") }
                }
            }
            ForEach(issue.eventIds, id: \.self) { id in
                if let event = events.first(where: { $0.id == id }) {
                    Button { open(.event(id)) } label: {
                        Label("\(event.title)　\(model.hm(event.start))", systemImage: "calendar")
                    }
                }
            }
            ForEach(issue.proposals) { proposal in
                Button { select(proposal) } label: {
                    Label(proposal.title, systemImage: "arrow.right.circle")
                }
            }
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Label(issue.title, systemImage: symbol)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(tint)
                if issue.severity == .alert {
                    Text("要注意").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                }
                if !issue.confident {
                    Text("見込み").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private var symbol: String {
        switch issue.kind {
        case .overlap: return "rectangle.on.rectangle"
        case .duplicate: return "doc.on.doc"
        case .travel: return "tram.fill"
        case .lateRisk: return "clock.badge.exclamationmark"
        case .deadline: return "flag.fill"
        case .unplanned: return "calendar.badge.plus"
        case .overload: return "gauge.with.dots.needle.67percent"
        case .dependency: return "arrow.triangle.branch"
        }
    }

    private var tint: Color { issue.severity == .alert ? .red : issue.severity == .warn ? .orange : .secondary }
}

private struct PlanProposalReview: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let proposal: Proposal
    let apply: () -> Bool

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(proposal.title).font(.headline)
                    Text(proposal.reason).foregroundStyle(.secondary)
                }
                if !proposal.changes.isEmpty {
                    Section("変更する日時") {
                        ForEach(proposal.changes) { change in
                            VStack(alignment: .leading, spacing: 6) {
                                Text(change.title).font(.headline)
                                LabeledContent("変更前", value: schedule(change.before.start, change.before.end))
                                LabeledContent("変更後", value: schedule(change.after.start, change.after.end))
                            }
                        }
                    }
                }
                if !proposal.sessions.isEmpty {
                    Section("追加する作業枠") {
                        ForEach(Array(proposal.sessions.enumerated()), id: \.offset) { _, session in
                            LabeledContent(session.title, value: schedule(session.start, session.end))
                        }
                    }
                }
                if !proposal.warnings.isEmpty {
                    Section("確認事項") {
                        ForEach(Array(proposal.warnings.enumerated()), id: \.offset) { _, message in
                            Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                        }
                    }
                }
            }
            .navigationTitle("変更案の確認")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("キャンセル") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("変更する") { if apply() { dismiss() } }
                        .disabled(proposal.changes.isEmpty && proposal.sessions.isEmpty)
                }
            }
        }
    }

    private func schedule(_ start: EpochMs?, _ end: EpochMs?) -> String {
        guard let start else { return "未割当" }
        let beginning = "\(model.time.dayLabel(start)) \(model.hm(start))"
        guard let end else { return beginning }
        let endLabel = model.time.isSameDay(start, end) ? model.hm(end) : "\(model.time.dayLabel(end)) \(model.hm(end))"
        return "\(beginning)〜\(endLabel)"
    }
}
