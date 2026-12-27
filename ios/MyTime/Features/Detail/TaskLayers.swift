import SwiftUI
import MyTimeCore

/// タスクの種類の項目（試験の日・学習計画・買い物の一覧など）。1段目と進んだ先の両方で使う
struct TaskSpecPanel: View {
    var task: MTTask
    var spec: SpecTypeId
    @Environment(AppModel.self) private var model

    var body: some View {
        SpecPanel(spec: spec, details: task.extra?["spec"]?["details"]?.objectValue ?? [:], start: nil, end: nil, employerName: nil, task: task) { d in
            var t = task
            var d = d
            // 試験の日を変えたら締切もそろえる
            if spec.isExamLike, let at = d["examAt"] ?? d["mockDate"] ?? d["examDate"] { d["dueAt"] = at }
            t.extra = withSpecDetails(t.extra, d, type: spec)
            _ = model.perform(nil, undo: { try model.repo.saveTask(task, isNew: false) }) { try model.repo.saveTask(t, isNew: false) }
        }
    }
}

/// タスクの詳細の2段目。タスクは写しではなく model から読む（進んだ先でも変更がすぐ見える）
struct TaskLayerScreen: View {
    enum Kind: Hashable { case progress, time, type, place, notes, info }
    var kind: Kind
    var taskId: String
    @Environment(AppModel.self) private var model
    @State private var scrub: Double?
    @State private var step = 0

