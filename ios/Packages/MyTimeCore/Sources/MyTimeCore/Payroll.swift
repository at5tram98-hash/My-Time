import Foundation

// MARK: - 勤務先の給与条件
//
// 勤務先（MTEmployer）のレコードに `pay` として足して保存する（Web 版は知らない項目を残したまま無視する）。
// 法令の最低限（労働基準法の休憩）と、勤務先独自の計算条件（端数・割増・交通費）は分けて扱う：
// 計算には勤務先の条件を使い、法令の最低限は「下回っていないか」の確認だけに使う。

public enum PayRounding: String, Codable, CaseIterable, Sendable {
    case floor, round, ceil
    public var label: String { self == .floor ? "切り捨て" : self == .round ? "四捨五入" : "切り上げ" }
    func apply(_ v: Double) -> Double { self == .floor ? v.rounded(.down) : self == .ceil ? v.rounded(.up) : v.rounded() }
}

public enum TransportMode: String, Codable, CaseIterable, Sendable {
    case none, perShift, oneWay, roundTrip, monthly
    public var label: String {
        switch self {
        case .none: return "なし"
        case .perShift: return "1勤務ごとに定額"
        case .oneWay: return "片道の運賃"
        case .roundTrip: return "往復の運賃"
        case .monthly: return "月ごとに定額"
        }
    }
}

/// 勤務が overMinutes を超えたら（inclusive なら以上なら）breakMinutes の休憩（いちばん長い時間に当てはまる条件を使う）
public struct BreakRule: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var overMinutes: Int
    public var breakMinutes: Int
    /// true：「○時間以上」／false：「○時間を超えたら」（勤務先の決まりに合わせる）
    public var inclusive: Bool
    public init(id: String = UUID().uuidString, overMinutes: Int, breakMinutes: Int, inclusive: Bool = false) {
        self.id = id; self.overMinutes = overMinutes; self.breakMinutes = breakMinutes; self.inclusive = inclusive
    }
    enum CodingKeys: String, CodingKey { case id, overMinutes, breakMinutes, inclusive }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(String.self, forKey: .id)) ?? UUID().uuidString
        overMinutes = try c.decode(Int.self, forKey: .overMinutes)
        breakMinutes = try c.decode(Int.self, forKey: .breakMinutes)
        inclusive = (try? c.decode(Bool.self, forKey: .inclusive)) ?? false
    }
    public func applies(_ scheduledMinutes: Int) -> Bool { inclusive ? scheduledMinutes >= overMinutes : scheduledMinutes > overMinutes }
}

/// 割増（勤務先の条件として登録する。率は 0.25 = 25%増し）
public struct PremiumRule: Codable, Hashable, Sendable, Identifiable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case overtime, night, weekday
        public var label: String { self == .overtime ? "時間外（1日の実働が超えた分）" : self == .night ? "深夜（時間帯）" : "曜日（土日など）" }
    }
    public var id: String
    public var kind: Kind
    public var rate: Double
    /// overtime：この分数を超えた実働
    public var thresholdMinutes: Int
    /// night：この時間帯（0時からの分。from > to は日をまたぐ）
    public var fromMinute: Int
    public var toMinute: Int
    /// weekday：0=日〜6=土
    public var weekdays: [Int]
    public init(id: String = UUID().uuidString, kind: Kind, rate: Double, thresholdMinutes: Int = 480, fromMinute: Int = 22 * 60, toMinute: Int = 5 * 60, weekdays: [Int] = [0, 6]) {
        self.id = id; self.kind = kind; self.rate = rate; self.thresholdMinutes = thresholdMinutes; self.fromMinute = fromMinute; self.toMinute = toMinute; self.weekdays = weekdays
    }
}

public struct WorkplaceCommute: Codable, Hashable, Sendable {
    public enum Method: String, Codable, CaseIterable, Sendable {
        case publicTransport, walking, driving
    }

    public var method: Method
    public var minutes: Int
    public var buffer: Int

    public init(method: Method = .publicTransport, minutes: Int = 30, buffer: Int = 10) {
        self.method = method
        self.minutes = minutes
        self.buffer = buffer
    }

