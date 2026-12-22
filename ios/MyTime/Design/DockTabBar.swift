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
        // タブバーそのものを下へすべらせる（画面の配置は変えないので、中身がガタつかない）。
        // UIKit のタブバーが見つからないときだけ、SwiftUI の表示・非表示に切り替える。
        // ここを if で分けてはいけない：起動直後はタブバーがまだ見つからず、最初のスクロールで枝が入れ替わって
        // 画面が丸ごと作り直され、いちばん上へ戻ってしまう
        content.toolbar(hidden && !TabBarSlider.available ? .hidden : .automatic, for: .tabBar)
    }
}

/// UIKit のタブバーを、下へすっと沈めて消す／下から浮かび上がらせる
@MainActor
enum TabBarSlider {
    static var available: Bool { tabBar != nil }

    static var tabBar: UITabBar? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        for w in scenes.flatMap(\.windows) {
            if let t = find(w.rootViewController) { return t.tabBar }
        }
        return nil
    }

    private static func find(_ vc: UIViewController?) -> UITabBarController? {
        guard let vc else { return nil }
        if let t = vc as? UITabBarController { return t }
        for c in vc.children { if let t = find(c) { return t } }
        return nil
    }

    /// 隠す：少し加速しながら下へ沈み、うすくなる。出す：下からばねで浮かぶ
    static func set(hidden: Bool, reduceMotion: Bool) {
        guard let bar = tabBar else { return }
        let drop = bar.bounds.height + (bar.window?.safeAreaInsets.bottom ?? 0) + 24
        let target = hidden ? CGAffineTransform(translationX: 0, y: drop) : .identity
        // 「視差効果を減らす」では位置を変えずに消すので、位置だけでなく濃さと操作の可否も見る
        let alpha: CGFloat = hidden ? 0 : 1
        guard bar.transform != target || bar.alpha != alpha || bar.isUserInteractionEnabled == hidden else { return }
        if reduceMotion {
            UIView.animate(withDuration: 0.2) { bar.alpha = alpha; bar.transform = .identity }
            bar.isUserInteractionEnabled = !hidden
            return
        }
        bar.isUserInteractionEnabled = !hidden
        if hidden {
            UIView.animate(withDuration: 0.42, delay: 0, options: [.curveEaseIn, .beginFromCurrentState, .allowUserInteraction]) {
                bar.transform = target
                bar.alpha = 0.0
            }
        } else {
            bar.alpha = 1
            UIView.animate(withDuration: 0.55, delay: 0, usingSpringWithDamping: 0.82, initialSpringVelocity: 0.4, options: [.beginFromCurrentState, .allowUserInteraction]) {
                bar.transform = .identity
            }
        }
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
                // 隠すのは指で動かしたときだけ。出すのは、上へ戻ったら（いちばん上も）いつでも
                if byFinger || y < last || y <= 8 { track(y, canHide: byFinger) } else { last = y; anchor = y }
            }
            .onScrollPhaseChange { _, phase in
                byFinger = phase == .interacting || phase == .decelerating
            }
        } else {
            content
        }
    }

    private func track(_ y: CGFloat, canHide: Bool = true) {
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
            if router.tabBarHidden { anchor = y } else if canHide && y - anchor >= DockTabBar.hideDistance { set(true); anchor = y }
        } else if dy < 0 {
            // 上へ：隠れている間は、少しでも戻したら出す。出ている間は起点を上へついていく
            if router.tabBarHidden { if anchor - y >= DockTabBar.showDistance { set(false); anchor = y } } else { anchor = y }
        }
    }

    private func set(_ hidden: Bool) {
        withAnimation(reduceMotion ? .easeInOut(duration: 0.2) : DockTabBar.motion) { router.tabBarHidden = hidden }
    }
}

/// タブバーが沈んだ分だけ、下に浮かぶ操作（今日・検索欄など）も一緒に下へ
struct FollowsTabBar: ViewModifier {
    @Environment(Router.self) private var router
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func body(content: Content) -> some View {
        content
            .offset(y: router.tabBarHidden && TabBarSlider.available ? 62 : 0)
            .animation(reduceMotion ? nil : router.tabBarHidden ? .easeIn(duration: 0.42) : .spring(response: 0.55, dampingFraction: 0.82), value: router.tabBarHidden)
    }
}

extension View {
    /// タブバーと一緒に下へ沈む
    func followsTabBar() -> some View { modifier(FollowsTabBar()) }
    /// 下へ送るとタブバーを隠し、上へ戻すと出す
    func dockTabBarOnScroll() -> some View { modifier(DockOnScroll()) }
}
