import SwiftUI
import UniformTypeIdentifiers
import UserNotifications
import MyTimeCore

/// 設定。表示・データの移行（Web 版と同じ「端末間移行ファイル」）・この端末の状態
struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(BetaSettings.self) private var betaSettings
    @State private var importing = false
    @State private var readingImport = false
    @State private var pending: DeviceTransfer.File?
    @State private var exportDoc: TransferDocument?
    @State private var exporting = false

    private func setNotify(_ on: Bool) {
        guard on else { model.setNotifications(enabled: false); return }
        Task { @MainActor in
            if await NotificationScheduler.requestAuthorization() {
                model.setNotifications(enabled: true)
            } else {
                model.errorMessage = "通知が許可されていません。iPhone の「設定 › 通知 › My Time」で許可してください。"
            }
        }
    }

    /// その他タブの中に入れるとき（ナビゲーションと「完了」は外側に任せる）
    var embedded = false

    var body: some View {
        @Bindable var betaSettings = betaSettings
        OptionalNavigationStack(embedded: embedded) {
            Form {
                if embedded && BetaSettings.available {
                    Section {
                        Toggle("ベータ", systemImage: "flask", isOn: $betaSettings.enabled)
                            .accessibilityIdentifier("settings.beta")
                        if betaSettings.enabled {
                            Text("清掃マップ・朝のカレンダー・勤務先の移動設定が利用できます。")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .transition(.betaReveal)
                        }
                    } footer: {
                        Text("このiPhoneだけで切り替わります。")
                    }
                    .betaAnimation(value: betaSettings.enabled)
                }
                if !embedded { Section("表示") {
                    Picker("外観", selection: Binding(get: { model.settings.theme }, set: { v in model.updateSettings { $0.theme = v } })) {
                        Text("システムに合わせる").tag("system")
                        Text("ライト").tag("light")
                        Text("ダーク").tag("dark")
                    }
                }
                }
                Section {
                    Button("移行ファイルを書き出す", systemImage: "square.and.arrow.up") {
                        exportDoc = TransferDocument(text: DeviceTransfer.export(store: model.repo.store, now: model.now))
                        exporting = true
                    }
                    Button("移行ファイルを読み込む", systemImage: "square.and.arrow.down") { importing = true }
                        .disabled(readingImport)
                    if readingImport {
                        ProgressView("移行ファイルを確認中")
                    }
                } header: {
                    Text("データの移行")
                } footer: {
                    Text("Web 版と同じ形式です。読み込んでも、今のデータは消えません。")
                }
                Section {
                    // 通知の設定は「通知」の画面1つにまとめる
                    NavigationLink { NotificationPolicyView() } label: {
                        LayerRow(title: "通知", symbol: "bell.badge.fill", tint: .red, value: model.notificationsEnabled ? "オン" : "オフ")
                    }
                }
                // 書き出しと、ふだん見ない値は1行ずつ。説明は進んだ先に
                Section {
                    NavigationLink { ActiveHoursView() } label: {
                        LayerRow(title: "活動する時間", symbol: "sun.max.fill", tint: .orange, value: "\(model.settings.suggestFromHour):00〜\(model.settings.suggestToHour):00")
                    }
                    NavigationLink { CalendarExportView() } label: {
                        LayerRow(title: "カレンダー（.ics）に書き出す", symbol: "calendar.badge.plus", tint: .red)
                    }
                    NavigationLink { DeviceDataView() } label: {
                        LayerRow(title: "この端末のデータ", symbol: "iphone", tint: .gray, value: "\(model.tasks.count + model.events.count)件")
                    }
                }
            }
            .navigationTitle("設定")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !embedded { ToolbarItem(placement: .confirmationAction) { Button("完了") { dismiss() } } }
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
                switch result {
                case .success(let url): read(url)
                case .failure(let error):
                    if (error as NSError).code != NSUserCancelledError {
                        model.errorMessage = error.localizedDescription
                    }
                }
            }
            .fileExporter(isPresented: $exporting, document: exportDoc, contentType: .json, defaultFilename: "my-time-transfer-\(model.time.dayLabel(model.now).replacingOccurrences(of: "/", with: "-"))") { result in
                if case .failure(let e) = result { model.errorMessage = e.localizedDescription } 
            }
            .sheet(item: Binding(get: { pending.map(PendingImport.init) }, set: { if $0 == nil { pending = nil } })) { p in
                ImportConfirmView(file: p.file) { pending = nil }
                    .environment(model)
            }
        }
    }

    private func read(_ url: URL) {
        readingImport = true
        Task {
            defer { readingImport = false }
            do {
                pending = try await Task.detached(priority: .userInitiated) {
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    let resources = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
                    if resources.isRegularFile == false {
                        throw DeviceTransfer.TransferError("移行ファイルを選んでください。")
                    }
                    if let size = resources.fileSize, size > DeviceTransfer.maxBytes {
                        throw DeviceTransfer.TransferError("移行ファイルが大きすぎます（上限50MB）")
                    }
                    let handle = try FileHandle(forReadingFrom: url)
                    defer { try? handle.close() }
                    var bytes = Data()
                    while bytes.count <= DeviceTransfer.maxBytes {
                        let remaining = DeviceTransfer.maxBytes + 1 - bytes.count
                        guard let chunk = try handle.read(upToCount: min(256 * 1024, remaining)), !chunk.isEmpty else { break }
                        bytes.append(chunk)
                    }
                    guard !bytes.isEmpty else { throw DeviceTransfer.TransferError("移行ファイルが空です。") }
                    return try DeviceTransfer.read(bytes)
                }.value
            } catch {
                model.errorMessage = String(describing: error)
            }
        }
    }
}

