import SwiftUI
import MyTimeCore

/// タスク一覧。スマートリスト（今日・予定あり・未割当・確認・フラグ・完了）と検索
struct TasksScreen: View {
    @Environment(\.myTimeBeta) private var beta
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    /// 選んだ絞り込みは次に開いたときも同じ
    @AppStorage("tasks.filter") private var filter: Filter = .open
    /// 並び：time（時刻）・deadline（締切）・created（追加順）・title（名前）
    @AppStorage("tasks.sort") private var sort = "time"
    /// まとめ方：when（いつ）・category（カテゴリー）・none
    @AppStorage("tasks.group") private var grouping = "when"
    @State private var query = ""
    /// 一覧の上で直接入れる新しいタスク（純正リマインダーと同じ）
    @State private var quickTitle = ""
    @FocusState private var quickFocused: Bool
    @State private var showSettings = false
    /// 生活の行（朝・清掃・持ち物センター）を出すか
    @AppStorage("tasks.showLife") private var showLife = true
    /// 一番上の「次にやること」の行を出すか
    @AppStorage("tasks.showNext") private var showNext = true
    @Namespace private var filterNS
    /// 複数を選んでまとめて操作する（完了・今日に・フラグ・削除）
    @State private var selecting = false
    @State private var picked: Set<String> = []
    @State private var pendingDeletion: [MTTask] = []
    @State private var confirmBatchDeletion = false

    enum Filter: String, CaseIterable, Identifiable {
        case open = "未完了", today = "今日", late = "期限切れ", inbox = "未割当", check = "確認", flagged = "フラグ", done = "完了"
        var id: String { rawValue }
        var symbol: String {
            switch self {
            case .open: return "tray.full"
            case .today: return "sun.max"
            case .late: return "exclamationmark.circle"
            case .inbox: return "tray"
            case .check: return "checkmark.circle"
            case .flagged: return "flag"
            case .done: return "checkmark.seal"
            }
        }
    }

