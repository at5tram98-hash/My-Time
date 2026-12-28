import SceneKit
#if canImport(UIKit)
import UIKit
#endif

// ホームの立体（10.6）の部品。角の丸い積み木のような形を、数字だけで組み立てる（模型のファイルは使わない）。
// 形は底が原点：y は「底の高さ」。向きは +z が手前。

enum Toy {
    // MARK: 色と材質

    static func rgb(_ hex: UInt32) -> UIColor {
        UIColor(red: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
    }
    static let white = rgb(0xF7F5F0), cream = rgb(0xEFE6D6), wood = rgb(0xC99A6B), darkWood = rgb(0x8A5F3E), ink = rgb(0x2B2D33), steel = rgb(0xA9B0BA)
    static let red = rgb(0xE5534B), orange = rgb(0xF0923B), yellow = rgb(0xF4C64E), green = rgb(0x5DB075), leaf = rgb(0x6BB56B), teal = rgb(0x3FA7A3)
    static let blue = rgb(0x4A8FE7), sky = rgb(0xA9D4F5), navy = rgb(0x33415C), purple = rgb(0x8E7CC3), pink = rgb(0xF29CB0), gray = rgb(0xC9CCD3), skin = rgb(0xF3C9A5), hair = rgb(0x3B2A22)

    static func mix(_ a: UIColor, _ b: UIColor, _ k: CGFloat) -> UIColor {
        func parts(_ c: UIColor) -> [CGFloat] {
            let s = c.cgColor.converted(to: CGColorSpace(name: CGColorSpace.sRGB)!, intent: .defaultIntent, options: nil)?.components ?? [0.5, 0.5, 0.5, 1]
            return s.count >= 3 ? s : [s[0], s[0], s[0], 1]
        }
        let x = parts(a), y = parts(b)
        return UIColor(red: x[0] + (y[0] - x[0]) * k, green: x[1] + (y[1] - x[1]) * k, blue: x[2] + (y[2] - x[2]) * k, alpha: 1)
    }

    static func mat(_ c: UIColor, alpha: CGFloat = 1, rough: CGFloat = 0.72, metal: CGFloat = 0) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.diffuse.contents = c; m.roughness.contents = rough; m.metalness.contents = metal
        if alpha < 1 { m.transparency = alpha; m.writesToDepthBuffer = false }
        return m
    }
    /// 光を受けない面（画面・札）
    static func flat(_ c: Any) -> SCNMaterial { let m = SCNMaterial(); m.lightingModel = .constant; m.diffuse.contents = c; m.isDoubleSided = true; return m }

    // MARK: 形（底が原点）

    private static func node(_ g: SCNGeometry, _ m: SCNMaterial, lift: Double) -> SCNNode {
        g.materials = [m]
        let n = SCNNode(geometry: g)
        n.pivot = SCNMatrix4MakeTranslation(0, .init(-lift), 0)
        return n
    }
    static func box(_ w: Double, _ h: Double, _ l: Double, _ c: UIColor, r: Double = 0.05) -> SCNNode { box(w, h, l, mat(c), r: r) }
    static func box(_ w: Double, _ h: Double, _ l: Double, _ m: SCNMaterial, r: Double = 0.05) -> SCNNode {
        let g = SCNBox(width: w, height: h, length: l, chamferRadius: min(r, min(w, h, l) / 2))
        g.chamferSegmentCount = 4
        return node(g, m, lift: h / 2)
    }
    static func cyl(_ r: Double, _ h: Double, _ c: UIColor) -> SCNNode { cyl(r, h, mat(c)) }
    static func cyl(_ r: Double, _ h: Double, _ m: SCNMaterial) -> SCNNode {
        let g = SCNCylinder(radius: r, height: h); g.radialSegmentCount = r > 1 ? 64 : 28
        return node(g, m, lift: h / 2)
    }
    static func ball(_ r: Double, _ c: UIColor) -> SCNNode { ball(r, mat(c)) }
    static func ball(_ r: Double, _ m: SCNMaterial) -> SCNNode {
        let g = SCNSphere(radius: r); g.segmentCount = r < 0.12 ? 14 : 28
        return node(g, m, lift: 0)
    }
    static func cap(_ r: Double, _ h: Double, _ c: UIColor) -> SCNNode {
        let g = SCNCapsule(capRadius: r, height: max(h, r * 2.01)); g.capSegmentCount = 12; g.radialSegmentCount = 20
        return node(g, mat(c), lift: h / 2)
    }
    static func cone(_ bottom: Double, _ top: Double, _ h: Double, _ c: UIColor) -> SCNNode {
        let g = SCNCone(topRadius: top, bottomRadius: bottom, height: h); g.radialSegmentCount = 28
        return node(g, mat(c), lift: h / 2)
    }
    static func ring(_ r: Double, _ pipe: Double, _ c: UIColor) -> SCNNode {
        let g = SCNTorus(ringRadius: r, pipeRadius: pipe); g.ringSegmentCount = 48; g.pipeSegmentCount = 14
        return node(g, mat(c), lift: 0)
    }
    /// 平たい形を押し出したもの（xy 平面。中心が原点）
    static func plate(_ path: UIBezierPath, depth: Double, _ m: SCNMaterial) -> SCNNode {
        path.flatness = 0.01
        let g = SCNShape(path: path, extrusionDepth: depth); g.materials = [m]
        return SCNNode(geometry: g)
    }
    static func group(_ kids: SCNNode...) -> SCNNode { let n = SCNNode(); kids.forEach(n.addChildNode); return n }

