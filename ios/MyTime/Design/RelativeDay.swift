import SwiftUI
import MyTimeCore

extension AppModel {
    /// 「今日 12月8日(火)」「明日 …」のように、近い日は言葉を前に添えた日付
    func relativeDayLabel(_ t: EpochMs) -> String {
        let d0 = time.startOfDay(now), d = time.startOfDay(t)
        let label = time.dayLabel(t)
        if d == d0 { return "今日 " + label }
        if d == time.addDays(d0, 1) { return "明日 " + label }
        if d == time.addDays(d0, -1) { return "昨日 " + label }
        return label
    }
}
