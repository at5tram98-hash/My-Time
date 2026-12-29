import SwiftUI
import MyTimeCore

/// 予定・タスクの追加と編集。最初は名前・種類・日時・メモと「追加できる項目」だけを出す。
/// 残りは上の横並びの分類で移る：場所／通知とロック／持ち物／種類（種類ごとの項目・勤務先・締切）／その他（色・カレンダー・リンクなど）。
/// 入力のある分類には小さな点が付く。
/// 保存できない入力は理由を表示し、入力はそのまま残す。
struct EditorView: View {
    /// 70 → 1時間10分
    static func span(_ m: Int) -> String { m < 60 ? "\(m)分" : m % 60 == 0 ? "\(m / 60)時間" : m % 60 == 30 ? "\(m / 60)時間半" : "\(m / 60)時間\(m % 60)分" }

    var seed: EditorSeed
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(\.dismiss) private var dismiss
    @Environment(\.myTimeBeta) private var beta
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    enum Page: String, CaseIterable { case main = "基本", place = "場所", alert = "通知とロック", belongings = "持ち物", detail = "種類", more = "その他" }
    /// その場で開いている行（1つだけ開く）
    enum Open: Equatable { case none, date, time, place, deadline }

    @State private var page: Page = .main
    @State private var open: Open = .none
    @State private var kind: EditorSeed.Kind = .task
    @State private var loaded = false
    @State private var isNew = true
    @State private var task = MTTask.make(title: "", now: 0)
    @State private var event = MTEvent.make(title: "", calendarId: "cal-general", start: 0, end: 0, now: 0)
    @State private var title = ""
    @State private var notes = ""
    @State private var spec: SpecTypeId?
    /// 種類ごとの専用の項目（extra.spec.details。締切 dueAt は別に扱う）
    @State private var details: [String: JSONValue] = [:]
    @State private var start = Date()
    @State private var end = Date().addingTimeInterval(3600)
    @State private var hasTime = true
    /// タスクの日付（時刻なしで日付だけ・時刻だけ〈今日〉も選べる。純正リマインダーと同じ2つのスイッチ）
    @State private var hasDate = true
    @State private var allDay = false
    @State private var isCheck = false
    @State private var hasDeadline = false
    /// 種類を選んだときに自動で入れた締切（自分で決めたら false。種類を外したら一緒に外す）
    @State private var autoDeadline = false
    /// 一度出した締切の欄は、オフにしても残す（すぐオンに戻せるように）
    @State private var keepDeadlineRow = false
    @State private var deadline = Date().addingTimeInterval(86400)
    @State private var estimate = 30
    @State private var hasEstimate = false
    @State private var calendarId = "cal-general"
    @State private var rule: RecurrenceRule?
    @State private var place: PlaceValue?
    @State private var travel: Int?
    @State private var notifies: [Int] = []
    /// 開いたときの通知（触っていなければ保存しない。既定の分数をあとで変えても、そのまま付いてくるように）
    @State private var initialNotifies: [Int] = []
    /// 開いたときの種類・勤務先（読み込みで入った値では、場所と移動時間を補わない）
    @State private var loadedSpec: SpecTypeId?
    @State private var loadedEmployer: String?
    /// 読み込む前の仮の開始（読み込みで日付が変わっただけのときを見分ける）
    @State private var placeholderStart: Date?
    /// 終日にする前の時刻（終日をやめたら戻す）
    @State private var timedRange: DateInterval?
    /// 種類の既定で入れた長さ（自分で決めた長さは変えない）
    @State private var autoMinutes = 60
    /// 予定かタスクかを自分で選んだ（題名からは切り替えない）
    @State private var kindPicked = false
    /// 題名から予定をタスクに切り替えた（題名を別のものに変えたら予定に戻す）
    @State private var kindSwitched = false
    @State private var meetingUrl = ""
    @State private var links: [LinkItem] = []
    @State private var color: String?
    @State private var category = ""
    @State private var taskCalendarId: String?
    @State private var hideAfterEnd = false
    @State private var subjectName = ""
    @State private var room = ""
    @State private var flagged = false
    @State private var icon = "book"
    @State private var saved = 0
    @State private var error: String?
    /// 持ち物の欄に打ちかけの名前（そのまま保存しても、入れた物として残す）
    @State private var bringDraft = ""
    @State private var alarm = false
    /// Device Control（開始の時刻から、作業完了まで選んだアプリを制限する）
    @State private var lockPhone = false
    /// アラーム・ロックを自分で切り替えたか（切り替えるまでは、新しいタスクの既定に合わせる）
    @State private var alarmPicked = false
    @State private var lockPicked = false
    /// 時刻になったら自動で開始する（種類の設定が既定。タスクごとに選べる）
    @State private var autoStart = false
    /// 終わりの時刻に自動で完了にする。予定では、この2つをまとめて「時刻どおり」にする
    @State private var autoEnd = false
    /// シフトの勤務先と調整中（新しいシフトは最初から調整中）
    @State private var employerId: String?
    @State private var shiftPending = true
    @State private var workplaceRestore: CommuteRestore?
    @State private var confirmCommuteReplace = false
    @State private var newEmployerPrompt = false
    /// Create Studio の種類と値（extra.studio = { typeId, version, values }）
    @State private var studioId: String?
    @State private var studioValues: [String: JSONValue] = [:]
    @State private var bring: [BelongingItem] = []
    @State private var includeWorkplaceBring = true
    /// 種類を自分で選んだか（選んでいなければ、タイトルから自動で決める）
    @State private var specPicked = false
    /// タイトルから自動で決めた種類（自分で選んだら使わない）
    @State private var autoSpec: SpecTypeId?
    @State private var iconPicking = false
    @FocusState private var titleFocused: Bool
    /// 開いたときの入力の内容（変更があるか比べる）
    @State private var initialSignature = ""
    @State private var confirmDiscard = false
    /// 保存して閉じるところ（閉じるまでの描き直しで、重い計算をしない）
    @State private var closing = false

    private struct CommuteRestore {
        let place: PlaceValue?
        let minutes: Int?
        let appliedPlace: PlaceValue?
        let appliedMinutes: Int
    }

    private var showsAppliedCommute: Bool {
        guard let restore = workplaceRestore else { return false }
        return place == restore.appliedPlace && travel == restore.appliedMinutes
    }

    struct LinkItem: Identifiable, Equatable { var id = UUID().uuidString; var title = ""; var url = "" }

    static let colors = ["#FF3B30", "#FF9500", "#FFCC00", "#34C759", "#30B0C7", "#0A84FF", "#5E5CE6", "#BF5AF2", "#FF2D55", "#A2845E", "#8E8E93"]
    static let notifyChoices = [0, 5, 10, 15, 30, 60, 120, 1440]

    var body: some View {
        NavigationStack {
            Form {
                if page == .main { header }
                if let error {
                    Section {
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .font(.subheadline.weight(.semibold)).foregroundStyle(.red)
                    }
                    .listRowBackground(Color.red.opacity(0.12))
                }
                switch page {
                case .main: mainPage
                case .place: placePage
                case .alert: alertPage
                case .belongings:
                    EditorBelongingsCard(selection: $bring, spec: spec, title: title, employerId: kind == .event ? employerId : nil,
                                         includeWorkplace: $includeWorkplaceBring, tint: tint, pending: $bringDraft)
                case .detail: detailPage
                case .more: morePage
                }
            }
            .listSectionSpacing(.compact)
            // 送り始めたらキーボードを閉じ、下の行まで見えるようにする（キーボードの上の浮いたボタンは時間のバーに重なるので置かない）
            .scrollDismissesKeyboard(.immediately)
            .contentMargins(.top, 4, for: .scrollContent)
            .navigationTitle(isNew ? (kind == .event ? "新しい予定" : "新しいタスク") : (kind == .event ? "予定を編集" : "タスクを編集"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    // 変更があるときは、消してよいか確かめてから閉じる（変更がなければすぐ閉じる）
                    Button("キャンセル") { if hasChanges { confirmDiscard = true } else { dismiss() } }
                        .confirmationDialog("変更を破棄しますか？", isPresented: $confirmDiscard, titleVisibility: .visible) {
                            Button("破棄して閉じる", role: .destructive) { dismiss() }
                            Button("編集を続ける", role: .cancel) {}
                        }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isNew ? "追加" : "保存", action: save).fontWeight(.semibold).disabled(!canSave)
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) { pageTabs }
            .onAppear(perform: load)
            .onChange(of: title) { _, t in autoDetect(t) }
            // 曜日を1つだけ選んだ毎週の予定は、日付を動かしたらその曜日に合わせる（選んだ日に予定が出ないのを防ぐ）
            .onChange(of: start) { old, new in followWeekday(from: old, to: new) }
            // 時刻を決めたら「かかる時間」を開始〜終了の長さにする
            .onChange(of: hasTime) { _, on in
                if on && kind == .task && hasEstimate { end = start.addingTimeInterval(TimeInterval(estimate * 60)) }
            }
            .onChange(of: employerId) { _, _ in
                guard beta, let original = workplaceRestore else { return }
                if showsAppliedCommute {
                    place = original.place
                    travel = original.minutes
                }
                workplaceRestore = nil
            }
            .confirmationDialog("このシフトの移動設定を置き換えますか？", isPresented: $confirmCommuteReplace) {
                Button("勤務先の設定を適用", action: applyWorkplaceCommute)
            }
            // 授業は学校の場所を最初から入れる（アカウントに学校の住所があるとき）
            // 授業は学校、シフトは勤務先の場所と移動時間を最初から入れる
            // 前からある予定は、開いただけでは補わない（外した場所が、何も変えずに保存しただけで戻ってしまうため）
            .onChange(of: startDefaultsKey) { applyStartDefaults() }
            .onChange(of: spec) { _, new in
                if new == nil && autoDeadline { hasDeadline = false; autoDeadline = false }
                if isNew || new != loadedSpec { fillDefaultPlace() }
            }
            .onChange(of: deadline) { autoDeadline = false }
            .onChange(of: employerId) { _, new in if isNew || new != loadedEmployer { fillDefaultPlace() } }
            // 変更があるときは、下になぞって閉じない（キャンセルから確かめる）
            .interactiveDismissDisabled(hasChanges)
            .sensoryFeedback(.success, trigger: saved)

            .sensoryFeedback(.selection, trigger: page)
            .animation(.snappy, value: open)
        }
        .interactiveDismissDisabled(!title.isEmpty && isNew)
    }

    private var canSave: Bool { !title.trimmingCharacters(in: .whitespaces).isEmpty }

    // MARK: 見出し（種類の切り替え・名前）

