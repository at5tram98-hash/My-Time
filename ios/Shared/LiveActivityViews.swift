import SwiftUI
import AppIntents
#if canImport(ActivityKit)
import ActivityKit
#endif

// ロック画面・ダイナミックアイランドの表示の部品（アプリと Widget Extension の両方で使う。アプリでは設定のプレビューに使う）

// MARK: - 表示の段階
//
// アプリが止まっていても表示が嘘にならないように、段階は「時間で必ず決まるもの」だけで決める。
//  before ：開始前（staleDate＝開始時刻）
//  started：開始前の内容のまま開始時刻を過ぎた。終わりの時刻に描き直されないので「授業中」とは言わず、終わる時刻を出す
//  active ：アプリが進行中と確かめたもの（staleDate＝終了時刻）。終了時刻を過ぎて stale になったら「終了」
//  due    ：時刻の合図だけのもの（チェックポイント・朝の10分前など）が、その時刻になった
//  run    ：朝・清掃・タスクなど、自分で進めているもの（経過時間）。古くなっても経過は正しいので「終了」にしない
// 残り時間は秒ではなく分の単位（iOS 18 以降）。それより前は OS の秒タイマー。

enum Phase {
    case before, started, active, due, ended, run
    /// 始まっていて、まだ終わっていない
    var inProgress: Bool { self == .started || self == .active }
}

/// 終わりが無く、その時刻を知らせるだけのもの（終わりと数え下げの先が同じ）
func isTimeMark(_ s: MyTimeActivityAttributes.ContentState) -> Bool {
    guard let to = s.countdownTo, let e = s.endsAt else { return false }
    return e <= to
}

func phase(_ s: MyTimeActivityAttributes.ContentState, stale: Bool) -> Phase {
    let raw = s.phase ?? (s.elapsedFrom != nil ? "run" : "before")
    if raw == "run" { return s.quiet == true && stale && (s.plannedEnd ?? .distantFuture) <= .now ? .ended : .run }
    if isTimeMark(s) {
        let passed = s.countdownTo.map { $0 <= .now } ?? false
        return stale || passed || raw == "active" ? .due : .before
    }
    if raw == "active" { return stale ? .ended : .active }
    if !stale { return .before }
    // 開始を過ぎた：終わりを過ぎていれば終了、そうでなければ進行中のはず
    if let e = s.endsAt, e <= .now { return .ended }
    return .started
}

/// 出す直前に整える。移動は区間ごとに古くなるので、着くまでは「終了」にせず、残りの区間から出し直す
func displayState(_ s: MyTimeActivityAttributes.ContentState, stale: Bool) -> MyTimeActivityAttributes.ContentState {
    guard stale, let arrive = s.arriveAt else { return s }
    var x = s
    x.arriveAt = nil
    x.endsAt = arrive
    guard arrive > .now else { return x }
    x.phase = "before"
    guard let legs = s.legs, let first = legs.first else { return x }
    x.countdownTo = first.depart
    x.title = "移動中"
    // 区間の境目ちょうどに描かれることがあるので、1秒だけ先を見る
    let t = Date.now.addingTimeInterval(1)
    if let c = legs.first(where: { $0.ride && $0.depart <= t && t < $0.arrive }) {
        x.headline = c.arrive.timeIntervalSince(t) <= 180 && !c.to.isEmpty
            ? "\(c.to)で降りる \(clockText(c.arrive))" : "\(c.to) \(clockText(c.arrive))着"
        x.endsAt = c.arrive
        x.compactLeading = String(c.to.prefix(5))
    } else if let n = legs.first(where: { $0.ride && $0.depart > t }) {
        x.headline = "\(n.from) \(clockText(n.depart))発"
        x.compactLeading = String(n.from.prefix(5))
    } else {
        x.headline = "\(clockText(arrive))着"
        x.compactLeading = clockText(arrive)
    }
    return x
}

/// 実行中のタスクの予定の終わり。まだ来ていなければ、経過ではなく残りを数える（一時停止中・過ぎたあとは経過）
func remainingEnd(_ s: MyTimeActivityAttributes.ContentState) -> Date? {
    guard s.pausedElapsed == nil, let e = s.plannedEnd, e > .now else { return nil }
    return e
}

/// 時刻（アプリの表示と同じ「9:05」の形）
func clockText(_ d: Date) -> String {
    let c = Calendar.current.dateComponents([.hour, .minute], from: d)
    return "\(c.hour ?? 0):" + String(format: "%02d", c.minute ?? 0)
}

