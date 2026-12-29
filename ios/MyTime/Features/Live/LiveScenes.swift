import SceneKit
#if canImport(UIKit)
import UIKit
import MyTimeCore
#endif

/// 台の上の1場面。人と小物が、していることそのままに動く。
/// 人を置かないとき（この先の予定）は、小物だけの静かな模型になる
struct Diorama {
    enum Kind: Hashable {
        case scene(LiveScene)
        case ride(TravelLeg.Mode)
        /// 何も入っていない時間（家の前）
        case home
    }
    static let radius = 2.1
    var root = SCNNode()
    /// 時刻（秒）を渡すと、その瞬間の姿になる
    var tick: ((Double) -> Void)?

    static func make(_ kind: Kind, tint: UIColor, live: Bool) -> Diorama {
        var d: Diorama
        switch kind {
        case .scene(.ride): d = ride(.train, tint, live)
        case .scene(let s): d = build(s, tint, live)
        case .ride(let m): d = ride(m, tint, live)
        case .home: d = home(tint, live)
        }
        d.root.add(base(tint))
        return d
    }

    /// 台：色の付いた厚い縁と、淡い上の面
    static func base(_ tint: UIColor) -> SCNNode {
        let r = radius, side = SCNCylinder(radius: r, height: 0.34), n = SCNNode(geometry: side)
        side.radialSegmentCount = 72; side.materials = [Toy.mat(tint)]
        return Toy.group(n.at(0, -0.2, 0), Toy.cyl(r * 0.945, 0.04, Toy.mix(tint, Toy.white, 0.8)).at(0, -0.04, 0))
    }

    // MARK: 共通の動き

    private typealias P = ToyPerson
    private typealias Arm = ToyPerson.Arm
    private typealias Leg = ToyPerson.Leg

    /// 湯気：上がりながら大きくなって消える
    private static func steam(_ n: Int = 4, _ r: Double = 0.05, height: Double = 0.6) -> (SCNNode, (Double) -> Void) {
        let root = SCNNode()
        let puffs = (0..<n).map { _ in Toy.ball(r, Toy.mat(Toy.white, alpha: 0.55)) }
        puffs.forEach { $0.castsShadow = false; root.addChildNode($0) }
        return (root, { t in
            for (i, p) in puffs.enumerated() {
                let k = Beat.loop(t, 2.8, Double(i) / Double(n))
                p.at(Beat.wave(t, 2.2, Double(i) * 0.3) * 0.04, k * height, 0).size(0.5 + k * 1.3)
                p.opacity = CGFloat(min(1, k * 5) * (1 - k))
            }
        })
    }

    /// 画面や黒板に、行が書かれていく
    private static func lines(_ n: Int, w: Double, gap: Double, thick: Double = 0.022, _ c: UIColor, seconds: Double) -> (SCNNode, (Double) -> Void) {
        let root = SCNNode()
        let share = (0..<n).map { [0.92, 0.66, 0.8, 0.5, 0.74][$0 % 5] }
        let rows = (0..<n).map { i -> SCNNode in
            let g = SCNPlane(width: w * share[i], height: thick); g.materials = [Toy.flat(c)]; g.cornerRadius = thick / 2
            let b = SCNNode(geometry: g); b.pivot = SCNMatrix4MakeTranslation(.init(-w * share[i] / 2), 0, 0)
            b.castsShadow = false
            root.addChildNode(b.at(0, -Double(i) * gap, 0)); return b
        }
        return (root, { t in
            let p = Beat.loop(t, seconds) * Double(n + 1)
            for (i, b) in rows.enumerated() { b.size(max(0.001, Beat.ease(p - Double(i))), 1, 1); b.isHidden = p <= Double(i) }
        })
    }

    /// ハートの縁
    private static let heartLine: [(Double, Double)] = (1..<40).map { i in
        let a = Double.pi + Double(i) / 40 * 2 * .pi, q = sin(a)
        let y: Double = 13 * cos(a) - 5 * cos(2 * a) - 2 * cos(3 * a) - cos(4 * a)
        return (-16 * q * q * q / 100, y / 100)
    }

    // MARK: 場面

