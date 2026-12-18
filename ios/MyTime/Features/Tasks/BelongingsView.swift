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

/// 持ち物センターの1つのまとまり（毎日・予定ごと・タスクごと・今回だけ）
struct BelongingSourceGroup: Identifiable {
    var id: String
    var title: String
    var subtitle: String?
    var symbol: String
    var tint: Color
    var at: EpochMs?
    var items: [BelongingDisplayItem]
    var isOnce = false
    var done: Int { items.filter(\.done).count }
}

extension AppModel {
    /// 持ち物を「どこで使うか」ごとに分ける。授業・勤務先のいつもの物は、その予定のまとまりに入れる。
    /// 同じ物は最初のまとまりにだけ出す（2回確認させない）
    func belongingsGroups(for context: BelongingsCheckContext) -> [BelongingSourceGroup] {
        let items = belongingsItems(for: context)
        let byID = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let book = belongingsBook
        let d0 = time.startOfDay(context.at)
        let occurrences = expandAll(events, from: d0, to: time.addDays(d0, 2), time: time)
        struct Draft { var id: String; var title: String; var subtitle: String?; var symbol: String; var tint: Color; var at: EpochMs?; var keys: [String]; var once = false }
        var drafts: [Draft] = []
        for source in belongingsSources(for: context) {
            let key = source.key
            if key == "everyday" {
                drafts.append(Draft(id: key, title: "毎日の持ち物", subtitle: "いつも持って出る物", symbol: "house.fill", tint: .orange, at: nil, keys: [key]))
            } else if key.hasPrefix("event:") || key.hasPrefix("occurrence:") {
                let master = key.split(separator: ":").dropFirst().first.map(String.init) ?? ""
                let o = occurrences.filter { $0.masterId == master }.min { abs($0.start - context.at) < abs($1.start - context.at) }
                let spec = o?.event.specType
                let kind = spec == .class ? "授業" : (spec == .shift || o?.event.employerId != nil) ? "勤務" : nil
                let sub = o.map { "\(hm($0.start))〜\(hm($0.end))" + (kind.map { "・\($0)" } ?? "") + (($0.event.placeName ?? "").isEmpty ? "" : "・\($0.event.placeName ?? "")") }
                drafts.append(Draft(id: key, title: source.title, subtitle: sub,
                                    symbol: spec.flatMap { SPEC_BY_ID[$0]?.symbol } ?? "calendar",
                                    tint: o.map { Color(hex: eventColor($0.event)) } ?? .blue, at: o?.start, keys: [key]))
            } else if key.hasPrefix("workplace:") || key.hasPrefix("class:") {
                if let last = drafts.indices.last, drafts[last].id.hasPrefix("event:") || drafts[last].id.hasPrefix("occurrence:") {
                    drafts[last].keys.append(key)
                } else {
                    drafts.append(Draft(id: key, title: source.title, subtitle: nil, symbol: key.hasPrefix("class:") ? "graduationcap.fill" : "briefcase.fill",
                                        tint: .purple, at: nil, keys: [key]))
                }
            } else if key.hasPrefix("task:") {
                let t = tasks.first { "task:\($0.id)" == key }
                let at = t.flatMap { $0.checkAt ?? $0.plannedStart }
                drafts.append(Draft(id: key, title: source.title, subtitle: at.map { "\(hm($0))・タスク" } ?? "タスク",
                                    symbol: "checklist", tint: .teal, at: at, keys: [key]))
            } else if key.hasPrefix("once:") {
                drafts.append(Draft(id: key, title: "今回だけ", subtitle: "この日だけ持っていく物", symbol: "sparkles", tint: .pink, at: nil, keys: [key], once: true))
            }
        }
        var shown = Set<String>()
        return drafts.compactMap { d in
            let list = book.combinedIDs(sources: d.keys).filter { byID[$0] != nil && shown.insert($0).inserted }.compactMap { byID[$0] }
            if list.isEmpty && !d.once { return nil }
            return BelongingSourceGroup(id: d.id, title: d.title, subtitle: d.subtitle, symbol: d.symbol, tint: d.tint, at: d.at, items: list, isOnce: d.once)
        }
    }
}

