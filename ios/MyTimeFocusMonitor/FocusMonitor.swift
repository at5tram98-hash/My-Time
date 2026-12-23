import DeviceActivity
import Foundation

/// 予定の時刻になると iOS が起こす拡張。MyTime を閉じていても、ここで制限を始める。
/// 解除はしない（「作業完了」を押したときに、アプリが解除する）。
final class FocusMonitor: DeviceActivityMonitor {
    override func intervalDidStart(for activity: DeviceActivityName) {
        super.intervalDidStart(for: activity)
        let now = Date().timeIntervalSince1970 * 1000
        guard let id = activity.focusID, FocusShared.done[id] == nil,
              let plan = FocusShared.plans.first(where: { $0.id == id }),
              now >= plan.start - 60_000, now < limit(plan) else { return }
        // すでに別の集中モードが続いていれば、そのまま（終えたあとにアプリが次を始める）
        if FocusShared.session == nil {
            FocusShared.session = FocusSession(id: plan.id, title: plan.title, startedAt: plan.start, until: plan.until)
        }
        FocusShield.apply()
    }

    /// 遅れて呼ばれたときに始めてよい時刻まで（アプリ側の FocusTarget.canStart と同じ決まり）
    private func limit(_ p: FocusPlan) -> Double {
        let until = p.until ?? p.start + 3_600_000
        return p.id.hasPrefix("event:") || p.id.hasPrefix("morning:") ? until : max(until, p.start + 7_200_000)
    }
}
