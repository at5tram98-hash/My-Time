import SwiftUI
import AudioToolbox
import MyTimeCore

enum AppTab: String, Hashable { case home, calendar, tasks, more }

/// その他タブの中で開く画面
enum MoreRoute: Hashable { case review, settings, dayPlan, employers, payroll, specSettings, live, autoDelete }
/// タスクタブの中の画面（朝・清掃はタスクとして扱う）
enum TasksRoute: Hashable { case morning, morningRun, cleaning, cleaningRun, belongings, night, nightRun, deviceControl, focusRecords, review }

/// 開くシート（下から出る画面）
enum SheetRoute: Identifiable, Hashable {
    case task(String)
    case event(String)
    case editor(EditorSeed)
    case settings
    case inbox
    case dayTasks(EpochMs)
    /// 「この日」の画面（日付の長押し）
    case dashboard(EpochMs)
    case planAssist
    /// チェックポイント（nil：新しく作る）
    case checkpoint(Checkpoint?)
    case morningBelongings(runID: String, finishedAt: EpochMs)
    /// 時間をずらす（変更前 → 変更後）
    case shift(ShiftTarget)

    var id: String {
        switch self {
        case .task(let id): return "task:\(id)"
        case .event(let id): return "event:\(id)"
        case .editor(let s): return "editor:\(s.hashValue)"
        case .settings: return "settings"
        case .inbox: return "inbox"
        case .dayTasks(let d): return "day:\(d)"
        case .dashboard(let d): return "dashboard:\(d)"
        case .planAssist: return "planAssist"
        case .checkpoint(let c): return "checkpoint:\(c?.id ?? "new")"
        case .morningBelongings(let id, _): return "morning-belongings:\(id)"
        case .shift(let t): return "shift:\(t.kind):\(t.id)"
        }
    }
}

struct SheetLevel: Identifiable { var id: Int }

/// i 段目のシートの中身。上にさらにシートを重ねられる
struct SheetHost: View {
    var level: Int
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router

    /// 閉じる途中も中身を出し続けるため、最後に出していた画面を覚えておく
    @State private var shown: SheetRoute?

    var body: some View {
        let route = level < router.stack.count ? router.stack[level] : shown
        Group {
            if let route {
                content(route)
                    .id(route.id)
            }
        }
        // 半分の高さのシートでも後ろの色がにじまないように（読みやすさ優先）
        .presentationBackground(Color(.systemGroupedBackground))
        .sheet(item: router.level(level + 1)) { _ in
            SheetHost(level: level + 1)
                .environment(model)
                .environment(router)
        }
        // 開始前の数え下げ：シートを開いている間は、いちばん上のシートに小さく出す
        .overlay { if level == router.stack.count - 1 { CountdownOverlay(compact: true) } }
        .onAppear { if level < router.stack.count { shown = router.stack[level] } }
        .onChange(of: level < router.stack.count ? router.stack[level] : nil) { _, r in if let r { shown = r } }
    }

    @ViewBuilder
    private func content(_ route: SheetRoute) -> some View {
        switch route {
        case .task(let id): TaskDetailView(taskId: id)
        case .event(let id): EventDetailView(occurrenceId: id)
        case .editor(let seed): EditorView(seed: seed)
        case .settings: SettingsView()
        case .inbox: InboxView()
        case .dayTasks(let day): DayTasksView(day: day)
        case .dashboard(let day): DayDashboard(day: day)
        case .planAssist: PlanAssistView()
        case .checkpoint(let c): CheckpointRouteView(initial: c)
        case .shift(let target): ShiftTimeSheet(target: target)
        case .morningBelongings(let id, let finishedAt):
            NavigationStack {
                BelongingsView(checkContext: .morning(runID: id, finishedAt: finishedAt))
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("閉じる") { router.closeAll() } } }
            }
        }
    }
}

/// チェックポイントのシート。新しいかどうかは開いたときに一度だけ決める
/// （保存した瞬間に「新しい」でなくなり、閉じる途中で小さな表示に変わってしまうのを防ぐ）
private struct CheckpointRouteView: View {
    var initial: Checkpoint?
    @Environment(AppModel.self) private var model
    @State private var start: (Checkpoint, Bool)?

    var body: some View {
        ZStack {
            if let start { CheckpointSheet(checkpoint: start.0, isNew: start.1) } else { Color.clear }
        }
        .onAppear {
            guard start == nil else { return }
            let next = ((model.now / (15 * MINUTE)) + 1) * 15 * MINUTE
            let c = initial ?? Checkpoint(id: model.repo.newId(), title: "", at: next)
            start = (c, !model.checkpoints.contains { $0.id == c.id })
        }
    }
}

/// 新規作成・編集の初期値
struct EditorSeed: Hashable {
    enum Kind: Hashable { case task, event }
    var kind: Kind
    var taskId: String?
    var eventId: String?
    var start: EpochMs?
    var end: EpochMs?
    var spec: SpecTypeId?
    /// 新しく作るときの名前（タスクの入力欄から「詳しく」で開いたとき）
    var title: String? = nil
    /// 文章から読み取った内容（締切・所要時間・終日・種類の項目・勤務先・準備・作業枠を引き継ぐ）
    var candidate: Candidate? = nil
}

