import SwiftUI
import MyTimeCore

// MARK: - 開始前の数え下げ（アプリを開いているとき）
//
// 3分前：下に小さく／1分前：大きなカード／10秒前：強い色と大きな数字／0秒：「時間です」。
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

/// 数え下げの表示。compact はシートや実行中の画面の上（操作のじゃまをしない小さい形のまま、色だけ強くする）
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
                    if compact || stage == .early { small(t, left: left, stage: stage) } else if stage != .idle { large(t, left: left, stage: stage) }
                }
                .frame(maxWidth: .infinity)
                .padding(.bottom, compact ? 12 : 84)
                .animation(Motion.sheet, value: stage)
            }
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    private func clock(_ left: Int) -> String { String(format: "%d:%02d", max(0, left) / 60, max(0, left) % 60) }

    private func small(_ t: MyClockTarget, left: Int, stage: CountdownStage) -> some View {
        let strong = stage >= .final
        return HStack(spacing: 10) {
            Image(systemName: t.symbol).font(.subheadline.weight(.semibold)).foregroundStyle(strong ? Color.white : t.tint)
            Text(t.title).font(.subheadline.weight(.medium)).lineLimit(1)
            Text(stage == .start ? "時間です" : clock(left)).font(.headline).monospacedDigit()
            Button { center.dismiss(t) } label: {
                Image(systemName: "xmark").font(.caption.weight(.bold)).foregroundStyle(strong ? Color.white : Color.secondary)
                    .frame(width: 32, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityLabel("閉じる").accessibilityIdentifier("myclock.close")
        }
        .foregroundStyle(strong ? Color.white : Color.primary)
        .padding(.leading, 16).padding(.trailing, 8).frame(height: 44)
        .background { if strong { Capsule().fill(Color.red) } }
        .glass(Capsule())
        .padding(.horizontal, 24)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("myclock.small")
    }

    private func large(_ t: MyClockTarget, left: Int, stage: CountdownStage) -> some View {
        let strong = stage >= .final
        let ink: Color = strong ? .white : .primary, sub: Color = strong ? .white : .secondary
        return VStack(spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: t.symbol).foregroundStyle(strong ? Color.white : t.tint)
                Text(t.title).lineLimit(1)
                Spacer(minLength: 8)
                Button { center.dismiss(t) } label: {
                    Image(systemName: "xmark").font(.subheadline.weight(.bold)).foregroundStyle(sub).frame(width: 40, height: 40).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityLabel("閉じる").accessibilityIdentifier("myclock.close")
            }
            .font(.headline).foregroundStyle(ink)
            Text(stage == .start ? "時間です" : "\(max(0, left))")
                .font(.system(size: stage == .start ? 52 : strong ? 128 : 84, weight: .bold, design: .rounded)).monospacedDigit()
                .foregroundStyle(ink).lineLimit(1).minimumScaleFactor(0.5)
                .contentTransition(.numericText(countsDown: true)).animation(Motion.value, value: left)
            Text(stage == .start ? t.subtitle : "秒後に開始").font(.subheadline).foregroundStyle(sub)
            Button { act(t) } label: {
                Text(t.action).font(.headline).frame(maxWidth: .infinity, minHeight: 50)
                    .foregroundStyle(strong ? Color.red : Color.white)
                    .background(strong ? Color.white : Color.accentColor, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            .buttonStyle(PressableStyle())
            .accessibilityIdentifier("myclock.action")
        }
        .padding(18)
        .background(strong ? Color.red : Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        .shadow(color: .black.opacity(0.18), radius: 20, y: 8)
        .padding(.horizontal, 12)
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
