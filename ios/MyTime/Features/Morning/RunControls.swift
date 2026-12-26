import SwiftUI
import MyTimeCore

/// 朝・夜の実行画面で、左右になぞっている間の工程名の動き
enum RunSwipe {
    /// 横になぞっているときだけの移動量（なぞり始めの40ptを引いて、飛ばずに0から動き出す）
    static func horizontal(_ t: CGSize) -> CGFloat {
        guard abs(t.width) > abs(t.height) * 1.5, abs(t.width) > 40 else { return 0 }
        return t.width < 0 ? t.width + 40 : t.width - 40
    }
    /// 指より控えめについてくる。最初の工程で右へなぞったとき（戻る先が無い）は、ほとんど動かさない
    static func offset(_ x: CGFloat, canGoBack: Bool) -> CGFloat {
        x > 0 && !canGoBack ? min(12, x * 0.08) : max(-90, min(90, x * 0.4))
    }
}

private struct RunDragKey: EnvironmentKey { static let defaultValue: CGFloat = 0 }
extension EnvironmentValues {
    /// 朝・夜の実行画面を横になぞっている量
    var runDrag: CGFloat { get { self[RunDragKey.self] } set { self[RunDragKey.self] = newValue } }
}

/// 朝・夜の実行画面のどこでも横になぞれるようにする。
/// なぞりの量はここだけで持つ（画面の本体に持つと、指が動くたびに画面全体と終了見込みを計算し直してしまう）
struct RunSwipeArea: ViewModifier {
    var paused: Bool
    var onEnd: (CGSize) -> Void
    @GestureState(resetTransaction: Transaction(animation: Motion.pop)) private var drag: CGFloat = 0
    func body(content: Content) -> some View {
        content.environment(\.runDrag, drag)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 40)
                .updating($drag) { v, s, _ in s = paused ? 0 : RunSwipe.horizontal(v.translation) }
                .onEnded { onEnd($0.translation) })
    }
}

/// 工程の名前が、なぞっている指に少しついてくる
struct FollowsRunDrag: ViewModifier {
    var canGoBack: Bool
    @Environment(\.runDrag) private var drag
    func body(content: Content) -> some View { content.offset(x: RunSwipe.offset(drag, canGoBack: canGoBack)) }
}

/// 朝・夜の実行画面の下の操作（同じ形）。
/// - 動いているとき：大きな「完了」＋ 戻る／一時停止／スキップ
/// - 止めているとき：大きな「再開」（止めている時間も見せる）＋ 戻る／止めたまま完了／スキップ
/// - スキップしたら数秒だけ「取り消す」を出す（押し間違えても記録が崩れない）
struct RunControls: View {
    let run: MorningRun
    let now: EpochMs
    let tint: Color
    let finishTitle: String
    var primaryID = "run.primary"
    /// 大きなボタンの塗り（白い文字が読める濃さ）。指定がなければ tint
    var fill: Color? = nil
    let onComplete: () -> Void
    let onBack: () -> Void
    let onTogglePause: () -> Void
    let onSkip: () -> Void

    @State private var skipped: (name: String, index: Int)?
    @State private var skipToken = 0

    var body: some View {
        VStack(spacing: 10) {
            if let s = skipped {
                HStack(spacing: 10) {
                    Image(systemName: "forward.end.fill").foregroundStyle(.secondary)
                    Text("「\(s.name)」をスキップ（記録しない）").font(.subheadline).lineLimit(1)
                    Spacer(minLength: 4)
                    Button("取り消す") {
                        if run.index == s.index + 1 { onBack() }
                        withAnimation(.snappy) { skipped = nil }
                    }
                    .font(.subheadline.weight(.bold)).foregroundStyle(tint)
                }
                .padding(.horizontal, 14).padding(.vertical, 10)
                .background(.regularMaterial, in: Capsule())
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            if let p = run.pausedAt {
                Label("一時停止中・\(clock(max(0, now - p)))止めています", systemImage: "pause.circle.fill")
                    .font(.subheadline.weight(.semibold)).monospacedDigit()
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(Color.orange.opacity(0.14), in: Capsule())
                    .transition(.opacity)
            }
            Button(action: run.isPaused ? onTogglePause : onComplete) {
                Label(run.isPaused ? "再開する" : (run.next == nil ? finishTitle : "完了"),
                      systemImage: run.isPaused ? "play.fill" : "checkmark")
                    .font(.title3.weight(.bold))
                    .symbolEffect(.bounce, value: run.index)
                    .contentTransition(.symbolEffect(.replace))
                    .frame(maxWidth: .infinity, minHeight: 60)
                    .foregroundStyle(.white)
                    .background((run.isPaused ? Color.green : fill ?? tint).gradient, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
            .buttonStyle(PressableStyle())
            .accessibilityIdentifier(primaryID)
            HStack(spacing: 10) {
                small("戻る", "chevron.backward", disabled: run.index == 0, action: onBack)
                if run.isPaused {
                    small("止めたまま完了", "checkmark", disabled: run.current == nil, action: onComplete)
                } else {
                    small("一時停止", "pause.fill", action: onTogglePause)
                }
                small("スキップ", "forward.end.fill", disabled: run.current == nil) {
                    guard let cur = run.current else { return }
                    let i = run.index
                    onSkip()
                    withAnimation(.snappy) { skipped = (cur.name, i) }
                    skipToken += 1
                    let t = skipToken
                    DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
                        if skipToken == t { withAnimation(.snappy) { skipped = nil } }
                    }
                }
            }
        }
        .animation(.snappy, value: run.isPaused)
        // 次の工程へ進んだら「取り消す」を片付ける（押しても何も起きないボタンを残さない）
        .onChange(of: run.index) { _, index in
            if let s = skipped, index != s.index + 1 { withAnimation(.snappy) { skipped = nil } }
        }
    }

    private func small(_ title: String, _ symbol: String, disabled: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: symbol).font(.title3)
                Text(title).font(.caption.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, minHeight: 56)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(PressableStyle())
        .disabled(disabled)
        .opacity(disabled ? 0.4 : 1)
    }

    private func clock(_ ms: EpochMs) -> String {
        let s = Int(ms / 1000)
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, (s / 60) % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }
}
