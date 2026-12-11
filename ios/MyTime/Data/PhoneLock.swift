import Foundation
import SwiftUI
import MyTimeCore

/// 「スマホをロックする」：決めた時刻になったら、始めるまでアプリを開くたびに全面の画面を出し、数分おきに鳴らし続ける。
/// 朝（設定）・夜（夜の画面）・タスクと予定（入力の画面の切り替え、extra.lockPhone）に使える。
/// iOS では他のアプリを止められないため（スクリーンタイムの許可が要る）、アプリの全面表示としつこい通知・アラームで促す。
struct LockTarget: Identifiable, Equatable {
    enum Kind: Equatable { case morning, night, task(String), event(String) }
    var id: String
    var kind: Kind
    var title: String
    var subtitle: String
    var symbol: String
    var tint: Color
    /// いつからロックしているか
    var since: EpochMs
    /// いつまで（過ぎたら自然に外れる）
    var until: EpochMs
    var actionTitle: String
}

enum PhoneLock {
    static let morningKey = "lock.morning"
    /// 鳴らし続ける間隔（分）と回数
    static let nagEvery = 2, nagCount = 15

    static func isLocked(_ extra: JSONValue?) -> Bool { extra?["lockPhone"]?.boolValue == true }

    // MARK: いまロックしているもの

    @MainActor
    static func current(model: AppModel, now: EpochMs) -> LockTarget? {
        windows(model: model, from: now - 6 * HOUR, to: now + 1).first { $0.since <= now && now < $0.until && !snoozed($0.id, now: now) }
    }

    /// これから（と今）のロックの時間帯。通知の予約にも使う
    @MainActor
    static func windows(model: AppModel, from: EpochMs, to: EpochMs) -> [LockTarget] {
        let t = model.time, now = model.now
        var out: [LockTarget] = []
        // 朝：準備を始める時刻から出発まで（今日まだ始めていない日）
        if Prefs.bool(morningKey, false) {
            for offset in 0...1 {
                let day = t.addDays(t.startOfDay(from), offset)
                guard let plan = model.morningPlanning(on: day).plan, plan.start < to, plan.leaveAt > from else { continue }
                let started = model.morning.active.map { t.isSameDay($0.startedAt, day) } ?? false
                    || model.morning.history.contains { t.isSameDay($0.startedAt, day) }
                if started && plan.start <= now { continue }
                out.append(LockTarget(id: "morning:\(day)", kind: .morning, title: "朝の準備を始めましょう",
                                      subtitle: "\(model.hm(plan.leaveAt))に出発です", symbol: "sunrise.fill", tint: .orange,
                                      since: plan.start, until: plan.leaveAt, actionTitle: "朝の準備を始める"))
            }
        }
        // 夜：始める時刻から3時間（今日まだ始めていない日）。始めたら終わるまで
        let n = model.night
        if n.lockPhone {
            if let run = n.active {
                out.append(LockTarget(id: "night-run:\(run.id)", kind: .night, title: "夜の準備の途中です",
                                      subtitle: run.current.map { "いま：\($0.name)" } ?? "", symbol: "moon.stars.fill", tint: .indigo,
                                      since: run.startedAt, until: run.startedAt + 4 * HOUR, actionTitle: "続ける"))
            } else if let m = n.startMinute {
                for offset in -1...1 {
                    let day = t.addDays(t.startOfDay(from), offset)
                    guard n.weekdays.contains(t.weekday(day)) else { continue }
                    let at = day + EpochMs(m) * MINUTE
                    guard at < to, at + 3 * HOUR > from else { continue }
                    if at <= now && n.history.contains(where: { $0.startedAt >= at - HOUR }) { continue }
                    out.append(LockTarget(id: "night:\(day)", kind: .night, title: "夜の準備を始めましょう",
                                          subtitle: "お風呂・炊飯器など \(n.enabledSteps.count)工程・約\(n.estimateMinutes())分", symbol: "moon.stars.fill", tint: .indigo,
                                          since: at, until: at + 3 * HOUR, actionTitle: "夜の準備を始める"))
                }
            }
        }
        // タスク：開始の時刻から、始めるまで（終わりの時刻まで）
        for task in model.tasks where isLocked(task.extra) && task.kind == .do && task.status == .notStarted && !task.isDone {
            guard let s = task.plannedStart else { continue }
            let until = task.plannedEnd ?? s + 2 * HOUR
            guard s < to, until > from else { continue }
            out.append(LockTarget(id: "task:\(task.id)@\(s)", kind: .task(task.id), title: "「\(task.title)」を始めましょう",
                                  subtitle: "\(model.hm(s))に始める予定です", symbol: "play.circle.fill", tint: .blue,
                                  since: s, until: until, actionTitle: "始める"))
        }
        // 予定：出発（無ければ開始の10分前）から、開始まで。「出発した」を押すまで
        for o in model.visibleEvents(from: from, to: to + 2 * HOUR) where isLocked(o.event.extra) && !o.event.allDay {
            let s = o.departureTime ?? o.start - 10 * MINUTE
            guard s < to, o.start > from, !UserDefaults.standard.bool(forKey: "lock.ack.\(o.id)") else { continue }
            out.append(LockTarget(id: "event:\(o.id)", kind: .event(o.id), title: o.departureTime != nil ? "出発の時刻です" : "もうすぐ「\(o.title)」です",
                                  subtitle: "\(o.title)・\(model.hm(o.start))に開始", symbol: "figure.walk.departure", tint: .orange,
                                  since: s, until: o.start, actionTitle: o.departureTime != nil ? "出発した" : "向かう"))
        }
        return out.sorted { $0.since < $1.since }
    }