    var body: some View {
        @Bindable var router = router
        NavigationStack(path: $router.tasksPath) {
            let list = filtered
            List {
                // 上：次にやること（1行）と、生活（朝・清掃・持ち物）。検索中は出さない
                if query.isEmpty {
                    if showNext { Section { nextRow } }
                    if showLife {
                        Section {
                            LifeTaskRows()
                                .listRowInsets(EdgeInsets())
                                .listRowBackground(Color.clear)
                        } header: {
                            Label("My Work", systemImage: "square.grid.2x2.fill")
                                .font(.subheadline.weight(.bold)).foregroundStyle(.primary).textCase(nil)
                        }
                    }
                }
                Section {
                    // 空のとき：絞り込みのすぐ下に1行でまとめる（下の検索欄とタブバーの裏に隠れないように）
                    if list.isEmpty { emptyRow }
                } header: {
                    filterBar
                        .textCase(nil)
                        .foregroundStyle(.primary)
                        .padding(.horizontal, -16)
                }

                if list.isEmpty {
                    // 空のときの説明は、絞り込みのすぐ下（上の Section の中）に出す
                } else if filter == .open && query.isEmpty && grouping != "none" {
                    ForEach(grouping == "category" ? categoryGroups(list) : groups(list), id: \.0) { title, items, tint in
                        Section {
                            ForEach(items, id: \.id) { taskRow($0) }
                        } header: {
                            HStack {
                                Text(title).font(.subheadline.weight(.bold)).foregroundStyle(tint)
                                Spacer()
                                // そのまとまりの見積もりの合計
                                let est = items.compactMap(\.estimateMinutes).reduce(0, +)
                                if est > 0 {
                                    Text("約\(lateText(est))").font(.caption.weight(.medium)).foregroundStyle(.secondary).monospacedDigit()
                                }
                                // 期限切れ：まとめて今日へ（日付だけ。振ると戻せる）
                                if title == "期限切れ" && !selecting && items.contains(where: { $0.kind == .do && !(($0.plannedStart ?? $0.onDay).map { model.time.isSameDay($0, model.now) } ?? false) }) {
                                    Button("すべて今日に") { bulkToday(items) }
                                        .font(.caption.weight(.semibold)).buttonStyle(.borderless)
                                }
                                GlassPill(text: "\(items.count)", tint: tint)
                            }
                            .textCase(nil)
                        }
                    }
                } else if filter == .done && query.isEmpty {
                    // 完了：終えた日ごと（新しい順）
                    ForEach(doneGroups(list), id: \.0) { title, items in
                        Section {
                            ForEach(items, id: \.id) { taskRow($0) }
                        } header: {
                            HStack {
                                Text(title).font(.subheadline.weight(.bold))
                                Spacer()
                                GlassPill(text: "\(items.count)", tint: .green)
                            }
                            .textCase(nil)
                        }
                    }
                } else if !query.isEmpty {
                    // 検索の結果（件数を見出しに）
                    Section {
                        ForEach(list, id: \.id) { taskRow($0) }
                    } header: { Text("すべてのタスクから \(list.count)件").textCase(nil) }
                } else {
                    ForEach(list, id: \.id) { taskRow($0) }
                }
            }
            .listStyle(.insetGrouped)
            // 下の検索欄とタブバーの分だけ、最後の行の下を空ける（最後の行・空のときの説明が裏に隠れないように）
            .contentMargins(.bottom, 90, for: .scrollContent)
            .dockTabBarOnScroll()
            // 下に浮かぶガラスの検索欄（右の＋で新しいタスク。書いた言葉をそのまま名前にして入力画面へ）
            .safeAreaInset(edge: .bottom) {
                if selecting { selectionBar(list).followsTabBar() } else { searchBar.followsTabBar() }
            }
            // 選んでいるときは、見出しに選んだ数
            .navigationTitle(selectionTitle(list))
            .refreshable { await model.refreshAll() }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        Picker("並び", selection: $sort) {
                            Label("時刻の順", systemImage: "clock").tag("time")
                            Label("締切の順", systemImage: "flag.checkered").tag("deadline")
                            Label("追加した順", systemImage: "plus.circle").tag("created")
                            Label("名前の順", systemImage: "textformat").tag("title")
                        }
                        Button("選択", systemImage: "checkmark.circle") { withAnimation(.snappy) { selecting = true; picked = [] } }
                        Picker("まとめ方", selection: $grouping) {
                            Label("いつ（今日・明日…）", systemImage: "calendar").tag("when")
                            Label("カテゴリー", systemImage: "tray.full").tag("category")
                            Label("まとめない", systemImage: "list.bullet").tag("none")
                        }
                    } label: { Image(systemName: "line.3.horizontal.decrease.circle") }
                    .accessibilityLabel("並びとまとめ方")
                }
                // 右上：タスクの設定（並び・まとめ方・出す項目）。追加は下の検索欄の右の＋
                ToolbarItem(placement: .topBarTrailing) {
                    if selecting {
                        Button("完了") { withAnimation(.snappy) { selecting = false; picked = [] } }.fontWeight(.semibold)
                    } else {
                        Button { showSettings = true } label: { Image(systemName: "gearshape") }
                            .accessibilityLabel("タスクの設定")
                    }
                }

            }
            .sheet(isPresented: $showSettings) { TaskSettingsSheet().environment(model) }
            .confirmationDialog("選択したタスクを削除しますか？", isPresented: $confirmBatchDeletion, titleVisibility: .visible) {
                Button("\(pendingDeletion.count)件を削除", role: .destructive) {
                    let visible = Set(list.map(\.id))
                    bulkDelete(pendingDeletion.filter { visible.contains($0.id) })
                    pendingDeletion = []
                }
                Button("キャンセル", role: .cancel) { pendingDeletion = [] }
            }
            .animation(Motion.pop, value: filter)
            .animation(Motion.pop, value: showLife)
            .animation(Motion.pop, value: showNext)
            .navigationDestination(for: TasksRoute.self) { r in
                switch r {
                case .morning: MorningHomeView()
                case .morningRun: MorningRunView()
                case .cleaning: CleaningHomeView()
                case .cleaningRun: CleaningSessionView()
                case .belongings: BelongingsView()
                case .night: NightHomeView()
                case .nightRun: NightRunView()
                case .deviceControl: DeviceControlView()
                case .focusRecords: FocusRecordsView()
                case .review: MyWorkReviewView()
                }
            }
        }
    }

    // MARK: 複数の選択

    private func chosenTasks(_ list: [MTTask]) -> [MTTask] {
        list.filter { picked.contains($0.id) }
    }

    private func selectionTitle(_ list: [MTTask]) -> String {
        guard selecting else { return "タスク" }
        let count = chosenTasks(list).count
        return count == 0 ? "項目を選択" : "\(count)件を選択"
    }

    private func canCompleteInBatch(_ task: MTTask) -> Bool {
        !task.isDone && !task.isCancelled && task.specType != .morning && task.specType != .cleaning
    }

    private func selectionBar(_ list: [MTTask]) -> some View {
        let chosen = chosenTasks(list)
        let all = chosen.count == list.count
        return HStack(spacing: 4) {
            barButton(all && !list.isEmpty ? "すべて外す" : "すべて選ぶ", "checklist") {
                withAnimation(.snappy) { picked = all ? [] : Set(list.map(\.id)) }
            }.disabled(list.isEmpty)
            barButton("完了", "checkmark.circle") { bulkFinish(chosen) }.disabled(!chosen.contains(where: canCompleteInBatch))
            barButton("今日に", "sun.max") { bulkToday(chosen) }.disabled(!chosen.contains { $0.kind == .do && !$0.isDone && !$0.isCancelled })
            barButton("フラグ", "flag") { bulkFlag(chosen) }.disabled(chosen.isEmpty)
            barButton("削除", "trash", tint: .red) {
                pendingDeletion = chosen
                confirmBatchDeletion = true
            }.disabled(chosen.isEmpty)
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
        .glass(Capsule(), interactive: true)
        .padding(.horizontal).padding(.bottom, 6)
    }

    private func barButton(_ title: String, _ symbol: String, tint: Color = .accentColor, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Image(systemName: symbol).font(.body.weight(.semibold))
                Text(title).font(.caption2.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
            }
            .foregroundStyle(tint)
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func endSelecting() { withAnimation(.snappy) { selecting = false; picked = [] } }

    private func bulkFinish(_ tasks: [MTTask]) {
        let targets = tasks.filter(canCompleteInBatch)
        updateBatch(targets, message: "\(targets.count)件を完了しました") { task in
            if task.kind == .check {
                try model.repo.toggleCheck(task.id)
            } else {
                if task.status == .notStarted { try model.repo.taskAction(task.id, .start) }
                try model.repo.taskAction(task.id, .finish)
            }
        }
    }

    private func bulkToday(_ tasks: [MTTask]) {
        let today = model.time.startOfDay(model.now)
        let targets = tasks.filter { task in
            guard task.kind == .do, !task.isDone, !task.isCancelled else { return false }
            guard let assigned = task.plannedStart ?? task.onDay else { return true }
            return !model.time.isSameDay(assigned, today)
        }
        updateBatch(targets, message: "\(targets.count)件を今日に入れました") { task in
            var task = task
            task.plannedStart = nil
            task.plannedEnd = nil
            task.extra = (task.extra ?? .object([:])).merging(.object(["onDay": .number(Double(today))]))
            try model.repo.saveTask(task, isNew: false)
        }
    }

    private func bulkFlag(_ tasks: [MTTask]) {
        let flag = tasks.contains { !$0.flagged }
        updateBatch(tasks.filter { $0.flagged != flag }, message: flag ? "フラグを付けました" : "フラグを外しました") { task in
            var task = task
            task.flagged = flag
            try model.repo.saveTask(task, isNew: false)
        }
    }

    private func updateBatch(_ tasks: [MTTask], message: String, apply: (MTTask) throws -> Void) {
        guard !tasks.isEmpty else { return }
        let repo = model.repo
        var applied: [String: JSONValue] = [:]
        let saved = model.perform(message, undo: {
            try repo.store.transaction {
                guard tasks.allSatisfy({ repo.task($0.id)?.json == applied[$0.id] }) else {
                    throw RepositoryError("このあとに変更があるため、まとめた操作を元に戻せません")
                }
                for task in tasks { try repo.saveTask(task, isNew: false) }
            }
        }) {
            try repo.store.transaction {
                for task in tasks {
                    guard repo.task(task.id)?.json == task.json else { throw RepositoryError("選んだタスクが変わりました") }
                    try apply(task)
                    applied[task.id] = repo.task(task.id)?.json
                }
            }
        }
        if saved { endSelecting() }
    }

    private func bulkDelete(_ tasks: [MTTask]) {
        guard !tasks.isEmpty else { return }
        let repo = model.repo
        let saved = model.perform("\(tasks.count)件を削除しました", undo: {
            try repo.store.transaction {
                for task in tasks { try repo.restoreDeletedTask(task) }
            }
        }) {
            try repo.store.transaction {
                for task in tasks {
                    guard repo.task(task.id)?.json == task.json else { throw RepositoryError("選んだタスクが変わりました") }
                    try repo.deleteTask(task.id)
                }
            }
        }
        if saved { endSelecting() }
    }

    // MARK: 上の部品

    /// 次にやること（1行）：今日の進み・次のタスク・開始／完了のボタン。押すとそのタスクを開く
    private var nextRow: some View {
        let d0 = model.time.startOfDay(model.now)
        let today = tasksForDay(model.tasks, day: d0, time: model.time)
        let done = today.filter(\.isDone).count
        let running = model.tasks.first { $0.status == .running }
        // 次にやること：今日の画面と同じく、今日これから（今日の中で時刻の早い順）。前の日の遅れは「期限切れ」で見る
        let cands = today.filter { !$0.isDone && $0.kind == .do && ($0.plannedStart ?? d0) >= d0 }
        let upcoming = cands.filter { ($0.plannedEnd ?? .max) > model.now }
        let next = running ?? (upcoming.isEmpty ? cands : upcoming).min { (taskAnchor($0) ?? .max) < (taskAnchor($1) ?? .max) }
        let ratio = today.isEmpty ? 0 : Double(done) / Double(today.count)
        return HStack(spacing: 12) {
            ZStack {
                Circle().stroke(Color.secondary.opacity(0.18), lineWidth: 4)
                Circle().trim(from: 0, to: ratio).stroke(Color.green, style: StrokeStyle(lineWidth: 4, lineCap: .round)).rotationEffect(.degrees(-90))
                if today.isEmpty {
                    // 今日のタスクが無い日は「0/0」ではなく、静かな印
                    Image(systemName: "sun.max.fill").font(.system(size: 15, weight: .semibold)).foregroundStyle(.orange.gradient)
                } else if done == today.count {
                    Image(systemName: "checkmark").font(.system(size: 15, weight: .bold)).foregroundStyle(.green)
                } else {
                    Text("\(done)/\(today.count)").font(.system(size: 11, weight: .bold)).monospacedDigit()
                }
            }
            .frame(width: 40, height: 40)
            .animation(Motion.value, value: ratio)
            .accessibilityLabel("今日のタスク \(today.count)件中 \(done)件完了")
            VStack(alignment: .leading, spacing: 2) {
                if let t = next {
                    Text(t.status == .running ? "実行中" : "次にやること").font(.caption.weight(.semibold)).foregroundStyle(t.status == .running ? .green : .secondary)
                    Text(t.displayTitle(beta: beta)).font(.body.weight(.semibold)).lineLimit(1)
                    if let s = t.plannedStart {
                        HStack(spacing: 6) {
                            Text((model.time.isSameDay(s, model.now) ? "" : model.time.dayLabel(s) + " ") + "\(model.hm(s))〜\(t.plannedEnd.map(model.hm) ?? "")")
                            // 始まるまで／終わりまでの残り
                            if let rest = nextRemain(t) { Text(rest).foregroundStyle(rest.hasSuffix("おくれ") || rest.hasSuffix("超過") ? Color.red : t.status == .running ? .green : Color.accentColor).fontWeight(rest.hasSuffix("おくれ") || rest.hasSuffix("超過") ? .semibold : .regular) }
                        }
                        .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    }
                } else {
                    Text("今日").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    Text(today.isEmpty ? "今日のタスクはありません" : "今日のタスクはすべて完了").font(.body.weight(.semibold))
                }
                // カレンダーの次の予定（押すとカレンダーのその時刻へ）
                if let ev = model.myEvents(from: d0, to: model.time.addDays(d0, 1)).filter({ !$0.event.allDay && $0.start > model.now }).min(by: { $0.start < $1.start }) {
                    Button { router.openCalendar(at: ev.start, model: model) } label: {
                        // 予定の色は記号だけに（黄色などの明るい色では文字が読めない）
                        Label {
                            Text("次の予定 \(model.hm(ev.start)) \(ev.title)").foregroundStyle(Color.primary)
                        } icon: {
                            Image(systemName: "calendar").foregroundStyle(Color(hex: model.eventColor(ev.event)))
                        }
                            .labelStyle(CompactLabel())
                            .font(.caption.weight(.medium))
                            .lineLimit(1)
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 2)
                    .accessibilityHint("カレンダーで開きます")
                }
            }
            Spacer(minLength: 0)
            if let t = next, t.kind == .do, !t.isDone {
                Button {
                    if t.status == .running {
                        model.perform("完了しました", undo: { try model.repo.taskAction(t.id, .undoFinish) }) { try model.repo.taskAction(t.id, .finish) }
                    } else {
                        model.startTask(t, router: router)
                    }
                } label: {
                    Image(systemName: t.status == .running ? "checkmark" : "play.fill").font(.body.weight(.bold)).foregroundStyle(.white)
                        .frame(width: 40, height: 40)
                        .background(Circle().fill(t.status == .running ? Color.green : Color.accentColor))
                }
                .buttonStyle(PressableStyle())
                .accessibilityLabel(t.status == .running ? "完了" : "開始")
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { if let t = next { router.open(.task(t.id)) } }
    }

    /// 次のタスクの「あと○分で開始」「終わりまで○分」
    private func nextRemain(_ t: MTTask) -> String? {
        let now = model.now
        if t.status == .running, let e = t.plannedEnd, e > now { return "残り\(lateText(Int((e - now) / MINUTE) + 1))" }
        if let s = t.plannedStart, s > now, s - now < 6 * 60 * MINUTE { return "あと\(lateText(Int((s - now) / MINUTE) + 1))" }
        // 実行中で予定の終わりを過ぎた・始める時刻を過ぎてまだ始めていない（同じ日のうち）
        if t.status == .running, let e = t.plannedEnd, e <= now { return "\(lateText(max(1, Int((now - e) / MINUTE))))超過" }
        if t.status == .notStarted, let s = t.plannedStart, s <= now, now - s < DAY, model.time.isSameDay(s, now) { return "\(lateText(max(1, Int((now - s) / MINUTE))))おくれ" }
        return nil
    }

    /// 完了したタスクを、終えた日ごとに（新しい日から）
    private func doneGroups(_ list: [MTTask]) -> [(String, [MTTask])] {
        func at(_ t: MTTask) -> EpochMs { t.actualEnd ?? t.checkedAt ?? t.updatedAt }
        let d0 = model.time.startOfDay(model.now)
        let dict = Dictionary(grouping: list) { model.time.startOfDay(at($0)) }
        return dict.keys.sorted(by: >).map { d in
            let title = d == d0 ? "今日" : d == model.time.addDays(d0, -1) ? "昨日" : model.time.dayLabel(d)
            return (title, dict[d]!.sorted { at($0) > at($1) })
        }
    }

    /// カテゴリーごと（なしは最後）
    private func categoryGroups(_ list: [MTTask]) -> [(String, [MTTask], Color)] {
        let dict = Dictionary(grouping: list) { $0.category?.isEmpty == false ? $0.category! : "" }
        return dict.keys.sorted { a, b in a.isEmpty ? false : b.isEmpty ? true : a < b }.map { k in (k.isEmpty ? "カテゴリーなし" : k, dict[k]!, Color.secondary) }
    }

    /// 絞り込み：平らなチップ。選んだものだけ塗る（印はなめらかに移動する）
    private var filterBar: some View {
        let n = counts
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                // 「期限切れ」は、あるとき（または選んでいるとき）だけ出す
                ForEach(Filter.allCases.filter { $0 != .late || filter == .late || n[.late, default: 0] > 0 }) { f in
                    let on = filter == f
                    Button { withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { filter = f } } label: {
                        HStack(spacing: 4) {
                            Image(systemName: f.symbol).imageScale(.small)
                            Text(f.rawValue).lineLimit(1).fixedSize()
                            // 0件の数は選んでいるときだけ出す（並びを静かに）
                            if on || n[f, default: 0] > 0 {
                                Text("\(n[f, default: 0])").monospacedDigit().foregroundStyle(on ? Color.accentColor.opacity(0.8) : .secondary)
                                    .contentTransition(.numericText())
                            }
                        }
                        .font(.subheadline.weight(on ? .semibold : .regular))
                        .foregroundStyle(on ? Color.accentColor : f == .late ? Color.red : .primary)
                        .fixedSize()
                        .padding(.horizontal, 12).frame(minHeight: 34)
                        .background {
                            if on {
                                Capsule().fill(Color.accentColor.opacity(0.14))
                                    .matchedGeometryEffect(id: "filter", in: filterNS)
                            } else {
                                Capsule().fill(Color(.tertiarySystemFill))
                            }
                        }
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 4)
        }
        .scrollClipDisabled()
        // 右の端はやわらかく消す（まだ続きがあると分かる）
        .mask {
            // 左右の端をやわらかく消す（送ったときに左で文字が切れて見えないように）
            LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.035), .init(color: .black, location: 0.9), .init(color: .clear, location: 1)],
                           startPoint: .leading, endPoint: .trailing)
                .padding(.vertical, -20)
        }
        .sensoryFeedback(.selection, trigger: filter)
    }

    /// 画面の下に浮かぶガラスの検索欄。左に虫めがね、右に＋（書いた言葉で新しいタスク）。
    /// 文字を入れると一覧がその場で絞り込まれ、改行で閉じる。タブバーが隠れると一緒に下へ
    private var searchBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    .symbolEffect(.bounce, value: quickFocused)
                TextField("タスクを検索", text: $query)
                    .focused($quickFocused)
                    .submitLabel(.search)
                    .onSubmit { quickFocused = false }
                if !query.isEmpty {
                    Button { withAnimation(.snappy) { query = "" } } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary)
                            .frame(width: 36, height: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("検索の文字を消す")
                    .transition(.scale.combined(with: .opacity))
                } else {
                    // アシスタント：話すように書くだけで予定・タスクに
                    Button { router.open(.quickAdd) } label: {
                        Image(systemName: "sparkles").font(.body.weight(.semibold))
                            .foregroundStyle(LinearGradient(colors: [Color(hex: "#6E5BF0"), Color(hex: "#3D8BFF")], startPoint: .topLeading, endPoint: .bottomTrailing))
                            .frame(width: 32, height: 32).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("アシスタント")
                    .accessibilityIdentifier("tasks.assistant")
                    .transition(.scale.combined(with: .opacity))
                }
            }
            .padding(.leading, 14).padding(.trailing, 8).frame(height: 48)
            .glass(Capsule(), interactive: true)
            // 入力中は検索欄が少しふくらむ
            .scaleEffect(quickFocused ? 1.02 : 1, anchor: .leading)
            // ＋：検索の文字があれば、それを名前にした新しいタスク。長押しで予定・チェックポイントなど
            Menu {
                Button("新しいタスク", systemImage: "checklist") { router.open(.editor(EditorSeed(kind: .task))) }
                Button("新しい予定", systemImage: "calendar") { router.open(.editor(EditorSeed(kind: .event))) }
                Button("新しいチェックポイント", systemImage: "flag.checkered") { router.open(.checkpoint(nil)) }
                Button("アシスタントで追加", systemImage: "sparkles") { router.open(.quickAdd) }
            } label: {
                Image(systemName: "plus").font(.title3.weight(.semibold))
                    // 文字を入れると、＋が少し回って「この言葉で作る」に
                    .rotationEffect(.degrees(query.isEmpty ? 0 : 90))
                    .foregroundStyle(.white)
                    .frame(width: 48, height: 48)
                    .background(Circle().fill(Color.accentColor.gradient))
                    .shadow(color: Color.accentColor.opacity(0.3), radius: 6, y: 3)
            } primaryAction: {
                let t = query.trimmingCharacters(in: .whitespacesAndNewlines)
                quickFocused = false
                router.open(.editor(EditorSeed(kind: .task, title: t.isEmpty ? nil : t)))
            }
            .accessibilityLabel(query.isEmpty ? "新しいタスク" : "「\(query)」で新しいタスク")
            .accessibilityHint("長押しで予定やチェックポイントも追加できます")
        }
        .padding(.horizontal).padding(.bottom, 6)
        .animation(.snappy, value: query.isEmpty)
        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: quickFocused)
        // 入力を始めたら、タブバーは出しておく（検索欄がキーボードの下に隠れないように）
        .onChange(of: quickFocused) { _, f in if f && router.tabBarHidden { withAnimation(DockTabBar.motion) { router.tabBarHidden = false } } }
    }

    @ViewBuilder
    private func taskRow(_ t: MTTask) -> some View {
        if selecting { selectRow(t) } else { normalRow(t) }
    }

    /// 選ぶときの行：左の丸を塗る（押すたびに選ぶ・外す）
    private func selectRow(_ t: MTTask) -> some View {
        let on = picked.contains(t.id)
        return Button {
            if on { picked.remove(t.id) } else { picked.insert(t.id) }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                    .font(.title2).foregroundStyle(on ? Color.accentColor : .secondary)
                    .contentTransition(.symbolEffect(.replace))
                VStack(alignment: .leading, spacing: 2) {
                    Text(t.displayTitle(beta: beta)).strikethrough(t.isDone).foregroundStyle(t.isDone ? .secondary : .primary).lineLimit(2)
                    if let s = t.plannedStart { Text("\(model.time.dayLabel(s)) \(model.hm(s))").font(.caption).foregroundStyle(.secondary).monospacedDigit() }
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .sensoryFeedback(.selection, trigger: on)
    }

    @ViewBuilder
    private func normalRow(_ t: MTTask) -> some View {
        TaskRow(task: t)
            .swipeActions(edge: .trailing) {
                Button("削除", systemImage: "trash", role: .destructive) { delete(t) }
                Button(t.flagged ? "フラグを外す" : "フラグ", systemImage: t.flagged ? "flag.slash" : "flag") { toggleFlag(t) }
                    .tint(.orange)
            }
            .swipeActions(edge: .leading) {
                if t.kind == .do && t.status != .done {
                    Button("完了", systemImage: "checkmark") { finish(t) }.tint(.green)
                    // まだ始めていなければ、右へなぞって開始
                    if t.status == .notStarted {
                        Button("開始", systemImage: "play.fill") { model.startTask(t, router: router) }
                        .tint(.blue)
                    }
                }
                // 時間の決まっていないタスクは、右へなぞって今日に入れる（日付だけ）
                if t.kind == .do && t.plannedStart == nil && t.onDay.map({ !model.time.isSameDay($0, model.now) }) ?? true && !t.isDone {
                    Button("今日に", systemImage: "sun.max") {
                        var x = t
                        x.extra = (x.extra ?? .object([:])).merging(.object(["onDay": .number(Double(model.time.startOfDay(model.now)))]))
                        model.perform("今日に入れました", undo: { try model.repo.saveTask(t, isNew: false) }) { try model.repo.saveTask(x, isNew: false) }
                    }.tint(.orange)
                }
                // 今日入れたものは、右へなぞって明日へ送る（日付だけ）
                if t.plannedStart == nil && t.kind == .do && t.onDay.map({ model.time.isSameDay($0, model.now) }) == true && !t.isDone {
                    Button("明日に", systemImage: "sunrise") {
                        var x = t
                        x.extra = (x.extra ?? .object([:])).merging(.object(["onDay": .number(Double(model.time.addDays(model.time.startOfDay(model.now), 1)))]))
                        model.perform("明日に送りました", undo: { try model.repo.saveTask(t, isNew: false) }) { try model.repo.saveTask(x, isNew: false) }
                    }.tint(.indigo)
                }
            }
            // 長押しのメニュー（純正リマインダーと同じく、よく使う操作をまとめる）
            .contextMenu {
                Button("開く", systemImage: "arrow.up.forward.app") { router.open(.task(t.id)) }
                // カレンダーのその日・その時刻へ（時刻のあるタスク）
                if let at = taskAnchor(t) ?? t.onDay {
                    Button("カレンダーで見る", systemImage: "calendar") { router.openCalendar(at: at, model: model) }
                }
                Button("編集", systemImage: "pencil") { router.open(.editor(EditorSeed(kind: .task, taskId: t.id))) }
                if t.kind == .do && t.status != .done {
                    Button("完了", systemImage: "checkmark.circle") { finish(t) }
                    if t.plannedStart == nil || !model.time.isSameDay(t.plannedStart!, model.now) {
                        Button("今日やる", systemImage: "sun.max") { doToday(t) }
                    }
                }
                Button(t.flagged ? "フラグを外す" : "フラグ", systemImage: t.flagged ? "flag.slash" : "flag") { toggleFlag(t) }
                Button("複製", systemImage: "plus.square.on.square") { duplicate(t) }
                Divider()
                Button("削除", systemImage: "trash", role: .destructive) { delete(t) }
            }
    }

    private func addQuick() {
        let name = quickTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { quickFocused = false; return }
        let t = MTTask.make(title: name, now: model.now, id: model.repo.newId())
        let id = t.id
        if model.perform("「\(name)」を追加しました", undo: { try model.repo.deleteTask(id) }, { try model.repo.saveTask(t, isNew: true) }) {
            quickTitle = ""
            quickFocused = true
        }
    }

    private func delete(_ t: MTTask) {
        let snap = t
        model.perform("削除しました", undo: { try model.repo.restoreDeletedTask(snap) }) { try model.repo.deleteTask(t.id) }
    }

    /// 同じ名前・見積もり・メモ・カテゴリーで、未着手の新しいタスクを作る（時刻は付けない）
    private func duplicate(_ t: MTTask) {
        var c = MTTask.make(title: t.title, kind: t.kind, now: model.now, id: model.repo.newId())
        c.estimateMinutes = t.estimateMinutes; c.notes = t.notes; c.category = t.category; c.icon = t.icon; c.flagged = t.flagged
        let id = c.id
        model.perform("「\(t.title)」を複製しました", undo: { try model.repo.deleteTask(id) }) { try model.repo.saveTask(c, isNew: true) }
    }

    private func toggleFlag(_ t: MTTask) {
        var c = t; c.flagged.toggle()
        model.perform(c.flagged ? "フラグを付けました" : nil) { try model.repo.saveTask(c, isNew: false) }
    }

    private func finish(_ t: MTTask) {
        // 未着手から完了にしたものは、取り消したら未着手へ戻す（行の輪と同じ。朝は専用の取り消し）
        let before = model.repo.task(t.id) ?? t
        let undo: () throws -> Void = before.status == .notStarted && before.specType != .morning
            ? { try model.repo.saveTask(before, isNew: false) } : { try model.repo.taskAction(before.id, .undoFinish) }
        model.perform("完了しました", undo: undo) {
            if t.status == .notStarted { try model.repo.taskAction(t.id, .start) }
            try model.repo.taskAction(t.id, .finish)
        }
    }

    /// 今日の次の15分区切りから、見積もり（なければ30分）の長さで入れる
    private func doToday(_ t: MTTask) {
        let snap = t
        var c = t
        let s = ((model.now / (15 * MINUTE)) + 1) * 15 * MINUTE
        c.plannedStart = s
        c.plannedEnd = s + EpochMs(t.estimateMinutes ?? 30) * MINUTE
        model.perform("今日の\(model.hm(s))に入れました", undo: { try model.repo.saveTask(snap, isNew: false) }) { try model.repo.saveTask(c, isNew: false) }
    }

    /// 未完了を「期限切れ・今日・明日・今後・時間未定」に分ける
    private func groups(_ list: [MTTask]) -> [(String, [MTTask], Color)] {
        let now = model.now
        let d0 = model.time.startOfDay(now), d1 = model.time.addDays(d0, 1), d2 = model.time.addDays(d0, 2)
        var late: [MTTask] = [], today: [MTTask] = [], tomorrow: [MTTask] = [], later: [MTTask] = [], none: [MTTask] = []
        for t in list {
            let end = t.kind == .check ? t.checkAt : (t.plannedEnd ?? t.deadline)
            if let e = end, e < now { late.append(t); continue }
            // 日付だけのタスクは、その日の終わりまでは期限切れにしない
            if let d = t.onDay, model.time.addDays(d, 1) <= now, t.deadline == nil { late.append(t); continue }
            guard let a = taskAnchor(t) ?? t.onDay ?? t.deadline else { none.append(t); continue }
            if a < d1 { today.append(t) } else if a < d2 { tomorrow.append(t) } else { later.append(t) }
        }
        return [("期限切れ", late, Color.red), ("今日", today, Color.accentColor), ("明日", tomorrow, Color.secondary), ("今後", later, Color.secondary), ("時間未定", none, Color.secondary)]
            .filter { !$0.1.isEmpty }
    }

    /// 空のときの1行（記号・見出し・ひとこと。追加は下の＋）
    private var emptyRow: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: query.isEmpty ? filter.symbol : "magnifyingglass")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 32, height: 32)
                .background(Circle().fill(Color(.tertiarySystemFill)))
            VStack(alignment: .leading, spacing: 2) {
                Text(query.isEmpty ? emptyTitle : "見つかりません").font(.subheadline.weight(.semibold))
                Group {
                    if query.isEmpty { Text(emptyHint) } else { Text("「\(query)」を含むタスクはありません") }
                }
                .font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if !query.isEmpty {
                    Button("検索をやめる") { query = "" }.font(.footnote.weight(.semibold)).buttonStyle(.borderless).padding(.top, 2)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
    }

    private var emptyTitle: String {
        switch filter {
        case .open: return "やることはありません"
        case .today: return "今日のタスクはありません"
        case .late: return "期限切れはありません"
        case .inbox: return "未割当はありません"
        case .check: return "確認することはありません"
        case .flagged: return "フラグはありません"
        case .done: return "完了したタスクはまだありません"
        }
    }

    private var emptyHint: String {
        switch filter {
        case .open, .inbox: return "下の＋か ✦ で、すぐに追加できます。"
        case .today: return "一覧で長押しして「今日やる」を選ぶと、今日に入れられます。"
        case .late: return "予定の時刻や締切を過ぎて終わっていないタスクがここに並びます。"
        case .flagged: return "一覧で左へなぞると、フラグを付けられます。"
        case .check: return "「確認する」タスクは、新しく追加するときに選べます。"
        case .done: return "一覧で右へなぞると、完了にできます。"
        }
    }

    private func matches(_ t: MTTask, _ f: Filter, d0: EpochMs, d1: EpochMs) -> Bool {
        // 朝・夜・清掃・持ち物の確認はMy Work（上のタイル）で扱う。ふつうのタスクの一覧には並べない（済みの一覧には残す）
        if f != .done && (t.isAutoMorning || t.isAutoNight || t.specType == .morning || t.specType == .cleaning) { return false }
        switch f {
        case .open: return !t.isDone
        case .today:
            if !t.isDone, let d = t.onDay, d >= d0, d < d1 { return true }
            // 今日にかかっていないものは、日の計算をせずに外す
            guard let s = t.kind == .check ? t.checkAt : t.plannedStart, s < d1 else { return false }
            return !tasksForDay([t], day: d0, time: model.time).isEmpty
        case .inbox: return t.kind == .do && !t.isDone && t.plannedStart == nil && t.onDay == nil
        case .late: return isLate(t)
        case .check: return t.kind == .check && !t.checked
        case .flagged: return t.flagged && !t.isDone
        case .done: return t.isDone
        }
    }
    /// 予定の終わり・確認の時刻・締切を過ぎて、まだ終わっていない（日付だけのものはその日の終わりまで待つ）
    private func isLate(_ t: MTTask) -> Bool {
        guard !t.isDone, !t.isCancelled else { return false }
        let now = model.now
        if let e = t.kind == .check ? t.checkAt : (t.plannedEnd ?? t.deadline), e < now { return true }
        if let d = t.onDay, t.deadline == nil, model.time.addDays(d, 1) <= now { return true }
        return false
    }

    /// 絞り込みごとの件数（1回の走査でまとめて数える）
    private var counts: [Filter: Int] {
        let d0 = model.time.startOfDay(model.now), d1 = model.time.addDays(d0, 1)
        var out: [Filter: Int] = [:]
        for t in model.tasks { for f in Filter.allCases where matches(t, f, d0: d0, d1: d1) { out[f, default: 0] += 1 } }
        return out
    }

    /// 検索用にそろえた文字の覚え（変えても画面を描き直さない入れ物）。1文字ごとに全タスクを変換し直さない
    private final class SearchIndex { var revision = -1; var text: [String: String] = [:] }
    @State private var searchIndex = SearchIndex()
    private func searchText() -> [String: String] {
        _ = (model.tasks, model.subtasks)   // 覚えた分を使うときも見張る（変わったら描き直す）
        if searchIndex.revision != model.dataRevision {
            // サブタスクの名前でも見つかる
            let subs = Dictionary(grouping: model.subtasks, by: \.taskId)
            searchIndex.text = Dictionary(model.tasks.map { t in
                (t.id, Self.normalize(t.title + " " + t.notes + " " + (t.category ?? "") + " " + (subs[t.id] ?? []).map(\.title).joined(separator: " ")))
            }, uniquingKeysWith: { a, _ in a })
            searchIndex.revision = model.dataRevision
        }
        return searchIndex.text
    }

    /// 検索の文字をそろえる（全角・半角、大文字・小文字、ひらがな・カタカナを同じに）
    static func normalize(_ s: String) -> String {
        let w = s.precomposedStringWithCompatibilityMapping.lowercased()
        return w.applyingTransform(.hiraganaToKatakana, reverse: false) ?? w
    }

    private var filtered: [MTTask] {
        // 空白で区切った語をすべて含むもの
        let words = Self.normalize(query).split(whereSeparator: { $0 == " " || $0 == "　" }).map(String.init)
        // 検索中は絞り込みに関係なく、すべてのタスクから探す（済んだものも見つかる）
        let index = words.isEmpty ? [:] : searchText()
        let d0 = model.time.startOfDay(model.now), d1 = model.time.addDays(d0, 1)
        return model.tasks
            .filter { t in
                guard !words.isEmpty else { return matches(t, filter, d0: d0, d1: d1) }
                let hay = index[t.id] ?? ""
                return words.allSatisfy { hay.contains($0) }
            }
            .sorted { a, b in
                // 検索の結果は、まだ終わっていないものを先に（済んだものは下へ）
                if !words.isEmpty, a.isDone != b.isDone { return !a.isDone }
                switch sort {
                case "deadline":
                    let x = a.deadline ?? .max, y = b.deadline ?? .max
                    if x != y { return x < y }
                    let p = taskAnchor(a) ?? .max, q = taskAnchor(b) ?? .max
                    return p != q ? p < q : (a.createdAt, a.id) < (b.createdAt, b.id)
                // 同じ値のときは追加順 → ID で並びを固定（揺れない）
                case "created": return a.createdAt != b.createdAt ? a.createdAt > b.createdAt : a.id < b.id
                case "title":
                    let c = a.title.localizedStandardCompare(b.title)
                    return c != .orderedSame ? c == .orderedAscending : (a.createdAt, a.id) < (b.createdAt, b.id)
                default:
                    let x = taskAnchor(a) ?? a.onDay ?? a.deadline ?? .max, y = taskAnchor(b) ?? b.onDay ?? b.deadline ?? .max
                    return x != y ? x < y : (a.createdAt, a.id) < (b.createdAt, b.id)
                }
            }
    }
}