/// 設定 › 活動する時間：空き時間を探すときの時間帯
private struct ActiveHoursView: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        Form {
            Section {
                Stepper("始まり \(model.settings.suggestFromHour)時", value: Binding(get: { model.settings.suggestFromHour }, set: { v in model.updateSettings { $0.suggestFromHour = v } }), in: 0...12)
                Stepper("終わり \(model.settings.suggestToHour)時", value: Binding(get: { model.settings.suggestToHour }, set: { v in model.updateSettings { $0.suggestToHour = v } }), in: 13...24)
            } footer: { Text("空き時間を探すときと、余白を数えるときに使います。") }
        }
        .navigationTitle("活動する時間")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// 設定 › この端末のデータ：件数と、同期について
private struct DeviceDataView: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        List {
            Section {
                LabeledContent("タスク", value: "\(model.tasks.count)件")
                LabeledContent("予定", value: "\(model.events.count)件")
                LabeledContent("同期待ちの変更", value: "\(model.outboxPending)件")
            } footer: {
                Text("クラウド同期・Google ログイン・Drive バックアップは、iOS 版ではまだ使えません。変更はこの端末に保存しています。Web 版とは移行ファイルでやり取りできます。")
            }
        }
        .navigationTitle("この端末のデータ")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct PendingImport: Identifiable {
    var file: DeviceTransfer.File
    var id: String { file.sha256 }
}

/// 取り込む前に中身の件数を見せ、確認してから追加する
struct ImportConfirmView: View {
    var file: DeviceTransfer.File
    var onClose: () -> Void
    @Environment(AppModel.self) private var model
    @State private var done = 0
    @State private var committing = false
    /// 読み込んだ結果（件数）を知らせる
    @State private var result: Int?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if !file.origin.isEmpty { LabeledContent("作成元", value: file.origin) }
                    if file.createdAt > 0 {
                        LabeledContent("作成日時", value: model.time.date(file.createdAt).formatted(date: .numeric, time: .shortened))
                    }
                    LabeledContent("ファイルの整合性", value: "確認済み")
                }
                Section("含まれるデータ") {
                    ForEach(file.summary.filter { $0.1 > 0 }, id: \.0) { name, n in LabeledContent(name, value: "\(n)件") }
                }
                Section {
                    Button("追加する", systemImage: "plus.circle.fill") {
                        guard !committing, result == nil else { return }
                        committing = true
                        defer { committing = false }
                        var added = 0
                        let ok = model.perform {
                            added = try DeviceTransfer.importAddOnly(file, into: model.repo.store, now: model.now, newId: model.repo.newId)
                        }
                        if ok {
                            if added > 0 { done += 1 }
                            result = added
                        }
                    }
                    .disabled(committing || result != nil)
                } footer: {
                    Text("同じIDで内容の違うデータがあるときは、取り込みを中止します。")
                }
            }
            .navigationTitle("読み込みの確認")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("キャンセル", action: onClose) } }
            .sensoryFeedback(.success, trigger: done)
            .alert(result == 0 ? "追加するデータはありません" : "読み込みました", isPresented: Binding(get: { result != nil }, set: { if !$0 { result = nil; onClose() } })) {
                Button("OK") { result = nil; onClose() }
            } message: {
                Text(result == 0 ? "新しく追加するデータはありませんでした（変更なし）。" : "\(result ?? 0)件を追加しました。")
            }
        }
    }
}

