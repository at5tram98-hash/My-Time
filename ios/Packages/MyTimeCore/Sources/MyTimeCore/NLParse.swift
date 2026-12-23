import Foundation

// Web 版 nlparse.ts の移植：文章からの入力（端末内の規則で解釈する。外部の AI には送らない）。
// - 「明日は課題2つと買い物」のような文章から、予定・タスクの候補を複数作る。保存前に一画面で確認する。
// - 「夕方」「授業後」のような曖昧な時刻は候補とし、推定の根拠を必ず付ける（timeCertain = false）。
// - 「来週のバイト」は検索、「〜を1時間遅らせて」は変更、「今日の課題を移して」は再計画として扱う。
// 解釈できない部分は捨てずにタイトルに残す。

public struct ParseContext {
    public var now: EpochMs
    public var events: [EventOccurrence]
    public var tasks: [MTTask]
    public var subtasks: [MTSubtask]
    public var employers: [MTEmployer]
    public var opts: PlanOptions
    public var time: DomainTime
    public init(now: EpochMs, events: [EventOccurrence] = [], tasks: [MTTask] = [], subtasks: [MTSubtask] = [], employers: [MTEmployer] = [], opts: PlanOptions = .default, time: DomainTime = .current) {
        self.now = now; self.events = events; self.tasks = tasks; self.subtasks = subtasks; self.employers = employers; self.opts = opts; self.time = time
    }
}

public struct CandidateChild: Sendable, Hashable {
    public var title: String
    public var start: EpochMs
    public var end: EpochMs
}

public struct Candidate: Sendable, Hashable, Identifiable {
    public enum Entity: String, Sendable { case event, task }
    public var id: String
    public var entity: Entity
    public var spec: SpecTypeId?
    public var title: String
    public var start: EpochMs?
    public var end: EpochMs?
    /// 締切（「金曜までに」など）
    public var due: EpochMs?
    public var estimateMinutes: Int?
    /// 文章に時刻がはっきり書かれていたか。false は「候補」
    public var timeCertain: Bool
    /// どう読んだか（画面に出す根拠）
    public var reasons: [String]
    public var details: [String: JSONValue]
    public var allDay: Bool
    /// 予定の前に置く準備
    public var prep: [CandidateChild]
    /// 締切までの作業枠
    public var sessions: [CandidateChild]
    public var workplace: String?
    public var employerId: String?
}

public struct SearchQuery: Sendable, Equatable {
    public var from: EpochMs?
    public var to: EpochMs?
    public var words: [String]
    public var spec: SpecTypeId?
    public var label: String
    public var before: String?
}

public enum ParseResult: Sendable, Equatable {
    case create(candidates: [Candidate], notes: [String])
    case search(SearchQuery)
    case shift(target: SearchQuery, deltaMin: Int)
    case move(target: SearchQuery, toDay: EpochMs)
    case replan(day: EpochMs, spec: SpecTypeId?)
}

// MARK: - 文字の正規化

public func normalizeText(_ s: String) -> String {
    var out = ""
    for u in s.unicodeScalars {
        let v = u.value
        if (0xFF10...0xFF19).contains(v) || (0xFF21...0xFF3A).contains(v) || (0xFF41...0xFF5A).contains(v) { out.unicodeScalars.append(Unicode.Scalar(v - 0xFEE0)!) }
        else if u == "：" { out += ":" } else if u == "／" { out += "/" } else if u == "\u{3000}" { out += " " } else if u == "？" { out += "?" } else if u == "－" { out += "-" }
        else { out.unicodeScalars.append(u) }
    }
    out = Rx("(\\d)\\s*[~～〜－ー−]\\s*(?=\\d|午)").replaceAll(out, "$1〜")
    out = Rx("(?<=\\d)，(?=\\d)").replaceAll(out, ",")
    return out.trimmingCharacters(in: .whitespacesAndNewlines)
}

private let KANJI_NUM: [String: Int] = ["一": 1, "二": 2, "三": 3, "四": 4, "五": 5, "六": 6, "七": 7, "八": 8, "九": 9, "十": 10]
private let WD = Array("日月火水木金土").map(String.init)

private func ymd(_ y: Int, _ m: Int, _ d: Int, _ time: DomainTime) -> EpochMs {
    time.startOfDay(time.ms(time.calendar.date(from: DateComponents(year: y, month: m, day: d))!))
}

private let explicitDatePatterns = [
    Rx("(?<![\\d/])(\\d{4})年(\\d{1,2})月(\\d{1,2})日"),
    Rx("(?<![\\d/])(\\d{4})[-/](\\d{1,2})[-/](\\d{1,2})(?![\\d/])"),
]
private let shortDatePatterns = [
    Rx("(?<!\\d)(\\d{1,2})月(\\d{1,2})日"),
    Rx("(?<![\\d:/])(\\d{1,2})/(\\d{1,2})(?![\\d:/])"),
]
private let numberedDay = Rx("(?<![\\d月/])(\\d{1,2})日(?=に|まで|は|の|\\s|$|、)")

