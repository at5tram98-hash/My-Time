import SwiftUI
import AVFoundation
import MyTimeCore

// MARK: - My Clock（アプリ独自の時計）
//
// 朝・夜・持ち物確認・アラームやロックを付けたタスクと予定の「始める時刻」の前に、秒の数え下げを出す。
// - 5分前から：画面の一番上のダイナミックアイランド（小さな表示）に数え下げ
// - 3分前から：アプリを開いていれば、画面の下に小さな帯。10秒前から数字を赤に
// - 音は段階の決まり（CountdownPlan）のとおり。画面と表示は CountdownOverlay.swift

struct MyClockTarget: Identifiable, Equatable {
    enum Kind: String { case morning, night, belongings, task, event }
    var kind: Kind
    var id: String
    var title: String
    var subtitle: String
    var at: EpochMs
    var symbol: String
    var tint: Color
    var action: String
    /// 相手のタスク・予定の回の ID
    var ref = ""
}

extension AppModel {
    /// これから鳴らす My Clock の対象（近い順）
    func myClockTargets(now: EpochMs) -> [MyClockTarget] {
        Prefs.bool(Prefs.myClock, true) ? startTargets(now: now) : []
    }

    /// これから始まるもの（近い順）。開始前の数え下げにも使う
    func startTargets(now: EpochMs) -> [MyClockTarget] {
        var out: [MyClockTarget] = []
        let today = time.startOfDay(now)
        // 朝：今日の朝のタスク（自動の配置か、手で置いた朝）を始める時刻
        if !morningStarted(on: today), let s = scheduledMorningPlan(on: today)?.start {
            out.append(MyClockTarget(kind: .morning, id: "morning@\(s)", title: "朝", subtitle: "\(hm(s))に始める", at: s,
                                     symbol: "sunrise.fill", tint: .orange, action: "朝を始める"))
        }
        // 夜：今日の夜の準備
        if night.active == nil, let t = tasks.first(where: { $0.isAutoNight && $0.status == .notStarted && $0.plannedStart.map { time.isSameDay($0, now) } == true }),
           let s = t.plannedStart {
            out.append(MyClockTarget(kind: .night, id: "night@\(s)", title: "夜の準備", subtitle: "\(hm(s))に始める", at: s,
                                     symbol: "moon.stars.fill", tint: .indigo, action: "夜を始める"))
        }
        // 持ち物確認：出発の N 分前（確認がまだの物があるとき）。
        // 朝を始める時刻がまだ先なら、確認は「朝」に入っているので2つ並べない（始めた後・過ぎた後に残っていれば出す）
        if Prefs.bool(Prefs.bringAlarm, true), !out.contains(where: { $0.kind == .morning && $0.at > now }), let plan = scheduledMorningPlan(on: today), plan.departs {
            let ctx = belongingsContext(for: plan.leaveAt)
            let left = belongingsItems(for: ctx).filter { !$0.done }
            if !left.isEmpty {
                let at = plan.leaveAt - EpochMs(Prefs.int(Prefs.bringAlarmLead, 10)) * MINUTE
                out.append(MyClockTarget(kind: .belongings, id: "bring@\(at)", title: "朝の持ち物", subtitle: "まだ\(left.count)個・\(hm(plan.leaveAt))に出発", at: at,
                                         symbol: "bag.fill", tint: .brown, action: "確認する"))
            }
        }
        // アラーム・ロックを付けたタスク
        for t in alertTasks where !t.isDone && !t.isCancelled {
            guard let at = NotificationScheduler.alarmTime(t) ?? NotificationScheduler.lockTime(t), at > now - MINUTE, at < now + HOUR else { continue }
            out.append(MyClockTarget(kind: .task, id: "task:\(t.id)@\(at)", title: t.title, subtitle: "\(hm(at))に開始", at: at,
                                     symbol: "alarm.fill", tint: .pink, action: t.kind == .check ? "開く" : "始める", ref: t.id))
        }
        // ロックを付けた予定
        for o in visibleEvents(from: now, to: now + HOUR) where FocusMode.isOn(o.event.extra) && !o.event.allDay && !o.isStruck && o.start > now - MINUTE {
            out.append(MyClockTarget(kind: .event, id: "event:\(o.id)@\(o.start)", title: o.title, subtitle: "\(hm(o.start))に開始", at: o.start,
                                     symbol: "calendar", tint: .blue, action: "開く", ref: o.id))
        }
        #if DEBUG
        // UI テスト用：起動から70秒後に鳴る見本
        if ProcessInfo.processInfo.arguments.contains("-myClockDemo") {
            let at = MyClockTarget.demoAt
            out.append(MyClockTarget(kind: .night, id: "demo@\(at)", title: "夜の準備", subtitle: "\(hm(at))に始める", at: at,
                                     symbol: "moon.stars.fill", tint: .indigo, action: "夜を始める"))
        }
        #endif
        return out.sorted { $0.at < $1.at }
    }
}

