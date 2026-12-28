import SwiftUI
import UIKit
import MyTimeCore

/// 流れる矢印。進む向きへ、途切れずに送られ続ける。
/// 動きは画面の描画側（Core Animation）に任せるので、低電力モードでも、ほかの処理が混んでいてもかくつかない。
struct FlowArrows: UIViewRepresentable {
    enum Way { case down, right }
    var way: Way = .down
    var tint: Color
    /// 1つ分の間隔と、線の太さ
    var step: CGFloat = 14
    var size: CGFloat = 7
    var line: CGFloat = 2.4
    /// 1つ分を進む秒数
    var seconds: Double = 0.9
    var moving = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeUIView(context: Context) -> FlowArrowsView { FlowArrowsView() }
    func updateUIView(_ v: FlowArrowsView, context: Context) {
        v.set(.init(right: way == .right, tint: UIColor(tint), step: step, size: size, line: line, seconds: seconds, moving: moving && !reduceMotion))
    }
}

final class FlowArrowsView: UIView {
    struct Look: Equatable { var right: Bool; var tint: UIColor; var step, size, line: CGFloat; var seconds: Double; var moving: Bool }
    private var look: Look?
    private let copies = CAReplicatorLayer(), arrow = CAShapeLayer(), fade = CAGradientLayer()
    private var laid: CGSize = .zero

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        clipsToBounds = true
        arrow.fillColor = nil; arrow.lineCap = .round; arrow.lineJoin = .round
        copies.addSublayer(arrow)
        layer.addSublayer(copies)
        // 両端は消え入るように（切れて見えない）
        fade.colors = [UIColor.clear.cgColor, UIColor.black.cgColor, UIColor.black.cgColor, UIColor.clear.cgColor]
        layer.mask = fade
        NotificationCenter.default.addObserver(self, selector: #selector(restart), name: UIApplication.willEnterForegroundNotification, object: nil)
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (v: FlowArrowsView, _: UITraitCollection) in v.paint() }
    }
    required init?(coder: NSCoder) { fatalError() }

    func set(_ new: Look) {
        guard new != look else { return }
        look = new; laid = .zero
        setNeedsLayout()
    }

    override func didMoveToWindow() { super.didMoveToWindow(); restart() }
    @objc private func restart() { guard window != nil else { return }; animate() }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let k = look, bounds.size != laid, bounds.width > 0, bounds.height > 0 else { return }
        laid = bounds.size
        CATransaction.begin(); CATransaction.setDisableActions(true)
        let length = k.right ? bounds.width : bounds.height, across = k.right ? bounds.height : bounds.width
        let path = UIBezierPath(), half = k.size / 2, c = across / 2
        if k.right {
            path.move(to: CGPoint(x: -half / 2, y: c - half)); path.addLine(to: CGPoint(x: half / 2, y: c)); path.addLine(to: CGPoint(x: -half / 2, y: c + half))
        } else {
            path.move(to: CGPoint(x: c - half, y: -half / 2)); path.addLine(to: CGPoint(x: c, y: half / 2)); path.addLine(to: CGPoint(x: c + half, y: -half / 2))
        }
        arrow.path = path.cgPath; arrow.lineWidth = k.line
        copies.frame = bounds; fade.frame = bounds
        copies.instanceCount = Int(length / k.step) + 3
        copies.instanceTransform = CATransform3DMakeTranslation(k.right ? k.step : 0, k.right ? 0 : k.step, 0)
        let edge = Double(min(0.45, k.step / max(1, length)))
        fade.startPoint = k.right ? CGPoint(x: 0, y: 0.5) : CGPoint(x: 0.5, y: 0)
        fade.endPoint = k.right ? CGPoint(x: 1, y: 0.5) : CGPoint(x: 0.5, y: 1)
        fade.locations = [0, NSNumber(value: edge), NSNumber(value: 1 - edge), 1]
        CATransaction.commit()
        paint(); animate()
    }

    private func paint() { arrow.strokeColor = look?.tint.resolvedColor(with: traitCollection).cgColor }

    private func animate() {
        arrow.removeAnimation(forKey: "flow")
        guard let k = look, k.moving else { return }
        let a = CABasicAnimation(keyPath: k.right ? "transform.translation.x" : "transform.translation.y")
        a.fromValue = -k.step; a.toValue = 0; a.duration = k.seconds; a.repeatCount = .infinity
        // 全部の矢印が同じ歩調で流れるように、時刻にそろえる
        a.beginTime = arrow.convertTime(CACurrentMediaTime(), from: nil) - CACurrentMediaTime().truncatingRemainder(dividingBy: k.seconds)
        arrow.add(a, forKey: "flow")
    }
}

extension TravelLeg.Mode {
    /// 「電車で40分」の前半
    var byText: String { self == .walk ? "歩いて" : "\(label)で" }
}
