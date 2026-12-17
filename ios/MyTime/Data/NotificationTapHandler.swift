import Foundation
import UserNotifications

extension Notification.Name {
    static let mytimeOpenLink = Notification.Name("mytime.openLink")
}

/// 通知を押したときに、その予定・タスクの画面を開く（通知の userInfo["link"] の mytime:// を使う）
final class NotificationTapHandler: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    static let shared = NotificationTapHandler()
    private var pending: URL?

    /// 起動直後に1回だけ受け取る（アプリが閉じていたときに押された通知）
    func takePending() -> URL? { defer { pending = nil }; return pending }

    // 完了の知らせは必ずメインスレッドで返す。
    // async 版はバックグラウンドで完了を返すことがあり、UIKit が例外を出してアプリが落ちていた
    // （iPhone のクラッシュ記録 8件がすべてここ：_performBlockAfterCATransactionCommitSynchronizes）
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let link = (response.notification.request.content.userInfo["link"] as? String).flatMap(URL.init(string:))
        DispatchQueue.main.async { [weak self] in
            if let u = link {
                self?.pending = u
                NotificationCenter.default.post(name: .mytimeOpenLink, object: u)
            }
            completionHandler()
        }
    }

    /// アプリを開いている間も、バナーとして見せる
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        DispatchQueue.main.async { completionHandler([.banner, .sound, .list]) }
    }
}