    private static func build(_ s: LiveScene, _ tint: UIColor, _ live: Bool) -> Diorama {
        var d = Diorama()
        let root = d.root
        func person(_ top: UIColor? = nil, long: Bool = false, bare: Bool = false, pants: UIColor = Toy.navy) -> P? {
            guard live else { return nil }
            return P(top: top ?? tint, pants: pants, long: long, bare: bare)
        }

        switch s {
        case .rest:
            // ひじ掛け椅子で、飲み物を手に
            let c = Toy.mix(tint, Toy.white, 0.15), dark = Toy.mix(tint, Toy.ink, 0.12)
            let sofa = Toy.group(Toy.box(1.25, 0.42, 1.0, c, r: 0.14).at(0, 0.08, 0), Toy.box(1.25, 0.95, 0.34, c, r: 0.16).at(0, 0.3, -0.42),
                                 Toy.box(0.28, 0.62, 1.02, dark, r: 0.13).at(0.62, 0.1, 0.02), Toy.box(0.28, 0.62, 1.02, dark, r: 0.13).at(-0.62, 0.1, 0.02),
                                 Toy.box(0.42, 0.36, 0.14, Toy.yellow, r: 0.07).at(0.34, 0.5, -0.2).turn(-16, 0, 14))
            let seat = SCNNode().add(sofa).at(-0.15, 0, -0.25).turn(0, 20, 0)
            root.add(seat)
            root.add(Toy.group(Toy.cyl(0.3, 0.05, Toy.wood).at(0, 0.48, 0), Toy.cyl(0.04, 0.48, Toy.darkWood), Toy.cyl(0.18, 0.03, Toy.darkWood), Toy.books([Toy.teal, Toy.orange]).at(0, 0.53, 0)).at(1.05, 0, 0.35))
            guard let p = person() else { root.add(Toy.mug(Toy.orange).size(1.4).at(1.05, 0.68, 0.35)); break }
            seat.add(p.root.at(0, 0, -0.02))
            let mug = Toy.mug(Toy.orange).size(1.35), (st, stTick) = steam(4, 0.028, height: 0.34)
            p.handR.add(mug.at(0, -0.02, 0.1)); mug.add(st.at(0, 0.15, 0))
            d.tick = { t in
                // ときどき口へ運び、足先を揺らす
                let sip = Beat.keys(t, 8, [(0.05, 0), (0.2, 1), (0.34, 1), (0.5, 0)]), b = Beat.wave(t, 4)
                p.sit(0.5, lean: -14 + b * 1.2 + sip * 4, l: Arm(fwd: 34, out: 26, bend: 42), r: Arm(fwd: 38 + sip * 22, out: 12 - sip * 8, bend: 62 + sip * 52),
                      ll: Leg(fwd: 80, out: 5, bend: 62), rl: Leg(fwd: 80, out: 4, bend: 44 + Beat.wave(t, 1.6) * 8))
                // 傾いた腕の先でも、カップはまっすぐ
                mug.turn(86 + sip * 52 - sip * 20, 0, 0)
                p.look(6 - sip * 12, Beat.wave(t, 9) * 12, Beat.wave(t, 5) * 4); p.blink(t); stTick(t)
            }

        case .sleep:
            let bed = Toy.group(Toy.box(1.5, 0.3, 2.3, Toy.wood, r: 0.08), Toy.box(1.42, 0.22, 2.2, Toy.white, r: 0.1).at(0, 0.28, 0), Toy.box(1.54, 0.95, 0.12, Toy.darkWood, r: 0.06).at(0, 0, -1.14),
                                Toy.box(0.86, 0.17, 0.46, Toy.mix(tint, Toy.white, 0.72), r: 0.085).at(0, 0.48, -0.8))
            let quilt = Toy.box(1.5, 0.42, 1.36, Toy.mix(tint, Toy.white, 0.1), r: 0.18), fold = Toy.box(1.52, 0.44, 0.24, Toy.mix(tint, Toy.white, 0.6), r: 0.14)
            let turned = SCNNode().add(bed, quilt.at(0, 0.42, 0.44), fold.at(0, 0.43, -0.2)).at(0.1, 0, -0.05).turn(0, 28, 0)
            root.add(turned, Toy.group(Toy.box(0.46, 0.44, 0.42, Toy.wood), Toy.cyl(0.08, 0.03, Toy.ink).at(0, 0.44, 0), Toy.cone(0.15, 0.1, 0.18, Toy.yellow).at(0, 0.52, 0)).at(-1.35, 0, -0.75))
            guard let p = person() else { break }
            turned.add(p.root.at(0, 0.56, 0.98).turn(-90, 0, 0)); p.closeEyes()
            p.pose(l: Arm(fwd: -4, out: 12, bend: 6), r: Arm(fwd: -4, out: 12, bend: 6)); p.look(16)
            let zs = (0..<3).map { _ -> SCNNode in
                let z = UIBezierPath(); z.move(to: CGPoint(x: -0.1, y: 0.1))
                for q in [(0.1, 0.1), (0.1, 0.055), (-0.03, -0.055), (0.1, -0.055), (0.1, -0.1), (-0.1, -0.1), (-0.1, -0.055), (0.03, 0.055), (-0.1, 0.055)] { z.addLine(to: CGPoint(x: q.0, y: q.1)) }
                z.close()
                return Toy.plate(z, depth: 0.05, Toy.mat(Toy.mix(tint, Toy.ink, 0.1)))
            }
            zs.forEach { root.addChildNode($0) }
            d.tick = { t in
                let b = Beat.wave(t, 4.6)
                quilt.size(1, 1 + b * 0.09, 1); fold.size(1, 1 + b * 0.05, 1); p.look(24 + b * 1.5, 16)
                for (i, z) in zs.enumerated() {
                    let k = Beat.loop(t, 4.6, Double(i) / 3)
                    z.at(-0.35 + k * 0.45 + Beat.wave(t, 2.3, Double(i) / 3) * 0.05, 1.0 + k * 1.1, -0.6).turn(0, 0, Beat.wave(t, 3, Double(i) / 3) * 14).size(0.7 + k * 1.1)
                    z.opacity = CGFloat(min(1, k * 6) * min(1, (1 - k) * 3))
                }
            }

        case .meal:
            let set = SCNNode().at(0, 0, 0.05).turn(0, 22, 0); root.add(set)
            let bowl = Toy.group(Toy.cone(0.1, 0.2, 0.13, tint), Toy.cyl(0.17, 0.02, Toy.cream).at(0, 0.115, 0))
            let dish = Toy.group(Toy.cyl(0.25, 0.025, Toy.white), Toy.cap(0.07, 0.3, Toy.orange).at(-0.06, 0.09, 0).turn(90, 30, 0), Toy.ball(0.07, Toy.leaf).at(0.12, 0.07, 0.03), Toy.ball(0.055, Toy.red).at(0.11, 0.07, -0.1))
            set.add(Toy.table(1.5, 0.85, 0.72).at(0, 0, 0.48), Toy.chair(Toy.mix(tint, Toy.white, 0.25)).at(0, 0, -0.35),
                    bowl.at(0.3, 0.72, 0.42), dish.at(-0.22, 0.72, 0.5), Toy.group(Toy.cyl(0.065, 0.17, Toy.sky)).at(0.56, 0.72, 0.62))
            let (st, stTick) = steam(4, 0.05, height: 0.5); set.add(st.at(0.3, 0.88, 0.42))
            guard let p = person() else { break }
            set.add(p.root.at(0, 0, -0.32))
            for x in [-0.018, 0.022] { p.handR.add(Toy.cyl(0.01, 0.34, Toy.darkWood).at(x, 0, 0.02).turn(100, x * 200, 0)) }
            let bite = Toy.ball(0.045, Toy.orange); p.handR.add(bite.at(0, -0.05, 0.33))
            d.tick = { t in
                // 皿から口へ、かんでから、また皿へ
                let k = Beat.keys(t, 3.6, [(0, 0), (0.12, 0), (0.42, 1), (0.6, 1), (0.92, 0), (1, 0)]), chew = k > 0.9 ? 1.0 : 0
                p.sit(0.46, lean: 6 + (1 - k) * 8, l: Arm(fwd: 48, out: 6, bend: 44), r: Arm(fwd: 46 + k * 12, out: 10 - k * 14, bend: 42 + k * 72))
                p.look((1 - k) * 16 + Beat.wave(t, 0.42) * 2.4 * chew, 0, 0); p.blink(t); stTick(t)
                let q = Beat.loop(t, 3.6); bite.isHidden = q < 0.1 || q > 0.46
            }

        case .cook:
            let counter = Toy.group(Toy.box(2.3, 0.78, 0.72, Toy.white, r: 0.04), Toy.box(2.4, 0.07, 0.8, Toy.wood, r: 0.03).at(0, 0.78, 0), Toy.box(0.8, 0.05, 0.56, Toy.ink, r: 0.02).at(0.42, 0.84, 0),
                                    Toy.box(0.7, 0.42, 0.03, Toy.gray).at(0.42, 0.2, 0.36))
            let pot = Toy.group(Toy.cyl(0.19, 0.22, Toy.red), Toy.cyl(0.2, 0.03, Toy.steel).at(0, 0.21, 0), Toy.ball(0.03, Toy.ink).at(0, 0.26, 0))
            let set = SCNNode().at(0, 0, 0.25).turn(0, 20, 0); root.add(set)
            set.add(counter, pot.at(0.66, 0.89, -0.02), Toy.box(0.5, 0.04, 0.34, Toy.cream).at(-0.65, 0.85, 0.05), Toy.ball(0.09, Toy.red).at(-0.5, 0.96, 0.08), Toy.cap(0.05, 0.3, Toy.orange).at(-0.62, 0.93, 0.14).turn(90, 60, 0))
            let (st, stTick) = steam(5, 0.06, height: 0.7); set.add(st.at(0.66, 1.12, 0))
            let pan = Toy.group(Toy.cone(0.2, 0.25, 0.07, Toy.ink), Toy.box(0.05, 0.03, 0.36, Toy.darkWood).at(0, 0.04, -0.4))
            guard let p = person() else { set.add(pan.at(0.2, 0.89, 0.04)); break }
            set.add(p.root.at(0.02, 0.0, -0.78), pan)
            // エプロン
            p.chest.add(Toy.box(0.32, 0.4, 0.04, Toy.white, r: 0.02).at(0, 0.02, 0.17))
            let food = [Toy.orange, Toy.leaf, Toy.yellow].map { Toy.box(0.075, 0.075, 0.075, $0, r: 0.02) }; food.forEach { set.addChildNode($0) }
            d.tick = { t in
                // フライパンをあおると、具が弧を描いて戻る
                let k = Beat.loop(t, 1.7), toss = Beat.keys(t, 1.7, [(0, 0), (0.18, -1), (0.32, 1), (0.55, 0), (1, 0)])
                pan.at(0.18, 0.93 + max(0, toss) * 0.14, 0.12 + toss * 0.05).turn(-toss * 16, 0, 0)
                for (i, f) in food.enumerated() {
                    let a = min(1, max(0, (k - 0.26 - Double(i) * 0.025) / 0.42)), h = 4 * a * (1 - a)
                    f.at(0.1 + Double(i) * 0.08, 1.0 + max(0, toss) * 0.14 + h * (0.55 + Double(i) * 0.08), 0.12 + Beat.wave(a, 1) * 0.05).turn(a * 360, a * 180, 0)
                }
                p.pose(lean: 9 + toss * 2, l: Arm(fwd: 48 + toss * 6, out: 2, bend: 34 + max(0, toss) * 14), r: Arm(fwd: 30, out: 20, bend: 52 + Beat.wave(t, 1.7) * 4))
                p.look(12 - max(0, toss) * 18, 6); p.blink(t); stTick(t)
            }

        case .bath:
            let tub = SCNNode().at(0, 0, 0).turn(0, 18, 0); root.add(tub)
            let c = Toy.white
            tub.add(Toy.box(2.2, 0.16, 1.15, c, r: 0.08), Toy.box(2.2, 0.72, 0.14, c, r: 0.07).at(0, 0, 0.5), Toy.box(2.2, 0.72, 0.14, c, r: 0.07).at(0, 0, -0.5), Toy.box(0.14, 0.72, 1.14, c, r: 0.07).at(1.05, 0, 0), Toy.box(0.14, 0.72, 1.14, c, r: 0.07).at(-1.05, 0, 0),
                    Toy.group(Toy.cyl(0.035, 0.42, Toy.steel), Toy.box(0.06, 0.06, 0.3, Toy.steel).at(0, 0.38, 0.12)).at(1.02, 0.7, -0.2).turn(0, -90, 0))
            let water = Toy.box(1.98, 0.02, 0.92, Toy.mat(Toy.sky, alpha: 0.82, rough: 0.2), r: 0.01); tub.add(water.at(0, 0.56, 0)); water.renderingOrder = 5
            let duck = Toy.group(Toy.ball(0.11, Toy.yellow).size(1.2, 0.85, 1), Toy.ball(0.075, Toy.yellow).at(0.09, 0.12, 0), Toy.cone(0.03, 0.005, 0.06, Toy.orange).at(0.16, 0.12, 0).turn(0, 0, -90), Toy.ball(0.012, Toy.ink).at(0.14, 0.15, 0.05))
            tub.add(duck.at(0.5, 0.62, 0.2))
            
            let foam: [SCNNode] = (0..<9).map { (i: Int) -> SCNNode in
                let r: Double = 0.09 + Double(i % 3) * 0.035, x: Double = -0.15 + Double(i % 5) * 0.17, z: Double = -0.3 + Double((i * 5) % 7) * 0.1
                return Toy.ball(r, Toy.white).at(x, 0.58, z)
            }
            foam.forEach { tub.addChildNode($0) }
            let (st, stTick) = steam(6, 0.08, height: 1.0); tub.add(st.at(0.1, 0.65, 0))
            guard let p = person(bare: true, pants: Toy.skin) else { break }
            tub.add(p.root.at(-0.55, -0.12, 0).turn(0, 90, 0))
            p.head.add(Toy.box(0.3, 0.09, 0.24, Toy.mix(tint, Toy.white, 0.4), r: 0.04).at(0, 0.44, 0))
            d.tick = { t in
                let b = Beat.wave(t, 4), wash = Beat.keys(t, 7, [(0.1, 0), (0.25, 1), (0.6, 1), (0.78, 0)])
                p.sit(0.3, lean: -16 + b, l: Arm(fwd: 40, out: 44, bend: 24), r: Arm(fwd: 40 + wash * 34, out: 30 - wash * 40, bend: 26 + wash * 50 + Beat.wave(t, 0.8) * 9 * wash), ll: Leg(fwd: 88, bend: 10), rl: Leg(fwd: 88, bend: 10))
                p.look(-6 + b * 3, Beat.wave(t, 7) * 16, 0); p.blink(t); stTick(t)
                duck.at(0.5 + Beat.wave(t, 6) * 0.12, 0.62 + Beat.wave(t, 1.9) * 0.02, 0.18).turn(0, Beat.wave(t, 6, 0.2) * 40, Beat.wave(t, 1.9, 0.2) * 7)
                water.simdPosition.y = Float(0.56 + b * 0.008)
                for (i, f) in foam.enumerated() { f.simdPosition.y = Float(0.57 + Beat.wave(t, 2.6, Double(i) * 0.17) * 0.018) }
            }

        case .study:
            let set = SCNNode().at(0, 0, 0.1).turn(0, 26, 0); root.add(set)
            let lamp = Toy.group(Toy.cyl(0.11, 0.03, Toy.ink), Toy.cyl(0.016, 0.42, Toy.ink).turn(0, 0, -16), Toy.cyl(0.016, 0.34, Toy.ink).at(0.12, 0.42, 0).turn(0, 0, 52), Toy.cone(0.13, 0.05, 0.13, tint).at(-0.17, 0.5, 0))
            let note = Toy.group(Toy.box(0.3, 0.018, 0.4, Toy.white, r: 0.005).at(-0.15, 0, 0), Toy.box(0.3, 0.018, 0.4, Toy.white, r: 0.005).at(0.15, 0, 0), Toy.box(0.62, 0.01, 0.42, tint, r: 0.004).at(0, -0.008, 0))
            set.add(Toy.table(1.7, 0.8, 0.74).at(0, 0, 0.5), Toy.chair(Toy.gray).at(0, 0, -0.3), note.at(-0.05, 0.75, 0.42), lamp.at(0.66, 0.74, 0.5), Toy.books([Toy.navy, Toy.red, Toy.teal]).at(-0.62, 0.74, 0.58), Toy.mug(Toy.yellow).at(0.4, 0.74, 0.72))
            let (ink, inkTick) = lines(6, w: 0.22, gap: 0.05, thick: 0.012, Toy.navy, seconds: 9)
            set.add(ink.at(0.2, 0.772, 0.28).turn(-90, 180, 0))
            guard let p = person() else { inkTick(7); break }
            set.add(p.root.at(0, 0, -0.27))
            p.handR.add(Toy.cyl(0.014, 0.24, Toy.orange).at(0, -0.04, 0.02).turn(60, 0, 20))
            let page = Toy.box(0.29, 0.006, 0.39, Toy.cream, r: 0.002); page.pivot = SCNMatrix4MakeTranslation(-0.145, 0, 0); set.add(page.at(-0.05, 0.775, 0.42))
            d.tick = { t in
                // 書いて、考えて、9秒ごとに1枚めくる
                let q = Beat.loop(t, 9), think = Beat.keys(t, 9, [(0.55, 0), (0.62, 1), (0.76, 1), (0.83, 0)]), w = 1 - think
                let left = Arm(fwd: 40 + think * 16, out: 16 - think * 12, bend: 40 + think * 84)
                let slide: Double = 4 + Beat.wave(t, 0.31) * 2.6 * w + Beat.wave(t, 3) * 3
                let right = Arm(fwd: 36 + Beat.wave(t, 1.5) * 2.4 * w, out: slide, bend: 44 + Beat.wave(t, 0.24) * 2.4 * w)
                p.sit(0.46, lean: 15 - think * 8 + Beat.wave(t, 5) * 0.8, l: left, r: right)
                p.look(24 - think * 22, -4 + think * 16, think * 8); p.blink(t); inkTick(t)
                page.isHidden = q < 0.9; page.turn(0, 0, Beat.ease((q - 0.9) / 0.1) * 176)
            }

        case .lecture:
            let board = SCNNode().at(-0.35, 0, -1.25).turn(0, 14, 0); root.add(board)
            board.add(Toy.box(2.3, 1.25, 0.08, Toy.wood, r: 0.03).at(0, 0.62, 0), Toy.box(2.14, 1.09, 0.03, Toy.rgb(0x2F5D50), r: 0.01).at(0, 0.7, 0.04), Toy.box(0.08, 0.65, 0.08, Toy.darkWood).at(-0.9, 0, 0), Toy.box(0.08, 0.65, 0.08, Toy.darkWood).at(0.9, 0, 0))
            let (chalk, chalkTick) = lines(5, w: 1.0, gap: 0.17, thick: 0.035, Toy.white, seconds: 12); board.add(chalk.at(-0.9, 1.6, 0.065))
            let bars = (0..<4).map { i in Toy.box(0.1, 0.2 + Double(i) * 0.14, 0.02, [Toy.yellow, Toy.pink, Toy.sky, Toy.yellow][i], r: 0.01).at(0.42 + Double(i) * 0.16, 0.86, 0.06) }; bars.forEach { board.addChildNode($0) }
            let desk = SCNNode().at(0.62, 0, 0.55).turn(0, -150, 0); root.add(desk)
            desk.add(Toy.table(0.95, 0.5, 0.68, Toy.cream).at(0, 0, 0.5), Toy.chair(tint).at(0, 0, -0.12), Toy.box(0.34, 0.02, 0.26, Toy.white, r: 0.01).at(0, 0.69, 0.46), Toy.books([Toy.red]).at(-0.3, 0.69, 0.5).size(0.9))
            let other = SCNNode().at(-1.0, 0, 0.72).turn(0, 175, 0); root.add(other)
            other.add(Toy.table(0.85, 0.45, 0.68, Toy.cream).at(0, 0, 0.5), Toy.chair(Toy.gray).at(0, 0, -0.12), Toy.laptop().at(0, 0.68, 0.5).turn(0, 180, 0))
            guard let p = person() else { chalkTick(11); break }
            desk.add(p.root.at(0, 0, -0.1)); p.handR.add(Toy.cyl(0.013, 0.22, Toy.yellow).at(0, -0.02, 0.02).turn(60, 0, 20))
            let teacher = P(top: Toy.navy, pants: Toy.ink, hair: Toy.gray); board.add(teacher.root.at(0.35, 0, 0.55)); teacher.handL.add(Toy.cyl(0.02, 0.1, Toy.white))
            d.tick = { t in
                chalkTick(t)
                let q = Beat.loop(t, 12), write = q < 0.72 ? 1.0 : 0, turn = Beat.keys(t, 12, [(0.68, 0), (0.76, 1), (0.95, 1), (1, 0)])
                teacher.root.at(-0.05 + Beat.wave(t, 12) * 0.25, 0, 0.55).turn(0, 172 - turn * 150, 0)
                teacher.pose(twist: 0, l: Arm(fwd: 112 - turn * 70 + Beat.wave(t, 0.5) * 7 * write, out: 14, bend: 22 + turn * 30 + Beat.wave(t, 0.9) * 9 * turn), r: Arm(fwd: 8, out: 10, bend: 26)); teacher.blink(t)
                // 前を見て、下を向いて書く
                let note = Beat.keys(t, 6, [(0.1, 0), (0.25, 1), (0.7, 1), (0.85, 0)])
                p.sit(0.46, lean: 4 + note * 10, l: Arm(fwd: 42, out: 12, bend: 38), r: Arm(fwd: 38, out: 4 + Beat.wave(t, 0.33) * 3 * note, bend: 42 + Beat.wave(t, 0.26) * 2.4 * note))
                p.look(note * 24 - 6, (1 - note) * -10); p.blink(t + 1)
                for (i, b) in bars.enumerated() { b.size(1, Beat.ease((q - 0.3) * 8 - Double(i) * 0.6), 1) }
            }

        case .meeting:
            root.add(Toy.cyl(0.72, 0.07, Toy.wood).at(0, 0.66, 0), Toy.cyl(0.09, 0.66, Toy.darkWood), Toy.cyl(0.34, 0.04, Toy.darkWood))
            root.add(Toy.laptop().at(0.05, 0.73, -0.25).turn(0, 0, 0), Toy.mug(tint).at(0.42, 0.73, 0.2), Toy.mug(Toy.white).at(-0.42, 0.73, 0.12), Toy.box(0.3, 0.012, 0.22, Toy.white).at(-0.05, 0.73, 0.34).turn(0, 16, 0))
            let spots: [(Double, UIColor, UIColor, Bool)] = [(180, tint, Toy.hair, false), (62, Toy.yellow, Toy.darkWood, true), (-62, Toy.teal, Toy.ink, false)]
            var people: [P] = [], bubbles: [SCNNode] = []
            for (i, s) in spots.enumerated() {
                let a = s.0 * .pi / 180, spot = SCNNode().at(sin(a) * 1.22, 0, cos(a) * 1.22).turn(0, s.0 + 180, 0); root.add(spot)
                spot.add(Toy.chair(i == 0 ? Toy.mix(tint, Toy.white, 0.3) : Toy.gray))
                guard live else { continue }
                let p = P(top: s.1, hair: s.2, long: s.3); spot.add(p.root.at(0, 0, 0.02)); people.append(p)
                // 話している人の上に、吹き出し
                let path = UIBezierPath(roundedRect: CGRect(x: -0.27, y: -0.15, width: 0.54, height: 0.34), cornerRadius: 0.14)
                let tail = UIBezierPath(); tail.move(to: CGPoint(x: -0.08, y: -0.13)); tail.addLine(to: CGPoint(x: 0.08, y: -0.13)); tail.addLine(to: CGPoint(x: -0.05, y: -0.27)); tail.close()
                let b = Toy.group(Toy.plate(path, depth: 0.05, Toy.mat(Toy.white)), Toy.plate(tail, depth: 0.05, Toy.mat(Toy.white)))
                for k in 0..<3 { b.add(Toy.ball(0.036, s.1).at(Double(k - 1) * 0.13, 0.02, 0.04)) }
                root.add(b.at(sin(a) * 1.22, 1.98, cos(a) * 1.22)); bubbles.append(b)
            }
            guard live else { break }
            d.tick = { t in
                let turn = Int(Beat.loop(t, 9) * 3) % 3, q = Beat.loop(t, 3)
                for (i, p) in people.enumerated() {
                    let on = i == turn ? Beat.ease(q * 6) * Beat.ease((1 - q) * 6) : 0
                    p.sit(0.46, lean: 5 + on * 6 + Beat.wave(t, 4.4, Double(i) * 0.3), l: Arm(fwd: 40, out: 16, bend: 48), r: Arm(fwd: 40 + on * 18, out: 14 + on * 14, bend: 48 + on * (22 + Beat.wave(t, 0.9) * 20)))
                    // 聞く人は、話す人のほうを向いてうなずく
                    let side = (turn - i + 3) % 3
                    p.look(4 + (1 - on) * max(0, Beat.wave(t, 1.8, Double(i) * 0.4)) * 7, (side == 1 ? 30.0 : side == 2 ? -30.0 : 0) * Beat.ease(q * 4)); p.blink(t + Double(i) * 1.3)
                    bubbles[i].size(max(0.001, on * (1 + Beat.wave(t, 0.9) * 0.03))); bubbles[i].isHidden = on < 0.01
                }
            }

        case .shop:
            // 服をたたんで積む
            let set = SCNNode().at(0.05, 0, 0.2).turn(0, 20, 0); root.add(set)
            set.add(Toy.table(1.7, 0.75, 0.76, Toy.cream).at(0, 0, 0.45))
            for (x, cs) in [(-0.58, [Toy.navy, Toy.blue, Toy.sky, Toy.white]), (0.6, [Toy.red, Toy.orange, Toy.cream])] { for (i, c) in cs.enumerated() { set.add(Toy.box(0.4, 0.075, 0.32, c, r: 0.03).at(x, 0.76 + Double(i) * 0.077, 0.45)) } }
            let rack = SCNNode().at(-0.75, 0, -1.15).turn(0, 24, 0); root.add(rack)
            rack.add(Toy.cyl(0.03, 1.5, Toy.steel).at(-0.7, 0, 0), Toy.cyl(0.03, 1.5, Toy.steel).at(0.7, 0, 0), Toy.cyl(0.025, 1.4, Toy.steel).at(0.7, 1.48, 0).turn(0, 0, 90))
            let clothes = [Toy.red, Toy.white, Toy.navy, Toy.yellow, Toy.teal, Toy.pink].enumerated().map { i, c -> SCNNode in
                let n = Toy.group(Toy.box(0.09, 0.7, 0.42, c, r: 0.04).at(0, -0.76, 0), Toy.cyl(0.012, 0.1, Toy.steel).at(0, -0.08, 0)); return n.at(-0.52 + Double(i) * 0.21, 1.5, 0)
            }
            clothes.forEach { rack.addChildNode($0) }
            root.add(Toy.group(Toy.box(0.62, 1.3, 0.4, Toy.wood), Toy.box(0.52, 0.32, 0.36, Toy.cream).at(0, 0.86, 0.04), Toy.box(0.52, 0.32, 0.36, Toy.cream).at(0, 0.42, 0.04), Toy.box(0.36, 0.16, 0.28, Toy.teal).at(0, 0.88, 0.08), Toy.box(0.36, 0.16, 0.28, Toy.pink).at(0, 0.44, 0.08)).at(1.15, 0, -0.85).turn(0, -18, 0))
            guard let p = person() else { break }
            set.add(p.root.at(0, 0, -0.2)); p.chest.add(Toy.box(0.12, 0.07, 0.02, Toy.white, r: 0.01).at(0.1, 0.36, 0.18))
            let shirt = Toy.box(0.5, 0.04, 0.44, tint, r: 0.02), halfL = Toy.box(0.25, 0.04, 0.44, tint, r: 0.02); set.add(shirt, halfL)
            d.tick = { t in
                // 広げる → 半分に折る → 積む
                let q = Beat.loop(t, 4.2), fold = Beat.ease((q - 0.18) / 0.24), carry = Beat.ease((q - 0.56) / 0.22), new = 1 - Beat.ease(q / 0.12)
                shirt.at(0.06 + carry * 0.54, 0.77 + sin(carry * .pi) * 0.24 + carry * 0.23, 0.45).size(1 - fold * 0.2, 1 + fold * 0.9, 1 - fold * 0.27); shirt.opacity = CGFloat(1 - new)
                halfL.pivot = SCNMatrix4MakeTranslation(0.125, 0, 0); halfL.at(0.06, 0.81, 0.45).turn(0, 0, -fold * 178); halfL.isHidden = fold >= 0.98 || q < 0.12
                if q > 0.94 { shirt.opacity = CGFloat((1 - q) / 0.06) }
                p.pose(lean: 13 - carry * 4, twist: carry * 24 * (q < 0.86 ? 1 : (1 - q) / 0.14), l: Arm(fwd: 46 + fold * 6 - carry * 4, out: 14 - fold * 12 + carry * 8, bend: 28 + sin(carry * .pi) * 30), r: Arm(fwd: 46 + fold * 8, out: 14 - fold * 18, bend: 28 + sin(fold * .pi) * 34 + sin(carry * .pi) * 26))
                p.look(22, carry * 18 * (1 - Beat.ease((q - 0.86) / 0.14))); p.blink(t)
                for (i, c) in clothes.enumerated() { c.turn(0, 0, Beat.wave(t, 3.4, Double(i) * 0.12) * 2.4) }
            }

        case .office:
            let set = SCNNode().at(0, 0, 0.05).turn(0, 180 - 142, 0); root.add(set)
            let screen = Toy.group(Toy.box(0.98, 0.6, 0.05, Toy.ink, r: 0.03), Toy.box(0.92, 0.54, 0.01, Toy.flat(Toy.mix(tint, Toy.ink, 0.62)), r: 0).at(0, 0.03, -0.026), Toy.cyl(0.03, 0.2, Toy.steel).at(0, -0.18, 0.03), Toy.box(0.3, 0.02, 0.2, Toy.steel).at(0, -0.18, 0.03))
            set.add(Toy.table(1.8, 0.82, 0.74).at(0, 0, 0.55), Toy.group(Toy.box(0.52, 0.09, 0.5, Toy.navy, r: 0.04).at(0, 0.4, 0), Toy.box(0.5, 0.62, 0.08, Toy.navy, r: 0.04).at(0, 0.5, -0.24), Toy.cyl(0.035, 0.4, Toy.steel), Toy.cyl(0.24, 0.04, Toy.ink)).at(0, 0, -0.28),
                    screen.at(0.52, 0.92, 0.6).turn(0, 26, 0), Toy.box(0.52, 0.03, 0.18, Toy.white, r: 0.01).at(0, 0.74, 0.32), Toy.mug(tint).at(-0.55, 0.74, 0.4))
            let papers = Toy.group(Toy.box(0.3, 0.012, 0.4, Toy.white).turn(0, 8, 0), Toy.box(0.3, 0.012, 0.4, Toy.cream).at(0, 0.014, 0).turn(0, -6, 0)); set.add(papers.at(-0.3, 0.74, 0.7))
            guard let p = person() else { break }
            set.add(p.root.at(0, 0, -0.24))
            // 画面の中身が、頭の上の札でも分かるように浮かぶ
            let (code, codeTick) = lines(5, w: 0.6, gap: 0.1, thick: 0.045, tint, seconds: 7)
            let pane = Toy.group(Toy.plate(UIBezierPath(roundedRect: CGRect(x: -0.42, y: -0.32, width: 0.84, height: 0.64), cornerRadius: 0.09), depth: 0.05, Toy.mat(Toy.white)), code.at(-0.3, 0.2, 0.04)); root.add(pane.at(0.95, 1.85, -0.5).turn(0, -12, 0))
            d.tick = { t in
                let sip = Beat.keys(t, 11, [(0.7, 0), (0.77, 1), (0.85, 1), (0.92, 0)]), k = 1 - sip
                p.sit(0.49, lean: 6 + Beat.wave(t, 5), l: Arm(fwd: 40 + sip * 20, out: 4 + sip * 6, bend: 46 + sip * 64 + Beat.wave(t, 0.27) * 5 * k), r: Arm(fwd: 40, out: 4 + Beat.wave(t, 1.9) * 3, bend: 46 + Beat.wave(t, 0.23, 0.4) * 5 * k))
                p.look(4 - sip * 10, 14 * k + Beat.wave(t, 6) * 5); p.blink(t); codeTick(t)
                pane.simdPosition.y = Float(1.85 + Beat.wave(t, 4) * 0.035)
            }

        case .laundry:
            let drum = SCNNode(), wash = Toy.group(Toy.box(0.95, 1.02, 0.82, Toy.white, r: 0.07), Toy.box(0.86, 0.14, 0.02, Toy.gray).at(0, 0.84, 0.41), Toy.ball(0.035, tint).at(0.32, 0.91, 0.43), Toy.ring(0.31, 0.045, Toy.steel).at(0, 0.45, 0.42).turn(90, 0, 0), Toy.cyl(0.29, 0.02, Toy.mix(Toy.sky, Toy.ink, 0.35)).at(0, 0.45, 0.4).turn(90, 0, 0), drum.at(0, 0.45, 0.45))
            for (i, c) in [Toy.red, Toy.yellow, Toy.white, Toy.blue].enumerated() { drum.add(Toy.ball(0.1, c).at(cos(Double(i) * 1.57) * 0.14, sin(Double(i) * 1.57) * 0.14, 0).size(1.2, 0.9, 0.3)) }
            root.add(wash.at(-0.85, 0, -0.75).turn(0, 22, 0), Toy.box(0.3, 0.32, 0.18, Toy.blue).at(-1.0, 1.02, -0.85).turn(0, 30, 0))
            let line = SCNNode().at(0.65, 0, -0.75).turn(0, -14, 0); root.add(line)
            line.add(Toy.cyl(0.035, 1.75, Toy.wood).at(-0.62, 0, 0), Toy.cyl(0.035, 1.75, Toy.wood).at(0.85, 0, 0), Toy.cyl(0.012, 1.5, Toy.ink).at(0.86, 1.68, 0).turn(0, 0, 90))
            let hung = [(-0.38, Toy.white, 0.5), (0.05, tint, 0.62), (0.5, Toy.yellow, 0.46)].map { x, c, h -> SCNNode in Toy.group(Toy.box(0.34, h, 0.04, c, r: 0.02).at(0, -h, 0), Toy.box(0.03, 0.08, 0.06, Toy.red).at(-0.1, -0.03, 0), Toy.box(0.03, 0.08, 0.06, Toy.red).at(0.1, -0.03, 0)).at(x, 1.68, 0) }
            hung.forEach { line.addChildNode($0) }
            let basket = Toy.group(Toy.cone(0.24, 0.32, 0.26, Toy.wood), Toy.ball(0.17, Toy.white).at(-0.08, 0.26, 0).size(1, 0.6, 1), Toy.ball(0.15, Toy.pink).at(0.12, 0.26, 0.05).size(1, 0.6, 1)); 
            root.add(basket.at(0.75, 0, 0.8))
            guard let p = person() else { break }
            root.add(p.root.at(0.05, 0, 0.35).turn(0, 40, 0))
            let shirt = Toy.box(0.4, 0.44, 0.04, Toy.sky, r: 0.03); p.root.add(shirt)
            d.tick = { t in
                drum.turn(0, 0, -t * 210); wash.at(-0.85 + Beat.wave(t, 0.09) * 0.004, 0, -0.75)
                for (i, h) in hung.enumerated() { h.turn(Beat.wave(t, 2.8, Double(i) * 0.18) * 9, 0, 0) }
                // かごから取って、ぱんと広げる
                let k = Beat.keys(t, 3.8, [(0, 0), (0.12, 0), (0.4, 1), (0.8, 1), (1, 0)]), snap = Beat.keys(t, 3.8, [(0.42, 0), (0.48, 1), (0.54, 0), (0.6, 0.7), (0.66, 0)])
                p.pose(lean: 20 - k * 20, l: Arm(fwd: 30 + k * 52 - snap * 14, out: 6, bend: 20 + snap * 14), r: Arm(fwd: 30 + k * 52 - snap * 14, out: 6, bend: 20 + snap * 14))
                shirt.at(0, 0.38 + k * 0.62 - snap * 0.06, 0.52 + k * 0.06).turn(-snap * 26, 0, 0).size(0.75 + k * 0.4, 0.25 + k * 0.95, 1)
                p.look(24 - k * 22); p.blink(t)
            }

        case .clean:
            root.add(Toy.group(Toy.box(1.7, 0.4, 0.75, Toy.sky, r: 0.13).at(0, 0.08, 0), Toy.box(1.7, 0.8, 0.28, Toy.sky, r: 0.13).at(0, 0.15, -0.32), Toy.box(0.26, 0.58, 0.8, Toy.mix(Toy.sky, Toy.ink, 0.12), r: 0.12).at(0.82, 0.06, 0), Toy.box(0.26, 0.58, 0.8, Toy.mix(Toy.sky, Toy.ink, 0.12), r: 0.12).at(-0.82, 0.06, 0), Toy.box(0.4, 0.34, 0.13, Toy.yellow, r: 0.06).at(0.4, 0.47, -0.1).turn(-12, 0, 8)).at(-0.2, 0, -1.05).turn(0, 8, 0))
            let nozzle = Toy.group(Toy.box(0.42, 0.09, 0.18, tint, r: 0.04), Toy.cyl(0.028, 0.98, Toy.steel).at(0, 0.05, -0.02).turn(-34, 0, 0))
            guard let p = person() else { root.add(nozzle.at(0.2, 0, 0.8)); break }
            let body = SCNNode(); root.add(body); body.add(p.root, nozzle)
            let tank = Toy.group(Toy.box(0.34, 0.28, 0.5, tint, r: 0.13).at(0, 0.05, 0), Toy.cyl(0.13, 0.07, Toy.ink).at(-0.2, 0.13, -0.12).turn(0, 0, 90), Toy.cyl(0.13, 0.07, Toy.ink).at(0.27, 0.13, -0.12).turn(0, 0, 90)); root.add(tank)
            let dust = (0..<10).map { i in Toy.ball(0.035, Toy.mix(Toy.darkWood, Toy.gray, 0.4)).at(-1.15 + Double(i) * 0.25, 0.05, 0.75 + Double((i * 3) % 5) * 0.12) }; dust.forEach { root.addChildNode($0) }
            d.tick = { t in
                // 左右に進みながら、前後に押す。通った所の点が消える
                let q = Beat.loop(t, 10), x = q < 0.5 ? Beat.mix(-0.95, 0.85, Beat.ease(q * 2)) : Beat.mix(0.85, -0.95, Beat.ease(q * 2 - 1)), push = Beat.wave(t, 1.5)
                body.at(x, 0, 0.1).turn(0, 8, 0); nozzle.at(-0.16, 0, 0.66 + push * 0.18)
                p.pose(lean: 11 + push * 4, l: Arm(fwd: 14 - push * 6, out: 12, bend: 24), r: Arm(fwd: 44 + push * 10, out: 0, bend: 30 - push * 12), ll: Leg(fwd: 14 + push * 6, bend: 8), rl: Leg(fwd: -14 - push * 4, bend: 10))
                p.look(20, 4); p.blink(t); tank.at(x * 0.7 - 0.55, 0, -0.15).turn(0, 60, 0)
                for (i, n) in dust.enumerated() { let a = -1.15 + Double(i) * 0.25, gone = q < 0.5 ? x - 0.16 > a - 0.1 : false; n.isHidden = gone || q >= 0.5; if q >= 0.93 { n.isHidden = false; n.opacity = CGFloat((q - 0.93) / 0.07) } else { n.opacity = 1 } }
            }

        case .market:
            let shelf = SCNNode().at(0, 0, -1.05); root.add(shelf)
            shelf.add(Toy.box(3.0, 1.5, 0.12, Toy.cream).at(0, 0, -0.2)); for y in [0.1, 0.62, 1.14] { shelf.add(Toy.box(3.0, 0.05, 0.42, Toy.wood).at(0, y, 0)) }
            let colors = [Toy.red, Toy.yellow, Toy.green, Toy.blue, Toy.orange, Toy.purple, Toy.pink, Toy.teal]
            let goods = (0..<24).map { i -> SCNNode in
                let c = colors[(i * 5) % 8], n = i % 3 == 0 ? Toy.cyl(0.085, 0.28, c) : i % 3 == 1 ? Toy.box(0.18, 0.3, 0.16, c, r: 0.02) : Toy.ball(0.11, c).at(0, 0.11, 0); return Toy.group(n)
            }
            goods.forEach { shelf.addChildNode($0) }
            func lay(_ move: Double) { for (i, g) in goods.enumerated() { let x = Beat.loop(Double(i % 8) / 8 + move, 1) * 2.9 - 1.45; g.at(x, [0.15, 0.67, 1.19][i / 8], 0.03).size(min(1, (1.45 - abs(x)) * 9)) } }
            let cart = SCNNode()
            for x in [-0.24, 0.24] { cart.add(Toy.box(0.03, 0.34, 0.7, Toy.steel, r: 0.01).at(x, 0.42, 0), Toy.cyl(0.02, 0.5, Toy.steel).at(x, 0.62, -0.4).turn(-14, 0, 0)); for z in [-0.26, 0.26] { cart.add(Toy.cyl(0.07, 0.04, Toy.ink).at(x + 0.02, 0.07, z).turn(0, 0, 90)) } }
            cart.add(Toy.box(0.5, 0.03, 0.7, Toy.steel, r: 0.01).at(0, 0.4, 0), Toy.box(0.5, 0.34, 0.03, Toy.steel, r: 0.01).at(0, 0.42, 0.35), Toy.box(0.5, 0.34, 0.03, Toy.steel, r: 0.01).at(0, 0.42, -0.35), Toy.box(0.44, 0.05, 0.62, Toy.steel, r: 0.01).at(0, 0.14, 0), Toy.cap(0.03, 0.54, tint).at(0.27, 1.06, -0.52).turn(0, 0, 90),
                     Toy.box(0.2, 0.36, 0.16, Toy.white).at(-0.1, 0.43, 0.14), Toy.cyl(0.07, 0.42, Toy.green).at(0.12, 0.43, 0.1).turn(0, 0, -8), Toy.ball(0.1, Toy.red).at(0.1, 0.53, -0.14), Toy.ball(0.1, Toy.orange).at(-0.08, 0.53, -0.17))
            let lane = SCNNode().at(0.1, 0, 0.4).turn(0, 78, 0); root.add(lane); lane.add(cart.at(0, 0, 0.55)); lay(0)
            guard let p = person() else { break }
            lane.add(p.root.at(0, 0, -0.32))
            d.tick = { t in
                lay(-t * 0.055)
                p.walk(t, period: 1.15, stride: 20, l: Arm(fwd: 50, out: 0, bend: 30), r: Arm(fwd: 50, out: 0, bend: 30))
                // ときどき棚を見る
                let see = Beat.keys(t, 6, [(0.3, 0), (0.42, 1), (0.66, 1), (0.8, 0)]); p.look(2, 14 + see * 46); p.blink(t)
                cart.at(0, abs(Beat.wave(t, 0.4)) * 0.005, 0.55)
            }

        case .workout:
            let mill = SCNNode().at(0, 0, 0.1).turn(0, 52, 0); root.add(mill)
            mill.add(Toy.box(0.86, 0.16, 1.9, Toy.ink, r: 0.06), Toy.box(0.66, 0.02, 1.76, Toy.rgb(0x50545E), r: 0.005).at(0, 0.155, 0))
            for x in [-0.4, 0.4] { mill.add(Toy.cyl(0.035, 1.12, Toy.steel).at(x, 0.12, 0.82).turn(8, 0, 0)) }
            mill.add(Toy.box(0.92, 0.36, 0.07, Toy.ink, r: 0.03).at(0, 1.08, 0.98).turn(-20, 0, 0), Toy.box(0.5, 0.2, 0.01, Toy.flat(tint)).at(0, 1.15, 0.94).turn(-20, 0, 0), Toy.cap(0.035, 0.8, tint).at(0.4, 1.02, 0.8).turn(0, 0, 90))
            let marks = (0..<6).map { _ in Toy.box(0.6, 0.006, 0.05, Toy.gray, r: 0.002) }; marks.forEach { mill.addChildNode($0) }
            func roll(_ t: Double) { for (i, m) in marks.enumerated() { m.at(0, 0.173, 0.84 - Beat.loop(t, 0.9, Double(i) / 6) * 1.68) } }
            func bell(_ c: UIColor) -> SCNNode { Toy.group(Toy.cyl(0.13, 0.12, c).at(-0.17, 0.13, 0).turn(0, 0, 90), Toy.cyl(0.13, 0.12, c).at(0.29, 0.13, 0).turn(0, 0, 90), Toy.cyl(0.03, 0.4, Toy.steel).at(0.2, 0.13, 0).turn(0, 0, 90)) }
            root.add(bell(Toy.red).at(1.2, 0, 0.95).turn(0, 30, 0), bell(Toy.navy).at(0.75, 0, 1.4).turn(0, 12, 0), Toy.ball(0.34, Toy.mix(tint, Toy.white, 0.4)).at(-1.3, 0.34, 0.9), Toy.group(Toy.cyl(0.075, 0.26, Toy.sky), Toy.cyl(0.04, 0.08, Toy.white).at(0, 0.26, 0)).at(1.35, 0, 0.2)); roll(0)
            guard let p = person(pants: Toy.ink) else { break }
            mill.add(p.root.at(0, 0.17, -0.1)); p.head.add(Toy.ring(0.262, 0.026, tint).at(0, 0.31, 0).turn(-8, 0, 0))
            d.tick = { t in
                roll(t); p.walk(t, period: 0.62, stride: 40, bend: 74, lean: 9, arms: 0.9, l: Arm(fwd: -Beat.wave(t, 0.62) * 36, out: 8, bend: 82), r: Arm(fwd: Beat.wave(t, 0.62) * 36, out: 8, bend: 82))
                p.root.simdPosition.y = Float(0.17 + abs(Beat.wave(t, 0.62, 0.12)) * 0.07); p.look(-3); p.blink(t)
            }

        case .fair:
            let wheel = SCNNode(), cx = -0.45, cy = 1.42
            let stand = Toy.group(Toy.cyl(0.05, 1.55, Toy.white).at(-0.45, 0, 0).turn(0, 0, -17), Toy.cyl(0.05, 1.55, Toy.white).at(0.45, 0, 0).turn(0, 0, 17))
            root.add(stand.at(cx, 0, -0.68), Toy.group(Toy.cyl(0.05, 1.55, Toy.white).at(-0.45, 0, 0).turn(0, 0, -17), Toy.cyl(0.05, 1.55, Toy.white).at(0.45, 0, 0).turn(0, 0, 17)).at(cx, 0, -1.12), wheel.at(cx, cy, -0.9))
            for z in [-0.14, 0.14] { wheel.add(Toy.ring(1.08, 0.03, tint).at(0, 0, z).turn(90, 0, 0)); for i in 0..<4 { wheel.add(Toy.cyl(0.016, 2.16, Toy.white).at(sin(Double(i) * .pi / 4) * 1.08, -cos(Double(i) * .pi / 4) * 1.08, z).turn(0, 0, Double(i) * 45)) } }
            wheel.add(Toy.cyl(0.1, 0.5, Toy.yellow).at(0, 0, -0.25).turn(90, 0, 0))
            let cabins = (0..<8).map { i -> SCNNode in let c = [Toy.red, Toy.yellow, Toy.green, Toy.blue, Toy.orange, Toy.purple, Toy.pink, Toy.teal][i]; return Toy.group(Toy.box(0.3, 0.13, 0.26, c, r: 0.05).at(0, -0.36, 0), Toy.box(0.32, 0.06, 0.28, c, r: 0.03).at(0, -0.08, 0), Toy.cyl(0.012, 0.3, Toy.white).at(-0.12, -0.3, 0), Toy.cyl(0.012, 0.3, Toy.white).at(0.12, -0.3, 0)) }
            cabins.forEach { root.addChildNode($0) }
            func spin(_ a: Double) { wheel.turn(0, 0, a); for (i, c) in cabins.enumerated() { let b = (a + Double(i) * 45) * .pi / 180; c.at(cx + sin(-b) * 1.08, cy + cos(b) * 1.08, -0.9).turn(0, 0, sin(b * 2) * 5) } }
            spin(10)
            let stall = Toy.group(Toy.box(0.8, 0.55, 0.5, Toy.white), Toy.cyl(0.03, 1.1, Toy.wood).at(-0.36, 0, 0.2), Toy.cyl(0.03, 1.1, Toy.wood).at(0.36, 0, 0.2)); for i in 0..<5 { stall.add(Toy.box(0.19, 0.06, 0.72, i % 2 == 0 ? Toy.red : Toy.white, r: 0.02).at(-0.38 + Double(i) * 0.19, 1.1, 0.05).turn(14, 0, 0)) }
            root.add(stall.at(1.28, 0, -0.45).turn(0, -24, 0))
            let balloon = Toy.group(Toy.ball(0.2, Toy.red).at(0, 0.92, 0).size(1, 1.15, 1), Toy.cyl(0.007, 0.72, Toy.ink))
            guard let p = person() else { root.add(balloon.at(0.5, 0, 0.7)); break }
            root.add(p.root.at(0.5, 0, 0.75).turn(0, 12, 0), balloon)
            let friend = P(top: Toy.yellow, hair: Toy.darkWood, long: true); root.add(friend.root.at(-0.35, 0, 0.95).turn(0, 24, 0))
            d.tick = { t in
                spin(t * 14)
                let up = Beat.keys(t, 5, [(0.05, 0), (0.18, 1), (0.6, 1), (0.75, 0)]), hop = up * abs(Beat.wave(t, 1.1)) * 0.07
                p.root.simdPosition.y = Float(hop)
                p.pose(sway: Beat.wave(t, 2.6) * 2, l: Arm(fwd: 48, out: 16, bend: 46), r: Arm(fwd: 20 + up * 130, out: 14 + up * (14 + Beat.wave(t, 0.55) * 18), bend: 20)); p.look(-4 - up * 8, -14); p.blink(t)
                balloon.at(0.86 + Beat.wave(t, 3.2) * 0.03, 1.08 + hop, 1.05).turn(Beat.wave(t, 2.7) * 5, 0, Beat.wave(t, 3.2) * 7)
                friend.pose(l: Arm(fwd: 24, out: 12, bend: 60 + Beat.wave(t, 1.3) * 10), r: Arm(fwd: 24, out: 12, bend: 60)); friend.look(-6, Beat.wave(t, 5) * 20 + 14); friend.blink(t + 2)
            }

        case .flight:
            let globe = Toy.group(Toy.ball(0.8, Toy.blue)); for (a, b, r) in [(20.0, 30.0, 0.35), (100, 10, 0.3), (170, 40, 0.33), (250, -10, 0.37), (310, 45, 0.26), (60, -40, 0.29), (210, -45, 0.26)] {
                let x = a * .pi / 180, y = b * .pi / 180; globe.add(Toy.ball(r, Toy.leaf).at(cos(y) * sin(x) * 0.55, sin(y) * 0.55, cos(y) * cos(x) * 0.55)) }
            root.add(globe.at(-0.45, 0.95, -0.4), Toy.cone(0.4, 0.16, 0.2, Toy.wood).at(-0.45, 0, -0.4))
            let plane = Toy.group(Toy.cap(0.13, 0.95, Toy.white).at(0, 0, -0.475).turn(90, 0, 0), Toy.box(1.15, 0.035, 0.24, tint, r: 0.015).at(0, -0.02, 0), Toy.box(0.44, 0.03, 0.14, tint, r: 0.012).at(0, 0.02, -0.4), Toy.box(0.035, 0.26, 0.17, tint, r: 0.015).at(0, 0.06, -0.4), Toy.box(0.19, 0.06, 0.07, Toy.ink, r: 0.02).at(0, 0.05, 0.34))
            root.add(plane)
            let clouds = [(0.75, 1.75, -0.8, 0.9), (-1.35, 1.6, -0.6, 0.8), (0.2, 2.25, -1.2, 0.7)].map { Toy.cloud($3).at($0, $1, $2) }; clouds.forEach { root.addChildNode($0) }
            func fly(_ t: Double) { let a = t * 0.55; plane.at(-0.45 + sin(a) * 1.18, 1.25 + sin(a * 2) * 0.16, -0.4 + cos(a) * 1.18).turn(-cos(a * 2) * 9, a * 180 / .pi + 90, 0); plane.simdOrientation = plane.simdOrientation * simd_quatf(angle: 0.42, axis: [0, 0, -1]) }
            fly(1.1)
            let bag = Toy.group(Toy.box(0.42, 0.56, 0.24, Toy.orange, r: 0.06).at(0, 0.05, 0), Toy.box(0.2, 0.26, 0.03, Toy.steel).at(0, 0.56, -0.08), Toy.ball(0.05, Toy.ink).at(-0.15, 0.05, 0), Toy.ball(0.05, Toy.ink).at(0.15, 0.05, 0)); root.add(bag.at(0.85, 0, 0.95).turn(0, -14, 0))
            guard let p = person() else { break }
            root.add(p.root.at(1.3, 0, 0.55).turn(0, -14, 0))
            d.tick = { t in
                fly(t); globe.turn(0, t * 9, 8); for (i, c) in clouds.enumerated() { c.simdPosition.x += 0; c.simdPosition.y = Float([1.75, 1.6, 2.25][i] + Beat.wave(t, 5, Double(i) * 0.3) * 0.05) }
                let a = t * 0.55, side = -sin(a) * 26 - 24
                p.pose(l: Arm(fwd: 6, out: 10, bend: 12), r: Arm(fwd: 112 + Beat.wave(t, 1.2) * 4, out: 26, bend: 4)); p.look(-16 - max(0, -cos(a)) * 6, side); p.blink(t)
            }

        case .clinic:
            let bed = Toy.group(Toy.box(0.8, 0.36, 1.7, Toy.steel, r: 0.05), Toy.box(0.82, 0.14, 1.72, Toy.mix(tint, Toy.white, 0.45), r: 0.06).at(0, 0.34, 0), Toy.box(0.5, 0.1, 0.3, Toy.white, r: 0.05).at(0, 0.48, -0.64)); root.add(bed.at(0.55, 0, -0.35).turn(0, 72, 0))
            let sign = Toy.group(Toy.box(0.62, 0.62, 0.07, Toy.white, r: 0.12), Toy.box(0.14, 0.42, 0.09, Toy.green, r: 0.03).at(0, 0.1, 0), Toy.box(0.42, 0.14, 0.09, Toy.green, r: 0.03).at(0, 0.24, 0)); root.add(Toy.cyl(0.035, 1.5, Toy.steel).at(-1.35, 0, -0.95), sign.at(-1.35, 1.35, -0.93).turn(0, 14, 0))
            root.add(Toy.group(Toy.box(0.5, 0.75, 0.4, Toy.white), Toy.box(0.42, 0.18, 0.02, Toy.gray).at(0, 0.48, 0.2), Toy.box(0.42, 0.18, 0.02, Toy.gray).at(0, 0.2, 0.2), Toy.cyl(0.05, 0.16, Toy.sky).at(0.1, 0.75, 0), Toy.cyl(0.05, 0.12, Toy.orange).at(-0.08, 0.75, 0)).at(-0.62, 0, -1.2))
            guard let p = person() else { break }
            root.add(p.root.at(0.5, 0, 0.0).turn(0, 0, 0))
            let doctor = P(top: Toy.white, pants: Toy.teal, hair: Toy.gray); root.add(doctor.root.at(-0.5, 0, 0.55).turn(0, 112, 0)); doctor.chest.add(Toy.ring(0.12, 0.018, Toy.ink).at(0, 0.44, 0.1).turn(66, 0, 0)); doctor.handR.add(Toy.cyl(0.05, 0.03, Toy.steel).at(0, -0.03, 0.03).turn(80, 0, 0))
            let shape = UIBezierPath(); shape.move(to: CGPoint(x: 0, y: -0.17))
            for (x, y) in Self.heartLine { shape.addLine(to: CGPoint(x: x, y: y)) }
            shape.close()
            let heart = Toy.plate(shape, depth: 0.1, Toy.mat(Toy.red)); root.add(heart.at(0.5, 1.98, 0.05))
            d.tick = { t in
                let beat = pow(max(0, Beat.wave(t, 0.95)), 6) + 0.6 * pow(max(0, Beat.wave(t, 0.95, -0.22)), 8), b = Beat.wave(t, 3.8)
                p.sit(0.48, lean: b * 1.6, l: Arm(fwd: 18, out: 14, bend: 34), r: Arm(fwd: 18, out: 14, bend: 34), ll: Leg(fwd: 86, out: 3, bend: 80 + Beat.wave(t, 2) * 7), rl: Leg(fwd: 86, out: 3, bend: 80 - Beat.wave(t, 2) * 7)); p.look(2, -24 + b * 3); p.blink(t)
                doctor.pose(lean: 9, l: Arm(fwd: 26, out: 6, bend: 66), r: Arm(fwd: 68 + b * 2, out: 2, bend: 14)); doctor.look(4 + max(0, Beat.wave(t, 2.4)) * 7); doctor.blink(t + 1)
                heart.size(1 + beat * 0.22)
            }

        case .salon:
            let mirror = Toy.group(Toy.box(1.0, 1.35, 0.07, Toy.wood, r: 0.1).at(0, 0.62, 0), Toy.box(0.88, 1.22, 0.02, Toy.flat(Toy.rgb(0xD6E8F0)), r: 0.01).at(0, 0.685, 0.035), Toy.box(1.3, 0.06, 0.34, Toy.wood).at(0, 0.6, 0.1), Toy.box(0.1, 0.6, 0.26, Toy.darkWood).at(-0.5, 0, 0.08), Toy.box(0.1, 0.6, 0.26, Toy.darkWood).at(0.5, 0, 0.08))
            for (i, c) in [Toy.pink, Toy.teal, Toy.yellow].enumerated() { mirror.add(Toy.cyl(0.05, 0.2 + Double(i) * 0.04, c).at(-0.48 + Double(i) * 0.13, 0.66, 0.16)) }
            root.add(mirror.at(-1.15, 0, -0.75).turn(0, 52, 0))
            root.add(Toy.group(Toy.cyl(0.36, 0.05, Toy.steel), Toy.cyl(0.07, 0.36, Toy.steel), Toy.box(0.6, 0.14, 0.56, Toy.ink, r: 0.06).at(0, 0.34, 0), Toy.box(0.58, 0.6, 0.13, Toy.ink, r: 0.06).at(0, 0.46, -0.27), Toy.box(0.1, 0.22, 0.46, Toy.steel, r: 0.04).at(0.33, 0.46, 0), Toy.box(0.1, 0.22, 0.46, Toy.steel, r: 0.04).at(-0.33, 0.46, 0)).at(0.1, 0, 0.1).turn(0, 8, 0))
            guard let p = person(Toy.white) else { break }
            root.add(p.root.at(0.1, 0, 0.1).turn(0, 8, 0)); p.chest.add(Toy.cone(0.42, 0.13, 0.62, Toy.mix(tint, Toy.white, 0.5)).at(0, 0, 0.04))
            let hairdresser = P(top: Toy.ink, pants: Toy.navy, hair: tint, long: true); root.add(hairdresser.root)
            let blades = (Toy.box(0.02, 0.2, 0.02, Toy.steel, r: 0.005), Toy.box(0.02, 0.2, 0.02, Toy.steel, r: 0.005)); hairdresser.handR.add(Toy.group(blades.0, blades.1).at(0, -0.02, 0.04).turn(110, 0, 0))
            let bits = (0..<6).map { _ in Toy.box(0.05, 0.02, 0.02, Toy.hair, r: 0.005) }; bits.forEach { root.addChildNode($0) }
            d.tick = { t in
                let q = Beat.wave(t, 7), snip = abs(Beat.wave(t, 0.5))
                hairdresser.root.at(0.55 + q * 0.12, 0, -0.45).turn(0, -38 + q * 8, 0)
                hairdresser.pose(lean: 8, l: Arm(fwd: 78, out: 2, bend: 34 + q * 5), r: Arm(fwd: 84 + q * 6, out: 4 + q * 6, bend: 26)); hairdresser.look(16); hairdresser.blink(t + 1)
                blades.0.turn(0, 0, 4 + snip * 16); blades.1.turn(0, 0, -4 - snip * 16)
                p.sit(0.44, l: Arm(fwd: 26, out: 12, bend: 60), r: Arm(fwd: 26, out: 12, bend: 60)); p.look(8 + Beat.wave(t, 5) * 2, 0); p.blink(t)
                for (i, b) in bits.enumerated() { let k = Beat.loop(t, 1.8, Double(i) / 6); b.at(0.26 + Double(i % 3) * 0.07, 1.42 - k * k * 1.38, -0.05 + Double(i % 2) * 0.1).turn(k * 300, 0, k * 200); b.opacity = CGFloat(min(1, (1 - k) * 5)) }
            }

        case .medicine:
            let bottle = Toy.group(Toy.cyl(0.26, 0.5, Toy.orange), Toy.cyl(0.27, 0.26, Toy.white).at(0, 0.12, 0), Toy.cyl(0.28, 0.16, Toy.white).at(0, 0.5, 0), Toy.box(0.09, 0.2, 0.03, tint, r: 0.01).at(0, 0.15, 0.265), Toy.box(0.2, 0.09, 0.03, tint, r: 0.01).at(0, 0.205, 0.265))
            func pill(_ c: UIColor) -> SCNNode { Toy.group(Toy.cap(0.09, 0.3, c), Toy.cyl(0.092, 0.12, Toy.white).at(0, 0.09, 0)) }
            let glass = Toy.group(Toy.cyl(0.075, 0.2, Toy.mat(Toy.sky, alpha: 0.7, rough: 0.15)))
            root.add(Toy.table(1.2, 0.7, 0.62).at(-0.6, 0, -0.1).turn(0, 18, 0), bottle.at(-0.75, 0.62, -0.1).turn(0, 16, 0), pill(Toy.red).at(-0.36, 0.71, 0.1).turn(90, 40, 0), pill(tint).at(-0.18, 0.71, -0.12).turn(90, -30, 0))
            guard let p = person() else { root.add(glass.at(-0.2, 0.62, 0.14)); break }
            root.add(p.root.at(0.55, 0, 0.35).turn(0, -14, 0)); p.handL.add(glass.at(0, -0.06, 0.06)); let dose = pill(Toy.red).size(0.32); p.handR.add(dose.at(0, -0.02, 0.07))
            d.tick = { t in
                // 薬を口へ → 水を飲む
                let take = Beat.keys(t, 7, [(0.05, 0), (0.2, 1), (0.28, 1), (0.42, 0)]), drink = Beat.keys(t, 7, [(0.38, 0), (0.52, 1), (0.7, 1), (0.85, 0)])
                p.pose(l: Arm(fwd: 26 + drink * 38, out: 12 - drink * 14, bend: 58 + drink * 54), r: Arm(fwd: 26 + take * 38, out: 12 - take * 14, bend: 58 + take * 54)); p.look(-take * 8 - drink * 18); p.blink(t)
                glass.turn(84 + drink * 50, 0, 0); let q = Beat.loop(t, 7); dose.isHidden = q > 0.24 && q < 0.92
            }

        case .pack:
            let bag = Toy.group(Toy.box(0.86, 0.95, 0.5, tint, r: 0.17), Toy.box(0.62, 0.42, 0.14, Toy.mix(tint, Toy.white, 0.2), r: 0.06).at(0, 0.12, 0.27), Toy.box(0.7, 0.03, 0.36, Toy.ink, r: 0.01).at(0, 0.935, 0), Toy.ring(0.13, 0.028, Toy.ink).at(0, 0.98, -0.2).turn(90, 0, 0), Toy.box(0.09, 0.03, 0.02, Toy.yellow).at(0, 0.47, 0.345))
            let lid = Toy.box(0.84, 0.1, 0.44, Toy.mix(tint, Toy.ink, 0.12), r: 0.05); bag.add(SCNNode().add(lid.at(0, 0, 0.2)).at(0, 0.92, -0.24).turn(-74, 0, 0)); root.add(bag.at(-0.45, 0, 0.1).turn(0, 16, 0))
            let items = [Toy.books([Toy.red]), Toy.group(Toy.cyl(0.08, 0.32, Toy.sky), Toy.cyl(0.05, 0.07, Toy.white).at(0, 0.32, 0)), Toy.box(0.26, 0.04, 0.19, Toy.darkWood, r: 0.02), Toy.laptop()]; let spots = [(0.45, 1.15), (0.95, 0.85), (-0.15, 1.35), (1.3, 0.35)]
            items.forEach { root.addChildNode($0) }
            func lay(_ t: Double) {
                for (i, n) in items.enumerated() {
                    let q = Beat.loop(t, 9), k = Beat.ease((q - 0.06 - Double(i) * 0.2) / 0.14), s = spots[i], back = q > 0.94 ? Beat.ease((q - 0.94) / 0.06) : 0
                    n.at(Beat.mix(s.0, -0.45, k), sin(k * .pi) * 1.2 + k * 0.72, Beat.mix(s.1, 0.1, k)).turn(k * 90, k * 160, 0).size(k >= 1 ? max(0.001, back) : 1); n.isHidden = k >= 1 && back == 0
                    if back > 0 { n.at(s.0, 0, s.1).turn(0, 0, 0) }
                }
            }
            lay(0)
            guard let p = person() else { break }
            root.add(p.root.at(0.42, 0, -0.35).turn(0, -20, 0))
            d.tick = { t in
                lay(t); let q = Beat.loop(t, 9), i = min(3, max(0, Int((q - 0.06) / 0.2))), k = min(1, max(0, (q - 0.06 - Double(i) * 0.2) / 0.14)), h = sin(k * .pi)
                p.pose(lean: 12 + h * 8, l: Arm(fwd: 34, out: 8, bend: 30), r: Arm(fwd: 38 + h * 44, out: 8, bend: 34)); p.look(16 - h * 6, -10 - h * 14); p.blink(t)
            }

        case .morning:
            let wall = SCNNode().at(-0.55, 0, -0.95).turn(0, 16, 0); root.add(wall)
            wall.add(Toy.box(1.3, 0.72, 0.6, Toy.white, r: 0.05), Toy.box(1.4, 0.08, 0.68, Toy.wood, r: 0.03).at(0, 0.72, 0), Toy.cone(0.2, 0.28, 0.1, Toy.white).at(0, 0.8, 0.02), Toy.group(Toy.cyl(0.028, 0.24, Toy.steel), Toy.box(0.05, 0.05, 0.2, Toy.steel).at(0, 0.21, 0.08)).at(0, 0.8, -0.2),
                     Toy.cyl(0.5, 0.05, Toy.wood).at(0, 1.55, -0.3).turn(90, 0, 0), Toy.cyl(0.44, 0.02, Toy.flat(Toy.rgb(0xD6E8F0))).at(0, 1.55, -0.25).turn(90, 0, 0), Toy.cyl(0.06, 0.13, tint).at(0.45, 0.8, 0.05), Toy.box(0.3, 0.12, 0.22, Toy.mix(tint, Toy.white, 0.4), r: 0.05).at(-0.48, 0.8, 0.02))
            // 窓の外で日が昇る
            let window = SCNNode().at(1.05, 0.75, -1.0).turn(0, -16, 0); root.add(window, Toy.box(0.12, 0.8, 0.1, Toy.wood).at(1.05, 0, -1.0))
            window.add(Toy.box(1.0, 1.0, 0.06, Toy.wood, r: 0.04), Toy.box(0.86, 0.86, 0.02, Toy.flat(Toy.rgb(0xBFE1F7)), r: 0).at(0, 0.07, 0.03), Toy.box(0.86, 0.22, 0.03, Toy.leaf, r: 0.01).at(0, 0.07, 0.04))
            let sun = Toy.cyl(0.16, 0.02, Toy.flat(Toy.yellow)); window.add(sun)
            sun.at(0.1, 0.55, 0.045).turn(90, 0, 0)
            window.add(Toy.box(0.04, 0.88, 0.08, Toy.wood).at(0, 0.06, 0.02), Toy.box(0.88, 0.04, 0.08, Toy.wood).at(0, 0.5, 0.02))
            guard let p = person() else { break }
            root.add(p.root.at(0.15, 0, 0.35).turn(0, 14, 0)); p.handR.add(Toy.cyl(0.014, 0.26, tint).at(0.04, 0, 0.02).turn(20, 0, 84)); p.chest.add(Toy.box(0.44, 0.09, 0.32, Toy.white, r: 0.045).at(0, 0.52, 0))
            let foam = (0..<3).map { _ in Toy.ball(0.05, Toy.mat(Toy.sky, alpha: 0.6, rough: 0.2)) }; foam.forEach { root.addChildNode($0) }
            d.tick = { t in
                let b = Beat.wave(t, 0.36)
                p.pose(sway: Beat.wave(t, 3) * 2.4, l: Arm(fwd: -4, out: 34, bend: 84), r: Arm(fwd: 62, out: -4 + b * 4, bend: 108 + b * 4)); p.look(2, Beat.wave(t, 5) * 8, Beat.wave(t, 3) * 5); p.blink(t)
                sun.at(0.1, 0.3 + Beat.ease(Beat.loop(t, 14) * 1.6) * 0.42, 0.045)
                for (i, f) in foam.enumerated() { let k = Beat.loop(t, 3, Double(i) / 3); f.at(0.25 + Beat.wave(t, 2, Double(i) / 3) * 0.08, 1.62 + k * 0.75, 0.72).size(0.6 + k * 0.7); f.opacity = CGFloat(min(1, k * 6) * (1 - k)) }
            }

        case .park:
            let grass = Toy.cyl(1.95, 0.05, Toy.mix(Toy.leaf, Toy.white, 0.3)); root.add(grass)
            let big = Toy.tree(1.9); root.add(big.at(-1.05, 0, -0.85), Toy.tree(1.1, Toy.mix(Toy.leaf, Toy.yellow, 0.3)).at(1.4, 0, -0.95))
            let bench = SCNNode().at(0.1, 0, -0.1).turn(0, 14, 0); root.add(bench)
            for z in [-0.12, 0.03, 0.18] { bench.add(Toy.box(1.5, 0.05, 0.12, Toy.wood, r: 0.02).at(0, 0.42, z)) }; for y in [0.62, 0.8] { bench.add(Toy.box(1.5, 0.12, 0.05, Toy.wood, r: 0.02).at(0, y, -0.22)) }; for x in [-0.62, 0.62] { bench.add(Toy.box(0.07, 0.42, 0.4, Toy.ink, r: 0.02).at(x, 0, 0.02), Toy.box(0.07, 0.5, 0.06, Toy.ink, r: 0.02).at(x, 0.42, -0.24)) }
            for (i, c) in [Toy.pink, Toy.yellow, Toy.white, Toy.pink, Toy.yellow].enumerated() { root.add(Toy.group(Toy.cyl(0.012, 0.16, Toy.leaf), Toy.ball(0.05, c).at(0, 0.18, 0)).at(-1.35 + Double(i) * 0.24, 0.05, 1.0 + Double(i % 2) * 0.22)) }
            guard let p = person() else { break }
            bench.add(p.root.at(-0.1, 0, 0.0)); p.head.add(Toy.ring(0.27, 0.025, tint).at(0, 0.24, 0).turn(90, 0, 0), Toy.cyl(0.085, 0.07, tint).at(0.235, 0.17, 0).turn(0, 0, -90), Toy.cyl(0.085, 0.07, tint).at(-0.235, 0.17, 0).turn(0, 0, 90))
            let fur = Toy.rgb(0xD9A066), tail = Toy.cap(0.04, 0.26, fur), dogHead = Toy.group(Toy.ball(0.15, fur), Toy.box(0.13, 0.1, 0.14, Toy.white, r: 0.04).at(0, -0.09, 0.1), Toy.ball(0.03, Toy.ink).at(0, 0, 0.18), Toy.ball(0.018, Toy.ink).at(0.06, 0.05, 0.135), Toy.ball(0.018, Toy.ink).at(-0.06, 0.05, 0.135), Toy.cap(0.04, 0.17, Toy.darkWood).at(0.14, -0.05, 0).turn(0, 0, 18), Toy.cap(0.04, 0.17, Toy.darkWood).at(-0.14, -0.05, 0).turn(0, 0, -18))
            let dog = Toy.group(Toy.cap(0.15, 0.56, fur).at(0, 0.32, -0.28).turn(90, 0, 0), dogHead.at(0, 0.52, 0.28), tail.at(0, 0.4, -0.26)); for x in [-0.08, 0.08] { for z in [-0.17, 0.17] { dog.add(Toy.cap(0.045, 0.27, fur).at(x, 0, z)) } }; root.add(dog.at(1.05, 0.05, 0.85).turn(0, -40, 0))
            d.tick = { t in
                let b = Beat.wave(t, 1.4)
                p.sit(0.47, lean: -5 + b * 1.2, sway: b * 3, l: Arm(fwd: 24, out: 14, bend: 36), r: Arm(fwd: 24, out: 14, bend: 36 + max(0, Beat.wave(t, 0.7)) * 9), ll: Leg(fwd: 82, out: 4, bend: 74), rl: Leg(fwd: 82, out: 4, bend: 70 - max(0, Beat.wave(t, 0.7)) * 14)); p.look(-2 + abs(b) * 4, 8 + Beat.wave(t, 8) * 14, b * 7); p.blink(t)
                big.turn(0, 0, Beat.wave(t, 4.2) * 1.8); tail.turn(-40, 0, Beat.wave(t, 0.34) * 36); dogHead.turn(Beat.wave(t, 0.5) * 4, Beat.wave(t, 6) * 26, 0)
            }

        case .ride: break
        }
        return d
    }