private func exactDate(year: Int, month: Int, day: Int, time: DomainTime) -> EpochMs? {
    guard (1...9999).contains(year), (1...12).contains(month), (1...31).contains(day),
          let date = time.calendar.date(from: DateComponents(year: year, month: month, day: day)) else { return nil }
    let components = time.calendar.dateComponents([.year, .month, .day], from: date)
    guard components.year == year, components.month == month, components.day == day else { return nil }
    return time.startOfDay(time.ms(date))
}

// MARK: - 日付

struct DateHit { var day: EpochMs; var label: String; var deadline: Bool; var rest: String }

func takeDate(_ s: String, now: EpochMs, time: DomainTime) -> DateHit? {
    let today = time.startOfDay(now)
    let c = time.calendar.dateComponents([.year, .month], from: time.date(today))
    let year = c.year!, month = c.month!
    let wd = time.weekday(today)
    func hit(_ match: RxMatch, day: EpochMs) -> DateHit {
        let after = match.after
        let deadline = Rx("^\\s*(まで|迄|締切|締め切り|〆切|期限)").test(after)
        let suffix = Rx("^\\s*(までに|まで|迄に|迄|締切|締め切り|〆切|期限)").replaceAll(after, "")
        let rest = match.before + Rx("^\\s*(は|に|の|、)").replaceAll(suffix, "")
        return DateHit(day: day, label: match.whole, deadline: deadline, rest: rest)
    }
    for pattern in explicitDatePatterns {
        if let match = pattern.match(s) {
            guard let year = match[1].flatMap(Int.init), let month = match[2].flatMap(Int.init),
                  let day = match[3].flatMap(Int.init), let date = exactDate(year: year, month: month, day: day, time: time) else { return nil }
            return hit(match, day: date)
        }
    }
    for pattern in shortDatePatterns {
        if let match = pattern.match(s) {
            guard let month = match[1].flatMap(Int.init), let day = match[2].flatMap(Int.init),
                  let date = exactDate(year: year, month: month, day: day, time: time) else { return nil }
            if date < time.addDays(today, -60),
               let upcoming = exactDate(year: year + 1, month: month, day: day, time: time) {
                return hit(match, day: upcoming)
            }
            return hit(match, day: date)
        }
    }
    let tries: [(Rx, (RxMatch) -> EpochMs?)] = [
        (Rx("(一昨日|おととい)"), { _ in time.addDays(today, -2) }),
        (Rx("(昨日|きのう)"), { _ in time.addDays(today, -1) }),
        (Rx("(明後日|あさって)"), { _ in time.addDays(today, 2) }),
        (Rx("(明日|あした|あす)"), { _ in time.addDays(today, 1) }),
        (Rx("(今日|きょう|本日|今夜|今晩)"), { _ in today }),
        (Rx("(再来週|来週|今週)?の?([日月火水木金土])曜日?"), { m in
            let w = WD.firstIndex(of: m[2]!)!
            let ws = time.addDays(today, -wd)
            switch m[1] {
            case "今週": return time.addDays(ws, w)
            case "来週": return time.addDays(ws, 7 + w)
            case "再来週": return time.addDays(ws, 14 + w)
            default: return time.addDays(today, (w - wd + 7) % 7)
            }
        }),
        (Rx("週末"), { _ in time.addDays(today, (6 - wd + 7) % 7) }),
        (numberedDay, { match in
            guard let day = match[1].flatMap(Int.init), (1...31).contains(day) else { return nil }
            for offset in 0...2 {
                let first = ymd(year, month, 1, time)
                let target = time.calendar.dateComponents([.year, .month], from: time.date(time.addMonths(first, offset)))
                if let y = target.year, let m = target.month,
                   let date = exactDate(year: y, month: m, day: day, time: time), date >= today {
                    return date
                }
            }
            return nil
        }),
    ]
    // 「今夜8時」：日付は今日、「夜」は時刻の読み取りへ渡す（朝8時にしない）
    if let m = Rx("(今夜|今晩)").match(s), Rx("^\\s*(は|に|の|、)?\\s*\\d{1,2}(:|時(?!間))").test(m.after) {
        var h = hit(m, day: today)
        h.rest = m.before + "夜" + Rx("^\\s*(は|に|の|、)").replaceAll(m.after, "")
        return h
    }
    for (pattern, date) in tries {
        guard let match = pattern.match(s) else { continue }
        if let day = date(match) { return hit(match, day: day) }
        return nil
    }
    return nil
}

