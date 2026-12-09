import Foundation

/// 見込みと実績を混ぜずに出す朝の終了予測。未入力の工程がある場合は時刻を断定しない。
public struct MorningForecast: Equatable, Sendable {
    public var remainingMs: EpochMs
    public var estimatedFinishAt: EpochMs?
    public var unknownSteps: Int
    public var isPaused: Bool
    public var remainingMinutes: Int { Int((remainingMs + MINUTE - 1) / MINUTE) }
}

public extension MorningRoutine {
    func estimatedDuration(of step: MorningStep) -> EpochMs? {
        if let measured = average(stepId: step.id) { return max(0, measured.ms) }
        return step.plannedMinutes.flatMap { $0 > 0 ? EpochMs(min(1_440, $0)) * MINUTE : nil }
    }

    /// 開始前は開始予定から、実行中は現在時刻から未完了分を足す。
    /// 一時停止中は再開時刻が不明なので残りだけを示す。
    func forecast(run: MorningRun? = nil, now: EpochMs, plannedStart: EpochMs? = nil) -> MorningForecast {
        if let end = run?.finishedAt {
            return MorningForecast(remainingMs: 0, estimatedFinishAt: end, unknownSteps: 0, isPaused: false)
        }
        if run?.cancelledAt != nil {
            return MorningForecast(remainingMs: 0, estimatedFinishAt: nil, unknownSteps: 0, isPaused: false)
        }
        let steps = run?.steps ?? enabledSteps
        let first = max(0, min(run?.index ?? 0, steps.count))
        var remaining: EpochMs = 0
        var unknown = 0
        for index in first..<steps.count {
            guard let duration = estimatedDuration(of: steps[index]) else { unknown += 1; continue }
            let elapsed = index == first ? (run?.stepElapsed(now: now) ?? 0) : 0
            remaining = min(DAY, remaining + max(0, duration - elapsed))
        }
        let paused = run?.isPaused ?? false
        let base = run == nil ? (plannedStart ?? now) : now
        let (end, overflow) = base.addingReportingOverflow(remaining)
        return MorningForecast(remainingMs: remaining,
                               estimatedFinishAt: unknown == 0 && !paused && !overflow ? end : nil,
                               unknownSteps: unknown, isPaused: paused)
    }
}

public enum MorningControl: String, Sendable {
    case pause, resume, back
}
