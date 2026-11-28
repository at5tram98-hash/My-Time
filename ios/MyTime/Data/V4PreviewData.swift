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
            first.classInfo = .object(["room": "12410".json])
            first.extra = .object(["spec": .object(["type": "class".json, "details": .object([:])]), "color": "#B44DE1".json])
            let notebook = BelongingItem(id: "preview-notebook", name: "ノート")
            try repo.saveEvent(first, isNew: true, belongings: [notebook])
            var second = MTEvent.make(title: "グローバル経済", calendarId: MTCalendar.selfId,
                                      start: now + 90 * MINUTE, end: now + 180 * MINUTE, now: now, id: "preview-class-2")
            second.classInfo = .object(["room": "5201".json])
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
}
#endif