    var body: some View {
        Group {
            if let task = model.tasks.first(where: { $0.id == taskId }) {
                // 作業中の時間だけ、毎秒書き換える
                TimelineView(.periodic(from: .now, by: kind == .time && task.status == .running ? 1 : 60)) { ctx in
                    List { content(task, now: model.time.ms(ctx.date)) }
                }
                .navigationTitle(title(task))
            } else {
                ContentUnavailableView("タスクが見つかりません", systemImage: "questionmark.circle")
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .sensoryFeedback(.selection, trigger: step)
    }

    private func title(_ t: MTTask) -> String {
        switch kind {
        case .progress: return "進み具合"
        case .time: return "時間"
        case .type: return t.specType.flatMap { SPEC_BY_ID[$0]?.name } ?? "詳しい情報"
        case .place: return "場所"
        case .notes: return "メモ"
        case .info: return "そのほか"
        }
    }

    @ViewBuilder
    private func content(_ task: MTTask, now: EpochMs) -> some View {
        switch kind {
        case .progress: progress(task)
        case .time: time(task, now: now)
        case .type: if let spec = task.specType { TaskSpecPanel(task: task, spec: spec) }
        case .place:
            if let p = Self.place(task) {
                Section {
                    PlaceMapPreview(place: p, height: 220, subline: task.travelMinutes.flatMap { m in m <= 0 ? nil : task.plannedStart.map { "\(model.hm($0 - EpochMs(m) * MINUTE))に出発・移動\(durationLabel(m))" } })
                        .listRowInsets(EdgeInsets())
                }
            }
        case .notes: Section { Text(task.notes).textSelection(.enabled) }
        case .info: info(task)
        }
    }

    // MARK: 1段目と共通の読み取り

    static func place(_ task: MTTask) -> PlaceValue? {
        PlaceValue(task.extra?["place"]) ?? task.location.flatMap { $0.isEmpty ? nil : PlaceValue(name: $0) }
    }

    static func hasInfo(_ t: MTTask) -> Bool {
        !(t.category ?? "").isEmpty || t.extra?["alarm"]?.boolValue == true || !(t.extra?["notifies"]?.arrayValue ?? []).isEmpty || !(t.extra?["urls"]?.arrayValue ?? []).isEmpty
    }

    struct TimeSummary { var title: String; var symbol: String; var tint: Color; var value: String; var late = false }

    /// 時間のうち、いま見たいもの1つ：締切 → 終わる見込み → 作業した時間 → 見積
    @MainActor
    static func timeSummary(_ t: MTTask, now: EpochMs, model: AppModel) -> TimeSummary? {
        if let d = t.deadline, !t.isDone {
            let left = Int((d - now) / MINUTE)
            return TimeSummary(title: "締切", symbol: "flag.fill", tint: .orange, value: left > 0 ? "あと\(lateText(left))" : "\(lateText(max(1, -left)))超過", late: left <= 0)
        }
        guard t.kind == .do else { return nil }
        if t.status == .running, case .estimate(let at) = estimateEnd(t, subtasks: model.subtasks(of: t.id), now: now) {
            return TimeSummary(title: "終わる見込み", symbol: "flag.checkered", tint: .blue, value: model.hm(at))
        }
        if t.status != .notStarted { return TimeSummary(title: "作業した時間", symbol: "timer", tint: .green, value: formatDuration(workedMs(t, at: now))) }
        // 予定の長さと同じ見積は、見出しの時刻で分かるので出さない
        let planned = t.plannedStart.flatMap { s in t.plannedEnd.map { Int(($0 - s) / MINUTE) } }
        if let m = t.estimateMinutes, m != planned { return TimeSummary(title: "見積", symbol: "hourglass", tint: .teal, value: durationLabel(m)) }
        return nil
    }

    // MARK: 進み具合

    @ViewBuilder
    private func progress(_ task: MTTask) -> some View {
        let value = scrub ?? actualProgress(task, subtasks: model.subtasks(of: task.id)).value ?? 0
        let ideal = idealProgress(task, now: model.now)
        Section {
            LayerHero(value: "\(Int((value * 100).rounded()))%", caption: ideal.map { "予定どおりなら いま\(Int(($0 * 100).rounded()))%" } ?? "なぞって記録", tint: .green)
                .animation(.snappy, value: value)
        }
        .listRowBackground(Color.clear)
        Section {
            Slider(value: Binding(get: { value }, set: { scrub = $0; if Int($0 * 20) != step { step = Int($0 * 20) } }), in: 0...1, step: 0.05) { editing in
                guard !editing, let v = scrub else { return }
                model.perform("実績を\(Int((v * 100).rounded()))%にしました", undo: { try model.repo.saveTask(task, isNew: false) }) { try model.repo.recordProgress(task.id, value: v) }
                scrub = nil
            }
            .tint(.green)
            .accessibilityLabel("実績")
            if value >= 1 && scrub == nil && task.status != .done {
                Button("完了にする", systemImage: "checkmark.seal.fill") {
                    model.perform("完了しました", undo: { try model.repo.saveTask(task, isNew: false) }) { try model.repo.completeFromProgress(task.id) }
                }
            }
        }
    }

    // MARK: 時間

    @ViewBuilder
    private func time(_ task: MTTask, now: EpochMs) -> some View {
        Section("予定") {
            if let s = task.plannedStart, let e = task.plannedEnd { LabeledContent("時刻", value: "\(model.time.dayLabel(s)) \(model.hm(s))〜\(model.hm(e))") }
            if let m = task.estimateMinutes { LabeledContent("見積", value: durationLabel(m)) }
            if let d = task.deadline { LabeledContent("締切", value: "\(model.time.dayLabel(d)) \(model.hm(d))") }
        }
        if task.kind == .do && task.status != .notStarted {
            Section("実績") {
                LabeledContent("作業した時間", value: formatDuration(workedMs(task, at: now)))
                if let s = task.actualStart { LabeledContent("始めた時刻", value: "\(model.time.dayLabel(s)) \(model.hm(s))") }
                if let e = task.actualEnd { LabeledContent("終えた時刻", value: "\(model.time.dayLabel(e)) \(model.hm(e))") }
                if task.status == .running {
                    switch estimateEnd(task, subtasks: model.subtasks(of: task.id), now: now) {
                    case .estimate(let at): LabeledContent("終わる見込み", value: model.hm(at))
                    case .unavailable(let why): LabeledContent("終わる見込み", value: why)
                    }
                }
            }
        }
    }

    // MARK: そのほか

    @ViewBuilder
    private func info(_ task: MTTask) -> some View {
        let notifies = task.extra?["notifies"]?.arrayValue ?? []
        if !(task.category ?? "").isEmpty || !notifies.isEmpty || task.extra?["alarm"]?.boolValue == true {
            Section {
                if let c = task.category, !c.isEmpty { LabeledContent("カテゴリー", value: c) }
                if task.extra?["alarm"]?.boolValue == true { LabeledContent("アラーム", value: "開始の時刻に鳴らす") }
                if !notifies.isEmpty { LabeledContent("通知", value: notifies.compactMap { $0.intValue.map { NotifyPicker.label(Int($0)) } }.joined(separator: "・")) }
            }
        }
        let urls = task.extra?["urls"]?.arrayValue ?? []
        if !urls.isEmpty {
            Section("リンク") {
                ForEach(Array(urls.enumerated()), id: \.offset) { _, l in
                    if let s = l["url"]?.stringValue, let u = URL(string: s) {
                        Link(destination: u) { Label(l["title"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 } ?? (u.host() ?? s), systemImage: "link") }
                    }
                }
            }
        }
    }
}
