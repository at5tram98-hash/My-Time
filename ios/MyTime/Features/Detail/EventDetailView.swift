import SwiftUI
import MyTimeCore

/// 予定の詳細。ヘルスケアのように、色つきの小さな見出し・大きな値・短い補足のカードを並べる。
/// 上：名前・日時・今の状態。続いて、いまと次の流れ → 小さなカード（給与・出発・場所など）→ 持ち物・メモ・リンク。
/// まだ入れていない項目は、いちばん下の札から足す。大きな編集の画面は右上の「編集」だけで開く。
struct EventDetailView: View {
    /// 単発は予定 ID、繰り返しの回は `masterId@start`
    var occurrenceId: String
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var confirmDelete = false
    /// カードを押して進む先
    @State private var layer: Layer?
    /// その場で直す小さなシート
    @State private var quick: QuickEditKind?
    @State private var deleted = 0
    /// 削除して閉じるまでの間に見せておく予定（閉じる途中で「見つかりません」に変わらないように）
    @State private var leaving: MTEvent?
    @State private var copyOccurrence: EventOccurrence?
    /// 繰り返しの予定の取り消しで「この回のみ／すべての回」を選ぶ
    @State private var askStrike = false
    @State private var struckTick = 0

    /// この回（予定の展開は、予定が変わったときだけやり直す）
    @State private var found = Found()
    private final class Found { var key = ""; var value: EventOccurrence? }

    private func occurrence(_ ev: MTEvent, start: EpochMs, end: EpochMs) -> EventOccurrence? {
        _ = (model.events, model.calendars)   // 覚えた分を使うときも見張る
        let key = "\(model.dataRevision)|\(ev.id)|\(start)|\(end)"
        if found.key != key {
            found.key = key
            found.value = model.visibleEvents(from: start - 1, to: end + 1, includeStruck: true).first { $0.masterId == ev.id && $0.start == start }
        }
        return found.value
    }