/// 持ち物センター：その日の持ち物を「どこで使うか」（毎日・授業や予定ごと・今回だけ）に分けて、押すだけで確認する
struct BelongingsView: View {
    @Environment(\.myTimeBeta) private var beta
    var checkContext: BelongingsCheckContext? = nil
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var selectedContext: BelongingsCheckContext?
    @State private var dateDraft = Date()
    @State private var pickingDate = false
    @State private var lastChange: CheckChange?
    @State private var confirmReset = false
    @State private var historyShown = false
    @State private var catalog = false
    @State private var everyday = false
    @State private var managing = false
    @State private var onceName = ""
    @FocusState private var onceFocused: Bool
    @State private var feedback = 0
    @State private var celebrate = 0
    /// 今日・明日・日付を指定
    @State private var which = "today"
    @Namespace private var whichNS

    private struct CheckChange {
        let id: String
        let name: String
        let wasChecked: Bool
        let updatedAt: EpochMs
        let context: BelongingsCheckContext
    }

    private var dateForCheck: EpochMs {
        if which == "tomorrow" { return model.time.addDays(model.now, 1) }
        if which == "date", let selectedContext { return selectedContext.at }
        return model.now
    }

    private var context: BelongingsCheckContext {
        if let checkContext { return checkContext }
        if which == "date", let selectedContext { return selectedContext }
        return model.belongingsContext(for: dateForCheck)
    }

    var body: some View {
        if beta {
            BetaBelongingsCenter(checkContext: checkContext)
                .onAppear { _ = model.ensureBelongingsCatalog() }
        } else {
            original
        }
    }

