import SwiftUI
import MyTimeCore

extension Color {
    /// "#RRGGBB"（Web 版と同じ色の値）
    init(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        let v = UInt64(s, radix: 16) ?? 0x0A84FF
        self.init(red: Double((v >> 16) & 0xff) / 255, green: Double((v >> 8) & 0xff) / 255, blue: Double(v & 0xff) / 255)
    }

    /// 種別色：実行は赤、確認は青（Web 版と同じ考え方）
    static let doTask = Color.red
    static let checkTask = Color.blue
}

extension SpecDef {
    var tint: Color { Color(hex: color) }
}

/// Liquid Glass（iOS 26 以降）。それより前の iOS では、標準の素材（すりガラス）で近い見た目にする。
/// Xcode 26 より前の SDK でもビルドできるよう、コンパイラのバージョンで切り替える。
struct GlassBackground<S: Shape>: ViewModifier {
    var shape: S
    var interactive = false
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    func body(content: Content) -> some View {
        if reduceTransparency {
            content.background(Color(.secondarySystemGroupedBackground), in: shape)
        } else {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            content.glassEffect(interactive ? .regular.interactive() : .regular, in: shape)
        } else {
            content.background(.regularMaterial, in: shape)
        }
        #else
        content.background(.regularMaterial, in: shape)
        #endif
        }
    }
}

extension View {
    func glass<S: Shape>(_ shape: S, interactive: Bool = false) -> some View { modifier(GlassBackground(shape: shape, interactive: interactive)) }
    /// 角丸のカード（グループ化された一覧と同じ背景）
    func card(radius: CGFloat = 18) -> some View {
        background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
}

/// アニメーションの共通値。「視差効果を減らす」がオンのときは、動かさずに短いクロスフェード（0.15秒）にする
enum Motion {
    private static var reduce: Bool { UIAccessibility.isReduceMotionEnabled }
    /// 低電力モードの間は、飾りとしてずっと動き続けるもの（脈打つ印・横切る光など）を止める。
    /// 画面の切り替えやスクロールに力を残すため。押したときの動きはそのまま
    static var calm: Bool { ProcessInfo.processInfo.isLowPowerModeEnabled }
    private static let fade = Animation.easeInOut(duration: 0.15)
    static var sheet: Animation { reduce ? fade : .spring(response: 0.42, dampingFraction: 0.86) }
    static var pop: Animation { reduce ? fade : .spring(response: 0.32, dampingFraction: 0.78) }
    /// 図が伸びて出てくるとき
    static var draw: Animation { reduce ? fade : .easeInOut(duration: 0.9) }
    /// 道を進むとき（重さのある、ゆっくり止まる動き）
    static var drive: Animation { reduce ? fade : .timingCurve(0.3, 0.55, 0.15, 1, duration: 1.4) }
    static var value: Animation { reduce ? fade : .spring(response: 0.5, dampingFraction: 0.9) }
}

extension Color {
    /// 淡い色の札の上の文字の色（同じ色を少し濃く。純正カレンダーの札の文字と同じ考え方）
    var deepened: Color {
        if #available(iOS 18.0, *) { return mix(with: .primary, by: 0.35) }
        return self
    }
}

extension Color {
    /// 塗りの上の文字・記号の色。塗りが明るい（相対輝度が0.36を超える：黄・オレンジ・緑・水色）ときは黒、ほかは白。
    /// 小さな時刻や場所の文字まで読めるように、白が薄く見える色では早めに黒へ替える
    /// ライト・ダークで変わる色は、その時の色で決める
    var inkOnFill: Color {
        let fill = UIColor(self)
        return Color(UIColor { traits in
            Color.relativeLuminance(fill.resolvedColor(with: traits)) > 0.36 ? .black : .white
        })
    }

    /// 白い札の上で読める濃い色（同じ色を黒に寄せる）
    var onWhite: Color {
        if #available(iOS 18.0, *) { return mix(with: .black, by: 0.45) }
        return Color.black.opacity(0.8)
    }

    /// 白い文字を載せる塗り。標準のオレンジ・茶・ティールは明るく、白い文字が読みにくいので少し深くする
    static let orangeFill = Color(hex: "#C85200")
    static let brownFill = Color(hex: "#7D6244")
    static let tealFill = Color(hex: "#0B8088")

    private static func relativeLuminance(_ color: UIColor) -> Double {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard color.getRed(&r, green: &g, blue: &b, alpha: &a) else { return 0 }
        func linear(_ v: CGFloat) -> Double {
            let x = Double(min(1, max(0, v)))
            return x <= 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4)
        }
        let red = 0.2126 * linear(r)
        let green = 0.7152 * linear(g)
        let blue = 0.0722 * linear(b)
        return red + green + blue
    }
}
