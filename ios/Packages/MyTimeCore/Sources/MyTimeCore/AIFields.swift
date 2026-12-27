import Foundation

// MARK: - AI連携で書ける項目の決まり
//
// 使える値・例・日本語の説明を1か所にまとめる。確かめるのも、AIへ渡す説明（editableSchema）も、断るときの理由も、ここから作る。

/// 値の決まり
public indirect enum AIRule: Sendable {
    case bool
    case int(ClosedRange<Int>)
    case number(ClosedRange<Double>)
    /// 時刻（epoch ミリ秒）
    case time
    case text(ClosedRange<Int>)
    case choice([String])
    case choiceInt([Int])
    case color
    case link
    case list(AIRule, max: Int)
    /// 名前（ID など）→ 値
    case map(AIRule, max: Int)
    case object([AIField])
    case nullable(AIRule)

    public func accepts(_ v: JSONValue) -> Bool {
        switch self {
        case .bool: return v.boolValue != nil
        case .int(let r): return v.intValue.map { Int64(r.lowerBound) <= $0 && $0 <= Int64(r.upperBound) } == true
        case .number(let r): return v.doubleValue.map { $0.isFinite && r.contains($0) } == true
        case .time: return v.intValue.map { (0...7_258_118_400_000).contains($0) } == true
        case .text(let r):
            guard let s = v.stringValue else { return false }
            return r.contains(s.count) && (r.lowerBound == 0 || !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        case .choice(let xs): return v.stringValue.map(xs.contains) == true
        case .choiceInt(let xs): return v.intValue.map { n in xs.contains { Int64($0) == n } } == true
        case .color: return v.stringValue?.range(of: "^#[0-9A-Fa-f]{6}$", options: .regularExpression) != nil
        case .link: return v.stringValue.map(AIAdvice.allows) == true
        case .list(let rule, let max): return v.arrayValue.map { $0.count <= max && $0.allSatisfy(rule.accepts) } == true
        case .map(let rule, let max):
            return v.objectValue.map { $0.count <= max && $0.allSatisfy { !$0.key.isEmpty && $0.key.count <= 200 && rule.accepts($0.value) } } == true
        case .object(let fields):
            guard let o = v.objectValue else { return false }
            let known = Dictionary(fields.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
            return o.allSatisfy { known[$0.key]?.rule.accepts($0.value) == true }
                && fields.allSatisfy { !$0.required || o[$0.key] != nil }
        case .nullable(let rule): return v.isNull || rule.accepts(v)
        }
    }

    /// 使える値（日本語）
    public var usable: String {
        switch self {
        case .bool: return "true か false"
        case .int(let r): return "\(r.lowerBound)〜\(r.upperBound) の整数"
        case .number(let r): return "\(JSONValue.formatNumber(r.lowerBound))〜\(JSONValue.formatNumber(r.upperBound)) の数"
        case .time: return "時刻（epoch ミリ秒の整数）"
        case .text(let r): return "\(r.lowerBound)〜\(r.upperBound)文字の文字列"
        case .choice(let xs): return xs.joined(separator: "・") + " のどれか"
        case .choiceInt(let xs): return xs.map(String.init).joined(separator: "・") + " のどれか"
        case .color: return "#RRGGBB の色"
        case .link: return "mytime:// で始まるアプリ内のリンク"
        case .list(let rule, let max): return "［\(rule.usable)］の配列（\(max)件まで）"
        case .map(let rule, let max): return "ID と値の組（値は\(rule.usable)。\(max)件まで）"
        case .object(let fields): return "オブジェクト｛" + fields.map { "\($0.key)\($0.required ? "（必須）" : "")：\($0.rule.usable)" }.joined(separator: "、") + "｝"
        case .nullable(let rule): return rule.usable + "。null で消す"
        }
    }

    public var example: JSONValue {
        switch self {
        case .bool: return .bool(true)
        case .int(let r): return .number(Double(min(r.upperBound, max(r.lowerBound, 10))))
        case .number(let r): return .number(min(r.upperBound, max(r.lowerBound, 1)))
        case .time: return .number(1_798_383_600_000)
        case .text: return .string("例")
        case .choice(let xs): return .string(xs.first ?? "")
        case .choiceInt(let xs): return .number(Double(xs.first ?? 0))
        case .color: return .string("#0A84FF")
        case .link: return .string("mytime://today")
        case .list(let rule, _): return .array([rule.example])
        case .map(let rule, _): return .object(["ID": rule.example])
        case .object(let fields): return .object(Dictionary(fields.map { ($0.key, $0.example ?? $0.rule.example) }, uniquingKeysWith: { a, _ in a }))
        case .nullable(let rule): return rule.example
        }
    }

    /// 端末の設定を読むときに、真偽と数を取り違えないため
    public var isBool: Bool {
        switch self {
        case .bool: return true
        case .nullable(let rule): return rule.isBool
        default: return false
        }
    }
}

public struct AIField: Sendable {
    public var key: String
    public var label: String
    public var rule: AIRule
    /// 追加のときに必ず要る
    public var required: Bool
    public var example: JSONValue?
    public init(_ key: String, _ label: String, _ rule: AIRule, required: Bool = false, example: JSONValue? = nil) {
        self.key = key; self.label = label; self.rule = rule; self.required = required; self.example = example
    }

    func check(_ value: JSONValue) throws {
        guard rule.accepts(value) else { throw AIProblem.value(key, label, value, usable: rule.usable, example: example ?? rule.example) }
    }

    var schema: JSONValue {
        .object(["key": key.json, "label": label.json, "use": rule.usable.json, "example": example ?? rule.example, "required": required.json])
    }
}

/// 断るときの文（何が悪いか・使える値・例）
enum AIProblem {
    static func value(_ key: String, _ label: String, _ value: JSONValue, usable: String, example: JSONValue) -> RepositoryError {
        let got = String(value.canonical.prefix(80))
        return RepositoryError("\(label)（\(key)）の値 \(got) は使えません。使える値：\(usable)。例：\(String(example.canonical.prefix(200)))")
    }
    static func fields(_ unknown: [String], allowed: [String]) -> RepositoryError {
        if unknown.isEmpty { return RepositoryError("変更する項目がありません。fields に1つ以上入れてください。使える項目：\(allowed.joined(separator: "・"))") }
        return RepositoryError("項目「\(unknown.sorted().joined(separator: "・"))」には対応していません。使える項目：\(allowed.joined(separator: "・"))")
    }

    /// 理由に合わせた、次にすること
    static func fix(_ reason: String) -> String {
        if reason.contains("却下されました") { return "利用者が断りました。同じ内容は送り直さず、何を直すか利用者に確かめてください" }
        if reason.contains("実行中") && reason.contains("制限") { return "作業が終わってから、もう一度送ってください" }
        if reason.contains("変わりました") || reason.contains("見つかりません") {
            return "最新のデータを読み直し、新しい revision と requestId で送り直してください"
        }
        if reason.contains("反映済み") { return "同じ変更は反映してあります。送り直しは要りません" }
        return "理由にある使える値に直し、新しい requestId で送り直してください"
    }
}

// MARK: - 1件の形

/// 1つの種類（kind）の中の、1つの形（type）
public struct AIShape: Sendable {
    public var kind: ChatGPTTransfer.Kind
    /// 同じ kind に複数の形があるときの名前（fields.type）
    public var type: String?
    public var label: String
    public var actions: [ChatGPTTransfer.Action]
    public var fields: [AIField]
    public var note: String?

    func field(_ key: String) -> AIField? { fields.first { $0.key == key } }

    private static let minutesOfDay = AIRule.int(0...1439)
    private static let wholeWeek: JSONValue = .array((0...6).map { .number(Double($0)) })
    private static let weekdays = AIRule.list(.int(0...6), max: 7)
    private static let rounding = AIRule.choice(["floor", "round", "ceil"])
    private static let steps: [AIField] = [
        .init("name", "工程の名前", .text(1...100), required: true, example: .string("洗顔")),
        .init("group", "まとまり", .text(0...50), example: .string("顔")),
        .init("plannedMinutes", "目安の分", .nullable(.int(1...240))),
        .init("enabled", "使う", .bool),
        .init("position", "並び順（0 が先頭）", .int(0...200)),
    ]
    private static let alarmSounds: [String] = ["mt_chime.caf", "mt_beep.caf", "mt_soft.caf"]
        + SoundTone.allCases.map { SoundChoice.file($0, SoundScene.wake.rawValue) }
    private static let every: [ChatGPTTransfer.Action] = [.add, .edit, .delete]

    public static let all: [AIShape] = [workplace, place, setting, notification, deviceControl, morningStep, morningAlarm, morningDay, morningRoutine, nightStep, nightRoutine, cleaningArea, cleaningItem, belongingsItem, belongingsList, advice]

    private static let workplace = AIShape(kind: .workplace, label: "勤務先と給与の条件", actions: every, fields: [
        .init("name", "名前", .text(1...100), required: true, example: .string("カフェ")),
        .init("hourlyWage", "時給（円）", .nullable(.number(0...100_000)), example: .number(1200)),
        .init("transportMode", "交通費の決まり", .choice(TransportMode.allCases.map(\.rawValue))),
        .init("transportAmount", "交通費（円）", .int(0...1_000_000), example: .number(500)),
        .init("breakRules", "休憩の決まり", .list(.object([
            .init("id", "ID", .text(1...100)), .init("overMinutes", "勤務の分", .int(0...1440), required: true, example: .number(360)),
            .init("breakMinutes", "休憩の分", .int(0...480), required: true, example: .number(45)),
            .init("inclusive", "以上なら true・超えたら false", .bool),
    ]), max: 10)),
        .init("closingDay", "締め日（0 は月末）", .int(0...28), example: .number(0)),
        .init("paydayDay", "支給日（0 は月末）", .int(0...31), example: .number(25)),
        .init("paydayMonthOffset", "締めから支給までの月数", .int(0...12), example: .number(1)),
        .init("unitMinutes", "計算の単位（分）", .int(1...60), example: .number(15)),
        .init("unitRounding", "時間の端数", rounding), .init("yenRounding", "円の端数", rounding),
        .init("premiums", "割増", .list(.object([
            .init("id", "ID", .text(1...100)), .init("kind", "種類", .choice(PremiumRule.Kind.allCases.map(\.rawValue)), required: true),
            .init("rate", "率（0.25 = 25%増し）", .number(0...5), required: true, example: .number(0.25)),
            .init("thresholdMinutes", "時間外になる分", .int(0...1440), example: .number(480)),
            .init("fromMinute", "深夜の始まり（0時からの分）", minutesOfDay, example: .number(1320)),
            .init("toMinute", "深夜の終わり（0時からの分）", minutesOfDay, example: .number(300)),
            .init("weekdays", "曜日（0=日）", weekdays),
    ]), max: 20)),
        .init("color", "色", .color), .init("symbol", "SF Symbols の名前", .text(1...100), example: .string("briefcase.fill")),
        .init("address", "住所", .text(0...500)), .init("latitude", "緯度", .nullable(.number(-90...90)), example: .number(35.0)),
        .init("longitude", "経度", .nullable(.number(-180...180)), example: .number(135.7)), .init("memo", "メモ", .text(0...5000)),
        .init("commute", "通勤", .nullable(.object([
            .init("method", "手段", .choice(WorkplaceCommute.Method.allCases.map(\.rawValue)), required: true),
            .init("minutes", "移動の分", .int(1...360), required: true, example: .number(30)),
            .init("buffer", "余裕の分", .int(0...120), required: true),
    ]))),
        .init("noticeMinutes", "勤務の何分前に知らせるか", .int(0...1440), example: .number(15)),
        .init("belongings", "持ち物の名前", .list(.text(1...100), max: 100), example: .array(["制服".json])),
    ], note: "勤務先を削除しても、勤務の予定は残ります")
    private static let place = AIShape(kind: .place, label: "お気に入りの場所", actions: every, fields: [
        .init("name", "名前", .text(1...200), required: true, example: .string("京都駅")),
        .init("address", "住所", .text(0...500)),
        .init("lat", "緯度", .nullable(.number(-90...90)), example: .number(34.98)),
        .init("lng", "経度", .nullable(.number(-180...180)), example: .number(135.75)),
        .init("symbol", "SF Symbols の名前", .text(1...100), example: .string("star.fill")),
        .init("position", "並び順（0 が先頭）", .int(0...200)),
    ])
    private static let setting = AIShape(kind: .setting, label: "設定", actions: [.edit], fields: [.init("value", "値", .bool, required: true)],
            note: "id に設定の名前を入れます。使える値は settings の各行の use にあります")
    private static let notification = AIShape(kind: .notification, label: "通知の設定", actions: [.edit], fields: [.init("value", "値", .bool, required: true)],
            note: "使える値は notificationSettings の各行の use にあります")
    private static let deviceControl = AIShape(kind: .deviceControl, label: "デバイスコントロールの設定", actions: [.edit], fields: [.init("value", "値", .bool, required: true)],
            note: "使える値は deviceControl の各行の use にあります。実行中の制限は、終わるまで解除も弱めることもできません。1件だけのロックは予定・タスクの lockPhone で決めます")
    private static let morningStep = AIShape(kind: .morning, type: "step", label: "朝の工程", actions: every, fields: steps)
    private static let morningAlarm = AIShape(kind: .morning, type: "alarm", label: "起床アラーム（3件まで）", actions: every, fields: [
        .init("hour", "時", .int(0...23), required: true, example: .number(7)), .init("minute", "分", .int(0...59), required: true, example: .number(0)),
        .init("weekdays", "曜日（0=日。空なら毎日）", weekdays, example: .array([.number(1), .number(2)])),
        .init("enabled", "使う", .bool), .init("snoozeMinutes", "スヌーズの分（0 はなし）", .int(0...30), example: .number(5)),
        .init("sound", "音", .nullable(.choice(alarmSounds))), .init("label", "名前", .text(0...100)),
    ])
    private static let morningDay = AIShape(kind: .morning, type: "day", label: "その日だけの朝の工程", actions: every, fields: [
        .init("steps", "行う工程の ID", .list(.text(1...100), max: 100), required: true, example: .array(["face-1".json])),
    ], note: "id は yyyy-MM-dd の日付。削除するといつもの工程に戻ります")
    private static let morningRoutine = AIShape(kind: .morning, type: "routine", label: "朝の準備の設定", actions: [.edit], fields: [
        .init("bufferMinutes", "出発の何分前に終えるか", .int(0...180)),
    ], note: "id は routine")
    private static let nightStep = AIShape(kind: .night, type: "step", label: "夜の工程", actions: every, fields: steps)
    private static let nightRoutine = AIShape(kind: .night, type: "routine", label: "夜の準備の設定", actions: [.edit], fields: [
        .init("startMinute", "始める時刻（0時からの分。null は知らせない）", .nullable(minutesOfDay), example: .number(1320)),
        .init("weekdays", "曜日（0=日）", weekdays, example: wholeWeek),
    ], note: "id は routine")
    private static let cleaningArea = AIShape(kind: .cleaning, type: "area", label: "清掃の場所", actions: every, fields: [
        .init("name", "名前", .text(1...100), required: true, example: .string("玄関")),
        .init("symbol", "SF Symbols の名前", .text(1...100), example: .string("door.left.hand.open")),
        .init("position", "並び順（0 が先頭）", .int(0...200)),
    ], note: "場所を削除すると、中の箇所も一覧から外れます。履歴は残ります")
    private static let cleaningItem = AIShape(kind: .cleaning, type: "item", label: "清掃の箇所", actions: every, fields: [
        .init("name", "名前", .text(1...100), required: true, example: .string("床")),
        .init("areaID", "場所の ID", .text(1...100), required: true, example: .string("bath")),
        .init("frequency", "頻度（times 回 / every unit）", .nullable(.object([
            .init("times", "回数", .int(1...31), required: true, example: .number(1)), .init("every", "間隔", .int(1...365), required: true, example: .number(1)),
            .init("unit", "単位", .choice(CleanFrequency.Unit.allCases.map(\.rawValue)), required: true, example: .string("week")),
    ]))),
        .init("lastDone", "前回した時刻", .nullable(.time)), .init("estimatedMinutes", "目安の分", .nullable(.int(1...180))),
        .init("steps", "やり方", .nullable(.list(.text(1...200), max: 30))), .init("tools", "使う物", .nullable(.list(.text(1...100), max: 30))),
        .init("note", "メモ", .nullable(.text(0...2000))),
    ])
    private static let belongingsItem = AIShape(kind: .belongings, type: "item", label: "持ち物", actions: every, fields: [
        .init("name", "名前", .text(1...100), required: true, example: .string("充電器")),
        .init("category", "分類", .nullable(.text(0...100))), .init("archived", "しまう", .bool),
    ], note: "削除は「しまう」と同じです。記録は消えません")
    private static let belongingsList = AIShape(kind: .belongings, type: "list", label: "持ち物の一覧", actions: every, fields: [
        .init("items", "持ち物の名前", .list(.text(1...100), max: 100), required: true, example: .array(["財布".json, "鍵".json])),
        .init("enabled", "毎日の確認を使う（everyday だけ）", .bool),
    ], note: "id は everyday（いつもの持ち物）・class:all（授業すべて）・class:name:授業の名前。勤務先の持ち物は workplace の belongings")
    private static let advice = AIShape(kind: .advice, label: "ダッシュボードの助言", actions: every, fields: [
        .init("title", "見出し", .text(1...60), required: true, example: .string("早めに出ましょう")),
        .init("body", "本文", .text(0...300)), .init("day", "この日だけに出す", .nullable(.time)),
        .init("expiresAt", "期限", .time), .init("link", "押して開く画面", .nullable(.link)),
    ], note: "\(AIAdvice.limit)件まで。多いときは古いものから外れます。期限を省くと3日で消えます")

    static func find(_ kind: ChatGPTTransfer.Kind, _ type: String?) -> AIShape? { all.first { $0.kind == kind && $0.type == type } }
}

// MARK: - 設定の許可リスト

/// AI連携から読み書きできる設定。ここに無い設定・鍵・トークン・連携そのものの設定は、読めず書けない
public struct AISetting: Sendable {
    public enum Store: Equatable, Sendable {
        /// 端末の設定（UserDefaults のキー）
        case device(String)
        /// アプリのデータの設定（設定レコードの中の場所）
        case app([String])
    }
    public var id: String
    public var kind: ChatGPTTransfer.Kind
    public var label: String
    public var rule: AIRule
    /// 何も決めていないときの値
    public var fallback: JSONValue
    public var store: Store
    /// 読めるが、AI からは書けない
    public var readOnly = false
    /// 住所など。「全期間の記録を共有」がオンのときだけ渡す
    public var personal = false

    private static func device(_ key: String, _ label: String, _ rule: AIRule, _ fallback: JSONValue,
                               kind: ChatGPTTransfer.Kind = .setting, personal: Bool = false) -> AISetting {
        AISetting(id: key, kind: kind, label: label, rule: rule, fallback: fallback, store: .device(key), personal: personal)
    }
    private static func on(_ key: String, _ label: String, _ fallback: Bool = true, kind: ChatGPTTransfer.Kind = .setting) -> AISetting {
        device(key, label, .bool, .bool(fallback), kind: kind)
    }
    private static func n(_ x: Int) -> JSONValue { .number(Double(x)) }

    /// 端末の設定（この iPhone だけ）
    static let deviceSettings: [AISetting] = controlPrefs + noticePrefs + morningPrefs
        + travelPrefs + displayPrefs + accountPrefs
    // デバイスコントロール
    private static let controlPrefs: [AISetting] = [
        on("lock.morning", "朝の準備のあいだ、選んだアプリを制限する", kind: .deviceControl),
        on("pref.taskLockDefault", "新しいタスクにデバイスロックを付ける", kind: .deviceControl),
        on("pref.taskAlarmDefault", "新しいタスクにアラームを付ける", kind: .deviceControl),
        on("pref.countdown", "開始前の数え下げ（音と画面）", kind: .deviceControl),
        device("pref.countdownFrom", "数え下げを始める秒前", .choiceInt([180, 60]), n(180), kind: .deviceControl),
        on("pref.myClock", "始める前に、秒の数え下げと音を出す", kind: .deviceControl),
    ]
    // 通知
    private static let noticePrefs: [AISetting] = [
        on("pref.alarmsFollowSilent", "消音モードではアラームも鳴らさない（オフは時計アプリと同じで必ず鳴る）", kind: .notification),
        on("pref.wakeBreaksSilent", "消音モードでも起床だけは鳴らす", false, kind: .notification),
        on("pref.notifyChime", "通知を My Time の音で知らせる（オフは iPhone の標準の音）", kind: .notification),
        device("pref.sound.tone", "音色", .choice(SoundTone.allCases.map(\.rawValue)), "glass".json, kind: .notification),
        device("pref.sound.scenes", "場面ごとの音（場面 → 音色・standard・silent。書いた内容で全部置き換わる）",
               .map(.choice(SoundTone.allCases.map(\.rawValue) + [SoundChoice.standardValue, SoundChoice.silentValue]), max: 30), .object([:]), kind: .notification),
        on("pref.sound.effects", "操作の音", kind: .notification),
        on("pref.bringAlarm", "持ち物の確認がまだなら、出発前に鳴らす", kind: .notification),
        device("pref.bringAlarmLead", "持ち物を鳴らす、出発の何分前", .choiceInt([5, 10, 15, 30]), n(10), kind: .notification),
        on("pref.bringLayers", "持ち物を前の晩と出発の時刻にも知らせる", kind: .notification),
        device("pref.bringEveHour", "前の晩に知らせる時", .int(17...23), n(21), kind: .notification),
        on("pref.morningNudge", "朝の準備を始めていなければ、もう一度知らせる", kind: .notification),
        on("pref.liveDuring", "授業中・勤務中も、終わるまでロック画面に出す", kind: .notification),
        on("pref.morningCountdown", "朝の準備の10分前から数え下げを出す", kind: .notification),
    ]
    // 朝・起床
    private static let morningPrefs: [AISetting] = [
        device("pref.wakeMargin", "起きてから準備までのゆとり（分）", .int(0...180), n(30)),
        device("pref.wakeLead", "1つ目の起床アラームは何分前か", .int(0...120), n(15)),
        device("pref.morningLead", "朝を最初の予定の何分前に置くか", .int(0...360), n(120)),
        on("morning.autoWake", "起床の時刻を自動で決める"),
        device("morning.wake.days", "起床アラームの曜日（日=1・月=2・火=4・水=8・木=16・金=32・土=64 の合計）", .int(0...127), n(127)),
        device("morning.wake.lead", "ふだんの起床は何分前か（-1 は自動）", .choiceInt([-1, 0, 5, 10, 15, 20, 30]), n(-1)),
        on("pref.morningAssistant", "朝の準備中のチャイムと声"), on("pref.morningSpeak", "工程の名前を読み上げる", false),
        on("pref.morningShake", "振ると次の工程へ進む"), on("pref.morningFlip", "画面を伏せると次の工程へ進む"),
        on("pref.audioLockScreen", "画面を閉じても音声案内を続ける"),
        on("morning.showAlarms", "朝の画面にアラームを出す"), on("morning.showDeparture", "朝の画面に出発を出す"), on("morning.showHistory", "朝の画面に履歴を出す"),
        device("morning.historyDays", "朝の履歴の日数", .choiceInt([7, 14, 30]), n(7)),
    ]
    // 移動
    private static let travelPrefs: [AISetting] = [
        device("pref.travelBuffer", "移動時間の余裕（分）", .int(0...180), n(20)),
        device("pref.defaultTravel", "移動時間が空のときの移動（分。0 で付けない）", .int(0...360), n(30)),
        device("pref.classTravel", "授業の移動時間（分。0 で決めない）", .int(0...360), n(0)),
        device("pref.classPlace", "授業の場所が空のときの学校", .text(0...200), "".json),
        device("pref.classDepartWeekday", "授業の日の出発時刻（曜日 0=日 → 0時からの分）", .map(.int(0...1439), max: 7), .object([:])),
        device("pref.employerTravel", "勤務先ごとの移動時間（勤務先の ID → 分）", .map(.int(0...360), max: 50), .object([:])),
        device("maps.mode", "経路の手段", .choice(["transit", "walking", "driving"]), "transit".json),
    ]
    // 表示
    private static let displayPrefs: [AISetting] = [
        device("calendarMode", "カレンダーの表示", .choice(["day", "week", "month", "list"]), "day".json),
        on("pref.weekFromToday", "週の表示を今日から始める"),
        device("pref.otherPeople", "ほかの人の予定", .choice(["faint", "mini", "normal", "hidden"]), "faint".json),
        on("pref.monthShowRoutine", "月の表示に朝・夜・持ち物を出す", false),
        on("calendar.showTodayFocus", "カレンダーに今日のまとめを出す"), on("today.showTomorrow", "今日の画面に計画の列を出す", false),
        device("calendar.hourHeight", "1時間の高さ", .int(28...150), n(56)),
        device("calendar.monthRowHeight2", "月の1行の高さ", .choiceInt([56, 96, 128]), n(128)),
        device("calendar.weekVisible", "週の表示で見せる日数", .int(2...7), n(3)),
        device("pref.tapSpeed", "動きの速さ（0 はやい・1 ふつう・2 ゆっくり）", .int(0...2), n(1)),
        on("pref.tabMinimize", "下に動かしたらタブを小さくする"), on("pref.haptics", "軽い振動"), on("clock.showSeconds", "時計に秒を出す"),
        on("pref.tickerOn", "今日のお知らせの行"), device("pref.tickerSeconds", "お知らせが変わる秒", .choiceInt([5, 8, 15]), n(5)),
        device("tasks.sort", "タスクの並び", .choice(["time", "deadline", "created", "title"]), "time".json),
        device("tasks.group", "タスクのまとめ方", .choice(["when", "category", "none"]), "when".json),
        on("tasks.showLife", "タスクに生活を出す"), on("tasks.showNext", "タスクに次にすることを出す"),
        on("life.showMorning", "生活に朝を出す"), on("life.showNight", "生活に夜を出す"), on("life.showCleaning", "生活に清掃を出す"),
        on("life.showBelongings", "生活に持ち物を出す"), on("life.showFocus", "生活にデバイスコントロールを出す"), on("life.showJob", "生活にアルバイトを出す"),
        on("cleaning.displayMap", "清掃を間取りで出す"), on("cleaning.showNeglected", "長く清掃していない箇所を出す"),
        device("cleaning.neglectedOrder", "長く清掃していない箇所の並び", .choice(["overdue", "area"]), "overdue".json),
    ]
    // 自分のこと
    private static let accountPrefs: [AISetting] = [
        device("account.name", "名前", .text(0...100), "".json, personal: true), device("account.school", "学校", .text(0...200), "".json, personal: true),
        device("account.grade", "学年", .text(0...50), "".json, personal: true),
        device("account.homeAddress", "自宅の住所", .text(0...500), "".json, personal: true),
        device("account.schoolAddress", "学校の住所", .text(0...500), "".json, personal: true),
    ]

    private static func app(_ id: String, _ path: [String], _ label: String, _ rule: AIRule, _ fallback: JSONValue,
                            kind: ChatGPTTransfer.Kind = .setting, readOnly: Bool = false) -> AISetting {
        AISetting(id: id, kind: kind, label: label, rule: rule, fallback: fallback, store: .app(path), readOnly: readOnly)
    }

    static let appSettings: [AISetting] = {
        let live = LiveKind.allCases.map(\.rawValue)
        var out: [AISetting] = [
            app("theme", ["theme"], "外観", .choice(["system", "light", "dark"]), "system".json),
            app("laneFocus", ["laneFocus"], "今日の画面のレーンの幅", .choice(["both", "main", "detail"]), "both".json),
            app("suggestFromHour", ["suggestFromHour"], "活動する時間の始まり（時）", .int(0...12), n(7)),
            app("suggestToHour", ["suggestToHour"], "活動する時間の終わり（時）", .int(13...24), n(23)),
            app("notifications.enabled", ["iosNotifications"], "予定の通知を使う", .bool, .bool(true), kind: .notification),
            app("notifications.minutesBefore", ["iosNotifyMinutes"], "予定の何分前に知らせるか", .int(0...1440), n(5), kind: .notification),
        ]
        let policy = "iosNotificationPolicy"
        out += [
            app("policy.mutedKinds", [policy, "mutedKinds"], "知らせない種類", .list(.choice(NoticeKind.allCases.map(\.rawValue)), max: 7), .array([]), kind: .notification),
            app("policy.mutedCalendars", [policy, "mutedCalendars"], "知らせないカレンダーの ID", .list(.text(1...200), max: 50), .array([]), kind: .notification),
            app("policy.quietHoursEnabled", [policy, "quietHoursEnabled"], "静かな時間を使う", .bool, .bool(false), kind: .notification),
            app("policy.quietStartHour", [policy, "quietStartHour"], "静かな時間の始まり（時）", .int(0...23), n(22), kind: .notification),
            app("policy.quietEndHour", [policy, "quietEndHour"], "静かな時間の終わり（時）", .int(0...23), n(7), kind: .notification),
            app("policy.hideDetails", [policy, "hideDetails"], "通知に中身を出さない", .bool, .bool(false), kind: .notification),
            app("policy.taskMinutes", [policy, "taskMinutes"], "タスクの何分前に知らせるか", .int(0...1440), n(5), kind: .notification),
            app("policy.deadlineMinutes", [policy, "deadlineMinutes"], "締切の何分前に知らせるか", .int(0...1440), n(180), kind: .notification),
        ]
        let liveKey = "iosLiveActivity"
        out += [
            app("live.disabled", [liveKey, "disabled"], "ロック画面に出さない種類", .list(.choice(live), max: live.count), .array([]), kind: .notification),
            app("live.classLeadMinutes", [liveKey, "classLeadMinutes"], "授業を何分前から出すか", .int(0...120), n(60), kind: .notification),
            app("live.classEndAfterStart", [liveKey, "classEndAfterStart"], "授業を開始の何分後に終えるか", .int(0...120), n(10), kind: .notification),
            app("live.transitLeadMinutes", [liveKey, "transitLeadMinutes"], "移動を何分前から出すか", .int(0...120), n(30), kind: .notification),
            app("live.checkpointLeadMinutes", [liveKey, "checkpointLeadMinutes"], "チェックポイントを何分前から出すか", .int(0...120), n(30), kind: .notification),
            app("live.eventLeadMinutes", [liveKey, "eventLeadMinutes"], "予定を何分前から出すか", .int(0...120), n(15), kind: .notification),
            app("live.maxConcurrent", [liveKey, "maxConcurrent"], "ロック画面に同時に出す数", .int(1...2), n(1), kind: .notification),
            app("live.privacy", [liveKey, "privacy"], "ロック画面に名前と場所を出さない", .bool, .bool(false), kind: .notification),
            app("live.priorityOrder", [liveKey, "priorityOrder"], "ロック画面で優先する順", .list(.choice(live), max: live.count), .array([]), kind: .notification),
            app("live.pausedUntil", [liveKey, "pausedUntil"], "ロック画面の表示を止める期限", .nullable(.time), .null, kind: .notification),
            app("night.lockPhone", ["iosNight", "lockPhone"], "夜の準備のあいだ、選んだアプリを制限する", .bool, .bool(false), kind: .deviceControl),
        ]
        // 自動削除は記録が消えるので、AI からは読むだけ
        let auto = "iosAutoDelete"
        out += [
            app("autoDelete.enabled", [auto, "enabled"], "古い記録の自動削除（アプリでだけ変えられます）", .bool, .bool(false), readOnly: true),
            app("autoDelete.days", [auto, "days"], "自動削除までの日数（アプリでだけ変えられます）", .int(2...365), n(7), readOnly: true),
        ]
        let spec = AIRule.object([
            .init("enabled", "使う", .bool), .init("symbol", "SF Symbols の名前", .nullable(.text(1...100)), example: "star.fill".json),
            .init("color", "色", .nullable(.color)), .init("defaultMinutes", "既定の長さ（分）", .nullable(.int(5...1440)), example: n(60)),
            .init("notifyBefore", "既定の通知（何分前）", .nullable(.int(0...1440))),
            .init("repeatRule", "既定の繰り返し", .nullable(.choice(["none", "daily", "weekly", "monthly"]))),
            .init("calendarDisplay", "カレンダーへの出し方", .choice(["normal", "quiet", "hidden"])),
            .init("autoStart", "時刻になったら自動で始める", .bool),
        ])
        out += SPEC_PICKABLE.map { d in
            app("type.\(d.id.rawValue)", ["iosSpecSettings", d.id.rawValue], "種類「\(d.name)」の設定", spec,
                .object(["enabled": .bool(true), "calendarDisplay": "normal".json, "autoStart": .bool(false)]))
        }
        return out
    }()

    public static let all: [AISetting] = deviceSettings + appSettings
    static let byID: [String: AISetting] = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    /// 端末の設定のうち、橋渡し（DevicePrefsBridge）が読み書きしてよいキー
    public static let deviceRules: [String: AISetting] = Dictionary(deviceSettings.compactMap { s in
        if case .device(let key) = s.store { return (key, s) }
        return nil
    }, uniquingKeysWith: { a, _ in a })
    /// 設定レコードのうち、書くことがある一番上のキー（取り消しの対象）
    static let appRoots: Set<String> = Set(appSettings.compactMap { s in
        if case .app(let path) = s.store { return path.first }
        return nil
    })

    /// 種類の設定だけが知る値を渡す（テンプレートなど、書けない中身は出さない）
    func shown(_ stored: JSONValue?) -> JSONValue {
        guard let stored, !stored.isNull else { return fallback }
        if case .object(let fields) = rule {
            let allowed = Set(fields.map(\.key))
            return fallback.merging(.object((stored.objectValue ?? [:]).filter { allowed.contains($0.key) }))
        }
        return stored
    }
}