    public var routeMinutes: Int { min(360, max(1, minutes)) }
    public var bufferMinutes: Int { min(120, max(0, buffer)) }
    public var totalMinutes: Int { routeMinutes + bufferMinutes }

    public func depart(for shiftStart: EpochMs) -> EpochMs {
        shiftStart - EpochMs(totalMinutes) * MINUTE
    }

    public func arrive(for shiftStart: EpochMs) -> EpochMs {
        shiftStart - EpochMs(bufferMinutes) * MINUTE
    }
}

public struct PayProfile: Codable, Hashable, Sendable {
    public var hourlyWage: Double?
    public var transportMode: TransportMode = .none
    /// 円（片道・往復のときは片道の運賃）
    public var transportAmount: Int = 0
    public var breakRules: [BreakRule] = []
    /// 締め日（0 = 月末、1〜28）
    public var closingDay: Int = 0
    /// 支給日（0 = 月末、1〜31）と、締めから何か月後か（翌月 = 1）
    public var paydayDay: Int = 25
    public var paydayMonthOffset: Int = 1
    /// 実働を何分単位にそろえるか（1 = 1分単位）
    public var unitMinutes: Int = 1
    public var unitRounding: PayRounding = .floor
    /// 円の端数
    public var yenRounding: PayRounding = .floor
    public var premiums: [PremiumRule] = []
    public var color: String = "#FF9F0A"
    public var symbol: String = "briefcase.fill"
    public var address: String = ""
    public var latitude: Double?
    public var longitude: Double?
    public var memo: String = ""
    public var commute: WorkplaceCommute?
    /// 勤務の何分前から Live Activity・通知で案内するか
    public var noticeMinutes: Int = 15

    public init() {}

    enum CodingKeys: String, CodingKey {
        case hourlyWage, transportMode, transportAmount, breakRules, closingDay, paydayDay, paydayMonthOffset, unitMinutes, unitRounding, yenRounding, premiums, color, symbol, address, latitude, longitude, memo, noticeMinutes, commute
    }

    /// 保存済みのデータに無い項目は既定値にする（古いデータ・Web 版のデータも読める）
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        hourlyWage = try c.decodeIfPresent(Double.self, forKey: .hourlyWage)
        transportMode = (try? c.decodeIfPresent(TransportMode.self, forKey: .transportMode)) ?? .none
        transportAmount = (try? c.decodeIfPresent(Int.self, forKey: .transportAmount)) ?? 0
        breakRules = (try? c.decodeIfPresent([BreakRule].self, forKey: .breakRules)) ?? []
        closingDay = (try? c.decodeIfPresent(Int.self, forKey: .closingDay)) ?? 0
        paydayDay = (try? c.decodeIfPresent(Int.self, forKey: .paydayDay)) ?? 25
        paydayMonthOffset = (try? c.decodeIfPresent(Int.self, forKey: .paydayMonthOffset)) ?? 1
        unitMinutes = max(1, (try? c.decodeIfPresent(Int.self, forKey: .unitMinutes)) ?? 1)
        unitRounding = (try? c.decodeIfPresent(PayRounding.self, forKey: .unitRounding)) ?? .floor
        yenRounding = (try? c.decodeIfPresent(PayRounding.self, forKey: .yenRounding)) ?? .floor
        premiums = (try? c.decodeIfPresent([PremiumRule].self, forKey: .premiums)) ?? []
        color = (try? c.decodeIfPresent(String.self, forKey: .color)) ?? "#FF9F0A"
        symbol = (try? c.decodeIfPresent(String.self, forKey: .symbol)) ?? "briefcase.fill"
        address = (try? c.decodeIfPresent(String.self, forKey: .address)) ?? ""
        latitude = try? c.decodeIfPresent(Double.self, forKey: .latitude)
        longitude = try? c.decodeIfPresent(Double.self, forKey: .longitude)
        commute = try? c.decodeIfPresent(WorkplaceCommute.self, forKey: .commute)
        memo = (try? c.decodeIfPresent(String.self, forKey: .memo)) ?? ""
        noticeMinutes = (try? c.decodeIfPresent(Int.self, forKey: .noticeMinutes)) ?? 15
    }
}

public extension MTEmployer {
    /// 勤務先の給与条件（未登録なら既定値）
    var pay: PayProfile {
        guard let v = raw["pay"], let p = try? JSONValue.decode(PayProfile.self, from: v) else { return PayProfile() }
        return p
    }
}

