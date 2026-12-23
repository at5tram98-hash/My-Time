import SwiftUI
import MyTimeCore

/// 予定の詳細の2段目。1段目（EventDetailView）は1行に1つの値だけを出し、押すとここの画面で詳しく見る・変える。
/// 進んだ先でも変更がすぐ見えるよう、予定は渡された写しではなく model から読む。
struct EventLayerScreen: View {
    enum Kind: Hashable { case departure, type, place, prep, recurrence, notes, info }

    var kind: Kind
    var masterId: String
    var originalStart: EpochMs?
    var start: EpochMs
    var end: EpochMs
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @State private var prepTitle = ""
    @FocusState private var prepFocused: Bool

    var body: some View {
        List {
            if let ev = model.events.first(where: { $0.id == masterId }) {
                let shown = ev.applyingOccurrence(originalStart.flatMap { s in ev.exceptions.first { $0.originalStart == s } })
                switch kind {
                case .departure: departure(shown)
                case .type: type(ev)
                // 移動の段取りは「出発」の先に。出発の無い終日の予定だけ、ここに出す
                case .place: EventMapCard(event: shown, start: start, travel: shown.allDay)
                case .prep: prep(ev)
                case .recurrence: recurrence(ev)
                case .notes: Section { Text(shown.notes).textSelection(.enabled) }
                case .info: info(shown)
                }
            } else {
                ContentUnavailableView("予定が見つかりません", systemImage: "calendar.badge.exclamationmark")
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { if kind == .prep && EventLayerScreen.prepTasks(masterId, model: model).isEmpty { prepFocused = true } }
    }

    private var title: String {
        switch kind {
        case .departure: return "出発"
        case .type:
            guard let ev = model.events.first(where: { $0.id == masterId }), let s = Self.spec(of: ev) else { return "詳しい情報" }
            return SPEC_BY_ID[s]?.name ?? "詳しい情報"
        case .place: return "場所"
        case .prep: return "準備"
        case .recurrence: return "繰り返し"
        case .notes: return "メモ"
        case .info: return "そのほか"
        }
    }

    // MARK: 1段目と共通の読み取り

    static func spec(of ev: MTEvent) -> SpecTypeId? { ev.specType ?? (ev.classInfo != nil ? .class : nil) }

    /// 種類の項目（授業の取り込みで種類がないときは、教室を授業の情報から補う）
    static func specDetails(_ ev: MTEvent) -> [String: JSONValue] {
        var d = ev.extra?["spec"]?["details"]?.objectValue ?? [:]
        if d["room"] == nil, let r = ev.classInfo?["room"] { d["room"] = r }
        return d
    }

    static func prepTasks(_ masterId: String, model: AppModel) -> [MTTask] {
        model.tasks.filter { $0.sourceEventId == masterId && !$0.isCancelled }.sorted { (taskAnchor($0) ?? .max) < (taskAnchor($1) ?? .max) }
    }

    static func recurrenceText(_ r: RecurrenceRule, model: AppModel, until: Bool = true) -> String {
        let unit = r.freq == .daily ? "日" : r.freq == .weekly ? "週" : "か月"
        var s = r.interval == 1 ? "毎\(unit == "か月" ? "月" : unit)" : "\(r.interval)\(unit)ごと"
        if let w = r.byWeekday, !w.isEmpty { s += "（" + w.sorted().map { DomainTime.weekdayJa[$0] }.joined(separator: "・") + "）" }
        if until, let u = r.until { s += "・\(model.time.dayLabel(u))まで" }
        return s
    }

    /// 「そのほか」に出すものがあるか（通知・リンク・勤務先・取り込み元・自分で作った種類）
    static func infoCount(_ ev: MTEvent, model: AppModel) -> Int {
        var n = 0
        if !(ev.extra?["urls"]?.arrayValue ?? []).isEmpty { n += 1 }
        if !(ev.extra?["notifies"]?.arrayValue ?? []).isEmpty { n += 1 }
        if spec(of: ev) != .shift, model.employer(ev.employerId) != nil { n += 1 }
        if ev.extra?["timeTree"] != nil { n += 1 }
        if model.studioType(ev.extra?["studio"]?["typeId"]?.stringValue) != nil { n += 1 }
        return n
    }

    private var occurrence: EventOccurrence? {
        model.visibleEvents(from: start - 1, to: end + 1, includeStruck: true).first { $0.masterId == masterId && $0.start == start }
    }

    // MARK: 出発

    @ViewBuilder
    private func departure(_ ev: MTEvent) -> some View {
        let _ = model.departureRevision
        if let occ = occurrence {
            DepartureSection(occurrence: occ, leave: Departure.leave(for: occ),
                             continues: Departure.isClass(occ.event) && Departure.continuesClass(occ))
        }
        if AppleMaps.place(of: ev) != nil {
            Section("移動の段取り") { TravelPlanSummary(event: ev, start: start) }
        }
    }

    // MARK: 種類（授業・試験など）

    @ViewBuilder
    private func type(_ ev: MTEvent) -> some View {
        if let occ = occurrence, Departure.isClass(occ.event) { ClassQuizSection(occurrence: occ) }
        if let spec = Self.spec(of: ev) {
            SpecPanel(spec: spec, details: Self.specDetails(ev), start: start, end: end,
                      employerName: model.employer(ev.employerId)?.name, task: nil) { d in
                var e = ev
                e.extra = withSpecDetails(e.extra, d, type: spec)
                _ = model.perform(nil, undo: { try model.repo.saveEvent(ev, isNew: false) }) { try model.repo.saveEvent(e, isNew: false) }
            }
        }
    }

    // MARK: 準備

    @ViewBuilder
    private func prep(_ ev: MTEvent) -> some View {
        let list = Self.prepTasks(masterId, model: model)
        Section {
            ForEach(list, id: \.id) { t in
                HStack(spacing: 12) {
                    // 丸を押すと完了、名前を押すとそのタスク（純正リマインダーと同じ）
                    Button { withAnimation(.snappy) { togglePrep(t) } } label: {
                        Image(systemName: t.isDone ? "checkmark.circle.fill" : "circle").font(.title3)
                            .foregroundStyle(t.isDone ? .green : .secondary)
                            .contentTransition(.symbolEffect(.replace))
                    }
                    .buttonStyle(.plain)
                    Button { router.open(.task(t.id)) } label: {
                        HStack {
                            Text(t.title).strikethrough(t.isDone).foregroundStyle(t.isDone ? .secondary : .primary).lineLimit(2)
                            Spacer()
                            if let s = t.plannedStart { Text("\(model.time.dayLabel(s)) \(model.hm(s))").font(.caption).foregroundStyle(.secondary).monospacedDigit() }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            // この予定の準備を書き足す（予定の日のタスクになる。続けて入力できる）
            if end > model.now {
                HStack(spacing: 12) {
                    Image(systemName: "plus.circle.fill").font(.title3).foregroundStyle(Color.accentColor)
                    TextField("準備を追加（例：資料を印刷）", text: $prepTitle)
                        .focused($prepFocused).submitLabel(.done).onSubmit { addPrep(ev) }
                }
            } else if list.isEmpty {
                Text("準備はありません").foregroundStyle(.secondary)
            }
        } footer: { Text("予定の日のタスクになります。") }
    }

    /// 準備のタスクを完了にする・戻す（振ると取り消せる）
    private func togglePrep(_ t: MTTask) {
        if t.isDone {
            model.perform("未完了に戻しました", undo: { try model.repo.saveTask(t, isNew: false) }) { try model.repo.taskAction(t.id, .undoFinish) }
        } else {
            model.perform("「\(t.title)」を完了しました", undo: { try model.repo.saveTask(t, isNew: false) }) {
                if t.status == .notStarted { try model.repo.taskAction(t.id, .start) }
                try model.repo.taskAction(t.id, .finish)
            }
        }
    }

    private func addPrep(_ ev: MTEvent) {
        let title = prepTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        var t = MTTask.make(title: title, now: model.now, id: model.repo.newId())
        t.sourceEventId = ev.id
        // その予定の日に入れる（今日より前にはしない）
        t.extra = .object(["onDay": .number(Double(model.time.startOfDay(max(start, model.now))))])
        let id = t.id
        if model.perform("準備を追加しました", undo: { try model.repo.deleteTask(id) }, { try model.repo.saveTask(t, isNew: true) }) {
            prepTitle = ""
            prepFocused = true
        }
    }

    // MARK: 繰り返し

    @ViewBuilder
    private func recurrence(_ ev: MTEvent) -> some View {
        if let r = ev.recurrence {
            Section { LabeledContent("繰り返し", value: Self.recurrenceText(r, model: model)) }
            // この後の回（中止した回は除く）。押すとその回を開く
            let upcoming = model.visibleEvents(from: max(model.now, start + 1), to: model.time.addDays(max(model.now, start), 180))
                .filter { $0.masterId == ev.id && $0.start > start && !$0.isStruck }.prefix(12)
            Section("この後の回") {
                if upcoming.isEmpty { Text("この後の回はありません").foregroundStyle(.secondary) }
                ForEach(Array(upcoming)) { o in
                    Button { router.open(.event(o.id)) } label: {
                        HStack {
                            Text(model.time.dayLabel(o.start)).foregroundStyle(.primary)
                            Spacer()
                            Text(ev.allDay ? "終日" : "\(model.hm(o.start))〜\(model.hm(o.end))").foregroundStyle(.secondary).monospacedDigit()
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: そのほか

    @ViewBuilder
    private func info(_ ev: MTEvent) -> some View {
        let urls = ev.extra?["urls"]?.arrayValue ?? []
        if !urls.isEmpty {
            Section("リンク") {
                ForEach(Array(urls.enumerated()), id: \.offset) { _, l in
                    if let s = l["url"]?.stringValue, let u = URL(string: s) {
                        Link(destination: u) {
                            LabeledContent(l["title"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 } ?? "リンク") {
                                Text(u.host() ?? s).foregroundStyle(Color.accentColor).lineLimit(1)
                            }
                        }
                    }
                }
            }
        }
        let notifies = ev.extra?["notifies"]?.arrayValue ?? []
        let emp = Self.spec(of: ev) == .shift ? nil : model.employer(ev.employerId)
        if !notifies.isEmpty || emp != nil {
            Section {
                if !notifies.isEmpty {
                    LabeledContent("通知", value: notifies.compactMap { $0.intValue.map { NotifyPicker.label(Int($0)) } }.joined(separator: "・"))
                }
                if let emp { LabeledContent("勤務先", value: emp.name) }
            }
        }
        if let st = model.studioType(ev.extra?["studio"]?["typeId"]?.stringValue) {
            let rows = studioInfoRows(st, values: ev.extra?["studio"]?["values"]?.objectValue ?? [:], time: model.time, hm: model.hm)
            if !rows.isEmpty {
                Section {
                    ForEach(Array(rows.enumerated()), id: \.offset) { _, r in LabeledContent(r.0, value: r.1) }
                } header: { Label(st.name, systemImage: IconMap.symbol(st.icon)).foregroundStyle(Color(hex: st.color)) }
            }
        }
        if let source = ev.extra?["timeTree"] {
            Section("TimeTree") {
                if let name = source["calendarName"]?.stringValue, !name.isEmpty { LabeledContent("元のカレンダー", value: name) }
                let participants = source["participants"]?.arrayValue?.compactMap(\.stringValue) ?? []
                if !participants.isEmpty { LabeledContent("参加者", value: participants.joined(separator: "、")) }
                if let label = source["label"]?["name"]?.stringValue ?? source["label"]?.stringValue { LabeledContent("ラベル", value: label) }
            }
        }
    }
}

extension SpecPanel {
    /// 1段目の1行に出す、その種類でいちばん大事な値
    @MainActor
    static func headline(_ spec: SpecTypeId, details d: [String: JSONValue], fallback: EpochMs? = nil, model: AppModel) -> String? {
        func text(_ k: String) -> String? { d[k]?.stringValue.flatMap { $0.isEmpty ? nil : $0 } }
        func days(_ at: EpochMs) -> String {
            let n = Int((model.time.startOfDay(at) - model.time.startOfDay(model.now)) / DAY)
            return n > 1 ? "あと\(n)日" : n == 1 ? "明日" : n == 0 ? "今日" : "終了"
        }
        switch spec {
        case .class: return text("room").map(compactRoom)
        case .exam, .language, .certification:
            return (d["examAt"]?.intValue ?? d["mockDate"]?.intValue ?? d["examDate"]?.intValue ?? fallback).map(days)
        case .assignment, .report: return (d["dueAt"]?.intValue ?? fallback).map(days)
        case .payday: return d["actualAmount"]?.doubleValue.map { yen(Int($0)) }
        case .morning: return "見込み \(model.morning.estimate().minutes)分"
        default: return nil
        }
    }

    /// その場で押して使う一覧（買い物・手順など）があるか。あるときは1段目に出したままにする
    static func hasChecklist(_ spec: SpecTypeId, details d: [String: JSONValue]) -> Bool {
        (SPEC_BY_ID[spec]?.fields ?? []).contains { $0.kind == .checklist && !["bring", "packing"].contains($0.key) && !(d[$0.key]?.arrayValue ?? []).isEmpty }
    }

    /// 進んだ先に見るものがあるか（空の画面へ進ませない）
    static func hasContent(_ spec: SpecTypeId, details d: [String: JSONValue]) -> Bool {
        switch spec {
        case .class, .exam, .language, .certification, .assignment, .report, .payday, .cleaning, .morning, .shift: return true
        default: return d.contains { k, v in
            !["bring", "packing"].contains(k) && !(v.stringValue?.isEmpty ?? false) && !(v.arrayValue?.isEmpty ?? false)
        }
        }
    }
}