@MainActor
@Observable
final class Router {
    var tab: AppTab = AppTab(rawValue: UserDefaults.standard.string(forKey: "navigation.lastTab") ?? "calendar") ?? .calendar
    /// Explicit requests only. Opening a sheet or switching tabs never resets the browsed date.
    var calendarDayRequest: EpochMs?
    var calendarAgendaRequest = 0
    var showControlCenter = false
    /// 下のタブバーを隠しているか（iPad のドックと同じ：下へ送ると下に消え、少しでも上へ戻すと出てくる）
    var tabBarHidden = false
    /// カレンダーの Smart HDR を畳んでいるか（下へ送ると畳み、相当上まで戻したときだけ開く）
    var calendarHeaderFolded = false
    /// 開いているシート（下から順）。詳細の上に編集を重ね、閉じると詳細に戻る（純正のカレンダーと同じ）
    var stack: [SheetRoute] = []
    var sheet: SheetRoute? {
        get { stack.first }
        set { stack = newValue.map { [$0] } ?? [] }
    }
    /// その他タブの表示中の画面（余白のチップから振り返りを直接開くため）
    var morePath: [MoreRoute] = []
    var tasksPath: [TasksRoute] = [] {
        // 清掃の画面を離れたら、始めなかった清掃タスクとの結び付けを残さない
        didSet { if !tasksPath.contains(.cleaning) { cleaningTaskID = nil } }
    }
    func openTasks(_ r: TasksRoute) { tasksPath = [r]; tab = .tasks }
    /// タスクタブを、その絞り込み（「今日」など）で開く
    func openTaskFilter(_ rawValue: String) {
        UserDefaults.standard.set(rawValue, forKey: "tasks.filter")
        tasksPath = []; tab = .tasks
    }
    /// カレンダーのその日・その時刻へ（タスクから「カレンダーで見る」）
    var calendarTimeRequest: EpochMs?
    /// 清掃のタスクから開いたとき、そのタスク（場所を選んで始めたときに一緒に開始する。選ばずに戻ったら何も変えない）
    var cleaningTaskID: String?
    func openCalendar(at t: EpochMs, model: AppModel) {
        closeAll()
        calendarDayRequest = model.time.startOfDay(t)
        calendarTimeRequest = t
        tab = .calendar
    }
    /// 今の画面の上に重ねて開く（何も開いていなければ最初のシート）
    func open(_ s: SheetRoute) {
        // 未割当はタスクの「未割当」の一覧1つにまとめる（別の画面を開かない）
        if s == .inbox {
            UserDefaults.standard.set("未割当", forKey: "tasks.filter")
            stack = []; tasksPath = []; tab = .tasks
            return
        }
        guard stack.last != s else { return }
        // 同じものが下にあれば、そこまで戻る（詳細→編集→同じ詳細 のような重なりを作らない）
        if let i = stack.firstIndex(of: s) { stack = Array(stack.prefix(i + 1)); return }
        stack.append(s)
    }
    /// いちばん上のシートの中身を入れ替える（シートは閉じずにそのまま）
    func replace(_ s: SheetRoute) {
        withAnimation(.snappy) {
            if stack.isEmpty { stack = [s] } else { stack[stack.count - 1] = s }
        }
    }
    /// すべてのシートを閉じる
    func closeAll() { stack = [] }

    /// 実行中の画面の相手と、小さくしているか（開くときは openRunning(taskId:)・openRunning(occurrenceId:) を使う）
    var running: RunTarget?
    var runningMinimized = false

    /// タスクを開始・再開したら、そのまま実行中の画面へ。朝は朝の準備の画面へ（まだなら始める。工程がない時は何もしない）
    func taskStarted(_ taskId: String, model: AppModel) {
        guard let t = model.tasks.first(where: { $0.id == taskId }), t.status == .running else { return }
        guard t.specType == .morning else {
            // 清掃・夜の準備は、工程の画面がある
            if t.specType != .cleaning && !t.isAutoNight && t.runStyle.clock != .quiet { openRunning(taskId: t.id) }
            return
        }
        if model.morning.active == nil && !model.startMorning(taskID: t.id) { return }
        closeAll()
        openTasks(.morningRun)
    }
    /// i 段目のシートの表示（SwiftUI の sheet(item:) 用。中身を入れ替えてもシートは閉じない）
    func level(_ i: Int) -> Binding<SheetLevel?> {
        Binding(get: { self.stack.count > i ? SheetLevel(id: i) : nil },
                set: { if $0 == nil, self.stack.count > i { self.stack = Array(self.stack.prefix(i)) } })
    }
    func openMore(_ r: MoreRoute) { morePath = [r]; tab = .more }
}