/// 通知：オンオフ・予定の通知・種類・時間帯・音を1か所に
struct NotificationPolicyView: View {
    @AppStorage(Prefs.notifyChime) private var notifyChime = true
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var policy = NotificationPolicy()
    /// 開いたときの内容（自分で変えたかどうかを見る）
    @State private var original = NotificationPolicy()
    @State private var authorization: UNAuthorizationStatus?
    @State private var scheduledCount = 0
    @State private var nextDate: Date?
    @State private var loaded = false
    @State private var saving = false

    private func setNotify(_ on: Bool) {
        guard on else { model.setNotifications(enabled: false); return }
        Task { @MainActor in
            if await NotificationScheduler.requestAuthorization() { model.setNotifications(enabled: true) }
            else { model.errorMessage = "通知が許可されていません。iPhone の「設定 › 通知 › My Time」で許可してください。" }
        }
    }

    var body: some View {
        Form {
            Section {
                Toggle(isOn: Binding(get: { model.notificationsEnabled }, set: setNotify)) {
                    Label("通知", systemImage: "bell.badge.fill")
                }
                .accessibilityIdentifier("notify.enabled")
                if model.notificationsEnabled {
                    GlassSlider(value: Binding(get: { model.notifyMinutesBefore }, set: { model.setNotifications(minutes: $0) }),
                                steps: [0, 5, 10, 15, 20, 30, 45, 60, 90, 120], label: { $0 == 0 ? "開始時刻だけ" : "\($0)分前と開始時刻" },
                                tint: .pink, symbol: "bell.fill", title: "予定の通知")
                }
            }
            // 1段目は値だけ。種類ごとの切り替え・休む時間・予約のようすは進んだ先で
            Section {
                NavigationLink { layer("知らせる種類") {
            Section {
                ForEach(NoticeKind.allCases) { kind in
                    Toggle(kind.label, isOn: Binding(
                        get: { !policy.mutedKinds.contains(kind) },
                        set: { enabled in
                            if enabled { policy.mutedKinds.remove(kind) }
                            else { policy.mutedKinds.insert(kind) }
                        }
                    ))
                }
                if !policy.mutedKinds.contains(.taskStart) {
                    Picker("タスクの開始前", selection: $policy.taskMinutes) {
                        let choices = Set([0, 5, 10, 15, 30, 60, 120, policy.taskMinutes]).sorted()
                        ForEach(choices, id: \.self) { value in Text(value == 0 ? "開始時刻だけ" : "\(value)分前と開始時刻").tag(value) }
                    }
                }
                if !policy.mutedKinds.contains(.deadline) {
                    Picker("締切の通知", selection: $policy.deadlineMinutes) {
                        ForEach([0, 15, 30, 60, 180, 720, 1_440], id: \.self) { value in
                            Text(value == 0 ? "締切の時刻" : "\(formatDuration(EpochMs(value) * MINUTE))前").tag(value)
                        }
                    }
                }
                Toggle("通常通知で予定名やメモを隠す", isOn: $policy.hideDetails)
            }
            if model.calendars.count > 1 {
                Section("カレンダーごとの通常通知") {
                    ForEach(model.calendars) { calendar in
                        Toggle(calendar.name, isOn: Binding(
                            get: { !policy.mutedCalendars.contains(calendar.id) },
                            set: { enabled in
                                if enabled { policy.mutedCalendars.remove(calendar.id) }
                                else { policy.mutedCalendars.insert(calendar.id) }
                            }
                        ))
                    }
                }
            }
                } } label: {
                    LayerRow(title: "知らせる種類", symbol: "checklist", tint: .blue, value: "\(NoticeKind.allCases.count - policy.mutedKinds.count)/\(NoticeKind.allCases.count)")
                }
                NavigationLink { layer("休む時間帯") {
            Section {
                Toggle("通常通知を休む時間帯", isOn: $policy.quietHoursEnabled)
                if policy.quietHoursEnabled {
                    hourPicker("開始", value: $policy.quietStartHour)
                    hourPicker("終了", value: $policy.quietEndHour)
                    if policy.quietStartHour == policy.quietEndHour {
                        Text("開始と終了に異なる時刻を設定してください。").foregroundStyle(.orange)
                    }
                }
            } footer: {
                Text("ここでの変更は通常通知に適用されます。個別に設定したアラームとチェックポイントは、それぞれの設定に従います。")
            }
                } } label: {
                    LayerRow(title: "休む時間帯", symbol: "moon.fill", tint: .indigo, value: policy.quietHoursEnabled ? "\(policy.quietStartHour):00〜\(policy.quietEndHour):00" : "オフ")
                }
                NavigationLink { SpecSettingsListView() } label: { LayerRow(title: "新しく作るときの既定", symbol: "square.stack.3d.up.fill", tint: .teal) }
                NavigationLink { layer("予約のようす") {
            Section {
                LabeledContent("このiPhoneの許可", value: permissionLabel)
                if authorization == .denied {
                    Button("iPhoneの通知設定を開く", systemImage: "gear") {
                        if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) }
                    }
                }
                LabeledContent("予約済み", value: "\(scheduledCount)件")
                if let nextDate {
                    LabeledContent("次の通知", value: nextDate.formatted(date: .abbreviated, time: .shortened))
                }
                Button("予約状況を読み直す", systemImage: "arrow.clockwise") {
                    Task { await refreshStatus() }
                }
            }
                } } label: {
                    LayerRow(title: "予約のようす", symbol: "clock.fill", tint: .gray, value: authorization == .denied ? "許可がオフ" : "\(scheduledCount)件", valueTint: authorization == .denied ? .orange : nil)
                }
            } footer: {
                Text("予定・タスクごとに決めた通知が優先です。")
            }
            Section {
                Toggle(isOn: $notifyChime) { Label("チャイムの音で鳴らす", systemImage: "bell.badge.waveform") }
                NavigationLink { LiveActivitySettingsView() } label: {
                    Label("ロック画面の表示", systemImage: "platter.filled.top.iphone")
                }
            } header: { Text("音とロック画面") } footer: {
                Text("アプリを閉じていても、予定・朝・チェックポイント・持ち物の通知がチャイムの音で鳴ります。")
            }
        }
        .navigationTitle("通知")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("保存") {
                    saving = true
                    defer { saving = false }
                    if model.saveNotificationPolicy(policy) { dismiss() }
                }
                .disabled(!loaded || saving || policy == model.notificationPolicy
                          || (policy.quietHoursEnabled && policy.quietStartHour == policy.quietEndHour))
            }
        }
        .task {
            if !loaded {
                policy = model.notificationPolicy
                original = policy
                loaded = true
            }
            await refreshStatus()
        }
        .refreshable { await refreshStatus() }
        .onChange(of: notifyChime) { _, _ in model.scheduleNotifications() }
        .onDisappear(perform: commit)
    }

    /// 進んだ先の画面。戻るときに保存する
    private func layer<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        Form { content() }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .onDisappear(perform: commit)
    }

    /// 戻るだけでも変更を残す（上の「通知」はその場で効くのに、下の切り替えだけ黙って消えないように）
    private func commit() {
            guard loaded, policy != original, policy != model.notificationPolicy,
                  !(policy.quietHoursEnabled && policy.quietStartHour == policy.quietEndHour) else { return }
            if model.saveNotificationPolicy(policy) { original = policy }
    }

    private func hourPicker(_ title: String, value: Binding<Int>) -> some View {
        Picker(title, selection: value) {
            ForEach(0..<24, id: \.self) { hour in Text("\(hour):00").tag(hour) }
        }
    }

    private var permissionLabel: String {
        switch authorization {
        case .authorized, .ephemeral: return "許可済み"
        case .provisional: return "目立たない形で配信"
        case .denied: return "オフ"
        case .notDetermined: return "未設定"
        default: return "確認中"
        }
    }

    private func refreshStatus() async {
        let center = UNUserNotificationCenter.current()
        authorization = await center.notificationSettings().authorizationStatus
        let pending = await center.pendingNotificationRequests().filter { $0.identifier.hasPrefix(NotificationScheduler.prefix) }
        scheduledCount = pending.count
        nextDate = pending.compactMap { NotificationScheduler.nextDate($0.trigger) }.min()
    }
}