func accent(_ s: MyTimeActivityAttributes.ContentState) -> Color {
    let (r, g, b) = HexColor.rgb(s.tint)
    return Color(red: r, green: g, blue: b)
}

/// 種類の名前（段階に合わせる。始まった授業を「次の授業」と言わない）
func kindLabel(_ k: String, _ p: Phase, _ s: MyTimeActivityAttributes.ContentState) -> String {
    if let name = s.kindName { return name }
    switch k {
    case "classNext": return p == .before ? "次の授業" : "授業"
    case "shift": return "バイト"
    case "morning": return "朝の準備"
    case "cleaning": return "清掃"
    case "study": return "勉強"
    case "transit": return p.inProgress || p == .ended ? "移動" : "出発"
    case "checkpoint": return "チェックポイント"
    case "event": return "予定"
    default: return "タスク"
    }
}

/// 段階の言葉（色だけに頼らない）
func phaseLabel(_ k: String, _ p: Phase, _ s: MyTimeActivityAttributes.ContentState) -> String {
    if s.layout == "bring" { return p == .before ? "出発まで" : "出発" }
    switch p {
    case .before: return k == "shift" ? "出勤まで" : k == "transit" ? "出発まで" : k == "classNext" || k == "event" ? "開始まで" : "あと"
    case .started:
        guard let e = s.endsAt else { return "開始済み" }
        return clockText(e) + (k == "transit" ? "着" : "まで")
    case .active: return k == "shift" ? "勤務中" : k == "classNext" ? "授業中" : k == "transit" ? "移動中" : k == "event" ? "終わるまで" : "進行中"
    case .due: return k == "shift" ? "出勤" : k == "transit" ? "出発" : k == "checkpoint" ? "予定の" : "開始"
    case .ended: return ""  // 右の「終了」だけにする（同じ言葉を2つ並べない）
    case .run: return s.quiet == true ? "終わり" : remainingEnd(s) != nil ? "残り" : s.pausedElapsed != nil ? "ここまで" : "経過"
    }
}

/// アイコンと文字の間を詰めたラベル（島とロック画面は幅が狭いので、標準の広い間隔を使わない）
struct LiveLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 5) { configuration.icon.imageScale(.small); configuration.title }
    }
}

// MARK: - 状態の札（小テスト・延長・一時停止などは色を変えて目に入るように）

func statusTint(_ text: String) -> Color {
    if text.contains("小テスト") || text.contains("延長") || text.contains("超過") { return .orange }
    if text.contains("一時停止") { return .yellow }
    if text.contains("まもなく") { return .red }
    return .secondary
}

struct LiveStatusPill: View {
    var text: String
    var body: some View {
        let c = statusTint(text)
        Text(text)
            .font(.caption2.weight(.bold))
            .foregroundStyle(c == .secondary ? Color.secondary : c)
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(Capsule().fill((c == .secondary ? Color.gray : c).opacity(0.18)))
            .lineLimit(1).fixedSize()
    }
}

/// いまの段階で出す札（終わった・始まったあとに「まもなく」などを残さない）
func statusText(_ s: MyTimeActivityAttributes.ContentState, _ p: Phase) -> String? {
    guard let t = s.status, p != .ended else { return nil }
    return t == "まもなく" && p != .before ? nil : t
}

/// 終わった時刻の言い方（「11:09に終わりました」。時刻の合図は「7:00になりました」）
func endedText(_ k: String, _ p: Phase, _ s: MyTimeActivityAttributes.ContentState) -> String? {
    guard let e = s.endsAt else { return nil }
    return clockText(e) + (p == .due ? "になりました" : k == "transit" ? "に着く予定でした" : "に終わりました")
}

/// いちばん大きく出す文字。時刻の合図だけのものは、その時刻になったことを出す
func mainText(_ k: String, _ p: Phase, _ s: MyTimeActivityAttributes.ContentState) -> String? {
    if p == .ended { return nil }
    if p == .due, s.headline == nil || k == "checkpoint" || k == "morning" { return endedText(k, p, s) }
    return s.headline == s.title ? nil : s.headline
}

/// オンライン会議のリンク（地図の経路ではない）
func isMeeting(_ url: String) -> Bool { url.hasPrefix("mytime://meeting/") }

/// いま押せるリンク。経路は出発・開始まで（移動は着くまで）、会議は終わるまで
func liveLink(_ s: MyTimeActivityAttributes.ContentState, _ p: Phase) -> URL? {
    guard let r = s.routeURL, p != .ended else { return nil }
    let usable = isMeeting(r) || p == .before || p == .due || (p.inProgress && s.legs != nil)
    return usable ? URL(string: r) : nil
}

