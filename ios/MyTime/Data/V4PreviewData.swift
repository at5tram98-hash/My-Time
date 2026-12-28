#if DEBUG
import Foundation
import MyTimeCore

/// Explicit, in-memory UI-test fixtures. Never runs for a user's persistent store.
enum V4PreviewData {
    @MainActor
    static func install(in model: AppModel) throws {
        let now = (model.now / MINUTE) * MINUTE
        let repo = model.repo
        try repo.store.transaction {
            var first = MTEvent.make(title: "ドイツ語基礎", calendarId: MTCalendar.selfId,
                                     start: now - 15 * MINUTE, end: now + 75 * MINUTE, now: now, id: "preview-class-1")
            first.classInfo = .object(["room": .string("12410")])
            first.extra = .object(["spec": .object(["type": .string("class"), "details": .object([:])]), "color": .string("#B44DE1")])
            let notebook = BelongingItem(id: "preview-notebook", name: "ノート")
            try repo.saveEvent(first, isNew: true, belongings: [notebook])
            var second = MTEvent.make(title: "グローバル経済", calendarId: MTCalendar.selfId,
                                      start: now + 90 * MINUTE, end: now + 180 * MINUTE, now: now, id: "preview-class-2")
            second.classInfo = .object(["room": .string("5201")])
            second.extra = first.extra
            try repo.saveEvent(second, isNew: true, belongings: [notebook])
            var task = MTTask.make(title: "レポートの見直し", now: now, id: "preview-task")
            task.plannedStart = now - 25 * MINUTE; task.plannedEnd = now - 5 * MINUTE
            task = try applyTaskAction(task, .start, at: now - 21 * MINUTE).task
            task = try applyTaskAction(task, .finish, at: now - MINUTE).task
            try repo.saveTask(task, isNew: true)
            let routine = MorningRoutine(steps: [
                MorningStep(id: "preview-face", name: "洗顔", group: "顔", plannedMinutes: 2),
                MorningStep(id: "preview-hair", name: "髪を整える", group: "髪", plannedMinutes: 3),
                MorningStep(id: "preview-clothes", name: "着替え", group: "準備", plannedMinutes: 2)
            ], bufferMinutes: 3)
            try repo.saveMorningConfiguration(routine)
            repo.updateSettings { settings in settings.theme = "dark"; settings.laneFocus = "main" }
        }
        model.reload()
    }

    /// 今朝の朝の準備：予定（6:00台の朝のタスク）と、実際にした記録（予定より少し遅れて開始）
    @MainActor
    static func installMorningDone(in model: AppModel) throws {
        let now = (model.now / MINUTE) * MINUTE
        let repo = model.repo
        var task = MTTask.make(title: "朝の準備", now: now, id: "preview-morning-task")
        task.extra = .object(["spec": .object(["type": .string("morning"), "details": .object([:])])])
        task.plannedStart = now - 4 * HOUR; task.plannedEnd = now - 3 * HOUR
        try repo.saveTask(task, isNew: true)
        let run = try repo.beginMorning(taskID: task.id, at: now - 3 * HOUR - 30 * MINUTE, time: model.time)
        _ = try repo.completeMorning(runID: run.id, at: now - 2 * HOUR - 45 * MINUTE)
        model.reload()
    }

    @MainActor
    static func installDayPlan(in model: AppModel, stale: Bool) throws {
        let tomorrow = model.time.addDays(model.time.startOfDay(model.now), 1)
        let start = model.time.at(day: tomorrow, hour: 10)
        var task = MTTask.make(title: "下書きの確認課題", now: model.now, id: "preview-day-draft-task")
        task.estimateMinutes = 25
        if stale {
            task.plannedStart = start + HOUR
            task.plannedEnd = start + 2 * HOUR
        }
        try model.repo.saveTask(task, isNew: true)
        if stale {
            let plan = DayPlan(items: [
                PlanItem(id: "preview-day-draft-event", kind: .event, title: "承認前の予定", start: start - HOUR, end: start),
                PlanItem(id: "preview-day-draft-link", kind: .task, title: task.title, start: start, end: start + 25 * MINUTE, refId: task.id),
            ])
            model.saveDayPlan(tomorrow, plan)
        } else {
            model.reload()
        }
    }