private func hasExplicitDate(_ text: String) -> Bool {
    (explicitDatePatterns + shortDatePatterns + [numberedDay]).contains { $0.test(text) }
}

// MARK: - 時刻

struct TimeHit { var startMin: Int; var endMin: Int?; var certain: Bool; var reason: String?; var rest: String }

private let HM = "(午前|午後|朝|夜|夕方)?\\s*(?<!\\d)(\\d{1,2})(?::(\\d{2})|時(?:(\\d{1,2})分|(半))?)(?![\\d間])"
private let clockSyntax = Rx("(?<!\\d)\\d+(?::\\d+|時(?!間))")

private func toMin(_ ampm: String?, _ h: String, _ m1: String?, _ m2: String?, _ half: String?) -> (min: Int, guessed: Bool)? {
    guard var hour = Int(h), (0...24).contains(hour) else { return nil }
    let minute = m1.flatMap(Int.init) ?? m2.flatMap(Int.init) ?? (half != nil ? 30 : 0)
    guard (0..<60).contains(minute), hour != 24 || minute == 0 else { return nil }
    var guessed = false
    // 夜12時・夜1時は、その日の夜が明ける前（24時以降）
    if ampm == "夜" && (hour == 12 || hour < 5) { hour = hour == 12 ? 24 : hour + 24 }
    else if ampm == "午前" && hour == 12 { hour = 0 }
    else if (ampm == "午後" || ampm == "夜" || ampm == "夕方") && hour < 12 { hour += 12 }
    else if ampm == nil && (1...6).contains(hour) { hour += 12; guessed = true }
    return (hour * 60 + minute, guessed)
}

func takeTimes(_ s: String) -> TimeHit? {
    if let m = Rx("\(HM)\\s*(?:〜|-|から|より)\\s*(?:翌日?\\s*)?\(HM)(?:まで)?").match(s) {
        guard let a = toMin(m[1], m[2]!, m[3], m[4], m[5]), let endHour = m[7].flatMap(Int.init) else { return nil }
        let nextDay = m.whole.contains("翌")
        let assumed: String? = if nextDay || (a.min >= 18 * 60 && endHour < 7) || (a.min >= 24 * 60 && endHour < 12) {
            "午前"
        } else if a.min >= 12 * 60 && endHour < 12 {
            "午後"
        } else {
            nil
        }
        guard let b = toMin(m[6] ?? assumed, m[7]!, m[8], m[9], m[10]) else { return nil }
        var end = b.min
        if nextDay || end < a.min { end += 24 * 60 }
        guard end > a.min else { return nil }
        let note = a.guessed || b.guessed ? "時刻の前後関係から開始・終了を読み取りました" : nil
        return TimeHit(startMin: a.min, endMin: end, certain: !a.guessed && !b.guessed, reason: note, rest: m.replacing(with: " "))
    }
    if let m = Rx("\(HM)\\s*(に|から|〜|頃|ごろ|開始|集合)?").match(s) {
        guard let a = toMin(m[1], m[2]!, m[3], m[4], m[5]) else { return nil }
        let approx = Rx("頃|ごろ").test(m[6] ?? "")
        return TimeHit(startMin: a.min, endMin: nil, certain: !a.guessed && !approx,
                       reason: a.guessed ? "「\(m[2]!)時」を\(a.min / 60):00と読みました" : approx ? "「頃」とあるため目安の時刻です" : nil,
                       rest: m.replacing(with: " "))
    }
    return nil
}

private func localTime(day: EpochMs, minute: Int, time: DomainTime) -> EpochMs? {
    let hour = (minute % 1_440) / 60
    let clockMinute = minute % 60
    let date = time.at(day: time.addDays(day, minute / 1_440), hour: hour, minute: clockMinute)
    let components = time.calendar.dateComponents([.hour, .minute], from: time.date(date))
    return components.hour == hour && components.minute == clockMinute ? date : nil
}

/// 曖昧な時間帯
private let VAGUE: [(Rx, Double, Double, String)] = [
    (Rx("午前中"), 9, 12, "午前中"),
    (Rx("(お昼|昼休み|昼)"), 12, 13.5, "お昼"),
    (Rx("朝(?!食)"), 7, 9, "朝"),
    (Rx("午後"), 13, 17, "午後"),
    (Rx("夕方"), 17, 19, "夕方"),
    (Rx("(寝る前|就寝前)"), 22, 23.5, "寝る前"),
    (Rx("(今夜|今晩|夜)"), 19, 22, "夜"),
]

struct VagueHit { var from: EpochMs; var to: EpochMs; var label: String; var rest: String }