/// 経路・会議のボタン。高さを取らないよう、見出しや区間の行の右に置く
struct LiveLinkButton: View {
    var state: MyTimeActivityAttributes.ContentState
    var phase: Phase
    /// 文字を出さない丸（区間の行の右）
    var iconOnly = false
    var body: some View {
        if let u = liveLink(state, phase) {
            let meeting = isMeeting(u.absoluteString)
            let symbol = meeting ? "video.fill" : "arrow.triangle.turn.up.right.diamond.fill"
            Link(destination: u) {
                HStack(spacing: 4) {
                    Image(systemName: symbol).foregroundStyle(accent(state))
                    if !iconOnly { Text(meeting ? "参加" : "経路").foregroundStyle(.primary) }
                }
                .font(.footnote.weight(.semibold))
                .padding(.horizontal, iconOnly ? 0 : 12)
                .frame(minWidth: 30).frame(height: 30)
                .background(Capsule().fill(accent(state).opacity(0.25)))
            }
            .fixedSize()
        }
    }
}

/// 次に続くもの（授業中の「次の授業」など）
struct AfterLine: View {
    var state: MyTimeActivityAttributes.ContentState
    var body: some View {
        if let a = state.after {
            Label("次：\(a)", systemImage: "arrow.turn.down.right")
                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                .id("after-\(a)").transition(.push(from: .bottom))
        }
    }
}

// MARK: - 進み具合（済んだ分とスキップした分を塗り分け）

struct StepProgress: View {
    var state: MyTimeActivityAttributes.ContentState
    var body: some View {
        let total = max(1, state.progressTotal ?? 1)
        let done = min(total, state.progressDone ?? 0)
        let skipped = min(done, state.progressSkipped ?? 0)
        GeometryReader { g in
            let w = g.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(accent(state).opacity(0.2))
                // 済んだ分（スキップを除く）＋スキップした分（縞のように薄く）
                HStack(spacing: 0) {
                    Rectangle().fill(accent(state)).frame(width: w * CGFloat(done - skipped) / CGFloat(total))
                    Rectangle().fill(accent(state).opacity(0.45)).frame(width: w * CGFloat(skipped) / CGFloat(total))
                }
                .clipShape(Capsule())
            }
        }
        .frame(height: 5)
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: done)
    }
}

/// 「スキップ1」のような短い補足（無ければ空）
func skippedText(_ s: MyTimeActivityAttributes.ContentState) -> String? {
    guard let k = s.progressSkipped, k > 0 else { return nil }
    return "スキップ\(k)"
}

// MARK: - 残り・経過の時間（分の単位）

struct TimeValue: View {
    var state: MyTimeActivityAttributes.ContentState
    var stale: Bool
    /// Compact（狭い所）では一番大きい単位だけ（「2時間」「45分」）
    var compact = false
    var body: some View {
        let p = phase(state, stale: stale)
        switch p {
        case .before:
            if let to = state.countdownTo { MinuteCountdown(from: .now, to: to, compact: compact) } else { Text("—") }
        case .started, .active:
            if let s = state.countdownTo, let e = state.endsAt, e > s { MinuteCountdown(from: s, to: e, compact: compact) }
            else if let e = state.endsAt { MinuteCountdown(from: .now, to: e, compact: compact) }
            else { Text("進行中") }
        case .run:
            if state.quiet == true, let end = state.plannedEnd { Text(clockText(end)) } else if let paused = state.pausedElapsed {
                Text(Duration.seconds(paused).formatted(.time(pattern: paused >= 3600 ? .hourMinute : .minuteSecond)))
            } else if let end = remainingEnd(state) {
                MinuteCountdown(from: .now, to: end, compact: compact)
            } else if let from = state.elapsedFrom {
                MinuteStopwatch(from: from, compact: compact)
            } else { Text("—") }
        case .due:
            Text(compact ? "時刻" : "時刻です")
        case .ended:
            Text("終了")
        }
    }
}

/// 分の単位のカウントダウン（0 で止まる）
struct MinuteCountdown: View {
    var from: Date
    var to: Date
    var compact = false
    var body: some View {
        if #available(iOS 18.0, *) {
            Text(.currentDate, format: .timer(countingDownIn: min(from, to)..<to, showsHours: true, maxFieldCount: compact ? 1 : 2, maxPrecision: .seconds(60)))
        } else {
            Text(timerInterval: min(from, to)...to, countsDown: true, showsHours: true)
        }
    }
}

