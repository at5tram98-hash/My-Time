import Foundation

// MARK: - 音の一式
//
// 場面ごとに旋律と楽器の組み合わせを変え、音色（楽団）で全体の雰囲気を選ぶ。音そのものは tools/make-sound-library.swift で作り、
// ファイル名は mt_<音色>_<場面>.caf。

/// 音色
public enum SoundTone: String, CaseIterable, Sendable, Identifiable {
    case glass, wood, harp, keys, synth, drop, choir, brass
    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .glass: return "クリスタル"
        case .wood: return "森の楽団"
        case .harp: return "オーケストラ"
        case .keys: return "カフェ"
        case .synth: return "エレクトロ"
        case .drop: return "和と水"
        case .choir: return "聖歌隊"
        case .brass: return "ビッグバンド"
        }
    }
    public var note: String {
        switch self {
        case .glass: return "チェレスタ・ビブラフォン・鐘・弦"
        case .wood: return "マリンバ・カリンバ・クラリネット・ギター"
        case .harp: return "ハープ・フルート・ホルン・ティンパニ"
        case .keys: return "ピアノ・ギター・ベース・ブラシ"
        case .synth: return "シンセ・スチールパン・クラップ"
        case .drop: return "琴・尺八・水滴・風鈴・和太鼓"
        case .choir: return "合唱・オルガン・ハンドベル・弦"
        case .brass: return "ブラス・サックス・ウッドベース・ハイハット"
        }
    }
    public var symbol: String {
        switch self {
        case .glass: return "bell.fill"
        case .wood: return "leaf.fill"
        case .harp: return "music.note"
        case .keys: return "cup.and.saucer.fill"
        case .synth: return "waveform"
        case .drop: return "drop.fill"
        case .choir: return "person.3.fill"
        case .brass: return "music.quarternote.3"
        }
    }
}

/// 知らせの場面
public enum SoundScene: String, CaseIterable, Sendable, Identifiable {
    case event, start, `class`, shift, leavesoon, leave
    case task, missing, check, due, quiz
    case wake, wakecheck, hurry, bring, night
    case meal, medicine, cleaning
    case rest, restend, study, workout, bath, outing
    public var id: String { rawValue }

    public enum Group: String, CaseIterable, Sendable { case plan = "予定と出発", task = "タスク", morning = "朝と夜", life = "生活" }
    public var group: Group {
        switch self {
        case .event, .start, .class, .shift, .leavesoon, .leave: return .plan
        case .task, .missing, .check, .due, .quiz: return .task
        case .wake, .wakecheck, .hurry, .bring, .night: return .morning
        case .meal, .medicine, .cleaning, .rest, .restend, .bath, .workout, .outing: return .life
        case .study: return .task
        }
    }

    public var label: String {
        switch self {
        case .event: return "予定の前"
        case .start: return "予定の開始"
        case .class: return "授業"
        case .shift: return "勤務"
        case .leavesoon: return "もうすぐ出発"
        case .leave: return "出発の時刻"
        case .task: return "タスクの開始"
        case .missing: return "まだ始めていないとき"
        case .check: return "確認・チェックポイント"
        case .due: return "締切"
        case .quiz: return "小テスト"
        case .wake: return "起床"
        case .wakecheck: return "起きたかの確認"
        case .hurry: return "急ぐとき"
        case .bring: return "持ち物"
        case .night: return "夜の準備"
        case .meal: return "食事"
        case .medicine: return "薬"
        case .cleaning: return "清掃"
        case .rest: return "休憩の始まり"
        case .restend: return "休憩の終わり"
        case .study: return "勉強・課題"
        case .workout: return "運動"
        case .bath: return "お風呂"
        case .outing: return "おでかけ・旅行"
        }
    }