private func takeVague(_ s: String, day: EpochMs, ctx: ParseContext) -> VagueHit? {
    let time = ctx.time
    if let a = Rx("(授業|講義|バイト|勤務|仕事)(の)?(後|あと|終わり)|放課後").match(s) {
        let spec: SpecTypeId = Rx("授業|講義|放課後").test(a.whole) ? .class : .shift
        let d1 = time.addDays(day, 1)
        let ref = ctx.events.filter { $0.start >= day && $0.start < d1 && $0.event.specType == spec
            && !$0.isStruck && !$0.event.isArchived && $0.event.calendarId == MTCalendar.selfId }.max { $0.end < $1.end }
        if let ref {
            return VagueHit(from: ref.end + EpochMs(ref.event.travelMinutes ?? 0) * MINUTE, to: min(ref.end + 4 * HOUR, day + 23 * HOUR),
                            label: "「\(a.whole)」を「\(ref.title)」の終わり（\(time.hm(ref.end))）以降", rest: a.replacing(with: " "))
        }
        return VagueHit(from: day + 17 * HOUR, to: day + 21 * HOUR, label: "「\(a.whole)」に当たる予定が見つからないため17:00以降", rest: a.replacing(with: " "))
    }
    for (re, a, b, label) in VAGUE {
        if let m = re.match(s) {
            let from = day + EpochMs(a * Double(HOUR)), to = day + EpochMs(b * Double(HOUR))
            return VagueHit(from: from, to: to, label: "「\(label)」を\(time.hm(from))〜\(time.hm(to))", rest: m.replacing(with: " "))
        }
    }
    return nil
}

// MARK: - 時間の長さ・お金

private func takeDuration(_ s: String) -> (minutes: Int, rest: String)? {
    if let m = Rx("(\\d+(?:\\.\\d+)?)\\s*時間(半)?\\s*(ぐらい|くらい|程度|ほど|位)?").match(s) {
        // 長すぎる数（入力の誤り）で落ちないように、最大7日分までに抑える
        let h = min(Double(m[1]!) ?? 0, 24 * 7)
        return (Int((h * 60).rounded()) + (m[2] != nil ? 30 : 0), m.replacing(with: " "))
    }
    if let m = Rx("([一二三四五六七八九十])\\s*時間(半)?").match(s) { return ((KANJI_NUM[m[1]!] ?? 1) * 60 + (m[2] != nil ? 30 : 0), m.replacing(with: " ")) }
    if let m = Rx("(?<!休憩)(?<!休憩\\s)(\\d+)\\s*分\\s*(ぐらい|くらい|程度|ほど|間)?(?!から)").match(s) { return (min(Int(m[1]!) ?? 0, 24 * 7 * 60), m.replacing(with: " ")) }
    if let m = Rx("半日").match(s) { return (240, m.replacing(with: " ")) }
    return nil
}

struct Money: Equatable { var wage: Int?; var transport: Int?; var breakMin: Int?; var amount: Int?
    var isEmpty: Bool { wage == nil && transport == nil && breakMin == nil && amount == nil }
}

private func takeMoney(_ s: String) -> (money: Money, rest: String) {
    var money = Money()
    var rest = s
    let yen = { (x: String) in Int(x.replacingOccurrences(of: ",", with: "")) }
    if let m = Rx("時給\\s*([\\d,]+)\\s*円?").match(rest) { money.wage = yen(m[1]!); rest = m.replacing(with: " ") }
    if let m = Rx("交通費\\s*([\\d,]+)\\s*円?").match(rest) { money.transport = yen(m[1]!); rest = m.replacing(with: " ") }
    if let m = Rx("休憩\\s*(\\d+)\\s*分").match(rest) { money.breakMin = Int(m[1]!); rest = m.replacing(with: " ") }
    if let m = Rx("休憩\\s*(なし|無し|0)").match(rest) { money.breakMin = 0; rest = m.replacing(with: " ") }
    if let m = Rx("([\\d,]{2,})\\s*円").match(rest) { money.amount = yen(m[1]!); rest = m.replacing(with: " ") }
    return (money, rest)
}

// MARK: - タイトルの整形

private let TRAIL = Rx("(を?したい|を?やりたい|したく|をやる|をする|やる|する|します|しなきゃ|しないと|に行く|へ行く|に行きたい|行く|行きたい|予定|ぐらい|くらい|程度|頃|ごろ|かかる|かかりそう|を?入れて|を?追加して|を?追加|がある|ある|です|。|、|\\s)+$")

/// leading：先頭の助詞も取る（日付や時刻を読み取った残りのときだけ。「はがき」の「は」は残す）
public func cleanTitle(_ s: String, leading: Bool = true) -> String {
    var t = Rx("\\s+").replaceAll(s, " ").trimmingCharacters(in: .whitespaces)
    for _ in 0..<4 {
        if leading { t = Rx("^[はをにでのもと、・\\s]+").replaceAll(t, "") }
        t = TRAIL.replaceAll(t, "")
        t = Rx("[はをにでのがもと]$").replaceAll(t, "").trimmingCharacters(in: .whitespaces)
    }
    return t
}

