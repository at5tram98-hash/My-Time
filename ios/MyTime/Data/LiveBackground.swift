import Foundation
import BackgroundTasks

/// Live Activity と ChatGPT の次回更新をひとつのバックグラウンド更新にまとめる。
@MainActor
enum LiveBackground {
    static let id = "com.fujiiyuuki.mytime.live"
    private static let syncInterval: TimeInterval = 15 * 60
    private static var activityDate: Date?
    private static var chatGPTDate: Date?
    private static var submittedDate: Date?

    static func register(model: AppModel) {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: id, using: nil) { task in
            let refresh = Task { @MainActor in
                submittedDate = nil
                if let date = activityDate, date <= .now { activityDate = nil }
                chatGPTDate = nil
                setChatGPTEnabled(model.chatGPT.connected)

                guard !Task.isCancelled else {
                    task.setTaskCompleted(success: false)
                    return
                }
                model.reload()
                let synced = model.chatGPT.connected ? await model.chatGPT.sync(model) : true
                if !Task.isCancelled { await LiveActivityCoordinator.shared.reconcile(model: model, allowStarting: false) }
                // 予定が動いたかもしれないので、通知とアラームの予約し直しまで待つ（途中で止められて古い時刻の知らせが残らないように）
                if !Task.isCancelled { await NotificationScheduler.reschedule(model: model) }
                task.setTaskCompleted(success: synced && !Task.isCancelled)
            }
            task.expirationHandler = { refresh.cancel() }
        }
    }

    static func setChatGPTEnabled(_ enabled: Bool) {
        if enabled {
            // 画面の再表示や Live Activity の再計算では、予約済みの同期を先送りしない。
            if chatGPTDate == nil { chatGPTDate = Date(timeIntervalSinceNow: syncInterval) }
        } else {
            chatGPTDate = nil
        }
        schedule()
    }

    static func setActivityDate(_ date: Date?) {
        activityDate = date
        schedule()
    }

    private static func schedule() {
        guard let next = [activityDate, chatGPTDate].compactMap({ $0 }).min() else {
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: id)
            submittedDate = nil
            return
        }
        guard next != submittedDate else { return }
        let request = BGAppRefreshTaskRequest(identifier: id)
        request.earliestBeginDate = next
        do {
            try BGTaskScheduler.shared.submit(request)
            submittedDate = next
        } catch {
            Diagnostics.failure("chatgpt", error, context: "バックグラウンド更新を予約できませんでした")
        }
    }
}
