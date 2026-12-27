import Foundation
import Observation
import Security
import UIKit
import MyTimeCore

@MainActor
@Observable
final class ChatGPTLiveConnection {
    typealias Proposal = ChatGPTTransfer.Pending

    private static let endpoint = URL(string: "https://mytime-chatgpt.at5tram98.workers.dev")!
    private static let keychain: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "com.mytime.chatgpt.live",
        kSecAttrAccount as String: "iphone",
    ]
    private static let resultsKey = "iosChatGPTLiveResults"
    private var token = ChatGPTLiveConnection.loadToken()
    private var sent: JSONValue?
    /// 直前に作った同期の中身（予定が変わっていない間は作り直さない）
    @ObservationIgnored private var built: (revision: Int, day: EpochMs, context: AIContext, at: Date, value: JSONValue)?
    /// 1回に送る大きさの上限。サーバーが「大きすぎる」と返したら小さい方へ移り、同期は止めない
    private static let sizeLimits = [1_850_000, 650_000, 250_000]
    @ObservationIgnored private var sizeLevel = 0
    /// 承認を待つあいだに、形が正しいと確かめた依頼
    @ObservationIgnored private var verified = Set<String>()
    private struct TooLarge: Error {}
    private var running = false
    private var active = false
    private var loop: Task<Void, Never>?
    private var update: Task<Void, Never>?
    private var connectingKey: String?
    private var backgroundSync: Task<Void, Never>?

    /// ChatGPT が変えた内容の記録（新しい順・50件まで。この端末だけ）
    struct Activity: Codable, Identifiable, Hashable {
        var id = UUID().uuidString
        var at: Date
        var kind: String
        var action: String
        var title: String
        /// 反映できなかった理由（action が "rejected" のとき）
        var note: String?
    }

    private(set) var proposals: [Proposal] = []
    /// 確認なしで反映できなかった依頼（形が合わない・そのあと端末で変わったなど）
    private(set) var held: [String: String] = [:]
    private(set) var activity: [Activity] = ChatGPTLiveConnection.loadActivity()
    /// ChatGPT からの変更を確認なしで反映する（既定でオン）
    var autoApply: Bool {
        get { UserDefaults.standard.object(forKey: "chatgpt.autoApply") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "chatgpt.autoApply"); objectWillChangeTick += 1 }
    }
    private(set) var objectWillChangeTick = 0
    private var lastSent: Date?
    private(set) var lastChecked: Date?
    var syncing: Bool { running }
    private(set) var failure: String?
    var connected: Bool { token != nil }

    func scene(active isActive: Bool, model: AppModel) {
        active = isActive
        LiveBackground.setChatGPTEnabled(connected)
        loop?.cancel()
        if !isActive {
            update?.cancel()
            guard connected, backgroundSync == nil else { return }
            let application = UIApplication.shared
            let background = application.beginBackgroundTask(withName: "My Time sync") { [weak self] in
                Task { @MainActor in self?.backgroundSync?.cancel() }
            }
            guard background != .invalid else { return }
            backgroundSync = Task { [weak self, weak model] in
                defer { application.endBackgroundTask(background); self?.backgroundSync = nil }
                guard let self, let model else { return }
                for _ in 0..<20 where self.running {
                    do { try await Task.sleep(for: .milliseconds(100)) }
                    catch { return }
                }
                await self.sync(model)
            }
            return
        }
        backgroundSync?.cancel()
        loop = Task { [weak self, weak model] in
            while !Task.isCancelled {
                if let self, let model { await self.sync(model) }
                do { try await Task.sleep(for: .seconds(15)) }
                catch { break }
            }
        }
    }

    func changed(_ model: AppModel) {
        guard active, connected else { return }
        update?.cancel()
        update = Task { [weak self, weak model] in
            do { try await Task.sleep(for: .milliseconds(600)) }
            catch { return }
            if let self, let model { await self.sync(model) }
        }
    }

    func connect(_ code: String, model: AppModel) async throws {
        guard !connected else { throw RepositoryError("このiPhoneは接続済みです") }
        let key: String
        if let connectingKey {
            key = connectingKey
        } else {
            var bytes = [UInt8](repeating: 0, count: 32)
            guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
                throw RepositoryError("接続キーを作成できませんでした")
            }
            key = Data(bytes).base64EncodedString().replacingOccurrences(of: "+", with: "-")
                .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
            connectingKey = key
        }
        _ = try await request("/device/connect", data: .object(["code": .string(code), "deviceToken": .string(key)]), authenticated: false)
        var insert = Self.keychain
        insert[kSecValueData as String] = Data(key.utf8)
        insert[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        guard SecItemAdd(insert as CFDictionary, nil) == errSecSuccess else {
            token = key
            do { try await disconnect() }
            catch { token = nil }
            throw RepositoryError("接続情報をキーチェーンに保存できませんでした")
        }
        token = key
        connectingKey = nil
        LiveBackground.setChatGPTEnabled(true)
        await sync(model)
    }

    func pairingCode() async throws -> String {
        let result = try await request("/device/pair")
        guard let code = result["code"]?.stringValue else { throw RepositoryError("接続コードを発行できませんでした") }
        return code
    }

    func disconnect() async throws {
        _ = try await request("/device/disconnect")
        SecItemDelete(Self.keychain as CFDictionary)
        token = nil
        LiveBackground.setChatGPTEnabled(false)
        proposals = []
        held = [:]
        lastSent = nil
        lastChecked = nil
        sent = nil
        sizeLevel = 0
        verified = []
        failure = nil
    }

    /// 結果を、サーバーへ送る列と、AI が読む一覧（iosAIResults）の両方に残す
    func recordResult(_ id: String, applied: Bool, reason: String? = nil, repo: Repository) {
        built = nil
        repo.updateSettings { settings in
            ChatGPTTransfer.addResult(id, applied: applied, reason: applied ? nil : reason ?? "iPhone で却下されました", at: repo.clock(), settings: &settings)
            let results = settings.raw[Self.resultsKey] ?? .object([:])
            settings.raw = settings.raw.merging(.object([
                Self.resultsKey: results.merging(.object([id: .string(applied ? "applied" : "rejected")]))
            ]))
        }
    }

    private func queuedResults(_ repo: Repository) -> [String: JSONValue] {
        repo.settings().raw[Self.resultsKey]?.objectValue ?? [:]
    }

    func pendingResultCount(_ repo: Repository) -> Int { queuedResults(repo).count }

    func acknowledgeLocally(_ id: String) {
        proposals.removeAll { $0.id == id }
        held.removeValue(forKey: id)
    }

    @discardableResult
    func sync(_ model: AppModel) async -> Bool {
        guard let generation = token, !running, !Task.isCancelled, model.storeFailure == nil else { return false }
        running = true
        defer { running = false }
        do {
            // Bound one check so background time remains available for the next iOS refresh.
            for round in 0...3 {
                guard token == generation, !Task.isCancelled else { return false }
                guard let data = try await exchange(model, generation: generation) else { return false }
                let pending = try ChatGPTTransfer.pending(data, resolved: queuedResults(model.repo))
                let confirmed = try await flushResults(model.repo, generation: generation)
                guard token == generation, !Task.isCancelled else { return false }
                let locallyResolved = queuedResults(model.repo)
                proposals = pending.filter { confirmed[$0.id] == nil && locallyResolved[$0.id] == nil }
                let ids = Set(pending.map(\.id))
                held = held.filter { ids.contains($0.key) }
                verified.formIntersection(ids)
                lastChecked = .now
                failure = nil
                if round == 3 || proposals.isEmpty { return true }
                guard autoApply ? applyPending(model) : rejectBroken(model) else { return true }
            }
            return true
        } catch {
            guard token == generation, !Task.isCancelled else { return false }
            failure = (error as? RepositoryError)?.description ?? error.localizedDescription
            return false
        }
    }

    /// 今のデータを送り、届いている依頼を受け取る。大きすぎれば縮めて送り直し、それでも無理なら依頼だけ受け取る
    private func exchange(_ model: AppModel, generation: String) async throws -> JSONValue? {
        while true {
            let snapshot = await currentSnapshot(model)
            guard token == generation, !Task.isCancelled else { return nil }
            let shouldSend = snapshot != sent || (lastSent?.timeIntervalSinceNow ?? -.infinity) < -120
            do {
                let data = try await request("/device/sync", data: .object(shouldSend ? ["snapshot": snapshot] : [:]))
                guard token == generation, !Task.isCancelled else { return nil }
                if shouldSend { sent = snapshot; lastSent = .now }
                return data
            } catch is TooLarge {
                guard token == generation, !Task.isCancelled else { return nil }
                if sizeLevel + 1 < Self.sizeLimits.count {
                    sizeLevel += 1
                    built = nil
                    continue
                }
                let data = try await request("/device/sync")
                return token == generation && !Task.isCancelled ? data : nil
            }
        }
    }

    private func flushResults(_ repo: Repository, generation: String) async throws -> [String: JSONValue] {
        var confirmed: [String: JSONValue] = [:]
        var sendError: Error?
        let reasons = Dictionary(ChatGPTTransfer.results(repo.settings()).compactMap { row in row["id"]?.stringValue.map { ($0, row) } },
                                 uniquingKeysWith: { first, _ in first })
        for (id, status) in queuedResults(repo).sorted(by: { $0.key < $1.key }) {
            guard token == generation, !Task.isCancelled else { break }
            do {
                var body: [String: JSONValue] = ["id": .string(id), "status": status]
                if status.stringValue == "rejected" {
                    body["reason"] = reasons[id]?["reason"]
                    body["fix"] = reasons[id]?["fix"]
                }
                let response = try await request("/device/result", data: .object(body))
                guard token == generation, response["ok"]?.boolValue == true else {
                    throw RepositoryError("変更の結果を確認できませんでした")
                }
                confirmed[id] = status
            } catch {
                sendError = error
                break
            }
        }
        if token == generation, !confirmed.isEmpty {
            try repo.store.transaction {
                repo.updateSettings { settings in
                    let current = settings.raw[Self.resultsKey]?.objectValue ?? [:]
                    let remaining = ChatGPTTransfer.remainingResults(current, acknowledged: confirmed)
                    settings.raw = settings.raw.merging(.object([Self.resultsKey: .object(remaining)]))
                }
            }
        }
        if let sendError { throw sendError }
        return confirmed
    }

    @discardableResult
    private func applyPending(_ model: AppModel, only id: String? = nil) -> Bool {
        var any = false
        var undo: ChatGPTTransfer.Undo?
        var applied: [ChatGPTTransfer.Change] = []
        for proposal in proposals where held[proposal.id] == nil && (id == nil || proposal.id == id) {
            let preview: ChatGPTTransfer.Preview
            do { preview = try ChatGPTTransfer.preview(proposal.payload.data, in: model.repo, context: DevicePrefsBridge.context(model)) }
            catch {
                // 何度試しても通らない依頼は、理由を付けて返す（残すと次の依頼が詰まる）
                if reject(proposal, reason: Self.reason(error), model: model) { any = true }
                continue
            }
            var currentUndo: ChatGPTTransfer.Undo?
            let saved = model.perform {
                try model.repo.store.transaction {
                    currentUndo = try ChatGPTTransfer.applyWithUndo(preview, to: model.repo).undo
                    recordResult(proposal.id, applied: true, repo: model.repo)
                }
            }
            if saved {
                any = true
                let changes = preview.changes.filter { !$0.skipped }
                applied += changes
                log(changes)
                acknowledgeLocally(proposal.id)
                if let currentUndo {
                    DevicePrefsBridge.finish(currentUndo, changes: changes, model: model)
                    undo = undo.map { $0.followed(by: currentUndo) } ?? currentUndo
                }
            } else {
                held[proposal.id] = model.errorMessage ?? "反映できませんでした"
                model.errorMessage = nil
            }
        }
        if let undo, !undo.isEmpty {
            model.toast = AppModel.Toast(text: Self.toastText(applied), undo: { [weak model] in
                guard let model else { return }
                DevicePrefsBridge.undo(undo, model: model)
            })
        }
        return any
    }

    /// 承認を待つ設定のとき：形の正しくない依頼だけを、理由を付けて返す。正しい依頼は、確かめるまで反映しない
    private func rejectBroken(_ model: AppModel) -> Bool {
        var any = false
        for proposal in proposals where !verified.contains(proposal.id) && held[proposal.id] == nil {
            do {
                _ = try ChatGPTTransfer.preview(proposal.payload.data, in: model.repo, context: DevicePrefsBridge.context(model))
                verified.insert(proposal.id)
            } catch {
                if reject(proposal, reason: Self.reason(error), model: model) { any = true }
            }
        }
        return any
    }

    /// 反映せずに理由を返す。返せたら true
    private func reject(_ proposal: Proposal, reason: String, model: AppModel) -> Bool {
        do {
            try model.repo.store.transaction { recordResult(proposal.id, applied: false, reason: reason, repo: model.repo) }
        } catch {
            held[proposal.id] = reason
            return false
        }
        remember([Activity(at: Date(), kind: "", action: "rejected", title: "反映できなかった依頼", note: reason)])
        acknowledgeLocally(proposal.id)
        return true
    }

    private static func reason(_ error: Error) -> String {
        if let known = error as? RepositoryError { return known.description }
        return "JSON の形が正しくありません。{\"format\":\"my-time-changes-v1\",\"changes\":[…]} の形で送ってください"
    }

    /// 「ChatGPTが予定を2件変更しました」など（純正アプリの知らせと同じ、短い文）
    static func toastText(_ changes: [ChatGPTTransfer.Change]) -> String {
        let live = changes.filter { !$0.skipped }
        guard let first = live.first else { return "AIからの変更はありません" }
        let title = first.value("title", afterChange: first.action != .delete)?.stringValue ?? first.kind.label
        if live.count == 1 { return "AIが「\(title)」を\(actionLabel(first.action))しました" }
        return "AIが\(live.count)件を変更しました"
    }

    static func actionLabel(_ a: ChatGPTTransfer.Action) -> String {
        switch a {
        case .add: return "追加"
        case .edit: return "変更"
        case .delete: return "削除"
        case .copy: return "コピー"
        }
    }

    func recordAppliedActivity(_ changes: [ChatGPTTransfer.Change]) {
        log(changes.filter { !$0.skipped })
    }

    private func log(_ changes: [ChatGPTTransfer.Change]) {
        guard !changes.isEmpty else { return }
        let now = Date()
        let rows = changes.map { c in
            Activity(at: now, kind: c.kind.rawValue, action: c.action.rawValue,
                     title: c.value("title", afterChange: c.action != .delete)?.stringValue ?? c.value("title", afterChange: false)?.stringValue ?? "（無題）")
        }
        remember(rows)
    }

    private func remember(_ rows: [Activity]) {
        activity = Array((rows + activity).prefix(50))
        if let d = try? JSONEncoder().encode(activity) { UserDefaults.standard.set(d, forKey: "chatgpt.activity") }
    }

    /// 反映できなかった依頼を、もう一度反映してみる
    func retry(_ id: String, model: AppModel) {
        held.removeValue(forKey: id)
        if applyPending(model, only: id) { Task { await sync(model) } }
    }

    func removeActivity(_ id: String) {
        activity.removeAll { $0.id == id }
        if let d = try? JSONEncoder().encode(activity) { UserDefaults.standard.set(d, forKey: "chatgpt.activity") }
    }

    func clearActivity() {
        activity = []
        UserDefaults.standard.removeObject(forKey: "chatgpt.activity")
    }

    private static func loadActivity() -> [Activity] {
        guard let d = UserDefaults.standard.data(forKey: "chatgpt.activity") else { return [] }
        return (try? JSONDecoder().decode([Activity].self, from: d)) ?? []
    }

    /// 前面では15秒ごとに確かめる。そのたびに4か月分を展開して照合の値を計算すると、操作中に引っかかるため、
    /// 読み直しも日付の変わり目も無ければ前の中身を使う（念のため2分ごとに作り直す）
    /// 作るのは裏で（値を写して渡すだけ。操作中の画面を止めない）
    private func currentSnapshot(_ model: AppModel) async -> JSONValue {
        let day = model.time.startOfDay(model.now), at = Date(), revision = model.dataRevision
        // 端末の設定・制限の状態・共有の範囲も中身に入るので、変わったら作り直す
        let context = DevicePrefsBridge.context(model), limit = Self.sizeLimits[sizeLevel], now = model.now
        if let built, built.revision == revision, built.day == day, built.context == context,
           (0..<120).contains(at.timeIntervalSince(built.at)) { return built.value }
        let store = model.repo.store
        let copy = FrozenStore(Dictionary(uniqueKeysWithValues: EntityName.allCases.map { ($0, store.all($0)) }), store.settings())
        let events = model.events, time = model.time
        let value = await Task.detached(priority: .utility) {
            Self.makeSnapshot(Repository(store: copy), events: events, today: day, time: time, context: context, limit: limit, now: now)
        }.value
        built = (revision, day, context, at, value)
        return value
    }

    /// 裏で読むための写し（書き込みは何もしない。作ったあとは変わらない）
    private final class FrozenStore: RecordStore, @unchecked Sendable {
        private let tables: [EntityName: [JSONValue]], app: JSONValue?
        init(_ tables: [EntityName: [JSONValue]], _ app: JSONValue?) { self.tables = tables; self.app = app }
        func all(_ entity: EntityName) -> [JSONValue] { tables[entity] ?? [] }
        func get(_ entity: EntityName, id: String) -> JSONValue? { all(entity).first { $0["id"]?.stringValue == id } }
        func settings() -> JSONValue? { app }
        func logs() -> [JSONValue] { [] }
        func recentLogs(limit: Int) -> [JSONValue] { [] }
        func outbox() -> [JSONValue] { [] }
        func outboxCount() -> Int { 0 }
        func put(_ entity: EntityName, id: String, json: JSONValue) {}
        func delete(_ entity: EntityName, id: String) {}
        func appendLog(_ entry: JSONValue) {}
        func appendOutbox(_ entry: JSONValue) {}
        func putSettings(_ value: JSONValue) {}
        func transaction(_ body: () throws -> Void) throws { try body() }
    }

    private nonisolated static func makeSnapshot(_ repo: Repository, events source: [MTEvent], today: EpochMs, time: DomainTime,
                                                  context: AIContext, limit: Int, now: EpochMs) -> JSONValue {
        let from = time.addDays(today, -30)
        let to = time.addDays(today, 91)
        let snapshot = ChatGPTTransfer.snapshot(repo, kinds: Set(ChatGPTTransfer.Kind.allCases), from: from, to: to)
        let events = snapshot["event"]?.arrayValue ?? []
        let summaries = Dictionary(events.compactMap { item in item["id"]?.stringValue.map { ($0, item) } },
                                   uniquingKeysWith: { first, _ in first })
        let occurrences: [JSONValue] = expandAll(source, from: from, to: to, time: time).compactMap { occurrence in
            guard !occurrence.isStruck, let summary = summaries[occurrence.masterId] else { return nil }
            var fields = ChatGPTTransfer.occurrenceFields(occurrence.event)
            fields["id"] = summary["id"]
            fields["revision"] = summary["revision"]
            fields["title"] = .string(occurrence.title)
            fields["occurrenceId"] = .string(occurrence.id)
            fields["notes"] = .string(occurrence.event.notes)
            if let original = occurrence.originalStart {
                fields["occurrenceStart"] = .number(Double(original))
                fields["seriesStart"] = summary["start"]
                fields["seriesEnd"] = summary["end"]
            }
            fields["start"] = .number(Double(occurrence.start))
            fields["end"] = .number(Double(occurrence.end))
            return .object(fields)
        }
        var wire = snapshot.objectValue ?? [:]
        wire.removeValue(forKey: "event")
        wire["occurrences"] = .array(occurrences)
        let checkpoints = repo.settings().raw[ChatGPTTransfer.checkpointsKey]?.arrayValue ?? []
        wire["checkpointOccurrences"] = .array((-30...90).flatMap { delta in
            ChatGPTTransfer.checkpoints(checkpoints, on: time.addDays(today, delta), time: time, forSync: true)
        })
        let records = ChatGPTTransfer.collections(repo, context: context, extended: context.personal)
        return ChatGPTTransfer.fitted(.object(wire), records: records, maxBytes: limit, now: now)
    }

    private func request(_ path: String, data: JSONValue = .object([:]), authenticated: Bool = true) async throws -> JSONValue {
        var req = URLRequest(url: Self.endpoint.appending(path: path), cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 18)
        req.httpMethod = "POST"
        req.httpBody = await Task.detached(priority: .utility) { data.data }.value
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if authenticated {
            guard let token else { throw RepositoryError("iPhoneの接続が必要です") }
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        let (bytes, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse else {
            throw RepositoryError("連携サーバーに接続できませんでした")
        }
        if http.statusCode == 413 {
            throw TooLarge()
        }
        guard (200..<300).contains(http.statusCode) else {
            let decoded = try? JSONValue.parse(bytes)
            throw RepositoryError(decoded?["error"]?.stringValue ?? "連携サーバーに接続できませんでした")
        }
        return try JSONValue.parse(bytes)
    }

    private static func loadToken() -> String? {
        var lookup = keychain
        lookup[kSecReturnData as String] = true
        lookup[kSecMatchLimit as String] = kSecMatchLimitOne
        var found: CFTypeRef?
        guard SecItemCopyMatching(lookup as CFDictionary, &found) == errSecSuccess, let data = found as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }
}
