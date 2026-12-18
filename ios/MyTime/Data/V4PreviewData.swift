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
