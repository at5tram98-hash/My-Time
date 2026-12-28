import SceneKit
#if canImport(UIKit)
import UIKit
#endif

/// 立体の光：やわらかい空の光と、影を落とす斜めの日ざし（光の輪・きらめきは使わない）
enum LiveLight {
    static func add(to scene: SCNScene, night: Bool) {
        scene.lightingEnvironment.contents = sky(night)
        scene.lightingEnvironment.intensity = night ? 1.3 : 2.1
        let sun = SCNNode(); let l = SCNLight(); sun.light = l
        l.type = .directional
        l.intensity = night ? 980 : 1350
        l.color = night ? Toy.rgb(0xC9D6FF) : Toy.rgb(0xFFF3E2)
        l.castsShadow = true
        l.shadowMapSize = CGSize(width: 2048, height: 2048)
        l.shadowSampleCount = 12; l.shadowRadius = 5
        l.shadowColor = UIColor(white: 0, alpha: night ? 0.45 : 0.28)
        l.orthographicScale = 9; l.zNear = 1; l.zFar = 40
        l.automaticallyAdjustsShadowProjection = true
        sun.name = "sun"
        sun.at(-6, 11, 7); sun.look(at: SCNVector3(0, 0, -1.5))
        scene.rootNode.addChildNode(sun)
        // 影の側も、つぶれないように
        let fill = SCNNode(); fill.light = SCNLight(); fill.light?.type = .directional; fill.light?.intensity = night ? 260 : 420
        fill.light?.color = night ? Toy.rgb(0x9FB0E8) : Toy.rgb(0xDCE8FF)
        fill.at(9, 5, 8); fill.look(at: SCNVector3(0, 0, 0)); scene.rootNode.addChildNode(fill)
    }

    /// 上が明るく、下が少し暗いだけの、単純な環境光
    private static func sky(_ night: Bool) -> CGImage? {
        let w = 32, h = 64
        guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        let top = night ? Toy.rgb(0x7F8DB8) : Toy.rgb(0xFFFFFF), mid = night ? Toy.rgb(0x59648A) : Toy.rgb(0xE8EDF5), low = night ? Toy.rgb(0x343B57) : Toy.rgb(0xB9B4AC)
        guard let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [low.cgColor, mid.cgColor, top.cgColor] as CFArray, locations: [0, 0.5, 1]) else { return nil }
        c.drawLinearGradient(g, start: .zero, end: CGPoint(x: 0, y: h), options: [])
        return c.makeImage()
    }
}