private struct CalendarExportView: View {
    private enum Period: String, CaseIterable {
        case all = "すべての期間"
        case today = "今日"
        case week = "今日から7日間"
        case month = "今日から30日間"

        func interval(now: EpochMs, time: DomainTime) -> Range<EpochMs>? {
            let from = time.startOfDay(now)
            switch self {
            case .all: return nil
            case .today: return from..<time.addDays(from, 1)
            case .week: return from..<time.addDays(from, 7)
            case .month: return from..<time.addDays(from, 30)
            }
        }
    }

    @Environment(AppModel.self) private var model
    @State private var selection = CalendarExportSelection(calendars: [MTCalendar.selfId])
    @State private var period: Period = .all
    @State private var document: ICSDocument?
    @State private var exporting = false

    var body: some View {
        let interval = period.interval(now: model.now, time: model.time)
        let contents = selection.contents(events: model.events, tasks: model.tasks, interval: interval, time: model.time)
        Form {
            Section("カレンダー") {
                ForEach(model.calendars) { calendar in
                    Toggle(calendar.name, isOn: Binding(
                        get: { selection.calendars.contains(calendar.id) },
                        set: { selected in
                            if selected {
                                selection.calendars.insert(calendar.id)
                            } else {
                                selection.calendars.remove(calendar.id)
                            }
                        }
                    ))
                }
            }
            Section {
                Picker("対象期間", selection: $period) {
                    ForEach(Period.allCases, id: \.self) { option in Text(option.rawValue).tag(option) }
                }
                if let interval {
                    let lastDay = model.time.addDays(interval.upperBound, -1)
                    let days = interval.lowerBound == lastDay
                        ? model.time.dayLabel(lastDay)
                        : "\(model.time.dayLabel(interval.lowerBound))〜\(model.time.dayLabel(lastDay))"
                    LabeledContent("書き出す日付", value: days)
                }
                Toggle("予定", isOn: $selection.includeEvents)
                Toggle("時刻のあるタスク", isOn: $selection.includeTasks)
                if selection.includeTasks {
                    Toggle("完了したタスクも含める", isOn: $selection.includeCompletedTasks)
                }
                if selection.includeEvents {
                    Toggle("予定のメモと場所を含める", isOn: $selection.includeDetails)
                }
            } header: {
                Text("書き出す内容")
            }
            Section {
                LabeledContent("予定", value: "\(contents.events.count)件")
                LabeledContent("タスク", value: "\(contents.tasks.count)件")
                Button("ファイルに書き出す", systemImage: "square.and.arrow.up") {
                    document = ICSDocument(text: exportICS(
                        events: contents.events, tasks: contents.tasks, now: model.now,
                        includeDetails: selection.includeDetails
                    ))
                    exporting = true
                }
                .disabled(contents.events.isEmpty && contents.tasks.isEmpty)
            } footer: {
                Text(interval == nil ? "繰り返す予定は一連の予定を1件として数えます。" : "繰り返す予定は、選んだ期間に入る回を1件ずつ書き出します。")
            }
        }
        .navigationTitle("カレンダーを書き出す")
        .navigationBarTitleDisplayMode(.inline)
        .fileExporter(isPresented: $exporting, document: document, contentType: .calendarEvent,
                      defaultFilename: "my-time-calendar") { result in
            if case .failure(let error) = result {
                model.errorMessage = error.localizedDescription
            }
            document = nil
        }
    }
}

/// 書き出し用の ICS 文書
struct ICSDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.calendarEvent] }
    var text: String
    init(text: String) { self.text = text }
    init(configuration: ReadConfiguration) throws {
        text = String(decoding: configuration.file.regularFileContents ?? Data(), as: UTF8.self)
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data(text.utf8))
    }
}

/// 書き出し用の JSON 文書
struct TransferDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    var text: String
    init(text: String) { self.text = text }
    init(configuration: ReadConfiguration) throws {
        text = String(decoding: configuration.file.regularFileContents ?? Data(), as: UTF8.self)
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data(text.utf8))
    }
}
