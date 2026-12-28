import SwiftUI
import MyTimeCore

// 種別ごとの始まり方・終わり方（自動・自分で）と、実際の時間（10.6）

extension SpecSettings {
    /// 設定で変えていなければ、種類の決まり
    func startsItself(_ type: SpecTypeId) -> Bool { autoStart ?? RunStyle.of(type).autoStart }
    func endsItself(_ type: SpecTypeId) -> Bool { autoEnd ?? RunStyle.of(type).autoEnd }
}

@MainActor
extension AppModel {
    /// 自動で始まる・終わるタスクを、いまの時刻に合わせる。
    /// 画面を開くのは、残りや経過を見るものだけ（休憩・食事などは、何も出さずに始まって終わる）。その最初のタスクの ID を返す
    @discardableResult
    func autoStartDueTasks() -> String? {
        let now = self.now
        // ほとんどの回は何も無いので、保存の前に見分ける
        let due = tasks.contains { t in
            guard t.kind == .do, !t.isDone, !t.isCancelled, !t.isArchived, let s = t.plannedStart, s <= now else { return false }
            let end = t.plannedEnd ?? s + HOUR
            if t.status == .notStarted { return t.isAutoStart && (end > now || (t.isAutoEnd && end > now - 2 * DAY)) }
            return t.status == .running && t.isAutoEnd && end <= now
        }
        guard due else { return nil }
        var run = Repository.AutoRun()
        guard perform(nil, { run = try repo.autoRunTasks(now: now) }) else { return nil }
        guard let t = run.started.lazy.compactMap({ id in self.tasks.first { $0.id == id } }).first(where: { $0.runStyle.clock != .quiet }) else { return nil }
        toast = Toast(text: "「\(t.title)」を自動で開始しました", undo: nil)
        return t.id
    }

    // MARK: 予定の実際の時間

    /// いま始まった（終わりは、予定の長さのまま後ろへずれる）
    func eventBegan(_ o: EventOccurrence) {
        setActual(o, EventActual(start: now / MINUTE * MINUTE), "\(hm(now))に始まりました")
    }
    /// いま終わった
    func eventEnded(_ o: EventOccurrence) {
        let start = o.event.actual(originalStart: o.originalStart)?.start
        let end = now / MINUTE * MINUTE
        guard end > (start ?? o.start) else { return }
        setActual(o, EventActual(start: start, end: end), "\(hm(now))に終わりました")
    }
    /// 予定の時刻に戻す
    func eventAsPlanned(_ o: EventOccurrence) { setActual(o, nil, "予定の時刻に戻しました") }

    private func setActual(_ o: EventOccurrence, _ value: EventActual?, _ message: String) {
        let before = repo.event(o.masterId)?.actual(originalStart: o.originalStart)
        perform(message, undo: { try self.repo.setEventActual(masterId: o.masterId, originalStart: o.originalStart, before) }) {
            try repo.setEventActual(masterId: o.masterId, originalStart: o.originalStart, value)
        }
    }
}

/// 予定の実際の時間。遅れて始まった・早く終わったときに押す（詳細の見出しの下）
struct ActualTimes: View {
    var occurrence: EventOccurrence
    var tint: Color
    var now: EpochMs
    @Environment(AppModel.self) private var model

    var body: some View {
        let o = occurrence, a = o.event.actual(originalStart: o.originalStart), span = shownSpan(o, now: now)
        let near = now > o.start - 2 * HOUR && now < o.start + 12 * HOUR
        if a != nil || (near && (now < o.end || o.event.isManualRun)) {
            VStack(alignment: .leading, spacing: 8) {
                if a != nil {
                    Text("実際 \(model.hm(span.start))〜\(a?.end == nil ? "" : model.hm(span.end))").font(.subheadline.weight(.semibold)).foregroundStyle(tint).monospacedDigit()
                }
                HStack(spacing: 8) {
                    if near, a?.start == nil, a?.end == nil { button(o.event.runStyle.begin, "play.fill") { model.eventBegan(o) } }
                    if near, a?.end == nil, now > span.start + MINUTE { button(o.event.runStyle.finish, "stop.fill") { model.eventEnded(o) } }
                    if a != nil { button("予定に戻す", "arrow.uturn.backward") { model.eventAsPlanned(o) } }
                }
            }
            .padding(.top, 2)
        }
    }

    private func button(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button { withAnimation(Motion.pop) { action() } } label: {
            Label(title, systemImage: symbol).labelStyle(CompactLabel()).font(.subheadline.weight(.semibold))
                .padding(.horizontal, 12).frame(minHeight: 36)
                .background(tint.opacity(0.14), in: Capsule()).contentShape(Capsule())
        }
        .buttonStyle(PressableStyle())
    }
}
