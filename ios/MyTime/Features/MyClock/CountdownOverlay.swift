import SwiftUI
import MyTimeCore

// MARK: - 開始前の数え下げ（アプリを開いているとき）
//
// いつも下の小さな帯だけ。残りは細い輪で見せ、10秒前から数字を赤にする。0秒で「時間です」。押すと始める画面へ。
// 音は同じ決まり（CountdownPlan）で、拍がずれないように途中の位置から鳴らす。
// 見張りは1つだけ（CountdownDriver）。表示は、相手が見つかったときだけ1秒ごとに描き直す。

@MainActor
@Observable
final class CountdownCenter {
    static let shared = CountdownCenter()
    /// いま数えている相手（無ければ nil。1秒ごとには変わらない）
    private(set) var target: MyClockTarget?
    /// 閉じたもの（音も止める。開始の音だけは鳴らす）
    private(set) var dismissed: Set<String> = []

    @ObservationIgnored private var list: [MyClockTarget] = []
    @ObservationIgnored private var revision = -1
    @ObservationIgnored private var listedAt: EpochMs = 0

    func dismiss(_ t: MyClockTarget) {
        withAnimation(Motion.pop) { _ = dismissed.insert(t.id) }
        MyClockSound.shared.stopCue()
    }

    func stop() {
        MyClockSound.shared.stopCue()
        if target != nil { target = nil }
    }

    /// 1秒ごとに呼ぶ
    func tick(model: AppModel, now: EpochMs) {
        let plan = Prefs.countdownPlan
        guard plan.enabled else { return stop() }
        // 1時間先までの相手を、データが変わったときと10秒ごとにだけ作り直す（朝の計画や持ち物の計算は重い）
        if revision != model.dataRevision || now - listedAt >= 10_000 || now < listedAt {
            list = model.startTargets(now: now); revision = model.dataRevision; listedAt = now
        }
        let next = list.first { plan.stage(left: CountdownPlan.seconds(until: $0.at, now: now)) != .idle }
        if next != target { withAnimation(Motion.pop) { target = next } }
        guard let t = next else { return MyClockSound.shared.stopCue() }
        guard let cue = plan.cue(leftMs: t.at - now) else { return }
        // 3分前と2分前は同じ音なので、始まりの秒で見分ける
        let from = Int((Double(t.at - now) / 1000 + cue.offset).rounded())
        let starting = cue.sound == CountdownPlan.startSound
        if starting {
            // タスク・予定の開始は、本物のアラームが同じ音で鳴る
            if (t.kind == .task || t.kind == .event) && TaskAlarms.systemAlarmsActive { return MyClockSound.shared.stopCue() }
            // 朝・夜も、集中モードの開始を本物のアラームで鳴らすときは重ねない
            if AlarmService.confirmed.contains("focus:\(t.kind.rawValue):\(model.time.startOfDay(t.at))") { return MyClockSound.shared.stopCue() }
        } else if dismissed.contains(t.id) { return }
        MyClockSound.shared.play(cue: cue.sound, offset: cue.offset, key: "\(t.id)@\(from)")
    }
}

/// 見張り（画面には何も出さない）。前面にいる間だけ、秒の変わり目に合わせて動く
struct CountdownDriver: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    var body: some View {
        Color.clear.frame(width: 0, height: 0).allowsHitTesting(false).accessibilityHidden(true)
            .task(id: scenePhase) {
                // 離れたら止める（ここから先は、予約した通知の音が知らせる）
                guard scenePhase == .active else {
                    if scenePhase == .background { CountdownCenter.shared.stop() }
                    return
                }
                while !Task.isCancelled {
                    let now = model.now
                    CountdownCenter.shared.tick(model: model, now: now)
                    try? await Task.sleep(for: .milliseconds(1_000 - Int(now % 1_000) + 5))
                }
            }
    }
}

/// 数え下げの表示。compact はシートや実行中の画面の上
struct CountdownOverlay: View {
    var compact = false
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    private let center = CountdownCenter.shared

    var body: some View {
        if let t = center.target, !center.dismissed.contains(t.id) {
            TimelineView(.periodic(from: Date(timeIntervalSince1970: 0), by: 1)) { ctx in
                let left = CountdownPlan.seconds(until: t.at, now: model.time.ms(ctx.date))
                let stage = Prefs.countdownPlan.stage(left: left)
                VStack {
                    Spacer(minLength: 0)
                    if stage != .idle { small(t, left: left, stage: stage) }
                }
                .frame(maxWidth: .infinity)
                // カレンダーの鍵と切り替え・タスクの検索欄に重ねない
                .padding(.bottom, compact ? 12 : router.tab == .calendar || router.tab == .tasks ? 144 : 84)
                .animation(Motion.sheet, value: stage)
            }
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    private func clock(_ left: Int) -> String { String(format: "%d:%02d", max(0, left) / 60, max(0, left) % 60) }

    private func small(_ t: MyClockTarget, left: Int, stage: CountdownStage) -> some View {
        let strong = stage >= .final, whole = Double(Prefs.countdownPlan.fromSeconds)
        return HStack(spacing: 4) {
            Button { act(t) } label: {
                HStack(spacing: 10) {
                    ZStack {
                        Circle().stroke(Color.primary.opacity(0.12), lineWidth: 2.5)
                        Circle().trim(from: 0, to: min(1, max(0, Double(left) / whole)))
                            .stroke(strong ? Color.red : t.tint, style: StrokeStyle(lineWidth: 2.5, lineCap: .round)).rotationEffect(.degrees(-90))
                        Image(systemName: t.symbol).font(.system(size: 10, weight: .semibold)).foregroundStyle(strong ? Color.red : t.tint)
                    }
                    .frame(width: 26, height: 26)
                    Text(t.title).font(.footnote.weight(.medium)).lineLimit(1)
                    Text(stage == .start ? "時間です" : clock(left)).font(.footnote.weight(.semibold)).monospacedDigit()
                        .foregroundStyle(strong ? Color.red : Color.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityIdentifier("myclock.action")
            Button { center.dismiss(t) } label: {
                Image(systemName: "xmark").font(.caption2.weight(.bold)).foregroundStyle(.tertiary)
                    .frame(width: 32, height: 40).contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityLabel("閉じる").accessibilityIdentifier("myclock.close")
        }
        .padding(.leading, 9).padding(.trailing, 4).frame(height: 40)
        .glass(Capsule())
        .padding(.horizontal, 40)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("myclock.small")
    }

    private func act(_ t: MyClockTarget) {
        center.dismiss(t)
        switch t.kind {
        case .morning: router.openTasks(.morning)
        case .night:
            model.startNight()
            router.openTasks(.nightRun)
        case .belongings: router.openTasks(.belongings)
        case .event: router.openRunning(occurrenceId: t.ref)
        case .task:
            guard let task = model.tasks.first(where: { $0.id == t.ref }) else { return }
            if task.kind == .do && task.status == .notStarted { model.startTask(task, router: router) } else { router.open(.task(task.id)) }
        }
    }
}
