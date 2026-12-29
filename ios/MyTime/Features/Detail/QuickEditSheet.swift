import SwiftUI
import MyTimeCore

/// 詳細の画面から、1つの項目だけをその場で直す小さなシート
enum QuickEditKind: String, Identifiable {
    case notes, belongings, place, notify, links
    var id: String { rawValue }
    var title: String {
        switch self {
        case .notes: return "メモ"
        case .belongings: return "持ち物"
        case .place: return "場所と移動"
        case .notify: return "通知"
        case .links: return "リンク"
        }
    }
}

/// 直す相手
enum QuickEditTarget: Hashable {
    /// 予定の回（繰り返しでなければ originalStart は nil）
    case event(id: String, originalStart: EpochMs?, start: EpochMs, end: EpochMs)
    case task(String)
}

struct QuickEditSheet: View {
    var kind: QuickEditKind
    var target: QuickEditTarget
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    @State private var loaded = false
    @State private var initial = ""
    @State private var askScope = false
    @State private var saved = 0

    @State private var notes = ""
    @State private var bring: [BelongingItem] = []
    @State private var pendingName = ""
    @State private var includeWorkplace = true
    @State private var place: PlaceValue?
    @State private var travel: Int?
    @State private var travelHint: String?
    @State private var notifies: [Int] = []
    @State private var links: [EditorView.LinkItem] = []
    @State private var meetingUrl = ""
    @FocusState private var focused: Bool

    // 読み込んだときの相手の情報
    @State private var name = ""
    @State private var spec: SpecTypeId?
    @State private var employerId: String?
    @State private var startAt = Date()
    @State private var isCheck = false
    @State private var history: [PlaceValue] = []

    private var isEvent: Bool { if case .event = target { return true }; return false }
    private var repeats: Bool { if case .event(_, let o, _, _) = target { return o != nil }; return false }

