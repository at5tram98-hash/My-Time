import Foundation
import MyTimeCore

/// 「表示と動き」で選べる好み（この端末だけ。UserDefaults）
enum Prefs {
    static let tapSpeed = "pref.tapSpeed"            // 0 はやい・1 ふつう・2 ゆっくり
    static let tabMinimize = "pref.tabMinimize"      // 下にスクロールしたらタブバーを小さく
    static let travelBuffer = "pref.travelBuffer"    // 移動時間の余裕（分）
    static let wakeMargin = "pref.wakeMargin"        // 起きてから準備までのゆとり（分）
    static let wakeLead = "pref.wakeLead"            // 1つ目の起床アラームは何分前
    static let morningLead = "pref.morningLead"      // 朝を最初の予定の何分前に置くか
    static let tickerOn = "pref.tickerOn"            // 今日のお知らせの行
    static let tickerSeconds = "pref.tickerSeconds"  // お知らせが変わる間隔（秒）
    static let otherPeople = "pref.otherPeople"      // ほかの人の予定：faint・normal・hidden
    static let defaultTravel = "pref.defaultTravel"  // 移動時間が空の授業・場所のある予定の移動（分）。0 で付けない
    static let classDepartWeekday = "pref.classDepartWeekday" // 授業の日の出発時刻（曜日 → 分）
    static let classDepartDay = "pref.classDepartDay"         // 授業の日の出発時刻（その日の 0:00 → 分）
    static let classTravel = "pref.classTravel"               // 授業の移動時間（1つの授業で入れた値を全授業に）
    static let classPlace = "pref.classPlace"                 // 授業の場所が空のときの学校
    static let employerTravel = "pref.employerTravel"         // バイト先ごとの移動時間（勤務先 ID → 分）
    static let travelRoutes = "pref.travelRoutes"             // 場所から場所への移動時間（手で決めた分。「出発地→行き先」→ 分）
    static let travelRoutesAuto = "pref.travelRoutesAuto"     // 同じ形で、マップで調べた分（手で決めた分が優先）
    static let weekFromToday = "pref.weekFromToday"  // 週表示は今日から（オフ：日曜から）
    static let haptics = "pref.haptics"              // 軽い振動
    static let bringAlarm = "pref.bringAlarm"        // 出発前に、持ち物の確認がまだなら鳴らす
    static let bringAlarmLead = "pref.bringAlarmLead" // 出発の何分前に（分）
    static let bringLayers = "pref.bringLayers"      // 前の晩と出発の時刻にも知らせる（既定オン）
    static let bringEveHour = "pref.bringEveHour"    // 前の晩の何時に（時）
    static let morningNudge = "pref.morningNudge"    // 朝の準備を始めていなければ、もう一度知らせる
    static let monthShowRoutine = "pref.monthShowRoutine" // 月の表示に朝・夜・持ち物チェックを出す（既定は出さない）
    static let calendarLocked = "pref.calendarLocked"     // カレンダーの鍵（閉めている間は、動かす・長押しで作るを止める。既定オフ）
    static let myClock = "pref.myClock"              // My Clock：始める前に秒の数え下げと音
    static let morningAssistant = "pref.morningAssistant" // Morning Assistant：朝の準備中のチャイムと声
    static let morningShake = "pref.morningShake"    // 朝の準備：振ると次の工程へ
    static let morningFlip = "pref.morningFlip"      // 朝の準備：画面を伏せると次の工程へ
    static let liveDuring = "pref.liveDuring"             // 授業中・勤務中も、終わるまでダイナミックアイランドに出す（既定オン）
    static let audioLockScreen = "pref.audioLockScreen"   // 画面を閉じても（ロック中も）音声案内を続ける（既定オン）
    static let alarmsFollowSilent = "pref.alarmsFollowSilent" // 消音モードではアラームも鳴らさない（既定オン。通知の音で知らせる）
    static let wakeBreaksSilent = "pref.wakeBreaksSilent"     // その間も、起床だけは消音モードで鳴らす（既定オン）
    static let notifyChime = "pref.notifyChime"           // 予定・朝・チェックポイントの通知をチャイムの音で（既定オン）
    static let morningCountdown = "pref.morningCountdown" // 朝の準備の10分前から、ダイナミックアイランドで数え下げとチャイム（既定オン）
    static let morningSpeak = "pref.morningSpeak"    // 朝の準備：工程の名前を読み上げる

    static let taskAlarmDefault = "pref.taskAlarmDefault" // 新しいタスクにアラームを付ける（既定オン）
    static let taskLockDefault = "pref.taskLockDefault"   // 新しいタスクにデバイスロックを付ける（既定オン）
    static let countdown = "pref.countdown"               // 開始前の数え下げ（音と画面。既定オン）
    static let countdownFrom = "pref.countdownFrom"       // 何秒前から（180 か 60）

    /// 開始前の数え下げの設定
    static var countdownPlan: CountdownPlan { CountdownPlan(enabled: bool(countdown, true), fromSeconds: int(countdownFrom, 180)) }

    static func int(_ k: String, _ d: Int) -> Int { UserDefaults.standard.object(forKey: k) as? Int ?? d }
    static func bool(_ k: String, _ d: Bool) -> Bool { UserDefaults.standard.object(forKey: k) as? Bool ?? d }
    static func string(_ k: String, _ d: String) -> String { UserDefaults.standard.string(forKey: k) ?? d }

    /// ほかの人の予定をうすく出すか
    static var dimOthers: Bool { string(otherPeople, "faint") == "faint" }
    /// ほかの人の予定を小さく（日の表示は右端の細い帯・月は点・一覧は1行にまとめる）
    static var minimizeOthers: Bool { string(otherPeople, "faint") == "mini" }
    /// ほかの人の予定を出さないか
    static var hideOthers: Bool { string(otherPeople, "faint") == "hidden" }