struct MinuteStopwatch: View {
    var from: Date
    var compact = false
    var body: some View {
        if #available(iOS 18.0, *) {
            Text(.currentDate, format: .stopwatch(startingAt: from, showsHours: true, maxFieldCount: compact ? 1 : 2, maxPrecision: .seconds(60)))
        } else {
            Text(timerInterval: from...Date.distantFuture, countsDown: false, showsHours: true)
        }
    }
}

// MARK: - 時間の進み具合（OS が自動で動かす。アプリが止まっていても進む）

/// 進行中：開始から終了までの帯が時間とともに伸びる。開始前：出発・開始までの残りが縮む（直前の1時間）
struct TimeProgressBar: View {
    var state: MyTimeActivityAttributes.ContentState
    var stale: Bool
    var body: some View {
        let p = phase(state, stale: stale)
        Group {
            if p.inProgress, let s = state.countdownTo, let e = state.endsAt, e > s {
                ProgressView(timerInterval: s...e, countsDown: false) { EmptyView() } currentValueLabel: { EmptyView() }
            } else if p == .run, let s = state.startedAt, let e = remainingEnd(state), e > s {
                ProgressView(timerInterval: s...e, countsDown: false) { EmptyView() } currentValueLabel: { EmptyView() }
            } else if p == .before, let to = state.countdownTo, to > .now {
                ProgressView(timerInterval: to.addingTimeInterval(-3600)...to, countsDown: true) { EmptyView() } currentValueLabel: { EmptyView() }
            }
        }
        .progressViewStyle(.linear)
        .tint(accent(state))
        .labelsHidden()
    }
}

/// 小さな丸の進み具合（ダイナミックアイランドの右）
struct TimeRing: View {
    var state: MyTimeActivityAttributes.ContentState
    var stale: Bool
    var body: some View {
        let p = phase(state, stale: stale)
        if p.inProgress, let s = state.countdownTo, let e = state.endsAt, e > s {
            ProgressView(timerInterval: s...e, countsDown: true) { EmptyView() } currentValueLabel: { EmptyView() }
                .progressViewStyle(.circular).tint(accent(state)).frame(width: 18, height: 18)
        } else if p == .run, let s = state.startedAt, let e = remainingEnd(state), e > s {
            ProgressView(timerInterval: s...e, countsDown: true) { EmptyView() } currentValueLabel: { EmptyView() }
                .progressViewStyle(.circular).tint(accent(state)).frame(width: 18, height: 18)
        }
    }
}

// MARK: - 小さい表示（ダイナミックアイランドの左右。片側に使える幅は52〜62ptほど）

/// 左：アイコンと短い識別子。幅は中身に合わせる（広げると、アイコンだけのときに島が間延びする）
struct CompactLeading: View {
    var state: MyTimeActivityAttributes.ContentState
    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: state.symbol).font(.footnote.weight(.semibold)).foregroundStyle(accent(state))
            if let l = state.compactLeading, !l.isEmpty {
                Text(l).font(.caption.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7).monospacedDigit()
            }
        }
    }
}

/// 右：短い時間か進み具合。進行中は、残りが減っていく小さな丸を添える（OS が動かす）
struct CompactTrailing: View {
    var state: MyTimeActivityAttributes.ContentState
    var stale: Bool
    var body: some View {
        let p = phase(state, stale: stale)
        HStack(spacing: 4) {
            if let t = state.compactTrailing, p == .run {
                Text(t).contentTransition(.numericText())
            } else if p == .due || p == .ended {
                TimeValue(state: state, stale: stale, compact: true)
            } else {
                // 動く時間の文字だけは幅を広めに取るので、上限を決めて中で右ぞろえにする
                TimeValue(state: state, stale: stale, compact: true)
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: 46, alignment: .trailing)
            }
            TimeRing(state: state, stale: stale)
        }
        .font(.caption.weight(.semibold)).monospacedDigit()
        .foregroundStyle(accent(state))
        .lineLimit(1).minimumScaleFactor(0.75)
        .padding(.trailing, 1)
    }
}

