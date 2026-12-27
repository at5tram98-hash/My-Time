import SwiftUI
import AVFoundation
import MyTimeCore

// MARK: - My Clock（アプリ独自の時計）
//
// 朝・夜・持ち物確認・アラームを付けたタスクの「始める時刻」の前に、秒の数え下げを出す。
// - 5分前から：画面の一番上のダイナミックアイランド（小さな表示）に数え下げ。画面の下には何も出さない
// - 10秒前から：アプリを開いていれば1秒ごとにカチッと鳴らし、0秒でチャイムを3回
// 島を押すと、その画面（朝・夜・持ち物・タスク）を開く

struct MyClockTarget: Identifiable, Equatable {
    enum Kind: String { case morning, night, belongings, task }
    var kind: Kind
    var id: String
    var title: String
    var subtitle: String
    var at: EpochMs
    var symbol: String
    var tint: Color
    var action: String
}

extension AppModel {
    /// これから鳴らす My Clock の対象（近い順）
    func myClockTargets(now: EpochMs) -> [MyClockTarget] {
        guard Prefs.bool(Prefs.myClock, true) else { return [] }
        var out: [MyClockTarget] = []
        let today = time.startOfDay(now)
        // 朝：今日の朝のタスク（自動の配置か、手で置いた朝）を始める時刻
        if !morningStarted(on: today), let s = scheduledMorningPlan(on: today)?.start {
            out.append(MyClockTarget(kind: .morning, id: "morning@\(s)", title: "朝の準備", subtitle: "\(hm(s))に始める", at: s,
                                     symbol: "sunrise.fill", tint: .orange, action: "朝を始める"))
        }
        // 夜：今日の夜の準備
        if night.active == nil, let t = tasks.first(where: { $0.isAutoNight && $0.status == .notStarted && $0.plannedStart.map { time.isSameDay($0, now) } == true }),
           let s = t.plannedStart {
            out.append(MyClockTarget(kind: .night, id: "night@\(s)", title: "夜の準備", subtitle: "\(hm(s))に始める", at: s,
                                     symbol: "moon.stars.fill", tint: .indigo, action: "夜を始める"))
        }
        // 持ち物確認：出発の N 分前（確認がまだの物があるとき）
        if Prefs.bool(Prefs.bringAlarm, true), let plan = scheduledMorningPlan(on: today), plan.departs {
            let ctx = belongingsContext(for: plan.leaveAt)
            let left = belongingsItems(for: ctx).filter { !$0.done }
            if !left.isEmpty {
                let at = plan.leaveAt - EpochMs(Prefs.int(Prefs.bringAlarmLead, 10)) * MINUTE
                out.append(MyClockTarget(kind: .belongings, id: "bring@\(at)", title: "持ち物の確認", subtitle: "まだ\(left.count)個・\(hm(plan.leaveAt))に出発", at: at,
                                         symbol: "bag.fill", tint: .brown, action: "確認する"))
            }
        }
        // アラームを付けたタスク
        for t in tasks where !t.isDone && !t.isCancelled {
            guard let at = NotificationScheduler.alarmTime(t), at > now - MINUTE, at < now + HOUR else { continue }
            out.append(MyClockTarget(kind: .task, id: "task:\(t.id)@\(at)", title: t.title, subtitle: "\(hm(at))に開始", at: at,
                                     symbol: "alarm.fill", tint: .pink, action: "開く"))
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

/// 時計の音（無音スイッチでも鳴る .playback。ほかの音は少し下げる）
@MainActor
final class MyClockSound {
    static let shared = MyClockSound()
    private var players: [AVAudioPlayer] = []

    var isPlaying: Bool { players.contains { $0.isPlaying } }

    func tick() { play(Self.tickData, volume: 0.7) }
    func chime() { play(Self.chimeData, volume: 1) }

    private func play(_ data: Data, volume: Float) {
        let s = AVAudioSession.sharedInstance()
        try? s.setCategory(.playback, options: [.mixWithOthers, .duckOthers])
        try? s.setActive(true)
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

/// 画面の下に重ねる My Clock
struct MyClockOverlay: View {
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @State private var dismissed: Set<String> = []
    @State private var expanded = false
    @State private var lastSecond: Int?
    @State private var rangFor: String?

    /// 対象の一覧の覚え（変えても画面を描き直さない入れ物）。見えない時計が毎秒、朝の計画と持ち物を計算し直さないように
    private final class Targets { var revision = -1; var at: EpochMs = 0; var list: [MyClockTarget] = [] }
    @State private var cache = Targets()
    /// データが変わったときと10秒ごとにだけ作り直す（1時間先までの対象が入っているので、15秒前からの判定に間に合う）
    private func targets(_ now: EpochMs) -> [MyClockTarget] {
        if cache.revision != model.dataRevision || now - cache.at >= 10_000 || now < cache.at {
            cache.list = model.myClockTargets(now: now); cache.revision = model.dataRevision; cache.at = now
        }
        return cache.list
    }

    /// 小さな時計を出し始める（秒）
    static let showFrom = 5 * 60
    /// 大きな時計にする（秒）
    static let bigFrom = 60

    var body: some View {
        // 画面には何も出さない（数え下げは画面の一番上のダイナミックアイランドに出す）。
        // アプリを開いている間は、10秒前からのカチッと0秒のチャイムだけここで鳴らす
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let now = model.time.ms(ctx.date)
            let target = targets(now).first { t in
                t.at - now <= 15 * 1000 && now - t.at < 5 * 1000
            }
            Color.clear
                .allowsHitTesting(false)
                .onChange(of: target.map { Int(($0.at - now + 999) / 1000) }) { _, l in
                    if let t = target, let l { sound(t, left: l) }
                }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func sound(_ t: MyClockTarget, left: Int) {
        guard lastSecond != left else { return }
        lastSecond = left
        if left > 0 && left <= 10 { MyClockSound.shared.tick() }
        if left <= 0, rangFor != t.id {
            rangFor = t.id
            MyClockSound.shared.chime()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.3) { MyClockSound.shared.chime() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.6) { MyClockSound.shared.chime() }
        }
    }

    private func clock(_ left: Int) -> String {
        let s = max(0, left)
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    private func smallClock(_ t: MyClockTarget, left: Int) -> some View {
        Button { withAnimation(.snappy) { expanded = true } } label: {
            HStack(spacing: 12) {
                Image(systemName: t.symbol).font(.headline).foregroundStyle(.white)
                    .frame(width: 34, height: 34).background(t.tint.gradient, in: Circle())
                VStack(alignment: .leading, spacing: 1) {
                    Text("My Clock").font(.caption2.weight(.bold)).foregroundStyle(t.tint)
                    Text(t.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                }
                Spacer(minLength: 8)
                Text(clock(left)).font(.system(size: 26, weight: .bold, design: .rounded)).monospacedDigit()
                    .contentTransition(.numericText(countsDown: true))
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(t.tint.opacity(0.35)))
            .shadow(color: .black.opacity(0.18), radius: 14, y: 6)
        }
        .buttonStyle(PressableStyle())
        .padding(.horizontal, 16)
        .padding(.bottom, 96)
        .accessibilityIdentifier("myclock.small")
    }

    private func bigClock(_ t: MyClockTarget, left: Int) -> some View {
        let total = Double(Self.bigFrom)
        let frac = max(0, min(1, Double(left) / total))
        return VStack(spacing: 18) {
            HStack {
                Label("My Clock", systemImage: "clock.fill").font(.subheadline.weight(.bold)).foregroundStyle(t.tint)
                Spacer()
                Button { close(t) } label: {
                    Image(systemName: "xmark").font(.subheadline.weight(.bold)).foregroundStyle(.secondary)
                        .frame(width: 32, height: 32).background(.thinMaterial, in: Circle())
                }
                .accessibilityIdentifier("myclock.close")
            }
            ZStack {
                Circle().stroke(t.tint.opacity(0.15), lineWidth: 12)
                Circle().trim(from: 0, to: left <= Self.bigFrom ? frac : 1)
                    .stroke(t.tint.gradient, style: StrokeStyle(lineWidth: 12, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.linear(duration: 1), value: frac)
                VStack(spacing: 4) {
                    Image(systemName: t.symbol).font(.title2).foregroundStyle(t.tint)
                    Text(left <= 0 ? "時間です" : clock(left))
                        .font(.system(size: left <= 0 ? 40 : 60, weight: .bold, design: .rounded)).monospacedDigit()
                        .contentTransition(.numericText(countsDown: true))
                        .scaleEffect(left > 0 && left <= 10 ? 1.06 : 1)
                        .animation(.spring(response: 0.25, dampingFraction: 0.5), value: left)
                }
            }
            .frame(width: 210, height: 210)
            VStack(spacing: 4) {
                Text(t.title).font(.title2.weight(.bold))
                Text(t.subtitle).font(.subheadline).foregroundStyle(.secondary)
            }
            Button { act(t) } label: {
                Label(t.action, systemImage: "play.fill").font(.title3.weight(.bold))
                    .frame(maxWidth: .infinity, minHeight: 56)
                    .foregroundStyle(.white)
                    .background(t.tint.gradient, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
            .buttonStyle(PressableStyle())
            .accessibilityIdentifier("myclock.action")
        }
        .padding(22)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 32, style: .continuous))
        .shadow(color: .black.opacity(0.25), radius: 24, y: 10)
        .padding(.horizontal, 12)
        .padding(.bottom, 24)
    }

    private func close(_ t: MyClockTarget) {
        withAnimation(.snappy) { dismissed.insert(t.id); expanded = false }
    }

    private func act(_ t: MyClockTarget) {
        close(t)
        switch t.kind {
        case .morning: router.openTasks(.morning)
        case .night:
            model.startNight()
            router.openTasks(.nightRun)
        case .belongings: router.openTasks(.belongings)
        case .task:
            if let id = t.id.split(separator: ":", maxSplits: 1).last?.split(separator: "@").first { router.open(.task(String(id))) }
        }
    }
}