    // MARK: 家（何も入っていない時間）

    private static func home(_ tint: UIColor, _ live: Bool) -> Diorama {
        var d = Diorama()
        let grass = Toy.cyl(1.95, 0.05, Toy.mix(Toy.leaf, Toy.white, 0.35)), tree = Toy.tree(1.5)
        d.root.add(grass, Toy.house(Toy.white, tint, 1.55).at(-0.45, 0.04, -0.75).turn(0, 16, 0), tree.at(1.25, 0, -0.7), Toy.box(0.5, 0.02, 1.3, Toy.cream).at(-0.35, 0.045, 0.75).turn(0, 16, 0))
        d.root.add(Toy.group(Toy.box(0.07, 0.5, 0.07, Toy.wood), Toy.box(0.24, 0.2, 0.32, Toy.red, r: 0.08).at(0, 0.5, 0)).at(-1.2, 0, 1.0).turn(0, 20, 0))
        guard live else { return d }
        let p = ToyPerson(top: tint); d.root.add(p.root.at(0.55, 0.05, 0.6).turn(0, 6, 0))
        let (st, stTick) = steam(4, 0.07, height: 0.7); d.root.add(st.at(-0.05, 2.05, -0.95))
        d.tick = { t in
            // のびをして、ひと息つく
            let up = Beat.keys(t, 7, [(0.1, 0), (0.28, 1), (0.5, 1), (0.66, 0)])
            p.pose(lean: -up * 7, sway: Beat.wave(t, 7) * 5 * up, l: Arm(fwd: 8 + up * 162, out: 10 + up * 34, bend: 14 - up * 10), r: Arm(fwd: 8 + up * 162, out: 10 + up * 34, bend: 14 - up * 10))
            p.look(-up * 14, Beat.wave(t, 9) * 20 * (1 - up)); p.blink(t); tree.turn(0, 0, Beat.wave(t, 4.4) * 1.6); stTick(t)
        }
        return d
    }

