import Foundation
import SwiftUI
import MyTimeCore

/// iOS 版だけの生活支援データ（清掃・朝・Live Activity・種類ごとの設定・確定した給与）。
///
/// 保存先は設定のレコード（`settings.raw`）の iOS 専用キー。Web 版は知らない項目を残したまま無視するので、
/// 移行ファイル・同期で Web 版を経由しても消えない。既存の予定・タスクには手を加えない（追加のキーだけ）。
/// 同じ値を2回保存しても1件のまま（キーごとに丸ごと置き換える）。
enum LifeKey: String {
    case cleaning = "iosCleaning"
    case morning = "iosMorning"
    case live = "iosLiveActivity"
    case specSettings = "iosSpecSettings"
    case confirmedPay = "iosConfirmedPay"
    case notificationPolicy = "iosNotificationPolicy"
    case autoDelete = "iosAutoDelete"
    case everydayBring = "iosEverydayBring"
    case night = "iosNight"
}

/// いつもの持ち物（毎日・出かける日に確かめる物）。確認の印は日ごと
struct EverydayBring: Codable, Equatable {
    var items: [String] = ["財布", "鍵", "スマホ"]
    var enabled = true
    /// "yyyy-MM-dd" → 確認した物
    var checked: [String: [String]] = [:]
}

extension AppModel {
    func lifeValue<T: Decodable>(_ key: LifeKey, as type: T.Type) -> T? {
        guard let v = settings.raw[key.rawValue], v != .null else { return nil }
        if let hit = lifeCache[key.rawValue] as? T { return hit }
        let value = try? v.decode(type)
        if let value { lifeCache[key.rawValue] = value }
        return value
    }

    /// 保存する。message を付けると、iPhone を振って元に戻せる
    @discardableResult
    func setLifeValue<T: Encodable>(_ key: LifeKey, _ value: T, message: String? = nil) -> Bool {
        let json: JSONValue
        do { json = try JSONValue.from(value) }
        catch { errorMessage = error.localizedDescription; return false }
        let before = settings.raw[key.rawValue] ?? .null
        guard before != json else { return true }
        let saved = perform {
            try repo.store.transaction {
                var current = repo.settings()
                current.raw = current.raw.merging(.object([key.rawValue: json]))
                repo.store.putSettings(current.json)
            }
        }
        guard saved else { return false }
        if let message {
            toast = Toast(text: message, undo: { [weak self] in
                self?.perform {
                    guard let self else { return }
                    try self.repo.store.transaction {
                        var current = self.repo.settings()
                        // 後から同じ記録（清掃の新しい回など）を変えていたら、丸ごと過去へ戻さない
                        guard (current.raw[key.rawValue] ?? .null) == json else {
                            throw RepositoryError("このあとに別の変更があるため、元に戻せません")
                        }
                        current.raw = current.raw.merging(.object([key.rawValue: before]))
                        self.repo.store.putSettings(current.json)
                    }
                }
            })
        }
        return true
    }

    // MARK: いつもの持ち物

