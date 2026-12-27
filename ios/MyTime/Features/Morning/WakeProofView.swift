import SwiftUI
import CoreMotion
import AppIntents
import MyTimeCore

/// 起きたことの確かめ方。「止める」だけでは終わらせず、確かめるまで5分後・10分後にもう一度鳴らす
enum WakeProof: String, CaseIterable {
    case off, tap, shake
    static let key = "pref.wakeProof"
    static var current: WakeProof { WakeProof(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .shake }
    var label: String {
        switch self {
        case .off: return "確かめない"
        case .tap: return "ボタンを押す"
        case .shake: return "立って iPhone を振る"
        }
    }
}

/// 起床の確認を開く印（アラームの「起きた」・アプリを開いたとき）
@MainActor
@Observable
final class WakeProofGate {
    static let shared = WakeProofGate()
    var presented = false
    #if DEBUG
    @ObservationIgnored private var shownForTest = false
    #endif

    /// アプリを開いたとき：起床の時刻を過ぎて45分以内で、まだ確かめていなければ出す
    func refresh(model: AppModel) {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("-wakeProof"), !shownForTest { shownForTest = true; presented = true; return }
        if arguments.contains("-inMemory") { return }
        #endif
        guard WakeProof.current != .off, !presented else { return }
        presented = model.unconfirmedWake != nil
    }
}

extension AppModel {
    /// 鳴り終わったのに、まだ起きたと確かめていない今朝の起床
    var unconfirmedWake: WakeAlarm? {
        guard !morningStarted(on: now), wakeRule.awakeAt.map({ time.isSameDay($0, now) }) != true else { return nil }
        return mainWakes(since: now - 45 * MINUTE).filter { $0.at <= now }.max { $0.at < $1.at }
    }

    /// 起床の確認のアラーム（本番の5分後・10分後）。起きたと確かめたら空になる
    var wakeChecks: [WakeAlarm] {
        guard WakeProof.current != .off, !morningStarted(on: now) else { return [] }
        return WakeCheck.alarms(wakes: mainWakes(since: now - 15 * MINUTE), now: now).filter { $0.at < now + 3 * DAY }
    }

    /// 本番の起床（自動の計算と、自分で決めたアラームの次の回）
    private func mainWakes(since: EpochMs) -> [WakeAlarm] {
        let manual = morning.alarms.prefix(MorningRoutine.maxAlarms).compactMap { a -> WakeAlarm? in
            guard let at = a.next(after: since, suppressingDay: wakeRule.awakeAt, time: time) else { return nil }
            return WakeAlarm(key: "manual-\(a.id)@\(at)", at: at, label: "起床", day: time.startOfDay(at), first: false, anchorID: "manual-\(a.id)")
        }
        return wakeAlarms(since: since).filter { !$0.first } + manual
    }
}

/// アラームの「起きた」：MyTime を開いて起床の確認を出す
struct WakeProofIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "起床を確かめる"
    static var isDiscoverable = false
    static var openAppWhenRun = true
    init() {}
    @MainActor func perform() async throws -> some IntentResult {
        WakeProofGate.shared.presented = true
        return .result()
    }
}

/// 起床の確認：立って振ると輪が満ちて、残りのアラームが止まる。そのまま朝の準備へ
struct WakeProofView: View {
    var onStartMorning: () -> Void
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(WakeProof.key) private var proofRaw = WakeProof.shake.rawValue
    @State private var shaker = ShakeCounter()
    @State private var awake = false

    private var needsShake: Bool { WakeProof(rawValue: proofRaw) == .shake && shaker.available }