    var body: some View {
        NavigationStack {
            Group { if loaded { editor } else { Color.clear } }
                .navigationTitle(kind.title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("キャンセル") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("保存") {
                            commitPendingName()
                            if signature == initial { dismiss() } else if repeats { focused = false; askScope = true } else { save(onlyThis: false) }
                        }
                        .fontWeight(.semibold)
                        .disabled(!valid)
                        .confirmationDialog("繰り返しの予定です", isPresented: $askScope, titleVisibility: .visible) {
                            Button("この回だけ") { save(onlyThis: true) }
                            Button("すべての回") { save(onlyThis: false) }
                            Button("キャンセル", role: .cancel) {}
                        }
                    }
                }
        }
        .onAppear(perform: load)
        .interactiveDismissDisabled(loaded && signature != initial)
        .sensoryFeedback(.success, trigger: saved)
        .presentationDetents(kind == .place ? [.large] : [.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(28)
        .presentationBackground(Color(.systemGroupedBackground))
    }

    @ViewBuilder
    private var editor: some View {
        switch kind {
        case .notes:
            TextEditor(text: $notes)
                .focused($focused)
                .scrollContentBackground(.hidden)
                .padding(.horizontal, 12).padding(.vertical, 8)
                .card()
                .padding(.horizontal, 16).padding(.bottom, 12)
                .onAppear { focused = true }
        case .belongings:
            Form {
                EditorBelongingsCard(selection: $bring, spec: spec, title: name, employerId: employerId, includeWorkplace: $includeWorkplace,
                                     tint: .brown, pending: $pendingName)
            }
        case .place:
            PlaceTravelScreen(place: $place, travel: $travel, start: startAt, history: history, travelHint: travelHint)
        case .notify:
            NotifyPicker(selection: $notifies, base: isEvent ? "予定の開始" : isCheck ? "確認の時刻" : "開始の時刻")
        case .links:
            linkForm
        }
    }

    private var linkForm: some View {
        Form {
            if isEvent {
                Section("会議") {
                    TextField("会議の URL（https://…）", text: $meetingUrl)
                        .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                        .foregroundStyle(validURL(meetingUrl) ? Color.primary : Color.red)
                }
            }
            Section {
                ForEach($links) { $l in
                    VStack(alignment: .leading, spacing: 6) {
                        TextField("名前（任意）", text: $l.title)
                        TextField("https://", text: $l.url)
                            .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                            .foregroundStyle(validURL(l.url) ? Color.primary : Color.red)
                    }
                }
                .onDelete { links.remove(atOffsets: $0) }
                Button("リンクを追加", systemImage: "plus") { withAnimation(.snappy) { links.append(.init()) } }
            } header: { Text("リンク") } footer: {
                if !valid { Text("https:// から始まる URL を入力してください").foregroundStyle(.red) }
            }
        }
    }

    private func validURL(_ s: String) -> Bool {
        let t = s.trimmingCharacters(in: .whitespaces)
        return t.isEmpty || ((t.hasPrefix("https://") || t.hasPrefix("http://")) && URL(string: t) != nil)
    }
    private var valid: Bool { kind != .links || (validURL(meetingUrl) && links.allSatisfy { validURL($0.url) }) }

    private var signature: String {
        switch kind {
        case .notes: return notes
        case .belongings: return bring.map(\.id).joined(separator: ",") + "|\(includeWorkplace)|" + pendingName.trimmingCharacters(in: .whitespaces)
        case .place: return "\(String(describing: place))|\(travel ?? -1)"
        case .notify: return "\(notifies.sorted())"
        case .links: return meetingUrl + "|" + links.map { "\($0.title)>\($0.url)" }.joined(separator: "|")
        }
    }

    /// 打ちかけの名前も、入れた物として残す
    private func commitPendingName() {
        guard kind == .belongings else { return }
        let n = pendingName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty, !bring.contains(where: { $0.name == n }) else { return }
        bring.append(model.belongingsBook.items.first { $0.name == n && $0.archivedAt == nil } ?? BelongingItem(name: n))
    }

    // MARK: 読み込み

    private func load() {
        guard !loaded else { return }
        let extra: JSONValue?
        switch target {
        case .event(let id, let original, let start, _):
            guard let master = model.events.first(where: { $0.id == id }) else { return }
            let ev = master.applyingOccurrence(original.flatMap { o in master.exceptions.first { $0.originalStart == o } })
            extra = ev.extra
            if !TravelPlan.legs(ev.extra).isEmpty {
                travelHint = "開始前の経路は予定の「出発」で変更できます。"
            } else if ev.startsWithTravel && ev.travelMinutes == nil {
                travelHint = "移動の経路は予定の「詳細スケジュール」で編集できます。"
            }
            name = ev.title; notes = ev.notes; spec = EventLayerScreen.spec(of: ev); employerId = ev.employerId
            startAt = model.time.date(start)
            // 授業は、場所を入れていなければ学校（詳細に見えているものと同じ）
            place = AppleMaps.place(of: ev)
            bring = model.belongingsSelection(source: model.belongingsBook.eventSource(masterID: id, key: original.map { String($0) }))
        case .task(let id):
            guard let t = model.tasks.first(where: { $0.id == id }) else { return }
            extra = t.extra
            name = t.title; notes = t.notes; spec = t.specType; isCheck = t.kind == .check
            startAt = model.time.date(t.checkAt ?? t.plannedStart ?? t.onDay ?? model.now)
            place = TaskLayerScreen.place(t)
            bring = model.belongingsSelection(source: "task:\(id)")
        }
        includeWorkplace = extra?["includeWorkplaceBelongings"]?.boolValue != false
        travel = extra?["travelMinutes"]?.intValue.map(Int.init)
        meetingUrl = extra?["meetingUrl"]?.stringValue ?? ""
        links = (extra?["urls"]?.arrayValue ?? []).compactMap { v in
            v["url"]?.stringValue.map { EditorView.LinkItem(id: v["id"]?.stringValue ?? UUID().uuidString, title: v["title"]?.stringValue ?? "", url: $0) }
        }
        if kind == .links && links.isEmpty { links = [.init()] }
        notifies = chosenNoticeLeads(extra) ?? standardNotifies
        if kind == .place { history = model.settings.placeHistory.compactMap { PlaceValue($0) } }
        initial = signature
        loaded = true
    }

    /// 選んでいないときの通知（入力の画面と同じ：ちょうどと、前もって）
    private var standardNotifies: [Int] {
        var before = isEvent ? model.notifyMinutesBefore : model.notificationPolicy.taskMinutes
        if case .task(let id) = target, let own = model.tasks.first(where: { $0.id == id })?.notifyMinutesBefore { before = own }
        return Array(Set([0, before])).sorted()
    }

    // MARK: 保存

    /// 変えた項目だけ（値を外すときは null）
    private var changes: [String: JSONValue] {
        switch kind {
        case .notes: return [:]
        case .belongings: return ["includeWorkplaceBelongings": .bool(includeWorkplace)]
        case .place: return ["place": place?.json ?? .null, "travelMinutes": travel.map { .number(Double($0)) } ?? .null]
        case .notify: return ["notifies": .array(notifies.sorted().map { .number(Double($0)) })]
        case .links:
            let xs = links.filter { !$0.url.trimmingCharacters(in: .whitespaces).isEmpty }
            let list: JSONValue = xs.isEmpty ? .null : .array(xs.map { .object(["id": .string($0.id), "title": .string($0.title), "url": .string($0.url.trimmingCharacters(in: .whitespaces))]) })
            guard isEvent else { return ["urls": list] }
            let meeting = meetingUrl.trimmingCharacters(in: .whitespaces)
            return ["urls": list, "meetingUrl": meeting.isEmpty ? .null : .string(meeting)]
        }
    }

    /// null の項目は消して重ねる
    private func merged(_ extra: JSONValue?) -> JSONValue? {
        var o = extra?.objectValue ?? [:]
        for (k, v) in changes { o[k] = v.isNull ? nil : v }
        return o.isEmpty && extra == nil ? nil : .object(o)
    }

    private func save(onlyThis: Bool) {
        let ok: Bool
        switch target {
        case .event(let id, let original, let start, let end): ok = saveEvent(id, original, start, end, onlyThis: onlyThis)
        case .task(let id): ok = saveTask(id)
        }
        guard ok else { return }
        if kind == .place, let place {
            let p = place
            // 使った場所を履歴の先頭に
            if p.name != "自宅", model.settings.placeHistory.first.flatMap({ PlaceValue($0) })?.name != p.name {
                model.updateSettings { s in s.placeHistory = [p.json] + s.placeHistory.filter { PlaceValue($0)?.name != p.name } }
            }
        }
        saved += 1
        dismiss()
    }

    private func saveEvent(_ id: String, _ original: EpochMs?, _ start: EpochMs, _ end: EpochMs, onlyThis: Bool) -> Bool {
        guard let before = model.repo.event(id) else { return false }
        let mornings = kind == .place ? model.handPlacedMornings(on: [start]) : []
        let undo: () throws -> Void = { [model] in
            try model.repo.saveEvent(before, isNew: false)
            try model.restoreMornings(mornings)
        }
        let ok = model.perform("\(kind.title)を変えました", undo: undo) {
            try model.repo.store.transaction {
                if onlyThis, let original {
                    if kind == .belongings {
                        try model.repo.editOccurrence(masterId: id, originalStart: original, start: start, end: end, overrides: changes, belongings: bring)
                    } else {
                        try model.repo.editOccurrence(masterId: id, originalStart: original, start: start, end: end, notes: kind == .notes ? notes : nil, overrides: changes)
                    }
                } else {
                    var e = before
                    if kind == .notes { e.notes = notes }
                    e.extra = merged(e.extra)
                    // この回だけの値が残っていると、すべての回を変えてもこの回が変わって見えないので外す
                    if let original { e.exceptions = e.exceptions.map { $0.originalStart == original ? cleared($0) : $0 } }
                    if kind == .belongings { try model.repo.saveEvent(e, isNew: false, belongings: bring) } else { try model.repo.saveEvent(e, isNew: false) }
                }
                // 移動時間が変わったら、まだ始めていない自動の朝を新しい出発に合わせ直す
                if kind == .place { try model.repo.releaseAutoMorning(day: start, time: model.time) }
            }
        }
        // 場所だけ入れて移動時間が空なら、あとから自宅からの時間を入れる
        if ok, kind == .place, !onlyThis, place != nil, travel == nil { model.fillTravel(eventId: id) }
        return ok
    }

    private func cleared(_ x: RecurrenceException) -> RecurrenceException {
        guard x.kind == .override else { return x }
        var x = x
        var raw = x.raw.objectValue ?? [:]
        if kind == .notes { x.notes = nil; raw["notes"] = nil }
        if var over = raw["mcpOverrides"]?.objectValue {
            for k in changes.keys { over[k] = nil }
            if kind == .belongings { over["bring"] = nil; over["belongingIDs"] = nil }
            raw["mcpOverrides"] = over.isEmpty ? nil : .object(over)
        }
        x.raw = .object(raw)
        return x
    }

    private func saveTask(_ id: String) -> Bool {
        guard let before = model.repo.task(id) else { return false }
        var t = before
        if kind == .notes { t.notes = notes }
        t.extra = merged(t.extra)
        if kind == .place { t.location = place?.name }
        if kind == .notify { t.notifyMinutesBefore = notifies.filter { $0 > 0 }.max() ?? (notifies.isEmpty ? nil : 0) }
        return model.perform("\(kind.title)を変えました", undo: { [model] in try model.repo.saveTask(before, isNew: false) }) {
            if kind == .belongings { try model.repo.saveTask(t, isNew: false, belongings: bring) } else { try model.repo.saveTask(t, isNew: false) }
        }
    }
}
