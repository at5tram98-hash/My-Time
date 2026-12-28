import Foundation

// MARK: - 「朝の準備」と「朝の持ち物の確認」を、見た目の上で「朝」1つにまとめる
//
// 保存してあるタスクは消さず、書き換えもしない。一覧・カレンダーに出すときだけ、朝に入る持ち物の確認を朝に含める。
// 朝を消した日・朝の無い日は、持ち物の確認が今まで通り1つのタスクとして出る。

public enum MorningMerge {
    /// 朝1つ分：朝のタスクと、その中で済ませる持ち物の確認
    public struct Unit: Equatable, Sendable {
        public var morningID: String
        /// 朝に含めた持ち物の確認（元のタスクの ID）
        public var belongingsIDs: [String]
        /// 含めた確認の、いちばん遅い終わり（時刻が無ければ nil）
        public var belongingsEnd: EpochMs?
        public init(morningID: String, belongingsIDs: [String], belongingsEnd: EpochMs?) {
            self.morningID = morningID; self.belongingsIDs = belongingsIDs; self.belongingsEnd = belongingsEnd
        }
    }

    /// 朝の始まりより前に置いた確認も、30分までは同じ朝とみなす
    static let before: EpochMs = 30 * MINUTE
    /// 朝の終わりから後ろの幅（出発の時刻が分からないとき）
    static let after: EpochMs = 60 * MINUTE

    /// 朝に含める持ち物の確認を探す。昼から出かける日の確認・ほかの人の確認・いま実行中の確認は含めない
    public static func units(_ tasks: [MTTask], time: DomainTime = .current) -> [Unit] {
        let bags = tasks.filter {
            $0.specType == .belongings && !$0.isArchived && !$0.isCancelled && $0.status != .running && $0.status != .paused
        }
        guard !bags.isEmpty else { return [] }
        let mornings = tasks.filter {
            ($0.specType == .morning || $0.isAutoMorning) && !$0.isArchived && !$0.isCancelled && ($0.plannedStart ?? $0.actualStart) != nil
        }.sorted { ($0.plannedStart ?? $0.actualStart ?? 0, $0.id) < ($1.plannedStart ?? $1.actualStart ?? 0, $1.id) }
        var used = Set<String>()
        return mornings.compactMap { morning in
            let starts = [morning.plannedStart, morning.actualStart].compactMap { $0 }
            guard let start = starts.min() else { return nil }
            let end = max([morning.plannedEnd, morning.actualEnd].compactMap { $0 }.max() ?? start, starts.max() ?? start)
            // 基準の予定が分かれば、その始まりまでが朝
            let limit = max(end + after, morning.extra?["autoMorning"]?["anchorStart"]?.intValue ?? 0)
            let mine = bags.filter { bag in
                guard !used.contains(bag.id), (bag.calendarId ?? MTCalendar.selfId) == (morning.calendarId ?? MTCalendar.selfId) else { return false }
                if let at = bag.checkAt ?? bag.plannedStart ?? bag.actualStart {
                    return at >= start - before && at < limit && time.isSameDay(at, start)
                }
                // 時刻の無い確認は、題名に「朝」とあるときだけ（夜の荷造りなどを朝に隠さない）
                return bag.onDay.map { time.isSameDay($0, start) } == true && bag.title.contains("朝")
            }
            guard !mine.isEmpty else { return nil }
            used.formUnion(mine.map(\.id))
            return Unit(morningID: morning.id, belongingsIDs: mine.map(\.id),
                        belongingsEnd: mine.compactMap { $0.plannedEnd ?? $0.checkAt }.max())
        }
    }

    /// 「朝」の札の終わり：準備の終わりに、持ち物の確認の時間を足す
    public static func shownEnd(plannedEnd: EpochMs, belongingsEnd: EpochMs?, hasBelongings: Bool) -> EpochMs {
        guard hasBelongings else { return plannedEnd }
        return max(plannedEnd + EpochMs(MorningAuto.belongingsMinutes) * MINUTE, belongingsEnd ?? 0)
    }

    /// 札の名前。決まった名前のときだけ「朝」に縮める（自分で付けた名前は残す）
    public static func title(_ title: String) -> String { title == "朝の準備" ? "朝" : title }
}