/// ホーム・カレンダー・タスク・その他。
/// iOS 26 以降の SDK でビルドすると、タブバーとツールバーは自動で Liquid Glass になる。
struct RootView: View {
    @Environment(\.myTimeBeta) private var beta
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    /// 前面に戻ったときの片づけ・配置・照合
    @State private var resume: Task<Void, Never>?
    @State private var router = Router()
    /// 押した札から詳細のシートへ広がる動きを結ぶ
    @Namespace private var zoomSpace
    @State private var audio = AudioCenter()
    @AppStorage("navigation.lastTab") private var lastTab = "calendar"
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showUndo = false
    /// 鳴っているアラーム（アプリを開いているとき）
    @State private var ringing: MTTask?
    /// Device Control（集中モード）
    private let focus = FocusMode.shared
    private let wakeGate = WakeProofGate.shared
    @State private var fired = Set<String>()

    // 長い修飾の列を2つに分ける（CI の遅い機械で型の確認が時間切れにならないように）
    private var tabsCore: some View {
        TabView(selection: $router.tab) {
            HomeScreen()
                .modifier(BetaTabViewport(enabled: beta, color: Color(.systemGroupedBackground)))
                .modifier(DockTabBar(hidden: router.tabBarHidden))
                .tabItem { Label("ホーム", systemImage: "house") }
                .tag(AppTab.home)
            CalendarScreen()
                .modifier(BetaTabViewport(enabled: beta, color: Color(.systemBackground)))
                .modifier(DockTabBar(hidden: router.tabBarHidden))
                .tabItem { Label("カレンダー", systemImage: "calendar") }
                .tag(AppTab.calendar)
            TasksScreen()
                .modifier(BetaTabViewport(enabled: beta, color: Color(.systemGroupedBackground)))
                .modifier(DockTabBar(hidden: router.tabBarHidden))
                .tabItem { Label("タスク", systemImage: "checklist") }
                .tag(AppTab.tasks)
            MoreScreen()
                .modifier(BetaTabViewport(enabled: beta, color: Color(.systemGroupedBackground)))
                .modifier(DockTabBar(hidden: router.tabBarHidden))
                .tabItem { Label("その他", systemImage: "ellipsis") }
                .tag(AppTab.more)
        }
        // 下にスクロールしたらタブバーを小さく（画面を広く使う。iOS 26 以降）
        .modifier(MinimizeTabBarOnScroll())
        .modifier(MyTimeControlAccessory(audio: audio, isPresented: $router.showControlCenter))
        .environment(router)
        .environment(audio)
        .task {
            // Legacy "today" selections migrate without retaining a second Today destination.
            _ = model.ensureBelongingsCatalog()
            audio.replaceSchedule(events: audioEvents, tasks: model.tasks)
        }
        // タブバーを下へ沈める・浮かばせる（ドックと同じ）
        .onChange(of: router.tabBarHidden) { _, hidden in TabBarSlider.set(hidden: hidden, reduceMotion: reduceMotion) }
        .onChange(of: router.tab) { _, tab in
            lastTab = tab.rawValue
            // ほかのタブへ移ったら、タブバーはいつも出す。カレンダーの Smart HDR も開いた形に戻す
            if router.tabBarHidden { withAnimation(DockTabBar.motion) { router.tabBarHidden = false } }
            router.calendarHeaderFolded = false
        }
        .onChange(of: router.stack.isEmpty) { _, empty in
            if !empty && router.tabBarHidden { withAnimation(DockTabBar.motion) { router.tabBarHidden = false } }
        }
        // 画面を進めた・戻ったときも、タブバーは出す（隠れたまま戻れなくならないように）
        .onChange(of: router.tasksPath) { _, _ in if router.tabBarHidden { withAnimation(DockTabBar.motion) { router.tabBarHidden = false } } }
        .onChange(of: router.morePath) { _, _ in if router.tabBarHidden { withAnimation(DockTabBar.motion) { router.tabBarHidden = false } } }
        .onChange(of: beta) { model.scheduleNotifications() }
        // 予定・タスクが変わったら、押した直後の動きが終わってから案内を作り直す（続けて変わった分は1回にまとめる）
        .task(id: model.departureRevision) {
            try? await Task.sleep(for: .milliseconds(400))
            if !Task.isCancelled { audio.replaceSchedule(events: audioEvents, tasks: model.tasks) }
        }
        .onChange(of: model.pendingMorningCompletion?.id) { _, _ in presentPendingMorningBelongings() }
        .onChange(of: router.stack.isEmpty) { _, empty in if empty { presentPendingMorningBelongings() } }
        .onChange(of: router.showControlCenter) { _, shown in if !shown { presentPendingMorningBelongings() } }
        // 秒の表示：iOS の時計のすぐ下のすき間（ステータスバーとナビゲーションバーの間）。どこにも重ならない
        .overlay(alignment: .topLeading) { SecondsAccessory() }
    }