    @ViewBuilder
    private var header: some View {
        if isNew {
            // タスク・予定・チェックポイント（チェックポイントを選ぶと、その画面へ切り替える）
            Picker("作成する種類", selection: Binding(get: { kind == .task ? 0 : 1 }, set: { v in
                if v == 2 {
                    let at = model.time.ms(start)
                    router.replace(.checkpoint(Checkpoint(id: model.repo.newId(), title: title, at: at)))
                } else {
                    kindPicked = true
                    withAnimation(.snappy) { switchKind(v == 0 ? .task : .event) }
                }
            })) {
                Text("タスク").tag(0)
                Text("予定").tag(1)
                Text("チェックポイント").tag(2)
            }
            .pickerStyle(.segmented)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 6, trailing: 0))
        }
        Section {
            HStack(spacing: 10) {
                if kind == .event {
                    // 種類があれば種類のしるし（タイトルから自動で決まる）、なければ色の丸
                    if let sp = spec {
                        SpecBadge(type: sp, isEvent: true, size: 26)
                            .transition(.scale.combined(with: .opacity))
                            .accessibilityLabel("種類：\(SPEC_BY_ID[sp]?.name ?? "")")
                    } else {
                        Circle().fill(tint).frame(width: 12, height: 12).accessibilityHidden(true)
                    }
                } else {
                    // アイコンを押すと、その場でアイコンを選べる
                    Button { iconPicking = true } label: {
                        Image(systemName: IconMap.symbol(icon)).font(.body.weight(.semibold)).foregroundStyle(.white)
                            .frame(width: 30, height: 30)
                            .background(Circle().fill(tint.gradient))
                            .contentTransition(.symbolEffect(.replace))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("アイコンを変える")
                    .popover(isPresented: $iconPicking, arrowEdge: .top) {
                        iconGrid
                            .padding(12)
                            .frame(width: 300)
                            .presentationCompactAdaptation(.popover)
                    }
                }
                TextField(kind == .event ? "予定のタイトル" : "タスクのタイトル", text: $title)
                    .font(.title3.weight(.medium))
                    .focused($titleFocused)
                    .submitLabel(canSave ? .done : .return)
                    // 改行で、そのまま追加（純正リマインダーと同じ速さで入れられる）
                    .onSubmit { if canSave { save() } else { titleFocused = false } }
            }
            if isNew && !title.isEmpty && !suggestions.isEmpty { suggestionRow }
            // 種類（名前のすぐ下に。別のカードにしない）
            specRow
        }
    }

    private var specRow: some View {
        NavigationLink {
            SpecTypePicker(spec: $spec, onPick: { specPicked = true; apply($0) }, studioTypes: model.studioTypes.filter { $0.status == "active" }, studioId: studioId, onPickStudio: { specPicked = true; applyStudio($0) })
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "square.stack.3d.up").font(.subheadline).foregroundStyle(.secondary).frame(width: 30)
                Text("種類").font(.subheadline).foregroundStyle(.secondary)
                Spacer(minLength: 8)
                Text(studioType?.name ?? spec.flatMap { SPEC_BY_ID[$0]?.name } ?? "指定しない")
                    .font(.subheadline.weight(spec != nil || studioType != nil ? .semibold : .regular))
                    .foregroundStyle(spec != nil || studioType != nil ? AnyShapeStyle(tint) : AnyShapeStyle(.secondary))
                if spec != nil && spec == autoSpec && !specPicked {
                    Text("自動").font(.caption2.weight(.bold)).foregroundStyle(tint)
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .background(Capsule().fill(tint.opacity(0.15)))
                }
            }
        }
    }

    /// 上の横並びの分類（入力のある分類には点）
    private var pageTabs: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(Page.allCases, id: \.self) { p in
                        Button { go(p) } label: {
                            HStack(spacing: 5) {
                                Text(p == .detail && hasSpecial ? specialLabel : p.rawValue).lineLimit(1)
                                if p != .main && filled(p) {
                                    Circle().fill(Color.accentColor).frame(width: 6, height: 6).transition(.scale)
                                }
                            }
                            .font(.subheadline.weight(page == p ? .semibold : .regular))
                            .padding(.horizontal, 13).frame(minHeight: 34)
                            .background(Capsule().fill(page == p ? Color.accentColor.opacity(0.16) : Color(.secondarySystemGroupedBackground)))
                            .foregroundStyle(page == p ? Color.accentColor : .primary)
                            .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .id(p)
                        .accessibilityIdentifier(p == .belongings ? "editor.belongings" : "editor.page.\(p)")
                    }
                }
                .padding(.horizontal, 16).padding(.vertical, 8)
            }
            .onChange(of: page) { _, p in withAnimation(.snappy) { proxy.scrollTo(p, anchor: .center) } }
        }
        .background(Color(.systemGroupedBackground))
    }

    private func go(_ p: Page) {
        titleFocused = false
        withAnimation(.snappy) { page = p; open = .none }
    }

    /// その分類に入れた物があるか（通知はいつもの設定から変えたとき）
    private func filled(_ p: Page) -> Bool {
        switch p {
        case .main: return false
        case .place: return place != nil || travel != nil
        case .alert: return notifies.sorted() != defaultNotifies || (kind == .task && (alarm || autoStart != style.autoStart || autoEnd != style.autoEnd)) || (kind == .event && !autoStart && !allDay) || lockPhone
        case .belongings: return !bring.isEmpty
        case .detail: return hasSpecial || (isShiftKind && employerId != nil) || (kind == .task && hasDeadline)
        case .more: return color != nil || !meetingUrl.isEmpty || !links.isEmpty || (kind == .event ? hideAfterEnd : !category.isEmpty || flagged || taskCalendarId != nil)
        }
    }

    /// 基本の下に並べる「追加できる項目」。入れてある物は中身を出し、押すとその分類へ移る
    @ViewBuilder
    private var addItems: some View {
        Section {
            FlowLayout(spacing: 8) {
                itemChip("場所", "mappin.and.ellipse", placeSummary, .place)
                itemChip("通知", "bell", filled(.alert) ? alertSummary : nil, .alert)
                itemChip("持ち物", "bag", bringSummary, .belongings)
                if isShiftKind { itemChip("勤務先", "briefcase", model.employer(employerId)?.name, .detail) }
                if showsDeadline { itemChip("締切", "flag.checkered", hasDeadline ? "締切 \(model.time.dayLabel(model.time.ms(deadline)))" : nil, .detail) }
                if hasSpecial && !isShiftKind { itemChip("\(specialLabel)の項目", "square.and.pencil", nil, .detail) }
                itemChip("リンク", "link", links.isEmpty && meetingUrl.isEmpty ? nil : "リンク \(links.count + (meetingUrl.isEmpty ? 0 : 1))件", .more)
                if kind == .task { itemChip("カテゴリー", "tray", category.isEmpty ? nil : category, .more) }
                itemChip("色", "paintpalette", color == nil ? nil : "色", .more)
            }
            .padding(.vertical, 2)
        } header: { Text("追加できる項目") }
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
    }

    private func itemChip(_ title: String, _ symbol: String, _ value: String?, _ to: Page) -> some View {
        Button { go(to) } label: {
            HStack(spacing: 5) {
                Image(systemName: symbol).imageScale(.small).foregroundStyle(value == nil ? Color.secondary : Color.accentColor)
                Text(value ?? title).lineLimit(1)
            }
            .font(.subheadline.weight(value == nil ? .regular : .semibold))
            .foregroundStyle(value == nil ? Color.primary : Color.accentColor)
            .padding(.horizontal, 12).frame(minHeight: 34)
            .background(Capsule().fill(value == nil ? Color(.secondarySystemGroupedBackground) : Color.accentColor.opacity(0.14)))
            .contentShape(Capsule())
        }
        .buttonStyle(PressableStyle())
    }

    private var placeSummary: String? {
        var parts: [String] = []
        if let m = travel, m > 0 { parts.append("移動" + Self.span(m)) }
        if let p = place { parts.append(p.name) }
        return parts.isEmpty ? nil : parts.joined(separator: "・")
    }

    private var bringSummary: String? {
        guard let first = bring.first else { return nil }
        return bring.count == 1 ? first.name : "\(first.name) ほか\(bring.count - 1)点"
    }

    /// 種類の決まり（始まり方・終わり方）
    private var style: RunStyle { RunStyle.of(spec, isEvent: kind == .event) }
    private var autoSummary: String? {
        if kind == .event { return autoStart || allDay ? nil : "自分で開始" }
        guard hasTime, !isCheck else { return nil }
        return autoStart && autoEnd && !lockPhone ? "自動" : autoStart ? "自動で開始" : autoEnd && !lockPhone ? "自動で完了" : nil
    }

    private var alertSummary: String {
        [notifies.isEmpty ? "通知なし" : notifySummary, kind == .task && alarm ? "アラーム" : nil, lockPhone ? "ロック" : nil, autoSummary]
            .compactMap { $0 }.joined(separator: "・")
    }

    /// 締切の欄は、種類を選んだタスクだけ（試験系は「試験の日」で入れる）
    private var showsDeadline: Bool { kind == .task && (spec != nil || hasDeadline || keepDeadlineRow) && !(spec?.isExamLike ?? false) }

    private var hasSpecial: Bool { spec != nil || studioType != nil }
    private var specialLabel: String { studioType?.name ?? spec.flatMap { SPEC_BY_ID[$0]?.name } ?? "種類" }
    private var studioType: StudioType? { model.studioType(studioId) }

    /// 自分で作った種類を選ぶ（予定かタスクかを合わせ、見本の種類は外す）
    private func applyStudio(_ t: StudioType?) {
        studioId = t?.id
        guard let t else { return }
        spec = nil
        if isNew { switchKind(t.target == "calendar" ? .event : .task) }
        if color == nil { color = t.color }
        if kind == .task { icon = t.icon }
    }
    /// 授業か（種類が大学の授業。カレンダーは「自分」「みお」だけなので種類で見分ける）
    private var isClassKind: Bool { kind == .event && spec == .class }
    private var tint: Color {
        // 「自分」の授業・勤務は種類の色（今日・カレンダーの表示と同じ）
        let typed = kind == .event && calendarId == MTCalendar.selfId && (spec == .class || spec == .shift) ? spec.flatMap { SPEC_BY_ID[$0]?.color } : nil
        return Color(hex: color ?? typed ?? (kind == .event ? model.calendar(calendarId)?.color : nil) ?? "#0A84FF")
    }

    // MARK: 基本

    @ViewBuilder
    private var mainPage: some View {
        if kind == .task {
            // タスクの種類：大きな押しボタン（実行する／確認する）
            // 実行する／確認する：小さな2つのボタン（目立ちすぎないように）
            Section {
                HStack(spacing: 8) {
                    kindButton("実行する", "play.circle.fill", selected: !isCheck, tint: .doTask) { isCheck = false }
                    kindButton("確認する", "checkmark.circle.fill", selected: isCheck, tint: .checkTask) { isCheck = true }
                }
            }
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets())
        }

        Section {
            if kind == .event {
                Toggle(isOn: allDayBinding.animation()) { rowLabel("終日", "sun.max.fill", .orange) }
            } else if !isCheck {
                // 日付と時刻は別々のスイッチ（日付だけ・時刻だけ〈今日〉・両方）
                Toggle(isOn: $hasDate.animation()) {
                    switchLabel("日付", "calendar", .red, on: hasDate && !hasTime, value: dayText)
                }
                if hasDate && !hasTime {
                    DatePicker("日付", selection: startKeepingLength, displayedComponents: .date)
                        .datePickerStyle(.graphical)
                        .labelsHidden()
                }
                Toggle(isOn: $hasTime.animation()) {
                    switchLabel("時刻", "clock.fill", .blue, on: hasTime, value: hasDate ? nil : "今日")
                }
            }
            if showsTime { dateTimeRows }
            if kind == .task && isCheck {
                DatePicker(selection: startKeepingLength) { rowLabel("確認日時", "checkmark.circle.fill", .green) }
            }
        } footer: {
            if let c = ScheduleConflicts.summary(conflicts, time: model.time) {
                Label(c, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption.weight(.semibold)).foregroundStyle(.orange).lineLimit(1)
            } else if kind == .task && !isCheck && !hasTime && !hasDate {
                Text("「未割当」に入ります")
            } else if kind == .task && !isCheck && !hasTime {
                Text("その日の「今日」に入ります（時間軸には置きません）")
            } else if end <= start && showsTime {
                Text("終了は開始より後にしてください。").foregroundStyle(.red)
            } else if !isNew && kind == .event && event.recurrence != nil {
                Text("最初の回の日時です。変更はすべての回に反映します。")
            }
        }

        Section {
            if kind == .event {
                NavigationLink { RepeatEditor(rule: $rule, start: start) } label: {
                    row("繰り返し", "repeat", .indigo, value: describeRule(rule))
                }
            }
            // 見積時間は廃止（開始〜終了とぶつかるため）。時刻を決めないときだけ「かかる時間」を入れる
            if kind == .task && !isCheck && !hasTime {
                GlassSlider(value: Binding(get: { hasEstimate ? estimate : 0 }, set: { v in hasEstimate = v > 0; if v > 0 { estimate = v } }),
                            steps: [0, 5, 10, 15, 20, 25, 30, 40, 45, 50, 60, 75, 90, 105, 120, 150, 180, 210, 240],
                            label: { $0 == 0 ? "なし" : durationLabel($0) }, tint: .teal, symbol: "hourglass", title: "かかる時間")
            }
            // 代わりに：同じ名前のタスクに前回かかった時間（実績）。押すとその長さにする
            if kind == .task && !isCheck && hasTime, let past = pastActualMinutes {
                let now = Int(end.timeIntervalSince(start) / 60)
                Button {
                    withAnimation(.snappy) { end = start.addingTimeInterval(TimeInterval(past.minutes * 60)) }
                } label: {
                    HStack(spacing: 12) {
                        rowLabel("前回の実績", "clock.arrow.circlepath", .teal)
                        Spacer()
                        Text(durationLabel(past.minutes)).font(.subheadline.weight(.semibold)).monospacedDigit()
                            .foregroundStyle(now == past.minutes ? Color.secondary : Color.teal)
                        if now != past.minutes { Image(systemName: "arrow.uturn.left.circle.fill").foregroundStyle(.teal) }
                    }
                }
                .buttonStyle(.plain)
                .disabled(now == past.minutes)
            }
        }

        // メモ（見出しなし・しるし付き）
        Section {
            HStack(alignment: .top, spacing: 12) {
                RowIcon(symbol: "note.text", tint: .yellow)
                TextField("メモ", text: $notes, axis: .vertical).lineLimit(2...10)
            }
        }
        addItems
    }

    // MARK: 場所

    @ViewBuilder
    private var placePage: some View {
        let plan = kind == .event && !TravelPlan.legs(event.extra).isEmpty
        let inRoute = kind == .event && SubSchedule.items(event.extra).contains { $0.route != nil && $0.startMin == 0 }
        let hint: String? = plan ? "開始前の経路は予定の「出発」で変更できます。" :
            (spec == .transit || inRoute) && travel == nil && kind == .event ? "移動の経路は予定の「詳細スケジュール」で編集できます。" : nil
        Section {
            // 検索・地図・移動時間は進んだ先で
            NavigationLink { PlaceTravelScreen(place: $place, travel: $travel, start: start, history: placeHistory, travelHint: hint) } label: {
                // 移動時間を先に（場所の名前が長くても、数値と単位が切れないように）
                row(hint == nil ? "場所と開始前の移動" : "場所", "mappin.and.ellipse", .red, value: [travel.map { $0 == 0 ? "移動なし" : "移動" + Self.span($0) }, place?.name].compactMap { $0 }.joined(separator: "・").ifEmpty("なし"))
                    .betaAnimation(value: travel)
            }
            if hint == nil && isShiftKind && beta && !allDay, let workplace = model.employer(employerId), let commute = workplace.pay.commute {
                workplaceCommuteRow(commute)
            }
            if place != nil || (hint == nil && travel != nil) {
                Button(hint == nil ? "場所と移動を外す" : "場所を外す", role: .destructive) {
                    withAnimation(.snappy) {
                        place = nil
                        if hint == nil { travel = nil }
                        workplaceRestore = nil
                    }
                }
            }
        }
        if let place {
            Section {
                PlaceMapPreview(place: place, height: 180, subline: showsTime && !allDay ? travel.flatMap { m in m > 0 ? "\(hm(start.addingTimeInterval(TimeInterval(-m * 60))))に出発・移動\(Self.span(m))" : nil } : nil)
                    .listRowInsets(EdgeInsets())
            }
        }
    }

    // MARK: 通知とロック

    @ViewBuilder
    private var alertPage: some View {
        Section {
            NavigationLink { NotifyPicker(selection: $notifies, base: kind == .event ? "予定の開始" : isCheck ? "確認の時刻" : "開始の時刻") } label: {
                row("通知", "bell.fill", .pink, value: notifySummary)
            }
            if kind == .task && (isCheck || hasTime) {
                Toggle(isOn: Binding(get: { alarm }, set: setAlarm)) {
                    HStack(spacing: 12) {
                        RowIcon(symbol: "alarm.fill", tint: .orange)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("アラーム")
                            if alarm { Text("\(hm(start))に鳴らす（止めるまで）").font(.caption).foregroundStyle(.orange) }
                        }
                    }
                }
            }
            if (kind == .task && hasTime && !isCheck) || (kind == .event && !allDay) {
                Toggle(isOn: Binding(get: { lockPhone }, set: setLock)) {
                    HStack(spacing: 12) {
                        RowIcon(symbol: "lock.iphone", tint: .red)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Device Control")
                            if lockPhone { Text("\(hm(start))から作業完了まで").font(.caption).foregroundStyle(.red) }
                        }
                    }
                }
                .tint(.red)
                .accessibilityIdentifier("editor.deviceControl")
                if lockPhone { DeviceControlLink() }
            }
            if kind == .task && hasTime && !isCheck {
                autoRow("自動で開始", "play.circle.fill", on: $autoStart, note: autoStart ? "\(hm(start))に始まります" : nil).accessibilityIdentifier("editor.autoStart")
                // ロックは「作業完了」でだけ終える
                autoRow("自動で完了", "checkmark.circle.fill", on: lockPhone ? .constant(false) : $autoEnd, note: lockPhone ? "ロック中は「作業完了」で終えます" : autoEnd ? "\(hm(end))に終わります" : nil)
                    .disabled(lockPhone).accessibilityIdentifier("editor.autoEnd")
            } else if kind == .event && !allDay {
                autoRow("時刻どおりに始めて終える", "clock.badge.checkmark.fill", on: Binding(get: { autoStart }, set: { autoStart = $0; autoEnd = $0 }),
                        note: autoStart ? nil : "自分で押した時刻をカレンダーに出します").accessibilityIdentifier("editor.autoRun")
            }
        } footer: {
            if kind == .task && !hasTime && !isCheck { Text("時刻を決めると、アラーム・ロック・自動で開始も選べます。") }
        }
    }

    private func autoRow(_ title: String, _ symbol: String, on: Binding<Bool>, note: String?) -> some View {
        Toggle(isOn: on.animation(.snappy)) {
            HStack(spacing: 12) {
                RowIcon(symbol: symbol, tint: .green)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                    if let note { Text(note).font(.caption).foregroundStyle(.secondary) }
                }
            }
        }
        .tint(.green)
    }

    /// 種類を選んだときの、始まり方・終わり方
    private func applyStyle(_ type: SpecTypeId?) {
        guard kind == .task else { autoStart = true; autoEnd = true; return }
        let st = type.map { model.specSetting($0) }
        autoStart = type.flatMap { st?.startsItself($0) } ?? RunStyle.of(nil).autoStart
        autoEnd = type.flatMap { st?.endsItself($0) } ?? RunStyle.of(nil).autoEnd
    }

    /// バイトのシフトか（種類が勤務シフト、またはアルバイトのカレンダー）
    private var isShiftKind: Bool { kind == .event && spec == .shift }

    private var showsTime: Bool { kind == .event || (!isCheck && hasTime) }

    /// 日付（タップで月のカレンダー・左右になぞって前後の日）と時間（なぞる／タップで時刻のホイール）
    @ViewBuilder
    private var dateTimeRows: some View {
        // 1つの行にまとめる（行ごとの区切り線がずれて見えないように）
        VStack(spacing: 10) {
            if !(kind == .task && !hasDate) {
                DaySwipeRow(date: startKeepingLength, onShift: shiftDay, onTap: { toggle(.date) }, expanded: open == .date)
            }
            if !(kind == .event && allDay) {
                TimeRangeBar(start: $start, end: $end, tint: tint, busy: busySpans)
                Button { toggle(.time) } label: {
                    HStack(alignment: .firstTextBaseline) {
                        Text("\(hm(start))〜\(hm(end))").font(.title2.weight(.semibold)).monospacedDigit()
                            .contentTransition(.numericText())
                        if !model.time.isSameDay(model.time.ms(start), model.time.ms(end) - 1) {
                            Text("翌日").font(.caption.weight(.semibold)).foregroundStyle(.orange)
                        }
                        Spacer()
                        Text(lengthText).font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                        Image(systemName: "chevron.down").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                            .rotationEffect(.degrees(open == .time ? 180 : 0))
                    }
                    .foregroundStyle(end <= start ? Color.red : Color.primary)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("タップすると時刻を細かく選べます")
                // よく使う長さを1回で（終わりの時刻を合わせる）
                lengthChips
                // 新しく作るものが今より前の時刻なら、そっと知らせる
                if isNew && model.time.ms(end) <= model.now && model.time.isSameDay(model.time.ms(start), model.now) {
                    Label("今より前の時刻です", systemImage: "clock.arrow.circlepath")
                        .font(.caption).foregroundStyle(.orange)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .transition(.opacity)
                }
            }
        }
        .padding(.vertical, 4)
        .animation(.snappy, value: start)
        .animation(.snappy, value: end)

        if open == .date {
            DatePicker("日付", selection: startKeepingLength, displayedComponents: .date)
                .datePickerStyle(.graphical)
                .labelsHidden()
                .transition(.opacity.combined(with: .move(edge: .top)))
            if kind == .event && allDay {
                DatePicker("終わる日", selection: $end, in: start..., displayedComponents: .date)
            }
        }
        if open == .time {
            DatePicker(selection: startKeepingLength, displayedComponents: [.date, .hourAndMinute]) { Text("開始") }
            DatePicker(selection: $end, in: start..., displayedComponents: [.date, .hourAndMinute]) { Text("終了") }
        }
    }

    private func kindButton(_ title: String, _ symbol: String, selected: Bool, tint: Color, action: @escaping () -> Void) -> some View {
        Button { withAnimation(.snappy) { action() } } label: {
            Label(title, systemImage: symbol)
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 34)
                .foregroundStyle(selected ? tint : .secondary)
                .background(Capsule().fill(selected ? AnyShapeStyle(tint.opacity(0.15)) : AnyShapeStyle(Color(.secondarySystemGroupedBackground))))
                .contentShape(Capsule())
        }
        .buttonStyle(PressableStyle())
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// スイッチの行（オンのときは選んだ値を小さく下に）
    private func switchLabel(_ title: String, _ symbol: String, _ tint: Color, on: Bool, value: String?) -> some View {
        HStack(spacing: 12) {
            RowIcon(symbol: symbol, tint: tint)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                if on, let value { Text(value).font(.caption).foregroundStyle(tint) }
            }
        }
    }

    private var dayText: String { model.time.dayLabel(model.time.ms(start)) }

    /// 新しいタスクのアラームとデバイスロックの既定（種類で決まる。自分で切り替えたら変えない）
    private var startDefaultsKey: String {
        "\(kind)|\(isCheck)|\(spec?.rawValue ?? "")|\(taskCalendarId ?? "")|\(model.time.ms(start) > model.now)"
    }
    private func applyStartDefaults() {
        guard isNew, loaded else { return }
        let mine = kind == .task && (taskCalendarId ?? MTCalendar.selfId) == MTCalendar.selfId && model.time.ms(start) > model.now
        let v = mine ? TaskStartDefaults.values(kind: isCheck ? .check : .do, spec: spec) : TaskStartSettings()
        if !alarmPicked { alarm = v.alarm }
        if !lockPicked { lockPhone = v.lock }
    }

    private func setLock(_ on: Bool) {
        lockPicked = true
        withAnimation(.snappy) { lockPhone = on }
        if on { Task { await FocusMode.shared.requestAccess() } }
    }

    private func setAlarm(_ on: Bool) {
        alarmPicked = true
        alarm = on
        guard on else { return }
        // 時計アプリと同じアラーム（AlarmKit）の許可を求める。使えないときは通知で鳴らす
        Task {
            if await !TaskAlarms.requestAuthorization() { _ = await NotificationScheduler.requestAuthorization() }
        }
    }

    private func toggle(_ o: Open) { withAnimation(.snappy) { open = open == o ? .none : o }; titleFocused = false }

    private func workplaceCommuteRow(_ commute: WorkplaceCommute) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            if !TravelPlan.legs(event.extra).isEmpty {
                Label("このシフトには移動の段取りがあります", systemImage: "arrow.triangle.branch")
                    .font(.footnote).foregroundStyle(.secondary)
            } else {
                Button {
                    if showsAppliedCommute, let original = workplaceRestore {
                        place = original.place
                        travel = original.minutes
                        workplaceRestore = nil
                    } else if place != nil || travel != nil {
                        confirmCommuteReplace = true
                    } else {
                        applyWorkplaceCommute()
                    }
                } label: {
                    Label(showsAppliedCommute ? "適用を取り消す" : "勤務先の移動設定を適用",
                          systemImage: showsAppliedCommute ? "arrow.uturn.backward" : "location.circle")
                        .frame(minHeight: 44, alignment: .leading)
                        .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                }
                .buttonStyle(BetaPressStyle())
                .accessibilityIdentifier("beta.work.apply")
                if showsAppliedCommute {
                    CommuteTimePreview(commute: commute, start: model.time.ms(start))
                        .transition(.betaReveal)
                }
            }
        }
        .betaAnimation(value: showsAppliedCommute)
        .betaAnimation(value: employerId)
        .sensoryFeedback(.selection, trigger: workplaceRestore != nil)
    }

    private func applyWorkplaceCommute() {
        guard beta, isShiftKind, !allDay, TravelPlan.legs(event.extra).isEmpty,
              let workplace = model.employer(employerId), let commute = workplace.pay.commute
        else { return }
        let target = workplace.pay.workplacePlace(name: workplace.name) ?? place
        workplaceRestore = CommuteRestore(place: place, minutes: travel, appliedPlace: target, appliedMinutes: commute.totalMinutes)
        place = target
        travel = commute.totalMinutes
    }

    /// 授業：学校と、学校までの移動時間（前に入れた値・なければ自宅から調べる）。
    /// シフト：勤務先の場所と移動時間（勤務先の通勤の設定・前のシフトの値・なければ自宅から調べる）。
    /// 自分で入れた場所・移動時間は変えない
    private func fillDefaultPlace() {
        guard kind == .event, !allDay else { return }
        if spec == .shift {
            // 勤務先が1つだけなら、それを選ぶ
            if employerId == nil, isNew, model.employers.count == 1 { employerId = model.employers.first?.id; return }
            guard let id = employerId, let e = model.employer(id) else { return }
            if place == nil { place = e.pay.workplacePlace(name: e.name) ?? PlaceValue(name: e.name) }
            if travel == nil {
                let remembered = (UserDefaults.standard.dictionary(forKey: Prefs.employerTravel) as? [String: Int])?[id]
                travel = e.pay.commute?.totalMinutes ?? remembered
            }
        } else if spec == .class {
            if place == nil { place = AppleMaps.school }
            if travel == nil, let m = UserDefaults.standard.object(forKey: Prefs.classTravel) as? Int, m > 0 { travel = m }
        } else { return }
        // まだ移動時間が分からなければ、自宅から公共交通機関で調べる（＋余裕）
        guard travel == nil, spec != .transit, !event.startsWithTravel, let p = place, !p.address.isEmpty || p.lat != nil else { return }
        let arrive = start, target = p
        Task { @MainActor in
            guard let m = await AppleMaps.minutes(to: target, mode: .transit, arrival: arrive), !Task.isCancelled, spec != .transit, !event.startsWithTravel, travel == nil, place == target else { return }
            withAnimation(.snappy) { travel = AppleMaps.withBuffer(m) }
        }
    }

    // MARK: その他

    @ViewBuilder
    private var morePage: some View {
        Section {
            colorStrip
            if kind == .event { calendarChips }
        } header: { Text(kind == .event ? (model.calendars.count > 1 ? "色と誰の予定" : "色とカレンダー") : "色") }
        if kind == .task {
            Section {
                Picker(selection: $taskCalendarId) {
                    Text("なし").tag(String?.none)
                    ForEach(model.calendars, id: \.id) { c in Text(c.name).tag(Optional(c.id)) }
                } label: { rowLabel(model.calendars.count > 1 ? "誰のタスク" : "カレンダー", "person.fill", .blue) }
                categoryPicker
                Toggle(isOn: $flagged) { rowLabel("フラグ", "flag.fill", .orange) }
            }
        }
        Section {
            HStack(spacing: 12) {
                RowIcon(symbol: "video.fill", tint: .green)
                TextField("会議の URL（https://…）", text: $meetingUrl)
                    .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .foregroundStyle(meetingUrl.isEmpty || validURL(meetingUrl) ? Color.primary : Color.red)
            }
            ForEach($links) { $l in
                VStack(alignment: .leading, spacing: 6) {
                    TextField("名前（任意）", text: $l.title)
                    TextField("https://", text: $l.url)
                        .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                        .foregroundStyle(l.url.isEmpty || validURL(l.url) ? Color.primary : Color.red)
                }
            }
            .onDelete { links.remove(atOffsets: $0) }
            Button { withAnimation { links.append(LinkItem()) } } label: {
                HStack(spacing: 12) {
                    RowIcon(symbol: "link", tint: .blue)
                    Text("リンクを追加")
                }
            }
        } header: { Text("会議とリンク") } footer: {
            if !meetingUrl.isEmpty && !validURL(meetingUrl) { Text("https:// から始まる URL を入力してください").foregroundStyle(.red) }
        }
        if kind == .event && !allDay && rule == nil {
            Section {
                Toggle(isOn: $hideAfterEnd) {
                    HStack(spacing: 12) {
                        RowIcon(symbol: "eye.slash.fill", tint: .gray)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("終わったらすぐ隠す")
                            Text("今日の時刻軸から消します").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }

    private var categoryPicker: some View {
        let names = Array(Set(model.tasks.compactMap(\.category).filter { !$0.isEmpty } + (category.isEmpty ? [] : [category]))).sorted()
        return Menu {
            Button("なし") { category = "" }
            ForEach(names, id: \.self) { n in Button(n) { category = n } }
            Divider()
            Button("新しいカテゴリー…", systemImage: "plus") { newCategoryPrompt = true }
        } label: {
            row("カテゴリー", "tray.fill", .brown, value: category.isEmpty ? "なし" : category)
        }
        .tint(.primary)
        .alert("新しいカテゴリー", isPresented: $newCategoryPrompt) {
            TextField("名前", text: $newCategory)
            Button("追加") { if !newCategory.trimmingCharacters(in: .whitespaces).isEmpty { category = newCategory.trimmingCharacters(in: .whitespaces) }; newCategory = "" }
            Button("キャンセル", role: .cancel) { newCategory = "" }
        }
    }
    @State private var newCategoryPrompt = false
    @State private var newCategory = ""

    private var colorStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                Button { color = nil } label: {
                    ZStack {
                        Circle().strokeBorder(Color(.separator), lineWidth: 1.5).frame(width: 28, height: 28)
                        Image(systemName: "slash.circle").foregroundStyle(.secondary)
                    }
                    .overlay(Circle().strokeBorder(color == nil ? Color.primary : .clear, lineWidth: 2).padding(-4))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(kind == .event ? "カレンダーの色" : "色なし")
                ForEach(Self.colors, id: \.self) { c in
                    Button { color = c } label: {
                        Circle().fill(Color(hex: c).gradient).frame(width: 28, height: 28)
                            .overlay {
                                if color == c { Image(systemName: "checkmark").font(.caption.weight(.heavy)).foregroundStyle(.white) }
                            }
                            .scaleEffect(color == c ? 1.12 : 1)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("色 \(c)")
                    .accessibilityAddTraits(color == c ? .isSelected : [])
                }
            }
            .padding(.vertical, 6).padding(.horizontal, 4)
            .animation(.snappy, value: color)
        }
    }

    private var iconGrid: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 7), spacing: 10) {
            ForEach(Array(IconMap.symbols.keys.sorted()), id: \.self) { key in
                Button { icon = key; iconPicking = false } label: {
                    Image(systemName: IconMap.symbols[key]!)
                        .frame(width: 36, height: 36)
                        .background(Circle().fill(icon == key ? Color.accentColor.opacity(0.2) : Color.clear))
                        .foregroundStyle(icon == key ? Color.accentColor : .secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(key)
                .accessibilityAddTraits(icon == key ? .isSelected : [])
            }
        }
        .padding(.vertical, 4)
    }

    // MARK: 種類

    @ViewBuilder
    private var detailPage: some View {
        Section { specRow }
        if isShiftKind {
            Section {
                Menu {
                    Button("未設定") { employerId = nil }
                    ForEach(model.employers, id: \.id) { e in Button(e.name) { employerId = e.id } }
                    Divider()
                    Button("新しい勤務先…", systemImage: "plus") { newEmployerPrompt = true }
                } label: {
                    row("勤務先", "briefcase.fill", .orange, value: model.employer(employerId)?.name ?? "未設定")
                }
                .tint(.primary)
                .modifier(NewEmployerAlert(isPresented: $newEmployerPrompt) { employerId = $0 })
                if let emp = model.employer(employerId) {
                    NavigationLink { EmployerEditor(employerId: emp.id) } label: {
                        row("時給と条件", "yensign", .green, value: emp.pay.hourlyWage.map { yen(Int($0)) } ?? "未設定")
                    }
                    if let input = details["hourlyWage"]?.doubleValue, input != emp.pay.hourlyWage {
                        Text(emp.pay.hourlyWage == nil ? "保存時に時給\(yen(Int(input)))を勤務先に登録します。" : "入力した時給\(yen(Int(input)))より勤務先の設定を優先します。")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Toggle(isOn: $shiftPending) {
                    HStack(spacing: 12) {
                        RowIcon(symbol: "hourglass", tint: .orange)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("調整中")
                            if shiftPending { Text("シフトがまだ決まっていない").font(.caption).foregroundStyle(.secondary) }
                        }
                    }
                }
                .tint(.orange)
            }
        }
        // 締切は種類を選んだタスクだけ（選んでいないときは出さない）
        if showsDeadline {
            Section {
                Toggle(isOn: Binding(get: { hasDeadline }, set: { on in autoDeadline = false; withAnimation { hasDeadline = on; if on { keepDeadlineRow = true } } })) { rowLabel("締切", "flag.checkered", .red) }
                if hasDeadline { DatePicker("締切", selection: $deadline).onAppear { keepDeadlineRow = true } }
            }
        }
        if isClassKind {
            Section {
                HStack(spacing: 12) {
                    RowIcon(symbol: "graduationcap.fill", tint: .indigo)
                    TextField("科目（未入力ならタイトル）", text: $subjectName)
                }
                HStack(spacing: 12) {
                    RowIcon(symbol: "door.left.hand.open", tint: .gray)
                    TextField("教室（例：3-201）", text: $room)
                }
            } header: { Text("授業") }
        }
        if let st = studioType { StudioFieldsForm(type: st, values: $studioValues) }
        if let spec { SpecFieldsSection(spec: spec, details: $details, hidden: hiddenSpecKeys) }
        if !hasSpecial {
            Section { Text("種類を選ぶと、その種類だけの項目をここで入力できます。").foregroundStyle(.secondary) }
        }
    }

    /// 時給と交通費は勤務先。休憩はその日だけ変更できる。
    private var hiddenSpecKeys: Set<String> {
        if spec == .payment { return ["paid"] }
        guard spec == .shift else { return [] }
        guard let emp = model.employer(employerId) else { return ["nightBreakMinutes"] }
        var keys: Set<String> = ["hourlyWage", "transportFee", "workplace"]
        if !emp.pay.premiums.contains(where: { $0.kind == .night }) { keys.insert("nightBreakMinutes") }
        return keys
    }

    // MARK: 部品

    private func rowLabel(_ title: String, _ symbol: String, _ tint: Color) -> some View {
        HStack(spacing: 12) {
            RowIcon(symbol: symbol, tint: tint)
            Text(title)
        }
    }

    private func row(_ title: String, _ symbol: String, _ tint: Color, value: String) -> some View {
        HStack(spacing: 12) {
            RowIcon(symbol: symbol, tint: tint)
            Text(title).foregroundStyle(.primary)
            Spacer(minLength: 8)
            Text(value).foregroundStyle(.secondary).lineLimit(1)
        }
    }



    private var notifySummary: String {
        if notifies.isEmpty { return "なし" }
        return notifies.sorted().map { NotifyPicker.label($0) }.joined(separator: "・")
    }

    private func validURL(_ s: String) -> Bool {
        let t = s.trimmingCharacters(in: .whitespaces)
        return (t.hasPrefix("https://") || t.hasPrefix("http://")) && URL(string: t) != nil
    }

    private var placeHistory: [PlaceValue] {
        var seen = Set<String>(), out: [PlaceValue] = []
        for v in model.settings.placeHistory { if let p = PlaceValue(v), seen.insert(p.name).inserted { out.append(p) } }
        for e in recentEvents {
            if let p = PlaceValue(e.extra?["place"]), seen.insert(p.name).inserted { out.append(p) }
            if out.count >= 20 { break }
        }
        return out
    }

    /// 開始を変えたら長さを保って終了も動かす（時間のバーは開始・終了を別々に動かすので、これを使わない）
    private var startKeepingLength: Binding<Date> {
        Binding(get: { start }, set: { new in
            let len = end.timeIntervalSince(start)
            start = new
            if len > 0 { end = new.addingTimeInterval(len) }
        })
    }

    /// 終日の切り替え。1日に収まる長さなら、夜に日付をまたいでいても始まりの日だけの終日にする。やめたら元の時刻に戻す
    private var allDayBinding: Binding<Bool> {
        Binding(get: { allDay }, set: { on in
            guard on != allDay else { return }
            allDay = on
            let day = model.time.startOfDay(model.time.ms(start))
            if on {
                timedRange = end > start ? DateInterval(start: start, end: end) : nil
                let short = end.timeIntervalSince(start) <= 86400
                let last = model.time.addDays(day, 1) - MINUTE
                end = short ? model.time.date(max(last, model.time.ms(start))) : allDayEnd(start: model.time.ms(start), end: model.time.ms(end))
            } else if let r = timedRange {
                start = model.time.date(day + EpochMs(model.time.minutesOfDay(model.time.ms(r.start))) * MINUTE)
                end = start.addingTimeInterval(r.duration)
            } else {
                // はじめから終日だった予定は、9時からの1時間に
                start = model.time.date(day + 9 * HOUR)
                end = start.addingTimeInterval(3600)
            }
        })
    }

    /// 予定とタスクの切り替え（通知は既定の分数が違うので、触っていなければ合わせる）
    private func switchKind(_ k: EditorSeed.Kind) {
        guard k != kind else { return }
        let untouched = !notifiesChanged
        kind = k
        if untouched { notifies = defaultNotifies; initialNotifies = notifies }
        // タイトルから決めた種類は、切り替えた方（アイコン・確認かどうか）に合わせて決め直す
        if isNew, !specPicked, autoSpec != nil, spec == autoSpec {
            spec = nil; autoSpec = nil
            autoDetect(title)
        }
        applyStyle(spec)
    }

    private func shiftDay(_ n: Int) {
        let cal = Calendar.current
        start = cal.date(byAdding: .day, value: n, to: start) ?? start
        end = cal.date(byAdding: .day, value: n, to: end) ?? end
    }

    private func followWeekday(from old: Date, to new: Date) {
        guard loaded, old != placeholderStart, let r = rule else { return }
        let from = model.time.weekday(model.time.ms(old)), to = model.time.weekday(model.time.ms(new))
        let next = r.followingStart(from: from, to: to)
        if next != r { rule = next }
    }

    /// 終日の予定の終わり（次の日の0時）を、画面では最後の日の23:59として扱う（保存のときに次の日の0時へ戻す）
    private func allDayEnd(start s: EpochMs, end e: EpochMs) -> Date { model.time.date(max(s, e - MINUTE)) }

    /// 自分で選んでいないときの通知（前もってと、ちょうど）
    private var defaultNotifies: [Int] {
        let before = kind == .task ? model.notificationPolicy.taskMinutes : model.notifyMinutesBefore
        return Array(Set([0, before])).sorted()
    }
    private var notifiesChanged: Bool { notifies.sorted() != initialNotifies.sorted() }

    private func hm(_ d: Date) -> String { model.hm(model.time.ms(d)) }

    /// 15分・30分・1時間・1時間30分・2時間の長さのチップ（今の長さは塗る）
    private var lengthChips: some View {
        let now = Int(end.timeIntervalSince(start) / 60)
        return HStack(spacing: 6) {
            ForEach([15, 30, 60, 90, 120], id: \.self) { m in
                let on = now == m
                Button {
                    withAnimation(.snappy) { end = start.addingTimeInterval(TimeInterval(m * 60)) }
                } label: {
                    Text(Self.span(m)).font(.caption.weight(on ? .semibold : .regular)).monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity, minHeight: 30)
                        .foregroundStyle(on ? Color.white : .primary)
                        .background(Capsule().fill(on ? AnyShapeStyle(tint.gradient) : AnyShapeStyle(Color(.tertiarySystemFill))))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .sensoryFeedback(.selection, trigger: now)
    }

    private var lengthText: String { durationLabel(max(0, Int(end.timeIntervalSince(start) / 60))) }

    // MARK: 種類（S01〜S25）

    /// タイトルから種類を自動で決め、アイコン（タスク）・種類のしるし（予定）を合わせる。
    /// 自分で種類を選んだ・自分で作った種類を使っているときはしない。予定をタスクに切り替えるのは、食事・お風呂・薬だけ
    private func autoDetect(_ t: String) {
        guard isNew, !specPicked, studioId == nil, loaded else { return }
        let d = detectSpec(t).flatMap { SPEC_BY_ID[$0] }
        // 前に自動で決めたものだけを入れ替える（読み込み時の種類は残す）
        guard spec == nil || spec == autoSpec else { return }
        // 決まった種類が同じなら何もしない（1文字ごとに、選んだアイコン・長さ・確認の切り替えを既定へ戻さない）
        guard d?.id != autoSpec else { return }
        // 食事・お風呂・薬は、献立や材料などの機能があるタスクにする（自分で予定を選んだときは変えない）
        let asTask = d.map { $0.id.isMeal || $0.id == .bath || $0.id == .medicine } ?? false
        func turn(_ k: EditorSeed.Kind) {
            withAnimation(.snappy) { kind = k; if !notifiesChanged { notifies = defaultNotifies; initialNotifies = notifies } }
            applyStyle(spec)
        }
        if asTask, kind == .event, !kindPicked, fitsTask {
            turn(.task); kindSwitched = true
        } else if !asTask, kindSwitched {
            // 題名が別のものに変わったら、作り始めた予定に戻す（自分で選んだ・タスクだけの項目を入れたときは戻さない）
            kindSwitched = false
            if kind == .task, !kindPicked, !usesTaskOnly { isCheck = false; turn(.event) }
        }
        withAnimation(.snappy) {
            autoSpec = d?.id
            spec = d?.id
            if kind == .task { icon = d.map { model.specSymbol($0.id) } ?? "book" }
        }
        applyStyle(d?.id)
        if let d, d.isEvent == (kind == .event) {
            if kind == .task { isCheck = d.isCheck }
            // なぞって決めた長さは変えない
            let now = Int(end.timeIntervalSince(start) / 60)
            if let m = model.specSetting(d.id).defaultMinutes, now == autoMinutes {
                end = start.addingTimeInterval(TimeInterval(m * 60))
                autoMinutes = m
            }
        }
    }

    /// 予定に入れた内容が、タスクにしても全部残るか（繰り返し・終日・ほかの人のカレンダーなどは、タスクでは失われる）
    private var fitsTask: Bool {
        !allDay && rule == nil && !hideAfterEnd && seed.candidate == nil && calendarId == (model.calendars.first?.id ?? "cal-general")
    }
    /// タスクだけの項目を入れたか
    private var usesTaskOnly: Bool { hasDeadline || hasEstimate || !hasTime || !category.isEmpty || flagged || taskCalendarId != nil }

    /// 種類を選ぶと、予定かタスクか・確認かどうかの既定を合わせる（新規のときだけ）
    private func apply(_ d: SpecDef) {
        spec = d.id
        guard isNew else { return }
        // 「大学の授業」はレポート・課題などのタスクにも使う（タスクのまま選んだら変えない）
        if d.id != .class || kind != .task { switchKind(d.isEvent ? .event : .task) }
        isCheck = d.isCheck
        // 試験系は「試験の日」を専用の項目で入れる（締切と2つにしない）
        if d.id == .assignment || d.id == .payment {
            if !hasDeadline { hasDeadline = true; autoDeadline = true }
        } else if autoDeadline { hasDeadline = false; autoDeadline = false }
        // 種類ごとの設定の既定（所要時間・通知・繰り返し）
        let st = model.specSetting(d.id)
        applyStyle(d.id)
        if let m = st.defaultMinutes { end = start.addingTimeInterval(TimeInterval(m * 60)) }
        if let n = st.notifyBefore { notifies = [n] }
        switch st.repeatRule {
        case "daily": rule = RecurrenceRule(freq: .daily)
        case "weekly": rule = RecurrenceRule(freq: .weekly)
        case "monthly": rule = RecurrenceRule(freq: .monthly)
        default: break
        }
    }

    /// 誰の予定か（人のしるしで選ぶ。カレンダー＝人）
    private var calendarChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            PersonPicker(calendars: model.calendars, selected: calendarId) { c in calendarId = c.id }
            .padding(.vertical, 2)
        }
        .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 0))
    }

    /// 前に使った名前（入力中の文字で絞り込む）。選ぶと長さ・カレンダー・場所も前回と同じにする
    private struct Suggestion: Identifiable { var id: String { title }; var title: String; var minutes: Int?; var calendarId: String?; var place: PlaceValue?; var travel: Int? }

    /// 新しい順に並べた予定・タスクの覚え（1文字ごと・時間のバーを動かすたびに並べ直さない）
    private final class Recent { var revision = -1; var events: [MTEvent] = []; var tasks: [MTTask] = [] }
    @State private var recent = Recent()
    private func refreshRecent() {
        _ = (model.events, model.tasks)   // 覚えた分を使うときも見張る
        guard recent.revision != model.dataRevision else { return }
        recent.revision = model.dataRevision
        recent.events = model.events.sorted { $0.updatedAt > $1.updatedAt }
        recent.tasks = model.tasks.sorted { $0.updatedAt > $1.updatedAt }
    }
    private var recentEvents: [MTEvent] { refreshRecent(); return recent.events }
    private var recentTasks: [MTTask] { refreshRecent(); return recent.tasks }

    private var suggestions: [Suggestion] {
        if closing { return [] }
        let q = title.trimmingCharacters(in: .whitespaces)
        var seen = Set<String>(), out: [Suggestion] = []
        if kind == .event {
            for e in recentEvents where !e.title.isEmpty && !seen.contains(e.title) {
                if !q.isEmpty && (!e.title.localizedCaseInsensitiveContains(q) || e.title == q) { continue }
                seen.insert(e.title)
                out.append(Suggestion(title: e.title, minutes: e.allDay ? nil : Int((e.end - e.start) / MINUTE), calendarId: e.calendarId, place: PlaceValue(e.extra?["place"]), travel: e.travelMinutes))
                if out.count >= 6 { break }
            }
        } else {
            for t in recentTasks where !t.title.isEmpty && !seen.contains(t.title) {
                if !q.isEmpty && (!t.title.localizedCaseInsensitiveContains(q) || t.title == q) { continue }
                seen.insert(t.title)
                out.append(Suggestion(title: t.title, minutes: t.plannedStart.flatMap { s in t.plannedEnd.map { Int(($0 - s) / MINUTE) } }, calendarId: nil, place: nil, travel: nil))
                if out.count >= 6 { break }
            }
        }
        return out
    }

    private var suggestionRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(suggestions) { sg in
                    Button {
                        title = sg.title
                        if let m = sg.minutes, m > 0 { end = start.addingTimeInterval(TimeInterval(m * 60)) }
                        if let c = sg.calendarId { calendarId = c }
                        if let p = sg.place { place = p }
                        if let t = sg.travel { travel = t }
                    } label: {
                        Label(sg.title, systemImage: "clock.arrow.circlepath")
                            .font(.subheadline).lineLimit(1)
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .foregroundStyle(tint)
                            .background(Capsule().fill(tint.opacity(0.12)))
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("前回と同じ長さ・カレンダー・場所で入力します")
                }
            }
        }
        .scrollDismissesKeyboard(.never)
        .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 0))
    }

    /// 同じ時間にある別の予定（終日は除く）
    /// 同じ名前のタスクに前回かかった時間（済んだもの・直近5回の中央の値）
    private var pastActualMinutes: (minutes: Int, count: Int)? {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !closing, !name.isEmpty else { return nil }
        let xs = model.tasks.filter { $0.title.trimmingCharacters(in: .whitespacesAndNewlines) == name && $0.isDone && (isNew || $0.id != task.id) }
            .compactMap { t -> (EpochMs, Int)? in
                guard let a = t.actualStart, let b = t.actualEnd, b > a else { return nil }
                let m = Int((b - a) / MINUTE)
                return m >= 1 && m <= 12 * 60 ? (b, m) : nil
            }
            .sorted { $0.0 > $1.0 }.prefix(5).map(\.1).sorted()
        guard !xs.isEmpty else { return nil }
        let mid = xs[xs.count / 2]
        return (max(5, (mid + 4) / 5 * 5), xs.count)
    }

    /// 時刻のバーに線で出す、その前後のほかの予定・タスクの時間
    private var busySpans: [TimeRangeBar.BusySpan] {
        if closing { return [] }
        let s = model.time.ms(start)
        let from = s - 8 * HOUR, to = s + 12 * HOUR
        var out: [TimeRangeBar.BusySpan] = model.visibleEvents(from: from, to: to).compactMap { o -> TimeRangeBar.BusySpan? in
            guard !o.event.allDay, isNew || o.masterId != event.id else { return nil }
            return .init(start: model.time.date(o.start), end: model.time.date(o.end), color: Color(hex: model.eventColor(o.event)))
        }
        for t in model.tasks where !t.isDone && !t.isCancelled && (isNew || t.id != task.id) {
            guard let ps = t.plannedStart, let pe = t.plannedEnd, pe > from, ps < to else { continue }
            out.append(.init(start: model.time.date(ps), end: model.time.date(pe), color: .secondary))
        }
        return out
    }

    /// 同じ時間の自分の予定・タスク（予定にもタスクにも同じ決まり）
    private var conflicts: [ScheduleConflict] {
        guard !closing, showsTime, !(kind == .event && allDay) else { return [] }
        return model.conflicts(start: model.time.ms(start), end: model.time.ms(end),
                               excludingEvent: kind == .event && !isNew ? event.id : nil,
                               excludingTask: kind == .task && !isNew ? task.id : nil)
    }

    // MARK: 読み込みと保存

    private func loadCommon(_ extra: JSONValue?) {
        place = PlaceValue(extra?["place"])
        travel = extra?["travelMinutes"]?.intValue.map(Int.init)
        meetingUrl = extra?["meetingUrl"]?.stringValue ?? ""
        // 入れていない予定・タスクは既定（ちょうどと5分前）として見せる（保存しても既定のまま）
        notifies = extra?["notifies"]?.arrayValue?.compactMap { $0.intValue.map(Int.init) } ?? defaultNotifies
        links = extra?["urls"]?.arrayValue?.compactMap { v in
            guard let u = v["url"]?.stringValue else { return nil }
            return LinkItem(id: v["id"]?.stringValue ?? UUID().uuidString, title: v["title"]?.stringValue ?? "", url: u)
        } ?? []
        color = extra?["color"]?.stringValue
        alarm = extra?["alarm"]?.boolValue ?? false
        lockPhone = extra?["lockPhone"]?.boolValue ?? false
        // 1件ごとに決めてあればそれ、無ければ種類の決まり
        if kind == .event { autoStart = extra?["manualRun"]?.boolValue != true; autoEnd = autoStart }
        else {
            let type = extra?["spec"]?["type"]?.stringValue.flatMap(SpecTypeId.init)
            autoStart = extra?["autoStart"]?.boolValue ?? RunStyle.of(type).autoStart
            autoEnd = extra?["autoEnd"]?.boolValue ?? RunStyle.of(type).autoEnd
        }
        details = extra?["spec"]?["details"]?.objectValue ?? [:]
        // 持ち物は1か所に：以前の種類の項目（授業・通院の「持ち物」、旅行の「持ち物」）もここへまとめる
        bring = model.belongingsSelection(source: kind == .event ? "event:\(event.id)" : "task:\(task.id)")
        includeWorkplaceBring = extra?["includeWorkplaceBelongings"]?.boolValue != false
        for k in ["bring", "packing"] { details[k] = nil }
        studioId = extra?["studio"]?["typeId"]?.stringValue
        studioValues = extra?["studio"]?["values"]?.objectValue ?? [:]
    }

    /// 入力の内容をまとめた文字（変更の有無を比べるだけ）
    private var signature: String {
        [title, notes, spec?.rawValue ?? "", details.keys.sorted().map { "\($0)=\(String(describing: details[$0]))" }.joined(separator: ","), "\(start.timeIntervalSince1970)", "\(end.timeIntervalSince1970)", "\(hasTime)", "\(hasDate)", "\(allDay)", "\(isCheck)",
         "\(hasDeadline)", "\(deadline.timeIntervalSince1970)", "\(estimate)", "\(hasEstimate)", calendarId, "\(String(describing: rule))", place?.name ?? "", "\(travel ?? -1)",
         "\(notifies)", meetingUrl, "\(links.map { $0.title + $0.url })", color ?? "", category, hideAfterEnd ? "1" : "0", subjectName, room, flagged ? "1" : "0", icon,
         alarm ? "1" : "0", autoStart ? "1" : "0", autoEnd ? "1" : "0", lockPhone ? "1" : "0", employerId ?? "", shiftPending ? "1" : "0", studioId ?? "", studioValues.keys.sorted().map { "\($0)=\(String(describing: studioValues[$0]))" }.joined(separator: ","), taskCalendarId ?? "", place?.address ?? "", bring.map { $0.id + ":" + $0.name }.joined(separator: "|"), "\(includeWorkplaceBring)", "\(kind)"].joined(separator: "|")
    }
    private var hasChanges: Bool { loaded && !initialSignature.isEmpty && signature != initialSignature }

    private func load() {
        guard !loaded else { return }
        defer { DispatchQueue.main.async { initialSignature = signature } }
        // どの分岐で入れても、開いたときの通知を控える
        defer { initialNotifies = notifies; loadedSpec = spec; loadedEmployer = employerId }
        placeholderStart = start
        loaded = true
        kind = seed.kind
        let now = model.now
        let base = seed.start ?? (((now / (15 * MINUTE)) + 1) * 15 * MINUTE)
        start = model.time.date(base)
        end = model.time.date(seed.end ?? base + HOUR)
        spec = seed.spec
        applyStyle(spec)
        specPicked = seed.spec != nil
        if let t = seed.title, !t.isEmpty { title = t }
        if let id = seed.taskId, let t = model.tasks.first(where: { $0.id == id }) {
            isNew = false; kind = .task; task = t
            title = t.title; notes = t.notes; spec = t.specType; isCheck = t.kind == .check
            flagged = t.flagged; icon = IconMap.symbol(t.icon) != "circle" ? t.icon : "book"
            category = t.category ?? ""; taskCalendarId = t.calendarId
            if let c = t.checkAt { start = model.time.date(c); end = model.time.date(c + HOUR) }
            if let s = t.plannedStart {
                // 終わりのない記録は、見積（なければ1時間）の長さで開く（時刻なしとして開くと、保存で開始が消える）
                let e = t.plannedEnd ?? s + EpochMs(t.estimateMinutes ?? 60) * MINUTE
                start = model.time.date(s); end = model.time.date(e); hasTime = true; hasDate = true
            }
            else if let d = t.onDay { let s0 = d + 9 * HOUR; start = model.time.date(s0); end = model.time.date(s0 + HOUR); hasTime = false; hasDate = true }
            else { hasTime = false; hasDate = false }
            if let d = t.deadline { hasDeadline = true; deadline = model.time.date(d) }
            if let m = t.estimateMinutes { hasEstimate = true; estimate = m }
            loadCommon(t.extra)
            if t.extra?["notifies"] == nil, let n = t.notifyMinutesBefore { notifies = Array(Set([0, n])).sorted() }
        } else if let id = seed.eventId, let e = model.events.first(where: { $0.id == id }) {
            isNew = false; kind = .event; event = e
            title = e.title; notes = e.notes; spec = e.specType; calendarId = e.calendarId
            start = model.time.date(e.start); end = e.allDay ? allDayEnd(start: e.start, end: e.end) : model.time.date(e.end); allDay = e.allDay
            rule = e.recurrence; hideAfterEnd = e.hideAfterEnd
            employerId = e.employerId
            shiftPending = isShiftPending(e)
            subjectName = e.classInfo?["subjectName"]?.stringValue ?? ""
            room = e.classInfo?["room"]?.stringValue ?? ""
            loadCommon(e.extra)
            if room.isEmpty { room = details["room"]?.stringValue ?? "" }
            // 取り込んだ授業（種類なし）は「大学授業」として小テストなどを入れられるように
            if spec == nil && e.classInfo != nil {
                spec = .class
                if details["room"] == nil, !room.isEmpty { details["room"] = .string(room) }
            }
        } else {
            titleFocused = true
            calendarId = model.calendars.first?.id ?? "cal-general"
            // 通知の既定：開始ちょうどと5分前（すべての予定・タスク）
            notifies = defaultNotifies
            if let c = seed.candidate { fill(from: c) }
            if spec != nil { fillDefaultPlace() }
            applyStartDefaults()
        }
    }

    /// アシスタントで読み取った内容を入れる（そのまま「追加」したときと同じ中身になるように）
    private func fill(from c: Candidate) {
        details = c.details
        employerId = c.employerId
        if let due = c.due { hasDeadline = true; deadline = model.time.date(due) }
        if let m = c.estimateMinutes { hasEstimate = true; estimate = m }
        if kind == .event {
            guard c.allDay, let s = c.start, let e = c.end else { return }
            allDay = true
            end = allDayEnd(start: s, end: e)
            return
        }
        if let s = c.spec {
            icon = model.specSymbol(s)
            if let d = SPEC_BY_ID[s] { isCheck = d.isCheck && !d.isEvent }
        }
        guard c.start == nil else { return }
        if isCheck {
            // 確認の時刻は1つだけ。締切があればその時刻に
            if let due = c.due { start = model.time.date(due); end = model.time.date(due + HOUR) }
        } else {
            hasTime = false; hasDate = false
        }
    }

    /// Web 版と同じ extra の項目（知らない項目は残す）
    private func mergeExtra(_ old: JSONValue?, dueAt: EpochMs?) -> JSONValue? {
        var extra = old?.objectValue ?? [:]
        if kind == .event { extra["allDay"] = allDay ? .bool(true) : nil }
        extra["color"] = color.map { .string($0) }
        extra["place"] = place?.json
        extra["travelMinutes"] = travel.map { .number(Double($0)) }
        let url = meetingUrl.trimmingCharacters(in: .whitespaces)
        extra["meetingUrl"] = url.isEmpty ? nil : .string(url)
        // 変えたときだけ書く（触っていなければ前のまま。無ければ既定に任せる）。「通知なし」も空の並びで残す
        if notifiesChanged { extra["notifies"] = .array(notifies.sorted().map { .number(Double($0)) }) }
        let ls = links.filter { !$0.url.trimmingCharacters(in: .whitespaces).isEmpty }
        extra["urls"] = ls.isEmpty ? nil : .array(ls.map { .object(["id": .string($0.id), "title": .string($0.title), "url": .string($0.url.trimmingCharacters(in: .whitespaces))]) })
        extra["spec"] = specJSON(extra["spec"], dueAt: dueAt)
        if let st = studioType {
            extra["studio"] = .object(["typeId": .string(st.id), "version": .number(Double(st.version)), "values": .object(studioValues)])
        } else if old?["studio"] != nil {
            extra["studio"] = nil
        }
        if kind == .event { extra["shiftPending"] = isShiftKind && shiftPending ? .bool(true) : nil }
        // 外したことは false で残す（既定をもう一度入れないため）。前からあるタスクに、触っていない項目は足さない
        func startValue(_ on: Bool, _ key: String) -> JSONValue? { on ? .bool(true) : isNew || old?[key] != nil ? .bool(false) : nil }
        extra["alarm"] = kind == .task ? startValue(alarm, "alarm") : nil
        // 種類の決まりと同じなら書かない（あとで種類を変えたとき、その種類の決まりに従う）
        func autoValue(_ on: Bool, _ usual: Bool, _ key: String) -> JSONValue? { kind == .task && !isCheck && (on != usual || old?[key] != nil) ? .bool(on) : nil }
        extra["autoStart"] = autoValue(autoStart, style.autoStart, "autoStart")
        extra["autoEnd"] = autoValue(autoEnd, style.autoEnd, "autoEnd")
        extra["manualRun"] = kind == .event && !allDay && !autoStart ? .bool(true) : nil
        extra["lockPhone"] = kind == .task ? (isCheck ? nil : startValue(lockPhone, "lockPhone")) : lockPhone && !allDay ? .bool(true) : nil
        extra["bring"] = .array(bring.map { .string($0.name) })
        extra["belongingIDs"] = .array(bring.map { .string($0.id) })
        extra["includeWorkplaceBelongings"] = .bool(includeWorkplaceBring)
        return extra.isEmpty ? (old == nil ? nil : .object([:])) : .object(extra)
    }

    /// 試験の種類で「試験の日」を入れる項目
    private func examDay(_ details: [String: JSONValue]) -> EpochMs? {
        let key = spec == .language ? "mockDate" : spec == .certification ? "examDate" : "examAt"
        return details[key]?.intValue
    }

    private func save() {
        // 保存して閉じている間の2回目（改行と「追加」・連打）では、もう1件作らない
        guard !closing else { return }
        error = nil
        // 「追加」を押さずに保存しても、打った持ち物を残す
        let typed = bringDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if !typed.isEmpty, !bring.contains(where: { $0.name == typed }) {
            bring.append(model.belongingsBook.items.first { $0.name == typed && $0.archivedAt == nil } ?? BelongingItem(name: typed))
        }
        bringDraft = ""
        // 授業・バイトで入れた移動時間は、ほかの授業・同じバイト先のシフトにも引き継ぐ
        if kind == .event { Prefs.rememberTravel(minutes: travel, isClass: spec == .class, employerId: employerId) }
        let now = model.now
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        // 入力が足りないときは、その欄へ移って知らせる（閉じない・入力は消さない）
        guard !name.isEmpty else { page = .main; error = "タイトルを入力してください"; titleFocused = true; return }
        if showsTime && !(kind == .event && allDay) && end <= start { page = .main; error = "終了は開始より後にしてください"; return }
        // 終わる日より後に始まる繰り返しは、1回も出ない（カレンダーから消えたように見える）
        if kind == .event, let until = rule?.until, until < model.time.ms(start) {
            page = .main; error = "繰り返しの終わる日が、始まる日より前です"; return
        }
        if !meetingUrl.isEmpty && !validURL(meetingUrl) { page = .more; error = "会議の URL は https:// から始めてください"; return }
        if let st = studioType, let miss = st.visibleFields.first(where: { $0.required && studioValues[$0.id] == nil }) {
            page = .detail; error = "「\(miss.label)」を入力してください"; return
        }
        let ok: Bool
        closing = true
        if kind == .event {
            // 開いている間に別の所で変わった内容（中止した回・取り込み元の情報など）を消さないよう、最新を土台にする
            let before = isNew ? nil : (model.repo.event(event.id) ?? event)
            var e = before ?? MTEvent.make(title: name, calendarId: calendarId, start: 0, end: 0, now: now, id: model.repo.newId())
            e.title = name
            e.notes = notes
            e.calendarId = calendarId
            if allDay {
                e.start = model.time.startOfDay(model.time.ms(start))
                e.end = model.time.addDays(model.time.startOfDay(model.time.ms(end)), 1)
            } else {
                e.start = model.time.ms(start)
                e.end = model.time.ms(end)
            }
            e.recurrence = rule
            e.hideAfterEnd = !allDay && rule == nil ? hideAfterEnd : false
            // 種類を変えたら、前の種類だけの情報（勤務先・授業）を残さない
            if isShiftKind { e.employerId = employerId } else if loadedSpec == .shift { e.employerId = nil }
            if !isClassKind && loadedSpec == .class { e.classInfo = nil }
            if isClassKind {
                var ci = e.classInfo?.objectValue ?? [:]
                ci["subjectName"] = .string(subjectName.trimmingCharacters(in: .whitespaces).isEmpty ? name : subjectName.trimmingCharacters(in: .whitespaces))
                ci["room"] = .string(compactRoom(room))
                e.classInfo = .object(ci)
            }
            e.extra = mergeExtra(e.extra, dueAt: nil)
            // 種類の項目にも教室が入っている授業は、そちらも同じにする（詳細とロック画面はこちらを先に見る）
            if isClassKind, var d = e.extra?["spec"]?["details"]?.objectValue, d["room"] != nil {
                d["room"] = .string(compactRoom(room))
                e.extra = withSpecDetails(e.extra, d)
            }
            // 繰り返しの始まりを変えたら、個別に削除・移動・中止した回を新しい時刻の回へ結び直す
            let rekey = before.flatMap { OccurrenceRekey(from: $0, to: e, time: model.time) }
            if let rekey { e = rekey.applied(to: e) }
            let restore = before.flatMap { OccurrenceRekey(from: e, to: $0, time: model.time) }
            let value = e
            // アシスタントが読み取った準備も一緒に作る（時刻を動かした分だけ準備もずらす）
            let read = isNew && !allDay ? seed.candidate : nil
            let prep = read?.entity == .event ? read?.prep ?? [] : []
            let prepShift = read?.start.map { value.start - $0 } ?? 0
            var prepIds: [String] = []
            // 保存は振って元に戻せる（追加は消す、変更は開く前の内容へ）
            let newId = e.id
            // 時刻・移動時間を変えた予定の日は、朝の準備を新しい出発に合わせて置き直す（まだ始めていない自動の朝だけ）
            let moved = !e.allDay && (before.map { $0.start != e.start || $0.extra?["travelMinutes"] != e.extra?["travelMinutes"] } ?? true)
            // 手で動かしてあった朝の準備は、取り消したら元の時刻へ戻す
            let mornings: [MTTask] = !moved ? [] : model.repo.tasks().filter { t in
                guard t.isAutoMorning, t.status == .notStarted, !MorningAuto.canReposition(t), let s = t.plannedStart else { return false }
                return model.time.isSameDay(s, value.start)
            }
            let added = prep.isEmpty ? "「\(name)」を追加しました" : "「\(name)」と準備\(prep.count)件を追加しました"
            ok = model.perform(isNew ? added : "変更を保存しました", undo: {
                try model.repo.store.transaction {
                    for m in mornings where model.repo.task(m.id)?.status == .notStarted { try model.repo.saveTask(m, isNew: false) }
                    guard let before else {
                        for id in prepIds { try model.repo.deleteTask(id) }
                        try model.repo.deleteEvent(newId)
                        return
                    }
                    if let restore { try model.repo.moveOccurrenceBelongings(eventId: newId, by: restore) }
                    try model.repo.saveEvent(before, isNew: false)
                }
            }) {
                try model.repo.store.transaction {
                    try model.repo.saveEvent(value, isNew: isNew, belongings: bring)
                    if let rekey { try model.repo.moveOccurrenceBelongings(eventId: newId, by: rekey) }
                    prepIds = try model.repo.addPrep(prep, eventId: newId, shift: prepShift)
                    if moved { try model.repo.releaseAutoMorning(day: value.start, time: model.time) }
                }
            }
            // 場所だけ入れて移動時間が空なら、あとから自宅からの時間（公共交通機関＋余裕）を入れる（閉じてから）
            if ok, place != nil, travel == nil, !e.startsWithTravel { let id = e.id; DispatchQueue.main.async { model.fillTravel(eventId: id) } }
        } else {
            // 開いている間に進んだ状態（開始・完了・実績・確認）を、古い内容で上書きしない
            let before = isNew ? nil : (model.tasks.first { $0.id == task.id } ?? task)
            var t = before ?? MTTask.make(title: name, kind: isCheck ? .check : .do, now: now, id: model.repo.newId())
            t.title = name
            t.notes = notes
            t.kind = isCheck ? .check : .do
            t.flagged = flagged
            t.icon = icon
            t.category = category.isEmpty ? nil : category
            t.calendarId = taskCalendarId
            // 前もっての通知（「ちょうど」は開始の時刻にいつも知らせる）
            if notifiesChanged { t.notifyMinutesBefore = notifies.filter { $0 > 0 }.max() ?? (notifies.isEmpty ? nil : 0) }
            if isCheck {
                t.checkAt = model.time.ms(start); t.plannedStart = nil; t.plannedEnd = nil
            } else if hasTime {
                // 時刻だけのときは今日のその時刻
                var s0 = model.time.ms(start), e0 = model.time.ms(end)
                if !hasDate {
                    let shift = model.time.startOfDay(now) - model.time.startOfDay(s0)
                    s0 += shift; e0 += shift
                }
                t.plannedStart = s0; t.plannedEnd = e0; t.checkAt = nil
            } else {
                t.plannedStart = nil; t.plannedEnd = nil; t.checkAt = nil
            }
            let onDay: EpochMs? = !isCheck && !hasTime && hasDate ? model.time.startOfDay(model.time.ms(start)) : nil
            // 時刻を決めたタスクは開始〜終了がすべて（見積は持たない）
            t.estimateMinutes = hasEstimate && !isCheck && !hasTime ? estimate : nil
            var dueAt: EpochMs? = hasDeadline && spec != nil ? model.time.ms(deadline) : nil
            // 試験の日を変えたら締切もそろえる（詳細の画面で変えたときと同じ）
            if spec?.isExamLike == true {
                let day = examDay(details)
                if day != examDay(t.extra?["spec"]?["details"]?.objectValue ?? [:]) { dueAt = day }
            }
            t.extra = mergeExtra(t.extra, dueAt: dueAt)
            if onDay != nil || t.extra?["onDay"] != nil {
                t.extra = (t.extra ?? .object([:])).merging(.object(["onDay": onDay.map { .number(Double($0)) } ?? .null]))
            }
            // 種類を決めていないタスクの締切
            if hasDeadline && spec == nil { t.assignment = (t.assignment ?? .object([:])).merging(.object(["deadline": .number(Double(model.time.ms(deadline)))])) }
            if !hasDeadline, t.assignment != nil, var a = t.assignment?.objectValue { a["deadline"] = .null; t.assignment = .object(a) }
            let newId = t.id
            // アシスタントが読み取った作業枠も一緒に作る（締切を早めたら、その後の枠は作らない。時刻を決めたら作らない）
            var sessions: [CandidateChild] = []
            if isNew, !isCheck, !hasTime, hasDeadline, let c = seed.candidate, c.entity == .task {
                let limit = model.time.ms(deadline)
                sessions = c.sessions.filter { $0.end <= limit }
            }
            let slots = sessions, value = t
            let added = slots.isEmpty ? "「\(name)」を追加しました" : "「\(name)」と作業枠\(slots.count)件を追加しました"
            ok = model.perform(isNew ? added : "変更を保存しました", undo: {
                if let before { try model.repo.saveTask(before, isNew: false) } else { try model.repo.deleteTask(newId) }
            }) {
                try model.repo.store.transaction {
                    try model.repo.saveTask(value, isNew: isNew, belongings: bring)
                    try model.repo.addSessions(slots, taskId: newId)
                }
            }
        }
        if ok {
            saved += 1
            dismiss()
            if isNew, kind == .task, hasTime || isCheck, alarm || lockPhone { model.askStartAccess(lock: lockPhone && !isCheck) }
            // 場所の履歴は、閉じる動きが終わってから（設定の保存でもう一度読み直すため、動きの途中で引っかからないように）
            let p = place
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(700))
                rememberPlace(p)
            }
        } else {
            closing = false
        }
    }

    /// 使った場所を履歴の先頭に（Web 版の placeHistory と同じ）
    private func rememberPlace(_ place: PlaceValue?) {
        guard let p = place, p.name != "自宅" else { return }
        // 同じ場所が先頭なら保存しない（読み直しを1回減らす）
        if let first = model.settings.placeHistory.first.flatMap({ PlaceValue($0) }), first.name == p.name, first.address == p.address { return }
        model.updateSettings { s in
            s.placeHistory = [p.json] + s.placeHistory.filter { PlaceValue($0)?.name != p.name }
        }
    }

    /// `extra.spec`（Web 版と同じ形：`{ type, details: { dueAt, … } }`）。知らない項目は残す
    private func specJSON(_ old: JSONValue?, dueAt: EpochMs?) -> JSONValue? {
        // Web 版の検証では type と details が両方必要。種類なしなら spec 自体を持たない
        guard let spec else { return nil }
        var o = old?.objectValue ?? [:]
        var details = o["type"]?.stringValue == spec.rawValue ? (o["details"]?.objectValue ?? [:]) : [:]
        // 画面で編集した項目を重ねる（空にした項目は消す。知らない項目は残す）
        let known = Set(SPEC_BY_ID[spec]!.fields.map(\.key))
        for k in known where k != "dueAt" { details[k] = self.details[k] }
        details["dueAt"] = dueAt.map { .number(Double($0)) }
        o["type"] = .string(spec.rawValue)
        o["details"] = .object(details)
        return .object(o)
    }
}