    private var original: some View {
        let context = context
        let groups = model.belongingsGroups(for: context)
        let all = groups.flatMap(\.items)
        let checked = all.filter(\.done).count
        let check = model.belongingsBook.checks[context.id]
        let completed = check?.isComplete(for: Set(all.map(\.id))) == true
        return List {
            Section {
                hero(total: all.count, checked: checked, completedAt: completed ? check?.completedAt : nil, groups: groups)
                    .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                    .listRowBackground(Color.clear)
            } header: {
                if checkContext == nil { whichPicker.textCase(nil).padding(.horizontal, -16) }
            }
            if let lastChange, lastChange.context == context,
               model.belongingsBook.checks[context.id]?.updatedAt == lastChange.updatedAt {
              Section {
                    Button {
                        if model.checkBelongings([lastChange.id], on: lastChange.wasChecked, context: context,
                                                 expectedUpdatedAt: lastChange.updatedAt, autoComplete: true) {
                            self.lastChange = nil
                            feedback += 1
                        }
                    } label: {
                        Label("「\(lastChange.name)」を元に戻す", systemImage: "arrow.uturn.backward")
                            .font(.subheadline.weight(.semibold))
                    }
                    .accessibilityIdentifier("belongings.undo")
              }
            }

            if all.isEmpty {
                Section {
                    VStack(spacing: 10) {
                        Image(systemName: "bag").font(.system(size: 34, weight: .semibold)).foregroundStyle(.brown.opacity(0.6))
                        Text("この日の持ち物はまだありません").font(.headline)
                        Text("毎日の持ち物を決めるか、授業や予定に持ち物を入れると、ここに集まります。")
                            .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                        Button("毎日の持ち物を決める") { everyday = true }
                            .buttonStyle(.bordered).tint(.brown).padding(.top, 4)
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 18)
                }
            }

            ForEach(groups) { group in
                if !group.items.isEmpty || !all.isEmpty || group.isOnce {
                    Section {
                        groupHeaderButton(group, context: context)
                            .listRowSeparator(.hidden)
                        let ordered = group.items.filter { !$0.done } + group.items.filter(\.done)
                        ForEach(ordered) { item in
                            itemRow(item, in: group)
                                .swipeActions(edge: .trailing) {
                                    if group.isOnce {
                                        Button("外す", systemImage: "minus.circle", role: .destructive) { _ = model.removeOnceBelonging(item.id, context: context) }
                                    }
                                }
                        }
                        if group.isOnce { addOnceRow }
                    }
                }
            }

            // 管理（いつもの物・一覧・履歴）
            Section {
                manageRow("いつもの持ち物", detail: "毎日・勤務先・授業", symbol: "arrow.triangle.2.circlepath", tint: .orange) { managing = true }
                manageRow("持ち物の一覧", detail: "名前・分類を直す", symbol: "bag.fill", tint: .brown) { catalog = true }
                if !model.belongingsBook.checks.isEmpty {
                    manageRow("確認の履歴", detail: nil, symbol: "clock.arrow.circlepath", tint: .gray) { historyShown = true }
                }
                manageRow("持ち物リストを作る", detail: "旅行など", symbol: "plus", tint: .blue) {
                    router.open(.editor(EditorSeed(kind: .task, spec: .belongings)))
                }
            } header: {
                Text("持ち物の管理")
            } footer: {
                Text("押すと確認・もう一度押すと戻ります。右へなぞっても確認できます。")
            }
        }
        .listSectionSpacing(.compact)
        .scrollDismissesKeyboard(.interactively)
        .accessibilityIdentifier("belongings.center")
        .navigationTitle(checkContext?.title ?? "持ち物センター")
        .toolbar {
            if checkContext == nil {
                ToolbarItem(placement: .primaryAction) {
                    Button("日付を指定", systemImage: "calendar") {
                        dateDraft = model.time.date(dateForCheck)
                        pickingDate = true
                    }.labelStyle(.iconOnly)
                }
            }
        }
        .sheet(isPresented: $catalog) { NavigationStack { BelongingsCatalogView().toolbar { ToolbarItem(placement: .confirmationAction) { Button("完了") { catalog = false } } } }.environment(model) }
        .sheet(isPresented: $everyday) { EverydayBringEditor().environment(model) }
        .navigationDestination(isPresented: $managing) { BetaBelongingsSettings() }
        .sheet(isPresented: $pickingDate) {
            NavigationStack {
                DatePicker("確認する日", selection: $dateDraft, displayedComponents: .date)
                    .datePickerStyle(.graphical)
                    .environment(\.timeZone, model.time.calendar.timeZone)
                    .padding()
                    .navigationTitle("確認する日")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("キャンセル") { pickingDate = false } }
                        ToolbarItem(placement: .confirmationAction) {
                            Button("表示") {
                                let at = model.time.ms(dateDraft)
                                if model.time.isSameDay(at, model.now) { which = "today"; selectedContext = nil }
                                else if model.time.isSameDay(at, model.time.addDays(model.now, 1)) { which = "tomorrow"; selectedContext = nil }
                                else { selectedContext = model.belongingsContext(for: at); which = "date" }
                                pickingDate = false
                            }
                        }
                    }
            }
            .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $historyShown) {
            NavigationStack {
                BelongingsHistoryView()
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完了") { historyShown = false } } }
            }
        }
        .confirmationDialog("この日の確認をやり直しますか？", isPresented: $confirmReset) {
            Button("すべて未確認にする", role: .destructive) {
                if model.checkBelongings(all.map(\.id), on: false, context: context) { lastChange = nil; feedback += 1 }
            }
        }
        .onChange(of: context.id) { _, _ in
            lastChange = nil
            confirmReset = false
        }
        .onAppear { _ = model.ensureBelongingsCatalog() }
        .sensoryFeedback(.selection, trigger: feedback)
        .sensoryFeedback(.success, trigger: celebrate)
        .animation(reduceMotion ? nil : Motion.pop, value: checked)
        .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: which)
    }

    // MARK: 上の大きなカード

    /// 輪で進み具合・あと何個・次に使う予定。まとめて確認のボタンもここ
    private func hero(total: Int, checked: Int, completedAt: EpochMs?, groups: [BelongingSourceGroup]) -> some View {
        let ratio = total == 0 ? 0 : Double(checked) / Double(total)
        let left = total - checked
        let done = left == 0 && total > 0
        let next = groups.filter { $0.at.map { $0 >= model.now - 30 * MINUTE } ?? false && $0.items.contains { !$0.done } }.min { ($0.at ?? 0) < ($1.at ?? 0) }
        return VStack(spacing: 14) {
            HStack(spacing: 16) {
                ZStack {
                    Circle().stroke(Color.brown.opacity(0.16), lineWidth: 7)
                    Circle().trim(from: 0, to: ratio)
                        .stroke((done ? Color.green : Color.brown).gradient, style: StrokeStyle(lineWidth: 7, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    if done {
                        Image(systemName: "checkmark").font(.title2.weight(.bold)).foregroundStyle(.green)
                            .transition(.scale(scale: 0.3).combined(with: .opacity))
                            .symbolEffect(.bounce, value: celebrate)
                    } else {
                        HStack(alignment: .firstTextBaseline, spacing: 1) {
                            Text("\(checked)").font(.title3.weight(.bold)).monospacedDigit().contentTransition(.numericText())
                            Text("/\(total)").font(.caption.weight(.semibold)).foregroundStyle(.secondary).monospacedDigit()
                        }
                        .lineLimit(1).minimumScaleFactor(0.7).padding(.horizontal, 6)
                    }
                }
                .frame(width: 64, height: 64)
                .animation(reduceMotion ? nil : .spring(response: 0.5, dampingFraction: 0.75), value: ratio)
                VStack(alignment: .leading, spacing: 4) {
                    Text(headline).font(.title3.weight(.bold)).lineLimit(1)
                    Text(done ? "すべてそろいました" : total == 0 ? "持ち物はありません" : "あと\(left)個")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(done ? Color.green : Color.secondary)
                        .contentTransition(.numericText())
                    if let completedAt {
                        Label("\(model.hm(completedAt))に確認完了", systemImage: "clock")
                            .font(.caption).foregroundStyle(.secondary)
                    } else if let next, let at = next.at {
                        Label("次：\(next.title) \(model.hm(at))", systemImage: "arrow.right.circle.fill")
                            .font(.caption.weight(.medium)).foregroundStyle(next.tint).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            if left > 0 && total > 1 {
                Button {
                    if model.checkAllBelongings(context) { lastChange = nil; feedback += 1; celebrate += 1 }
                } label: {
                    Label("すべて確認（\(left)個）", systemImage: "checkmark")
                        .font(.subheadline.weight(.bold)).foregroundStyle(.white)
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent).tint(.brown).buttonBorderShape(.capsule)
                .accessibilityIdentifier("belongings.checkAll")
            } else if done {
                HStack {
                    Label("出発の準備OK", systemImage: "checkmark.seal.fill").font(.subheadline.weight(.semibold)).foregroundStyle(.green)
                    Spacer()
                    Button("やり直す") { confirmReset = true }.font(.subheadline).buttonStyle(.borderless)
                }
                .onAppear {
                    if completedAt == nil, model.completeBelongings(context) { celebrate += 1 }
                }
            }
        }
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private var headline: String {
        // 予定・朝ごとの確認では、上の題名と同じ名前をくり返さない
        if checkContext != nil { return "出かける前に確認" }
        switch which {
        case "tomorrow": return "明日の持ち物"
        case "date": return model.time.dayLabel(context.at) + "の持ち物"
        default: return "今日の持ち物"
        }
    }

    /// 今日・明日（日付は右上のカレンダーから）
    private var whichPicker: some View {
        HStack(spacing: 6) {
            ForEach([("today", "今日", "sun.max"), ("tomorrow", "明日", "sunrise")] + (which == "date" ? [("date", model.time.dayLabel(context.at), "calendar")] : []), id: \.0) { key, title, symbol in
                let on = which == key
                Button {
                    if key != "date" { selectedContext = nil }
                    which = key
                } label: {
                    Label(title, systemImage: symbol)
                        .font(.subheadline.weight(on ? .semibold : .regular))
                        .foregroundStyle(on ? Color.primary : Color.secondary)
                        .padding(.horizontal, 16).frame(height: 36)
                        .background {
                            if on { Capsule().fill(Color(.tertiarySystemBackground)).shadow(color: .black.opacity(0.12), radius: 3, y: 1).matchedGeometryEffect(id: "which", in: whichNS) }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(Capsule().fill(Color(.tertiarySystemFill)))
        .frame(maxWidth: .infinity)
        .padding(.bottom, 6)
        .animation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.82), value: which)
        .sensoryFeedback(.selection, trigger: which)
    }

    // MARK: まとまり

    /// 見出しを押すとその予定・タスクを開く。長押しでメニュー（まとめて確認・持ち物を変える）
    private func groupHeaderButton(_ group: BelongingSourceGroup, context: BelongingsCheckContext) -> some View {
        let parts = group.id.split(separator: ":").map(String.init)
        let eventID = (parts.first == "event" || parts.first == "occurrence") && parts.count > 1 ? parts[1] : nil
        let taskID = parts.first == "task" && parts.count > 1 ? parts[1] : nil
        let left = group.items.filter { !$0.done }.map(\.id)
        return Button {
            if let eventID { router.open(.event(eventID)) }
            else if let taskID { router.open(.task(taskID)) }
            else if group.id == "everyday" { everyday = true }
        } label: {
            groupHeader(group, opens: eventID != nil || taskID != nil || group.id == "everyday")
        }
        .buttonStyle(.plain)
        .contextMenu {
            if !left.isEmpty {
                Button("このまとまりをすべて確認（\(left.count)個）", systemImage: "checkmark.circle") {
                    if model.checkBelongings(left, on: true, context: context, autoComplete: true) { lastChange = nil; feedback += 1 }
                }
            }
            if group.done > 0 {
                Button("このまとまりを未確認に戻す", systemImage: "arrow.uturn.backward") {
                    if model.checkBelongings(group.items.filter(\.done).map(\.id), on: false, context: context) { lastChange = nil; feedback += 1 }
                }
            }
            Divider()
            if let eventID {
                Button("予定を開く", systemImage: "calendar") { router.open(.event(eventID)) }
                Button("この予定の持ち物を変える", systemImage: "pencil") { router.open(.editor(EditorSeed(kind: .event, eventId: eventID))) }
                if let at = group.at { Button("カレンダーで見る", systemImage: "calendar.day.timeline.left") { router.openCalendar(at: at, model: model) } }
            } else if let taskID {
                Button("タスクを開く", systemImage: "checklist") { router.open(.task(taskID)) }
                Button("このタスクの持ち物を変える", systemImage: "pencil") { router.open(.editor(EditorSeed(kind: .task, taskId: taskID))) }
            } else if group.id == "everyday" {
                Button("毎日の持ち物を変える", systemImage: "pencil") { everyday = true }
                Button("いつもの持ち物（勤務先・授業）", systemImage: "arrow.triangle.2.circlepath") { managing = true }
            }
        } preview: {
            groupPreview(group)
        }
    }

    /// 長押ししたときに大きく見せる中身（まとまりの物すべて）
    private func groupPreview(_ group: BelongingSourceGroup) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            groupHeader(group, opens: false)
            Divider()
            ForEach(group.items.prefix(10)) { item in
                Label(item.name, systemImage: item.done ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(item.done ? Color.secondary : Color.primary)
            }
            if group.items.count > 10 { Text("ほか\(group.items.count - 10)個").font(.caption).foregroundStyle(.secondary) }
        }
        .padding(18)
        .frame(width: 300, alignment: .leading)
    }

    /// まとまりの見出し：しるし・名前・時刻と種類・確認した数
    private func groupHeader(_ group: BelongingSourceGroup, opens: Bool = false) -> some View {
        let allDone = !group.items.isEmpty && group.done == group.items.count
        return HStack(spacing: 10) {
            Image(systemName: group.symbol)
                .font(.footnote.weight(.bold)).foregroundStyle(.white)
                .frame(width: 26, height: 26)
                .background(group.tint.gradient, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                Text(group.title).font(.subheadline.weight(.bold)).foregroundStyle(.primary).lineLimit(1)
                if let s = group.subtitle, !s.isEmpty {
                    Text(s).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer()
            if allDone {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).font(.title3)
            } else if !group.items.isEmpty {
                Text("\(group.done)/\(group.items.count)")
                    .font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(.secondary)
                    .contentTransition(.numericText())
            }
            if opens {
                Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
    }

    /// 1行：押すと確認。ほかの予定でも使う物は小さく添える
    private func itemRow(_ item: BelongingDisplayItem, in group: BelongingSourceGroup) -> some View {
        let also = item.sources.filter { $0 != group.title && $0 != "今回だけ" && $0 != "いつもの持ち物" && !$0.hasSuffix("の持ち物") }
        return Button {
            withAnimation(reduceMotion ? nil : Motion.pop) { change(item, checked: !item.done) }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: item.done ? "checkmark.circle.fill" : "circle")
                    .font(.title2).foregroundStyle(item.done ? Color.green : group.tint.opacity(0.7))
                    .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                    .symbolEffect(.bounce, value: item.done)
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.name).strikethrough(item.done).foregroundStyle(item.done ? .secondary : .primary)
                    if !also.isEmpty && !item.done {
                        Text(also.joined(separator: "・") + "でも使う").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer()
                if let at = item.checkedAt, item.done {
                    Text(model.hm(at)).font(.caption).monospacedDigit().foregroundStyle(.tertiary)
                }
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowBackground(CheckFlash(on: item.done))
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            Button(item.done ? "まだ" : "確認", systemImage: item.done ? "arrow.uturn.backward" : "checkmark") {
                change(item, checked: !item.done)
            }.tint(item.done ? .orange : .green)
        }
        .contextMenu {
            Button(item.done ? "まだにする" : "確認する", systemImage: item.done ? "arrow.uturn.backward" : "checkmark") {
                change(item, checked: !item.done)
            }
            Button("持ち物の一覧で見る", systemImage: "bag") { catalog = true }
        }
        .accessibilityLabel(item.name)
        .accessibilityValue(item.checkedAt.map { "確認済み、\(model.hm($0))" } ?? (item.done ? "確認済み" : "まだ"))
        .accessibilityIdentifier("belongings.item.\(item.id)")
    }

    /// 今回だけの持ち物を、その場で名前を入れて足す
    private var addOnceRow: some View {
        HStack(spacing: 12) {
            Image(systemName: "plus.circle.fill").font(.title2).foregroundStyle(.pink)
            TextField("持ち物を追加（例：折りたたみ傘）", text: $onceName)
                .focused($onceFocused)
                .submitLabel(.done)
                .onSubmit {
                    if model.addOnceBelonging(onceName, context: context) {
                        onceName = ""; feedback += 1; onceFocused = true
                    }
                }
                .accessibilityIdentifier("belongings.addOnce")
        }
        .frame(minHeight: 44)
    }

    private func manageRow(_ title: String, detail: String?, symbol: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: symbol).font(.footnote.weight(.bold)).foregroundStyle(.white)
                    .frame(width: 28, height: 28)
                    .background(tint.gradient, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                Text(title).foregroundStyle(.primary)
                Spacer()
                if let detail { Text(detail).font(.footnote).foregroundStyle(.secondary) }
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .frame(minHeight: 40)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func change(_ item: BelongingDisplayItem, checked: Bool) {
        let current = context
        if model.checkBelongings([item.id], on: checked, context: current, autoComplete: true) {
            if let updated = model.belongingsBook.checks[current.id]?.updatedAt {
                lastChange = .init(id: item.id, name: item.name, wasChecked: item.done, updatedAt: updated, context: current)
            }
            feedback += 1
        }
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

struct BelongingsPicker: View {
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


/// 確認した瞬間に行の背景がうすい緑に光り、すぐ戻る
struct CheckFlash: View {
    var on: Bool
    @State private var flash = false
    var body: some View {
        Color(.secondarySystemGroupedBackground)
            .overlay(Color.green.opacity(flash ? 0.18 : 0))
            .onChange(of: on) { _, v in
                guard v else { return }
                withAnimation(.easeOut(duration: 0.12)) { flash = true }
                withAnimation(.easeIn(duration: 0.5).delay(0.15)) { flash = false }
            }
    }
}

struct BelongingsHistoryView: View {
    @Environment(AppModel.self) private var model
    @State private var pageSize = 30
    @State private var completedOnly = false
    @State private var search = ""

    var body: some View {
        let matches = model.belongingsBook.recentChecks(matching: search, completedOnly: completedOnly)
        List {
            Toggle("完了した確認だけ", isOn: $completedOnly)
            if matches.isEmpty {
                ContentUnavailableView(search.isEmpty ? "確認の記録はありません" : "一致する記録はありません",
                                       systemImage: search.isEmpty ? "clock" : "magnifyingglass")
            }
            ForEach(matches.prefix(pageSize), id: \.context.id) { session in
                DisclosureGroup {
                    ForEach(session.recordedIDs.sorted { (session.recordedName($0) ?? "", $0) < (session.recordedName($1) ?? "", $1) }, id: \.self) { id in
                        LabeledContent {
                            if let at = session.checkedAt?[id] { Text(model.hm(at)) }
                        } label: {
                            Label(session.recordedName(id) ?? "持ち物", systemImage: "checkmark")
                        }
                    }
                    if session.completedAt == nil && !model.belongingsItems(for: session.context).isEmpty {
                        NavigationLink {
                            BelongingsView(checkContext: session.context)
                        } label: { Label("この確認を再開", systemImage: "arrow.forward.circle") }
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        let displayedAt = session.completedAt ?? session.updatedAt
                        Text(session.context.id.hasPrefix("day:") ? model.time.dayLabel(session.context.at) + "の持ち物" : session.context.title)
                        Text("\(model.time.date(displayedAt).formatted(date: .abbreviated, time: .shortened))・\(session.completedAt == nil ? "途中" : "完了")・\(session.recordedIDs.count)点")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            if matches.count > pageSize {
                Button("以前の確認をさらに表示") { pageSize += 30 }
            }
        }
        .navigationTitle("持ち物の確認履歴")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $search, prompt: "出発名・持ち物で検索")
        .onChange(of: search) { pageSize = 30 }
        .onChange(of: completedOnly) { pageSize = 30 }
    }
}