    var body: some View {
        let progress = awake ? 1 : needsShake ? Double(shaker.count) / Double(ShakeCounter.goal) : 0
        VStack(spacing: 28) {
            Spacer()
            ZStack {
                Circle().stroke(Color.orange.opacity(0.15), lineWidth: 14)
                Circle().trim(from: 0, to: progress)
                    .stroke(awake ? Color.green : Color.orange, style: StrokeStyle(lineWidth: 14, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                VStack(spacing: 6) {
                    Image(systemName: awake ? "checkmark" : needsShake ? "iphone.radiowaves.left.and.right" : "sun.max.fill")
                        .font(.system(size: 44, weight: .semibold)).foregroundStyle(awake ? Color.green : Color.orange)
                        .contentTransition(.symbolEffect(.replace))
                    if needsShake && !awake {
                        Text("あと\(ShakeCounter.goal - shaker.count)回").font(.headline).monospacedDigit().contentTransition(.numericText())
                    }
                }
            }
            .frame(width: 210, height: 210)
            .animation(Motion.value, value: progress)
            VStack(spacing: 8) {
                Text(awake ? "おはようございます" : "起きましたか？").font(.largeTitle.weight(.bold))
                    .contentTransition(.opacity)
                Text(detail).font(.body).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            Spacer()
            VStack(spacing: 10) {
                if awake {
                    Button { dismiss(); onStartMorning() } label: { primary(model.morning.active == nil ? "朝の準備を始める" : "朝の準備を続ける", "play.fill") }
                        .buttonStyle(PressableStyle())
                        .accessibilityIdentifier("wake.startMorning")
                    Button("閉じる") { dismiss() }.frame(minHeight: 44)
                } else {
                    if !needsShake {
                        Button { confirm() } label: { primary("起きた", "sun.max.fill") }
                            .buttonStyle(PressableStyle())
                            .accessibilityIdentifier("wake.confirm")
                    }
                    Button("あとで") { dismiss() }.frame(minHeight: 44).foregroundStyle(.secondary)
                }
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemBackground))
        .sensoryFeedback(.impact, trigger: shaker.count)
        .sensoryFeedback(.success, trigger: awake) { _, now in now }
        .onAppear { if needsShake { shaker.start() } }
        .onDisappear { shaker.stop() }
        .onChange(of: scenePhase) { _, p in
            if p == .active && needsShake && !awake { shaker.start() } else { shaker.stop() }
        }
        .onChange(of: shaker.count) { _, n in if n >= ShakeCounter.goal { confirm() } }
    }

    private var detail: String {
        if awake {
            if let plan = model.scheduledMorningPlan(on: model.now), plan.leaveAt > model.now { return plan.leaveLabel(model.hm) }
            return "今日の残りの起床アラームを止めました"
        }
        let next = model.wakeChecks.first.map { "確かめるまで、\(model.hm($0.at))にもう一度鳴ります" }
        return [needsShake ? "立って、iPhone を振ってください" : nil, next].compactMap { $0 }.joined(separator: "\n")
    }

    private func confirm() {
        guard !awake else { return }
        withAnimation(Motion.value) { awake = true }
        shaker.stop()
        SoundBox.play(.all)
        Task { await AlarmService.markAwake(model: model) }
    }

    private func primary(_ title: String, _ symbol: String) -> some View {
        Label(title, systemImage: symbol).font(.headline)
            .frame(maxWidth: .infinity, minHeight: 54).foregroundStyle(.white)
            .background(Color.orangeFill.gradient, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

/// 振った回数を数える（寝たまま指で押すだけでは進まない強さ）
@MainActor
@Observable
final class ShakeCounter {
    static let goal = 15
    private(set) var count = 0
    @ObservationIgnored private let manager = CMMotionManager()
    @ObservationIgnored private var last: TimeInterval = 0
    var available: Bool { manager.isAccelerometerAvailable }

    func start() {
        guard available, !manager.isAccelerometerActive, count < Self.goal else { return }
        manager.accelerometerUpdateInterval = 1.0 / 30
        manager.startAccelerometerUpdates(to: .main) { [weak self] sample, _ in
            guard let self, let sample else { return }
            let a = sample.acceleration
            let force = (a.x * a.x + a.y * a.y + a.z * a.z).squareRoot()
            guard force > 2, sample.timestamp - self.last > 0.25 else { return }
            self.last = sample.timestamp
            self.count = min(Self.goal, self.count + 1)
        }
    }

    func stop() { manager.stopAccelerometerUpdates() }
}