/// 法令（労働基準法第34条）の休憩の最低限：6時間を超えると45分、8時間を超えると60分
public func legalMinimumBreak(scheduledMinutes m: Int) -> Int { m > 480 ? 60 : m > 360 ? 45 : 0 }

/// 1回の勤務の計算結果
public struct ShiftPayResult: Equatable, Sendable {
    /// 予定（または実績）の拘束時間
    public var scheduledMinutes: Int
    public var breakMinutes: Int
    /// 単位の端数処理をしたあとの実働
    public var workMinutes: Int
    public var basePay: Int
    public var premiumPay: Int
    /// 給与（交通費を除く）
    public var pay: Int
    public var transport: Int
    public var total: Int { pay + transport }
    /// 勤務先の休憩が法令の最低限を下回る（計算は勤務先の条件のまま。確認を促すだけ）
    public var belowLegalBreak: Bool
}

public enum PayCalculator {
    /// 勤務詳細と期間集計の共通入口。勤務先に結び付かない単発分は予定の条件を使う。
    public static func shift(event: MTEvent, start: EpochMs, end: EpochMs, employer: MTEmployer?, time: DomainTime = .current) -> ShiftPayResult? {
        let d = event.extra?["spec"]?["details"]
        var profile = employer?.pay ?? PayProfile()
        // 旧版の未移行分は勤務先の時給が空のときだけ読む。次の予定保存時に勤務先へ移す。
        if profile.hourlyWage == nil { profile.hourlyWage = d?["hourlyWage"]?.doubleValue }
        if employer == nil {
            profile.transportMode = .perShift
            profile.transportAmount = Int(d?["transportFee"]?.intValue ?? 0)
            profile.yenRounding = .round
        }
        return shift(start: start, end: end, profile: profile, breakOverride: d?["breakMinutes"]?.intValue.map(Int.init),
                     nightBreak: d?["nightBreakMinutes"]?.intValue.map(Int.init), time: time)
    }

    /// 1回の勤務。breakOverride：その予定に休憩が入力されていればそれを使う
    public static func shift(start: EpochMs, end: EpochMs, profile p: PayProfile, breakOverride: Int? = nil, nightBreak: Int? = nil, time: DomainTime = .current) -> ShiftPayResult? {
        let (elapsed, overflow) = end.subtractingReportingOverflow(start)
        guard !overflow, elapsed >= MINUTE else { return nil }
        let scheduled = Int(elapsed / MINUTE)
        let ruleBreak = p.breakRules.filter { $0.overMinutes >= 0 && $0.breakMinutes >= 0 && $0.applies(scheduled) }
            .max { ($0.overMinutes, $0.breakMinutes) < ($1.overMinutes, $1.breakMinutes) }?.breakMinutes ?? 0
        let brk = min(scheduled, max(0, breakOverride ?? ruleBreak))
        let unit = max(1, p.unitMinutes)
        guard let units = Int(exactly: p.unitRounding.apply(Double(scheduled - brk) / Double(unit))) else { return nil }
        let (work, workOverflow) = units.multipliedReportingOverflow(by: unit)
        guard !workOverflow else { return nil }
        let transport: Int
        let fare = max(0, p.transportAmount)
        switch p.transportMode {
        case .none, .monthly: transport = 0
        case .perShift, .oneWay: transport = fare
        case .roundTrip:
            let (roundTrip, overflow) = fare.multipliedReportingOverflow(by: 2)
            guard !overflow else { return nil }
            transport = roundTrip
        }
        guard let wage = p.hourlyWage, wage.isFinite, wage >= 0 else {
            return ShiftPayResult(scheduledMinutes: scheduled, breakMinutes: brk, workMinutes: work, basePay: 0, premiumPay: 0, pay: 0, transport: transport, belowLegalBreak: brk < legalMinimumBreak(scheduledMinutes: scheduled))
        }
        let perMinute = wage / 60
        let base = perMinute * Double(work)
        var premium = 0.0
        for r in p.premiums where r.rate.isFinite && r.rate >= 0 {
            switch r.kind {
            case .overtime:
                premium += perMinute * Double(max(0, work - max(0, r.thresholdMinutes))) * r.rate
            case .night:
                let overlap = nightOverlap(start: start, end: end, from: r.fromMinute, to: r.toMinute, time: time)
                // 内訳がない場合は深夜とそれ以外の時間で按分。明示した0分も尊重する。
                let estimate = Int((Double(brk) * Double(overlap) / Double(scheduled)).rounded())
                let rest = min(brk, overlap, max(brk - (scheduled - overlap), nightBreak ?? estimate))
                premium += perMinute * Double(min(work, overlap - rest)) * r.rate
            case .weekday:
                if r.weekdays.contains(time.weekday(start)) { premium += base * r.rate }
            }
        }
        guard let basePay = Int(exactly: p.yenRounding.apply(base)),
              let pay = Int(exactly: p.yenRounding.apply(base + premium)),
              pay <= Int.max - transport else { return nil }
        return ShiftPayResult(scheduledMinutes: scheduled, breakMinutes: brk, workMinutes: work, basePay: basePay,
                              premiumPay: pay - basePay, pay: pay, transport: transport,
                              belowLegalBreak: brk < legalMinimumBreak(scheduledMinutes: scheduled))
    }

