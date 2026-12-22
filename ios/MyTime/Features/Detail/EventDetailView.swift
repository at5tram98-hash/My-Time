import SwiftUI
import MyTimeCore

/// 予定のカード（純正「カレンダー」の予定の詳細にならう）。
/// 上：色の帯・名前・日時と長さ・今の状態。続いて：よく使う操作（編集・複製・ずらす・共有）、詳細、メモ。
/// 一番下に赤い「予定を削除」。繰り返し予定は「この回のみ」「すべて」を選べ、削除は取り消せる。
struct EventDetailView: View {
    /// 単発は予定 ID、繰り返しの回は `masterId@start`
    var occurrenceId: String
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var confirmDelete = false
    /// 準備のタスクを書き足す欄
    @State private var prepTitle = ""
    @FocusState private var prepFocused: Bool
    @State private var openBelongings = false
    /// 「…」の「準備を追加」で入力欄を出す
    @State private var addingPrep = false
    @State private var deleted = 0
    /// 削除して閉じるまでの間に見せておく予定（閉じる途中で「見つかりません」に変わらないように）
    @State private var leaving: MTEvent?
    @State private var copyOccurrence: EventOccurrence?
    /// 繰り返しの予定の取り消しで「この回のみ／すべての回」を選ぶ
    @State private var askStrike = false
    @State private var struckTick = 0

