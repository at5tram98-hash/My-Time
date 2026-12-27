import Foundation

// MARK: - 開始前の数え下げ（3分前から段階を上げて、0秒で開始を知らせる）
//
// アプリを開いている間は、画面と音がこの決まりを1秒ごとに読む。閉じている間は、同じ音の通知を前もって予約する。

public enum CountdownStage: Int, Comparable, Sendable {
    /// 何も出さない・3分前から（小さく）・1分前から（大きく）・10秒前から（強く）・開始
    case idle, early, minute, final, start
    public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
}

/// 数え下げの相手（タスクか、開始を知らせる予定）
public struct CountdownTarget: Equatable, Sendable {
    public var id: String
    public var isEvent: Bool
    public var title: String
    public var at: EpochMs
    public init(id: String, isEvent: Bool = false, title: String, at: EpochMs) {
        self.id = id; self.isEvent = isEvent; self.title = title; self.at = at
    }
}

public struct CountdownPlan: Equatable, Sendable {
    public var enabled: Bool
    /// 何秒前から始めるか（180 か 60）
    public var fromSeconds: Int

    public init(enabled: Bool = true, fromSeconds: Int = 180) {
        self.enabled = enabled
        self.fromSeconds = fromSeconds >= 180 ? 180 : 60
    }

    public static let earlySound = "mt_pre3.caf"
    public static let minuteSound = "mt_count60.caf"
    public static let finalSound = "mt_count30.caf"
    public static let startSound = "mt_start.caf"
    /// 音を作り直したら増やす（予約済みのアラームを新しい音で予約し直す）
    public static let soundVersion = 1

    /// 開始を過ぎても「時間です」を出しておく秒
    public static let startHold = 5
    /// 閉じているときの通知は、近いものからこの件数まで（1件につき3通）
    public static let noticeTargets = 4

    /// 残りの秒（四捨五入。1秒の刻みと音の拍がずれないように）
    public static func seconds(until at: EpochMs, now: EpochMs) -> Int { Int((Double(at - now) / 1000).rounded()) }

    public func stage(left: Int) -> CountdownStage {
        guard enabled, left <= fromSeconds, left > -Self.startHold else { return .idle }
        if left <= 0 { return .start }
        if left <= 10 { return .final }
        return left <= 60 ? .minute : .early
    }

    /// いま鳴っているはずの音と、その音の頭からの秒。途中で開いても、続きから拍を合わせて鳴らせる
    public func cue(leftMs: EpochMs) -> (sound: String, offset: Double)? {
        guard enabled else { return nil }
        let left = Double(leftMs) / 1000
        let windows: [(from: Double, length: Double, sound: String)] = [
            (180, 1.8, Self.earlySound), (120, 1.8, Self.earlySound),
            (60, 29.5, Self.minuteSound), (30, 29.5, Self.finalSound), (0, 4, Self.startSound),
        ]
        for w in windows where w.from <= Double(fromSeconds) {
            let offset = w.from - left
            if offset >= 0 && offset < w.length { return (w.sound, offset) }
        }
        return nil
    }

    /// 閉じているときの通知：24時間以内の近い4件だけに、3分前・1分前・30秒前を付ける。
    /// 同じ時刻に始まるものは1つにまとめる（同じ音を重ねない）
    public func notices(_ targets: [CountdownTarget], now: EpochMs, time: DomainTime) -> [NoticeCandidate] {
        guard enabled else { return [] }
        var groups: [EpochMs: [CountdownTarget]] = [:]
        for t in targets where t.at > now && t.at <= now + DAY { groups[t.at, default: []].append(t) }
        let marks: [(seconds: Int, label: String, sound: String)] = [
            (180, "あと3分", Self.earlySound), (60, "あと1分", Self.minuteSound), (30, "あと30秒", Self.finalSound),
        ]
        var out: [NoticeCandidate] = []
        for at in groups.keys.sorted().prefix(Self.noticeTargets) {
            let same = (groups[at] ?? []).sorted { $0.id < $1.id }
            guard let first = same.first else { continue }
            for m in marks where m.seconds <= fromSeconds {
                let fires = at - EpochMs(m.seconds) * 1000
                guard fires > now else { continue }
                out.append(NoticeCandidate(id: "count\(m.seconds)\(first.isEvent ? "-event" : ""):\(first.id)",
                                           title: first.title + (same.count > 1 ? " ほか\(same.count - 1)件" : ""),
                                           body: "\(time.hm(at))に開始", at: fires, alarm: true, subtitle: m.label, sound: m.sound))
            }
        }
        return out
    }
}
