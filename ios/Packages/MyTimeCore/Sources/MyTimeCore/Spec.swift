import Foundation

/// 専門の種類（S01〜S25）。Web 版 `packages/domain/src/spec.ts` と同じ ID・名前・レーン。
/// アイコンは iOS では SF Symbols（Apple の公式シンボル）を使う。
public enum SpecTypeId: String, CaseIterable, Sendable {
    case shift, shiftRequest, payday, `class`, assignment, exam, language, certification, report, presentation
    case groupWork, reading, shopping, appointment, outing, trip, transit, routine, chores, cooking
    case workout, project, paperwork, payment, leisure
    /// iOS 版で追加（S26 清掃・S27 朝）。Web 版は知らない種類を「種類なし」として扱う
    case cleaning, morning
    /// S28 持ち物チェック（出かける前に持ち物を1つずつ確認する）
    case belongings
    /// 計画・立案（財政計画など）・作業
    case planning, work
    /// 2.5 で追加（S31〜S40）
    case talk, happening, focus, meeting, interview, club, seminar, meal, beauty, nap
    /// 10 で追加（S41〜S45）：毎日の生活
    case breakfast, lunch, dinner, bath, medicine
}

public enum SpecGroup: String, CaseIterable, Sendable {
    case work, school, outing, life, money, `self`
    public var label: String {
        switch self {
        case .work: return "仕事"
        case .school: return "学校・勉強"
        case .outing: return "外出・移動"
        case .life: return "生活"
        case .money: return "お金・手続き"
        case .self: return "自分の時間"
        }
    }
}

public struct SpecDef: Sendable, Identifiable {
    public var id: SpecTypeId
    public var code: String
    public var name: String
    public var group: SpecGroup
    public var symbol: String
    public var color: String
    public var isEvent: Bool
    public var isCheck: Bool
    public var blurb: String
}

