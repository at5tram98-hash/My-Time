import SwiftUI
import SceneKit
import MyTimeCore

/// 立体の世界を画面に置く。見えていない間は描かない。低電力モードでは、毎秒30枚にそろえて動かし続ける
struct WorldView: UIViewRepresentable {
    var map: WorldMap
    var playing: Bool
    var close = false
    /// 見る位置と向き
    var focus = 0.0
    var yaw = 0.0
    /// 増えるたびに、着いたときの動きをもう一度
    var arrivals = 0
    var onSpots: (([String: CGRect]) -> Void)?
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var still

    func makeUIView(context: Context) -> WorldSurface { WorldSurface(close: close) }
    func updateUIView(_ v: WorldSurface, context: Context) {
        v.onSpots = onSpots
        v.world.show(map, night: scheme == .dark, still: still)
        v.world.look(at: focus); v.world.turn(yaw)
        v.view.backgroundColor = DayWorld.haze(scheme == .dark)
        v.set(playing: playing, arrivals: arrivals)
        v.report(map)
    }
}

final class WorldSurface: UIView {
    let world: DayWorld
    let view = SCNView(frame: .zero, options: [SCNView.Option.preferredRenderingAPI.rawValue: SCNRenderingAPI.metal.rawValue])
    var onSpots: (([String: CGRect]) -> Void)?
    private var map: WorldMap?
    private var arrivals = 0
    private var reported: [String: CGRect] = [:]

    init(close: Bool) {
        world = DayWorld(close: close)
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        view.scene = world.scene; view.pointOfView = world.cameraNode; view.delegate = world
        view.antialiasingMode = .multisampling4X
        view.isUserInteractionEnabled = false; view.isPlaying = false
        addSubview(view)
        NotificationCenter.default.addObserver(self, selector: #selector(power), name: .NSProcessInfoPowerStateDidChange, object: nil)
        pace()
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    @objc private func power() { DispatchQueue.main.async { [weak self] in self?.pace() } }
    private func pace() { view.preferredFramesPerSecond = ProcessInfo.processInfo.isLowPowerModeEnabled ? 30 : 60 }

    func set(playing: Bool, arrivals: Int) {
        if arrivals != self.arrivals { self.arrivals = arrivals; world.arrive() }
        guard view.isPlaying != playing else { return }
        view.isPlaying = playing; view.rendersContinuously = playing
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        view.frame = bounds
        guard bounds.width > 0 else { return }
        world.resize(bounds.size)
        if let map { report(map) }
    }

    func report(_ m: WorldMap) {
        map = m
        guard bounds.width > 0, let onSpots else { return }
        var out: [String: CGRect] = [:]
        for s in m.stations { out[s.id] = world.spot(s) }
        guard out != reported else { return }
        reported = out
        DispatchQueue.main.async { onSpots(out) }
    }
}

/// 横に払うと、世界が少し回って戻る（縦のスクロールは、そのまま通す）
struct WorldDrag: ViewModifier {
    @Binding var yaw: Double
    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) { content.gesture(SidePan(yaw: $yaw)) } else { content }
    }

    @available(iOS 18.0, *)
    private struct SidePan: UIGestureRecognizerRepresentable {
        @Binding var yaw: Double
        func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }
        func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
            let g = UIPanGestureRecognizer(); g.delegate = context.coordinator; g.maximumNumberOfTouches = 1; return g
        }
        func handleUIGestureRecognizerAction(_ g: UIPanGestureRecognizer, context: Context) {
            switch g.state {
            case .changed:
                // 引くほど重くなる
                let x = Double(g.translation(in: g.view).x); yaw = -38 * tanh(x / 190)
            case .ended, .cancelled, .failed: yaw = 0
            default: break
            }
        }
        final class Coordinator: NSObject, UIGestureRecognizerDelegate {
            func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
                guard let p = g as? UIPanGestureRecognizer else { return true }
                let v = p.velocity(in: p.view); return abs(v.x) > abs(v.y) * 1.4
            }
        }
    }
}
