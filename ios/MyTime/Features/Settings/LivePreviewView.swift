import SwiftUI
import MyTimeCore

/// ロック画面・ダイナミックアイランドの見本（種類ごとの配置）。本物の Live Activity は始めない
struct LivePreviewView: View {
    /// 見本の段階：開始前・進行中・終了
    @State private var stage = 0

    var body: some View {
        List {
            Section {
                Picker("見本の段階", selection: $stage) {
                    Text("開始前").tag(0)
                    Text("進行中").tag(1)
                    Text("終了").tag(2)
                }
                .pickerStyle(.segmented)
            } footer: { Text("見本の表示です（本物の表示は始めません）。実際にどれをダイナミックアイランドに出すかは iPhone が決めます。") }
            ForEach(Array(Self.samples().compactMap { staged($0) }.enumerated()), id: \.offset) { _, x in
                let s = x.sample
                let showActive = x.stale
                let p = phase(s.state, stale: showActive)
                Section(kindLabel(s.kind, p, s.state)) {
                    VStack(alignment: .leading, spacing: 12) {
                        // ダイナミックアイランド（Compact：左右の短い表示）
                        HStack(spacing: 0) {
                            // 本物と同じ部品を、片側に使える幅（62pt）に入れて見せる
                            CompactLeading(state: s.state).frame(width: 62, alignment: .leading)
                            Spacer(minLength: 60)
                            CompactTrailing(state: s.state, stale: showActive).frame(width: 62, alignment: .trailing)
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14).frame(height: 36)
                        .background(Capsule().fill(.black))
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel("ダイナミックアイランドの見本")
                        // ダイナミックアイランド（長押しで開いたとき）
                        ExpandedIslandSample(kind: s.kind, state: s.state, stale: showActive)
                        // ロック画面
                        LockScreenView(kind: s.kind, state: s.state, stale: showActive)
                            .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Color(.secondarySystemBackground)))
                            .environment(\.colorScheme, .dark)
                            // 本物と同じ高さの上限（160pt）で切る。はみ出しがあればここで分かる
                            .frame(maxHeight: 160)
                            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                            .allowsHitTesting(false)
                    }
                    .padding(.vertical, 6)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                }
            }
        }
        .navigationTitle("表示の見本")
        .navigationBarTitleDisplayMode(.inline)
    }

    struct Sample { var kind: String; var state: MyTimeActivityAttributes.ContentState }

    /// 段階に合わせて見本を置き換える（時間で段階が移る仕組みを、そのまま見せる）。
    /// 自分で進めるもの（朝・清掃・タスク）は、終えると表示ごと消えるので「終了」の見本は無い
    private func staged(_ s: Sample) -> (sample: Sample, stale: Bool)? {
        var x = s
        let mark = isTimeMark(s.state)
        if s.state.phase == "run" { return stage == 2 ? nil : (x, false) }
        switch stage {
        case 0: return (x, false)
        case 1:
            // 時刻の合図は「その時刻」、移動は着くまでの表示。ほかはアプリが進行中と確かめた表示
            if mark || s.state.arriveAt != nil { x.state = displayState(s.state, stale: true); return (x, true) }
            x.state.phase = "active"
            x.state.countdownTo = Date().addingTimeInterval(-10 * 60)
            return (x, false)
        default:
            // 終わった時刻を少し前にして、時間切れの表示にする
            let past = Date().addingTimeInterval(-5 * 60)
            x.state.endsAt = past
            x.state.arriveAt = nil
            if mark { x.state.countdownTo = past } else { x.state.phase = "active"; x.state.countdownTo = past.addingTimeInterval(-3600) }
            return (x, true)
        }
    }

    static func samples() -> [Sample] {
        let now = Date()
        func st(_ title: String, headline: String? = nil, detail: String? = nil, to: Date? = nil, ends: Date? = nil, from: Date? = nil,
                done: Int? = nil, total: Int? = nil, next: String? = nil, status: String? = nil, tint: String, symbol: String,
                lead: String? = nil, trail: String? = nil, phase: String, canComplete: Bool = false, token: String? = nil) -> MyTimeActivityAttributes.ContentState {
            .init(title: title, headline: headline, detail: detail, countdownTo: to, elapsedFrom: from, progressDone: done, progressTotal: total,
                  next: next, status: status, endsAt: ends, tint: tint, symbol: symbol, url: "mytime://", canComplete: canComplete,
                  token: token, compactLeading: lead, compactTrailing: trail, phase: phase)
        }
        let m = 60.0
        return [
            Sample(kind: "classNext", state: {
                var x = st("マクロ経済学", headline: "5302教室", detail: "10:45〜12:15", to: now + 8 * m, ends: now + 98 * m, status: "小テストあり", tint: "#5E5CE6", symbol: "graduationcap.fill", lead: "5302", phase: "before")
                x.after = "統計学 13:15・4104"
                return x
            }()),
            Sample(kind: "shift", state: st("GU勤務", headline: "18:30 出勤", detail: "18:30〜22:00", to: now + 15 * m, ends: now + 225 * m, tint: "#FF9F0A", symbol: "briefcase.fill", lead: "GU", phase: "before")),
            Sample(kind: "morning", state: {
                var x = st("髪を整える", detail: "髪", from: now - 9 * m, done: 3, total: 11, next: "着替え", tint: "#FF9F0A", symbol: "sunrise.fill", lead: "髪を整え", trail: "4/11", phase: "run", canComplete: true, token: "sample:3")
                x.progressSkipped = 1
                return x
            }()),
            Sample(kind: "checkpoint", state: {
                var x = st("持ち物", headline: "あと3個", detail: "8:40に出発", to: now + 10 * m, ends: now + 10 * m, tint: "#A2845E", symbol: "bag.fill", lead: "3個", phase: "before")
                x.kindName = "持ち物"; x.layout = "bring"
                x.items = ["学生証", "ノートPC", "折りたたみ傘"]
                return x
            }()),
            Sample(kind: "task", state: {
                var x = st("明日の服を出す", from: now - 6 * m, done: 2, total: 6, next: "歯みがき", tint: "#5E5CE6", symbol: "moon.stars.fill", lead: "明日の服", trail: "3/6", phase: "run", canComplete: true, token: "sample:2")
                x.kindName = "夜の準備"; x.layout = "night"
                return x
            }()),
            Sample(kind: "cleaning", state: st("清掃", headline: "浴室・排水口", detail: "残り 5箇所", from: now - 12 * m, done: 3, total: 8, tint: "#30B0C7", symbol: "bubbles.and.sparkles.fill", trail: "3/8", phase: "run")),
            Sample(kind: "transit", state: st("ゼミへ出発", headline: "16:25発", detail: "本館・16:50開始", to: now + 5 * m, ends: now + 5 * m, tint: "#0A84FF", symbol: "figure.walk", lead: "16:25", phase: "before")),
            // 移動の段取りあり：家を出る前は、最初に乗るバス停と時刻を大きく。区間ごとに残りの分
            Sample(kind: "transit", state: {
                var x = st("企業経済論Bへ出発", headline: "丸太町智恵光院 \(clockText(now + 11 * m))発", detail: "大学・13:15開始", to: now + 4 * m, ends: now + 36 * m, tint: "#5E5CE6", symbol: "figure.walk", lead: "丸太町智恵", phase: "before")
                x.legs = [
                    .init(symbol: "figure.walk", from: "自宅", to: "丸太町智恵光院", line: nil, depart: Date(timeIntervalSinceNow: 4 * 60), arrive: Date(timeIntervalSinceNow: 10 * 60), ride: false),
                    .init(symbol: "bus.fill", from: "丸太町智恵光院", to: "烏丸丸太町", line: "市バス10", depart: Date(timeIntervalSinceNow: 11 * 60), arrive: Date(timeIntervalSinceNow: 23 * 60), ride: true),
                    .init(symbol: "tram.fill.tunnel", from: "丸太町", to: "今出川", line: "烏丸線", depart: Date(timeIntervalSinceNow: 26 * 60), arrive: Date(timeIntervalSinceNow: 29 * 60), ride: true),
                    .init(symbol: "figure.walk", from: "今出川", to: "大学", line: nil, depart: Date(timeIntervalSinceNow: 29 * 60), arrive: Date(timeIntervalSinceNow: 36 * 60), ride: false),
                ]
                x.routeURL = "mytime://route/sample"
                x.arriveAt = now + 36 * m
                return x
            }()),
            // 場所・この後の予定・経路のボタンがそろった、いちばん高さのある形
            Sample(kind: "event", state: {
                var x = st("ゼミの打ち合わせ", headline: "本館3階 会議室", detail: "14:00〜15:00", to: now + 5 * m, ends: now + 65 * m, status: "まもなく", tint: "#0A84FF", symbol: "calendar", lead: "ゼミの打", phase: "before")
                x.routeURL = "mytime://route/sample"
                x.after = "歯医者 16:30"
                return x
            }()),
            Sample(kind: "study", state: st("統計学：第3章", detail: "21:00までの予定", from: now - 25 * m, status: "集中", tint: "#5E5CE6", symbol: "book.fill", phase: "run", token: "sample")),
            Sample(kind: "task", state: {
                var x = st("レポートの下書き", detail: "\(clockText(now + 20 * m))までの予定", from: now - 40 * m, status: "実行中", tint: "#34C759", symbol: "checklist", phase: "run", token: "sample")
                x.layout = "running"; x.startedAt = now - 40 * m; x.plannedEnd = now + 20 * m; x.canPause = true
                return x
            }()),
            Sample(kind: "checkpoint", state: st("バスに乗る", headline: "12:45", to: now + 10 * m, ends: now + 10 * m, tint: "#FF9F0A", symbol: "flag.checkered", phase: "before")),
        ]
    }
}


