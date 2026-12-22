import SwiftUI

// 押した札がそのまま広がって詳細になり、閉じると元の札へ戻る（純正カレンダーと同じ動き）。
// 札から開いたときだけ使い、通知・検索・リンクなどから開いたときは、ふつうに下から出す。

@MainActor
enum ZoomSheet {
    /// 札から開いたシートの目印（ふつうに開いたときは nil）
    static var source: String?
}

private struct ZoomNamespaceKey: EnvironmentKey { static let defaultValue: Namespace.ID? = nil }

extension EnvironmentValues {
    /// 札とシートを結ぶ名前空間（RootView が渡す）
    var zoomNamespace: Namespace.ID? {
        get { self[ZoomNamespaceKey.self] }
        set { self[ZoomNamespaceKey.self] = newValue }
    }
}

extension Router {
    /// 押した札から広がるように開く
    func openZooming(_ route: SheetRoute) {
        ZoomSheet.source = stack.isEmpty ? route.id : nil
        open(route)
    }
}

/// 広がり始める札。角の丸みをそろえて、切り替わりの継ぎ目を見せない
private struct ZoomSourceModifier: ViewModifier {
    var id: String
    var radius: CGFloat
    @Environment(\.zoomNamespace) private var space
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *), let space {
            content.matchedTransitionSource(id: id, in: space) { $0.clipShape(.rect(cornerRadius: radius)) }
        } else {
            content
        }
    }
}

/// 広がった先のシート
private struct ZoomTargetModifier: ViewModifier {
    var space: Namespace.ID
    /// 開いている間は変えない（途中で変わると、シートの中身が作り直されてしまう）
    @State private var id = ZoomSheet.source
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *), let id, !reduceMotion {
            content.navigationTransition(.zoom(sourceID: id, in: space))
        } else {
            content
        }
    }
}

extension View {
    func zoomSource(_ route: SheetRoute, radius: CGFloat = 8) -> some View { modifier(ZoomSourceModifier(id: route.id, radius: radius)) }
    func zoomTarget(in space: Namespace.ID) -> some View { modifier(ZoomTargetModifier(space: space)) }
}