private func defaultTitle(_ spec: SpecTypeId?, _ workplace: String?) -> String {
    switch spec {
    case .shift: return workplace.map { "\($0) 勤務" } ?? "勤務"
    case .outing: return "外出"
    case .shopping: return "買い物"
    case .assignment: return "課題"
    case .chores: return "家事"
    case let s?: return SPEC_BY_ID[s]!.name
    case nil: return "新しい予定"
    }
}

// MARK: - 分割

public func splitItems(_ text: String) -> [String] {
    let marked = Rx("(?<!\\d),(?!\\d)|[\\n。、，;；]+").replaceAll(text, "\u{1F}")
    let parts = marked.components(separatedBy: "\u{1F}").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    var out: [String] = []
    let count = Rx("\\d+\\s*(つ|個|件)")
    for p in parts {
        let pieces = p.components(separatedBy: "と")
        if pieces.count > 1 && pieces.allSatisfy({ !$0.trimmingCharacters(in: .whitespaces).isEmpty && (detectSpec($0) != nil || count.test($0)) }) {
            out += pieces.map { $0.trimmingCharacters(in: .whitespaces) }
        } else { out.append(p) }
    }
    return out
}

// MARK: - 意図

private func querySpecAndWords(_ s: String) -> (spec: SpecTypeId?, words: [String], before: String?) {
    let bm = Rx("([^\\sのを]+?)(の)?前の").match(s)
    let before = bm?[1]
    let stripped = Rx("^(の|は)").replaceAll(bm?.replacing(with: "") ?? s, "")
    let parts = stripped.components(separatedBy: "の").map { cleanTitle($0) }.filter { !$0.isEmpty }
    let head = parts.last ?? ""
    let spec = detectSpec(head)
    return (spec, spec != nil ? [] : head.isEmpty ? [] : [head], before)
}

private func rangeFor(_ s: String, now: EpochMs, time: DomainTime) -> (from: EpochMs?, to: EpochMs?, label: String, rest: String) {
    let today = time.startOfDay(now)
    let ws = time.addDays(today, -time.weekday(today))
    if s.contains("来週") && !Rx("来週の?[日月火水木金土]曜").test(s) { return (time.addDays(ws, 7), time.addDays(ws, 14), "来週", s.replacingOccurrences(of: "来週", with: "")) }
    if s.contains("今週") && !Rx("今週の?[日月火水木金土]曜").test(s) { return (ws, time.addDays(ws, 7), "今週", s.replacingOccurrences(of: "今週", with: "")) }
    if s.contains("今月") {
        let c = time.calendar.dateComponents([.year, .month], from: time.date(today))
        return (today, ymd(c.month == 12 ? c.year! + 1 : c.year!, c.month == 12 ? 1 : c.month! + 1, 1, time), "今月", s.replacingOccurrences(of: "今月", with: ""))
    }
    if let d = takeDate(s, now: now, time: time) { return (d.day, time.addDays(d.day, 1), d.label, d.rest) }
    return (nil, nil, "", s)
}

private func query(_ r: (from: EpochMs?, to: EpochMs?, label: String, rest: String), label: String) -> SearchQuery {
    let q = querySpecAndWords(r.rest)
    return SearchQuery(from: r.from, to: r.to, words: q.words, spec: q.spec, label: label, before: q.before)
}

