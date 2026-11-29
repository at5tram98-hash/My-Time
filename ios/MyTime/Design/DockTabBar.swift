import SwiftUI

/// 下のタブバーを iPad のドックのように出し入れする。
/// - 下へ一定（56pt）まで送ると、タブバーは下へすべり落ちて消える
/// - 少しでも上へ戻すと（4pt）、下からふわっと戻る。いちばん上に戻ったときも出す
/// - 指を離したあとの惰性でも同じ。シートを開いたとき・タブを変えたときは出す（RootView）
/// 「その他 › 表示と動き」の「下へ送るとタブバーを隠す」でオフにできる（いつも出したまま）
struct DockTabBar: ViewModifier {
    var hidden: Bool
    /// 隠す・戻すの動き。落ちるときは少し重く、戻るときは軽くはずむ
    static let motion: Animation = .spring(response: 0.42, dampingFraction: 0.86)
    static let hideDistance: CGFloat = 56
    static let showDistance: CGFloat = 4

    func body(content: Content) -> some View {
        content.toolbar(hidden ? .hidden : .visible, for: .tabBar)
    }
}

/// スクロールの向きを見て、タブバーを出し入れする（縦にスクロールする画面に付ける）
struct DockOnScroll: ViewModifier {
    @Environment(Router.self) private var router
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var anchor: CGFloat = 0
    @State private var last: CGFloat = 0
    /// 指で動かしている（または指を離したあとの惰性）ときだけ反応する。「今日へ」などアプリが動かしたときは無視
    @State private var byFinger = false

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.onScrollGeometryChange(for: CGFloat.self) { g in
                g.contentOffset.y + g.contentInsets.top
            } action: { _, y in
                if byFinger { track(y) } else { last = y; anchor = y }
            }
            .onScrollPhaseChange { _, phase in
                byFinger = phase == .interacting || phase == .decelerating
            }
        } else {
            content
        }
    }

    private func track(_ y: CGFloat) {
        guard Prefs.bool(Prefs.tabMinimize, true) else {
            if router.tabBarHidden { set(false) }
            return
        }
        let dy = y - last
        last = y
        // 上の端（引っぱって更新を含む）では必ず出す
        if y <= 8 {
            anchor = y
            if router.tabBarHidden { set(false) }
            return
        }
        if dy > 0 {
            // 下へ：出ている間は、向きが変わった所から一定まで送ったら隠す。隠れている間は起点を下へついていく
            if router.tabBarHidden { anchor = y } else if y - anchor >= DockTabBar.hideDistance { set(true); anchor = y }
        } else if dy < 0 {
            // 上へ：隠れている間は、少しでも戻したら出す。出ている間は起点を上へついていく
            if router.tabBarHidden { if anchor - y >= DockTabBar.showDistance { set(false); anchor = y } } else { anchor = y }
        }
    }

    private func set(_ hidden: Bool) {
        withAnimation(reduceMotion ? .easeInOut(duration: 0.2) : DockTabBar.motion) { router.tabBarHidden = hidden }
    }
}

extension View {
    /// 下へ送るとタブバーを隠し、上へ戻すと出す
    func dockTabBarOnScroll() -> some View { modifier(DockOnScroll()) }
}
