import SwiftUI
import CoreMotion
import AVFoundation
import MyTimeCore

/// 朝の準備を、画面にさわらずに進める（手がぬれている・ふさがっているとき）
/// - 振る：次の工程へ
/// - 画面を下にして伏せる：次の工程へ（もう一度起こすまでは1回だけ）
/// - 工程が変わったら名前を読み上げる（音声案内がオンで、イヤホンがつながっているときだけ）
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
    @Environment(AudioCenter.self) private var audio
    @Environment(\.scenePhase) private var scenePhase
    @State private var motion = FaceDownWatcher()
    @State private var hint = true
    @State private var previousSignal: ContinuousClock.Instant?

    private var shouldWatch: Bool { enabled && flip && scenePhase == .active }

    func body(content: Content) -> some View {
        content
            .onReceive(NotificationCenter.default.publisher(for: .deviceDidShake)) { _ in
                if enabled && shake && scenePhase == .active { advance() }
            }
            .onAppear { updateWatcher() }
            .onDisappear { motion.stop() }
            .onChange(of: shouldWatch) { updateWatcher() }
            .onChange(of: stepIndex) { _, _ in
                if enabled && speak, let stepName { audio.speakNow(stepName) }
            }
            // 終わったら、ひとこと
            .onChange(of: enabled) { was, now in
                if was && !now && speak { audio.speakNow("朝の準備が終わりました。いってらっしゃい") }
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

    private func updateWatcher() {
        if shouldWatch { motion.start { advance() } } else { motion.stop() }
    }

    private func advance() {
        let now = ContinuousClock.now
        if let previousSignal, previousSignal.duration(to: now) < .milliseconds(700) { return }
        previousSignal = now
        onNext()
    }
}

/// 画面を下にして置いたことを知らせる（加速度。向きが下になって0.6秒続いたら1回）
@MainActor
final class FaceDownWatcher {
    private let manager = CMMotionManager()
    private var since: TimeInterval?
    /// はじめは一度表を上にしてから（伏せたまま開いたときに、いきなり進まないように）
    private var armed = false

    func start(_ action: @escaping () -> Void) {
        guard manager.isDeviceMotionAvailable, !manager.isDeviceMotionActive else { return }
        manager.deviceMotionUpdateInterval = 0.1
        manager.startDeviceMotionUpdates(to: .main) { [weak self] m, _ in
            guard let self, let sample = m else { return }
            let g = sample.gravity
            if g.z > 0.85 {
                if self.since == nil { self.since = sample.timestamp }
                if self.armed, let s = self.since, sample.timestamp - s > 0.6 {
                    self.armed = false
                    action()
                }
            } else if g.z < 0.3 {
                // 起こしたら、また伏せられるように
                self.since = nil
                self.armed = true
            } else {
                self.since = nil
            }
        }
    }

    func stop() { manager.stopDeviceMotionUpdates(); since = nil; armed = false }
}
