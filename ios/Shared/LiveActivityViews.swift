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
    if raw == "run" { return .run }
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
        x.headline = "\(c.to)で降りる \(clockText(c.arrive))"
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
    switch p {
    case .before: return k == "shift" ? "出勤まで" : k == "transit" ? "出発まで" : k == "classNext" || k == "event" ? "開始まで" : "あと"
    case .started:
        guard let e = s.endsAt else { return "開始済み" }
        return clockText(e) + (k == "transit" ? "着" : "まで")
    case .active: return k == "shift" ? "勤務中" : k == "classNext" ? "授業中" : k == "transit" ? "移動中" : k == "event" ? "終わるまで" : "進行中"
    case .due: return k == "shift" ? "出勤" : k == "transit" ? "出発" : k == "checkpoint" ? "予定の" : "開始"
    case .ended: return ""  // 右の「終了」だけにする（同じ言葉を2つ並べない）
    case .run: return k == "study" ? "集中" : "経過"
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
            if let paused = state.pausedElapsed {
                Text(Duration.seconds(paused).formatted(.time(pattern: paused >= 3600 ? .hourMinute : .minuteSecond)))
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

// MARK: - 拡張表示の下段

struct ExpandedBottom: View {
    var kind: String
    var state: MyTimeActivityAttributes.ContentState
    var stale: Bool
    var body: some View {
        let p = phase(state, stale: stale)
        // ダイナミックアイランドは高さに限りがある（はみ出すと切れる）。
        // 補足の行・進み具合・最後の1つ（区間か「いま／次」と経路、またはボタンの1列）、の3段までにする
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                if state.headline != nil { Text(state.title).font(.subheadline.weight(.semibold)).lineLimit(1).layoutPriority(1) }
                if let d = state.detail { Text(d).font(.caption).foregroundStyle(.secondary).lineLimit(1).monospacedDigit() }
                Spacer(minLength: 0)
                // 次の工程は補足の行の右に置く（1行増やすと、下の「完了」のボタンが切れる）
                if let n = state.next {
                    Text("次：\(n)").font(.caption).foregroundStyle(.secondary).lineLimit(1).layoutPriority(1)
                        .id(n).transition(.push(from: .bottom))
                }
                if let st = statusText(state, p) { LiveStatusPill(text: st) }
            }
            if let done = state.progressDone, let total = state.progressTotal, total > 0 {
                HStack(spacing: 8) {
                    StepProgress(state: state)
                    if let sk = skippedText(state) { Text(sk).font(.caption2.weight(.semibold)).foregroundStyle(.secondary).fixedSize() }
                    Text(kind == "morning" ? "\(min(total, done + 1))/\(total)" : "\(done)/\(total)").font(.caption.weight(.semibold)).monospacedDigit()
                        .contentTransition(.numericText()).fixedSize()
                }
            } else {
                TimeProgressBar(state: state, stale: stale)
            }
            if let legs = state.legs, !legs.isEmpty, p != .ended {
                // 経路は区間の右に置き、行を増やさない
                HStack(spacing: 8) {
                    LegsList(state: state, limit: 2)
                    LiveLinkButton(state: state, phase: p, iconOnly: true)
                }
            } else if state.progressTotal == nil, p != .ended {
                lineRow(p)
            }
            buttons(p)
        }
        .labelStyle(LiveLabelStyle())
        .padding(.horizontal, 4)
    }

    /// 「いま／次」の行。経路・会議のボタンは同じ行の右に置く（別の行にすると高さの上限を超える）
    @ViewBuilder
    private func lineRow(_ p: Phase) -> some View {
        let hasSub = state.subNow != nil || state.subNext != nil
        if hasSub || state.after != nil || liveLink(state, p) != nil {
            HStack(spacing: 8) {
                if hasSub {
                    SubScheduleLine(state: state)
                } else {
                    AfterLine(state: state)
                    Spacer(minLength: 0)
                }
                LiveLinkButton(state: state, phase: p)
            }
        }
    }

    /// ボタンは1列だけ（朝の工程 → タスクの完了 の順に1つを選ぶ）
    @ViewBuilder
    private func buttons(_ p: Phase) -> some View {
        if state.canComplete, let token = state.token, p == .run {
            HStack(spacing: 8) {
                Button(intent: MorningStepIntent(action: "back:\(token)")) { Image(systemName: "chevron.backward").accessibilityLabel("前の工程へ") }
                    .tint(.gray)
                Button(intent: MorningStepIntent(action: "skip:\(token)")) { Label("スキップ", systemImage: "forward.end").frame(maxWidth: .infinity) }
                    .tint(.gray)
                Button(intent: MorningStepIntent(action: "complete:\(token)")) { Label("完了", systemImage: "checkmark").frame(maxWidth: .infinity) }
                    .tint(accent(state))
            }
            .font(.caption.weight(.semibold))
            .lineLimit(1)
            .buttonStyle(.borderedProminent)
        } else if (kind == "task" || kind == "study"), let tid = state.token, p == .run {
            Button(intent: FinishTaskIntent(taskId: tid)) { Label("完了", systemImage: "checkmark").frame(maxWidth: .infinity) }
                .tint(accent(state)).buttonStyle(.borderedProminent).font(.caption.weight(.semibold))
        }
    }
}

// MARK: - ロック画面

/// ロック画面の表示は高さ160ptまで（超えると下が切れる）。
/// 上段（種類・名前・時刻／残り）→ いちばん大事な1つ → 時間の帯 → 次の1行かボタン、の順にそろえる。
/// 区間のある移動は、乗る所を上段に入れて区間の2行を主役にする
struct LockScreenView: View {
    var kind: String
    var state: MyTimeActivityAttributes.ContentState
    var stale: Bool