    var everydayBring: EverydayBring { lifeValue(.everydayBring, as: EverydayBring.self) ?? EverydayBring() }
    func saveEverydayBring(_ b: EverydayBring) {
        var b = b
        // 古い日の印は7日分だけ残す
        let keep = Set((0..<7).map { dayKey(time.addDays(now, -$0)) })
        b.checked = b.checked.filter { keep.contains($0.key) }
        setLifeValue(.everydayBring, b)
    }
    func dayKey(_ t: EpochMs) -> String {
        let c = time.calendar.dateComponents([.year, .month, .day], from: time.date(t))
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    // MARK: 清掃

    var cleaning: CleaningBook { lifeValue(.cleaning, as: CleaningBook.self) ?? .template() }
    @discardableResult
    func saveCleaning(_ b: CleaningBook, message: String? = nil) -> Bool { setLifeValue(.cleaning, b, message: message) }

    func startCleaning(areaIDs: Set<String>, itemIDs: Set<String>?, linkedTaskID: String?) -> Bool {
        let at = now
        return updateCleaning { book in
            guard book.active == nil else { throw RepositoryError("進行中の清掃があります") }
            let areas = book.areas.filter { areaIDs.contains($0.id) }
            let items = areas.flatMap(\.items)
            let available = Set(items.map(\.id))
            let picked = itemIDs.map { available.intersection($0) } ?? available
            guard !picked.isEmpty else { throw RepositoryError("清掃する箇所を選んでください") }
            guard itemIDs == nil || itemIDs == picked else { throw RepositoryError("清掃箇所が変わりました。候補を選び直してください") }
            let scopedAreas = areas.filter { area in area.items.contains { picked.contains($0.id) } }
            let linked = linkedTaskID.flatMap { repo.task($0) }.flatMap { task in
                task.specType == .cleaning && !task.isDone && !task.isCancelled && !task.isArchived ? task : nil
            }
            if linkedTaskID != nil && linked == nil { throw RepositoryError("この清掃タスクは開始できません") }
            if let linked {
                if linked.status == .notStarted { try repo.taskAction(linked.id, .start) }
                if linked.status == .paused { try repo.taskAction(linked.id, .resume) }
            }
            book.active = CleaningSession(startedAt: at, areaIds: scopedAreas.map(\.id),
                                          taskID: linked?.id, selectedItemIDs: picked)
        }
    }

    func finishCleaning(sessionID: String, areaID: String? = nil) -> CleaningSession? {
        let at = now
        var saved: CleaningSession?
        let message = cleaning.active?.taskID == nil ? "清掃を記録しました" : nil
        let ok = updateCleaning(undoMessage: message) { book in
            guard let session = book.active, session.id == sessionID else {
                throw RepositoryError("清掃の状態が変わりました。開き直して確認してください")
            }
            if let areaID {
                saved = book.finishArea(areaID, at: at)
            } else {
                saved = book.finish(at: at)
            }
            guard saved != nil else { throw RepositoryError("この場所の清掃はすでに記録されています") }
            if book.active == nil, let taskID = session.taskID, let task = repo.task(taskID),
               !task.isDone, !task.isCancelled, !task.isArchived, task.status != .notStarted {
                try repo.taskAction(taskID, .finish)
            }
        }
        return ok ? saved : nil
    }

    /// 間違えて始めた清掃をやめる。記録は残さず、この回で始めた清掃タスクは始める前（途中からの分は一時停止）に戻す
    func cancelCleaning(sessionID: String) -> Bool {
        updateCleaning { book in
            guard let session = book.active, session.id == sessionID else {
                throw RepositoryError("清掃の状態が変わりました。開き直して確認してください")
            }
            book.active = nil
            guard let id = session.taskID, let task = repo.task(id), task.status == .running else { return }
            let actions = availableActions(task)
            if (task.actualStart ?? 0) >= session.startedAt - MINUTE, actions.contains(.undoStart) { try repo.taskAction(id, .undoStart) }
            else if actions.contains(.pause) { try repo.taskAction(id, .pause) }
        }
    }

    func setCleaningStatus(_ status: CleaningStatus, itemID: String, sessionID: String,
                           expected: CleaningStatus) -> Bool {
        updateCleaning { book in
            guard var session = book.active, session.id == sessionID,
                  session.statuses(in: book.areas).contains(where: { $0.item.id == itemID && $0.status == expected }) else {
                throw RepositoryError("清掃箇所の状態が変わりました。開き直して確認してください")
            }
            session.results[itemID] = status
            book.active = session
        }
    }

    func addCleaningArea(_ areaID: String, to sessionID: String) -> Bool {
        updateCleaning { book in
            guard var session = book.active, session.id == sessionID,
                  let area = book.areas.first(where: { $0.id == areaID && !$0.items.isEmpty }) else {
                throw RepositoryError("清掃の状態が変わりました。開き直して確認してください")
            }
            guard !session.areaIds.contains(areaID) else { return }
            session.areaIds.append(areaID)
            session.selectedItemIDs?.formUnion(area.items.map(\.id))
            book.active = session
        }
    }

    func markCleaned(areaID: String, itemID: String) -> Bool {
        let at = now
        return updateCleaning(undoMessage: "清掃済みにしました") { book in
            try book.markCleaned(areaID: areaID, itemID: itemID, at: at)
        }
    }

    private func updateCleaning(undoMessage: String? = nil, _ edit: (inout CleaningBook) throws -> Void) -> Bool {
        var revision: (before: JSONValue, after: JSONValue)?
        let ok = perform {
            try repo.store.transaction {
                let previous = repo.settings().raw[LifeKey.cleaning.rawValue]
                var book = try previous.flatMap { $0 == .null ? nil : try $0.decode(CleaningBook.self) } ?? .template()
                try edit(&book)
                var settings = repo.settings()
                let encoded = try JSONValue.from(book)
                settings.raw = settings.raw.merging(.object([LifeKey.cleaning.rawValue: encoded]))
                repo.store.putSettings(settings.json)
                if book.active?.taskID == nil {
                    revision = (previous ?? .null, encoded)
                }
            }
        }
        if ok, let undoMessage, let revision {
            toast = Toast(text: undoMessage, undo: { [weak self] in
                self?.perform {
                    guard let self else { return }
                    try self.repo.store.transaction {
                        var current = self.repo.settings()
                        guard current.raw[LifeKey.cleaning.rawValue] == revision.after else {
                            throw RepositoryError("このあとに別の清掃記録があるため、元に戻せません")
                        }
                        current.raw = current.raw.merging(.object([LifeKey.cleaning.rawValue: revision.before]))
                        self.repo.store.putSettings(current.json)
                    }
                }
            })
        }
        return ok
    }

    // MARK: 朝

    var morning: MorningRoutine { lifeValue(.morning, as: MorningRoutine.self) ?? .template() }
    @discardableResult
    func saveMorning(_ r: MorningRoutine, message: String? = nil) -> Bool {
        let previous = morning
        let saved = perform(message, undo: message == nil ? nil : { try self.repo.saveMorningConfiguration(previous) }) {
            try repo.saveMorningConfiguration(r)
        }
        if saved { Task { await AlarmService.sync(model: self) } }
        return saved
    }

    /// その日だけの工程を決める（nil でいつもの工程に戻す）。準備の見込みが変わるので、朝の配置と起床も合わせる
    @discardableResult
    func setMorningSteps(_ ids: Set<String>?, on day: EpochMs) -> Bool {
        guard perform(nil, { try repo.setMorningSteps(ids, on: day, time: time) }) else { return false }
        autoPlaceMornings()
        Task { await AlarmService.sync(model: self) }
        return true
    }

    @discardableResult
    func startMorning(taskID: String? = nil, stepIDs: Set<String>? = nil) -> Bool {
        let at = now
        return perform { try repo.beginMorning(taskID: taskID, stepIDs: stepIDs, at: at, time: time) }
    }

    @discardableResult
    func advanceMorning(runID: String, stepID: String, skipped: Bool = false) -> MorningRun? {
        var result: MorningRun?
        let at = now
        let saved = perform { result = try repo.advanceMorning(runID: runID, expectedStepID: stepID, at: at, skipped: skipped) }
        return saved ? result : nil
    }

    @discardableResult
    func controlMorning(runID: String, index: Int? = nil, action: MorningControl) -> Bool {
        let at = now
        return perform { try repo.controlMorning(runID: runID, expectedIndex: index, action: action, at: at) }
    }

    @discardableResult
    func completeMorning(runID: String, at end: EpochMs? = nil) -> MorningRun? {
        var result: MorningRun?
        let at = end ?? now
        let saved = perform { result = try repo.completeMorning(runID: runID, at: at) }
        return saved ? result : nil
    }

    /// 古い履歴は案内しない。新しい完了のみ、同日の1回を共通入口で消費する。
    var pendingMorningCompletion: MorningRun? {
        morning.history.first { $0.belongingsPending == true && $0.finishedAt.map { time.isSameDay($0, now) } == true }
    }

    @discardableResult
    func consumeMorningBelongings(runID: String) -> MorningRun? {
        var result: MorningRun?
        let at = now
        let saved = perform { result = try repo.consumeMorningBelongings(runID: runID, at: at) }
        return saved ? result : nil
    }

    // MARK: Live Activity の設定

    var livePrefs: LivePrefs { lifeValue(.live, as: LivePrefs.self) ?? LivePrefs() }
    func saveLivePrefs(_ p: LivePrefs) -> Bool { setLifeValue(.live, p) }

    // MARK: 種類ごとの設定

    var specSettings: [String: SpecSettings] { lifeValue(.specSettings, as: [String: SpecSettings].self) ?? [:] }
    func specSetting(_ t: SpecTypeId) -> SpecSettings { specSettings[t.rawValue] ?? SpecSettings() }
    func saveSpecSetting(_ t: SpecTypeId, _ s: SpecSettings) {
        var all = specSettings
        all[t.rawValue] = s
        setLifeValue(.specSettings, all)
    }
    /// 種類の見た目（自分で変えていればそれ、なければ既定）
    func specSymbol(_ t: SpecTypeId) -> String { specSetting(t).symbol ?? SPEC_BY_ID[t]?.symbol ?? "circle" }
    func specTint(_ t: SpecTypeId) -> Color { specSetting(t).color.map { Color(hex: $0) } ?? SPEC_BY_ID[t]?.tint ?? .accentColor }
    /// 種類を選ぶ画面に出す種類（無効にしたものは出さない）
    var enabledSpecDefs: [SpecDef] { SPEC_PICKABLE.filter { specSetting($0.id).enabled } }

    // MARK: 自動削除

    var autoDeletePrefs: AutoDeletePrefs { lifeValue(.autoDelete, as: AutoDeletePrefs.self) ?? AutoDeletePrefs() }
    func saveAutoDeletePrefs(_ p: AutoDeletePrefs) { setLifeValue(.autoDelete, p) }

    var notificationPolicy: NotificationPolicy {
        if let saved = lifeValue(.notificationPolicy, as: NotificationPolicy.self) { return saved }
        var defaults = NotificationPolicy()
        defaults.taskMinutes = notifyMinutesBefore
        return defaults
    }

    @discardableResult
    func saveNotificationPolicy(_ policy: NotificationPolicy) -> Bool {
        setLifeValue(.notificationPolicy, policy)
    }

    // MARK: 確定した給与

    var confirmedPays: [ConfirmedPay] { lifeValue(.confirmedPay, as: [ConfirmedPay].self) ?? [] }
    @discardableResult
    func confirmPay(_ p: ConfirmedPay?, removing id: String? = nil) -> Bool {
        var all = confirmedPays
        all.removeAll { $0.id == (id ?? p?.id) }
        if let p { all.append(p) }
        return setLifeValue(.confirmedPay, all, message: p == nil ? "確定額を取り消しました" : "確定額を記録しました")
    }
}

/// Live Activity の種類ごとの設定
struct LivePrefs: Codable, Equatable {
    /// 無効にした種類
    var disabled: Set<LiveKind> = []
    /// 授業：開始の何分前から出すか・開始の何分後に終えるか
    var classLeadMinutes = 60
    var classEndAfterStart = 10
    /// 授業中・勤務中も出したままにするカレンダー（既定は空：授業・バイトは始まるまで）
    var keepDuring: Set<String> = []
    /// 移動：出発の何分前から
    var transitLeadMinutes = 30
    /// チェックポイント：何分前から
    var checkpointLeadMinutes = 30
    /// ふつうの予定：開始の何分前から
    var eventLeadMinutes = 15
    /// 同時に出す数（1〜2）
    var maxConcurrent = 1
    /// 人前モード：ロック画面に名前・教室・場所を出さない
    var privacy = false
    var priorityOrder: [LiveKind] = []
    var pausedUntil: EpochMs?

