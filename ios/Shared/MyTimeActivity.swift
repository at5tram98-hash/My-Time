import Foundation
#if canImport(ActivityKit)
import ActivityKit
#endif
import AppIntents

/// Live Activity（ロック画面・ダイナミックアイランド）の共通の形。
/// アプリと Widget Extension の両方に入る（このフォルダは2つのターゲットで共有）。
/// 授業・バイト・朝・清掃・勉強・移動・タスク・チェックポイントを同じ形で表す。
#if canImport(ActivityKit)
struct MyTimeActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        /// 名前（授業名・「GU勤務」・今の工程）
        var title: String
        /// いちばん大きく出す文字（教室など。無ければ出さない）
        var headline: String?
        /// 時刻など（10:45〜12:15）
        var detail: String?
        /// この時刻までの残りを数える
        var countdownTo: Date?
        /// この時刻からの経過を数える（朝・勉強・清掃）
        var elapsedFrom: Date?
        /// 一時停止中は経過を止めて出す（秒）
        var pausedElapsed: Double?
        var progressDone: Int?
        var progressTotal: Int?
        /// 次の工程・次の箇所
        var next: String?
        /// 状態（出勤前・勤務中・一時停止など）
        var status: String?
        /// 終わる時刻（これを過ぎたら「終了」として出す）
        var endsAt: Date?
        var tint: String
        var symbol: String
        /// タップで開く画面（mytime://event/ID など）
        var url: String
        /// 「完了」ボタンを出すか（朝の工程）
        var canComplete: Bool
        /// ボタンの操作の対象（"朝のID:工程の番号"）。押したときにこの工程のままなら1回だけ進める（連打で飛ばさない）
        var token: String? = nil
        /// 種類ごとの短い表示（Compact の左・右。長い名前や住所を入れない）
        var compactLeading: String? = nil
        var compactTrailing: String? = nil
        /// 段階：before（開始前）/ active（進行中）/ run（自分で進めている）。時間がたつと表示側で次の段階に移る
        var phase: String? = nil
        /// 詳細スケジュールの「いま」と「次」（予定の中の予定）
        var subNow: String? = nil
        var subNext: String? = nil
        /// 経路か会議を開くリンク（mytime://route/ID → Apple マップの経路、mytime://meeting/ID → オンラインの会議）。
        /// Live Activity のリンクは自分のアプリに渡るので、https は直接入れない
        var routeURL: String? = nil
        /// 移動の段取り（家を出てから着くまでの区間）。時刻が来るとそれぞれの行の残りが0になる
        var legs: [LegState]? = nil
        /// この後に続くもの（授業中なら「次の授業」）。「グローバル経済 11:20・5201」のように短く
        var after: String? = nil
        /// 終わりを過ぎて延長している（予定より長く続けているタスクなど）
        var overrun: Bool? = nil
        /// 進んだ数（progressDone）のうち、スキップしたもの（朝の工程）
        var progressSkipped: Int? = nil
        /// 種類の名前を変えて出すとき（My Clock など。無ければ種類から決める）
        var kindName: String? = nil
        /// 移動の全部の区間が終わって着く時刻（endsAt は今の区間の終わり）
        var arriveAt: Date? = nil
        // ここから下は 10 で追加。無くても読める（前の版が作った表示もそのまま出せる）
        /// 配置（LiveLayout の rawValue。無ければ種類から決める。night は工程の配置で、夜のボタンを出す）
        var layout: String? = nil
        /// まだ用意していない持ち物の名前
        var items: [String]? = nil
        /// 実行中のタスクの始めた時刻と予定の終わり（残りと帯を出す）
        var startedAt: Date? = nil
        var plannedEnd: Date? = nil
        /// 一時停止・再開のボタンを出すか
        var canPause: Bool? = nil
        /// 数えない種類（休憩・食事など）。終わる時刻だけを出す（10.6）
        var quiet: Bool? = nil
    }

    /// 移動の1区間
    struct LegState: Codable, Hashable {
        var symbol: String
        var from: String
        var to: String
        var line: String?
        var depart: Date
        var arrive: Date
        var ride: Bool
    }

    /// 種類（LiveKind の rawValue）
    var kind: String
    /// 元の予定・タスクの ID（同じものは同じ ID）
    var sourceId: String
}
#endif

/// Live Activity のボタン（アプリの中で実行される）。
/// アプリの起動時（App の init）に handler を入れるので、ロック画面から押されてアプリが裏で起動したときも動く。
/// handler は永続の保存先に書き込み、成功したときだけ true を返す。
@MainActor
enum LiveActionRouter {
    static var handler: ((String, String) async -> Bool)?
}

struct LiveActionError: Error, CustomLocalizedStringResourceConvertible {
    var localizedStringResource: LocalizedStringResource { "操作を保存できませんでした。アプリを開いてもう一度お試しください。" }
}

/// 朝の工程を進める（完了・スキップ・戻る・一時停止）
struct MorningStepIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "朝の工程を進める"
    static var isDiscoverable = false

    @Parameter(title: "操作") var action: String

    init() {}
    init(action: String) { self.action = action }

    func perform() async throws -> some IntentResult {
        // 受け口が無い・保存に失敗したときは成功にしない
        guard let h = await LiveActionRouter.handler, await h("morning", action) else { throw LiveActionError() }
        return .result()
    }
}

/// 実行中のタスクを完了する
struct FinishTaskIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "タスクを完了する"
    static var isDiscoverable = false

    @Parameter(title: "タスク") var taskId: String

    init() {}
    init(taskId: String) { self.taskId = taskId }

    func perform() async throws -> some IntentResult {
        guard let h = await LiveActionRouter.handler, await h("finishTask", taskId) else { throw LiveActionError() }
        return .result()
    }
}

/// 夜の工程を進める（完了・スキップ・一時停止）
struct NightStepIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "夜の工程を進める"
    static var isDiscoverable = false

    @Parameter(title: "操作") var action: String

    init() {}
    init(action: String) { self.action = action }

    func perform() async throws -> some IntentResult {
        guard let h = await LiveActionRouter.handler, await h("night", action) else { throw LiveActionError() }
        return .result()
    }
}

/// 実行中のタスクを一時停止・再開する
struct TaskPauseIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "タスクを一時停止・再開する"
    static var isDiscoverable = false

    @Parameter(title: "タスク") var taskId: String
    @Parameter(title: "再開") var resume: Bool

    init() {}
    init(taskId: String, resume: Bool) { self.taskId = taskId; self.resume = resume }

    func perform() async throws -> some IntentResult {
        guard let h = await LiveActionRouter.handler, await h(resume ? "resumeTask" : "pauseTask", taskId) else { throw LiveActionError() }
        return .result()
    }
}

/// 色の文字（#RRGGBB）を数値に
enum HexColor {
    static func rgb(_ hex: String) -> (Double, Double, Double) {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return (0.04, 0.52, 1) }
        return (Double((v >> 16) & 0xFF) / 255, Double((v >> 8) & 0xFF) / 255, Double(v & 0xFF) / 255)
    }
}