/// 詳細スケジュールの「いま」「次」
struct SubScheduleLine: View {
    var state: MyTimeActivityAttributes.ContentState
    var body: some View {
        if state.subNow != nil || state.subNext != nil {
            HStack(spacing: 6) {
                if let n = state.subNow {
                    Label(n, systemImage: "smallcircle.filled.circle").font(.caption.weight(.semibold)).foregroundStyle(accent(state))
                        .lineLimit(1)
                        .contentTransition(.opacity)
                        .id("now-\(n)")
                        .transition(.push(from: .bottom))
                }
                if let x = state.subNext {
                    Text("次：\(x)").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        .id("next-\(x)")
                        .transition(.push(from: .bottom))
                }
                Spacer(minLength: 0)
            }
        }
    }
}

// MARK: - 移動の段取り（区間を時刻の順に。まだ来ていない区間には残りの分を出す）

struct LegsList: View {
    var state: MyTimeActivityAttributes.ContentState
    var limit = 4
    var body: some View {
        if let legs = state.legs, !legs.isEmpty {
            // 終わった区間は出さない（アプリが更新したとき）。乗り物の区間を目立たせる
            let rest = legs.filter { $0.arrive > .now }
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array((rest.isEmpty ? legs : rest).prefix(limit).enumerated()), id: \.offset) { _, l in
                    HStack(spacing: 6) {
                        Image(systemName: l.symbol).font(.caption.weight(.bold))
                            .foregroundStyle(l.ride ? accent(state) : .secondary)
                            .frame(width: 18)
                        Text(clockText(l.depart)).font(.caption.weight(.semibold)).monospacedDigit().fixedSize()
                        // 乗る所→降りる所を優先して見せる。路線名は余りがあるときだけ
                        Text(l.ride ? "\(l.from) → \(l.to)" : "\(l.to)へ").font(.caption.weight(l.ride ? .bold : .regular)).lineLimit(1)
                            .minimumScaleFactor(0.8).layoutPriority(1)
                        if let line = l.line { Text(line).font(.caption2).foregroundStyle(.secondary).lineLimit(1).layoutPriority(-1) }
                        Spacer(minLength: 2)
                        if l.depart > .now {
                            MinuteCountdown(from: .now, to: l.depart, compact: true)
                                .font(.caption2.weight(.semibold)).monospacedDigit().foregroundStyle(accent(state))
                                .lineLimit(1).fixedSize()
                        }
                    }
                    .transition(.push(from: .bottom))
                }
            }
        }
    }
}

// MARK: - 種類ごとの配置

/// 何を主役にするか。種類ごとに、いちばん知りたいものが違う
enum LiveLayout: String {
    /// 持ち物（残りの品）・移動（いつどこから乗るか）・実行中（名前と残り）・工程（朝・夜・清掃：いまの1つ）
    case bring, transit, running, steps
    /// 授業（教室）・勤務（出勤と退勤）・ふつうの予定（名前と場所）・時刻の合図
    case lesson, shift, event, mark
}

/// 配置を決める。前の版が作った表示（layout が無い）は、種類と中身から決める
func liveLayout(_ k: String, _ s: MyTimeActivityAttributes.ContentState) -> LiveLayout {
    if s.layout == "night" { return .steps }
    if let l = s.layout.flatMap({ LiveLayout(rawValue: $0) }) { return l }
    if let total = s.progressTotal, total > 0 { return .steps }
    switch k {
    case "classNext": return .lesson
    case "shift": return .shift
    case "transit": return .transit
    case "event": return .event
    case "task", "study", "cleaning": return .running
    default: return .mark
    }
}

/// 持ち物の残り（丸と名前。2列）
struct BringList: View {
    var state: MyTimeActivityAttributes.ContentState
    var limit = 4
    var body: some View {
        let all = state.items ?? []
        let shown = Array(all.prefix(limit))
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(stride(from: 0, to: shown.count, by: 2)), id: \.self) { i in
                HStack(spacing: 10) {
                    item(shown[i])
                    if i + 1 < shown.count { item(shown[i + 1]) } else { Color.clear.frame(maxWidth: .infinity, maxHeight: 1) }
                }
            }
        }
        .font(.subheadline)
    }
    private func item(_ name: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "circle").font(.caption).foregroundStyle(accent(state))
            Text(name).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// 工程の区切りの見える帯（済み・スキップ・いま・これから）。多いときは1本の帯
struct StepSegments: View {
    var state: MyTimeActivityAttributes.ContentState
    var body: some View {
        let total = state.progressTotal ?? 0, done = state.progressDone ?? 0
        if total > 1 && total <= 14 {
            HStack(spacing: 3) {
                ForEach(0..<total, id: \.self) { i in
                    Capsule().fill(i < done ? accent(state) : i == done ? accent(state).opacity(0.55) : Color.secondary.opacity(0.25))
                }
            }
            .frame(height: 5)
        } else {
            StepProgress(state: state)
        }
    }
}