    var body: some View {
        let p = phase(state, stale: stale)
        let hasLegs = p != .ended && !(state.legs ?? []).isEmpty
        VStack(alignment: .leading, spacing: 6) {
            header(p, hasLegs: hasLegs)
            if !hasLegs { headlineRow(p) }
            progress(p)
            if hasLegs {
                HStack(spacing: 8) {
                    LegsList(state: state, limit: 2)
                    LiveLinkButton(state: state, phase: p, iconOnly: true)
                }
            } else if p != .ended {
                if state.subNow == nil && state.subNext == nil { AfterLine(state: state) } else { SubScheduleLine(state: state) }
            }
            buttons(p)
        }
        .labelStyle(LiveLabelStyle())
        .padding(.horizontal, 14).padding(.vertical, 12)
        // 文字を大きくしている iPhone でも160ptに収める
        .dynamicTypeSize(...DynamicTypeSize.large)
        .animation(.spring(response: 0.5, dampingFraction: 0.8), value: state)
        // 壁紙に左右されないよう、背景は OS の素材にまかせ、文字は標準の色（高いコントラスト）
        .foregroundStyle(.primary)
        .accessibilityElement(children: .contain)
    }

    private func header(_ p: Phase, hasLegs: Bool) -> some View {
        let name = hasLegs ? (state.headline ?? state.title) : state.title
        let caption = hasLegs && state.headline != nil ? state.title : kindLabel(kind, p, state)
        return HStack(alignment: .top, spacing: 10) {
            Image(systemName: p == .ended ? "checkmark" : state.symbol)
                .font(.title3)
                .foregroundStyle(.white)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 36, height: 36)
                .background(accent(state).gradient, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(caption).font(.caption2.weight(.semibold)).foregroundStyle(.secondary).lineLimit(1)
                    if let st = statusText(state, p) { LiveStatusPill(text: st) }
                }
                Text(name).font(.headline).lineLimit(1).minimumScaleFactor(0.85)
                    .id(name)
                    .transition(.push(from: .bottom))
                if let d = state.detail { Text(d).font(.caption).foregroundStyle(.secondary).lineLimit(1).monospacedDigit() }
            }
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 0) {
                if p != .ended { Text(phaseLabel(kind, p, state)).font(.caption2.weight(.semibold)).foregroundStyle(.secondary).monospacedDigit() }
                TimeValue(state: state, stale: stale)
                    .font(.title3.weight(.bold)).monospacedDigit()
                    .foregroundStyle(p == .ended || state.pausedElapsed != nil ? Color.secondary : accent(state))
                    .multilineTextAlignment(.trailing)
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .frame(maxWidth: 110, alignment: .trailing)
            }
        }
    }

    /// いちばん大事な情報を大きく（授業の教室・バイトの出勤時刻・清掃の場所）。右に経路・会議のボタン
    @ViewBuilder
    private func headlineRow(_ p: Phase) -> some View {
        let text = mainText(kind, p, state)
        if text != nil || liveLink(state, p) != nil {
            HStack(spacing: 8) {
                if let h = text {
                    Text(h).font(.system(size: 26, weight: .bold, design: .rounded)).lineLimit(1).minimumScaleFactor(0.6)
                        .id(h)
                        .transition(.asymmetric(insertion: .push(from: .bottom), removal: .push(from: .bottom)))
                }
                Spacer(minLength: 0)
                LiveLinkButton(state: state, phase: p)
            }
        }
    }

    @ViewBuilder
    private func progress(_ p: Phase) -> some View {
        if let done = state.progressDone, let total = state.progressTotal, total > 0 {
            StepProgress(state: state)
            HStack {
                Text(kind == "morning" ? "全\(total)工程中 \(min(total, done + 1))工程目" : "\(done)/\(total)").font(.caption.weight(.semibold)).monospacedDigit()
                    .contentTransition(.numericText())
                if let sk = skippedText(state) { Text("（\(sk)）").font(.caption).foregroundStyle(.secondary) }
                if let n = state.next { Text("次：\(n)").font(.caption).foregroundStyle(.secondary).lineLimit(1).id(n).transition(.push(from: .bottom)) }
                Spacer()
            }
        } else if p == .ended {
            if let t = endedText(kind, p, state) { Text(t).font(.footnote.weight(.semibold)).foregroundStyle(.secondary) }
        } else {
            // 時間の帯（開始前は縮み、進行中は伸びる。OS が動かすので、アプリが止まっていても進む）
            TimeProgressBar(state: state, stale: stale)
        }
    }

    @ViewBuilder
    private func buttons(_ p: Phase) -> some View {
        if (kind == "task" || kind == "study"), let tid = state.token, p == .run {
            Button(intent: FinishTaskIntent(taskId: tid)) { Label("完了", systemImage: "checkmark").frame(maxWidth: .infinity) }
                .tint(accent(state)).buttonStyle(.borderedProminent).font(.subheadline.weight(.semibold))
        } else if state.canComplete, let token = state.token, p == .run {
            HStack(spacing: 8) {
                Button(intent: MorningStepIntent(action: "pause:\(token)")) {
                    Image(systemName: state.pausedElapsed != nil ? "play.fill" : "pause.fill")
                        .accessibilityLabel(state.pausedElapsed != nil ? "再開" : "一時停止")
                }
                .tint(.gray)
                Button(intent: MorningStepIntent(action: "skip:\(token)")) { Label("スキップ", systemImage: "forward.end").frame(maxWidth: .infinity) }
                    .tint(.gray)
                Button(intent: MorningStepIntent(action: "complete:\(token)")) { Label("完了", systemImage: "checkmark").frame(maxWidth: .infinity) }
                    .tint(accent(state))
            }
            .font(.subheadline.weight(.semibold))
            .buttonStyle(.borderedProminent)
        }
    }
}
