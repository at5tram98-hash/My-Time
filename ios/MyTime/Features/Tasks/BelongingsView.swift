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
    @State private var filter: Filter = .all
    @State private var query = ""
    @State private var searchVisible = false
    @FocusState private var searchFocused: Bool
    @State private var dateDraft = Date()
    @State private var pickingDate = false
    @State private var lastChange: CheckChange?
    @State private var resuming = true
    @State private var confirmBatch = false
    @State private var confirmReset = false
    @State private var historyShown = false
    @State private var catalog = false
    @State private var everyday = false
    @State private var customizing = false
    @State private var managing = false
    @State private var onceName = ""
    @FocusState private var onceFocused: Bool
    @State private var feedback = 0
    @State private var celebrate = 0
    /// 選んでいる「いつの分」（今日・明日・いまから）
    @State private var which = "today"
    @Namespace private var whichNS
    /// 出どころ（いつもの・予定の名前）ごとにまとめる
    @AppStorage("belongings.groupBySource") private var groupBySource = true
    @AppStorage("belongings.groupByCategory") private var groupByCategory = false
    /// 確認した物を下へ
    @AppStorage("belongings.checkedLast") private var checkedLast = true
    /// 出どころを名前の下に出す
    @AppStorage("belongings.showSources") private var showSources = true

    private enum Filter: String, CaseIterable {
        case all = "すべて", remaining = "未確認", checked = "確認済み"

        func includes(_ item: BelongingDisplayItem) -> Bool {
            self == .all || (self == .checked) == item.done
        }
    }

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
        if which == "now", let selectedContext, model.time.isSameDay(selectedContext.at, model.now) { return selectedContext }
        return model.belongingsContext(for: dateForCheck, resuming: resuming)
    }

    var body: some View {
        if beta {
            BetaBelongingsCenter(checkContext: checkContext)
                .onAppear { _ = model.ensureBelongingsCatalog() }
        } else {
            original
        }
    }

    /// 持ち物センター：上で「今日・明日・いまから」を選び、大きな輪で進み具合、出どころごとに確認。
    /// 右へなぞって確認・左へなぞってまだ・スライドしてまとめて確認。並びと出し方は右上で選べる
    private var original: some View {
        let context = context
        let items = model.belongingsItems(for: context)
        let checkedCount = items.filter(\.done).count
        let check = model.belongingsBook.checks[context.id]
        let completed = check?.isComplete(for: Set(items.map(\.id))) == true
        let left = items.count - checkedCount
        let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let shown = items.filter {
            filter.includes($0) && $0.matches(search)
        }
        let visibleUnchecked = shown.filter { !$0.done }.map(\.id)
        return List {
            Section {
                hero(total: items.count, checked: checkedCount, completedAt: completed ? check?.completedAt : nil)
                    .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 8, trailing: 0))
                    .listRowBackground(Color.clear)
            } header: {
                if checkContext == nil { whichPicker.textCase(nil).padding(.horizontal, -16) }
            }

            if checkContext == nil && which != "now" && !model.belongingsContext(for: dateForCheck).id.hasPrefix("day:") {
                Section { Toggle("前回の出発を開く", isOn: $resuming) }
            }

            if searchVisible {
                Section {
                    HStack {
                        TextField("名前・分類・予定で検索", text: $query)
                            .focused($searchFocused)
                        if !query.isEmpty {
                            Button("消去", systemImage: "xmark.circle.fill") { query = "" }
                                .labelStyle(.iconOnly)
                                .buttonStyle(.plain)
                        }
                    }
                }
            }
            if items.isEmpty {
                Section {
                    ContentUnavailableView {
                        Label("この出発の持ち物はありません", systemImage: "bag")
                    } description: {
                        Text("いつもの持ち物や、予定に持ち物を入れると、ここに集まります。")
                    } actions: {
                        Button("いつもの持ち物を決める") { everyday = true }.buttonStyle(.bordered)
                    }
                }
                Section { addOnceRow } header: { groupHeader("今回だけ", []) }
            } else {
                Section {
                    Picker("確認状況", selection: $filter) {
                        ForEach(Filter.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("belongings.statusFilter")
                    .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
                }.listRowBackground(Color.clear).listSectionSpacing(.compact)
                if shown.isEmpty {
                    Section {
                        Label(search.isEmpty ? filter == .checked ? "確認済みの持ち物はありません" : "未確認の持ち物はありません" : "検索に一致する持ち物はありません",
                              systemImage: search.isEmpty ? "checkmark.circle" : "magnifyingglass")
                            .foregroundStyle(.secondary)
                    }
                }
                let groups = sections(shown)
                ForEach(groups, id: \.0) { title, list in
                    Section {
                        ForEach(list) { item in
                            itemRow(item)
                                // 今日・明日・いまからを切り替えると、横からすっと入れ替わる
                                .transition(.push(from: .trailing).combined(with: .opacity))
                                .swipeActions(edge: .trailing) {
                                    if !item.regular, model.belongingsSelection(source: "once:\(context.id)").contains(where: { $0.id == item.id }) {
                                        Button("外す", systemImage: "minus.circle", role: .destructive) { _ = model.removeOnceBelonging(item.id, context: context) }
                                    }
                                }
                        }
                        if title == "今回だけ" { addOnceRow }
                    } header: {
                        if groupBySource || groupByCategory { groupHeader(title, list) }
                    }
                }
                if !groups.contains(where: { $0.0 == "今回だけ" }) {
                    Section { addOnceRow } header: { if groupBySource && !groupByCategory { groupHeader("今回だけ", []) } }
                }
                Section {
                    if left > 0 && visibleUnchecked.count < left && visibleUnchecked.count > 1 {
                        Button("表示中の\(visibleUnchecked.count)点をまとめて確認", systemImage: "checkmark.circle") {
                            confirmBatch = true
                        }
                        .accessibilityIdentifier("belongings.visibleBatch")
                    } else if left > 0 && visibleUnchecked.count == left && items.count > 1 {
                        SlideToConfirm(title: "スライドして\(left)個まとめて確認", symbol: "bag.fill", tint: .brown, doneText: "そろいました") {
                            guard model.checkAllBelongings(context) else { return false }
                            lastChange = nil
                            feedback += 1
                            celebrate += 1
                            return true
                        }
                        .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
                        .transition(.opacity)
                        // なぞるのが難しいとき・縦のスクロールとぶつかるときのための、押すだけのボタン
                        Button("すべて確認（\(left)個）", systemImage: "checkmark.circle") {
                            if model.checkAllBelongings(context) {
                                lastChange = nil
                                feedback += 1
                                celebrate += 1
                            }
                        }
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                    } else if left == 0 {
                        HStack {
                            Label("すべてそろいました", systemImage: "checkmark.seal.fill").foregroundStyle(.green)
                                .symbolEffect(.bounce, value: celebrate)
                            Spacer()
                            Button("やり直す") { confirmReset = true }
                                .font(.subheadline)
                        }
                        .transition(.scale(scale: 0.9).combined(with: .opacity))
                        .onAppear {
                            if !completed, model.completeBelongings(context) { celebrate += 1 }
                        }
                    }
                    if let lastChange, lastChange.context == context,
                       model.belongingsBook.checks[context.id]?.updatedAt == lastChange.updatedAt {
                        Button("「\(lastChange.name)」の確認を元に戻す", systemImage: "arrow.uturn.backward") {
                            if model.checkBelongings([lastChange.id], on: lastChange.wasChecked, context: context,
                                                     expectedUpdatedAt: lastChange.updatedAt, autoComplete: true) {
                                self.lastChange = nil
                                feedback += 1
                            }
                        }.accessibilityIdentifier("belongings.undo")
                    }
                }
            }

            if checkContext == nil && !model.belongingsBook.checks.isEmpty {
                Section {
                    Button("確認の履歴", systemImage: "clock.arrow.circlepath") { historyShown = true }
                }
            }
            if checkContext == nil {
                let appointments = model.eventPackingContexts(on: dateForCheck)
                if !appointments.isEmpty {
                    Section("予定ごとの確認") {
                        ForEach(appointments, id: \.context.id) { appointment in
                            NavigationLink {
                                BelongingsView(checkContext: appointment.context)
                            } label: {
                                LabeledContent {
                                    Text("\(appointment.checked)/\(appointment.required)")
                                        .monospacedDigit()
                                } label: {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(appointment.context.title)
                                        Text(model.hm(appointment.context.at)).font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }
                }
            }

            // センターの道具：一覧・いつもの・新しいリスト（3つ並べたタイル）
            Section {
                HStack(spacing: 10) {
                    tile("一覧", "bag.badge.plus", .brown) { catalog = true }
                    tile("いつもの", "house.fill", .orange) { managing = true }
                    tile("新しいリスト", "plus", .blue) { router.open(.editor(EditorSeed(kind: .task, spec: .belongings))) }
                }
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            } footer: {
                Text("右へなぞると確認、左へなぞると戻ります。長押しでほかの操作。")
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .accessibilityIdentifier("belongings.center")
        .navigationTitle("持ち物センター")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button(searchVisible ? "検索を閉じる" : "持ち物を検索", systemImage: "magnifyingglass") {
                    searchVisible.toggle()
                    searchFocused = searchVisible
                    if !searchVisible { query = "" }
                }.labelStyle(.iconOnly)
                if checkContext == nil {
                    Button("日付を指定", systemImage: "calendar") {
                        dateDraft = model.time.date(dateForCheck)
                        pickingDate = true
                    }.labelStyle(.iconOnly)
                }
                Button { customizing = true } label: { Image(systemName: "slider.horizontal.3") }
                    .accessibilityLabel("並びと出し方")
            }
        }
        .sheet(isPresented: $catalog) { NavigationStack { BelongingsCatalogView().toolbar { ToolbarItem(placement: .confirmationAction) { Button("完了") { catalog = false } } } }.environment(model) }
        .sheet(isPresented: $everyday) { EverydayBringEditor().environment(model) }
        .sheet(isPresented: $customizing) { customizeSheet }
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
                                selectedContext = model.belongingsContext(for: model.time.ms(dateDraft), resuming: false)
                                which = "date"
                                resuming = true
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
        .confirmationDialog("この出発の確認をやり直しますか？", isPresented: $confirmReset) {
            Button("すべて未確認にする", role: .destructive) {
                if model.checkBelongings(items.map(\.id), on: false, context: context) { lastChange = nil; feedback += 1 }
            }
        }
        .confirmationDialog("表示中の持ち物をまとめて確認しますか？", isPresented: $confirmBatch) {
            Button("\(visibleUnchecked.count)点を確認") {
                if model.checkBelongings(visibleUnchecked, on: true, context: context, autoComplete: true) {
                    lastChange = nil
                    feedback += 1
                }
            }
        }
        .onChange(of: context.id) { _, _ in
            query = ""
            filter = .all
            lastChange = nil
            confirmBatch = false
            confirmReset = false
        }
        .onAppear { _ = model.ensureBelongingsCatalog() }
        .sensoryFeedback(.selection, trigger: feedback)
        .sensoryFeedback(.success, trigger: celebrate)
        .animation(reduceMotion ? nil : Motion.pop, value: checkedCount)
        .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: which)
        .animation(reduceMotion ? nil : Motion.pop, value: groupBySource)
        .animation(reduceMotion ? nil : Motion.pop, value: checkedLast)
    }

    /// まとめ方・並び（確認した物は下へ）
    private func sections(_ list: [BelongingDisplayItem]) -> [(String, [BelongingDisplayItem])] {
        let ordered = checkedLast ? list.filter { !$0.done } + list.filter(\.done) : list
        guard groupBySource || groupByCategory else { return [("all", ordered)] }
        var keys: [String] = []
        var dict: [String: [BelongingDisplayItem]] = [:]
        for it in ordered {
            // 既定：いつもの（毎日・勤務先・授業）と今回だけ（その予定・タスク・この出発だけ）
            let k = groupByCategory ? it.category ?? "分類なし" : it.regular ? "いつもの" : "今回だけ"
            if dict[k] == nil { keys.append(k) }
            dict[k, default: []].append(it)
        }
        if !groupByCategory { keys.sort { a, _ in a == "いつもの" } }
        return keys.compactMap { key in dict[key].map { (key, $0) } }
    }

    /// 純正のリマインダーのように、一覧の最後の行で今回だけの持ち物を足す
    private var addOnceRow: some View {
        HStack(spacing: 12) {
            Image(systemName: "plus.circle.fill").font(.title2).foregroundStyle(.blue)
            TextField("今回だけの持ち物を追加", text: $onceName)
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

    private func groupHeader(_ title: String, _ list: [BelongingDisplayItem]) -> some View {
        HStack(spacing: 6) {
            if !groupByCategory {
                Image(systemName: title == "いつもの" ? "arrow.triangle.2.circlepath" : "sparkle")
                    .foregroundStyle(title == "いつもの" ? Color.brown : Color.orange)
            }
            Text(title)
            Spacer()
            if !list.isEmpty {
                Text("\(list.filter(\.done).count)/\(list.count)").monospacedDigit()
                    .foregroundStyle(list.allSatisfy(\.done) ? Color.green : Color.secondary)
                    .contentTransition(.numericText())
            }
        }
    }

    /// いつの分か：今日・明日・いまから（ガラスの切り替え。選んだ印がすべって動く）
    private var whichPicker: some View {
        HStack(spacing: 6) {
            ForEach([("today", "今日", "sun.max"), ("tomorrow", "明日", "sunrise"), ("now", "いまから", "figure.walk")], id: \.0) { key, title, symbol in
                let on = which == key
                Button {
                    if key == "now" {
                        guard !on || selectedContext.map({ !model.time.isSameDay($0.at, model.now) }) == true else { return }
                        let outing = BelongingsCheckContext(id: "outing:\(UUID().uuidString)", at: model.now,
                                                            title: "\(model.hm(model.now))からの出発")
                        guard model.startBelongingsOuting(outing) else { return }
                        selectedContext = outing
                    } else {
                        selectedContext = nil
                    }
                    resuming = true
                    which = key
                } label: {
                    Label(title, systemImage: symbol)
                        .font(.subheadline.weight(on ? .semibold : .regular))
                        .foregroundStyle(on ? Color.primary : Color.secondary)
                        .padding(.horizontal, 14).frame(height: 36)
                        .background {
                            if on { Capsule().fill(Color(.tertiarySystemBackground)).shadow(color: .black.opacity(0.12), radius: 3, y: 1).matchedGeometryEffect(id: "which", in: whichNS) }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Capsule().fill(Color(.tertiarySystemFill)))
        .frame(maxWidth: .infinity)
        .padding(.bottom, 6)
        .animation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.82), value: which)
        .sensoryFeedback(.selection, trigger: which)
    }

    /// 大きな輪（数が中に）・いつの分か・残り。そろうと緑になって印がはねる
    private func hero(total: Int, checked: Int, completedAt: EpochMs?) -> some View {
        let ratio = total == 0 ? 0 : Double(checked) / Double(total)
        let left = total - checked
        let done = left == 0 && total > 0
        return HStack(spacing: 16) {
            ZStack {
                Circle().stroke(Color.brown.opacity(0.16), lineWidth: 8)
                Circle().trim(from: 0, to: ratio)
                    .stroke((done ? Color.green : Color.brown).gradient, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                if done {
                    Image(systemName: "checkmark").font(.title2.weight(.bold)).foregroundStyle(.green)
                        .transition(.scale(scale: 0.3).combined(with: .opacity))
                        .symbolEffect(.bounce, value: celebrate)
                        // そろったとき、輪のまわりに光の輪が広がる
                        .background(Circle().stroke(Color.green.opacity(0.5), lineWidth: 2).scaleEffect(1.6)
                            .keyframeAnimator(initialValue: 0.0, trigger: celebrate) { v, t in v.opacity(t).scaleEffect(1 + (1 - t) * 0.6) } keyframes: { _ in
                                LinearKeyframe(1.0, duration: 0.05); LinearKeyframe(0.0, duration: 0.7)
                            })
                } else {
                    HStack(alignment: .firstTextBaseline, spacing: 1) {
                        Text("\(checked)").font(.title2.weight(.bold)).monospacedDigit().contentTransition(.numericText())
                        Text("/\(total)").font(.footnote.weight(.semibold)).foregroundStyle(.secondary).monospacedDigit()
                    }
                    .lineLimit(1).minimumScaleFactor(0.7).padding(.horizontal, 8)
                    .transition(.opacity)
                }
            }
            .frame(width: 72, height: 72)
            .animation(reduceMotion ? nil : .spring(response: 0.5, dampingFraction: 0.75), value: ratio)
            VStack(alignment: .leading, spacing: 3) {
                Text(headline).font(.title3.weight(.bold)).lineLimit(2)
                    .contentTransition(.interpolate)
                Text(done ? "すべてそろいました" : total == 0 ? "持ち物はありません" : "あと\(left)個")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(done ? Color.green : Color.secondary)
                    .contentTransition(.numericText())
                if let completedAt {
                    Label("\(model.hm(completedAt))に確認完了", systemImage: "clock")
                        .font(.caption).foregroundStyle(.secondary)
                } else if !context.id.hasPrefix("day:") && (!model.time.isSameDay(context.at, model.now) || context.at > model.now) {
                    Label(model.time.dayLabel(context.at) + " " + model.hm(context.at), systemImage: "clock")
                        .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                }
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private var headline: String {
        guard context.id.hasPrefix("day:") else { return context.title }
        if which == "tomorrow" { return "明日の持ち物" }
        if which == "date" { return model.time.dayLabel(context.at) + "の持ち物" }
        return context.title
    }

    private func tile(_ title: String, _ symbol: String, _ tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: symbol).font(.title3.weight(.semibold)).foregroundStyle(tint)
                    .frame(height: 24)
                Text(title).font(.caption.weight(.semibold)).foregroundStyle(.primary).lineLimit(1)
            }
            .frame(maxWidth: .infinity, minHeight: 72)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(PressableStyle())
    }

    private var customizeSheet: some View {
        NavigationStack {
            Form {
                Picker("まとめ方", selection: Binding(get: { groupByCategory ? 2 : groupBySource ? 1 : 0 }, set: { value in
                    groupBySource = value == 1
                    groupByCategory = value == 2
                })) {
                    Text("まとめない").tag(0)
                    Text("いつもの・今回だけ").tag(1)
                    Text("分類").tag(2)
                }
                Toggle(isOn: $checkedLast) { Label("確認した物を下へ", systemImage: "arrow.down.to.line") }
                Toggle(isOn: $showSources) { Label("出どころを名前の下に出す", systemImage: "text.below.photo") }
            }
            .navigationTitle("並びと出し方")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完了") { customizing = false } } }
        }
        .presentationDetents([.medium, .large])
    }

    private func itemRow(_ item: BelongingDisplayItem) -> some View {
        Button {
            withAnimation(reduceMotion ? nil : Motion.pop) {
                change(item, checked: !item.done)
            }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: item.done ? "checkmark.circle.fill" : "circle")
                    .font(.title2).foregroundStyle(item.done ? Color.green : Color.secondary)
                    .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                    .symbolEffect(.bounce, value: item.done)
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.name).strikethrough(item.done).foregroundStyle(item.done ? .secondary : .primary)
                    // 出どころ（「いつもの持ち物」だけのときは出さない）
                    let src = item.sources.filter { $0 != "いつもの持ち物" && $0 != "今回だけ" }
                    if showSources && !src.isEmpty {
                        Text(src.joined(separator: "・")).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    if let at = item.checkedAt {
                        Text("\(model.hm(at))に確認").font(.caption2).foregroundStyle(.secondary)
                    }
                }
                Spacer()
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // 確認したとき、行が一瞬だけ緑に光る
        .listRowBackground(CheckFlash(on: item.done))
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            if !item.done {
                Button("確認", systemImage: "checkmark") { change(item, checked: true) }.tint(.green)
            }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            if item.done {
                Button("まだ", systemImage: "arrow.uturn.backward") { change(item, checked: false) }.tint(.orange)
            }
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