public let SPEC_DEFS: [SpecDef] = [
    .init(id: .shift, code: "S01", name: "勤務シフト", group: .work, symbol: "briefcase.fill", color: "#FF9F0A", isEvent: true, isCheck: false, blurb: "勤務時間と時給から給与見込みを出します"),
    .init(id: .shiftRequest, code: "S02", name: "シフト希望・提出", group: .work, symbol: "calendar.badge.clock", color: "#FF9F0A", isEvent: false, isCheck: true, blurb: "希望の勤務枠と出られない日をまとめます"),
    .init(id: .payday, code: "S03", name: "給与日・締め日", group: .money, symbol: "yensign.circle.fill", color: "#34C759", isEvent: true, isCheck: false, blurb: "締め日までの勤務から見込み額を出します"),
    .init(id: .class, code: "S04", name: "大学の授業", group: .school, symbol: "graduationcap.fill", color: "#5E5CE6", isEvent: true, isCheck: false, blurb: "授業・レポート・プレゼン・グループ課題・TOEIC・資格試験をまとめて扱います"),
    .init(id: .assignment, code: "S05", name: "課題", group: .school, symbol: "doc.text.fill", color: "#FF375F", isEvent: false, isCheck: false, blurb: "宿題・グループ課題・発表の準備を進めます"),
    .init(id: .exam, code: "S06", name: "試験・検定", group: .school, symbol: "target", color: "#FF453A", isEvent: false, isCheck: false, blurb: "試験・資格の日から学習計画を立てます"),
    .init(id: .language, code: "S07", name: "TOEIC・語学試験", group: .school, symbol: "character.bubble.fill", color: "#64D2FF", isEvent: false, isCheck: false, blurb: "目標点と本番の日から、分野を回す学習計画を立てます"),
    .init(id: .certification, code: "S08", name: "資格試験・検定", group: .school, symbol: "star.fill", color: "#BF5AF2", isEvent: false, isCheck: false, blurb: "受験日まで、残りの単元を割り振る学習計画を立てます"),
    .init(id: .report, code: "S09", name: "レポート・論文制作", group: .school, symbol: "books.vertical.fill", color: "#AC8E68", isEvent: false, isCheck: false, blurb: "調査から提出までを段階に分けて進めます"),
    .init(id: .presentation, code: "S10", name: "プレゼン・発表", group: .school, symbol: "lightbulb.fill", color: "#FFCC00", isEvent: true, isCheck: false, blurb: "本番の予定と準備をつなげます"),
    .init(id: .groupWork, code: "S11", name: "グループ課題", group: .school, symbol: "person.3.fill", color: "#30B0C7", isEvent: false, isCheck: false, blurb: "自分の担当と待っている工程を分けます"),
    .init(id: .reading, code: "S12", name: "読書・教材消化", group: .school, symbol: "book.fill", color: "#A2845E", isEvent: false, isCheck: false, blurb: "残りのページを目標日まで割り振ります"),
    .init(id: .shopping, code: "S13", name: "買い物・日用品補充", group: .life, symbol: "cart.fill", color: "#34C759", isEvent: false, isCheck: false, blurb: "買う物の一覧と行く店をまとめます"),
    .init(id: .appointment, code: "S14", name: "通院・予約", group: .life, symbol: "heart.fill", color: "#FF2D55", isEvent: true, isCheck: false, blurb: "移動時間から出発の目安を出します"),
    .init(id: .outing, code: "S15", name: "デート・遊び", group: .outing, symbol: "heart.circle.fill", color: "#FF375F", isEvent: true, isCheck: false, blurb: "集合時刻から身支度と移動を並べます"),
    .init(id: .trip, code: "S16", name: "旅行・出張", group: .outing, symbol: "airplane", color: "#0A84FF", isEvent: true, isCheck: false, blurb: "行程は「詳細スケジュール」で5分ごとに組みます"),
    .init(id: .transit, code: "S17", name: "移動・乗換", group: .outing, symbol: "tram.fill", color: "#8E8E93", isEvent: true, isCheck: false, blurb: "予定と予定の間に移動の時間を確保します"),
    .init(id: .routine, code: "S18", name: "朝・帰宅・就寝ルーティン", group: .life, symbol: "sun.max.fill", color: "#FFD60A", isEvent: false, isCheck: false, blurb: "工程から始める時刻と終わる見込みを出します"),
    .init(id: .chores, code: "S19", name: "家事（洗濯・ゴミ出しなど）", group: .life, symbol: "washer.fill", color: "#30D158", isEvent: false, isCheck: false, blurb: "頻度と目安の時間で次の回を置きます。掃除は「清掃」で記録します"),
    .init(id: .cooking, code: "S20", name: "料理・食事準備", group: .life, symbol: "frying.pan.fill", color: "#FF6B35", isEvent: false, isCheck: false, blurb: "足りない材料だけを買い物に回します"),
    .init(id: .workout, code: "S21", name: "運動・トレーニング", group: .self, symbol: "figure.run", color: "#32ADE6", isEvent: false, isCheck: false, blurb: "週の回数と前回の日を示します"),
    .init(id: .project, code: "S22", name: "個人開発・制作", group: .self, symbol: "laptopcomputer", color: "#007AFF", isEvent: false, isCheck: false, blurb: "調査・実装・テスト・公開を分けます"),
    .init(id: .paperwork, code: "S23", name: "申請・提出・行政手続", group: .money, symbol: "doc.on.clipboard.fill", color: "#8E8E93", isEvent: false, isCheck: false, blurb: "期限と窓口の受付時間を分けて示します"),
    .init(id: .payment, code: "S24", name: "支払い・口座確認", group: .money, symbol: "creditcard.fill", color: "#34C759", isEvent: false, isCheck: true, blurb: "支払ったことは自分で記録します"),
    .init(id: .leisure, code: "S25", name: "自由時間・趣味・休息", group: .self, symbol: "music.note", color: "#BF5AF2", isEvent: false, isCheck: false, blurb: "空いた時間に候補を出すだけです"),
    .init(id: .cleaning, code: "S26", name: "清掃", group: .life, symbol: "bubbles.and.sparkles.fill", color: "#30B0C7", isEvent: false, isCheck: false, blurb: "場所を選び、箇所ごとに Yes・No・対象外を記録します"),
    .init(id: .morning, code: "S27", name: "朝", group: .life, symbol: "sunrise.fill", color: "#FFB340", isEvent: false, isCheck: false, blurb: "起床アラームと身支度の工程を順に案内します"),
    .init(id: .planning, code: "S29", name: "計画・立案", group: .money, symbol: "list.bullet.clipboard.fill", color: "#5E5CE6", isEvent: false, isCheck: false, blurb: "財政計画・旅行の計画など、目的と期限から段取りを考えます"),
    .init(id: .work, code: "S30", name: "作業", group: .work, symbol: "hammer.fill", color: "#FF9500", isEvent: false, isCheck: false, blurb: "入力・整理などを量と期限で進めます"),
    .init(id: .belongings, code: "S28", name: "持ち物チェック", group: .life, symbol: "bag.fill", color: "#A2845E", isEvent: false, isCheck: false, blurb: "出かける前に、持ち物を1つずつ確認します"),
    .init(id: .talk, code: "S31", name: "発表・登壇", group: .school, symbol: "mic.fill", color: "#FFCC00", isEvent: true, isCheck: false, blurb: "本番の時刻と持ち時間を、準備とあわせて示します"),
    .init(id: .seminar, code: "S32", name: "ゼミ", group: .school, symbol: "person.3.sequence.fill", color: "#5856D6", isEvent: true, isCheck: false, blurb: "テーマと担当回を残します"),
    .init(id: .club, code: "S33", name: "サークル・部活", group: .school, symbol: "flag.2.crossed.fill", color: "#30D158", isEvent: true, isCheck: false, blurb: "活動の時間と場所を登録します"),
    .init(id: .meeting, code: "S34", name: "打ち合わせ・ミーティング", group: .work, symbol: "person.2.fill", color: "#0A84FF", isEvent: true, isCheck: false, blurb: "議題とオンラインのリンクをまとめます"),
    .init(id: .interview, code: "S35", name: "面接・説明会", group: .work, symbol: "person.text.rectangle.fill", color: "#64D2FF", isEvent: true, isCheck: false, blurb: "会社名と服装、遅れないための出発を示します"),
    .init(id: .happening, code: "S36", name: "イベント", group: .outing, symbol: "sparkles", color: "#FF9F0A", isEvent: true, isCheck: false, blurb: "ライブ・展示・お祭りなど。開場と開演を分けて残します"),
    .init(id: .meal, code: "S37", name: "食事・飲み会", group: .outing, symbol: "fork.knife", color: "#FF6B35", isEvent: true, isCheck: false, blurb: "お店と集合の時刻を登録します"),
    .init(id: .beauty, code: "S38", name: "美容院・身だしなみ", group: .life, symbol: "scissors", color: "#FF2D55", isEvent: true, isCheck: false, blurb: "予約の時刻から出発の目安を出します"),
    .init(id: .focus, code: "S39", name: "集中作業", group: .self, symbol: "scope", color: "#5E5CE6", isEvent: false, isCheck: false, blurb: "通知を減らして、決めた時間だけ1つのことに向かいます"),
    .init(id: .nap, code: "S40", name: "仮眠・休憩", group: .self, symbol: "bed.double.fill", color: "#8E8E93", isEvent: false, isCheck: false, blurb: "短く休んで、起きる時刻を守ります"),
    .init(id: .breakfast, code: "S41", name: "朝ごはん", group: .life, symbol: "cup.and.saucer.fill", color: "#FF9F0A", isEvent: false, isCheck: false, blurb: "献立と材料を決めて、作り始める時刻を出します"),
    .init(id: .lunch, code: "S42", name: "昼ごはん", group: .life, symbol: "takeoutbag.and.cup.and.straw.fill", color: "#34C759", isEvent: false, isCheck: false, blurb: "お弁当・学食・外食など、どこで食べるかを決めます"),
    .init(id: .dinner, code: "S43", name: "晩ごはん", group: .life, symbol: "fork.knife.circle.fill", color: "#FF6B35", isEvent: false, isCheck: false, blurb: "献立と材料を決めて、作り始める時刻と足りない物を出します"),
    .init(id: .bath, code: "S44", name: "お風呂", group: .life, symbol: "bathtub.fill", color: "#64D2FF", isEvent: false, isCheck: false, blurb: "寝る時刻から、入る時刻を決めます"),
    .init(id: .medicine, code: "S45", name: "薬・体調", group: .life, symbol: "pills.fill", color: "#FF2D55", isEvent: false, isCheck: true, blurb: "飲む薬と量を、飲んだらチェックします"),
]

