import SwiftUI

@Observable
final class BetaSettings {
    private static let key = "mytime.experimentalUI.v1"
    /// いまはベータモードを使えないようにしている（いつもオフ）。使えるようにするときは available を true に
    static let available = false
    static var isEnabled: Bool { available && UserDefaults.standard.bool(forKey: key) }
    var enabled = BetaSettings.isEnabled {
        didSet {
            if !Self.available { if enabled { enabled = false }; return }
            UserDefaults.standard.set(enabled, forKey: Self.key)
        }
    }
}

private struct MyTimeBetaKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var myTimeBeta: Bool {
        get { self[MyTimeBetaKey.self] }
        set { self[MyTimeBetaKey.self] = newValue }
    }
}

extension AnyTransition {
    static var betaReveal: Self {
        .offset(y: 7).combined(with: .opacity)
    }
}

private struct BetaAnimation<Value: Equatable>: ViewModifier {
    @Environment(\.myTimeBeta) private var beta
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let animation: Animation
    let value: Value

    func body(content: Content) -> some View {
        content.animation(beta && !reduceMotion ? animation : nil, value: value)
    }
}

extension View {
    func betaAnimation<Value: Equatable>(_ animation: Animation = .smooth(duration: 0.28), value: Value) -> some View {
        modifier(BetaAnimation(animation: animation, value: value))
    }
}

struct BetaPressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
            .opacity(configuration.isPressed ? 0.76 : 1)
            .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: configuration.isPressed)
    }
}

extension Color {
    func betaTimelineInk(in scheme: ColorScheme) -> Color {
        let style: UIUserInterfaceStyle = scheme == .dark ? .dark : .light
        let resolved = UIColor(self).resolvedColor(with: UITraitCollection(userInterfaceStyle: style))
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard resolved.getRed(&r, green: &g, blue: &b, alpha: &a) else { return .white }
        func linear(_ value: CGFloat) -> Double {
            let value = Double(value)
            return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        let luminance = 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
        return luminance > 0.19 ? .black : .white
    }
}
