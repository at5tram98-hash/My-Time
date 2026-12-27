import SwiftUI
import MyTimeCore

/// 画面いっぱいに出すもの。一度に1つだけ（上から優先）：アラーム＞起きたかの確認＞集中モード＞実行中
enum CoverRoute: Equatable {
    case alarm(MTTask), wake, focus, running(RunTarget)

    var key: String {
        switch self {
        case .alarm(let t): return "alarm:\(t.id)"
        case .wake: return "wake"
        case .focus: return "focus"
        case .running(let t): return "running:\(t.id)"
        }
    }
}

/// 全面の画面を1か所で出し入れする。複数の fullScreenCover を並べると、重なったときに片方が出なくなるため
struct RootCover: ViewModifier {
    let router: Router
    @Binding var ringing: MTTask?
    @Environment(AppModel.self) private var model
    /// シートが閉じきったか（閉じる途中に全面の画面を出すと、出ないまま消えることがある）
    @State private var ready = false
    @State private var memo = RunItemMemo()
    private let focus = FocusMode.shared
    private let gate = WakeProofGate.shared

    private var blocked: Bool { !router.stack.isEmpty || router.showControlCenter }
    /// 実行中の相手がまだ続いているか（無ければ nil）
    private var alive: Bool? { router.running.map { memo.item($0, model: model) != nil } }

    private var route: CoverRoute? {
        guard ready, !blocked else { return nil }
        if let t = ringing { return .alarm(t) }
        if gate.presented { return .wake }
        if focus.session != nil, !focus.minimized { return .focus }
        if let t = router.running, !router.runningMinimized, t != focus.runTarget, alive == true { return .running(t) }
        return nil
    }

    func body(content: Content) -> some View {
        content
            .fullScreenCover(isPresented: Binding(get: { route != nil }, set: { if !$0, route == .wake { gate.presented = false } })) {
                CoverHost(route: route) { r in screen(r) }
                    .environment(model)
                    .environment(router)
            }
            .onChange(of: blocked, initial: true) { _, b in
                guard !b else { ready = false; return }
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(450))
                    if !blocked { ready = true }
                }
            }
            // 完了・取り消し・削除したら、画面も上の1行も片づける
            .onChange(of: alive) { _, a in if a == false { router.running = nil; router.runningMinimized = false } }
            .onChange(of: ringing?.id) { _, id in if id != nil, !router.isEditing { router.closeAll(); router.showControlCenter = false } }
    }

    @ViewBuilder
    private func screen(_ r: CoverRoute) -> some View {
        switch r {
        case .alarm(let t):
            AlarmView(task: t, onStarted: { router.taskStarted($0, model: model) }) { ringing = nil }
        case .wake:
            WakeProofView {
                if model.morning.active == nil { model.startMorning() }
                focus.minimized = true
                router.openTasks(model.morning.active != nil ? .morningRun : .morning)
            }
        case .focus:
            Group {
                if let t = focus.runTarget {
                    RunningView(target: t, locked: true, onMinimize: { focus.minimized = true }, onClose: {})
                } else {
                    FocusCover(onMinimize: { focus.minimized = true }, onSteps: openSteps)
                }
            }
            .onAppear { AlarmService.stopFocusAlarm() }
            .overlay { CountdownOverlay(compact: true) }
        case .running(let t):
            RunningView(target: t, onMinimize: { router.runningMinimized = true }, onClose: { router.running = nil }, onDetail: { openDetail(t) })
                .overlay { CountdownOverlay(compact: true) }
        }
    }

    /// 集中モードの朝・夜：工程の画面へ（制限は続く）
    private func openSteps() {
        focus.minimized = true
        if focus.session?.id.hasPrefix("night:") == true {
            if model.night.active == nil { model.startNight() }
            router.openTasks(.nightRun)
        } else {
            if model.morning.active == nil { model.startMorning() }
            router.openTasks(model.morning.active != nil ? .morningRun : .morning)
        }
    }

    private func openDetail(_ t: RunTarget) {
        router.runningMinimized = true
        Task { @MainActor in
            // 全面の画面が閉じてから、詳細を下から出す
            try? await Task.sleep(for: .milliseconds(450))
            switch t {
            case .task(let id): router.open(.task(id))
            case .event(let id): router.open(.event(id))
            }
        }
    }
}

/// 中身の入れ替え（アラーム→実行中など）は閉じずに切り替え、閉じる途中も最後の中身を出し続ける
private struct CoverHost<Screen: View>: View {
    var route: CoverRoute?
    @ViewBuilder var screen: (CoverRoute) -> Screen
    @State private var shown: CoverRoute?

    var body: some View {
        let r = route ?? shown
        ZStack {
            Color(.systemGroupedBackground).ignoresSafeArea()
            if let r { screen(r).id(r.key).transition(.opacity) }
        }
        .animation(Motion.sheet, value: r?.key)
        .onAppear { shown = route }
        .onChange(of: route) { _, new in if let new { shown = new } }
    }
}

extension Router {
    /// 作成・編集の途中か（勝手に閉じない）
    var isEditing: Bool { stack.contains { if case .editor = $0 { return true }; return false } }

    /// 終わりを30分過ぎた予定は、実行中の表示から外す
    func closeStaleRun(model: AppModel) {
        guard case .event(let id)? = running else { return }
        guard let end = model.runItem(.event(id))?.end, model.now < end + 30 * MINUTE else { running = nil; return }
    }
}