    init() {}
    enum CodingKeys: String, CodingKey { case disabled, classLeadMinutes, classEndAfterStart, transitLeadMinutes, checkpointLeadMinutes, eventLeadMinutes, maxConcurrent, privacy, priorityOrder, pausedUntil, keepDuring }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        disabled = (try? c.decode(Set<LiveKind>.self, forKey: .disabled)) ?? []
        classLeadMinutes = min(120, max(0, (try? c.decode(Int.self, forKey: .classLeadMinutes)) ?? 60))
        classEndAfterStart = min(120, max(0, (try? c.decode(Int.self, forKey: .classEndAfterStart)) ?? 10))
        transitLeadMinutes = min(120, max(0, (try? c.decode(Int.self, forKey: .transitLeadMinutes)) ?? 30))
        checkpointLeadMinutes = min(120, max(0, (try? c.decode(Int.self, forKey: .checkpointLeadMinutes)) ?? 30))
        eventLeadMinutes = min(120, max(0, (try? c.decode(Int.self, forKey: .eventLeadMinutes)) ?? 15))
        maxConcurrent = min(2, max(1, (try? c.decode(Int.self, forKey: .maxConcurrent)) ?? 1))
        privacy = (try? c.decode(Bool.self, forKey: .privacy)) ?? false
        let savedOrder = (try? c.decode([String].self, forKey: .priorityOrder)) ?? []
        priorityOrder = savedOrder.compactMap(LiveKind.init(rawValue:))
        pausedUntil = try? c.decode(EpochMs.self, forKey: .pausedUntil)
        keepDuring = (try? c.decode(Set<String>.self, forKey: .keepDuring)) ?? []
    }

