import SwiftUI
import AVFoundation
import MyTimeCore
import os

// MARK: - Morning Assistant
//
// 朝の準備をしている間、出発までをチャイムと声で案内する（スピーカーからも鳴る。既定オン）。
// - 始めたとき：「朝の準備を始めます。出発は7時40分です」
// - 出発まで 30・20・15・10・5・3・1 分：チャイム＋「出発まであと10分です。いまは洗顔です」
// - 出発の時刻：チャイム2回＋「出発の時刻です」
// - 工程が目安を過ぎたら：チャイム＋「洗顔が目安を過ぎました」（工程ごとに1回）

@MainActor
final class MorningAssistant {
    static let shared = MorningAssistant()
    private let speech = AVSpeechSynthesizer()
    private var said: Set<String> = []
    var isSpeaking: Bool { speech.isSpeaking }

    static let marks = [30, 20, 15, 10, 5, 3, 1]

    /// 1秒ごとに呼ぶ。言うことがあれば鳴らして話す
    func tick(run: MorningRun, leaveAt: EpochMs?, estimate: EpochMs?, now: EpochMs, hm: (EpochMs) -> String) {
        guard Prefs.bool(Prefs.morningAssistant, true), !run.isPaused, run.finishedAt == nil else { return }
        let key = run.id
        if said.insert("\(key):start").inserted, now - run.startedAt < 15_000 {
            say(leaveAt.map { "朝の準備を始めます。出発は\(spoken(hm($0)))です" } ?? "朝の準備を始めます")
            return
        }
        if let leave = leaveAt {
            let left = leave - now
            if left <= 0 {
                if left > -60_000, said.insert("\(key):leave").inserted {
                    MyClockSound.shared.chime()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { MyClockSound.shared.chime() }
                    say("出発の時刻です", after: 2.4)
                }
                return
            }
            let minutesLeft = Int((left + 59_999) / 60_000)
            if let m = Self.marks.first(where: { $0 == minutesLeft }), left <= EpochMs(m) * 60_000, left > EpochMs(m) * 60_000 - 20_000,
               said.insert("\(key):m\(m)").inserted {
                MyClockSound.shared.chime()
                let now = run.current.map { "。いまは\($0.name)です" } ?? ""
                say("出発まであと\(m)分です" + now, after: 1.1)
                return
            }
        }
        if let cur = run.current, let est = estimate, est > 0, run.stepElapsed(now: now) > est,
           said.insert("\(key):over:\(run.index):\(cur.id)").inserted {
            MyClockSound.shared.tick()
            say("\(cur.name)が目安を過ぎました", after: 0.3)
        }
    }

    private static let log = Logger(subsystem: "mytime.perf", category: "assistant")

    private func say(_ text: String, after delay: Double = 0) {
        Self.log.notice("assistant say \(text, privacy: .public)")
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [speech] in
            let s = AVAudioSession.sharedInstance()
            try? s.setCategory(.playback, mode: .voicePrompt, options: [.duckOthers, .mixWithOthers])
            try? s.setActive(true)
            speech.stopSpeaking(at: .immediate)
            let u = AVSpeechUtterance(string: text)
            u.voice = AVSpeechSynthesisVoice(language: "ja-JP")
            u.rate = AVSpeechUtteranceDefaultSpeechRate * 1.05
            speech.speak(u)
            DuckedAudio.restoreWhenQuiet()
        }
    }

    /// 「7:40」→「7時40分」（読み上げ用）
    private func spoken(_ hm: String) -> String {
        let p = hm.split(separator: ":")
        guard p.count == 2, let h = Int(p[0]), let m = Int(p[1]) else { return hm }
        return m == 0 ? "\(h)時" : "\(h)時\(m)分"
    }
}

/// 朝の準備の画面に付けると、1秒ごとに Morning Assistant を動かす
struct MorningAssistantDriver: View {
    @Environment(AppModel.self) private var model
    let run: MorningRun
    let now: EpochMs
    private final class Memo { var key = ""; var leave: EpochMs?; var estimate: EpochMs? }
    @State private var memo = Memo()

    var body: some View {
        Color.clear.frame(width: 0, height: 0)
            .onChange(of: now / 1000, initial: true) { _, _ in
                // 出発の時刻と目安は、読み直したときと工程が進んだときだけ計算する
                let key = "\(model.dataRevision)|\(run.id)|\(run.index)"
                if memo.key != key {
                    let r = model.morning
                    memo.leave = model.morningPlanning(on: model.time.startOfDay(run.startedAt)).plan.flatMap { $0.departs ? $0.leaveAt : nil }
                    memo.estimate = run.current.flatMap { cur in r.average(stepId: cur.id)?.ms ?? r.estimatedDuration(of: cur) }
                    memo.key = key
                }
                MorningAssistant.shared.tick(run: run, leaveAt: memo.leave, estimate: memo.estimate, now: now, hm: model.hm)
            }
    }
}