    /// ふつうの予定だけ（授業・バイトなし）：10分後から1時間の「友だちとランチ」と、そのあとのオンラインの打ち合わせ
    @MainActor
    static func installLiveEvent(in model: AppModel) throws {
        let now = (model.now / MINUTE) * MINUTE
        var event = MTEvent.make(title: "友だちとランチ", calendarId: MTCalendar.selfId,
                                 start: now + 10 * MINUTE, end: now + 70 * MINUTE, now: now, id: "preview-live-event")
        event.extra = .object(["place": .object(["name": .string("四条河原町")])])
        try model.repo.saveEvent(event, isNew: true)
        // ランチのあとのオンラインの打ち合わせ（島の「次：」と「参加」）
        var meeting = MTEvent.make(title: "ゼミの打ち合わせ", calendarId: MTCalendar.selfId,
                                   start: now + 90 * MINUTE, end: now + 120 * MINUTE, now: now, id: "preview-live-meeting")
        meeting.extra = .object(["meetingUrl": .string("https://example.com/meet")])
        try model.repo.saveEvent(meeting, isNew: true)
        model.reload()
    }

    /// 移動中：22分前に家を出て、18分後に始まる予定へバスで向かっている。そのあとに2つ
    @MainActor
    static func installTrip(in model: AppModel) throws {
        let now = model.now, start = (now / MINUTE) * MINUTE + 18 * MINUTE
        func add(_ id: String, _ title: String, _ a: EpochMs, _ b: EpochMs, _ x: [String: JSONValue]) throws {
            var e = MTEvent.make(title: title, calendarId: MTCalendar.selfId, start: a, end: b, now: now, id: id)
            e.extra = .object(x); try model.repo.saveEvent(e, isNew: true)
        }
        let legs = [TravelLeg(id: "l1", mode: .walk, from: "自宅", to: "北大路駅前", departMin: -40, arriveMin: -32),
                    TravelLeg(id: "l2", mode: .bus, from: "北大路駅前", to: "図書館前", line: "204", departMin: -30, arriveMin: -6),
                    TravelLeg(id: "l3", mode: .walk, from: "図書館前", to: "中央図書館", departMin: -6, arriveMin: 0)]
        let base = TravelPlan.write(legs, into: .object(["place": .object(["name": .string("中央図書館")]), "color": .string("#0A84FF")])).objectValue ?? [:]
        try add("trip-1", "読書会", start, start + 45 * MINUTE, base)
        try add("trip-2", "写真展を見る", start + 90 * MINUTE, start + 150 * MINUTE, ["color": .string("#FF375F")])
        try add("trip-3", "友だちと電話", start + 170 * MINUTE, start + 200 * MINUTE, ["color": .string("#34C759")])
        model.reload()
    }

    /// いまを中心にした1日（10.6）：遅れて始めたタスク → 食事 → 授業 → いま（種類を選ぶ）→ 移動 → 予定 → タスク
    @MainActor
    static func installLiveDay(in model: AppModel, scene: String) throws {
        let now = model.now, base = now / MINUTE * MINUTE, repo = model.repo
        func extra(_ type: String?, _ color: String, _ more: [String: JSONValue] = [:]) -> JSONValue {
            var x = more; x["color"] = .string(color)
            if let type { x["spec"] = .object(["type": .string(type), "details": .object([:])]) }
            return .object(x)
        }
        func task(_ id: String, _ title: String, _ type: String?, _ color: String, _ a: Int, _ b: Int) -> MTTask {
            var t = MTTask.make(title: title, now: now - DAY, id: "day-" + id)
            t.plannedStart = base + EpochMs(a) * MINUTE; t.plannedEnd = base + EpochMs(b) * MINUTE; t.extra = extra(type, color)
            if let type = type.flatMap(SpecTypeId.init) { t.icon = model.specSymbol(type) }
            return t
        }
        func event(_ id: String, _ title: String, _ type: String?, _ color: String, _ a: Int, _ b: Int, _ more: [String: JSONValue] = [:]) throws {
            var e = MTEvent.make(title: title, calendarId: MTCalendar.selfId, start: base + EpochMs(a) * MINUTE, end: base + EpochMs(b) * MINUTE, now: now, id: "day-" + id)
            e.extra = extra(type, color, more); try repo.saveEvent(e, isNew: true)
        }
        var late = task("late", "統計のレポート", "report", "#5E5CE6", -270, -210)
        late = try applyTaskAction(late, .start, at: base - 245 * MINUTE).task
        late = try applyTaskAction(late, .finish, at: base - 178 * MINUTE).task
        try repo.saveTask(late, isNew: true)
        try repo.saveTask(task("lunch", "昼食", "lunch", "#FF9F0A", -170, -130), isNew: true)
        try event("class", "グローバル経済", "class", "#0A84FF", -110, -20)
        // いま。移動は、出発した直後の予定として置く
        let type = SpecTypeId(rawValue: scene)
        let legs = [TravelLeg(id: "l1", mode: .walk, from: "自宅", to: "北大路駅", departMin: -40, arriveMin: -32),
                    TravelLeg(id: "l2", mode: .train, from: "北大路駅", to: "四条駅", line: "烏丸線", departMin: -30, arriveMin: -8),
                    TravelLeg(id: "l3", mode: .walk, from: "四条駅", to: "四条のカフェ", departMin: -6, arriveMin: 0)]
        let trip = TravelPlan.write(legs, into: .object(["place": .object(["name": .string("四条のカフェ")])])).objectValue ?? [:]
        let ahead = scene == "moving" ? 24 : 95
        if let type, SPEC_BY_ID[type]?.isEvent == true { try event("now", SPEC_BY_ID[type]?.name ?? "予定", scene, "#BF5AF2", -10, 32) }
        else if let type {
            var t = task("now", type == .nap ? "休憩" : SPEC_BY_ID[type]?.name ?? "タスク", scene, "#30D158", -10, 32)
            if !t.isAutoStart { t = try applyTaskAction(t, .start, at: base - 10 * MINUTE).task }
            try repo.saveTask(t, isNew: true)
        }
        try event("meet", "ゼミの打ち合わせ", "meeting", "#FF375F", ahead, ahead + 60, trip)
        var pill = MTTask.make(title: "薬", kind: .check, now: now, id: "day-pill")
        pill.checkAt = base + EpochMs(ahead + 10) * MINUTE; pill.extra = extra("medicine", "#FF453A")
        try repo.saveTask(pill, isNew: true)
        try repo.saveTask(task("draft", "発表の下書き", "presentation", "#5E5CE6", ahead + 75, ahead + 135), isNew: true)
        model.reload()
    }