    // MARK: 移動

    /// 乗り物（進む向きは +z）。車輪は wheels
    static func vehicle(_ mode: TravelLeg.Mode, _ tint: UIColor) -> (node: SCNNode, wheels: [SCNNode]) {
        let n = SCNNode(); var wheels: [SCNNode] = []
        func wheel(_ x: Double, _ z: Double, _ r: Double) { let w = Toy.group(Toy.cyl(r, 0.1, Toy.ink).at(-0.05, 0, 0).turn(0, 0, -90), Toy.cyl(r * 0.5, 0.112, Toy.gray).at(-0.056, 0, 0).turn(0, 0, -90), Toy.box(r * 0.3, 0.114, r * 1.3, Toy.steel, r: 0.01).at(-0.057, 0, 0).turn(0, 0, -90)).at(x, r, z); wheels.append(w); n.add(w) }
        let glass = Toy.mat(Toy.rgb(0x35506B), rough: 0.25)
        switch mode {
        case .train, .subway, .bus:
            let rail = mode != .bus, c = mode == .bus ? Toy.green : mode == .subway ? Toy.teal : Toy.blue, len = rail ? 2.5 : 2.05
            n.add(Toy.box(0.92, 0.95, len, Toy.white, r: 0.14).at(0, 0.24, 0), Toy.box(0.94, 0.3, len + 0.02, c, r: 0.12).at(0, 0.24, 0), Toy.box(0.8, 0.07, len - 0.3, Toy.gray, r: 0.03).at(0, 1.18, 0))
            let count = rail ? 5 : 4; for i in 0..<count { for x in [-0.46, 0.46] { n.add(Toy.box(0.02, 0.36, len / Double(count) - 0.14, glass, r: 0.04).at(x, 0.62, (Double(i) - Double(count - 1) / 2) * (len - 0.3) / Double(count))) } }
            n.add(Toy.box(0.72, 0.42, 0.02, glass, r: 0.05).at(0, 0.6, len / 2 + 0.004), Toy.ball(0.06, Toy.yellow).at(-0.3, 0.4, len / 2), Toy.ball(0.06, Toy.yellow).at(0.3, 0.4, len / 2), Toy.box(0.44, 0.11, 0.03, c, r: 0.02).at(0, 1.05, len / 2 + 0.002))
            for z in rail ? [-0.95, -0.55, 0.55, 0.95] : [-0.66, 0.66] { for x in [-0.42, 0.42] { wheel(x, z, rail ? 0.15 : 0.21) } }
        case .car:
            n.add(Toy.box(0.92, 0.42, 1.85, tint, r: 0.15).at(0, 0.18, 0), Toy.box(0.78, 0.4, 0.98, glass, r: 0.14).at(0, 0.54, -0.12), Toy.box(0.8, 0.08, 0.8, tint, r: 0.04).at(0, 0.9, -0.12), Toy.ball(0.07, Toy.yellow).at(-0.3, 0.4, 0.9), Toy.ball(0.07, Toy.yellow).at(0.3, 0.4, 0.9))
            for z in [-0.58, 0.58] { for x in [-0.42, 0.42] { wheel(x, z, 0.2) } }
        case .bike:
            wheel(0, -0.52, 0.32); wheel(0, 0.52, 0.32)
            for (a, b) in [((0.32, -0.52), (0.82, -0.2)), ((0.32, -0.02), (0.82, -0.2)), ((0.32, -0.02), (0.86, 0.36)), ((0.82, -0.2), (0.86, 0.36)), ((0.32, 0.52), (1.0, 0.32)), ((0.32, -0.52), (0.32, -0.02))] {
                let dy = b.0 - a.0, dz = b.1 - a.1, l = (dy * dy + dz * dz).squareRoot(); n.add(Toy.cyl(0.03, l, tint).at(0, a.0, a.1).turn(atan2(dz, dy) * 180 / .pi, 0, 0)) }
            n.add(Toy.box(0.18, 0.06, 0.3, Toy.ink, r: 0.03).at(0, 0.88, -0.22), Toy.cap(0.028, 0.6, Toy.ink).at(0.3, 1.0, 0.32).turn(0, 0, 90))
        case .walk, .plane, .ship: break
        }
        return (n, wheels)
    }