    // MARK: 少しだけあとで（1回5分まで。その時間帯で2回まで）

    static func snoozed(_ id: String, now: EpochMs) -> Bool {
        let until = UserDefaults.standard.double(forKey: "lock.snooze.\(id)")
        return until > 0 && Double(now) < until
    }
    static func snoozeCount(_ id: String) -> Int { UserDefaults.standard.integer(forKey: "lock.snoozeCount.\(id)") }
    static func snooze(_ id: String, now: EpochMs) {
        UserDefaults.standard.set(Double(now + 5 * MINUTE), forKey: "lock.snooze.\(id)")
        UserDefaults.standard.set(snoozeCount(id) + 1, forKey: "lock.snoozeCount.\(id)")
    }

    // MARK: 決めた操作（始める）

    @MainActor
    static func act(_ target: LockTarget, model: AppModel, router: Router) {
        switch target.kind {
        case .morning:
            model.startMorning()
            router.openTasks(.morningRun)
        case .night:
            model.startNight()
            router.openTasks(.nightRun)
        case .task(let id):
            if let t = model.tasks.first(where: { $0.id == id }) { model.startTask(t, router: router) }
        case .event(let id):
            UserDefaults.standard.set(true, forKey: "lock.ack.\(id)")
            model.scheduleNotifications()
        }
    }
}

/// ロック中の全面の画面（閉じるには始めるしかない。5分だけあとで、は2回まで）
struct PhoneLockCover: View {
    var target: LockTarget
    var onAction: () -> Void
    var onSnooze: () -> Void
    @Environment(AppModel.self) private var model
    @State private var pulse = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let now = model.time.ms(ctx.date)
            let late = max(0, Int((now - target.since) / MINUTE))
            ZStack {
                LinearGradient(colors: [target.tint.opacity(0.95), .black], startPoint: .top, endPoint: .bottom).ignoresSafeArea()
                VStack(spacing: 18) {
                    Spacer()
                    Image(systemName: "lock.fill").font(.title2.weight(.bold)).foregroundStyle(.white.opacity(0.7))
                    Image(systemName: target.symbol).font(.system(size: 76, weight: .semibold)).foregroundStyle(.white)
                        .scaleEffect(pulse ? 1.06 : 0.96)
                        .animation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true), value: pulse)
                    Text(target.title).font(.system(size: 30, weight: .heavy, design: .rounded)).foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                    Text(target.subtitle).font(.headline).foregroundStyle(.white.opacity(0.85)).multilineTextAlignment(.center)
                    if late > 0 {
                        Text("\(late)分過ぎています").font(.title3.weight(.bold)).monospacedDigit()
                            .foregroundStyle(.white)
                            .padding(.horizontal, 14).padding(.vertical, 6)
                            .background(Capsule().fill(.red))
                            .contentTransition(.numericText())
                    }
                    Spacer()
                    Button(action: onAction) {
                        Label(target.actionTitle, systemImage: "play.fill")
                            .font(.title3.weight(.bold)).frame(maxWidth: .infinity).frame(height: 62)
                            .foregroundStyle(target.tint)
                            .background(Capsule().fill(.white))
                    }
                    .buttonStyle(PressableStyle())
                    .accessibilityIdentifier("lockAction")
                    let left = 2 - PhoneLock.snoozeCount(target.id)
                    Button(left > 0 ? "5分だけあとで（あと\(left)回）" : "これ以上あとにはできません", action: onSnooze)
                        .font(.subheadline.weight(.semibold)).foregroundStyle(.white.opacity(left > 0 ? 0.8 : 0.4))
                        .disabled(left <= 0)
                    Text("スマホをロックする：始めるまで、この画面と知らせが続きます").font(.caption).foregroundStyle(.white.opacity(0.55))
                        .multilineTextAlignment(.center)
                }
                .padding(.horizontal, 28).padding(.bottom, 24)
            }
        }
        .interactiveDismissDisabled()
        .onAppear { pulse = true }
        .sensoryFeedback(.warning, trigger: pulse)
    }
}
