import SwiftUI
import SwiftData
import UserNotifications

@main
struct MyTimeApp: App {
    private let container: ModelContainer
    @State private var model: AppModel
    @State private var betaSettings: BetaSettings

    init() {
        // 画面の一番上（時計のあたり）を押しても、一番上まで戻さない（時間軸の位置が急に飛ばないように）
        UIScrollView.appearance().scrollsToTop = false
        // UI テスト・スクリーンショット用：起動引数 -inMemory で端末のデータに触れずに起動する
        let inMemory = ProcessInfo.processInfo.arguments.contains("-inMemory")
        #if DEBUG
        if inMemory, ProcessInfo.processInfo.arguments.contains("-resetTestPreferences"), let bundleID = Bundle.main.bundleIdentifier {
            UserDefaults.standard.removePersistentDomain(forName: bundleID)
            UserDefaults.standard.removePersistentDomain(forName: FocusShared.groupID)
            FocusShared.defaults.removePersistentDomain(forName: FocusShared.groupID)
        }
        #endif
        let storage = LiveStorage.shared
        container = storage.container
        let model = storage.model
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if inMemory && (args.contains("-v4Fixture") || args.contains("-betaFixture") || args.contains("-liveEventFixture") || args.contains("-busyFixture") || args.contains("-tripFixture") || args.contains("-dayFixture")) {
            do {
                // -liveEventFixture だけのときは、ふつうの予定1件だけ（授業などは入れない）
                if args.contains("-v4Fixture") || args.contains("-betaFixture") { try V4PreviewData.install(in: model) }
                if ProcessInfo.processInfo.arguments.contains("-betaFixture") {
                    try V4PreviewData.installBeta(in: model)
                }
                if ProcessInfo.processInfo.arguments.contains("-liveEventFixture") {
                    try V4PreviewData.installLiveEvent(in: model)
                }
                if args.contains("-busyFixture") { try V4PreviewData.installBusy(in: model) }
                if args.contains("-tripFixture") { try V4PreviewData.installTrip(in: model) }
                if args.contains("-dayFixture") {
                    let i = args.firstIndex(of: "-scene")
                    try V4PreviewData.installLiveDay(in: model, scene: i.flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } ?? "nap")
                }
                if args.contains("-focusSoon") { try V4PreviewData.installFocus(in: model, soon: true) }
                if args.contains("-focusFixture") { try V4PreviewData.installFocus(in: model) }
                // 見た目の確認用：明るい・暗いを指定する
                if let i = args.firstIndex(of: "-theme"), i + 1 < args.count { model.updateSettings { $0.theme = args[i + 1] } }
                if ProcessInfo.processInfo.arguments.contains("-morningDoneFixture") {
                    try V4PreviewData.installMorningDone(in: model)
                }
                if ProcessInfo.processInfo.arguments.contains("-dayPlanFixture") {
                    try V4PreviewData.installDayPlan(in: model, stale: ProcessInfo.processInfo.arguments.contains("-staleDayPlan"))
                }
            }
            catch { model.errorMessage = "テストデータの準備に失敗しました：\(error.localizedDescription)" }
        }
        #endif
        _model = State(initialValue: model)
        _betaSettings = State(initialValue: BetaSettings())
        // 通知を押したときの受け口（起動の最初に設定しないと、閉じていたときの通知を受け取れない）
        UNUserNotificationCenter.current().delegate = NotificationTapHandler.shared
        // 閉じている間の Live Activity の更新（移動の区間の切り替わりなど）
        LiveBackground.register(model: model)
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .environment(betaSettings)
                .environment(\.myTimeBeta, betaSettings.enabled)
                .modelContainer(container)
        }
    }
}

/// App と LiveActivityIntent のどちらが先に呼ばれても、同じ保存先を一度だけ開く。
@MainActor
final class LiveStorage {
    static let shared = LiveStorage()
    let container: ModelContainer
    let model: AppModel

    private init() {
        let inMemory = ProcessInfo.processInfo.arguments.contains("-inMemory")
        var failure: String?
        do {
            container = try MyTimeSchema.container(inMemory: inMemory)
        } catch {
            // 保存先を開けない場合も、データを消さずにメモリ上で起動し、理由を表示する
            failure = "保存先を開けなかったため、一時的なメモリ上で起動しました。この状態の変更は保存されません。（\(error.localizedDescription)）"
            container = try! MyTimeSchema.container(inMemory: true)
        }
        let model = AppModel.live(container: container)
        model.errorMessage = failure ?? model.errorMessage
        model.storeFailure = failure
        self.model = model
    }
}