    /// 勤務と、毎日の時間帯（from〜to。from > to は日をまたぐ）が重なる分数
    static func nightOverlap(start: EpochMs, end: EpochMs, from: Int, to: Int, time: DomainTime) -> Int {
        guard (0..<1_440).contains(from), (0...1_440).contains(to), from != to else { return 0 }
        var total: EpochMs = 0
        var day = time.addDays(time.startOfDay(start), -1)
        while day < end {
            let nextDay = time.addDays(day, 1)
            let windowStart = time.at(day: day, hour: from / 60, minute: from % 60)
            let windowEnd = time.at(day: from < to ? day : nextDay, hour: to / 60, minute: to % 60)
            total += max(0, min(end, windowEnd) - max(start, windowStart))
            day = nextDay
        }
        return Int(total / MINUTE)
    }
}

// MARK: - 締め日と支給日

public struct PayPeriod: Equatable, Hashable, Sendable {
    /// 期間の始まり（含む）と締め日の翌日0時（含まない）
    public var from: EpochMs
    public var to: EpochMs
    /// 締め日（その日の0時）
    public var closing: EpochMs
    public var payday: EpochMs
}

public enum PaySchedule {
    /// その月の d 日（0 = 月末。月の日数を超えたら月末）
    static func dayOfMonth(_ monthAnyDay: EpochMs, _ d: Int, time: DomainTime) -> EpochMs {
        let date = time.date(monthAnyDay)
        let comps = time.calendar.dateComponents([.year, .month], from: date)
        let first = time.calendar.date(from: comps)!
        let days = time.calendar.range(of: .day, in: .month, for: first)!.count
        let day = d <= 0 ? days : min(d, days)
        return time.ms(time.calendar.date(byAdding: .day, value: day - 1, to: first)!)
    }

    /// その日の勤務が入る締めの期間
    public static func period(containing t: EpochMs, profile p: PayProfile, time: DomainTime = .current) -> PayPeriod {
        let day = time.startOfDay(t)
        var closing = dayOfMonth(day, p.closingDay, time: time)
        if day > closing { closing = dayOfMonth(time.addMonths(dayOfMonth(day, 1, time: time), 1), p.closingDay, time: time) }
        let prevClosing = dayOfMonth(time.addMonths(dayOfMonth(closing, 1, time: time), -1), p.closingDay, time: time)
        return PayPeriod(from: time.addDays(prevClosing, 1), to: time.addDays(closing, 1), closing: closing,
                         payday: payday(forClosing: closing, profile: p, time: time))
    }

    public static func payday(forClosing closing: EpochMs, profile: PayProfile, time: DomainTime = .current) -> EpochMs {
        let offset = min(12, max(0, profile.paydayMonthOffset))
        let payMonth = time.addMonths(dayOfMonth(closing, 1, time: time), offset)
        return dayOfMonth(payMonth, profile.paydayDay, time: time)
    }