    /// 集中モード（Device Control）：3分前に始まる予定だったタスク
    @MainActor
    static func installFocus(in model: AppModel, soon: Bool = false) throws {
        let start = (model.now / MINUTE) * MINUTE + (soon ? 2 : -3) * MINUTE
        var task = MTTask.make(title: "ゼミの発表資料を仕上げる", now: model.now, id: "focus-test")
        task.plannedStart = start; task.plannedEnd = start + 50 * MINUTE
        task.extra = .object(["lockPhone": .bool(true)])
        try model.repo.saveTask(task, isNew: true)
        model.reload()
    }

    /// 予定の多い1か月：色・重なり・終日・日をまたぐ予定・繰り返し・長い題名・いろいろな状態のタスク（見た目の確認用）
    @MainActor
    static func installBusy(in model: AppModel) throws {
        let now = model.now, repo = model.repo, today = model.time.startOfDay(now)
        func day(_ d: Int) -> EpochMs { model.time.addDays(today, d) }
        func at(_ d: Int, _ h: Double) -> EpochMs { day(d) + EpochMs(h * Double(HOUR)) }
        func add(_ id: String, _ title: String, _ d: Int, _ from: Double, _ to: Double, _ color: String, spec: String? = nil, place: String? = nil, room: String? = nil, allDay: Bool = false, weekly: Bool = false) throws {
            var e = MTEvent.make(title: title, calendarId: MTCalendar.selfId, start: at(d, from), end: at(d, to), now: now, id: "busy-" + id)
            var x: [String: JSONValue] = ["color": .string(color)]
            if let spec { x["spec"] = .object(["type": .string(spec), "details": .object([:])]) }
            if allDay { x["allDay"] = .bool(true) }
            if let place { x["place"] = .object(["name": .string(place)]) }
            e.extra = .object(x)
            if let room { e.classInfo = .object(["room": .string(room)]) }
            if weekly { e.recurrence = .init(freq: .weekly) }
            try repo.saveEvent(e, isNew: true)
        }
        try repo.store.transaction {
            for d in [-7, 0] {
                try add("c1\(d)", "マクロ経済学", d - 1, 10.75, 12.25, "#B44DE1", spec: "class", room: "5406")
                try add("c2\(d)", "企業経済論Ｂ", d - 1, 13.25, 14.75, "#0A84FF", spec: "class", room: "6301")
            }
            try add("c3", "経済数学Ｂ", 0, 10.75, 12.25, "#34C759", spec: "class", room: "6301", weekly: true)
            try add("lunch", "友だちとランチ", 0, 12.5, 13.5, "#FFCC00", place: "四条河原町")
            try add("over", "ゼミのグループ発表の打ち合わせ（オンライン）", 0, 13, 14.5, "#FF9F0A")
            try add("dent", "歯医者", 0, 13.25, 14, "#FF453A", place: "北大路")
            try add("shift", "GU 勤務", 0, 18.5, 22, "#FF9F0A", spec: "shift", place: "イオン京都洛南")
            try add("late", "夜行バスで東京へ", 2, 23, 31, "#5E5CE6", place: "京都駅八条口")
            try add("all1", "冬休み", 1, 0, 24 * 5, "#64D2FF", allDay: true)
            try add("all2", "母の誕生日", 0, 0, 24, "#FF375F", allDay: true)
            try add("present", "発表・登壇", 1, 9, 10, "#FFCC00")
            try add("short", "電話", 1, 11, 11.25, "#AC8E68")
            try add("yest", "映画を見る", -1, 18, 20.5, "#FF375F", place: "MOVIX京都")
            for d in [3, 6, 9, 12, 15] { try add("m\(d)", ["買い物", "美容院", "自動車学校", "飲み会", "面談"][d / 3 - 1], d, 15, 17, ["#34C759", "#FF375F", "#0A84FF", "#FF9F0A", "#B44DE1"][d / 3 - 1]) }
            func task(_ id: String, _ title: String, start: EpochMs?, minutes: Int = 60, due: EpochMs? = nil, _ actions: [TaskAction] = []) throws {
                var t = MTTask.make(title: title, now: now, id: "busy-t-" + id)
                t.plannedStart = start; t.plannedEnd = start.map { $0 + EpochMs(minutes) * MINUTE }; t.assignment = due.map { .object(["deadline": .number(Double($0))]) }; t.estimateMinutes = minutes
                for (i, a) in actions.enumerated() { t = try applyTaskAction(t, a, at: now - EpochMs(20 - i * 5) * MINUTE).task }
                try repo.saveTask(t, isNew: true)
            }
            try task("run", "統計のレポートを書く", start: now - 20 * MINUTE, [.start])
            try task("late", "図書館の本を返す", start: at(-1, 16), minutes: 30, due: at(-1, 20))
            try task("due", "ドイツ語の課題を提出する", start: at(0, 16), due: at(0, 23))
            try task("long", "海外研修の申込書を書いて、保護者のサインをもらい、学生課へ出す", start: at(0, 17), minutes: 45)
            try task("none", "引っ越しの見積もりを比べる", start: nil)
            var prep = MTTask.make(title: "制服を洗う", now: now, id: "busy-t-prep")
            prep.sourceEventId = "busy-shift"; prep.extra = .object(["onDay": .number(Double(today))])
            try repo.saveTask(prep, isNew: true)
        }
        // 勤務先（時給・往復の交通費・深夜の割増）と、その勤務
        let gu = try repo.saveEmployer(name: "GU", id: "busy-gu")
        var pay = PayProfile()
        pay.hourlyWage = 1300; pay.transportMode = .roundTrip; pay.transportAmount = 240
        pay.breakRules = [BreakRule(id: "r1", overMinutes: 360, breakMinutes: 45)]
        pay.premiums = [PremiumRule(id: "p1", kind: .night, rate: 0.25)]
        try repo.updateEmployer(gu.id, name: "GU", pay: pay, belongings: [BelongingItem(id: "b1", name: "名札"), BelongingItem(id: "b2", name: "制服")])
        for (i, d) in [-14, -12, -9, -7, -5, -2, 0, 4, 7].enumerated() {
            var e = d == 0 ? try repo.event("busy-shift")! : MTEvent.make(title: "GU 勤務", calendarId: MTCalendar.selfId, start: at(d, 18), end: at(d, 22.5), now: now, id: "busy-gu\(i)")
            e.employerId = gu.id
            e.extra = (e.extra ?? .object([:])).merging(.object(["spec": .object(["type": .string("shift"), "details": .object([:])]), "color": .string("#FF9F0A")]))
            if d == 0 { e.notes = "レジ担当。閉店作業のあと、裏口から出る。\n鍵は店長へ返す。" }
            try repo.saveEvent(e, isNew: d != 0)
        }
        model.reload()
    }

    @MainActor
    static func installBeta(in model: AppModel) throws {
        let tomorrow = model.time.addDays(model.time.startOfDay(model.now), 1)
        let start = model.time.at(day: tomorrow, hour: 9)
        let employer = try model.repo.saveEmployer(name: "テスト勤務先", id: "beta-test-employer")
        var event = MTEvent.make(title: "翌朝の勤務", calendarId: MTCalendar.selfId,
                                 start: start, end: start + 4 * HOUR, now: model.now, id: "beta-test-shift")
        event.employerId = employer.id
        event.extra = .object(["spec": .object(["type": .string("shift"), "details": .object([:])])])
        try model.repo.saveEvent(event, isNew: true)
        model.updateSettings { $0.theme = "light" }
        model.reload()
    }
}
#endif