/// 操作のボタンの列。朝・夜は 一時停止・スキップ・完了、実行中は 一時停止・完了
struct LiveButtons: View {
    var kind: String
    var state: MyTimeActivityAttributes.ContentState
    var phase: Phase
    /// ダイナミックアイランド（低い）
    var small = false

    var body: some View {
        if phase == .run, let token = state.token {
            let paused = state.pausedElapsed != nil
            if state.canComplete {
                HStack(spacing: 8) {
                    if state.layout == "night" {
                        Button(intent: NightStepIntent(action: "pause:\(token)")) { pauseMark(paused) }.tint(.gray)
                        Button(intent: NightStepIntent(action: "skip:\(token)")) { wide("スキップ", nil) }.tint(.gray)
                        Button(intent: NightStepIntent(action: "complete:\(token)")) { wide("完了", "checkmark") }.tint(accent(state))
                    } else {
                        Button(intent: MorningStepIntent(action: "pause:\(token)")) { pauseMark(paused) }.tint(.gray)
                        Button(intent: MorningStepIntent(action: "skip:\(token)")) { wide("スキップ", nil) }.tint(.gray)
                        Button(intent: MorningStepIntent(action: "complete:\(token)")) { wide("完了", "checkmark") }.tint(accent(state))
                    }
                }
                .modifier(LiveButtonLook(small: small))
            } else if kind == "task" || kind == "study" {
                HStack(spacing: 8) {
                    if state.canPause == true {
                        Button(intent: TaskPauseIntent(taskId: token, resume: paused)) { wide(paused ? "再開" : "一時停止", paused ? "play.fill" : "pause.fill") }.tint(.gray)
                    }
                    Button(intent: FinishTaskIntent(taskId: token)) { wide("完了", "checkmark") }.tint(accent(state))
                }
                .modifier(LiveButtonLook(small: small))
            }
        }
    }

    private func pauseMark(_ paused: Bool) -> some View {
        Image(systemName: paused ? "play.fill" : "pause.fill").accessibilityLabel(paused ? "再開" : "一時停止")
    }
    @ViewBuilder
    private func wide(_ title: String, _ symbol: String?) -> some View {
        HStack(spacing: 5) {
            if let symbol { Image(systemName: symbol).imageScale(.small) }
            Text(title)
        }
        .frame(maxWidth: .infinity)
    }
}

private struct LiveButtonLook: ViewModifier {
    var small: Bool
    func body(content: Content) -> some View {
        content.font((small ? Font.caption : .subheadline).weight(.semibold)).lineLimit(1).buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
    }
}

/// 工程の数と次（「全11工程中 4工程目」「次：着替え」）
struct StepCountLine: View {
    var kind: String
    var state: MyTimeActivityAttributes.ContentState
    var short = false
    var body: some View {
        let total = state.progressTotal ?? 0, done = state.progressDone ?? 0
        HStack(spacing: 6) {
            Text(!state.canComplete ? "\(done)/\(total)" : short ? "\(min(total, done + 1))/\(total)" : "全\(total)工程中 \(min(total, done + 1))工程目")
                .fontWeight(.semibold).monospacedDigit().contentTransition(.numericText()).fixedSize()
            if let sk = skippedText(state) { Text(sk).foregroundStyle(.secondary).fixedSize() }
            Spacer(minLength: 4)
            if let n = state.next {
                Text("次：\(n)").foregroundStyle(.secondary).lineLimit(1).id(n).transition(.push(from: .bottom))
            }
        }
        .font(.caption)
    }
}

// MARK: - 拡張表示の下段