/// 開いたダイナミックアイランドの見本（左・中央・右・下の4つの場所）
private struct ExpandedIslandSample: View {
    var kind: String
    var state: MyTimeActivityAttributes.ContentState
    var stale: Bool
    var body: some View {
        let p = phase(state, stale: stale)
        VStack(spacing: 6) {
            HStack(alignment: .top) {
                Label {
                    Text(kindLabel(kind, p, state)).font(.caption2.weight(.semibold)).lineLimit(1)
                } icon: {
                    Image(systemName: p == .ended ? "checkmark.circle.fill" : state.symbol).font(.footnote.weight(.semibold)).foregroundStyle(accent(state))
                }
                .labelStyle(LiveLabelStyle())
                .frame(maxWidth: .infinity, alignment: .leading)
                Text(mainText(kind, p, state) ?? state.headline ?? state.title).font(.title3.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.75)
                    .layoutPriority(1)
                VStack(alignment: .trailing, spacing: 0) {
                    if p != .ended { Text(phaseLabel(kind, p, state)).font(.caption2).foregroundStyle(.secondary) }
                    TimeValue(state: state, stale: stale).font(.callout.weight(.semibold)).monospacedDigit().lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
            ExpandedBottom(kind: kind, state: state, stale: stale)
        }
        .padding(.horizontal, 18).padding(.vertical, 14)
        .foregroundStyle(.white)
        .background(RoundedRectangle(cornerRadius: 40, style: .continuous).fill(.black))
        .environment(\.colorScheme, .dark)
        .allowsHitTesting(false)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("開いたダイナミックアイランドの見本")
    }
}