    // MARK: よく使う小物

    static func tree(_ s: Double = 1, _ c: UIColor = leaf) -> SCNNode {
        group(cyl(0.07, 0.5, darkWood), ball(0.36, c).at(0, 0.78, 0), ball(0.26, mix(c, white, 0.12)).at(0.18, 1.06, 0.06), ball(0.22, mix(c, ink, 0.08)).at(-0.2, 0.98, -0.04)).size(s)
    }
    static func pine(_ s: Double = 1) -> SCNNode {
        let c = mix(leaf, teal, 0.45)
        return group(cyl(0.06, 0.3, darkWood), cone(0.38, 0.05, 0.55, c).at(0, 0.24, 0), cone(0.29, 0.02, 0.5, mix(c, white, 0.1)).at(0, 0.55, 0)).size(s)
    }
    static func house(_ c: UIColor, _ roof: UIColor, _ s: Double = 1) -> SCNNode {
        let p = UIBezierPath(); p.move(to: CGPoint(x: -0.72, y: 0)); p.addLine(to: CGPoint(x: 0.72, y: 0)); p.addLine(to: CGPoint(x: 0, y: 0.56)); p.close()
        return group(box(1.15, 0.85, 1, c), plate(p, depth: 1.16, mat(roof)).at(0, 0.83, 0), box(0.26, 0.46, 0.06, darkWood).at(-0.2, 0, 0.5),
                     box(0.26, 0.26, 0.05, sky).at(0.26, 0.36, 0.5)).size(s)
    }
    static func plant(_ s: Double = 1) -> SCNNode {
        let n = group(cone(0.12, 0.16, 0.24, white))
        for i in 0..<6 {
            let a = Double(i) * 60
            n.add(cap(0.045, 0.42, i % 2 == 0 ? leaf : mix(leaf, ink, 0.12)).at(0, 0.2, 0).turn(24 + Double(i % 3) * 8, a, 0))
        }
        return n.size(s)
    }
    static func mug(_ c: UIColor = white) -> SCNNode {
        group(cyl(0.075, 0.14, c), cyl(0.06, 0.012, darkWood).at(0, 0.132, 0), ring(0.045, 0.014, c).at(0.085, 0.07, 0).turn(90, 0, 0))
    }
    static func books(_ colors: [UIColor]) -> SCNNode {
        let n = SCNNode()
        for (i, c) in colors.enumerated() {
            n.add(box(0.34, 0.07, 0.25, c, r: 0.015).at(0, Double(i) * 0.072, 0).turn(0, Double((i * 37) % 23) - 11, 0))
        }
        return n
    }
    static func table(_ w: Double, _ d: Double, _ h: Double, _ c: UIColor = wood) -> SCNNode {
        let n = group(box(w, 0.07, d, c, r: 0.03).at(0, h - 0.07, 0))
        for x in [-1.0, 1.0] { for z in [-1.0, 1.0] { n.add(box(0.07, h - 0.06, 0.07, mix(c, ink, 0.15), r: 0.02).at(x * (w / 2 - 0.08), 0, z * (d / 2 - 0.08))) } }
        return n
    }
    static func chair(_ c: UIColor, seat: Double = 0.46) -> SCNNode {
        let n = group(box(0.46, 0.08, 0.44, c, r: 0.03).at(0, seat - 0.08, 0), box(0.46, 0.5, 0.07, c, r: 0.03).at(0, seat + 0.04, -0.21))
        for x in [-0.18, 0.18] { for z in [-0.17, 0.17] { n.add(cyl(0.025, seat - 0.06, darkWood).at(x, 0, z)) } }
        return n
    }
    static func laptop(_ glow: UIColor = sky) -> SCNNode {
        group(box(0.46, 0.025, 0.3, steel, r: 0.01), group(box(0.46, 0.3, 0.02, steel, r: 0.01), box(0.41, 0.25, 0.005, flat(glow), r: 0).at(0, 0.025, 0.012)).at(0, 0.02, -0.15).turn(-14, 0, 0))
    }
    static func lamp() -> SCNNode {
        group(cyl(0.13, 0.03, ink), cyl(0.018, 1.45, ink), cone(0.24, 0.15, 0.26, yellow).at(0, 1.36, 0))
    }
    static func cloud(_ s: Double = 1) -> SCNNode {
        group(ball(0.24, white), ball(0.18, white).at(0.24, -0.03, 0), ball(0.16, white).at(-0.24, -0.04, 0), ball(0.15, white).at(0.06, 0.13, 0.05)).size(s)
    }
    static func rug(_ r: Double, _ c: UIColor) -> SCNNode { group(cyl(r, 0.025, c), cyl(r * 0.8, 0.03, mix(c, white, 0.35))) }
    static func rug(_ w: Double, _ d: Double, _ c: UIColor) -> SCNNode { group(box(w, 0.03, d, c, r: 0.01), box(w * 0.86, 0.036, d * 0.82, mix(c, white, 0.35), r: 0.01)) }
}