    /// now 以降で最初の支給日の期間（今日が支給日なら今日）
    public static func nextPayPeriod(after now: EpochMs, profile p: PayProfile, time: DomainTime = .current) -> PayPeriod {
        let today = time.startOfDay(now)
        // 支給は締めの数か月後なので、何か月か前の期間から順に探す
        let offset = min(12, max(0, p.paydayMonthOffset))
        var probe = time.addMonths(today, -(offset + 1))
        for _ in 0..<(offset + 4) {
            let per = period(containing: probe, profile: p, time: time)
            if per.payday >= today { return per }
            probe = per.to
        }
        return period(containing: today, profile: p, time: time)
    }
}

/// 給与明細などで確定した額（期間＝締め日で1件）
public struct ConfirmedPay: Codable, Equatable, Sendable, Identifiable {
    public var id: String { "\(employerId)@\(closing)" }
    public var employerId: String
    public var closing: EpochMs
    public var amount: Int
    public var confirmedAt: EpochMs
    public init(employerId: String, closing: EpochMs, amount: Int, confirmedAt: EpochMs) { self.employerId = employerId; self.closing = closing; self.amount = amount; self.confirmedAt = confirmedAt }
}

/// 1回の勤務の見込みと実績
public struct ShiftLine: Equatable, Sendable, Identifiable {
    public var id: String
    public var employerId: String
    public var title: String
    public var start: EpochMs
    public var end: EpochMs
    public var planned: ShiftPayResult
    public var best: ShiftPayResult { planned }
}

public struct PayrollSummary: Equatable, Sendable {
    public var total: Int
    public var workMinutes: Int
    public var shifts: Int
}