    private enum Layer: Hashable {
        case screen(EventLayerScreen.Kind)
        case subSchedule
        case pay
        case belongings(occurrenceId: String, key: String)
    }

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
                let struck = isStruck(ev, parsed)
                // 詳細スケジュールの「済み」は、繰り返しの予定では回ごと
                let subKey: EpochMs? = ev.recurrence == nil ? nil : parsed?.originalStart ?? ev.start
                List {
                    Section {
                        // 時計に合わせて書き換えるのは見出しだけ（カードは予定が変わったときだけ作り直す）
                        TimelineView(.periodic(from: .now, by: 60)) { ctx in
                            header(displayed, start: start, end: end, now: model.time.ms(ctx.date), tint: struck ? .gray : tint, struck: struck)
                        }
                        .detailRow()
                        cards(ev, displayed: displayed, parsed: parsed, subKey: subKey, start: start, end: end, tint: tint, struck: struck)
                    }
                }
                .listSectionSpacing(.compact)
                .contentMargins(.top, 0, for: .scrollContent)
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
                        Menu {
                            if !struck {
                                if !displayed.allDay && start <= model.now && model.now < end {
                                    Button("実行中の画面", systemImage: "timer") { router.openRunning(occurrenceId: occurrenceId) }
                                }
                                Menu("項目を追加", systemImage: "plus.circle") {
                                    addMenuItems(displayed, occ: occurrence(ev, start: start, end: end), subKey: subKey, ev: ev, timed: !displayed.allDay && end > start)
                                    Button("準備", systemImage: "checklist") { layer = .screen(.prep) }
                                }
                                if !model.isOtherPerson(displayed.calendarId) && start > model.now {
                                    Button("通知", systemImage: "bell") { quick = .notify }
                                }
                                Divider()
                            }
                            Button("複製", systemImage: "plus.square.on.square") { duplicate(displayed, start: start, end: end) }
                            Button("ほかの日へコピー", systemImage: "calendar.badge.plus") {
                                copyOccurrence = model.visibleEvents(from: start - 1, to: end + 1, includeStruck: true).first { $0.id == occurrenceId || $0.masterId == ev.id && $0.start == start }
                            }
                            Menu("コピー", systemImage: "doc.on.doc") {
                                Button("名前をコピー") { UIPasteboard.general.string = displayed.title }
                                Button("日時つきでコピー") { UIPasteboard.general.string = "\(displayed.title) \(model.time.dayLabel(start)) \(model.hm(start))〜\(model.hm(end))" }
                            }
                            ShareLink(item: shareText(displayed, start: start, end: end)) { Label("共有", systemImage: "square.and.arrow.up") }
                            Button("カレンダーで見る", systemImage: "calendar.day.timeline.left") { router.openCalendar(at: start, model: model) }
                            if !struck {
                                Divider()
                                Button("時間をずらす", systemImage: "arrow.left.arrow.right") { router.open(.shift(.event(occurrenceId))) }
                                Button(ev.recurrence == nil ? "タスクに変える" : "この回をタスクに変える", systemImage: "checklist.checked") {
                                    model.convertToTask(occurrenceId: occurrenceId, router: router)
                                }
                            }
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
                .sensoryFeedback(.impact(weight: .light), trigger: struckTick)
                .navigationDestination(item: $layer) { l in
                    switch l {
                    case .screen(let kind): EventLayerScreen(kind: kind, masterId: ev.id, originalStart: parsed?.originalStart, start: start, end: end)
                    case .subSchedule: SubScheduleView(eventId: ev.id, originalStart: subKey, start: start, end: end)
                    case .pay: ShiftPayScreen(eventId: ev.id, start: start, end: end)
                    case .belongings(let id, let key): EventBelongingsScreen(occurrenceId: id, masterId: ev.id, key: key, start: start)
                    }
                }
                .sheet(item: $quick) { kind in
                    QuickEditSheet(kind: kind, target: .event(id: ev.id, originalStart: subKey, start: start, end: end)).environment(model)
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
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(dateText(start, end, allDay: ev.allDay)).font(.subheadline.weight(.medium))
                    if !ev.allDay {
                        Text("\(model.hm(start))〜\(model.hm(end))（\(durationText(end - start))）")
                            .font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                    }
                }
                // 実際の時間は、記録があるときだけ（着いた・始まったのボタンは置かない）
                if !ev.allDay && !struck && !model.isOtherPerson(ev.calendarId) {
                    let o = EventOccurrence(id: occurrenceId, event: ev, start: start, end: end)
                    ActualTimes(occurrence: o, tint: tint, now: now)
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
                    if !struck, !(start <= now && now < end && !SubSchedule.items(of: ev, originalStart: ev.recurrence == nil ? nil : parseOccurrenceId(occurrenceId)?.originalStart).isEmpty), let s = status(start: start, end: end, now: now, allDay: ev.allDay) {
                        Label(s.text, systemImage: s.symbol).labelStyle(CompactLabel())
                            .font(.subheadline.weight(.semibold)).foregroundStyle(s.color)
                            .lineLimit(1).minimumScaleFactor(0.8)
                    }
                }
                // 進行中：どこまで進んだかの帯（開始・終了の時刻を両端に）
                if !struck && !ev.allDay && now >= start && now < end && end > start && SubSchedule.items(of: ev, originalStart: ev.recurrence == nil ? nil : parseOccurrenceId(occurrenceId)?.originalStart).isEmpty {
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
        .padding(.vertical, 10).padding(.horizontal, 8)
        .contentShape(Rectangle())
        .onLongPressGesture {
            if !struck && !ev.allDay && start <= now && now < end {
                router.openRunning(occurrenceId: occurrenceId)
            }
        }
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

    // MARK: カード

    /// あるものだけを並べる。中止した予定は、繰り返しとメモだけ
    @ViewBuilder
    private func cards(_ ev: MTEvent, displayed: MTEvent, parsed: (masterId: String, originalStart: EpochMs)?, subKey: EpochMs?,
                       start: EpochMs, end: EpochMs, tint: Color, struck: Bool) -> some View {
        let _ = model.departureRevision
        let occ = occurrence(ev, start: start, end: end)
        let spec = EventLayerScreen.spec(of: ev)
        let details = EventLayerScreen.specDetails(ev)
        let shift = isShift(ev, model: model)
        let checklist = spec.map { !shift && SpecPanel.hasChecklist($0, details: details) } ?? false
        if !struck {
            if end > model.now, let url = displayed.extra?["meetingUrl"]?.stringValue, let u = URL(string: url) {
                primaryButton("参加する", "video.fill") { openURL(u) }.detailRow()
            }
            // いま・次（詳細スケジュールがあるときだけ）
            if !displayed.allDay && end > start && !SubSchedule.items(of: ev, originalStart: subKey).isEmpty {
                SubFlowCard(event: ev, originalStart: subKey, start: start, end: end, tint: tint, open: { layer = .subSchedule }) { toggleSub($0, ev, subKey) }
                    .detailRow()
            }
        }
        let list = tiles(ev, displayed: displayed, occ: occ, spec: spec, details: details, shift: shift, checklist: checklist, start: start, end: end, struck: struck)
        if !list.isEmpty { DetailTileGrid(tiles: list).detailRow() }
        if !struck {
            if let occ {
                let key = BelongingsList.key(occ)
                let names = BelongingsList.eventItems(displayed, model: model, key: key)
                if !names.isEmpty {
                    DetailBelongingsCard(names: names, checked: BelongingsList.checkedCount(displayed, key: key, at: occ.start, model: model),
                                         open: { layer = .belongings(occurrenceId: occ.id, key: key) }, edit: { quick = .belongings })
                        .detailRow()
                }
            }
        }
        if !displayed.notes.isEmpty { DetailNotesCard(notes: displayed.notes) { quick = .notes }.detailRow() }
        if !struck {
            if !DetailLinksCard.read(displayed.extra).isEmpty { DetailLinksCard(displayed.extra) { quick = .links }.detailRow() }
            if let st = model.studioType(ev.extra?["studio"]?["typeId"]?.stringValue) {
                DetailStudioCard(type: st, rows: studioInfoRows(st, values: ev.extra?["studio"]?["values"]?.objectValue ?? [:], time: model.time, hm: model.hm), progress: nil) {
                    router.open(.editor(EditorSeed(kind: .event, eventId: ev.id)))
                }
                .detailRow()
            }
            // 押して使う一覧がある種類は、進まなくても使えるように
            if let spec, checklist {
                SpecPanel(spec: spec, details: details, start: start, end: end, employerName: nil, task: nil) { d in
                    var e = ev
                    e.extra = withSpecDetails(e.extra, d, type: spec)
                    _ = model.perform(nil, undo: { try model.repo.saveEvent(ev, isNew: false) }) { try model.repo.saveEvent(e, isNew: false) }
                }
            }
        }
    }

    private func tiles(_ ev: MTEvent, displayed: MTEvent, occ: EventOccurrence?, spec: SpecTypeId?, details: [String: JSONValue], shift: Bool, checklist: Bool,
                       start: EpochMs, end: EpochMs, struck: Bool) -> [DetailTile] {
        var out: [DetailTile] = []
        if !struck {
            if shift && !ev.allDay {
                let pay = ShiftPay.summary(displayed, start: start, end: end, model: model)
                out.append(DetailTile(title: "給与", symbol: "yensign.circle.fill", tint: .green, value: pay ?? "時給を決める",
                                      caption: model.employer(displayed.employerId)?.name) { layer = .pay })
            }
            if let occ, !displayed.allDay, start > model.now {
                let decision = Departure.decision(for: occ), leave = decision.leave
                if let caption = DepartureSection.caption(decision) {
                    out.append(DetailTile(title: "出発", symbol: "figure.walk", tint: .orange,
                                          value: leave.map { model.hm($0.at) } ?? (decision.reason == .unknownTime ? "未設定" : "出発なし"),
                                          caption: caption, valueTint: leave.map { $0.late > 0 && !$0.estimated } == true ? .red : nil) { layer = .screen(.departure) })
                }
            }
            if let place = AppleMaps.place(of: displayed) {
                out.append(DetailTile(title: "場所", symbol: "mappin.and.ellipse", tint: .red, value: place.name, caption: place.address) { layer = .screen(.place) })
            }
            if let spec, !shift, !checklist, let def = SPEC_BY_ID[spec], SpecPanel.hasContent(spec, details: details) {
                let quiz = occ.map { Departure.isClass($0.event) && ClassQuiz.on(ev, day: $0.start, time: model.time) != nil } ?? false
                let line = [SpecPanel.headline(spec, details: details, fallback: start, model: model), quiz ? "小テスト" : nil].compactMap { $0 }.joined(separator: "・")
                out.append(DetailTile(title: spec == .class ? "授業" : def.name, symbol: def.symbol, tint: def.tint, value: line.isEmpty ? "見る" : line,
                                      caption: spec == .class ? details["period"]?.stringValue : nil) { layer = .screen(.type) })
            }
            let prep = EventLayerScreen.prepTasks(ev.id, model: model)
            if !prep.isEmpty {
                let done = prep.filter(\.isDone).count
                out.append(DetailTile(title: "準備", symbol: "checklist", tint: .blue, value: done == prep.count ? "すべて完了" : "\(done)/\(prep.count)",
                                      caption: prep.first { !$0.isDone }?.title, valueTint: done == prep.count ? .green : nil) { layer = .screen(.prep) })
            }
            if !model.isOtherPerson(displayed.calendarId) && start > model.now && chosenNoticeLeads(displayed.extra)?.isEmpty == false {
                let n = noticeSummary(displayed.extra, standard: model.notifyMinutesBefore)
                out.append(DetailTile(title: "通知", symbol: "bell.fill", tint: .pink, value: n.value, caption: n.caption) { quick = .notify })
            }
            if !shift, let emp = model.employer(displayed.employerId) {
                out.append(DetailTile(title: "勤務先", symbol: "briefcase.fill", tint: .brown, value: emp.name))
            }
        }
        if let r = ev.recurrence {
            out.append(DetailTile(title: "繰り返し", symbol: "repeat", tint: .purple, value: EventLayerScreen.recurrenceText(r, model: model, until: false),
                                  caption: r.until.map { "\(model.time.dayLabel($0))まで" }) { layer = .screen(.recurrence) })
        }
        if !struck, let source = ev.extra?["timeTree"], !source.isNull {
            let name = source["calendarName"]?.stringValue ?? ""
            out.append(DetailTile(title: "TimeTree", symbol: "leaf.fill", tint: .mint, value: name.isEmpty ? "取り込んだ予定" : name) { layer = .screen(.source) })
        }
        return out
    }

    /// まだ入れていない項目だけ
    private func addMenuItems(_ displayed: MTEvent, occ: EventOccurrence?, subKey: EpochMs?, ev: MTEvent, timed: Bool) -> DetailMenuItems {
        var items: [DetailMenuItems.Item] = []
        if displayed.notes.isEmpty { items.append(.init(title: "メモ", symbol: "note.text") { quick = .notes }) }
        if AppleMaps.place(of: displayed) == nil { items.append(.init(title: "場所", symbol: "mappin.and.ellipse") { quick = .place }) }
        if let occ, BelongingsList.eventItems(displayed, model: model, key: BelongingsList.key(occ)).isEmpty {
            items.append(.init(title: "持ち物", symbol: "bag") { quick = .belongings })
        }
        if timed, SubSchedule.items(of: ev, originalStart: subKey).isEmpty {
            items.append(.init(title: "詳細スケジュール", symbol: "list.bullet") { layer = .subSchedule })
        }
        if DetailLinksCard.read(displayed.extra).isEmpty { items.append(.init(title: "リンク", symbol: "link") { quick = .links }) }
        return DetailMenuItems(items: items)
    }

    /// 詳細スケジュールのタスクを済みにする・戻す
    private func toggleSub(_ item: SubItem, _ ev: MTEvent, _ key: EpochMs?) {
        guard let before = model.repo.event(ev.id) else { return }
        var xs = SubSchedule.items(of: before, originalStart: key)
        guard let i = xs.firstIndex(where: { $0.id == item.id }) else { return }
        xs[i].done.toggle()
        var e = before
        e.extra = SubSchedule.write(xs, to: before, originalStart: key)
        model.perform(nil, undo: { try model.repo.saveEvent(before, isNew: false) }) { try model.repo.saveEvent(e, isNew: false) }
    }
}