/// 開いたダイナミックアイランドの下。高さに限りがある（はみ出すと切れる）ので、3段までにする
struct ExpandedBottom: View {
    var kind: String
    var state: MyTimeActivityAttributes.ContentState
    var stale: Bool
    var body: some View {
        let p = phase(state, stale: stale)
        VStack(alignment: .leading, spacing: 6) {
            if p == .ended {
                titleLine(p)
                if let t = endedText(kind, p, state) { Text(t).font(.footnote).foregroundStyle(.secondary) }
            } else {
                switch liveLayout(kind, state) {
                case .bring:
                    BringList(state: state, limit: 4)
                    TimeProgressBar(state: state, stale: stale)
                case .steps:
                    StepSegments(state: state)
                    StepCountLine(kind: kind, state: state, short: true)
                    LiveButtons(kind: kind, state: state, phase: p, small: true)
                case .running:
                    if let d = state.detail { Text(d).font(.caption).foregroundStyle(.secondary).lineLimit(1).monospacedDigit() }
                    TimeProgressBar(state: state, stale: stale)
                    LiveButtons(kind: kind, state: state, phase: p, small: true)
                case .transit:
                    titleLine(p)
                    if (state.legs ?? []).isEmpty {
                        TimeProgressBar(state: state, stale: stale)
                        lineRow(p)
                    } else {
                        HStack(spacing: 8) {
                            LegsList(state: state, limit: 2)
                            LiveLinkButton(state: state, phase: p, iconOnly: true)
                        }
                    }
                case .shift:
                    ShiftSpan(state: state, stale: stale)
                    lineRow(p)
                case .lesson, .event, .mark:
                    titleLine(p)
                    TimeProgressBar(state: state, stale: stale)
                    lineRow(p)
                }
            }
        }
        .labelStyle(LiveLabelStyle())
        .padding(.horizontal, 4)
    }

    /// 名前（中央に別のものを出しているとき）と時刻・状態
    private func titleLine(_ p: Phase) -> some View {
        HStack(spacing: 6) {
            if mainText(kind, p, state) != nil { Text(state.title).font(.subheadline.weight(.semibold)).lineLimit(1).layoutPriority(1) }
            if let d = state.detail { Text(d).font(.caption).foregroundStyle(.secondary).lineLimit(1).monospacedDigit() }
            Spacer(minLength: 0)
            if let st = statusText(state, p) { LiveStatusPill(text: st) }
        }
    }

    /// 「いま／次」の行。経路・会議のボタンは同じ行の右に置く（別の行にすると高さの上限を超える）
    @ViewBuilder
    private func lineRow(_ p: Phase) -> some View { LiveLineRow(state: state, phase: p) }
}

/// 「いま／次」か、この後の予定。右に経路・会議のボタン
struct LiveLineRow: View {
    var state: MyTimeActivityAttributes.ContentState
    var phase: Phase
    var body: some View {
        let hasSub = state.subNow != nil || state.subNext != nil
        if hasSub || state.after != nil || liveLink(state, phase) != nil {
            HStack(spacing: 8) {
                if hasSub {
                    SubScheduleLine(state: state)
                } else {
                    AfterLine(state: state)
                    Spacer(minLength: 0)
                }
                LiveLinkButton(state: state, phase: phase)
            }
        }
    }
}

/// 勤務：出勤と退勤の時刻を左右に、その間を帯でつなぐ
struct ShiftSpan: View {
    var state: MyTimeActivityAttributes.ContentState
    var stale: Bool
    var body: some View {
        if let s = state.countdownTo {
            HStack(spacing: 12) {
                edge("出勤", s, .leading)
                TimeProgressBar(state: state, stale: stale).frame(maxWidth: .infinity)
                if let e = state.endsAt, e > s { edge("退勤", e, .trailing) }
            }
        }
    }
    private func edge(_ label: String, _ d: Date, _ side: HorizontalAlignment) -> some View {
        VStack(alignment: side, spacing: 0) {
            Text(label).font(.caption2).foregroundStyle(.secondary)
            Text(clockText(d)).font(.system(.title3, design: .rounded).weight(.semibold)).monospacedDigit()
        }
        .fixedSize()
    }
}

// MARK: - ロック画面

/// ロック画面の表示は高さ160ptまで（超えると下が切れる）。
/// 上の1行（種類・状態・残りの名前）と右の時間は共通。その下は、種類ごとに主役を変える
struct LockScreenView: View {
    var kind: String
    var state: MyTimeActivityAttributes.ContentState
    var stale: Bool

    var body: some View {
        let p = phase(state, stale: stale)
        VStack(alignment: .leading, spacing: 6) {
            header(p)
            if p == .ended { ended(p) } else { content(p) }
        }
        .labelStyle(LiveLabelStyle())
        .padding(.horizontal, 16).padding(.vertical, 12)
        // 文字を大きくしている iPhone でも160ptに収める
        .dynamicTypeSize(...DynamicTypeSize.large)
        .animation(.spring(response: 0.5, dampingFraction: 0.8), value: state)
        // 壁紙に左右されないよう、背景は OS の素材にまかせ、文字は標準の色（高いコントラスト）
        .foregroundStyle(.primary)
        .accessibilityElement(children: .contain)
    }