    /// 通知の ID と、相手の種類から場面を決める。決まった音のない知らせは nil（iOS の標準の音）
    public static func of(noticeID id: String, spec: SpecTypeId? = nil) -> SoundScene? {
        let head = id.split(separator: ":", maxSplits: 1).first.map(String.init) ?? id
        let body = id.split(separator: ":", maxSplits: 1).dropFirst().first.map(String.init) ?? ""
        switch head {
        case "leave": return .leavesoon
        case "leave0", "bring-leave": return .leave
        case "quiz": return .quiz
        case "due": return .due
        case "restend": return .restend
        case "cp", "cp0", "cpalarm": return .check
        case "bring", "bring-eve": return .bring
        case "mnudge", "alarm1", "alarm2": return .hurry
        case "morning": return body.hasPrefix("wake-" + WakeCheck.prefix) ? .wakecheck : .wake
        case "lock":
            if body.hasPrefix("night:") { return .night }
            return body.hasSuffix("-0") ? of(spec) ?? .start : .hurry
        case "task-reminder": return id.hasSuffix(".missingStart") ? .missing : of(spec) ?? .task
        case "alarm0": return of(spec) ?? .task
        case "event0": return of(spec) ?? .start
        default:
            if head == "event" || head.hasPrefix("event-") { return of(spec) ?? .event }
            if head == "check" || head.hasPrefix("check-") { return .check }
            return nil
        }
    }

    /// 種類だけで決まる場面
    private static func of(_ spec: SpecTypeId?) -> SoundScene? {
        switch spec {
        case .class?: return .class
        case .shift?: return .shift
        case .meal?, .breakfast?, .lunch?, .dinner?, .cooking?: return .meal
        case .medicine?: return .medicine
        case .cleaning?, .chores?: return .cleaning
        case .nap?, .leisure?: return .rest
        case .assignment?, .report?, .exam?, .language?, .certification?, .reading?, .focus?, .groupWork?, .seminar?: return .study
        case .workout?, .club?: return .workout
        case .bath?, .beauty?: return .bath
        case .outing?, .trip?, .transit?, .happening?: return .outing
        default: return nil
        }
    }
}

/// 操作の音
public enum SoundEffect: String, CaseIterable, Sendable, Identifiable {
    case off = "fxoff", on = "fxon", save = "fxsave", undo = "fxundo", step = "fxstep", begin = "fxbegin"
    case lock = "fxlock", done = "fxdone", error = "fxerror", unlock = "fxunlock", all = "fxall"
    public var id: String { rawValue }
    /// 同じ操作で重なったとき、どれを鳴らすか（並びの後ろほど優先）
    public var rank: Int { Self.allCases.firstIndex(of: self) ?? 0 }
    public var label: String {
        switch self {
        case .off: return "印を外す"
        case .on: return "印を付ける"
        case .save: return "追加・保存"
        case .undo: return "元に戻す"
        case .step: return "次の工程へ"
        case .begin: return "始める"
        case .lock: return "集中モードの開始"
        case .done: return "完了"
        case .error: return "うまくいかなかったとき"
        case .unlock: return "集中モードの終わり"
        case .all: return "全部終わったとき"
        }
    }
}

/// 選んだ音。場面ごとに変えなければ、全体の音色に従う
public struct SoundChoice: Equatable, Sendable {
    public enum Output: Equatable, Sendable { case file(String), standard, silent }
    public static let standardValue = "standard", silentValue = "silent"

    /// MyTime の音を使うか（使わないときは iOS の標準の音）
    public var enabled: Bool
    public var tone: SoundTone
    /// 場面 → 音色の名前・standard・silent
    public var scenes: [String: String]

    public init(enabled: Bool = true, tone: SoundTone = .glass, scenes: [String: String] = [:]) {
        self.enabled = enabled; self.tone = tone; self.scenes = scenes
    }

    public func output(_ scene: SoundScene?) -> Output {
        guard let scene else { return .standard }
        let own = scenes[scene.rawValue]
        if own == Self.silentValue { return .silent }
        if own == Self.standardValue || !enabled { return .standard }
        return .file(Self.file(own.flatMap(SoundTone.init) ?? tone, scene.rawValue))
    }

    public func effect(_ effect: SoundEffect) -> String { Self.file(tone, effect.rawValue) }
    public static func file(_ tone: SoundTone, _ name: String) -> String { "mt_\(tone.rawValue)_\(name).caf" }
}
