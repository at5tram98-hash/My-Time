import Foundation
import MyTimeCore

struct SmartWakeSettings {
    static let daysKey = "beta.wake.days"
    static let leadKey = "beta.wake.lead"
    static let quietDayKey = "beta.wake.quietDay"
    static let awakeDayKey = "beta.wake.awakeDay"
    var days: Int
    var leadMinutes: Int?
    var quietDay: EpochMs
    var awakeAt: EpochMs

    static func read() -> Self {
        let defaults = UserDefaults.standard
        let days = defaults.object(forKey: daysKey) as? Int ?? 127
        let lead = defaults.object(forKey: leadKey) as? Int ?? -1
        return Self(days: days, leadMinutes: lead >= 0 ? lead : nil,
                    quietDay: EpochMs(defaults.double(forKey: quietDayKey)),
                    awakeAt: EpochMs(defaults.double(forKey: awakeDayKey)))
    }

    func allows(_ day: EpochMs, time: DomainTime) -> Bool {
        days & (1 << time.weekday(day)) != 0 &&
        time.startOfDay(day) != quietDay &&
        (awakeAt == 0 || !time.isSameDay(awakeAt, day))
    }
}
