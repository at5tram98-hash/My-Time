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
    /// 「…」の「準備を追加」で準備の画面へ進む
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
                        if displayed.extra?["meetingUrl"]?.stringValue != nil {
                            Section {
                                actions(ev, displayed: displayed, parsed: parsed, start: start, end: end)
                            }
                            .listRowBackground(Color.clear)
                            .listRowInsets(EdgeInsets())
                        }
                        // ここから下は1行に1つの値だけ。内訳・説明・変更は、押して進んだ先の画面で
                        rows(ev, displayed: displayed, parsed: parsed, start: start, end: end, struck: struckNow)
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
                        moreRows(ev, displayed: displayed, parsed: parsed, start: start, end: end)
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
                            if end > model.now { Button("準備を追加", systemImage: "checklist") { addingPrep = true } }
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
                .navigationDestination(isPresented: $addingPrep) {
                    EventLayerScreen(kind: .prep, masterId: ev.id, originalStart: parsed?.originalStart, start: start, end: end)
                }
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

    // MARK: 1段目の行

    /// 出発・給与・授業・場所・持ち物・準備・繰り返し・メモ：それぞれ1行。あるものだけ出す
    @ViewBuilder
    private func rows(_ ev: MTEvent, displayed: MTEvent, parsed: (masterId: String, originalStart: EpochMs)?, start: EpochMs, end: EpochMs, struck: Bool) -> some View {
        let _ = model.departureRevision
        let occ = model.visibleEvents(from: start - 1, to: end + 1, includeStruck: true).first { $0.masterId == ev.id && $0.start == start }
        let shift = isShift(ev, model: model)
        let spec = EventLayerScreen.spec(of: ev)
        let details = EventLayerScreen.specDetails(ev)
        if !struck {
            // 押して使う一覧がある種類は、進まなくても使えるように
            if let spec, !shift, SpecPanel.hasChecklist(spec, details: details) {
                SpecPanel(spec: spec, details: details, start: start, end: end, employerName: nil, task: nil) { d in
                    var e = ev
                    e.extra = withSpecDetails(e.extra, d, type: spec)
                    _ = model.perform(nil, undo: { try model.repo.saveEvent(ev, isNew: false) }) { try model.repo.saveEvent(e, isNew: false) }
                }
            }
            Section {
                if shift && !ev.allDay {
                    let pay = ShiftPay.summary(displayed, start: start, end: end, model: model)
                    NavigationLink { ShiftPayScreen(eventId: ev.id, start: start, end: end) } label: {
                        LayerRow(title: "給与", symbol: "yensign", tint: .green, value: pay ?? "時給を決める", strong: pay != nil)
                    }
                }
                if let occ, !displayed.allDay {
                    let isClass = Departure.isClass(occ.event)
                    let continues = isClass && Departure.continuesClass(occ)
                    let leave = Departure.leave(for: occ)
                    if continues || leave != nil || isClass {
                        layer(.departure, ev, parsed, start, end) {
                            LayerRow(title: "出発", symbol: "figure.walk", tint: .orange,
                                     value: continues ? "前の授業から続く" : leave.map { model.hm($0.at) } ?? "未設定", strong: !continues && leave != nil)
                        }
                    }
                }
                if let spec, !shift, let def = SPEC_BY_ID[spec], !SpecPanel.hasChecklist(spec, details: details), SpecPanel.hasContent(spec, details: details) {
                    let quiz = occ.map { Departure.isClass($0.event) && ClassQuiz.on(ev, day: $0.start, time: model.time) != nil } ?? false
                    let value = [SpecPanel.headline(spec, details: details, fallback: start, model: model), quiz ? "小テスト" : nil].compactMap { $0 }.joined(separator: "・")
                    layer(.type, ev, parsed, start, end) {
                        LayerRow(title: spec == .class ? "授業" : def.name, symbol: def.symbol, tint: def.tint, value: value.isEmpty ? nil : value, strong: true)
                    }
                }
                if let place = AppleMaps.place(of: displayed) {
                    layer(.place, ev, parsed, start, end) { LayerRow(title: "場所", symbol: "mappin", tint: .red, value: place.name) }
                }
                if let occ {
                    let key = BelongingsList.key(occ)
                    let names = BelongingsList.eventItems(displayed, model: model, key: key)
                    if !names.isEmpty {
                        let checked = BelongingsList.checkedCount(displayed, key: key, model: model)
                        NavigationLink { EventBelongingsScreen(occurrenceId: occ.id, masterId: ev.id, key: key, start: start) } label: {
                            LayerRow(title: "持ち物", symbol: "bag.fill", tint: .brown, value: "\(checked)/\(names.count)", valueTint: checked == names.count ? .green : nil)
                        }
                    }
                }
                let prep = EventLayerScreen.prepTasks(ev.id, model: model)
                if !prep.isEmpty {
                    layer(.prep, ev, parsed, start, end) {
                        LayerRow(title: "準備", symbol: "checklist", tint: .blue, value: "\(prep.filter(\.isDone).count)/\(prep.count)", valueTint: prep.allSatisfy(\.isDone) ? .green : nil)
                    }
                }
            }
        }
    }

    /// 繰り返し・メモ・そのほか（プレビューの下）
    @ViewBuilder
    private func moreRows(_ ev: MTEvent, displayed: MTEvent, parsed: (masterId: String, originalStart: EpochMs)?, start: EpochMs, end: EpochMs) -> some View {
        Section {
            if let r = ev.recurrence {
                layer(.recurrence, ev, parsed, start, end) {
                    LayerRow(title: "繰り返し", symbol: "repeat", tint: .gray, value: EventLayerScreen.recurrenceText(r, model: model, until: false))
                }
            }
            if !displayed.notes.isEmpty {
                layer(.notes, ev, parsed, start, end) {
                    LayerRow(title: "メモ", symbol: "note.text", tint: .indigo,
                             value: displayed.notes.split(whereSeparator: \.isNewline).first.map(String.init))
                }
            }
            if EventLayerScreen.infoCount(displayed, model: model) > 0 {
                layer(.info, ev, parsed, start, end) { LayerRow(title: "そのほか", symbol: "ellipsis", tint: .gray) }
            }
        }
    }

    private func layer(_ kind: EventLayerScreen.Kind, _ ev: MTEvent, _ parsed: (masterId: String, originalStart: EpochMs)?, _ start: EpochMs, _ end: EpochMs, @ViewBuilder label: () -> LayerRow) -> some View {
        NavigationLink {
            EventLayerScreen(kind: kind, masterId: ev.id, originalStart: parsed?.originalStart, start: start, end: end)
        } label: { label() }
    }
}