public func parseInput(_ raw: String, ctx: ParseContext) -> ParseResult {
    let text = normalizeText(raw)
    let now = ctx.now, time = ctx.time
    // 変更：〜を1時間遅らせて / 30分早めて
    if let m = Rx("^(.+?)を\\s*(\\d+(?:\\.\\d+)?|[一二三四五])\\s*(時間|分)(半)?\\s*(遅ら|後ろ|後に|ずら|早め|前に|繰り上)").match(text) {
        let n = Double(m[2]!) ?? Double(KANJI_NUM[m[2]!] ?? 1)
        let duration = (m[3] == "時間" ? n * 60 : n) + (m[4] != nil ? 30 : 0)
        guard duration.isFinite, duration >= 1, duration <= Double(7 * 24 * 60) else {
            return .create(candidates: [], notes: ["移動する時間は1分から7日までで指定してください。"])
        }
        let minutes = Int(duration.rounded(.towardZero))
        let sign = Rx("早め|前に|繰り上").test(m[5]!) ? -1 : 1
        return .shift(target: query(rangeFor(m[1]!, now: now, time: time), label: m[1]!), deltaMin: sign * minutes)
    }
    // 移動：〜を明日に移して
    if let m = Rx("^(.+?)を\\s*(.+?)に\\s*(移|変更|回|ずら|動か)").match(text), let to = takeDate(m[2]!, now: now, time: time) {
        return .move(target: query(rangeFor(m[1]!, now: now, time: time), label: m[1]!), toDay: to.day)
    }
    // 再計画
    if Rx("(急用|予定が変わ|組み直|やり直|再計画|立て直|移して|ずらして|回して|組み替え)").test(text) {
        let r = rangeFor(text, now: now, time: time)
        return .replan(day: r.from ?? time.startOfDay(now), spec: detectSpec(Rx("(急用|予定が変わ\\S*)").replaceAll(text, "")))
    }
    // 検索
    let isQuestion = Rx("(\\?|いつ|探して|見せて|教えて|ある\\?|は\\?$)").test(text)
    let shortRef = Rx("^(今日|明日|明後日|今週|来週|今月|[日月火水木金土]曜日?|\\d{1,2}月\\d{1,2}日|\\d{1,2}/\\d{1,2})の[^\\d:時分]+$").test(text) && !Rx("(したい|やる|する|行く|入れ|追加|まで)").test(text)
    if isQuestion || shortRef {
        if hasExplicitDate(text), takeDate(text, now: now, time: time) == nil {
            return .create(candidates: [], notes: ["検索する日付を確認してください。"])
        }
        let cleaned = Rx("(\\?|はいつ|いつ|を?探して|を?見せて|を?教えて|ある$|は$)").replaceAll(text, "")
        return .search(query(rangeFor(cleaned, now: now, time: time), label: text))
    }
    let c = createCandidates(text, ctx: ctx)
    return .create(candidates: c.candidates, notes: c.notes)
}

// MARK: - 作成の候補

private struct RawItem {
    var text: String; var day: EpochMs?; var dayLabel: String?; var ownDate: Bool; var deadline: Bool
    var time: TimeHit?; var vague: VagueHit?; var duration: Int?; var money: Money; var spec: SpecTypeId?; var title: String; var count: Int
}