    var body: some View {
        // 集中モードの画面を小さくしている間は、いちばん上に1行（下の画面をその分だけ下げる。ボタンに重ねない）
        VStack(spacing: 0) {
            FocusBar()
            RunningBar().environment(router)
            tabsCore
        }
        .background(Color(.systemGroupedBackground))
        // 朝・夜・持ち物確認・タスクの開始の前に、音と数字の数え下げ（開いているとき）
        .background { CountdownDriver() }
        .overlay { CountdownOverlay().environment(router) }
        #if DEBUG
        // 開発用：起動引数 `-route planAssist|settings` `-tab home|calendar|tasks|review` で画面を直接開く（UI テスト・スクリーンショット用）
        .task {
            let args = ProcessInfo.processInfo.arguments
            if let i = args.firstIndex(of: "-tab"), i + 1 < args.count {
                switch args[i + 1] {
                case "home": router.tab = .home
                case "calendar": router.tab = .calendar
                case "tasks": router.tab = .tasks
                case "more": router.tab = .more
                case "review": router.openMore(.review)
                default: router.tab = .calendar
                }
            }
            // 開発用：起動引数 `-importFile <path>` で移行ファイルを読み込む（追加だけ）
            if let i = args.firstIndex(of: "-importFile"), i + 1 < args.count,
               let text = try? String(contentsOfFile: args[i + 1], encoding: .utf8),
               let file = try? DeviceTransfer.read(text) {
                model.perform { _ = try DeviceTransfer.importAddOnly(file, into: model.repo.store, now: model.now, newId: model.repo.newId) }
            }
            if let i = args.firstIndex(of: "-route"), i + 1 < args.count {
                try? await Task.sleep(for: .milliseconds(400))
                let route = args[i + 1]
                if args.contains("-inMemory"),
                   let center: TasksRoute = ["morning": .morning, "cleaning": .cleaning, "belongings": .belongings, "night": .night, "deviceControl": .deviceControl, "review": .review][route] {
                    router.openTasks(center)
                } else if route == "morningRun107" && args.contains("-inMemory") {
                    if model.startMorning() { router.openTasks(.morningRun) }
                } else if route == "intent107" && args.contains("-inMemory") {
                    model.startNight()
                    if let run = model.night.active {
                        let intent = NightStepIntent(action: "pause:\(run.id):\(run.index):running")
                        do {
                            _ = try await intent.perform()
                            // ロック画面の古いボタンを重ねて押しても再開しない。
                            _ = try await intent.perform()
                            model.reload()
                            router.openTasks(.nightRun)
                        } catch { model.errorMessage = error.localizedDescription }
                    }
                } else if route == "nightRun107" && args.contains("-inMemory") {
                    model.startNight()
                    router.openTasks(.nightRun)
                } else if route == "cash107" && args.contains("-inMemory") {
                    var task = MTTask.make(title: "会費を現金で支払う", now: model.now)
                    task.kind = .check
                    task.checkAt = model.now + 5 * MINUTE
                    task.extra = .object(["spec": .object(["type": .string("payment"), "details": .object(["amount": .number(1500), "cash": .bool(true)])])])
                    model.perform {
                        try model.repo.saveEverydayBelongings([BelongingItem(name: "財布")], enabled: true)
                        try model.repo.saveTask(task, isNew: true, belongings: [BelongingItem(name: "財布")])
                    }
                    router.openTasks(.belongings)
                } else if route == "recurEvent" {
                    // 毎日の繰り返しの予定を作って、明日の回を開く（中止の確認用）
                    let d0 = model.time.startOfDay(model.now)
                    var e = MTEvent.make(title: "毎日のゼミ", calendarId: MTCalendar.selfId, start: d0 + 10 * HOUR, end: d0 + 11 * HOUR, now: model.now, id: "recur-test")
                    e.recurrence = .init(freq: .daily)
                    model.perform { try model.repo.saveEvent(e, isNew: true) }
                    router.open(.event("recur-test@\(model.time.addDays(d0, 1) + 10 * HOUR)"))
                } else if route == "subSchedule" && args.contains("-inMemory") {
                    // 詳細スケジュールの入った、いま最中の予定（見た目の確認用）
                    let s0 = model.now / (5 * MINUTE) * (5 * MINUTE) - 35 * MINUTE
                    var e = MTEvent.make(title: "研究発表会", calendarId: MTCalendar.selfId, start: s0, end: s0 + 2 * HOUR, now: model.now, id: "sub-test")
                    let xs: [SubItem] = [
                        .init(id: "s1", lane: .event, title: "受付", startMin: 0, endMin: 15),
                        .init(id: "s2", lane: .event, title: "開会のあいさつ", startMin: 15, endMin: 25),
                        .init(id: "s3", lane: .event, title: "発表（1人目）", startMin: 25, endMin: 50, place: "大講義室"),
                        .init(id: "s4", lane: .event, title: "発表（2人目）", startMin: 50, endMin: 75),
                        .init(id: "s5", lane: .event, title: "休憩", startMin: 75, endMin: 85),
                        .init(id: "s6", lane: .event, title: "質疑応答", startMin: 85, endMin: 120),
                        .init(id: "t1", lane: .task, title: "資料を開く", startMin: 0, endMin: 10, done: true),
                        .init(id: "t2", lane: .task, title: "メモを取る", startMin: 25, endMin: 75),
                        .init(id: "t3", lane: .task, title: "質問する", startMin: 90, endMin: 100),
                    ]
                    e.extra = SubSchedule.write(xs, into: .object(["place": .object(["name": .string("本館3階")])]))
                    model.perform { try model.repo.saveEvent(e, isNew: true) }
                    router.open(.event("sub-test"))
                } else if (route == "ride107" || route == "arrival107") && args.contains("-inMemory") {
                    let start = model.now - (route == "ride107" ? 21 : 30) * MINUTE
                    var event = MTEvent.make(title: "移動", calendarId: MTCalendar.selfId, start: start, end: start + HOUR, now: model.now, id: "single-ride")
                    let raw = """
                    [{"title":"四条河原町へ","startMin":20,"route":[{"mode":"市バス","line":"市バス46系統","from":"祇園","to":"四条河原町","minutes":13}]}]
                    """
                    if let list = try? JSONDecoder().decode(JSONValue.self, from: Data(raw.utf8)) {
                        event.extra = .object(["subSchedule": SubSchedule.tidied(list)])
                    }
                    model.perform { try model.repo.saveEvent(event, isNew: true) }
                    router.open(.event(event.id))
                } else if (route == "subRoute" || route == "subRouteNew") && args.contains("-inMemory") {
                    // 経路の入った、いま移動の最中の予定（見た目の確認用。AI から届いた形のまま入れる）
                    let s0 = model.now / (5 * MINUTE) * (5 * MINUTE) - 20 * MINUTE
                    var e = MTEvent.make(title: "四条で買い物", calendarId: MTCalendar.selfId, start: s0, end: s0 + 3 * HOUR, now: model.now, id: "route-test")
                    let raw = """
                    [{"id":"a","title":"集合","startMin":0,"endMin":10,"place":"正門"},
                     {"title":"四条へ移動","startMin":10,"route":{"fare":490,"legs":[
                       {"mode":"徒歩","from":"京都産業大学","to":"上賀茂神社前","minutes":4},
                       {"mode":"市バス","line":"市バス46系統","from":"上賀茂神社前","to":"北大路","headsign":"祇園行き","stops":9,"wait":3,"minutes":15},
                       {"line":"地下鉄烏丸線","from":"北大路","to":"四条","headsign":"竹田","platform":"1番線","wait":4,"minutes":10},
                       {"mode":"walk","to":"大丸京都店","minutes":3}]}},
                     {"id":"c","title":"買い物","startMin":60,"endMin":130,"place":"大丸京都店"},
                     {"title":"帰る","startMin":135,"route":[{"mode":"walk","from":"大丸京都店","to":"京都河原町","minutes":5},{"line":"阪急京都線","from":"京都河原町","to":"桂","headsign":"大阪梅田","platform":"1号線","stops":4,"wait":4,"minutes":10}]}]
                    """
                    let list = (try? JSONDecoder().decode(JSONValue.self, from: Data(raw.utf8))) ?? .array([])
                    e.extra = .object(["subSchedule": route == "subRoute" ? SubSchedule.tidied(list) : .array([])])
                    model.perform { try model.repo.saveEvent(e, isNew: true) }
                    router.open(.event("route-test"))
                } else if route == "newShift" && args.contains("-inMemory") {
                    // 勤務先が1つあるときの新しいシフト（場所と移動が最初から入るかの確認用）
                    var made: MTEmployer?
                    model.perform { made = try model.repo.saveEmployer(name: "テスト書店") }
                    if let id = made?.id { UserDefaults.standard.set([id: 25], forKey: Prefs.employerTravel) }
                    router.open(.editor(EditorSeed(kind: .event, spec: .shift)))
                } else if route == "newClass" && args.contains("-inMemory") {
                    router.open(.editor(EditorSeed(kind: .event, spec: .class, title: "線形代数")))
                } else if route == "newEvent" || route == "newTask" {
                    router.open(.editor(EditorSeed(kind: route == "newEvent" ? .event : .task)))
                } else {
                    router.sheet = ["planAssist": .planAssist, "settings": .settings, "inbox": .inbox][route]
                }
            }
        }
        #endif
        // Live Activity・ウィジェットから開く（mytime://event/ID・task/ID・checkpoint/ID・morning・cleaning）
        .onOpenURL { url in openDeepLink(url) }
        // 通知を押したとき（アプリが閉じていたときも、起動後に開く）
        .onReceive(NotificationCenter.default.publisher(for: .mytimeOpenLink)) { n in
            if let u = n.object as? URL { openDeepLink(u) }
        }
        .task { if let u = NotificationTapHandler.shared.takePending() { openDeepLink(u) } }
        // 保存先を開けずメモリ上で動いているときは、上に出し続ける（ふつうの保存と間違えないように）
        .safeAreaInset(edge: .top, spacing: 0) {
            if let f = model.storeFailure {
                Label("一時的なメモリ上で動いています。変更は保存されません。", systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote.weight(.semibold)).foregroundStyle(.white)
                    .frame(maxWidth: .infinity).padding(8)
                    .background(Color.orange)
                    .accessibilityHint(f)
            }
        }
        // 前面にある間は Live Activity を1分ごとに照合する。戻ったときにアラームも照合する
        .onChange(of: scenePhase, initial: true) { _, phase in
            model.chatGPT.scene(active: phase == .active, model: model)
            if phase == .active { audio.replaceSchedule(events: audioEvents, tasks: model.tasks) }
            audio.setForeground(phase == .active)
            // 戻ってきたときは、タブバーを必ず出した形にそろえる（iOS が置き直して見た目と食い違わないように）
            if phase == .active {
                router.tabBarHidden = false
                TabBarSlider.set(hidden: false, reduceMotion: true)
            }
            resume?.cancel()
            if phase == .active {
                // iOS がアプリを開く動きを止めないように、少し待ってから1つずつ進める
                resume = Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(350))
                    guard !Task.isCancelled else { return }
                    AutoCleanup.run(model: model); await Task.yield()
                    if let id = model.autoStartDueTasks() { router.offerRunning(taskId: id) }
                    await Task.yield()
                    model.autoPlaceMornings()
                    presentPendingMorningBelongings()
                    await Task.yield()
                    guard !Task.isCancelled else { return }
                    LiveActivityCoordinator.shared.startTicking(model: model)
                    await AlarmService.sync(model: model)
                }
            } else {
                LiveActivityCoordinator.shared.stopTicking()
            }
        }
        // 自動で開始するタスク：前面にある間は30秒ごとに、開始の時刻になったものを始める
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                if let id = model.autoStartDueTasks() { router.offerRunning(taskId: id) }
                router.closeStaleRun(model: model)
            }
        }
        .environment(\.zoomNamespace, zoomSpace)
        .sheet(item: router.level(0), onDismiss: { ZoomSheet.source = nil }) { _ in
            SheetHost(level: 0)
                .zoomTarget(in: zoomSpace)
                .environment(model)
                .environment(router)
        }
        // アラーム：開いているときは画面いっぱいに出して鳴らし続ける
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                // 本物のアラーム（AlarmKit）が鳴るときは、アプリ内の画面は出さない
                guard ringing == nil, !TaskAlarms.systemAlarmsActive else { continue }
                let now = model.now
                if let t = model.alertTasks.first(where: { t in
                    guard let at = NotificationScheduler.alarmTime(t) else { return false }
                    return at <= now && now - at < 60 * 1000 && !fired.contains("\(t.id)@\(at)")
                }) {
                    if let at = NotificationScheduler.alarmTime(t) { fired.insert("\(t.id)@\(at)") }
                    ringing = t
                }
            }
        }
        // Device Control：予定の時刻になったら集中モードを始める（20秒ごと・開いたとき・データが変わったとき）
        .task {
            while !Task.isCancelled {
                focus.reconcile(model: model)
                try? await Task.sleep(for: .seconds(20))
            }
        }
        .onChange(of: scenePhase, initial: true) { _, p in if p == .active { wakeGate.refresh(model: model); focus.reconcile(model: model) } }
        .onChange(of: focus.session?.id) { _, id in
            guard id != nil else { return }
            // 入力の途中は閉じない（閉じたあとに集中モードの画面を出す）
            if !router.isEditing { router.closeAll() }
            router.showControlCenter = false
        }
        // 全面の画面（アラーム・起きたかの確認・集中モード・実行中）は1か所でまとめて出す
        .modifier(RootCover(router: router, ringing: $ringing))
        // 操作のあとに画面下へ知らせは出さない。取り消しは iPhone を振る（純正アプリと同じ「シェイクで取り消す」）
        // VoiceOver の操作からも元に戻せる（振らなくてよい）
        .accessibilityAction(named: "直前の操作を元に戻す") { if model.toast?.undo != nil { showUndo = true } }
        .onReceive(NotificationCenter.default.publisher(for: .deviceDidShake)) { _ in
            // 朝の準備の画面では、振るのは「次の工程へ」に使う（取り消しは出さない）
            let morningShake = router.tab == .tasks && router.tasksPath.last == .morningRun && model.morning.active != nil && Prefs.bool(Prefs.morningShake, true)
            if !morningShake && model.toast?.undo != nil { showUndo = true }
        }
        .alert("取り消しますか？", isPresented: $showUndo, presenting: model.toast) { t in
            Button("取り消す") { t.undo?(); model.toast = nil }
            Button("キャンセル", role: .cancel) {}
        } message: { t in
            Text("直前の操作：\(t.text)")
        }
        .alert("できませんでした", isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
            Button("OK", role: .cancel) { model.errorMessage = nil }
        } message: {
            Text(model.errorMessage ?? "")
        }
        .preferredColorScheme(model.settings.theme == "dark" ? .dark : model.settings.theme == "light" ? .light : nil)
    }

    /// mytime:// のリンク（ロック画面・通知から）。対象が無い・形が正しくないときは今日の画面に戻すだけ（空の画面を重ねない）
    private func openDeepLink(_ url: URL) {
        guard url.scheme == "mytime" else { return }
        let id = url.pathComponents.dropFirst().first ?? ""
        let validId = !id.isEmpty && id.count < 200 && id.allSatisfy { $0.isLetter || $0.isNumber || "-_@.".contains($0) }
        router.closeAll()
        func fallback() {
            router.tab = .calendar
            Diagnostics.record("link", ok: false, "リンクの対象が見つかりませんでした")
        }
        switch url.host() ?? "" {
        case "event":
            let master = parseOccurrenceId(id)?.masterId ?? id
            guard validId, model.events.contains(where: { $0.id == master }) else { return fallback() }
            if showFocus(on: .event(id)) { return }
            router.tab = .calendar; router.open(.event(id))
        case "task":
            guard validId, model.tasks.contains(where: { $0.id == id }) else { return fallback() }
            if showFocus(on: .task(id)) { return }
            router.tab = .calendar; router.open(.task(id))
        case "running":
            // ロック画面の「実行中」：実行中の画面へ。もう終わっていれば詳細を開く
            guard validId else { return fallback() }
            if model.tasks.contains(where: { $0.id == id }) {
                if showFocus(on: .task(id)) { return }
                if model.runItem(.task(id)) != nil { router.openRunning(taskId: id) } else { router.open(.task(id)) }
            } else if model.events.contains(where: { $0.id == (parseOccurrenceId(id)?.masterId ?? id) }) {
                if showFocus(on: .event(id)) { return }
                if let e = model.runItem(.event(id))?.end, e > model.now { router.openRunning(occurrenceId: id) } else { router.open(.event(id)) }
            } else { return fallback() }
        case "checkpoint":
            guard validId, let c = model.checkpoints.first(where: { $0.id == id }) else { return fallback() }
            router.tab = .calendar; router.open(.checkpoint(c))
        case "route":
            // ロック画面の「経路」：予定の場所への経路を Apple マップで開く（アプリでは予定の詳細を出しておく）
            let master = parseOccurrenceId(id)?.masterId ?? id
            guard validId, let e = model.events.first(where: { $0.id == master }) else { return fallback() }
            router.tab = .calendar; router.open(.event(id))
            if let p = PlaceValue(e.extra?["place"]) ?? e.placeName.map({ PlaceValue(name: $0) }) {
                Task { await AppleMaps.openDirections(to: p) }
            }
        case "meeting":
            // ロック画面の「参加」：オンラインの会議を開く（アプリでは予定の詳細を出しておく）
            let master = parseOccurrenceId(id)?.masterId ?? id
            guard validId, let e = model.events.first(where: { $0.id == master }) else { return fallback() }
            router.tab = .calendar; router.open(.event(id))
            if let text = e.extra?["meetingUrl"]?.stringValue, let link = URL(string: text), link.scheme == "https" {
                UIApplication.shared.open(link)
            }
        case "morning": router.openTasks(model.morning.active != nil ? .morningRun : .morning)
        case "belongings": router.openTasks(.belongings)
        case "night": router.openTasks(model.night.active != nil ? .nightRun : .night)
        case "cleaning": router.openTasks(model.cleaning.active != nil ? .cleaningRun : .cleaning)
        case "payroll": router.openMore(.payroll)
        case "autodelete": router.openMore(.autoDelete)
        case "today", "calendar":
            router.tab = .calendar
            router.calendarDayRequest = model.now
        case "audio": router.showControlCenter = true
        case "focus": focus.reconcile(model: model); focus.minimized = false
        default: fallback()
        }
    }

    /// 集中モードの相手なら、詳細を重ねずに集中モードの画面を出す（詳細のシートの下に隠れてしまうため）
    private func showFocus(on target: RunTarget) -> Bool {
        focus.reconcile(model: model)
        guard focus.runTarget == target else { return false }
        focus.minimized = false
        return true
    }

    private var audioEvents: [EventOccurrence] {
        model.myEvents(from: model.time.startOfDay(model.now), to: model.time.addDays(model.now, 2))
    }

    private func presentPendingMorningBelongings() {
        guard scenePhase == .active, router.stack.isEmpty, !router.showControlCenter, ringing == nil,
              let pending = model.pendingMorningCompletion,
              let run = model.consumeMorningBelongings(runID: pending.id), let end = run.finishedAt else { return }
        // 朝を終える前に全部確認してあれば、もう一度たずねない
        if model.morningBagReady(on: end) { return }
        router.open(.morningBelongings(runID: run.id, finishedAt: end))
    }
}