public enum Payroll {
    /// 勤務先の勤務（予定）を計算する
    public static func lines(occurrences: [EventOccurrence], employers: [MTEmployer], time: DomainTime = .current) -> [ShiftLine] {
        let byId = Dictionary(employers.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var seen = Set<String>()
        return occurrences.sorted { ($0.start, $0.id) < ($1.start, $1.id) }.compactMap { o in
            guard !o.event.allDay, !o.isStruck, o.event.specType == nil || o.event.specType == .shift, seen.insert(o.id).inserted,
                  let eid = o.event.employerId, let emp = byId[eid] else { return nil }
            guard let planned = PayCalculator.shift(event: o.event, start: o.start, end: o.end, employer: emp, time: time) else { return nil }
            return ShiftLine(id: o.id, employerId: eid, title: o.title, start: o.start, end: o.end, planned: planned)
        }
    }

    public static func summary(_ lines: [ShiftLine]) -> PayrollSummary {
        PayrollSummary(total: lines.reduce(0) { addNonnegative($0, $1.best.total) },
                       workMinutes: lines.reduce(0) { addNonnegative($0, $1.best.workMinutes) }, shifts: lines.count)
    }

    /// 期間の合計。月ごとの定額の交通費は、期間に勤務が1回でもあれば1回だけ足す
    public static func periodTotal(_ lines: [ShiftLine], profile: PayProfile) -> Int {
        let s = summary(lines).total
        return addNonnegative(s, profile.transportMode == .monthly && !lines.isEmpty ? profile.transportAmount : 0)
    }

    private static func addNonnegative(_ total: Int, _ amount: Int) -> Int {
        let (next, overflow) = total.addingReportingOverflow(max(0, amount))
        return overflow ? Int.max : next
    }
}

// MARK: - MyMoney など外部へ渡すための形（いまは書き出しだけ。自動送信はしない）

public func parsePayrollAmount(_ text: String) -> Int? {
    let normalized = text.folding(options: .widthInsensitive, locale: Locale(identifier: "ja_JP"))
        .trimmingCharacters(in: .whitespacesAndNewlines)
    var amount = normalized
    if amount.hasPrefix("¥") { amount.removeFirst() }
    if amount.hasSuffix("円") { amount.removeLast() }
    let groups = amount.split(separator: ",", omittingEmptySubsequences: false)
    guard groups.allSatisfy({ !$0.isEmpty && $0.utf8.allSatisfy { (0x30...0x39).contains($0) } }) else { return nil }
    if groups.count > 1 {
        guard (1...3).contains(groups[0].count), groups.dropFirst().allSatisfy({ $0.count == 3 }) else { return nil }
    }
    return Int(groups.joined())
}

public struct PayrollExport: Codable, Equatable, Sendable {
    public struct Employer: Codable, Equatable, Sendable {
        public var id: String; public var name: String
        public init(id: String, name: String) { self.id = id; self.name = name }
    }
    public struct Shift: Codable, Equatable, Sendable {
        public var id: String; public var employerId: String; public var start: EpochMs; public var end: EpochMs
        public var workMinutes: Int; public var pay: Int; public var transport: Int
        public init(id: String, employerId: String, start: EpochMs, end: EpochMs, workMinutes: Int, pay: Int, transport: Int) {
            self.id = id; self.employerId = employerId; self.start = start; self.end = end; self.workMinutes = workMinutes; self.pay = pay; self.transport = transport
        }
    }
    public struct Period: Codable, Equatable, Sendable {
        public var employerId: String; public var closing: EpochMs; public var payday: EpochMs
        public var predicted: Int; public var confirmedAmount: Int?
        public init(employerId: String, closing: EpochMs, payday: EpochMs, predicted: Int, confirmedAmount: Int?) {
            self.employerId = employerId; self.closing = closing; self.payday = payday; self.predicted = predicted; self.confirmedAmount = confirmedAmount
        }
    }
    public var schema = "mytime.payroll.v1"
    public var exportedAt: EpochMs
    public var employers: [Employer]
    public var shifts: [Shift]
    public var periods: [Period]
    public init(exportedAt: EpochMs, employers: [Employer], shifts: [Shift], periods: [Period]) {
        self.exportedAt = exportedAt; self.employers = employers; self.shifts = shifts; self.periods = periods
    }
}

public extension PayrollExport {
    /// The selected dates bound which shifts are listed. Payment estimates use the full closing period.
    static func selected(employers: [MTEmployer], lines: [ShiftLine], confirmed: [ConfirmedPay], from: EpochMs, to: EpochMs,
                         now: EpochMs, includeShifts: Bool, time: DomainTime = .current) -> PayrollExport {
        let employers = employers.sorted { ($0.name, $0.id) < ($1.name, $1.id) }
        let employees = Set(employers.map(\.id))
        let eligibleLines = lines.filter { employees.contains($0.employerId) }
        let selectedLines = eligibleLines.filter { $0.start >= from && $0.start < to }
        let selectedShifts = includeShifts ? selectedLines.map {
            Shift(id: $0.id, employerId: $0.employerId, start: $0.start, end: $0.end,
                  workMinutes: $0.best.workMinutes, pay: $0.best.pay, transport: $0.best.transport)
        } : []
        let linesByEmployer = Dictionary(grouping: eligibleLines, by: \.employerId)
        let selectedByEmployer = Dictionary(grouping: selectedLines, by: \.employerId)
        let confirmedByEmployer = Dictionary(grouping: confirmed, by: \.employerId)
        var periods: [Period] = []
        for employer in employers {
            let profile = employer.pay
            let pay = Dictionary((confirmedByEmployer[employer.id] ?? []).map { ($0.closing, $0) }, uniquingKeysWith: {
                $0.confirmedAt >= $1.confirmedAt ? $0 : $1
            })
            let represented = Set((selectedByEmployer[employer.id] ?? []).map {
                PaySchedule.period(containing: $0.start, profile: profile, time: time).closing
            })
            let closings = represented.union(pay.keys.filter { $0 >= from && $0 < to })
            let ownLines = linesByEmployer[employer.id] ?? []
            for closing in closings.sorted() {
                let period = PaySchedule.period(containing: closing, profile: profile, time: time)
                let periodLines = period.closing == closing ? ownLines.filter { $0.start >= period.from && $0.start < period.to } : []
                periods.append(.init(employerId: employer.id, closing: closing,
                                     payday: PaySchedule.payday(forClosing: closing, profile: profile, time: time),
                                     predicted: Payroll.periodTotal(periodLines, profile: profile),
                                     confirmedAmount: pay[closing]?.amount))
            }
        }
        return PayrollExport(exportedAt: now, employers: employers.map { .init(id: $0.id, name: $0.name) },
                             shifts: selectedShifts.sorted { ($0.start, $0.id) < ($1.start, $1.id) },
                             periods: periods.sorted { ($0.payday, $0.employerId) < ($1.payday, $1.employerId) })
    }
}