private func createCandidates(_ text: String, ctx: ParseContext) -> (candidates: [Candidate], notes: [String]) {
    let now = ctx.now, time = ctx.time, opts = ctx.opts
    var notes: [String] = []
    var out: [Candidate] = []
    var sharedDay: (day: EpochMs, label: String)?
    var busy = busyItems(events: ctx.events, tasks: ctx.tasks, subtasks: ctx.subtasks)
        .filter { $0.calendarID == MTCalendar.selfId }.slots

    var raws: [RawItem] = []
    for seg in splitItems(text) {
        var rest = seg
        let d = takeDate(rest, now: now, time: time)
        if let d {
            rest = d.rest
            sharedDay = (d.day, d.label)
        } else if hasExplicitDate(rest) {
            notes.append("「\(seg)」の日付を確認してください。")
            continue
        }
        let money = takeMoney(rest); rest = money.rest
        let tm = takeTimes(rest)
        if let tm {
            rest = tm.rest
        } else if clockSyntax.test(rest) {
            notes.append("「\(seg)」の時刻を確認してください。")
            continue
        }
        let dur = takeDuration(rest)
        if let dur {
            guard dur.minutes > 0 else { notes.append("「\(seg)」の所要時間を確認してください。"); continue }
            rest = dur.rest
        }
        let day = d?.day ?? sharedDay?.day
        let vague = tm != nil ? nil : takeVague(rest, day: day ?? time.startOfDay(now), ctx: ctx)
        if let vague { rest = vague.rest }
        var spec = detectSpec(seg)
        var count = 1
        if let qm = Rx("(\\d+|[一二三四五六七八九])\\s*(つ|個|件|コ)").match(rest) {
            count = min(9, Int(qm[1]!) ?? KANJI_NUM[qm[1]!] ?? 1)
            rest = qm.replacing(with: " ")
        }
        if money.money.wage != nil { spec = .shift }
        raws.append(RawItem(text: seg, day: day, dayLabel: d?.label ?? (d == nil ? sharedDay?.label : nil), ownDate: d != nil, deadline: d?.deadline ?? false,
                            time: tm, vague: vague, duration: dur?.minutes, money: money.money, spec: spec, title: cleanTitle(rest, leading: rest.first != seg.first), count: count))
    }
    // 属性だけの断片（「時給1,300円」「2時間ぐらい」）は直前の項目に足す
    var merged: [RawItem] = []
    for r in raws {
        let onlyAttr = r.title.isEmpty && r.spec == nil && !r.ownDate && (r.duration != nil || !r.money.isEmpty || r.time != nil)
        if var prev = merged.last, onlyAttr || (r.title.isEmpty && r.money.wage != nil && r.time == nil && !r.ownDate) {
            prev.duration = prev.duration ?? r.duration
            prev.money = Money(wage: r.money.wage ?? prev.money.wage, transport: r.money.transport ?? prev.money.transport, breakMin: r.money.breakMin ?? prev.money.breakMin, amount: r.money.amount ?? prev.money.amount)
            prev.time = prev.time ?? r.time
            if r.money.wage != nil { prev.spec = .shift }
            merged[merged.count - 1] = prev
            continue
        }
        merged.append(r)
    }

    for r in merged {
        var spec = r.spec
        if spec == .assignment && r.text.contains("レポート") && (r.duration ?? 0) >= 240 { spec = .report }
        let def = spec.flatMap { SPEC_BY_ID[$0] }
        let hasTime = r.time != nil || r.vague != nil
        var entity: Candidate.Entity = def.map { $0.isEvent ? .event : .task } ?? (hasTime && !Rx("(したい|やる|する|作業|勉強)").test(r.text) ? .event : .task)
        if def?.isEvent == true && !hasTime && r.day == nil { entity = .task }
        var workplace: String?
        var employerId: String?
        var title = r.title
        if spec == .shift {
            let wp = cleanTitle(SPEC_BY_ID[.shift]!.keywords.replaceAll(title, " "))
            if !wp.isEmpty {
                workplace = wp
                if let hit = ctx.employers.first(where: { $0.name.lowercased() == wp.lowercased() }) { employerId = hit.id; workplace = hit.name }
            }
            title = defaultTitle(.shift, workplace)
        }
        // 「歯医者」「映画」のような書いたままの言葉を、種類の名前（通院・予約 など）に置き換えない
        if (title.count <= 1 && (spec != nil || !title.contains(where: \.isLetter))) || (spec == .outing && title.hasSuffix("かける")) { title = "" }
        for i in 0..<r.count {
            var reasons: [String] = []
            let base = title.isEmpty ? defaultTitle(spec, workplace) : title
            let t = r.count > 1 ? "\(base)\(i + 1)" : base
            var details: [String: JSONValue] = [:]
            if spec == .shift {
                if let workplace { details["workplace"] = workplace.json }
                if let w = r.money.wage { details["hourlyWage"] = .number(Double(w)) }
                // 書いていない休憩は入れない（0分と入れると、勤務先の休憩の決まりより優先されてしまう）
                if let b = r.money.breakMin { details["breakMinutes"] = .number(Double(b)) }
                if let tr = r.money.transport { details["transportFee"] = .number(Double(tr)) }
            }
            if spec == .payment, let a = r.money.amount { details["amount"] = .number(Double(a)) }
            var start: EpochMs?, end: EpochMs?, due: EpochMs?
            var certain = false
            var allDay = false
            let day = r.day ?? (hasTime ? time.startOfDay(now) : nil)
            if r.deadline, let d = r.day { due = time.at(day: d, hour: 23, minute: 59); reasons.append("締切を\(r.dayLabel ?? "")の23:59としました") }
            let length = r.duration ?? (entity == .event ? 60 : 30)
            if let tm = r.time, let day {
                guard let beginning = localTime(day: day, minute: tm.startMin, time: time) else {
                    notes.append("「\(r.text)」の開始時刻はその日の現地時刻にありません。")
                    continue
                }
                if let endMinute = tm.endMin {
                    guard let finish = localTime(day: day, minute: endMinute, time: time), finish > beginning else {
                        notes.append("「\(r.text)」の終了時刻を確認してください。")
                        continue
                    }
                    end = finish
                } else {
                    end = beginning + EpochMs(length) * MINUTE
                }
                start = beginning
                certain = tm.certain
                if let reason = tm.reason { reasons.append(reason) }
                if tm.endMin == nil { reasons.append(r.duration != nil ? "長さ\(r.duration!)分" : "終わりの時刻がないため、仮に\(length)分としました") }
            } else if let v = r.vague {
                let slot = findSlots(minutes: length, busy: busy, from: max(now, v.from), until: v.to, opts: opts, time: time).first
                if let slot {
                    start = slot.start
                    end = slot.end
                    reasons.append("\(v.label)として、空いている\(time.hm(slot.start))を仮に選びました")
                } else {
                    if entity == .event { entity = .task }
                    reasons.append("\(v.label)の枠が見つからないため、時刻は未割当です")
                }
            } else if entity == .task, let d = r.day, !r.deadline {
                if let slot = findSlots(minutes: length, busy: busy, from: max(now, d), until: time.addDays(d, 1), opts: opts, time: time).first {
                    start = slot.start; end = slot.end
                    reasons.append("時刻が書かれていないため、\(r.dayLabel ?? "その日")の空き時間\(time.hm(slot.start))〜を候補にしました")
                } else {
                    due = time.at(day: d, hour: 23, minute: 59)
                    reasons.append("\(r.dayLabel ?? "その日")に空きがないため、時刻を決めずに置きます")
                }
            } else if entity == .event, let d = r.day {
                start = d; end = time.addDays(d, 1); allDay = true
                reasons.append("時刻がないため、終日の予定にします")
            }
            if let def { reasons.insert("種類：\(def.name)（\(def.code)）", at: 0) }
            var cand = Candidate(id: "c\(out.count)", entity: entity, spec: spec, title: t, start: start, end: end, due: due, estimateMinutes: r.duration, timeCertain: certain,
                                 reasons: reasons, details: details, allDay: allDay, prep: [], sessions: [], workplace: workplace, employerId: employerId)
            // 予定の前の準備
            if entity == .event, let def, let s = start, !allDay {
                let before = def.prep.filter { $0.place == .before }
                if !before.isEmpty {
                    cand.prep = prepBefore(eventStart: s, travelMinutes: nil, items: before.map { ($0.title, spec == .outing && $0.title == "髪・身支度" ? 30 : $0.minutes) })
                        .map { CandidateChild(title: $0.title, start: $0.start, end: $0.end) }
                    cand.reasons.append("準備の時間は目安です。移動時間は分からないため含めていません")
                }
            }
            // 締切つきで時間のかかるタスク：締切までの空きに作業枠を置く
            if entity == .task, let due, let dur = r.duration, start == nil {
                let per = min(60, dur)
                let n = max(1, Int(ceil(Double(dur) / Double(per))))
                let slots = findSlots(minutes: Int(ceil(Double(dur) / Double(n) / 15)) * 15, busy: busy, from: now, until: due, count: n, opts: opts, time: time)
                let names = sessionNames(n)
                cand.sessions = slots.enumerated().map { CandidateChild(title: names[safe: $0.offset] ?? "作業\($0.offset + 1)", start: $0.element.start, end: $0.element.end) }
                if slots.isEmpty { cand.reasons.append("締切までに空きが見つかりません") }
                else { cand.reasons.append("締切までの空きに\(slots.count)回の作業枠を候補にしました（締切は動かしません）"); busy += slots }
            }
            if let s = start, let e = end, !allDay { busy.append(TimeSlot(start: s, end: e)) }
            out.append(cand)
        }
    }
    if out.isEmpty { notes.append("予定やタスクとして読み取れませんでした。「明日18時から勤務」「金曜までに課題 2時間」のように書いてください") }
    return (out, notes)
}