/// embedded のときは外側のナビゲーションを使い、そうでなければ自分で NavigationStack を持つ
struct OptionalNavigationStack<Content: View>: View {
    var embedded: Bool
    @ViewBuilder var content: Content
    var body: some View {
        if embedded { content } else { NavigationStack { content } }
    }
}

/// 各画面の右上：追加（設定は「その他」タブ）
struct MainToolbar: ToolbarContent {
    @Environment(Router.self) private var router
    var addKind: EditorSeed.Kind = .task
    var body: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            // タップで追加、長押しで予定・タスクなどを選べる（iOS 標準の primaryAction 付きメニュー）
            Menu {
                Section {
                    Button("新しい予定", systemImage: "calendar") { router.open(.editor(EditorSeed(kind: .event))) }
                    Button("新しいタスク", systemImage: "checklist") { router.open(.editor(EditorSeed(kind: .task))) }
                    Button("新しいチェックポイント", systemImage: "flag.checkered") { router.open(.checkpoint(nil)) }
                }
                Section {
                    Button("予定の重なりと空きを見直す", systemImage: "calendar.badge.exclamationmark") { router.open(.planAssist) }
                }
            } label: {
                Image(systemName: "plus")
            } primaryAction: {
                router.open(.editor(EditorSeed(kind: addKind)))
            }
            .accessibilityLabel("追加")
            .accessibilityHint("長押しで予定・タスク・チェックポイントを選べます")
        }
    }
}