    /// コアの決まりに反映する（起動時・変えたとき）
    static func apply() {
        MorningAuto.leadMinutes = int(morningLead, 120)
        MorningAuto.wakeMargin = int(wakeMargin, 30)
        MorningAuto.firstAlarmLead = int(wakeLead, 15)
        TaskStartDefaults.settings = TaskStartSettings(alarm: bool(taskAlarmDefault, true), lock: bool(taskLockDefault, true))
        applyDeparture()
    }

    /// 出発の決まり（既定の移動時間・授業の日の出発時刻）をコアへ
    static func applyDeparture() {
        let travel = int(defaultTravel, 30)
        let wd = (UserDefaults.standard.dictionary(forKey: classDepartWeekday) as? [String: Int]) ?? [:]
        let dd = (UserDefaults.standard.dictionary(forKey: classDepartDay) as? [String: Int]) ?? [:]
        let ct = (UserDefaults.standard.object(forKey: classTravel) as? Int).flatMap { $0 > 0 ? $0 : nil }
        // 授業の学校：設定 → アカウントの学校 → 既定（地図に出す学校と同じにする）
        let place = [UserDefaults.standard.string(forKey: classPlace), UserDefaults.standard.string(forKey: AccountKeys.school)]
            .compactMap { $0 }.first { !$0.isEmpty } ?? "京都産業大学"
        // 勤務先の「勤務先への移動」で決めた時間があれば、前にシフトで入れた値より優先する（編集画面と同じ順）
        let et = ((UserDefaults.standard.dictionary(forKey: employerTravel) as? [String: Int]) ?? [:])
            .merging(employerCommutes.mapValues(\.totalMinutes)) { _, set in set }
        Departure.settings = DepartureSettings(
            defaultTravelMinutes: travel > 0 ? travel : nil,
            classWeekday: Dictionary(uniqueKeysWithValues: wd.compactMap { k, v in Int(k).map { ($0, v) } }),
            classDay: Dictionary(uniqueKeysWithValues: dd.compactMap { k, v in EpochMs(k).map { ($0, v) } }),
            classTravelMinutes: ct, classPlace: place, employerTravel: et,
            employerBuffer: employerCommutes.mapValues(\.bufferMinutes), employerPlaces: employerNames,
            routes: routes(travelRoutesAuto).merging(routes(travelRoutes)) { _, hand in hand })
    }

    /// 勤務先の移動の設定と名前（AppModel が読み直すたびに渡す）
    private static var employerCommutes: [String: WorkplaceCommute] = [:]
    private static var employerNames: [String: String] = [:]
    static func useEmployers(_ list: [MTEmployer]) {
        employerCommutes = Dictionary(list.compactMap { e in e.pay.commute.map { (e.id, $0) } }, uniquingKeysWith: { a, _ in a })
        employerNames = Dictionary(list.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        applyDeparture()
    }

    static func routes(_ key: String) -> [String: Int] { (UserDefaults.standard.dictionary(forKey: key) as? [String: Int]) ?? [:] }
    /// 場所から場所への移動時間を覚える（minutes が nil なら忘れる）
    static func rememberRoute(from: String, to: String, minutes: Int?, measured: Bool = false) {
        guard !from.isEmpty, !to.isEmpty else { return }
        let key = measured ? travelRoutesAuto : travelRoutes
        var d = routes(key)
        d[DepartureSettings.routeKey(from: from, to: to)] = minutes
        UserDefaults.standard.set(d, forKey: key)
        applyDeparture()
    }

    /// 授業・バイトの移動時間を覚えて、ほかの授業・同じバイト先のシフトに引き継ぐ
    static func rememberTravel(minutes: Int?, isClass: Bool, employerId: String?) {
        // 「移動なし（0）」はその予定だけのこと。引き継がない
        guard let minutes, minutes > 0 else { return }
        if isClass { UserDefaults.standard.set(minutes, forKey: classTravel) }
        if let id = employerId {
            var d = (UserDefaults.standard.dictionary(forKey: employerTravel) as? [String: Int]) ?? [:]
            d[id] = minutes
            UserDefaults.standard.set(d, forKey: employerTravel)
        }
        applyDeparture()
    }

    /// 授業の日の出発時刻を決める（weekday を渡すと曜日ごと、day を渡すとその日だけ。minute が nil なら消す）
    static func setClassDeparture(weekday: Int? = nil, day: EpochMs? = nil, minute: Int?) {
        let key = day != nil ? classDepartDay : classDepartWeekday
        var d = (UserDefaults.standard.dictionary(forKey: key) as? [String: Int]) ?? [:]
        let k = day.map { String($0) } ?? String(weekday ?? 0)
        d[k] = minute
        // 過ぎた日の分は捨てる（増え続けないように）
        if day != nil {
            let old = EpochMs(Date().timeIntervalSince1970 * 1000) - 14 * DAY
            d = d.filter { (EpochMs($0.key) ?? 0) >= old }
        }
        UserDefaults.standard.set(d, forKey: key)
        applyDeparture()
    }
    static func classDeparture(weekday: Int) -> Int? { ((UserDefaults.standard.dictionary(forKey: classDepartWeekday) as? [String: Int]) ?? [:])[String(weekday)] }
    static func classDeparture(day: EpochMs) -> Int? { ((UserDefaults.standard.dictionary(forKey: classDepartDay) as? [String: Int]) ?? [:])[String(day)] }
}