// MARK: - 検索

public struct SearchHit: Sendable, Equatable, Identifiable {
    public enum Entity: String, Sendable { case event, task }
    public var entity: Entity
    public var id: String
    public var title: String
    public var at: EpochMs?
    public var spec: SpecTypeId?
}

public func searchItems(_ q: SearchQuery, events: [EventOccurrence], tasks: [MTTask]) -> [SearchHit] {
    func normalized(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .widthInsensitive, .diacriticInsensitive], locale: Locale(identifier: "ja_JP"))
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
    let words = q.words.map(normalized).filter { !$0.isEmpty }
    func matchesTitle(_ title: String) -> Bool {
        guard !words.isEmpty else { return true }
        let title = normalized(title)
        return words.contains { title.contains($0) }
    }
    let from = q.from ?? .min
    let to = q.to ?? .max
    guard from < to else { return [] }
    let ranged = q.from != nil || q.to != nil
    let activeEvents = events.filter { !$0.isStruck && !$0.event.isArchived }
    var hits: [SearchHit] = []
    for event in activeEvents {
        let spec = event.event.specType
        guard q.spec == nil || q.spec == spec, matchesTitle(event.title) else { continue }
        guard !ranged || (event.start < to && event.end > from) else { continue }
        hits.append(SearchHit(entity: .event, id: event.id, title: event.title, at: event.start, spec: spec))
    }
    for task in tasks where !task.isArchived && !task.isCancelled {
        let spec = task.specType
        guard q.spec == nil || q.spec == spec, matchesTitle(task.title) else { continue }
        let at = task.plannedStart ?? task.checkAt ?? task.onDay ?? task.deadline
        if ranged {
            guard let at, at < to,
                  at >= from || (task.plannedStart != nil && (task.plannedEnd ?? at) > from) else { continue }
        }
        hits.append(SearchHit(entity: .task, id: task.id, title: task.title, at: at, spec: spec))
    }
    if let before = q.before {
        let spec = detectSpec(before)
        let reference = activeEvents.filter { event in
            guard event.start >= from, event.start < to else { return false }
            return spec.map { event.event.specType == $0 } ?? normalized(event.title).contains(normalized(before))
        }.min { ($0.start, $0.id) < ($1.start, $1.id) }
        guard let reference else { return [] }
        hits = hits.filter { $0.at.map { $0 < reference.start } ?? false }
    }
    return hits.sorted { ($0.at ?? .max, $0.entity.rawValue, $0.id) < ($1.at ?? .max, $1.entity.rawValue, $1.id) }
}