// MARK: シェイクで取り消す

extension Notification.Name {
    static let deviceDidShake = Notification.Name("deviceDidShake")
}

extension UIWindow {
    /// iPhone を振ったことを SwiftUI に知らせる（直前の操作の取り消しに使う）
    open override func motionEnded(_ motion: UIEvent.EventSubtype, with event: UIEvent?) {
        if motion == .motionShake { NotificationCenter.default.post(name: .deviceDidShake, object: nil) }
        super.motionEnded(motion, with: event)
    }
}

// MARK: アラーム


/// アラームの画面（時計アプリのアラームにならう）。止めるまで鳴らし、振動させる
struct AlarmView: View {
    @Environment(\.myTimeBeta) private var beta
    var task: MTTask
    /// 開始したとき（朝のタスクなら朝の準備の画面へ進む）
    var onStarted: (String) -> Void = { _ in }
    var onClose: () -> Void
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 24) {
                Spacer()
                Image(systemName: "alarm.fill")
                    .font(.system(size: 44, weight: .semibold))
                    .foregroundStyle(.orange)
                Text(Date(), format: .dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
                    .font(.system(size: 76, weight: .semibold, design: .rounded)).monospacedDigit().foregroundStyle(.white)
                Text(task.displayTitle(beta: beta)).font(.title2.weight(.semibold)).foregroundStyle(.white).multilineTextAlignment(.center).padding(.horizontal)
                Spacer()
                if task.kind == .do && task.status == .notStarted {
                    Button {
                        onClose()
                        model.startTask(task, router: router)
                    } label: {
                        Label("開始する", systemImage: "play.fill").font(.title3.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 60)
                            .background(Color.orange, in: Capsule()).foregroundStyle(.black)
                    }
                    .buttonStyle(PressableStyle())
                    .padding(.horizontal, 32)
                }
                Button(action: onClose) {
                    Text("止める").font(.title3.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 60)
                        .background(.white.opacity(0.18), in: Capsule()).foregroundStyle(.white)
                }
                .buttonStyle(PressableStyle())
                .padding(.horizontal, 32)
                .padding(.bottom, 40)
            }
        }
        // 止めるまで2秒ごとに音と振動
        .task {
            // 数え下げの開始の音が鳴り終わってから
            if Prefs.countdownPlan.enabled { try? await Task.sleep(for: .seconds(4)) }
            while !Task.isCancelled {
                AudioServicesPlayAlertSound(SystemSoundID(1005))
                AudioServicesPlaySystemSound(kSystemSoundID_Vibrate)
                try? await Task.sleep(for: .seconds(2))
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("アラーム \(task.title)")
    }
}


private struct BetaTabViewport: ViewModifier {
    let enabled: Bool
    let color: Color

    func body(content: Content) -> some View {
        if enabled {
            // The native tab bar floats over scroll views. Respect its safe-area boundary
            // at every scroll position, including while a list row is moving.
            VStack(spacing: 0) {
                content
                color.frame(height: 1)
                    .background(color, ignoresSafeAreaEdges: .bottom)
                    .accessibilityHidden(true)
            }
        } else {
            content
        }
    }
}

/// 下にスクロールするとタブバーを小さくまとめる（iOS 26 以降）。
struct MinimizeTabBarOnScroll: ViewModifier {
    @Environment(\.myTimeBeta) private var beta

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            // 「表示と動き」でオフにできる（いつも大きいまま）
            // 小さくして左に寄せる動きはやめ、下へ送ると下に隠す（DockTabBar）
            content.tabBarMinimizeBehavior(beta && Prefs.bool(Prefs.tabMinimize, false) ? .onScrollDown : .never)
        } else {
            content
        }
    }
}