// MARK: - 置き方

extension SCNNode {
    @discardableResult func at(_ x: Double, _ y: Double, _ z: Double) -> Self { simdPosition = .init(Float(x), Float(y), Float(z)); return self }
    /// 向き（度）：x は前へ倒す、y は左右へ回す、z は横へ倒す
    @discardableResult func turn(_ x: Double, _ y: Double, _ z: Double) -> Self {
        simdEulerAngles = SIMD3(Float(x), Float(y), Float(z)) * (.pi / 180); return self
    }
    @discardableResult func size(_ s: Double) -> Self { simdScale = .init(repeating: Float(s)); return self }
    @discardableResult func size(_ x: Double, _ y: Double, _ z: Double) -> Self { simdScale = .init(Float(x), Float(y), Float(z)); return self }
    @discardableResult func add(_ kids: SCNNode...) -> Self { kids.forEach(addChildNode); return self }
}

// MARK: - 動き

/// 時刻から決まる動き。どこから見始めても同じで、止めてまた動かしても飛ばない
enum Beat {
    static func wave(_ t: Double, _ period: Double, _ phase: Double = 0) -> Double { sin(2 * .pi * (t / period + phase)) }
    /// 0〜1 を繰り返す
    static func loop(_ t: Double, _ period: Double, _ phase: Double = 0) -> Double { let v = (t / period + phase).truncatingRemainder(dividingBy: 1); return v < 0 ? v + 1 : v }
    static func ease(_ x: Double) -> Double { let v = min(1, max(0, x)); return v * v * (3 - 2 * v) }
    static func mix(_ a: Double, _ b: Double, _ k: Double) -> Double { a + (b - a) * k }
    /// period 秒で1まわりする、なめらかな動き。(割合, 値) を時刻順に
    static func keys(_ t: Double, _ period: Double, _ points: [(Double, Double)]) -> Double {
        let p = loop(t, period)
        guard let first = points.first, let last = points.last else { return 0 }
        if p <= first.0 { return first.1 }
        for (a, b) in zip(points, points.dropFirst()) where p <= b.0 { return mix(a.1, b.1, ease((p - a.0) / max(0.0001, b.0 - a.0))) }
        return last.1
    }
}

// MARK: - 人

/// 関節のある人。姿勢は角度（度）だけで決める
final class ToyPerson {
    struct Arm { var fwd = 6.0, out = 8.0, bend = 14.0 }
    struct Leg { var fwd = 0.0, out = 0.0, bend = 0.0 }

    let root = SCNNode()
    /// 腰の高さ（立っているとき 0.84）
    let hips = SCNNode()
    let chest = SCNNode(), head = SCNNode()
    private let shoulderL = SCNNode(), shoulderR = SCNNode(), elbowL = SCNNode(), elbowR = SCNNode()
    private let hipL = SCNNode(), hipR = SCNNode(), kneeL = SCNNode(), kneeR = SCNNode()
    private var eyes: [SCNNode] = []
    /// 手に持つもの
    let handL = SCNNode(), handR = SCNNode()
    static let stand = 0.84

