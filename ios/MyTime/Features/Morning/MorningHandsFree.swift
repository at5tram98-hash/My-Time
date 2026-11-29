import SwiftUI
import CoreMotion
import AVFoundation
import MyTimeCore

/// 朝の準備を、画面にさわらずに進める（手がぬれている・ふさがっているとき）
/// - 振る：次の工程へ
/// - 画面を下にして伏せる：次の工程へ（もう一度起こすまでは1回だけ）
/// - 工程が変わったら名前を読み上げる（イヤホンでも聞ける）
/// どれも「朝をカスタマイズ」でオン・オフできる
struct MorningHandsFree: ViewModifier {
    var enabled: Bool
    /// いまの工程の番号（変わったら読み上げる）
    var stepIndex: Int
    var stepName: String?
    var onNext: () -> Void
    @AppStorage(Prefs.morningShake) private var shake = true
    @AppStorage(Prefs.morningFlip) private var flip = true
    @AppStorage(Prefs.morningSpeak) private var speak = false
    @State private var motion = FaceDownWatcher()
    @State private var hint = true

    func body(content: Content) -> some View {
        content
            .onReceive(NotificationCenter.default.publisher(for: .deviceDidShake)) { _ in
                if enabled && shake { onNext() }
            }
            .onAppear {
                guard enabled && flip else { return }
                motion.start { onNext() }
            }
            .onDisappear { motion.stop() }
            .onChange(of: flip) { _, on in if on && enabled { motion.start { onNext() } } else { motion.stop() } }
            .onChange(of: stepIndex) { _, _ in
                if enabled && speak, let stepName { Speaker.shared.say(stepName) }
            }
            // 終わったら、ひとこと
            .onChange(of: enabled) { was, now in
                if was && !now && speak { Speaker.shared.say("朝の準備が終わりました。いってらっしゃい") }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                if enabled && hint && (shake || flip) {
                    Label(shake && flip ? "振る・伏せると次の工程へ" : shake ? "振ると次の工程へ" : "伏せると次の工程へ",
                          systemImage: "hand.raised.slash")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 12).frame(height: 28)
                        .background(Capsule().fill(Color(.tertiarySystemFill)))
                        .padding(.top, 4)
                        .transition(.move(edge: .top).combined(with: .opacity))
                        .task {
                            try? await Task.sleep(for: .seconds(6))
                            withAnimation(.smooth) { hint = false }
                        }
                }
            }
    }
}

/// 画面を下にして置いたことを知らせる（加速度。向きが下になって0.6秒続いたら1回）
@MainActor
final class FaceDownWatcher {
    private let manager = CMMotionManager()
    private var since: Date?
    /// はじめは一度表を上にしてから（伏せたまま開いたときに、いきなり進まないように）
    private var armed = false

    func start(_ action: @escaping () -> Void) {
        guard manager.isDeviceMotionAvailable, !manager.isDeviceMotionActive else { return }
        manager.deviceMotionUpdateInterval = 0.1
        manager.startDeviceMotionUpdates(to: .main) { [weak self] m, _ in
            guard let self, let g = m?.gravity else { return }
            if g.z > 0.85 {
                if self.since == nil { self.since = Date() }
                if self.armed, let s = self.since, Date().timeIntervalSince(s) > 0.6 {
                    self.armed = false
                    action()
                }
            } else if g.z < 0.3 {
                // 起こしたら、また伏せられるように
                self.since = nil
                self.armed = true
            }
        }
    }

    func stop() { manager.stopDeviceMotionUpdates(); since = nil; armed = false }
}

/// 工程の名前などを日本語で読み上げる
@MainActor
final class Speaker {
    static let shared = Speaker()
    private let synth = AVSpeechSynthesizer()
    func say(_ text: String) {
        let u = AVSpeechUtterance(string: text)
        u.voice = AVSpeechSynthesisVoice(language: "ja-JP")
        u.rate = AVSpeechUtteranceDefaultSpeechRate * 1.05
        synth.stopSpeaking(at: .immediate)
        synth.speak(u)
    }
}