    private static func ride(_ mode: TravelLeg.Mode, _ tint: UIColor, _ live: Bool) -> Diorama {
        var d = Diorama()
        // 斜め手前へ向かって走り、景色が後ろへ流れる
        let way = SCNNode().turn(0, 58, 0); d.root.add(way)
        let rail = mode == .train || mode == .subway
        d.root.add(Toy.cyl(1.95, 0.05, Toy.mix(Toy.leaf, Toy.white, 0.3)))
        way.add(Toy.box(rail ? 1.25 : 1.35, 0.03, 3.72, rail ? Toy.mix(Toy.darkWood, Toy.gray, 0.6) : Toy.rgb(0x7D8491), r: 0.01).at(0, 0.045, 0))
        if rail { for x in [-0.42, 0.42] { way.add(Toy.box(0.07, 0.06, 3.7, Toy.steel, r: 0.01).at(x, 0.08, 0)) } }
        let marks = (0..<8).map { _ in rail ? Toy.box(1.15, 0.035, 0.16, Toy.darkWood, r: 0.01) : Toy.box(0.08, 0.012, 0.26, Toy.white, r: 0.004) }; marks.forEach { way.addChildNode($0) }
        // 流れる景色は木だけ。速さが分かれば足りる
        let far = [1.4, 1.15].map { Toy.tree($0) }; far.forEach { way.addChildNode($0) }
        func pass(_ z: Double) -> Double { min(1, max(0.001, (1.62 - abs(z)) * 5)) }
        func run(_ m: Double) {
            for (i, n) in marks.enumerated() { let z = Beat.loop(Double(i) / 8 - m / 3.6, 1) * 3.6 - 1.8; n.at(0, rail ? 0.065 : 0.076, z); n.isHidden = abs(z) > 1.78 }
            for (i, f) in far.enumerated() { let z = Beat.loop(Double(i) / 2 - m / 3.6, 1) * 3.6 - 1.8; f.at(1.3, 0.03, z).size(pass(z)) }
        }
        run(0.3)
        let (v, wheels) = vehicle(mode, tint); way.add(v.at(0, rail ? 0.1 : 0.06, 0))
        guard live else { return d }
        let speed = mode == .walk ? 1.15 : mode == .bike ? 2.4 : 3.3
        let rider: ToyPerson? = mode == .walk || mode == .bike ? ToyPerson(top: tint) : nil
        if let p = rider {
            if mode == .walk { way.add(p.root.at(0, 0.075, 0)) } else { v.add(p.root.at(0, 0.0, -0.24)) }
            p.chest.add(Toy.box(0.34, 0.42, 0.2, Toy.orange, r: 0.08).at(0, 0.06, -0.24))
        }
        // 後ろへ流れる空気の筋
        let gusts = (0..<2).map { _ in Toy.box(0.02, 0.02, 0.5, Toy.mat(Toy.white, alpha: 0.7), r: 0.008) }; gusts.forEach { way.addChildNode($0); $0.castsShadow = false }
        d.tick = { t in
            run(t * speed)
            for w in wheels { w.turn(t * speed / 0.2 * 57.3, 0, 0) }
            for (i, g) in gusts.enumerated() { let k = Beat.loop(t, 1.3, Double(i) / 4); g.at(i % 2 == 0 ? 0.62 : -0.62, 0.55 + Double(i) * 0.24, 1.3 - k * 3).size(1, 1, 0.6 + k); g.opacity = CGFloat(mode == .walk ? 0 : min(1, k * 5) * (1 - k)) }
            if let p = rider {
                if mode == .walk { p.walk(t, period: 0.98, stride: 27); p.look(0, Beat.wave(t, 6) * 12) } else {
                    let a = Beat.loop(t, 0.9) * 2 * .pi
                    func leg(_ b: Double) -> Leg { Leg(fwd: 58 + cos(b) * 20, bend: 74 + sin(b) * 24) }
                    p.pose(hip: 1.0, lean: 30, l: Arm(fwd: 62, out: 6, bend: 16), r: Arm(fwd: 62, out: 6, bend: 16), ll: leg(a), rl: leg(a + .pi)); p.look(-26)
                }
                p.blink(t)
            } else {
                // 車体は、小さく揺れるだけ
                v.at(Beat.wave(t, 2.1) * 0.012, (rail ? 0.1 : 0.06) + Beat.wave(t, rail ? 0.62 : 0.4) * 0.008, 0).turn(0, 0, Beat.wave(t, 2.1) * 0.7)
            }
        }
        return d
    }
}