/// 種類を選ぶ画面（グループごと）。下にガラスの検索欄
struct SpecTypePicker: View {
    @Binding var spec: SpecTypeId?
    @Environment(AppModel.self) private var model: AppModel?
    var onPick: (SpecDef) -> Void
    var studioTypes: [StudioType] = []
    var studioId: String? = nil
    var onPickStudio: (StudioType?) -> Void = { _ in }
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @FocusState private var searching: Bool

    private func hit(_ name: String, _ blurb: String) -> Bool {
        let q = query.trimmingCharacters(in: .whitespaces)
        return q.isEmpty || name.localizedCaseInsensitiveContains(q) || blurb.localizedCaseInsensitiveContains(q)
    }

    var body: some View {
        let mine = studioTypes.filter { hit($0.name, "") }
        List {
            if query.isEmpty {
                Section {
                    row(title: "指定しない", sub: nil, badge: AnyView(Image(systemName: "circle.dashed").font(.title3).foregroundStyle(.secondary).frame(width: 28)), selected: spec == nil && studioId == nil) {
                        spec = nil; onPickStudio(nil); dismiss()
                    }
                }
            }
            if !mine.isEmpty {
                Section("自分の種類") {
                    ForEach(mine) { t in
                        row(title: t.name, sub: t.target == "calendar" ? "予定" : "タスク", badge: AnyView(RowIcon(symbol: IconMap.symbol(t.icon), tint: Color(hex: t.color))), selected: studioId == t.id) {
                            onPickStudio(t); dismiss()
                        }
                    }
                }
            }
            ForEach(SpecGroup.allCases, id: \.self) { g in
                // 種類の設定でオフにした種類は出さない（選んでいる種類は残す）
                let defs = SPEC_PICKABLE.filter { $0.group == g && hit($0.name, $0.blurb) && ($0.id == spec || model?.specSetting($0.id).enabled != false) }
                if !defs.isEmpty {
                    Section(g.label) {
                        ForEach(defs) { d in
                            row(title: d.name, sub: d.blurb, badge: AnyView(SpecBadge(type: d.id, isEvent: d.isEvent, size: 28)), selected: spec == d.id) {
                                onPick(d); onPickStudio(nil); dismiss()
                            }
                        }
                    }
                }
            }
            if !query.isEmpty && mine.isEmpty && !SPEC_PICKABLE.contains(where: { hit($0.name, $0.blurb) }) {
                ContentUnavailableView.search(text: query).listRowBackground(Color.clear)
            }
        }
        .navigationTitle("種類")
        .navigationBarTitleDisplayMode(.inline)
        // 下に浮かぶガラスの検索欄（親指で届く位置）
        .safeAreaInset(edge: .bottom) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("種類を探す（例：試験・バイト）", text: $query).focused($searching).submitLabel(.search)
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary) }.buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 11)
            .glass(Capsule(), interactive: true)
            .shadow(color: .black.opacity(0.08), radius: 10, y: 4)
            .padding(.horizontal).padding(.bottom, 6)
        }
        .animation(.snappy, value: query)
    }

    private func row(title: String, sub: String?, badge: AnyView, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                badge
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).foregroundStyle(.primary)
                    if let sub { Text(sub).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                }
                Spacer()
                if selected { Image(systemName: "checkmark").fontWeight(.semibold).foregroundStyle(Color.accentColor) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// 通知の時刻を選ぶ（いくつでも。Web 版の extra.notifies と同じ「何分前」）
struct NotifyPicker: View {
    @Binding var selection: [Int]
    var base: String
    @Environment(AppModel.self) private var model

    static func label(_ m: Int) -> String {
        m == 0 ? "ちょうど" : m == 1440 ? "1日前" : m >= 60 && m % 60 == 0 ? "\(m / 60)時間前" : "\(m)分前"
    }

    var body: some View {
        List {
            Section {
                ForEach(EditorView.notifyChoices, id: \.self) { m in
                    Button {
                        if selection.contains(m) { selection.removeAll { $0 == m } } else { selection.append(m) }
                    } label: {
                        HStack {
                            Text(Self.label(m)).foregroundStyle(.primary)
                            Spacer()
                            if selection.contains(m) { Image(systemName: "checkmark").fontWeight(.semibold).foregroundStyle(Color.accentColor) }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            } footer: {
                Text("\(base)を基準に知らせます。いくつでも選べます。" + (model.notificationsEnabled ? "" : "\n通知は「その他 › 通知」でオンにすると届きます。"))
            }
            if !selection.isEmpty {
                Section { Button("通知なし", role: .destructive) { selection = [] } }
            }
        }
        .navigationTitle("通知")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// 新しい勤務先を入れるアラート（追加したら、その勤務先を選ぶ）
struct NewEmployerAlert: ViewModifier {
    @Binding var isPresented: Bool
    var onAdded: (String) -> Void
    @Environment(AppModel.self) private var model
    @State private var name = ""
    func body(content: Content) -> some View {
        content.alert("新しい勤務先", isPresented: $isPresented) {
            TextField("例：無印良品", text: $name)
            Button("追加") {
                var made: MTEmployer?
                let ok = model.perform { made = try model.repo.saveEmployer(name: name) }
                if ok, let id = made?.id { onAdded(id) }
                name = ""
            }
            Button("キャンセル", role: .cancel) { name = "" }
        }
    }
}

extension String { func ifEmpty(_ s: String) -> String { isEmpty ? s : self } }