    func pauseEnd(at now: EpochMs) -> EpochMs? {
        guard let pausedUntil, pausedUntil > now else { return nil }
        return pausedUntil
    }
}

/// 種類ごとの設定（どの種類にも共通の項目。種類固有の項目は専用の画面で編集する）
struct SpecSettings: Codable, Equatable {
    var enabled = true
    var symbol: String?
    var color: String?
    /// 既定の所要時間（分）
    var defaultMinutes: Int?
    /// 既定の通知（何分前。nil は通知なし）
    var notifyBefore: Int?
    /// 既定の繰り返し（none / daily / weekly / monthly）
    var repeatRule: String?
    /// 表示しない専門項目（キー）
    var hiddenFields: Set<String> = []
    /// テンプレート（名前と専門項目の値）
    var templates: [SpecTemplate] = []
    /// カレンダーへの出し方（normal：ふつう / quiet：薄く / hidden：出さない）
    var calendarDisplay = "normal"
    /// 時刻になったら自動で始める・終わりの時刻に自動で完了にする（nil は種類の決まりのまま）
    var autoStart: Bool?
    var autoEnd: Bool?

    init() {}
    enum CodingKeys: String, CodingKey { case enabled, symbol, color, defaultMinutes, notifyBefore, repeatRule, hiddenFields, templates, calendarDisplay, autoStart, autoEnd, autoChosen }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        enabled = (try? c.decode(Bool.self, forKey: .enabled)) ?? true
        symbol = try? c.decodeIfPresent(String.self, forKey: .symbol)
        color = try? c.decodeIfPresent(String.self, forKey: .color)
        defaultMinutes = try? c.decodeIfPresent(Int.self, forKey: .defaultMinutes)
        notifyBefore = try? c.decodeIfPresent(Int.self, forKey: .notifyBefore)
        repeatRule = try? c.decodeIfPresent(String.self, forKey: .repeatRule)
        hiddenFields = (try? c.decode(Set<String>.self, forKey: .hiddenFields)) ?? []
        templates = (try? c.decode([SpecTemplate].self, forKey: .templates)) ?? []
        calendarDisplay = (try? c.decode(String.self, forKey: .calendarDisplay)) ?? "normal"
        // 10.5 までは、触っていない種類にも false が入っていたので、オンだけを引き継ぐ
        let chosen = (try? c.decode(Bool.self, forKey: .autoChosen)) == true
        let start = try? c.decodeIfPresent(Bool.self, forKey: .autoStart)
        autoStart = chosen || start == true ? start : nil
        autoEnd = try? c.decodeIfPresent(Bool.self, forKey: .autoEnd)
    }
    func encode(to e: Encoder) throws {
        var c = e.container(keyedBy: CodingKeys.self)
        try c.encode(enabled, forKey: .enabled); try c.encodeIfPresent(symbol, forKey: .symbol); try c.encodeIfPresent(color, forKey: .color)
        try c.encodeIfPresent(defaultMinutes, forKey: .defaultMinutes); try c.encodeIfPresent(notifyBefore, forKey: .notifyBefore); try c.encodeIfPresent(repeatRule, forKey: .repeatRule)
        try c.encode(hiddenFields, forKey: .hiddenFields); try c.encode(templates, forKey: .templates); try c.encode(calendarDisplay, forKey: .calendarDisplay)
        try c.encodeIfPresent(autoStart, forKey: .autoStart); try c.encodeIfPresent(autoEnd, forKey: .autoEnd); try c.encode(true, forKey: .autoChosen)
    }
}

struct SpecTemplate: Codable, Equatable, Identifiable {
    var id = UUID().uuidString
    var name: String
    var title: String
    var details: JSONValue
    var minutes: Int?
}
