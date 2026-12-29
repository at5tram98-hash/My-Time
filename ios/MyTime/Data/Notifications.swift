import Foundation
import UserNotifications
import MyTimeCore

/// 端末の通知（予定・出発・タスクの開始・確認・締切）。サーバーは使わず、この iPhone の中だけで予約する。
/// データが変わるたびに、これから7日分を予約し直す（iOS の上限 64 件より少ない 60 件まで）。
@MainActor
enum NotificationScheduler {
    static let prefix = "mytime."
    static let limit = 60

    typealias Plan = NoticeCandidate

    /// アラームを付けたタスクの鳴らす時刻（実行は開始、確認は確認の時刻）
    static func alarmTime(_ t: MTTask) -> EpochMs? {
        guard !t.isDone, !t.isCancelled, !t.isArchived, t.status == .notStarted, t.extra?["alarm"]?.boolValue == true else { return nil }
        return t.kind == .check ? t.checkAt : t.plannedStart
    }

    /// 予約する内容（純粋な計算。テストしやすいよう分けている）
    static func plans(events: [EventOccurrence], tasks: [MTTask], minutesBefore: Int, now: EpochMs, time: DomainTime,
                      calendarKinds: [String: CalendarKind] = [:], employers: [String: String] = [:],
                      policy: NotificationPolicy = NotificationPolicy()) -> [Plan] {
        var out: [Plan] = []
        // 文の決まり（純正のカレンダー・リマインダーにならう）：
        // タイトル＝予定・タスクの名前（句点なし）／小見出し＝いつのことか／本文＝時刻・場所などの短い要約（句点なし）
        func soon(_ m: Int, _ verb: String) -> String { m <= 0 ? "まもなく\(verb)" : m < 60 ? "\(m)分後に\(verb)" : m % 1_440 == 0 ? "\(m / 1_440)日後に\(verb)" : m % 60 == 0 ? "\(m / 60)時間後に\(verb)" : "\(m / 60)時間\(m % 60)分後に\(verb)" }
        func range(_ a: EpochMs, _ b: EpochMs) -> String { "\(time.hm(a))〜\(time.hm(b))" }
        for e in events where !e.event.allDay && !e.isStruck && !e.event.isArchived && e.start > now {
            let ev = e.event
            let kind = calendarKinds[ev.calendarId]
            let room = ev.classInfo?["room"]?.stringValue.flatMap { $0.isEmpty ? nil : compactRoom($0) }
            let place = ev.placeName.flatMap { $0.isEmpty ? nil : $0 }
            let isClass = kind == .class || ev.specType == .class
            let isShift = ev.specType == .shift || (ev.specType == nil && kind == .job)
            // 小テストの前の日の夜（20時）に知らせる
            if let q = ClassQuiz.on(ev, day: e.start, time: time) {
                let eve = time.at(day: time.addDays(e.start, -1), hour: 20)
                if eve > now {
                    let scope = q.scope.map { "範囲 \($0)" }
                    out.append(Plan(id: "quiz:\(e.id)", title: "\(e.title)の小テスト", body: [range(e.start, e.end), scope].compactMap { $0 }.joined(separator: "・"), at: eve, subtitle: "明日の授業で実施", calendarID: ev.calendarId))
                }
            }
            // 予定ごとの「通知」（extra.notifies）。無ければ既定の「5分前」と「ちょうど」
            let own = chosenNoticeLeads(ev.extra)
            // どこで（教室・場所・オンライン）
            let whereText: String? = isClass ? room : place ?? (ev.extra?["meetingUrl"]?.stringValue != nil ? "オンライン" : nil)
            if let trip = Departure.leave(for: e), !policy.mutedKinds.contains(.departure) {
                // 出発：純正の「出発時刻」と同じく、出発のときに知らせる（前もって＋出発ちょうど）
                let leave = trip.at
                var (at, overflow) = leave.subtractingReportingOverflow(EpochMs(minutesBefore) * MINUTE)
                if !overflow {
                    // 前の授業・勤務の途中では鳴らさない（終わるときに知らせる）
                    if let end = trip.previousEnd, at < end { at = min(end, leave) }
                    let lead = Int((leave - at) / MINUTE)
                    let late = trip.late > 0 && !trip.estimated ? "\(trip.late)分遅れそう" : nil
                    let body = ["\(time.hm(e.start))に開始", (trip.chained && !trip.from.isEmpty ? "\(trip.from)から" : "") + "移動\(trip.minutes)分", whereText, late].compactMap { $0 }.joined(separator: "・")
                    out.append(Plan(id: "leave:\(e.id)", title: e.title, body: body,
                                    at: at, subtitle: lead == 0 ? "出発の時刻です" : soon(lead, "出発"), calendarID: ev.calendarId))
                    if lead > 0 {
                        out.append(Plan(id: "leave0:\(e.id)", title: e.title, body: body, at: leave, subtitle: "出発の時刻です", calendarID: ev.calendarId))
                    }
                    // 編集画面は既定の組もそのまま保存する。それと違う組を選んだときだけ、開始を基準にした通知も足す
                    guard let own else { continue }
                    let chosen = Set(own)
                    if chosen == Set([0, minutesBefore]) || chosen == Set([0, 5]) { continue }
                }
            }
            var parts = [range(e.start, e.end)]
            if let w = whereText { parts.append(w) }
            if isShift {
                if let name = ev.employerId.flatMap({ employers[$0] }), !e.title.contains(name) { parts.append(name) }
                if ev.extra?["shiftPending"]?.boolValue == true { parts.append("シフト調整中") }
            }
            if isClass, ClassQuiz.on(ev, day: e.start, time: time) != nil {
                parts.append("小テストあり")
            }
            let what = isShift && !e.title.contains("勤務") ? "\(e.title)の勤務" : e.title
            let leads = own ?? [minutesBefore, 0]
            // 選んだものを全部。いちばん早い1つは今までと同じ ID、残りは分を入れて分ける
            for (i, before) in leads.filter({ $0 > 0 }).enumerated() {
                out.append(Plan(id: (i == 0 ? "event:" : "event-\(before):") + e.id, title: what, body: parts.joined(separator: "・"),
                                at: e.start - EpochMs(before) * MINUTE,
                                subtitle: soon(before, "開始"), calendarID: ev.calendarId))
            }
            // 開始の時刻ちょうど（前もっての通知と2段）
            if leads.contains(0) {
                out.append(Plan(id: "event0:\(e.id)", title: what, body: parts.joined(separator: "・"),
                                at: e.start, subtitle: "開始の時刻です", calendarID: ev.calendarId))
            }
        }
        // アラーム：開始の時刻に、1分おきに3回
        for t in tasks {
            guard let at = alarmTime(t) else { continue }
            for i in 0..<3 {
                out.append(Plan(id: "alarm\(i):\(t.id)", title: t.title,
                                body: i == 0 ? (t.kind == .check ? "確認の時刻です" : "開始の時刻です") : "まだ始めていません",
                                at: at + EpochMs(i) * MINUTE, alarm: true, subtitle: time.hm(at)))
            }
        }
        let byID = Dictionary(tasks.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for reminder in taskStartReminders(tasks, now: now, leadMinutes: min(120, max(0, policy.taskMinutes))) {
            guard let task = byID[reminder.taskID] else { continue }
            let missing = reminder.kind == .missingStart
            let atStart = reminder.kind == .atStart
            let ahead = Int((reminder.scheduledStart - reminder.at) / MINUTE)
            // 自動で始まるものは、押すように言わない。休憩・食事など数えないものは、選んでいなければ前もっての通知も出さない
            if task.isAutoStart {
                if ahead > 0, task.runStyle.clock == .quiet, chosenNoticeLeads(task.extra) == nil { continue }
                let until = task.plannedEnd.map { "\(time.hm($0))まで" } ?? ""
                out.append(Plan(id: reminder.id, title: task.title, body: atStart ? until : range(reminder.scheduledStart, task.plannedEnd ?? reminder.scheduledStart),
                                at: reminder.at, subtitle: atStart ? "\(task.runStyle.doing)に入りました" : soon(ahead, "開始"),
                                calendarID: task.calendarId ?? MTCalendar.selfId))
                continue
            }
            out.append(Plan(id: reminder.id, title: task.title,
                            body: missing ? "開始がまだ記録されていません。今から開始するか、実際に始めた時刻を入力できます。"
                                : atStart ? "開始の時刻です。開始すると作業時間を記録します。"
                                : "\(time.hm(reminder.scheduledStart))に開始予定。開始すると作業時間を記録します。",
                            at: reminder.at, subtitle: missing ? "開始の確認" : atStart ? "開始の時刻です" : soon(ahead, "開始"),
                            calendarID: task.calendarId ?? MTCalendar.selfId))
        }
        // 休憩の終わり（自動で完了するもの）。次の予定があれば添える
        for t in tasks where t.isAutoEnd && !t.isDone && !t.isCancelled && !t.isArchived && (t.specType == .nap || t.specType == .leisure) {
            guard let end = t.plannedEnd, end > now, t.isAutoStart || t.status == .running else { continue }
            let task = tasks.filter { $0.kind == .do && !$0.isDone && !$0.isCancelled && $0.id != t.id }.compactMap { n in n.plannedStart.map { (at: $0, title: n.title) } }
            let event = events.filter { !$0.event.allDay && !$0.isStruck }.map { (at: $0.start, title: $0.title) }
            let next = (task + event).filter { $0.at >= end && $0.at < end + 3 * HOUR }.min { $0.at < $1.at }
            out.append(Plan(id: "restend:\(t.id)", title: "\(t.title)は終わりです", body: next.map { "次は\(time.hm($0.at)) \($0.title)" } ?? "おつかれさまでした",
                            at: end, subtitle: "", calendarID: t.calendarId ?? MTCalendar.selfId))
        }
        for t in tasks where !t.isDone && !t.isCancelled && !t.isArchived {
            let calendarID = t.calendarId ?? MTCalendar.selfId
            if t.kind == .check, let c = t.checkAt {
                let body = t.notes.isEmpty ? time.hm(c) : t.notes
                // 選んだ通知（無ければ確認の時刻ちょうど。「通知なし」なら知らせない）
                // アラームを付けたときは、ちょうどの分だけアラームに任せる
                for lead in chosenNoticeLeads(t.extra) ?? [0] where lead > 0 || alarmTime(t) == nil {
                    out.append(Plan(id: (lead == 0 ? "check:" : "check-\(lead):") + t.id, title: t.title, body: body,
                                    at: c - EpochMs(lead) * MINUTE, subtitle: lead == 0 ? "確認の時刻です" : soon(lead, "確認"), calendarID: calendarID))
                }
            }
            if let d = t.deadline {
                let minutes = min(24 * 60, max(0, policy.deadlineMinutes))
                let early = d - EpochMs(minutes) * MINUTE
                // 前もっての時刻を過ぎてから作った・直したタスクは、締切の時刻に知らせる（前もって届いたものには重ねない）
                let late = early <= now && t.updatedAt > early
                let subtitle = minutes == 0 || late ? "締切の時刻です" : "締切まであと" + formatDuration(EpochMs(minutes) * MINUTE)
                out.append(Plan(id: "due:\(t.id)", title: t.title, body: "締切 \(time.dayLabel(d)) \(time.hm(d))",
                                at: late ? d : early, subtitle: subtitle, calendarID: calendarID))
            }
        }
        // ここでは切り捨てない（上限は、設定で外す・優先順に並べたあとの1回だけ）
        return out.filter { $0.at > now }.sorted { $0.at < $1.at }
    }

    /// 数え下げの相手：アラームかロックを付けた、まだ始めていないもの
    static func countdownTargets(model: AppModel, events: [EventOccurrence], now: EpochMs) -> [CountdownTarget] {
        let routines = routineTargets(model: model, now: now)
        var out = routines
        for t in model.listTasks {
            guard let at = alarmTime(t) ?? lockTime(t), at > now else { continue }
            // 朝・夜のタスクに付けたアラームは、同じ時刻の朝・夜の数え下げと1つにする
            if t.specType == .morning || t.isAutoNight, routines.contains(where: { $0.at == at }) { continue }
            out.append(CountdownTarget(id: t.id, title: t.title, at: at))
        }
        for o in events where FocusMode.isOn(o.event.extra) && !o.event.allDay && !o.isStruck && o.start > now {
            out.append(CountdownTarget(id: o.id, isEvent: true, title: o.title, at: o.start))
        }
        return out
    }

    /// 朝・夜・持ち物も、アプリを開いているときの数え下げと同じ相手にする。
    /// 夜にアプリを閉じたままでも翌朝に鳴るよう、明日の朝と夜も入れる（ID は開いているときと同じ形）
    private static func routineTargets(model: AppModel, now: EpochMs) -> [CountdownTarget] {
        var out: [CountdownTarget] = []
        for t in model.startTargets(now: now) where t.at > now {
            switch t.kind {
            case .morning, .night, .belongings: out.append(CountdownTarget(id: t.id, title: t.title, at: t.at))
            case .task, .event: break
            }
        }
        let tomorrow = model.time.addDays(model.time.startOfDay(now), 1)
        if !model.morningStarted(on: tomorrow), let s = model.scheduledMorningPlan(on: tomorrow)?.start {
            out.append(CountdownTarget(id: "morning@\(s)", title: "朝", at: s))
        }
        if let s = model.tasks.first(where: { $0.isAutoNight && $0.status == .notStarted && $0.plannedStart.map { model.time.isSameDay($0, tomorrow) } == true })?.plannedStart {
            out.append(CountdownTarget(id: "night@\(s)", title: "夜の準備", at: s))
        }
        return out
    }

    /// ロックだけを付けたタスクの開始の時刻
    static func lockTime(_ t: MTTask) -> EpochMs? {
        guard FocusMode.isOn(t.extra), t.kind == .do, t.status == .notStarted, !t.isDone, !t.isCancelled, !t.isArchived else { return nil }
        return t.plannedStart
    }

    static func requestAuthorization() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])) ?? false
    }

    private static var chain: Task<Void, Never>?
    private static var generation = 0

    static func reschedule(model: AppModel) async {
        // 保存先を開けず空のデータで動いているときは、前に予約した通知を消さない
        guard model.storeFailure == nil else { return }
        generation += 1
        let revision = generation
        let previous = chain
        let next = Task { @MainActor in
            await previous?.value
            guard revision == generation else { return }
            await rescheduleNow(model: model, revision: revision)
        }
        chain = next
        await next.value
        if revision == generation { chain = nil }
        // 予約が済んでから聞く（答えるまでの間も、通知での知らせは予約されている）
        TaskAlarms.askForWakeOnce(model: model)
    }

    private static func rescheduleNow(model: AppModel, revision: Int) async {
        let center = UNUserNotificationCenter.current()
        // チェックポイントは、これから7日分の回（繰り返しを含む）
        let cps = (0..<8).flatMap { model.checkpoints(on: model.time.addDays(model.time.startOfDay(model.now), $0)) }.filter { $0.at > model.now }
        await AlarmService.sync(model: model)
        let pending = await center.pendingNotificationRequests()
        let ownPending = pending.filter { $0.identifier.hasPrefix(prefix) }
        var settings = await center.notificationSettings()
        guard revision == generation else { return }
        // 通知は既定でオン：まだ聞いていなければ一度だけ許可を求める（断られたら二度と聞かない）
        if settings.authorizationStatus == .notDetermined, model.notificationsEnabled,
           !UserDefaults.standard.bool(forKey: "pref.askedNotify") {
            UserDefaults.standard.set(true, forKey: "pref.askedNotify")
            _ = await requestAuthorization()
            settings = await center.notificationSettings()
            guard revision == generation else { return }
        }
        guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else {
            center.removePendingNotificationRequests(withIdentifiers: ownPending.map(\.identifier))
            Diagnostics.setCount("notifications", 0)
            Diagnostics.setCount("notificationsDropped", 0)
            return
        }
        // 終えた・始めたタスクの、もう用のない届いた通知を片づける
        let delivered = await center.deliveredNotifications().map(\.request)
        guard revision == generation else { return }
        let open = Dictionary(model.tasks.filter { !$0.isDone && !$0.isCancelled }.map { ($0.id, $0.status) }, uniquingKeysWith: { a, _ in a })
        let old = delivered.filter { r in
            guard r.identifier.hasPrefix(prefix), let u = (r.content.userInfo["link"] as? String).flatMap(URL.init(string:)), u.host() == "task" else { return false }
            guard let status = open[u.lastPathComponent] else { return true }
            return r.identifier.hasPrefix(prefix + "task-reminder:") && status != .notStarted
        }.map(\.identifier)
        if !old.isEmpty { center.removeDeliveredNotifications(withIdentifiers: old) }
        let now = model.now
        let horizon = model.time.addDays(now, 7)
        let policy = model.notificationPolicy
        let events = model.visibleEvents(from: now, to: horizon)
        // 通知がオフでも、アラームを付けたタスクは鳴らす
        var all = plans(events: events, tasks: model.alertTasks, minutesBefore: model.notifyMinutesBefore, now: now, time: model.time,
                        calendarKinds: Dictionary(model.calendars.map { ($0.id, $0.kind) }, uniquingKeysWith: { a, _ in a }),
                        employers: Dictionary(model.employers.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a }), policy: policy)
        for c in cps {
            let name = c.title.isEmpty ? "チェックポイント" : c.title
            if let n = c.notifyBefore, n > 0 || !c.alarm, c.at - EpochMs(n) * MINUTE > now {
                all.append(Plan(id: "cp:\(c.id)@\(c.at)", title: name, body: c.notes.isEmpty ? model.hm(c.at) : "\(model.hm(c.at))・\(c.notes)", at: c.at - EpochMs(n) * MINUTE, subtitle: n == 0 ? "時刻になりました" : "\(n)分後"))
            }
            // 前もって知らせるときは、時刻ちょうどにももう一度（アラームを付けたときはアラームが鳴る）
            if let n = c.notifyBefore, n > 0, !c.alarm, c.at > now {
                all.append(Plan(id: "cp0:\(c.id)@\(c.at)", title: name, body: c.notes.isEmpty ? model.hm(c.at) : "\(model.hm(c.at))・\(c.notes)", at: c.at, subtitle: "時刻になりました"))
            }
            if c.alarm { all.append(Plan(id: "cpalarm:\(c.id)@\(c.at)", title: name, body: c.notes.isEmpty ? "チェックポイント" : c.notes, at: c.at, alarm: true, subtitle: model.hm(c.at))) }
        }
        // 朝のアラーム：本物のアラーム（AlarmKit）で予約できなかったときだけ、通知で代わりに知らせる
        // （通知はマナーモード・集中モードで鳴らないことがあり、目覚ましと同じではない）
        do {
            let wokeAt = BetaSettings.isEnabled ? nil : model.wakeRule.awakeAt
            for a in model.morning.alarms where a.enabled && !AlarmService.confirmed.contains("morning:\(a.id)") {
                var t = now
                for _ in 0..<7 {
                    guard let at = a.next(after: t, suppressingDay: wokeAt, time: model.time), at <= horizon else { break }
                    t = at
                    all.append(Plan(id: "morning:\(a.id)@\(at)", title: "起床", body: "朝の準備を始める時刻です", at: at, alarm: true, subtitle: model.hm(at), sound: a.sound))
                }
            }
        }
        // 自動の起床：本物のアラームで予約できなかったときだけ、通知で代わりに知らせる
        let wakes = model.autoWakeAlarms
        for w in wakes where !AlarmService.confirmed.contains("wake:\(w.key)") && w.at <= horizon {
            // 1つ目の案内は、実際に鳴らす起床の時刻との差で（補正したときも合う）
            let wake = wakes.first { !$0.first && $0.day == w.day && $0.anchorID == w.anchorID }
            let firstBody = wake.map { "\(model.hm($0.at))が起きる時刻です（あと\(max(0, Int(($0.at - w.at) / MINUTE)))分）" } ?? "もうすぐ起きる時刻です"
            all.append(Plan(id: "morning:wake-\(w.key)", title: "起床", body: w.first ? firstBody : "朝の準備を始める時刻です", at: w.at, alarm: true, subtitle: model.hm(w.at)))
        }
        // 通知の音は1回で終わるので、次に起きる日の本番だけ1分おきにあと3回（アプリを開けば止まる）
        if let w = wakes.filter({ !$0.first && $0.at > now && !AlarmService.confirmed.contains("wake:\($0.key)") }).min(by: { $0.at < $1.at }) {
            for i in 1...3 {
                let at = w.at + EpochMs(i) * MINUTE
                all.append(Plan(id: "morning:wake-\(w.key)-again\(i)", title: "起床", body: "MyTime を開くと止まります", at: at, alarm: true, subtitle: model.hm(at)))
            }
        }
        // 起きたと確かめるまでの、もう一度の知らせ（本物のアラームで予約できなかったとき）
        for w in model.wakeChecks where !AlarmService.confirmed.contains("wake:\(w.key)") {
            all.append(Plan(id: "morning:wake-\(w.key)", title: "起きましたか？", body: "開いて確かめると、今日の残りの知らせを止めます", at: w.at, alarm: true, subtitle: model.hm(w.at)))
        }
        // 今日・明日の朝（計画のある日）について
        for offset in 0...1 {
            let day = model.time.addDays(model.time.startOfDay(now), offset)
            // 決めた時刻（自分で動かした朝のタスクを優先）に従う
            guard let plan = model.scheduledMorningPlan(on: day) else { continue }
            // 持ち物確認アラーム：出発の N 分前に、確認がまだの物があれば鳴らす
            // 出かけない日（自宅・オンライン）には持ち物も出発も知らせない
            if plan.departs && Prefs.bool(Prefs.bringAlarm, true) {
                let ctx = model.belongingsContext(for: plan.leaveAt)
                let left = model.belongingsItems(for: ctx).filter { !$0.done }
                let at = plan.leaveAt - EpochMs(Prefs.int(Prefs.bringAlarmLead, 10)) * MINUTE
                if !left.isEmpty && at > now {
                    all.append(Plan(id: "bring:\(ctx.id)", title: "朝の持ち物", body: "まだ\(left.count)個：" + left.prefix(4).map(\.name).joined(separator: "・"),
                                    at: at, alarm: true, subtitle: plan.leaveLabel(model.hm)))
                }
                // 何段かで知らせる：前の晩（用意しておく）・出発の時刻（最後のひと声）
                if !left.isEmpty && Prefs.bool(Prefs.bringLayers, true) {
                    let eve = model.time.addDays(day, -1) + EpochMs(Prefs.int(Prefs.bringEveHour, 21)) * HOUR
                    if eve > now && eve < at {
                        all.append(Plan(id: "bring-eve:\(ctx.id)", title: "明日の持ち物", body: "\(left.count)個：" + left.prefix(5).map(\.name).joined(separator: "・") + "。今夜のうちに用意しておきましょう",
                                        at: eve, alarm: false, subtitle: plan.leaveLabel(model.hm)))
                    }
                    if plan.leaveAt > now {
                        all.append(Plan(id: "bring-leave:\(ctx.id)", title: "出発の時刻です", body: "持ち物の確認がまだ\(left.count)個：" + left.prefix(3).map(\.name).joined(separator: "・"),
                                        at: plan.leaveAt, alarm: false, subtitle: "持ち物"))
                    }
                }
            }
            // 起きられなかったとき：朝の準備を始める時刻を過ぎても始めていなければ、もう一度知らせる
            // （Device Control でアプリを実際に制限できるときは、その画面で気づけるので出さない）
            if Prefs.bool(Prefs.morningNudge, true) && !(Prefs.bool(FocusMode.morningKey, true) && FocusMode.shared.canShield) {
                let startedToday = model.morningStarted(on: day)
                for (i, after) in [10, 20].enumerated() where !startedToday {
                    let at = plan.start + EpochMs(after) * MINUTE
                    guard at > now, at < plan.leaveAt else { continue }
                    all.append(Plan(id: "mnudge:\(day)-\(i)", title: i == 0 ? "朝の準備がまだです" : "そろそろ急ぎましょう",
                                    body: "\(model.hm(plan.start))に始める予定でした。\(plan.leaveLabel(model.hm))です", at: at, alarm: true, subtitle: "\(after)分過ぎ"))
                }
            }
        }
        // Device Control：開始の時刻に知らせる（AlarmKit で鳴らせるときは出さない）。
        // アプリを制限できない署名のときは、始まったことに気づけるよう10分後にも1回
        for t in FocusMode.shared.targets(model: model, from: now, to: horizon).prefix(6) {
            // 同じタスクの「アラーム」の知らせは、こちらにまとめる（同じ時刻に2つ出さない）
            if case .task(let id) = t.kind { all.removeAll { p in p.at >= t.since && (0..<3).contains { p.id == "alarm\($0):\(id)" } } }
            if case .task(let id) = t.kind { all.removeAll { $0.id == "task-reminder:\(id)@\(t.since).atStart" || $0.id == "task-reminder:\(id)@\(t.since).missingStart" } }
            if case .event(let id) = t.kind { all.removeAll { $0.id == "event0:\(id)" } }
            // 朝は「朝の準備がまだです」の知らせが同じ役目をする（同じ時刻に2つ出さない）
            var nudged = false
            if case .morning = t.kind { nudged = Prefs.bool(Prefs.morningNudge, true) }
            for k in FocusMode.shared.canShield || nudged ? [0] : [0, 10] {
                all.append(Plan(id: "lock:\(t.id)-\(k)", title: t.title, body: "「作業完了」を押すまで集中モードが続きます",
                                at: t.since + EpochMs(k) * MINUTE, alarm: true, subtitle: "集中モードの開始"))
            }
        }
        // 数え下げ：近い4件だけに、3分前・1分前・30秒前の音を付ける（アプリを開いている間は画面と音が代わりをする）
        let counted = countdownTargets(model: model, events: events, now: now)
        let counts = Prefs.countdownPlan.notices(counted, now: now, time: model.time)
        // 朝・夜は、ロックの知らせが無いと0秒に何も鳴らない。数え下げの続きの開始音を付ける
        for t in counted where Prefs.countdownPlan.enabled && (t.id.hasPrefix("morning@") || t.id.hasPrefix("night@")) {
            // 数え下げを付けた近いものだけ（残り30秒を切ってから予約し直しても外さない）
            guard t.at - now <= 30_000 || counts.contains(where: { $0.id == "count30:\(t.id)" }), !all.contains(where: { $0.alarm && $0.at == t.at }) else { continue }
            all.append(Plan(id: "count0:\(t.id)", title: t.title, body: "\(model.hm(t.at))に開始", at: t.at, alarm: true, subtitle: "時間です", sound: CountdownPlan.startSound))
        }
        all += counts
        // アラームの通知は、本物のアラームとして予約できなかったものだけ（二重に鳴らさない）
        func coveredByAlarm(_ p: Plan) -> Bool {
            let c = AlarmService.confirmed
            if p.id.hasPrefix("alarm"), let tid = p.id.split(separator: ":", maxSplits: 1).last,
               let t = model.tasks.first(where: { $0.id == tid }), let at = alarmTime(t) { return c.contains("task:\(t.id)@\(at)") }
            if p.id.hasPrefix("lock:"), p.id.hasSuffix("-0") { return c.contains("focus:" + p.id.dropFirst(5).dropLast(2)) }
            if p.id.hasPrefix("cpalarm:") { return c.contains("cp:" + p.id.dropFirst("cpalarm:".count)) }
            if p.id.hasPrefix("morning:"), let aid = p.id.dropFirst("morning:".count).split(separator: "@").first { return c.contains("morning:\(aid)") }
            return false
        }
        let available = min(limit, max(0, 64 - (pending.count - ownPending.count)))
        let delivery = NoticeCandidate.select(all.filter { !$0.alarm || !coveredByAlarm($0) },
                                              policy: policy, enabled: model.notificationsEnabled,
                                              now: now, through: horizon, limit: available, time: model.time)
        let desired = Set(delivery.chosen.map { prefix + $0.id })
        let existing = Dictionary(ownPending.map { ($0.identifier, $0) }, uniquingKeysWith: { first, _ in first })
        center.removePendingNotificationRequests(withIdentifiers: existing.keys.filter { !desired.contains($0) })
        // 相手の種類（授業・勤務・食事・薬など）で音を分ける
        let kinds = Dictionary(model.calendars.map { ($0.id, $0.kind) }, uniquingKeysWith: { a, _ in a })
        var specs: [String: SpecTypeId] = [:]
        for t in model.tasks { specs[t.id] = t.specType }
        for e in events {
            let kind = kinds[e.event.calendarId]
            specs[e.id] = e.event.specType ?? (kind == .class ? .class : kind == .job ? .shift : nil)
        }
        var okCount = 0
        var failCount = 0
        for plan in delivery.chosen {
            guard revision == generation else { return }
            let identifier = prefix + plan.id
            let content = UNMutableNotificationContent()
            content.title = plan.title
            content.subtitle = plan.subtitle
            content.body = plan.body
            // 0秒：アラームを付けたタスク・ロックの開始は、数え下げの続きの開始音
            let starts = Prefs.countdownPlan.enabled && (plan.id.hasPrefix("alarm0:") || (plan.id.hasPrefix("lock:") && plan.id.hasSuffix("-0")))
            if let name = plan.sound ?? (starts ? CountdownPlan.startSound : nil) {
                content.sound = UNNotificationSound(named: UNNotificationSoundName(name))
            } else {
                // 「設定 › 音」で選んだ音色で、場面ごとの旋律を鳴らす
                let owner = plan.id.split(separator: ":", maxSplits: 1).last.map(String.init) ?? ""
                let spec = specs[owner] ?? specs[owner.split(separator: "@").first.map(String.init) ?? ""]
                content.sound = SoundBox.notificationSound(SoundScene.of(noticeID: plan.id, spec: spec))
            }
            if plan.alarm { content.interruptionLevel = .timeSensitive }
            content.threadIdentifier = "mytime"
            if let link = plan.link() { content.userInfo = ["link": link] }

            let date = model.time.date(plan.at)
            var comps = model.time.calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
            comps.timeZone = model.time.calendar.timeZone
            let calendarTrigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
            let trigger: UNNotificationTrigger
            if let fires = calendarTrigger.nextTriggerDate(), abs(fires.timeIntervalSince(date)) < 1 {
                trigger = calendarTrigger
            } else {
                let interval = date.timeIntervalSinceNow
                guard interval > 0 else { continue }
                trigger = UNTimeIntervalNotificationTrigger(timeInterval: interval, repeats: false)
            }
            if let current = existing[identifier],
               current.content.title == content.title, current.content.subtitle == content.subtitle,
               current.content.body == content.body, current.content.interruptionLevel == content.interruptionLevel,
               current.content.sound == content.sound,
               current.content.userInfo["link"] as? String == content.userInfo["link"] as? String,
               let fires = nextDate(current.trigger), abs(fires.timeIntervalSince(date)) < 1 {
                okCount += 1
                continue
            }
            let request = UNNotificationRequest(identifier: identifier, content: content, trigger: trigger)
            do {
                try await center.add(request)
                okCount += 1
            } catch {
                failCount += 1
                Diagnostics.failure("notification", error, context: "通知の予約")
            }
        }
        let dropped = delivery.dropped
        Diagnostics.setCount("notifications", okCount)
        Diagnostics.setCount("notificationsDropped", dropped)
        if failCount == 0 { Diagnostics.record("notification", ok: true, "通知 \(okCount)件を予約" + (dropped > 0 ? "（iOS の上限のため遠い \(dropped)件はまだ予約していません。アプリを開くたびに近いものから予約し直します）" : "")) }
    }
    static func nextDate(_ trigger: UNNotificationTrigger?) -> Date? {
        if let calendar = trigger as? UNCalendarNotificationTrigger { return calendar.nextTriggerDate() }
        return (trigger as? UNTimeIntervalNotificationTrigger)?.nextTriggerDate()
    }

}
