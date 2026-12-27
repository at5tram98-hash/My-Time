import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

@main
struct MyTimeWidgetsBundle: WidgetBundle {
    var body: some Widget {
        MyTimeLiveActivity()
    }
}

// MARK: - ウィジェット

struct MyTimeLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: MyTimeActivityAttributes.self) { context in
            LockScreenView(kind: context.attributes.kind, state: displayState(context.state, stale: context.isStale), stale: context.isStale)
                .activityBackgroundTint(nil)
                .activitySystemActionForegroundColor(.primary)
                .widgetURL(URL(string: context.state.url))
        } dynamicIsland: { context in
            let stale = context.isStale
            let s = displayState(context.state, stale: stale)
            let k = context.attributes.kind
            let p = phase(s, stale: stale)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label {
                        Text(kindLabel(k, p, s)).font(.caption2.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
                    } icon: {
                        Image(systemName: p == .ended ? "checkmark.circle.fill" : s.symbol).font(.footnote.weight(.semibold)).foregroundStyle(accent(s))
                            .contentTransition(.symbolEffect(.replace))
                    }
                    .labelStyle(LiveLabelStyle())
                    .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    // 右の数字は島の右の縁にそろえる（タイマーの文字は幅を広めに取るので、文字の中でも右ぞろえ）
                    VStack(alignment: .trailing, spacing: 0) {
                        if p != .ended {
                            Text(phaseLabel(k, p, s)).font(.caption2).monospacedDigit().foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .trailing)
                        }
                        TimeValue(state: s, stale: stale)
                            .font(.callout.weight(.semibold)).monospacedDigit()
                            .multilineTextAlignment(.trailing)
                            .lineLimit(1).minimumScaleFactor(0.7)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.trailing, 6)
                }
                DynamicIslandExpandedRegion(.center) {
                    // いちばん大事な1つ（授業＝教室、バイト＝出勤時刻、朝・清掃＝いまの工程・場所）
                    let main = mainText(k, p, s) ?? s.headline ?? s.title
                    Text(main)
                        .font(.title3.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.75)
                        .id(main)
                        .transition(.push(from: .bottom))
                }
                DynamicIslandExpandedRegion(.bottom) {
                    ExpandedBottom(kind: k, state: s, stale: stale)
                }
            } compactLeading: {
                CompactLeading(state: s)
            } compactTrailing: {
                CompactTrailing(state: s, stale: stale)
            } minimal: {
                if let d = s.progressDone, let t = s.progressTotal, t > 0 {
                    ZStack {
                        Circle().stroke(accent(s).opacity(0.3), lineWidth: 2)
                        Circle().trim(from: 0, to: CGFloat(d) / CGFloat(t)).stroke(accent(s), style: StrokeStyle(lineWidth: 2, lineCap: .round)).rotationEffect(.degrees(-90))
                        Image(systemName: s.symbol).font(.system(size: 10, weight: .bold)).foregroundStyle(accent(s))
                    }
                } else if let ring = minimalRing(s, stale: stale) {
                    // 時間の決まっているもの：残りが減る丸の中にアイコン（OS が動かす）
                    ZStack {
                        ProgressView(timerInterval: ring, countsDown: true) { EmptyView() } currentValueLabel: { EmptyView() }
                            .progressViewStyle(.circular).tint(accent(s))
                        Image(systemName: s.symbol).font(.system(size: 9, weight: .bold)).foregroundStyle(accent(s))
                    }
                } else {
                    Image(systemName: s.symbol).foregroundStyle(accent(s))
                }
            }
            .widgetURL(URL(string: s.url))
            .keylineTint(accent(s))
        }
    }
}



/// 最小表示の丸の範囲（進行中は開始〜終了、開始前は直前の1時間）
func minimalRing(_ s: MyTimeActivityAttributes.ContentState, stale: Bool) -> ClosedRange<Date>? {
    switch phase(s, stale: stale) {
    case .started, .active:
        if let a = s.countdownTo, let e = s.endsAt, e > a { return a...e }
        return nil
    case .before:
        if let to = s.countdownTo, to > .now { return to.addingTimeInterval(-3600)...to }
        return nil
    case .run:
        if let a = s.startedAt, let e = remainingEnd(s), e > a { return a...e }
        return nil
    default: return nil
    }
}
