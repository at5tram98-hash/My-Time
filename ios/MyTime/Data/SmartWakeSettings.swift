import Foundation
import MyTimeCore

enum SmartWakeSettings {
    static let daysKey = "beta.wake.days"
    static let leadKey = "beta.wake.lead"
    static let quietDayKey = "beta.wake.quietDay"
    static let awakeDayKey = "beta.wake.awakeDay"
    static let regularDaysKey = "morning.wake.days"
    static let regularLeadKey = "morning.wake.lead"
    static let regularQuietDayKey = "morning.wake.quietDay"
    static let regularAwakeDayKey = "morning.wokeDay"

    static func read(beta: Bool = false) -> WakeScheduleRule {
        let defaults = UserDefaults.standard
        let daysKey = beta ? Self.daysKey : regularDaysKey
        let leadKey = beta ? Self.leadKey : regularLeadKey
        let quietKey = beta ? quietDayKey : regularQuietDayKey
        let awakeKey = beta ? awakeDayKey : regularAwakeDayKey
        let days = defaults.object(forKey: daysKey) as? Int ?? 127
        let lead = defaults.object(forKey: leadKey) as? Int
        return WakeScheduleRule(weekdays: days, leadMinutes: lead,
                                quietDay: dayValue(defaults.double(forKey: quietKey)),
                                awakeAt: dayValue(defaults.double(forKey: awakeKey)))
    }

    private static func dayValue(_ value: Double) -> EpochMs? {
        // Missing and invalid preferences should never suppress an alarm.
        guard value.isFinite, value > 0, value < Double(EpochMs.max) else { return nil }
        return EpochMs(value)
    }
}