    init(top: UIColor, pants: UIColor = Toy.navy, hair: UIColor = Toy.hair, long: Bool = false, bare: Bool = false) {
        let skin = Toy.skin, sleeve = bare ? skin : top
        root.add(hips.at(0, Self.stand, 0))
        hips.add(Toy.cap(0.2, 0.42, pants).at(0, -0.14, 0).size(1.02, 0.8, 0.86), chest)
        chest.add(Toy.cap(0.215, 0.68, bare ? skin : top).at(0, -0.02, 0).size(1, 1, 0.82), Toy.cyl(0.075, 0.12, skin).at(0, 0.6, 0), head.at(0, 0.7, 0))
        // 頭：髪は後ろと上だけ
        head.add(Toy.ball(0.255, skin).at(0, 0.2, 0).size(1, 1.02, 0.96))
        head.add(Toy.ball(0.275, hair).at(0, 0.25, -0.06).size(1.02, 1, 0.9), Toy.cap(0.075, 0.36, hair).at(0.18, 0.405, 0.135).turn(0, 0, 90))
        if long { head.add(Toy.cap(0.2, 0.62, hair).at(0, -0.12, -0.14).size(1.15, 1, 0.6)) }
        for x in [-0.085, 0.085] {
            let eye = Toy.ball(0.034, Toy.ink).at(x, 0.2, 0.226); eyes.append(eye); head.add(eye)
            head.add(Toy.ball(0.036, Toy.mix(skin, Toy.red, 0.28)).at(x * 1.75, 0.13, 0.2).size(1.1, 0.7, 0.4))
        }
        for (s, shoulder, elbow, hand) in [(1.0, shoulderL, elbowL, handL), (-1.0, shoulderR, elbowR, handR)] {
            chest.add(shoulder.at(s * 0.235, 0.5, 0))
            shoulder.add(Self.limb(0.078, 0.36, sleeve), elbow.at(0, -0.3, 0))
            elbow.add(Self.limb(0.064, 0.32, bare ? skin : Toy.mix(top, skin, 0.0)), Toy.ball(0.078, skin).at(0, -0.31, 0), hand.at(0, -0.33, 0))
        }
        for (s, hip, knee) in [(1.0, hipL, kneeL), (-1.0, hipR, kneeR)] {
            hips.add(hip.at(s * 0.11, 0, 0))
            hip.add(Self.limb(0.1, 0.5, pants), knee.at(0, -0.41, 0))
            knee.add(Self.limb(0.085, 0.46, pants), Toy.box(0.17, 0.11, 0.29, bare ? skin : Toy.white, r: 0.05).at(0, -0.45, 0.05))
        }
        pose()
    }

    private static func limb(_ r: Double, _ l: Double, _ c: UIColor) -> SCNNode { SCNNode().add(Toy.cap(r, l, c).at(0, -l + r * 0.6, 0)) }

    /// lean は前へ、sway は横へ、twist は左右へ
    func pose(hip y: Double = ToyPerson.stand, lean: Double = 0, sway: Double = 0, twist: Double = 0, l: Arm = Arm(), r: Arm = Arm(), ll: Leg = Leg(), rl: Leg = Leg()) {
        hips.simdPosition.y = Float(y)
        chest.turn(lean, twist, sway)
        shoulderL.turn(-l.fwd, 0, l.out); shoulderR.turn(-r.fwd, 0, -r.out)
        elbowL.turn(-l.bend, 0, 0); elbowR.turn(-r.bend, 0, 0)
        hipL.turn(-ll.fwd, 0, ll.out); hipR.turn(-rl.fwd, 0, -rl.out)
        kneeL.turn(ll.bend, 0, 0); kneeR.turn(rl.bend, 0, 0)
    }
    /// 腰かける（座面の高さ）
    func sit(_ seat: Double, lean: Double = 0, sway: Double = 0, twist: Double = 0, l: Arm, r: Arm, ll: Leg = Leg(fwd: 88, out: 3, bend: 86), rl: Leg = Leg(fwd: 88, out: 3, bend: 86)) {
        pose(hip: seat + 0.12, lean: lean, sway: sway, twist: twist, l: l, r: r, ll: ll, rl: rl)
    }
    /// 顔の向き：うなずく・見回す・傾ける
    func look(_ nod: Double, _ side: Double = 0, _ tilt: Double = 0) { head.turn(nod, side, tilt) }
    /// まばたき
    func blink(_ t: Double) {
        let p = Beat.loop(t, 3.7), shut = p > 0.96 ? 0.12 : 1
        for e in eyes { e.size(1, shut, 1) }
    }
    func closeEyes() { for e in eyes { e.size(1.3, 0.15, 1) } }
    /// 歩く・走る。stride は足の開き
    func walk(_ t: Double, period: Double, stride: Double, bend: Double = 38, lean: Double = 3, arms: Double = 1, l: Arm? = nil, r: Arm? = nil) {
        let a = Beat.wave(t, period), up = abs(Beat.wave(t, period, 0.25))
        func leg(_ v: Double, _ phase: Double) -> Leg { Leg(fwd: v * stride, bend: 6 + max(0, Beat.wave(t, period, phase + 0.25)) * bend) }
        pose(hip: Self.stand - 0.03 + up * 0.035, lean: lean, twist: a * 5,
             l: l ?? Arm(fwd: -a * stride * 0.9 * arms, out: 9, bend: 14 + bend * 0.5), r: r ?? Arm(fwd: a * stride * 0.9 * arms, out: 9, bend: 14 + bend * 0.5),
             ll: leg(a, 0), rl: leg(-a, 0.5))
    }
}