    private func header(_ p: Phase) -> some View {
        HStack(spacing: 6) {
            Image(systemName: p == .ended ? "checkmark.circle.fill" : state.symbol)
                .font(.footnote.weight(.semibold)).foregroundStyle(accent(state)).contentTransition(.symbolEffect(.replace))
            Text(kindLabel(kind, p, state)).font(.footnote.weight(.semibold)).foregroundStyle(.secondary).lineLimit(1)
            if let st = statusText(state, p), st != kindLabel(kind, p, state) { LiveStatusPill(text: st) }
            Spacer(minLength: 6)
            if p != .ended { Text(phaseLabel(kind, p, state)).font(.footnote).foregroundStyle(.secondary).monospacedDigit().lineLimit(1) }
        }
        .frame(height: 18)
    }

    /// 主役の文字と、右に残り・経過
    private func hero(_ text: String, _ p: Phase, size: CGFloat = 26) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(text).font(.system(size: size, weight: .semibold, design: .rounded)).lineLimit(1).minimumScaleFactor(0.65)
                .id(text).transition(.push(from: .bottom))
            Spacer(minLength: 0)
            TimeValue(state: state, stale: stale)
                .font(.system(size: 24, weight: .semibold, design: .rounded)).monospacedDigit()
                .foregroundStyle(state.pausedElapsed != nil ? Color.secondary : accent(state))
                .multilineTextAlignment(.trailing).lineLimit(1).minimumScaleFactor(0.7)
                .frame(maxWidth: 124, alignment: .trailing)
        }
    }

    /// 補足の1行（名前・時刻）
    private func caption(_ name: String?, _ detail: String?) -> some View {
        HStack(spacing: 8) {
            if let name { Text(name).font(.subheadline.weight(.semibold)).lineLimit(1).layoutPriority(1) }
            if let detail { Text(detail).font(.subheadline).foregroundStyle(.secondary).lineLimit(1).monospacedDigit() }
        }
    }

    @ViewBuilder
    private func content(_ p: Phase) -> some View {
        let main = mainText(kind, p, state)
        switch liveLayout(kind, state) {
        case .bring:
            hero(state.headline ?? state.title, p)
            if (state.items ?? []).isEmpty { caption(nil, state.detail) } else {
                BringList(state: state)
                TimeProgressBar(state: state, stale: stale)
            }
        case .steps:
            hero(state.headline ?? state.title, p)
            StepSegments(state: state)
            StepCountLine(kind: kind, state: state)
            LiveButtons(kind: kind, state: state, phase: p)
        case .running:
            hero(state.title, p, size: 22)
            TimeProgressBar(state: state, stale: stale)
            if let d = state.detail { Text(d).font(.caption).foregroundStyle(.secondary).monospacedDigit() }
            LiveButtons(kind: kind, state: state, phase: p)
        case .transit:
            hero(main ?? state.title, p, size: (state.legs ?? []).isEmpty ? 28 : 22)
            if (state.legs ?? []).isEmpty {
                caption(main == nil ? nil : state.title, state.detail)
                TimeProgressBar(state: state, stale: stale)
                LiveLineRow(state: state, phase: p)
            } else {
                caption(main == nil ? nil : state.title, state.detail)
                HStack(spacing: 8) {
                    LegsList(state: state, limit: 2)
                    LiveLinkButton(state: state, phase: p, iconOnly: true)
                }
            }
        case .lesson:
            hero(main ?? state.title, p, size: 28)
            caption(main == nil ? nil : state.title, state.detail)
            TimeProgressBar(state: state, stale: stale)
            LiveLineRow(state: state, phase: p)
        case .shift:
            hero(state.title, p, size: 22)
            ShiftSpan(state: state, stale: stale)
            LiveLineRow(state: state, phase: p)
        case .event:
            hero(state.title, p, size: 24)
            caption(main, state.detail)
            TimeProgressBar(state: state, stale: stale)
            LiveLineRow(state: state, phase: p)
        case .mark:
            hero(main ?? state.title, p, size: 32)
            caption(main == nil ? nil : state.title, state.detail)
            TimeProgressBar(state: state, stale: stale)
        }
    }

    /// 終わったあと：名前と終わった時刻だけ
    @ViewBuilder
    private func ended(_ p: Phase) -> some View {
        Text(state.title).font(.title3.weight(.semibold)).lineLimit(1)
        if let t = endedText(kind, p, state) { Text(t).font(.subheadline).foregroundStyle(.secondary).monospacedDigit() }
    }
}