/// 種類を選ぶ画面に出すもの（読書と「朝・帰宅・就寝ルーティン」は廃止。朝は S27「朝」に一本化。
/// 「グループ課題」「プレゼン・発表」は「課題」に、「資格試験・検定」は「試験・検定」にまとめた。既存のデータは読めるように定義は残す）
/// 2.5：TOEIC・語学／資格試験／レポート・論文も「大学の授業」にまとめた（授業の「内容」で選ぶ）
public let SPEC_MERGED: Set<SpecTypeId> = [.reading, .routine, .groupWork, .presentation, .certification, .language, .report]

/// 10：種類から外したもの（選ぶ画面・自動判定・AI 連携の新規には出さない。前に作ったデータは名前とアイコンつきで読める）
public let SPEC_REMOVED: Set<SpecTypeId> = [.interview, .talk, .seminar, .club, .project]

/// 「大学の授業」の内容（授業の専用の項目 details.kind）
public let CLASS_KINDS = ["授業", "レポート", "プレゼン・発表", "グループ課題", "TOEIC・語学", "資格試験・検定"]
public let SPEC_PICKABLE: [SpecDef] = SPEC_DEFS.filter { !SPEC_MERGED.contains($0.id) && !SPEC_REMOVED.contains($0.id) }

/// 毎日の食事（献立・材料・作り始める時刻を持つ専用のタスク）
public extension SpecTypeId { var isMeal: Bool { self == .breakfast || self == .lunch || self == .dinner } }

