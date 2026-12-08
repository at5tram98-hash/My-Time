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

extension AppModel {
    /// その日に新しく作るときの開始：今日なら次のちょうどの時刻（23時まで）、ほかの日は9時
    func defaultStart(on day: EpochMs) -> EpochMs {
        let d = time.startOfDay(day)
        guard time.isSameDay(d, now) else { return d + 9 * HOUR }
        return min(d + 23 * HOUR, (now / HOUR + 1) * HOUR)
    }
}