    var body: some View {
        let parsed = parseOccurrenceId(occurrenceId)
        let masterId = parsed?.masterId ?? occurrenceId
        NavigationStack {
            if let master = model.events.first(where: { $0.id == masterId }) ?? leaving {
                let ex = parsed.flatMap { p in master.exceptions.first { $0.originalStart == p.originalStart } }
                let displayed = master.applyingOccurrence(ex)
                let ev = master
                let start = ex?.start ?? parsed?.originalStart ?? ev.start
                let end = ex?.end ?? start + (ev.end - ev.start)
                let tint = Color(hex: model.eventColor(displayed))
                TimelineView(.periodic(from: .now, by: 30)) { ctx in
                    let now = model.time.ms(ctx.date)
                    List {
                        Section { header(displayed, start: start, end: end, now: now, tint: isStruck(ev, parsed) ? .gray : tint, struck: isStruck(ev, parsed)) }
                            .listRowBackground(Color.clear)
                            .listRowInsets(EdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 4))
                        // 純正カレンダーと同じ、時刻の目盛りに予定を置いたプレビュー。押すと5分ごとの詳細スケジュール
                        // 取り消した予定は、見出し・操作・基本の情報だけ（プレビュー・場所・持ち物などは出さない）
                        let struckNow = isStruck(ev, parsed)
                        // 詳細スケジュールの「済み」は、繰り返しの予定では回ごと
                        let subKey: EpochMs? = ev.recurrence == nil ? nil : parsed?.originalStart ?? ev.start
                        if !displayed.allDay && end > start && !struckNow {
                            Section {
                                NavigationLink {
                                    SubScheduleView(eventId: ev.id, originalStart: subKey, start: start, end: end)
                                } label: {
                                    EventDayPreview(event: displayed, originalStart: subKey, start: start, end: end, tint: tint, struck: isStruck(ev, parsed))
                                }
                                .buttonStyle(.plain)
                            } footer: {
                                let n = SubSchedule.items(of: ev, originalStart: subKey)
                                if let c = SubSchedule.current(n, minute: Int((now - start) / MINUTE)) {
                                    Text("いま：\(c.title)（\(model.hm(start + EpochMs(c.endMin) * MINUTE))まで）")
                                }
                            }
                        }
                        if displayed.extra?["meetingUrl"]?.stringValue != nil {
                            Section {
                                actions(ev, displayed: displayed, parsed: parsed, start: start, end: end)
                            }
                            .listRowBackground(Color.clear)
                            .listRowInsets(EdgeInsets())
                        }
                        // 出発：いつ・どこから出るか（授業は日ごと・曜日ごとに決める。続く授業は出発しない）
                        if !struckNow, !displayed.allDay,
                           let occ = model.visibleEvents(from: start - 1, to: end + 1).first(where: { $0.masterId == ev.id && $0.start == start }) {
                            let _ = model.departureRevision
                            DepartureSection(occurrence: occ, leave: Departure.leave(for: occ),
                                             continues: Departure.isClass(occ.event) && Departure.continuesClass(occ))
                            // 授業：この回の小テスト
                            if Departure.isClass(occ.event) { ClassQuizSection(occurrence: occ) }
                        }
                        // 勤務：勤務先の条件で給与を計算し、出勤・退勤を記録する
                        if isShift(ev, model: model) {
                            ShiftWorkSection(event: ev, start: start, end: end)
                        }
                        if !struckNow, let spec = ev.specType ?? (ev.classInfo != nil ? .class : nil), SPEC_BY_ID[spec] != nil,
                           !(spec == .shift && model.employer(ev.employerId) != nil) {
                            SpecPanel(spec: spec, details: specDetails(ev), start: start, end: end,
                                      employerName: model.employer(ev.employerId)?.name, task: nil) { d in
                                var e = ev
                                e.extra = withSpecDetails(e.extra, d, type: spec)
                                _ = model.perform(nil, undo: { try model.repo.saveEvent(ev, isNew: false) }) { try model.repo.saveEvent(e, isNew: false) }
                            }
                        }
                        // 場所：Apple マップのプレビューと移動の段取り
                        // 場所・持ち物・メモが2つ以上あれば、横にめくるカード1枚の段にまとめる（縦に長くしない）
                        let occHere = model.visibleEvents(from: start - 1, to: end + 1, includeStruck: true).first(where: { $0.masterId == ev.id && $0.start == start })
                        let placeHere = AppleMaps.place(of: displayed)
                        let bringHere = BelongingsList.eventItems(displayed, model: model, key: occHere.map(BelongingsList.key))
                        let cardCount = [placeHere != nil, !bringHere.isEmpty, !displayed.notes.isEmpty].filter { $0 }.count
                        if !struckNow && cardCount >= 2 {
                            Section {
                                infoCarousel(displayed, start: start, place: placeHere, bring: bringHere, occ: occHere)
                                    .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 0))
                                    .listRowBackground(Color.clear)
                            }
                            if !TravelPlan.legs(displayed.extra).isEmpty {
                                Section { TravelPlanSummary(event: displayed, start: start) } header: { Text("移動の段取り") }
                            }
                            details(displayed, start: start, end: end)
                        } else {
                        if !struckNow { EventMapCard(event: displayed, start: start) }
                        details(displayed, start: start, end: end)
                        // 持ち物：1行（押すと確認の画面）
                        if !struckNow, let occ = model.visibleEvents(from: start - 1, to: end + 1, includeStruck: true).first(where: { $0.masterId == ev.id && $0.start == start }) {
                            let names = BelongingsList.eventItems(displayed, model: model, key: BelongingsList.key(occ))
                            if !names.isEmpty {
                                let k = BelongingsList.key(occ)
                                let checked = BelongingsList.checkedCount(displayed, key: k, model: model)
                                Section {
                                    NavigationLink { EventBelongingsScreen(occurrenceId: occ.id, masterId: ev.id, key: k, start: start) } label: {
                                        HStack(spacing: 12) {
                                            RowIcon(symbol: "bag.fill", tint: .brown)
                                            VStack(alignment: .leading, spacing: 1) {
                                                Text("持ち物")
                                                Text(names.prefix(4).joined(separator: "・") + (names.count > 4 ? "…" : "")).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                            }
                                            Spacer()
                                            Text("\(checked)/\(names.count)").font(.subheadline.weight(.semibold)).monospacedDigit()
                                                .foregroundStyle(checked == names.count ? .green : .secondary)
                                        }
                                    }
                                }
                            }
                        }
                        }
                        if let st = model.studioType(displayed.extra?["studio"]?["typeId"]?.stringValue) {
                            let rows = studioInfoRows(st, values: displayed.extra?["studio"]?["values"]?.objectValue ?? [:], time: model.time, hm: model.hm)
                            if !rows.isEmpty {
                                Section {
                                    ForEach(Array(rows.enumerated()), id: \.offset) { _, r in LabeledContent(r.0, value: r.1) }
                                } header: { Label(st.name, systemImage: IconMap.symbol(st.icon)).foregroundStyle(Color(hex: st.color)) }
                            }
                        }
                        if let source = ev.extra?["timeTree"] {
                            Section("TimeTree") {
                                if let name = source["calendarName"]?.stringValue, !name.isEmpty {
                                    LabeledContent("元のカレンダー", value: name)
                                }
                                let participants = source["participants"]?.arrayValue?.compactMap(\.stringValue) ?? []
                                if !participants.isEmpty {
                                    LabeledContent("参加者", value: participants.joined(separator: "、"))
                                }
                                if let label = source["label"]?["name"]?.stringValue ?? source["label"]?.stringValue {
                                    LabeledContent("ラベル", value: label)
                                }
                            }
                        }
                        // この予定のための準備のタスク（文章で追加などで作ったもの）。押すとそのタスク
                        let prep = model.tasks.filter { $0.sourceEventId == ev.id && !$0.isCancelled }.sorted { (taskAnchor($0) ?? .max) < (taskAnchor($1) ?? .max) }
                        if !prep.isEmpty || addingPrep {
                            Section {
                                ForEach(prep, id: \.id) { t in
                                    Button { router.open(.task(t.id)) } label: {
                                        HStack(spacing: 10) {
                                            Image(systemName: t.isDone ? "checkmark.circle.fill" : "circle").foregroundStyle(t.isDone ? .green : .secondary)
                                            Text(t.title).strikethrough(t.isDone).foregroundStyle(t.isDone ? .secondary : .primary).lineLimit(1)
                                            Spacer()
                                            if let s = t.plannedStart { Text("\(model.time.dayLabel(s)) \(model.hm(s))").font(.caption).foregroundStyle(.secondary).monospacedDigit() }
                                        }
                                    }
                                    // 右へなぞって完了（もう一度なぞると戻す）。開かずに片づけられる
                                    .swipeActions(edge: .leading) {
                                        Button(t.isDone ? "戻す" : "完了", systemImage: t.isDone ? "arrow.uturn.backward" : "checkmark") { togglePrep(t) }
                                            .tint(t.isDone ? .gray : .green)
                                    }
                                }
                                // この予定の準備を書き足す（予定の日のタスクになる。続けて入力できる）
                                if end > model.now && (addingPrep || !prep.isEmpty) {
                                    HStack(spacing: 10) {
                                        Image(systemName: "plus.circle.fill").foregroundStyle(Color.accentColor)
                                        TextField("準備を追加（例：資料を印刷）", text: $prepTitle)
                                            .focused($prepFocused)
                                            .submitLabel(.done)
                                            .onSubmit { addPrep(ev, deadline: start) }
                                    }
                                }
                            } header: {
                                HStack {
                                    Text("準備"); Spacer()
                                    if !prep.isEmpty { Text("\(prep.filter(\.isDone).count)/\(prep.count)").monospacedDigit() }
                                }
                            }
                        }
                        if !displayed.notes.isEmpty && !(cardCount >= 2 && !struckNow) {
                            Section("メモ") { Text(displayed.notes).textSelection(.enabled) }
                        }
                    }
                    .contentMargins(.top, 0, for: .scrollContent)
                }
                .navigationTitle("予定の詳細")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button { dismiss() } label: { Image(systemName: "xmark") }.accessibilityLabel("閉じる")
                    }
                    ToolbarItem(placement: .primaryAction) {
                        Button("編集") { router.open(.editor(EditorSeed(kind: .event, eventId: ev.id))) }
                    }
                    // よく使わない操作は「…」にまとめる（詳細の画面を予定の中身だけにする）
                    ToolbarItem(placement: .primaryAction) {
                        let struck = isStruck(ev, parsed)
                        Menu {
                            Button("複製", systemImage: "plus.square.on.square") { duplicate(displayed, start: start, end: end) }
                            Button("ほかの日へコピー", systemImage: "calendar.badge.plus") {
                                copyOccurrence = model.visibleEvents(from: start - 1, to: end + 1, includeStruck: true).first { $0.id == occurrenceId || $0.masterId == ev.id && $0.start == start }
                            }
                            ShareLink(item: shareText(displayed, start: start, end: end)) { Label("共有", systemImage: "square.and.arrow.up") }
                            Button("カレンダーで見る", systemImage: "calendar.day.timeline.left") { router.openCalendar(at: start, model: model) }
                            if end > model.now { Button("準備を追加", systemImage: "checklist") { addingPrep = true; prepFocused = true } }
                            Divider()
                            Button(struck ? "中止をやめる" : "中止にする", systemImage: struck ? "arrow.uturn.backward" : "strikethrough") {
                                if struck, let f = ev.struckFrom, let p = parsed, p.originalStart == f { setStruckFrom(ev, nil) }
                                else if struck { setStruck(ev, originalStart: ev.isStruckAll ? nil : parsed?.originalStart, false) }
                                else if ev.recurrence != nil && parsed != nil { askStrike = true }
                                else { setStruck(ev, originalStart: nil, true) }
                            }
                            Button(ev.recurrence == nil ? "予定を削除" : "予定を削除…", systemImage: "trash", role: .destructive) { confirmDelete = true }
                        } label: { Image(systemName: "ellipsis") }
                        .accessibilityLabel("その他の操作")
                    }
                }
                .confirmationDialog("繰り返しの予定を中止します", isPresented: $askStrike, titleVisibility: .visible) {
                    Button("この回のみ中止") { setStruck(ev, originalStart: parsed?.originalStart, true) }
                    Button("この回以降を中止") { if let p = parsed { setStruckFrom(ev, p.originalStart) } }
                    Button("すべての回を中止") { setStruck(ev, originalStart: nil, true) }
                    Button("キャンセル", role: .cancel) {}
                } message: { Text("予定を中止にします。削除はせず、灰色にして線を引きます。") }
                // 削除の確認は画面の中央に（吹き出しがずれたり重なったりしない）
                .alert(ev.recurrence == nil ? "この予定を削除しますか？" : "繰り返しの予定を削除します", isPresented: $confirmDelete) {
                    if let p = parsed, ev.recurrence != nil {
                        Button("この回のみ削除", role: .destructive) {
                            let snapshot = ev
                            if model.perform("この回を削除しました", undo: { try model.repo.saveEvent(snapshot, isNew: false) }, { try model.repo.cancelOccurrence(masterId: p.masterId, originalStart: p.originalStart) }) { close() }
                        }
                    }
                    Button(ev.recurrence == nil ? "削除" : "すべての回を削除", role: .destructive) {
                        let snapshot = ev
                        leaving = ev
                        if model.perform("削除しました", undo: { try model.repo.saveEvent(snapshot, isNew: true) }, { try model.repo.deleteEvent(ev.id) }) { close() } else { leaving = nil }
                    }
                    Button("キャンセル", role: .cancel) {}
                } message: {
                    Text("「\(ev.title)」")
                }
                .sensoryFeedback(.warning, trigger: deleted)
            } else {
                ContentUnavailableView("予定が見つかりません", systemImage: "calendar.badge.exclamationmark", description: Text("削除されたか、別の端末で変更された可能性があります。"))
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("閉じる") { dismiss() } } }
            }
        }
        .sheet(item: $copyOccurrence) { o in CopyToDaysSheet(occurrence: o).environment(model) }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(28)
    }

    /// 種類の項目（授業の取り込みで種類がないときは、教室を授業の情報から補う）
    private func specDetails(_ ev: MTEvent) -> [String: JSONValue] {
        var d = ev.extra?["spec"]?["details"]?.objectValue ?? [:]
        if d["room"] == nil, let r = ev.classInfo?["room"] { d["room"] = r }
        return d
    }

    private func close() { deleted += 1; dismiss() }

    // MARK: 見出し

    /// この回が取り消されているか（繰り返しはその回の印、またはすべての回）
    private func isStruck(_ ev: MTEvent, _ parsed: (masterId: String, originalStart: EpochMs)?) -> Bool {
        if ev.isStruckAll { return true }
        guard let p = parsed else { return false }
        if let x = ev.exceptions.last(where: { $0.originalStart == p.originalStart })?.raw["struck"]?.boolValue { return x }
        // 「この回以降を中止」
        if let f = ev.struckFrom, p.originalStart >= f { return true }
        return false
    }

    /// 取り消す・取り消しを戻す（削除はしない。振ると元に戻せる）
    /// 繰り返しの「この回以降を中止」（nil でやめる）
    private func setStruckFrom(_ ev: MTEvent, _ from: EpochMs?) {
        let snapshot = ev
        if model.perform(from != nil ? "この回以降を中止にしました" : "以降の中止を戻しました", undo: { try model.repo.saveEvent(snapshot, isNew: false) }, {
            try model.repo.setStruckFrom(eventId: ev.id, from: from)
        }) { struckTick += 1 }
    }

    private func setStruck(_ ev: MTEvent, originalStart: EpochMs?, _ on: Bool) {
        let snapshot = ev
        if model.perform(on ? "予定を中止にしました" : "中止を戻しました", undo: { try model.repo.saveEvent(snapshot, isNew: false) }, {
            try model.repo.setStruck(eventId: ev.id, originalStart: originalStart, struck: on)
        }) { struckTick += 1 }
    }

    private func header(_ ev: MTEvent, start: EpochMs, end: EpochMs, now: EpochMs, tint: Color, struck: Bool = false) -> some View {
        HStack(alignment: .top, spacing: 12) {
            RoundedRectangle(cornerRadius: 3, style: .continuous).fill(tint).frame(width: 6)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    if ev.specType != nil { SpecBadge(type: ev.specType, isEvent: true, size: 28).grayscale(struck ? 1 : 0).opacity(struck ? 0.6 : 1).popIn(delay: 0.1) }
                    Text(ev.title).font(.title2.weight(.bold)).lineLimit(3)
                        .strikethrough(struck)
                        .foregroundStyle(struck ? .secondary : .primary)
                        // 長押しで名前をコピー
                        .contextMenu {
                            Button("名前をコピー", systemImage: "doc.on.doc") { UIPasteboard.general.string = ev.title }
                            Button("日時つきでコピー", systemImage: "calendar") { UIPasteboard.general.string = "\(ev.title) \(model.time.dayLabel(start)) \(model.hm(start))〜\(model.hm(end))" }
                        }
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(dateText(start, end, allDay: ev.allDay)).font(.subheadline.weight(.medium))
                    if !ev.allDay {
                        Text("\(model.hm(start))〜\(model.hm(end))（\(durationText(end - start))）")
                            .font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                    }
                }
                // 同じ時間の自分の予定・タスク（入力の画面と同じ決まり。中止した予定・ほかの人の予定では出さない）
                if !ev.allDay && !struck && !model.isOtherPerson(ev.calendarId), end > now,
                   let c = ScheduleConflicts.summary(model.conflicts(start: start, end: end, excludingEvent: ev.id), time: model.time) {
                    Label(c, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption.weight(.semibold)).foregroundStyle(.orange).lineLimit(1)
                        .padding(.horizontal, 8).padding(.vertical, 3).background(Capsule().fill(Color.orange.opacity(0.14)))
                }
                if isShiftPending(ev) {
                    Label("調整中のシフト", systemImage: "hourglass").font(.caption.weight(.semibold)).foregroundStyle(.orange)
                        .padding(.horizontal, 8).padding(.vertical, 3).background(Capsule().fill(Color.orange.opacity(0.14)))
                }
                // 人と今の状態を1行に（枠や塗りは付けず、文字だけ）
                HStack(spacing: 10) {
                    // 人は、ほかの人の予定のときだけ（自分の予定に「自分」を出さない）
                    if model.calendars.count > 1 && model.isOtherPerson(ev.calendarId) {
                        PersonLabel(calendar: model.calendar(ev.calendarId), size: 20)
                            .font(.subheadline.weight(.medium))
                            .saturation(struck ? 0 : 1)
                    }
                    if !struck, let s = status(start: start, end: end, now: now, allDay: ev.allDay) {
                        Label(s.text, systemImage: s.symbol).labelStyle(CompactLabel())
                            .font(.subheadline.weight(.semibold)).foregroundStyle(s.color)
                            .lineLimit(1).minimumScaleFactor(0.8)
                    }
                }
                // 進行中：どこまで進んだかの帯（開始・終了の時刻を両端に）
                if !struck && !ev.allDay && now >= start && now < end && end > start {
                    let f = Double(now - start) / Double(end - start)
                    VStack(spacing: 3) {
                        GeometryReader { g in
                            ZStack(alignment: .leading) {
                                Capsule().fill(tint.opacity(0.18))
                                Capsule().fill(tint.gradient).frame(width: max(6, g.size.width * f))
                            }
                        }
                        .frame(height: 6)
                    }
                    .padding(.top, 2)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("進み具合 \(Int(f * 100))パーセント")
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 10).padding(.horizontal, 12)
        .accessibilityElement(children: .combine)
    }

    private func dateText(_ start: EpochMs, _ end: EpochMs, allDay: Bool, relative: Bool = true) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ja_JP")
        f.dateFormat = "M月d日（EEE）"
        // 今日・明日・昨日は言葉を前に添える
        let d0 = model.time.startOfDay(model.now), sd = model.time.startOfDay(start)
        let rel = !relative ? "" : sd == d0 ? "今日・" : sd == model.time.addDays(d0, 1) ? "明日・" : sd == model.time.addDays(d0, -1) ? "昨日・" : ""
        let s = rel + f.string(from: model.time.date(start))
        if allDay {
            let last = end - 1
            return model.time.isSameDay(start, last) ? "\(s) 終日" : "\(s)〜\(f.string(from: model.time.date(last))) 終日"
        }
        return model.time.isSameDay(start, end - 1) ? s : "\(s) 〜 \(f.string(from: model.time.date(end)))"
    }

    private func durationText(_ ms: EpochMs) -> String {
        let m = Int(ms / MINUTE)
        if m < 60 { return "\(m)分" }
        return m % 60 == 0 ? "\(m / 60)時間" : "\(m / 60)時間\(m % 60)分"
    }

    /// 場所・持ち物・メモを横にめくるカードで
    @ViewBuilder
    private func infoCarousel(_ ev: MTEvent, start: EpochMs, place: PlaceValue?, bring: [String], occ: EventOccurrence?) -> some View {
        var kinds: [String] = []
        let _ = { if place != nil { kinds.append("place") }; if !bring.isEmpty { kinds.append("bring") }; if !ev.notes.isEmpty { kinds.append("notes") } }()
        let checked = occ.map { BelongingsList.checkedCount(ev, key: BelongingsList.key($0), model: model) } ?? 0
        CardCarousel(count: kinds.count, height: 150) { i in
            switch kinds[i] {
            case "place":
                CarouselCard(title: "場所", symbol: "mappin.and.ellipse", tint: .red, action: { if let place { Task { await AppleMaps.open(place) } } }) {
                    Text(place?.name ?? "").font(.headline).lineLimit(2)
                    if let o = occ, let leave = o.departureTime, let m = o.departureMinutes {
                        Label("\(model.hm(leave))に出発・移動\(durationLabel(m))", systemImage: "tram.fill")
                            .font(.subheadline).foregroundStyle(.orange).labelStyle(CompactLabel())
                    } else if let a = place?.address, !a.isEmpty {
                        Text(a).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }
                }
            case "bring":
                CarouselCard(title: "持ち物", symbol: "bag.fill", tint: .brown, action: { openBelongings = true }) {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text("\(checked)").font(.title.weight(.bold)).monospacedDigit().contentTransition(.numericText())
                        Text("/ \(bring.count) 確認済み").font(.subheadline).foregroundStyle(.secondary)
                    }
                    Text(bring.prefix(5).joined(separator: "・")).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    ProgressView(value: Double(checked), total: Double(max(1, bring.count))).tint(checked == bring.count ? .green : .brown)
                }
            default:
                CarouselCard(title: "メモ", symbol: "note.text", tint: .yellow) {
                    Text(ev.notes).font(.subheadline).lineLimit(5).textSelection(.enabled)
                }
            }
        }
        .navigationDestination(isPresented: $openBelongings) {
            if let occ { EventBelongingsScreen(occurrenceId: occ.id, masterId: ev.id, key: BelongingsList.key(occ), start: start) }
        }
    }

    private struct Status { var text: String; var symbol: String; var color: Color }

    private func status(start: EpochMs, end: EpochMs, now: EpochMs, allDay: Bool) -> Status? {
        if allDay { return nil }
        if now >= end {
            // 終わってから1日以内なら、どれくらい前か
            let ago = Int((now - end) / MINUTE)
            return Status(text: ago < 24 * 60 ? "\(lateText(max(1, ago)))前に終了" : "終了しました", symbol: "checkmark.circle", color: .secondary)
        }
        if now >= start { return Status(text: "あと\(durationText(end - now))", symbol: "dot.radiowaves.left.and.right", color: .green) }
        let diff = start - now
        if diff < 24 * HOUR { return Status(text: "あと\(durationText(diff))", symbol: "clock", color: .blue) }
        // 1週間以内なら日数で
        let days = Int((model.time.startOfDay(start) - model.time.startOfDay(now)) / DAY)
        if days < 7 { return Status(text: days == 1 ? "明日" : "\(days)日後", symbol: "calendar", color: .blue) }
        return nil
    }

    // MARK: よく使う操作

    /// よく使う操作（編集は右上）。ひとつ目は大きく（参加・マップ）、ほかは同じ形の丸いボタンを横に並べる
    /// 大きな主ボタン（参加・経路）は1行まるごと、ほかの操作はその下に同じ幅のタイル（形の上に名前）。
    /// 横1列に詰めると、主ボタンに幅を取られて右のボタンの文字が切れていた
    private func actions(_ ev: MTEvent, displayed: MTEvent, parsed: (masterId: String, originalStart: EpochMs)?, start: EpochMs, end: EpochMs) -> some View {
        VStack(spacing: 10) {
            if let url = displayed.extra?["meetingUrl"]?.stringValue, let u = URL(string: url) {
                primaryButton("参加する", "video.fill") { openURL(u) }
            }
            // 複製・ほかの日へ・共有・中止は右上の「…」へ（ここに並べると情報が多すぎるため）
        }
        .padding(.vertical, 2)
        .animation(Motion.pop, value: isStruck(ev, parsed))
        .sensoryFeedback(.impact(weight: .light), trigger: struckTick)
    }

    private func secondaryActions(_ ev: MTEvent, displayed: MTEvent, parsed: (masterId: String, originalStart: EpochMs)?, start: EpochMs, end: EpochMs) -> some View {
        HStack(spacing: 8) {
            // 「その他」にしまわず、複製・コピー・共有・取り消すを同じ形のタイルで横に並べる
            Button { duplicate(displayed, start: start, end: end) } label: { roundLabel("複製", "plus.square.on.square") }
                .buttonStyle(PressableStyle())
                .accessibilityHint("すぐ後に同じ予定を作ります")
            Button {
                copyOccurrence = model.visibleEvents(from: start - 1, to: end + 1, includeStruck: true).first { $0.id == occurrenceId || $0.masterId == ev.id && $0.start == start }
            } label: { roundLabel("ほかの日へ", "calendar.badge.plus") }
                .buttonStyle(PressableStyle())
            ShareLink(item: shareText(displayed, start: start, end: end)) { roundLabel("共有", "square.and.arrow.up") }
                .buttonStyle(PressableStyle())
            let struck = isStruck(ev, parsed)
            Button {
                if struck {
                    // 取り消しを戻す：すべての回の取り消しならすべて、その回だけならその回
                    setStruck(ev, originalStart: ev.isStruckAll ? nil : parsed?.originalStart, false)
                } else if ev.recurrence != nil && parsed != nil {
                    askStrike = true
                } else {
                    setStruck(ev, originalStart: nil, true)
                }
            } label: { roundLabel(struck ? "中止をやめる" : "中止", struck ? "arrow.uturn.backward" : "strikethrough", tint: struck ? .accentColor : .red) }
            .buttonStyle(PressableStyle())
            .accessibilityHint(struck ? "中止をやめて元の予定に戻します" : "この予定を中止します。削除せずに灰色にして線を引きます")
            .confirmationDialog("繰り返しの予定を中止します", isPresented: $askStrike, titleVisibility: .visible) {
                Button("この回のみ中止") { setStruck(ev, originalStart: parsed?.originalStart, true) }
                Button("すべての回を中止") { setStruck(ev, originalStart: nil, true) }
                Button("キャンセル", role: .cancel) {}
            } message: { Text("予定を中止にします。削除はせず、灰色にして線を引きます（「中止をやめる」で戻せます）。") }
        }
    }

    private func primaryButton(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.75)
                .foregroundStyle(.white)
                .padding(.horizontal, 16)
                .frame(maxWidth: .infinity, minHeight: 50)
                .background(Color.accentColor.gradient, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(PressableStyle())
        .layoutPriority(1)
    }

    /// 同じ幅のタイル（形の上に名前。文字が大きくても切れずに縮む）
    private func roundLabel(_ title: String, _ symbol: String, tint: Color = .accentColor) -> some View {
        VStack(spacing: 3) {
            Image(systemName: symbol).font(.subheadline.weight(.semibold))
                .frame(width: 30, height: 30)
                .background(Circle().fill(tint.opacity(0.14)))
            Text(title).font(.caption.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 4)
        .frame(maxWidth: .infinity, minHeight: 56)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    /// 準備のタスクを完了にする・戻す（振ると取り消せる）
    private func togglePrep(_ t: MTTask) {
        let snap = t
        if t.isDone {
            model.perform("未完了に戻しました", undo: { try model.repo.saveTask(snap, isNew: false) }) { try model.repo.taskAction(t.id, .undoFinish) }
        } else {
            model.perform("「\(t.title)」を完了しました", undo: { try model.repo.saveTask(snap, isNew: false) }) {
                if t.status == .notStarted { try model.repo.taskAction(t.id, .start) }
                try model.repo.taskAction(t.id, .finish)
            }
        }
    }

    /// 準備のタスクを作る（この予定につながり、予定の日に入る）
    private func addPrep(_ ev: MTEvent, deadline: EpochMs) {
        let title = prepTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        var t = MTTask.make(title: title, now: model.now, id: model.repo.newId())
        t.sourceEventId = ev.id
        // その予定の日に入れる（今日より前にはしない）
        let day = model.time.startOfDay(max(deadline, model.now))
        t.extra = .object(["onDay": .number(Double(day))])
        let id = t.id
        if model.perform("準備を追加しました", undo: { try model.repo.deleteTask(id) }, { try model.repo.saveTask(t, isNew: true) }) {
            prepTitle = ""
            prepFocused = true
        }
    }

    private func duplicate(_ ev: MTEvent, start: EpochMs, end: EpochMs) {
        var copy = MTEvent.make(title: ev.title, calendarId: ev.calendarId, start: end, end: end + (end - start), now: model.now, id: model.repo.newId())
        copy.notes = ev.notes
        // 中止の印・TimeTree の情報・詳細スケジュールの「済み」は引き継がない
        copy.extra = ev.extraForCopy(total: max(1, Int((end - start) / MINUTE)), newId: model.repo.newId)
        copy.employerId = ev.employerId
        // 授業の教室・科目、終わったら隠す設定も引き継ぐ（複製すると授業の情報が消えていた）
        copy.classInfo = ev.classInfo
        copy.hideAfterEnd = ev.hideAfterEnd
        let id = copy.id
        // 複製したら、そのまま複製した方を開く（時刻を直しやすい）
        if model.perform("複製しました（\(model.time.dayLabel(copy.start)) \(model.hm(copy.start))〜）", undo: { try model.repo.deleteEvent(id) }, { try model.repo.saveEvent(copy, isNew: true) }) {
            router.replace(.event(id))
        }
    }

    private func shareText(_ ev: MTEvent, start: EpochMs, end: EpochMs) -> String {
        var s = "\(ev.title)\n\(dateText(start, end, allDay: ev.allDay, relative: false))"
        if !ev.allDay { s += " \(model.hm(start))〜\(model.hm(end))" }
        if let p = ev.placeName, !p.isEmpty { s += "\n場所：\(p)" }
        // オンラインの会議は参加のリンクも
        if let u = ev.extra?["meetingUrl"]?.stringValue, !u.isEmpty { s += "\n参加：\(u)" }
        if !ev.notes.isEmpty { s += "\n\(ev.notes)" }
        return s
    }

    // MARK: 詳細

    @ViewBuilder
    private func details(_ ev: MTEvent, start: EpochMs, end: EpochMs) -> some View {
        Section {
            if let cal = model.calendar(ev.calendarId), model.calendars.count <= 1 {
                LabeledContent("カレンダー") { PersonLabel(calendar: cal, size: 18) }
            }
            if let r = ev.recurrence {
                LabeledContent("繰り返し", value: recurrenceText(r))
                // この後の3回（中止した回は除く）。押すとその回を開く
                let upcoming = model.visibleEvents(from: max(model.now, start + 1), to: model.time.addDays(model.now, 120))
                    .filter { $0.masterId == ev.id && $0.start > start && !$0.isStruck }.prefix(3)
                if !upcoming.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("この後の回").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        ForEach(Array(upcoming)) { o in
                            Button { router.open(.event(o.id)) } label: {
                                HStack {
                                    Text(model.time.dayLabel(o.start)).foregroundStyle(.primary)
                                    Spacer()
                                    Text(ev.allDay ? "終日" : "\(model.hm(o.start))〜\(model.hm(o.end))").foregroundStyle(.secondary).monospacedDigit()
                                }
                                .font(.subheadline)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            if let url = ev.extra?["meetingUrl"]?.stringValue, let u = URL(string: url) {
                Link(destination: u) { LabeledContent("会議") { Label("参加する", systemImage: "video.fill").foregroundStyle(Color.accentColor) } }
            }
            ForEach(Array((ev.extra?["urls"]?.arrayValue ?? []).enumerated()), id: \.offset) { _, l in
                if let s = l["url"]?.stringValue, let u = URL(string: s) {
                    Link(destination: u) {
                        LabeledContent(l["title"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 } ?? "リンク") {
                            Text(u.host() ?? s).foregroundStyle(Color.accentColor).lineLimit(1)
                        }
                    }
                }
            }
            if let n = ev.extra?["notifies"]?.arrayValue, !n.isEmpty {
                LabeledContent("通知", value: n.compactMap { $0.intValue.map { NotifyPicker.label(Int($0)) } }.joined(separator: "・"))
            }
            if ev.specType != .shift, let emp = model.employer(ev.employerId) { LabeledContent("勤務先", value: emp.name) }
            if isShift(ev, model: model) {
                Toggle(isOn: Binding(get: { isShiftPending(ev) }, set: { model.setShiftPending([ev.id], pending: $0) })) {
                    Label("調整中", systemImage: "hourglass")
                }
                .tint(.orange)
            }
        }
    }

    private func recurrenceText(_ r: RecurrenceRule) -> String {
        let unit = r.freq == .daily ? "日" : r.freq == .weekly ? "週" : "か月"
        var s = r.interval == 1 ? "毎\(unit == "か月" ? "月" : unit)" : "\(r.interval)\(unit)ごと"
        if let w = r.byWeekday, !w.isEmpty { s += "（" + w.sorted().map { DomainTime.weekdayJa[$0] }.joined(separator: "・") + "）" }
        if let u = r.until { s += "・\(model.time.dayLabel(u))まで" }
        return s
    }
}