extension MyClockTarget {
    static let demoAt: EpochMs = EpochMs(Date().timeIntervalSince1970 * 1000) + 70_000
}

/// 時計の音・朝の声が終わったら、下げていたほかの音（音楽など）を元の大きさに戻す
@MainActor
enum DuckedAudio {
    private static var waiting: Task<Void, Never>?

    /// 鳴らす・話すたびに呼ぶ。続けて鳴る間は待ち、静かになってから1.5秒ほどで戻す
    static func restoreWhenQuiet() {
        waiting?.cancel()
        waiting = Task { @MainActor in
            repeat {
                do { try await Task.sleep(for: .milliseconds(1_500)) } catch { return }
            } while MyClockSound.shared.isPlaying || MorningAssistant.shared.isSpeaking
            // 音声案内が使っている間は触らない（案内の終わりに AudioCenter が閉じる）
            guard !Task.isCancelled, !AudioCenter.sessionInUse else { return }
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }
}

/// 時計の音（消音モードでは鳴らない .ambient。ほかの音は止めずに重ねる）
@MainActor
final class MyClockSound {
    static let shared = MyClockSound()
    private var players: [AVAudioPlayer] = []

    /// 数え下げの音（1分前・30秒前の長い音。続けて鳴らすので1つだけ）
    private var cue: (key: String, player: AVAudioPlayer)?

    var isPlaying: Bool { cue?.player.isPlaying == true || players.contains { $0.isPlaying } }

    /// 数え下げの音を、その秒の位置から鳴らす。同じ音が鳴っていれば何もしない（1秒ごとに呼んでも途切れない）
    func play(cue name: String, offset: Double, key: String) {
        let full = key + "|" + name
        guard cue?.key != full else { return }
        cue?.player.stop()
        cue = nil
        let parts = name.split(separator: ".").map(String.init)
        guard parts.count == 2, let url = Bundle.main.url(forResource: parts[0], withExtension: parts[1]),
              let p = try? AVAudioPlayer(contentsOf: url) else { return }
        activate()
        p.currentTime = offset
        p.prepareToPlay()
        p.play()
        cue = (full, p)
        DuckedAudio.restoreWhenQuiet()
    }

    /// 数え下げをやめる（閉じた・相手が無くなった・アプリを離れた）
    func stopCue() {
        guard let c = cue else { return }
        c.player.setVolume(0, fadeDuration: 0.15)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { c.player.stop() }
        cue = nil
    }

    private func activate() {
        let s = AVAudioSession.sharedInstance()
        try? s.setCategory(.ambient)
        try? s.setActive(true)
    }

    func tick() { play(Self.tickData, volume: 0.7) }
    func chime() { play(Self.chimeData, volume: 1) }

    private func play(_ data: Data, volume: Float) {
        activate()
        guard let p = try? AVAudioPlayer(data: data) else { return }
        p.volume = volume
        p.play()
        players.removeAll { !$0.isPlaying }
        players.append(p)
        DuckedAudio.restoreWhenQuiet()
    }

    /// 短いカチッ（1.6kHz・35ms）
    static let tickData = wav(seconds: 0.05) { t in t < 0.035 ? sin(2 * .pi * 1_600 * t) * exp(-t * 90) : 0 }
    /// 3音のチャイム（ソ・ド・ミ）
    static let chimeData = wav(seconds: 1.1) { t in
        let notes: [(Double, Double)] = [(0, 784), (0.28, 1_046.5), (0.56, 1_318.5)]
        return notes.reduce(0) { acc, n in
            let u = t - n.0
            return u < 0 ? acc : acc + sin(2 * .pi * n.1 * u) * min(1, u / 0.006) * exp(-u * 5) * 0.45
        }
    }

    private static func wav(seconds: Double, _ f: (Double) -> Double) -> Data {
        let rate = 24_000, frames = Int(Double(rate) * seconds)
        var pcm = Data(capacity: frames * 2)
        for i in 0..<frames {
            var v = Int16(max(-1, min(1, f(Double(i) / Double(rate)))) * 14_000).littleEndian
            withUnsafeBytes(of: &v) { pcm.append(contentsOf: $0) }
        }
        var d = Data()
        func w16(_ x: UInt16) { var l = x.littleEndian; withUnsafeBytes(of: &l) { d.append(contentsOf: $0) } }
        func w32(_ x: UInt32) { var l = x.littleEndian; withUnsafeBytes(of: &l) { d.append(contentsOf: $0) } }
        d.append(contentsOf: "RIFF".utf8); w32(UInt32(36 + pcm.count)); d.append(contentsOf: "WAVEfmt ".utf8)
        w32(16); w16(1); w16(1); w32(UInt32(rate)); w32(UInt32(rate * 2)); w16(2); w16(16)
        d.append(contentsOf: "data".utf8); w32(UInt32(pcm.count)); d.append(pcm)
        return d
    }
}