/// 試験系（学習計画を立てる）
public extension SpecTypeId { var isExamLike: Bool { self == .exam || self == .language || self == .certification } }

public let SPEC_BY_ID: [SpecTypeId: SpecDef] = Dictionary(uniqueKeysWithValues: SPEC_DEFS.map { ($0.id, $0) })

/// S01：時給×実働（休憩を除く）。税引前・交通費別。時給がなければ nil
public func shiftPay(start: EpochMs, end: EpochMs, hourlyWage: Double?, breakMinutes: Int = 0) -> (pay: Int, workMinutes: Int)? {
    guard let w = hourlyWage, w >= 0, end > start else { return nil }
    let work = max(0, Int((end - start) / MINUTE) - max(0, breakMinutes))
    return (Int((w * Double(work) / 60).rounded()), work)
}

/// S05：見積と実績から残り時間。実績がなければ見積そのもの（暫定）
public func remainingWork(_ t: MTTask, now: EpochMs) -> (remaining: Int, worked: Int, provisional: Bool)? {
    guard let est = t.estimateMinutes else { return nil }
    let worked = Int((Double(workedMs(t, at: now)) / Double(MINUTE)).rounded())
    return (max(0, est - worked), worked, worked == 0)
}

public func yen(_ n: Int) -> String {
    let f = NumberFormatter()
    f.numberStyle = .decimal
    f.locale = Locale(identifier: "ja_JP")
    return "\(f.string(from: NSNumber(value: n)) ?? "\(n)")円"
}

/// 教室の書き方をそろえる：「12号館510教室」「１２号館 ５１０」「12-510」なども「12510」のように数字をつなげる。
/// 「5201教室」「5201号室」は「5201」。号館の無い名前（「図書館」など）はそのまま
public func compactRoom(_ raw: String) -> String {
    var s = raw.precomposedStringWithCompatibilityMapping.trimmingCharacters(in: .whitespacesAndNewlines)
    s = s.replacingOccurrences(of: #"(\d+)\s*号館\s*[-ー−]?\s*(\d+)"#, with: "$1$2", options: .regularExpression)
    s = s.replacingOccurrences(of: #"^(\d+)\s*[-ー−]\s*(\d+)"#, with: "$1$2", options: .regularExpression)
    s = s.replacingOccurrences(of: #"\s*(教室|号室)$"#, with: "", options: .regularExpression)
    return s.trimmingCharacters(in: .whitespaces)
}
