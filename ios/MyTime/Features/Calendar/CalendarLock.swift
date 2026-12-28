import SwiftUI

/// ロック中に動かそうとしたことを、鍵のボタンへ伝える（数を読むのはボタンだけ。時間軸は描き直さない）
@Observable
final class CalendarLockNudge {
    private(set) var count = 0
    func shake() { count += 1 }
}

/// カレンダーの鍵。閉めると、札の移動・伸び縮み・長押しでの作成が起きなくなる（見る・詳細を開く・編集はそのまま）。
/// 閉めている間は「解除」と出る。動かそうとしたら、小さく1回だけ揺れる
struct CalendarLockButton: View {
    @Binding var locked: Bool
    var nudge: CalendarLockNudge
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button { locked.toggle() } label: {
            HStack(spacing: 5) {
                Image(systemName: locked ? "lock" : "lock.open").font(.title3)
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 24)
                if locked {
                    Text("解除").font(.subheadline.weight(.semibold)).fixedSize()
                        .transition(.opacity)
                }
            }
            .foregroundStyle(locked ? Color.accentColor : Color.primary)
            .padding(.horizontal, locked ? 14 : 11)
            .frame(height: 46)
            .glass(Capsule(), interactive: true)
            // 角の丸みの外を押しても効くように（ガラスだけ光って、開け閉めされないことがあった）
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .keyframeAnimator(initialValue: 0.0, trigger: reduceMotion ? 0 : nudge.count) { v, x in v.offset(x: CGFloat(x)) } keyframes: { _ in
            CubicKeyframe(-5.0, duration: 0.07)
            CubicKeyframe(4.0, duration: 0.08)
            CubicKeyframe(-2.0, duration: 0.08)
            CubicKeyframe(0.0, duration: 0.09)
        }
        .sensoryFeedback(.impact(weight: .light), trigger: locked)
        .accessibilityLabel("カレンダーのロック")
        .accessibilityValue(locked ? "オン" : "オフ")
        .accessibilityIdentifier("calendar.lock")
    }
}
