import Foundation
import MyTimeCore

/// 「朝の準備」と「朝の持ち物の確認」を、画面では「朝」1つにまとめる。
/// 保存してあるタスクはそのまま（消さない・時刻も変えない）。カレンダー・一覧・候補を作るときだけ、ここの一覧を使う。
struct MorningMergeCache {
    var revision: Int
    /// 朝のタスクの ID → まとめた持ち物
    var units: [String: MorningMerge.Unit]
    var hidden: Set<String>
    /// 表示用のタスク（朝にまとめた持ち物の確認を除いたもの）
    var tasks: [MTTask]
    /// その日に確認する持ち物があるか・もうそろっているか（日の始まりごと）
    var bagDays: [EpochMs: (has: Bool, ready: Bool)] = [:]
    /// まとめ方が持ち物の一覧にもよる（一覧が変わったら描き直す）
    var usesBook = false
}

extension AppModel {
    private var morningMerge: MorningMergeCache {
        _ = (tasks, settings)   // 覚えた分を返すときも見張る（変わったら描き直す）
        if let m = mergeMemo, m.revision == dataRevision {
            if m.usesBook { _ = belongingsCatalog }
            return m
        }
        // タスクの無い朝の実績（タスクを消した・昔の記録）も「朝のある日」に数える
        let ids = Set(tasks.map(\.id))
        let runs = morning.history.filter { $0.finishedAt != nil } + (morning.active.map { [$0] } ?? [])
        let orphans = runs.filter { r in r.taskID.map { !ids.contains($0) } ?? true }.map { r in
            var t = MTTask.make(title: "朝", now: r.startedAt, id: "run:\(r.id)")
            t.plannedStart = r.startedAt; t.plannedEnd = r.finishedAt ?? r.startedAt
            t.extra = .object(["spec": .object(["type": .string("morning"), "details": .object([:])])])
            return t
        }
        let units = MorningMerge.units(tasks + orphans, time: time)
        func cache(_ units: [MorningMerge.Unit]) -> MorningMergeCache {
            let hidden = Set(units.flatMap(\.belongingsIDs))
            return MorningMergeCache(revision: dataRevision,
                                     units: Dictionary(units.map { ($0.morningID, $0) }, uniquingKeysWith: { a, _ in a }),
                                     hidden: hidden, tasks: hidden.isEmpty ? tasks : tasks.filter { !hidden.contains($0.id) })
        }
        var value = cache(units)
        mergeMemo = value
        let book = belongingsBook
        func hasItems(_ source: String) -> Bool { book.links[source]?.contains { book.item($0) != nil } == true }
        // 持ち物が1つも無い日は、朝の中に確認する所が無い。隠すと完了もできなくなるので、今まで通り1つの札で出す
        if !units.isEmpty, !(everydayBring.enabled && hasItems("everyday")) {
            let old = time.addDays(time.startOfDay(now), -31)
            let bags = Dictionary(tasks.filter { value.hidden.contains($0.id) }.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            let kept = units.filter { u in
                if u.belongingsIDs.contains(where: { hasItems("task:\($0)") }) { return true }
                guard let bag = u.belongingsIDs.first.flatMap({ bags[$0] }),
                      let at = bag.checkAt ?? bag.plannedStart ?? bag.onDay ?? bag.actualStart, at >= old else { return true }
                return morningHasBag(on: at)
            }
            if kept.count < units.count {
                let days = mergeMemo?.bagDays ?? [:]
                value = cache(kept)
                value.bagDays = days
            }
            value.usesBook = true
            mergeMemo = value
        }
        return value
    }

    /// カレンダー・一覧に出すタスク（朝の持ち物の確認は「朝」に入れたので含まない）
    var listTasks: [MTTask] { morningMerge.tasks }
    /// 朝にまとめた持ち物の確認の ID
    var mergedBelongingIDs: Set<String> { morningMerge.hidden }

    /// その日の朝にまとめた持ち物の確認（元のタスク）
    func mergedBelongings(on day: EpochMs) -> [MTTask] {
        let hidden = morningMerge.hidden
        guard !hidden.isEmpty else { return [] }
        return tasks.filter { t in
            hidden.contains(t.id) && (t.checkAt ?? t.plannedStart ?? t.onDay ?? t.actualStart).map { time.isSameDay($0, day) } == true
        }
    }

    /// 札に出す名前（「朝の準備」は「朝」。自分で付けた名前はそのまま）
    func shownTitle(_ t: MTTask) -> String { t.specType == .morning ? MorningMerge.title(t.title) : t.title }

    /// 札の終わり。朝は持ち物の確認まで含める（保存してある終わりは変えない）
    func shownEnd(_ t: MTTask) -> EpochMs? {
        guard t.specType == .morning, let end = t.plannedEnd else { return t.plannedEnd }
        return MorningMerge.shownEnd(plannedEnd: end, belongingsEnd: morningMerge.units[t.id]?.belongingsEnd, hasBelongings: morningHasBag(on: end))
    }

    /// その日に朝の中で確認する持ち物があるか
    func morningHasBag(on day: EpochMs) -> Bool { morningBag(on: day).has }

    /// その日の持ち物を、もう全部確認したか（朝を始める前に済ませた分も。もう一度たずねない）
    func morningBagReady(on day: EpochMs) -> Bool { morningBag(on: day).ready }

    /// アラーム・ロックを知らせるタスク（朝にまとめて隠していても、自分で付けたアラームは鳴らす）
    var alertTasks: [MTTask] {
        let hidden = mergedBelongingIDs
        return hidden.isEmpty ? listTasks : listTasks + tasks.filter { hidden.contains($0.id) && ($0.extra?["alarm"]?.boolValue == true || FocusMode.isOn($0.extra)) }
    }

    private func morningBag(on day: EpochMs) -> (has: Bool, ready: Bool) {
        _ = (belongingsCatalog, events)
        let d = time.startOfDay(day)
        let cache = morningMerge
        if let v = cache.bagDays[d] { return v }
        let items = belongingsItems(for: belongingsContext(for: d))
        let v = (has: !items.isEmpty, ready: !items.isEmpty && items.allSatisfy(\.done))
        mergeMemo?.bagDays[d] = v
        return v
    }

    /// 朝で付けた印を、まとめて隠している持ち物のタスクにも写す（あとで朝を消しても、確認した記録が残るように）
    func mirrorToMergedBelongings(_ ids: [String], on: Bool, finishes: Bool, required: [String], context: BelongingsCheckContext) throws {
        guard context.sourceKeys == nil else { return }
        for bag in mergedBelongings(on: context.at) {
            let at = bag.plannedStart ?? bag.checkAt ?? bag.onDay ?? bag.actualStart ?? context.at
            let own = BelongingsCheckContext.task(id: bag.id, day: dayKey(at), at: at, title: bag.title)
            let mine = belongingsSelection(source: "task:\(bag.id)").map(\.id)
            // そのタスクだけの持ち物があればその分、無ければ朝の持ち物の全部を、そのタスクの確認とみなす
            let need = mine.isEmpty ? required : mine
            let touched = finishes ? need : ids.filter(Set(need).contains)
            if !touched.isEmpty { try repo.setBelongingsChecked(touched, on: on, context: own) }
            if finishes, !need.isEmpty { try repo.completeBelongings(context: own, requiredIDs: need) }
        }
    }
}
