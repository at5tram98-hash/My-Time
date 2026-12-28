import SceneKit
import UIKit
import MyTimeCore

// ホームの立体の世界：手前に「いま」の台、そこから時間軸の道が奥へ続き、この先の台へつながる。
// 道の色はその時間にしていること、青い道と流れる矢印は移動、点線は空き。道の長さは、残りの時間で縮む。

// MARK: - 世界の中身

struct WorldMap: Equatable {
    struct Plate: Equatable, Hashable {
        var time: String
        var title: String
        var symbol: String
        var tint: UIColor
        /// 小さく（移動・同時にするもの）
        var small = false
    }
    struct Station: Equatable {
        var id: String
        var kind: Diorama.Kind
        var tint: UIColor
        /// 道の上の位置（0 が「いま」）
        var s: Double
        var scale: Double
        /// 人がいて動くもの
        var live = false
        /// 道の脇の小さな印（同時にするもの・一瞬のもの）
        var pin = false
        var plate: Plate?
        var faded = false
    }
    struct Span: Equatable {
        enum Kind: Equatable { case item(UIColor), travel(TravelLeg.Mode), gap }
        var id: String
        var kind: Kind
        var from: Double
        var to: Double
        var plate: Plate?
        var faded = false
    }
    struct Mark: Equatable { var s: Double; var text: String }
    var stations: [Station] = []
    var spans: [Span] = []
    var marks: [Mark] = []
    /// 道の端
    var end = 0.0
    var hero: Station? { stations.first(where: \.live) }
}

/// 道の形
enum WorldRoad {
    static let top = -0.2
    static func x(_ s: Double) -> Double { 0.75 * sin(s * 0.43) }
    static func point(_ s: Double, side: Double = 0, y: Double = top) -> SIMD3<Double> {
        let a = heading(s)
        return [x(s) + side * cos(a), y, -s + side * sin(a)]
    }
    /// 奥（-z）へ向かう角度
    static func heading(_ s: Double) -> Double { atan(0.75 * 0.43 * cos(s * 0.43)) }
}

// MARK: - 見る位置

struct WorldCamera {
    static let fov = 30.0
    /// 見ている道の位置
    var focus = 0.0
    var yaw = 0.0
    /// 着いたときの引き（1 → 0）
    var intro = 0.0
    var close = false

    var target: SIMD3<Double> { close ? [WorldRoad.x(focus) * 0.8 + 0.3, 0.45, -focus - 1.0] : [WorldRoad.x(focus) + 0.3, 0.5, -focus - 2.45] }
    var position: SIMD3<Double> {
        let distance = (close ? 13.5 : 15.2) + intro * 13, pitch = (30 + intro * 22) * .pi / 180, a = (yaw - 7 + intro * 34) * .pi / 180
        return target + [sin(a) * cos(pitch) * distance, sin(pitch) * distance, cos(a) * cos(pitch) * distance]
    }
    /// 画面の点（左上が原点）と、1単位の大きさ（pt）
    func project(_ p: SIMD3<Double>, in size: CGSize) -> (point: CGPoint, scale: Double) {
        let f = simd_normalize(target - position), r = simd_normalize(simd_cross(f, [0, 1, 0])), u = simd_cross(r, f), d = p - position
        let z = max(0.1, simd_dot(d, f)), k = Double(size.height) / 2 / tan(Self.fov * .pi / 360) / z
        return (CGPoint(x: size.width / 2 + simd_dot(d, r) * k, y: size.height / 2 - simd_dot(d, u) * k), k)
    }
}

// MARK: - 描く

/// 1画面ぶんの世界。形を作るのは主スレッド、毎フレームの動きは描画のスレッド
final class DayWorld: NSObject, SCNSceneRendererDelegate {
    let scene = SCNScene()
    let cameraNode = SCNNode()
    private let world = SCNNode(), ground = SCNNode()
    private let lock = NSLock()
    private var ticks: [(Double) -> Void] = []
    /// 札1枚。width は画面での幅、anchor は 0 が左端・1 が右端をそろえる
    private struct Sign { var node: SCNNode; var at: SIMD3<Double>; var width: Double; var anchor: Double }
    private var plates: [Sign] = []
    private var born: [(node: SCNNode, scale: Double, since: Double?, delay: Double)] = []

    private var camera = WorldCamera()
    private var wantFocus = 0.0, wantYaw = 0.0, focusSpeed = 0.0, yawSpeed = 0.0
    /// 前の「いま」から進んできた分
    private var slide = 0.0, slideSpeed = 0.0
    private var introFrom: Double?, introDone = false, introOn = false
    private var last: Double?
    private var still = false
    private var map: WorldMap?
    private var night = false
    private var size = CGSize(width: 360, height: 380)
    private var cache: [String: Diorama] = [:]
    private var plateCache: [WorldMap.Plate: UIImage] = [:]

    init(close: Bool = false) {
        super.init()
        camera.close = close
        cameraNode.camera = SCNCamera()
        cameraNode.camera?.fieldOfView = WorldCamera.fov; cameraNode.camera?.zNear = 1; cameraNode.camera?.zFar = 90
        scene.rootNode.add(cameraNode, world)
        camera.intro = 1; placeCamera()
    }

    static func ground(_ night: Bool) -> UIColor { night ? Toy.rgb(0x2B3147) : Toy.rgb(0xCFE3DA) }
    static func haze(_ night: Bool) -> UIColor { night ? Toy.rgb(0x1C1F2A) : Toy.rgb(0xF4F7FA) }

    // MARK: 中身を入れ替える

    func show(_ new: WorldMap, night: Bool, still: Bool) {
        guard new != map || night != self.night || still != self.still else { return }
        let old = map, first = old == nil, relit = first || night != self.night
        map = new; self.night = night; self.still = still
        if relit { light() }
        // 次の台が「いま」になったら、そこまで進む
        var from = 0.0
        if let h = new.hero, let o = old?.stations.first(where: { $0.id == h.id }), !o.live { from = o.s - h.s }
        let known = Set(old?.stations.map(\.id) ?? [])
        build(new, known: known, first: first, slide: from, leaving: from > 0.5 ? old?.hero : nil)
    }

    private func light() {
        scene.rootNode.childNodes.filter { $0.light != nil }.forEach { $0.removeFromParentNode() }
        LiveLight.add(to: scene, night: night)
        let haze = Self.haze(night)
        scene.background.contents = haze
        scene.fogColor = haze; scene.fogStartDistance = camera.close ? 20 : 21.5; scene.fogEndDistance = camera.close ? 33 : 34
        ground.removeFromParentNode()
        let g = SCNPlane(width: 160, height: 400); g.materials = [Toy.mat(Self.ground(night), rough: 1)]
        ground.geometry = g; ground.at(0, -0.37, -120).turn(-90, 0, 0); scene.rootNode.addChildNode(ground)
        plateCache.removeAll()
    }

    private func build(_ m: WorldMap, known: Set<String>, first: Bool, slide from: Double, leaving: WorldMap.Station?) {
        let root = SCNNode(); var ticks: [(Double) -> Void] = [], plates: [Sign] = [], born: [(node: SCNNode, scale: Double, since: Double?, delay: Double)] = []
        func put(_ n: SCNNode, _ p: SIMD3<Double>) { n.simdPosition = SIMD3<Float>(p) }
        func sign(_ image: UIImage, _ at: SIMD3<Double>, anchor: Double, behind: Bool = false) { let n = Self.sign(image, anchor: anchor); if behind { n.geometry?.firstMaterial?.readsFromDepthBuffer = true; n.renderingOrder = 50 }; root.addChildNode(n); plates.append(Sign(node: n, at: at, width: Double(image.size.width), anchor: anchor)) }
        func plate(_ p: WorldMap.Plate, _ at: SIMD3<Double>, anchor: Double = 0) {
            let image = plateCache[p] ?? Self.draw(p, night: night); plateCache[p] = image; sign(image, at, anchor: anchor)
        }

        // 乗り物が走るのは、いちばん近い移動だけ（いま移動中なら、台の上の1台だけ）
        let nearest = m.stations.contains { if $0.live, case .ride = $0.kind { return true }; return false } ? nil : m.spans.first { if case .travel = $0.kind { return !$0.faded }; return false }?.id
        // 道
        let line = Self.haze(night)
        if !m.spans.isEmpty { root.addChildNode(Self.ribbon(-9, min(0, m.spans.first?.from ?? 0), half: 0.5, Toy.mix(line, night ? Toy.white : Toy.ink, 0.12))) }
        for s in m.spans {
            switch s.kind {
            case .item(let c): root.addChildNode(Self.ribbon(s.from, s.to, half: 0.5, s.faded ? Toy.mix(c, line, 0.6) : c))
            case .gap:
                root.addChildNode(Self.ribbon(s.from, s.to, half: 0.5, Toy.mix(line, night ? Toy.white : Toy.ink, 0.12)))
                var u = s.from + 0.3
                while u < s.to - 0.1 { let d = Toy.cyl(0.085, 0.03, Toy.mix(line, night ? Toy.white : Toy.ink, 0.42)); put(d, WorldRoad.point(u)); root.addChildNode(d); u += 0.5 }
            case .travel(let mode):
                root.addChildNode(Self.ribbon(s.from, s.to, half: 0.62, s.faded ? Toy.mix(Toy.blue, line, 0.6) : Toy.blue))
                ticks.append(contentsOf: Self.traffic(s, mode, in: root, ride: s.id == nearest))
            }
            if let p = s.plate { plate(p, WorldRoad.point((s.from + s.to) / 2, side: -0.85, y: 0.1), anchor: 1) }
        }
        // 時刻の目盛り
        for k in m.marks {
            let bar = Toy.box(1.5, 0.03, 0.07, night ? Toy.gray : Toy.white, r: 0.01), a = WorldRoad.heading(k.s)
            put(bar, WorldRoad.point(k.s, y: WorldRoad.top + 0.005)); bar.simdEulerAngles.y = Float(-a); root.addChildNode(bar)
            sign(Self.textImage(k.text, night: night), WorldRoad.point(k.s, side: -0.95, y: 0.0), anchor: 1, behind: true)
        }
        // 台
        var used: Set<String> = []
        for (i, s) in m.stations.enumerated() {
            let key = "\(s.id)|\(s.kind)|\(s.live)|\(s.tint.hash)|\(s.pin)"; used.insert(key)
            let d = cache[key] ?? Self.make(s); cache[key] = d
            let holder = SCNNode().add(d.root); d.root.size(1)
            let p = s.pin ? WorldRoad.point(s.s, side: -1.25, y: -0.12) : WorldRoad.point(s.s, y: 0)
            put(holder, p); holder.name = s.id; root.addChildNode(holder)
            if s.faded { holder.opacity = 0.55 }
            let fresh = !known.contains(s.id)
            holder.size(fresh ? 0.001 : s.scale)
            born.append((holder, s.scale, fresh ? nil : -10, first ? 0.55 + Double(min(i, 6)) * 0.16 : 0.1))
            if let t = d.tick { ticks.append(t) }
            if let q = s.plate { if s.pin { plate(q, WorldRoad.point(s.s, side: -1.8, y: 0.2), anchor: 1) } else { plate(q, WorldRoad.point(s.s, side: 2.1 * s.scale + 0.1, y: 0.7)) } }
        }
        // 終わった台は、手前へ通り過ぎる
        if let o = leaving { let d = Self.make(o); d.root.size(o.scale); put(d.root, WorldRoad.point(o.s - from, y: 0)); root.addChildNode(d.root); if let t = d.tick { ticks.append(t) } }
        cache = cache.filter { used.contains($0.key) }
        if !m.spans.isEmpty { root.addChildNode(Self.scenery(m, night: night)) }

        world.childNodes.forEach { $0.removeFromParentNode() }
        world.addChildNode(root)
        // ここまでを先に確定する（あとから確定すると、描く側が決めた大きさを消してしまう）
        SCNTransaction.flush()
        lock.lock()
        self.ticks = ticks; self.plates = plates; self.born = born
        if from != 0 { slide = from; slideSpeed = 0 }
        lock.unlock()
        apply(plates: plates, with: restCamera)
    }

    private static func make(_ s: WorldMap.Station) -> Diorama {
        if s.pin {
            var d = Diorama(); d.root.add(Toy.cyl(0.42, 0.16, s.tint), Toy.cyl(0.36, 0.02, Toy.mix(s.tint, Toy.white, 0.75)).at(0, 0.155, 0))
            if case .scene(.medicine) = s.kind {
                let pill = Toy.group(Toy.cap(0.1, 0.36, s.tint), Toy.cyl(0.102, 0.15, Toy.white).at(0, 0.11, 0)); d.root.add(pill.at(0, 0.24, 0)); d.tick = { t in pill.turn(18, t * 60, 0) }
            } else { let ball = Toy.box(0.3, 0.3, 0.3, s.tint, r: 0.07); d.root.add(ball.at(0, 0.24, 0)); d.tick = { t in ball.turn(0, t * 50, 0) } }
            return d
        }
        // この先の予定は、色の台だけ。何の予定かは札で分かる
        return s.live ? Diorama.make(s.kind, tint: s.tint, live: true) : Diorama(root: SCNNode().add(Diorama.base(s.tint)), tick: nil)
    }

    // MARK: 毎フレーム

    func look(at focus: Double) { lock.lock(); wantFocus = focus; lock.unlock() }
    func turn(_ yaw: Double) { lock.lock(); wantYaw = yaw; lock.unlock() }
    func resize(_ s: CGSize) { lock.lock(); size = s; lock.unlock() }
    /// 着いたときの動きを始める（もう一度見せたいときも）
    func arrive() { lock.lock(); introOn = true; introFrom = nil; introDone = false; lock.unlock() }

    private var restCamera: WorldCamera { var c = camera; c.intro = 0; c.yaw = 0; return c }
    /// 止まっているときの、台の置き場所（押せる範囲）
    func spot(_ s: WorldMap.Station) -> CGRect {
        let c = restCamera, p = s.pin ? WorldRoad.point(s.s, side: -1.25, y: 0.2) : WorldRoad.point(s.s, y: 0.35), q = c.project(p, in: size)
        let r = (s.pin ? 0.6 : 2.0 * s.scale) * q.scale
        let right = s.live || s.pin ? r : Double(size.width) - Double(q.point.x) - 4
        return CGRect(x: Double(q.point.x) - r, y: Double(q.point.y) - r * 0.72, width: r + max(r, right), height: r * 1.35)
    }

    func renderer(_ renderer: SCNSceneRenderer, updateAtTime time: TimeInterval) {
        lock.lock(); defer { lock.unlock() }
        let dt = min(0.05, max(0, time - (last ?? time))); last = time
        func spring(_ v: inout Double, _ speed: inout Double, _ goal: Double, _ hz: Double) { speed += (hz * hz * (goal - v) - 2 * hz * speed) * dt; v += speed * dt }
        spring(&camera.focus, &focusSpeed, wantFocus, 9)
        spring(&camera.yaw, &yawSpeed, wantYaw, 11)
        spring(&slide, &slideSpeed, 0, 2.6)
        if introOn, !introDone {
            let t0 = introFrom ?? time; introFrom = t0
            let k = min(1, (time - t0) / 1.9); camera.intro = pow(1 - k, 3); introDone = k >= 1
        }
        placeCamera()
        world.simdPosition = [Float(WorldRoad.x(slide)), 0, Float(-slide)]
        for i in born.indices {
            guard introOn else { break }
            let t0 = born[i].since ?? time + born[i].delay; born[i].since = t0
            let k = min(1, max(0, (time - t0) / 0.62)); if time - t0 > 2.5, born[i].node.simdScale.x == Float(born[i].scale) { continue }
            let e = 1 + pow(k - 1, 3)
            born[i].node.size(max(0.001, born[i].scale * e))
        }
        if !still || !introDone { for t in ticks { t(time) } }
        apply(plates: plates, with: camera)
    }

    private func placeCamera(sway: Double = 0) {
        var c = camera; c.yaw += sway
        cameraNode.simdPosition = SIMD3<Float>(c.position)
        cameraNode.simdLook(at: SIMD3<Float>(c.target), up: [0, 1, 0], localFront: [0, 0, -1])
    }

    /// 札は、遠くてもあまり小さくならない大きさで、画面の向きに合わせる
    private func apply(plates: [Sign], with c: WorldCamera) {
        let right = simd_normalize(simd_cross(c.target - c.position, [0, 1, 0]))
        for p in plates {
            let q = c.project(p.at + [WorldRoad.x(slide), 0, -slide], in: size), near = min(1, max(0, (q.scale - 14) / 26)), want = 0.82 + 0.18 * near
            // 画面からはみ出す分は、内側へ寄せる
            let l = Double(q.point.x) - p.width * want * p.anchor, over = max(0, l + p.width * want - Double(size.width) + 6), under = max(0, 6 - l)
            p.node.simdPosition = SIMD3<Float>(p.at + right * ((under - over) / q.scale)); p.node.size(want / q.scale)
            // 遠いもの・見出しに重なるものは消える
            let far = min(1, max(0, (q.scale - 13) / 6)), high = c.close ? 1 : min(1, max(0, (Double(q.point.y) - 44) / 18)), out = min(1, max(0, 1 - (Double(q.point.y) - Double(size.height) + 6) / 16))
            p.node.opacity = CGFloat(far * high * out * (1 - min(1, c.intro * 2.5)))
        }
    }

    // MARK: 部品

    /// 道の帯（厚みつき）
    private static func ribbon(_ a: Double, _ b: Double, half: Double, _ color: UIColor) -> SCNNode {
        guard b > a + 0.01 else { return SCNNode() }
        let n = max(2, Int((b - a) / 0.2)); var v: [SCNVector3] = [], normals: [SCNVector3] = [], index: [Int32] = []
        for i in 0...n {
            let s = a + (b - a) * Double(i) / Double(n), l = WorldRoad.point(s, side: -half), r = WorldRoad.point(s, side: half), h = WorldRoad.heading(s)
            let up = SIMD3<Double>(0, 1, 0), left = SIMD3<Double>(-cos(h), 0, -sin(h)), right = SIMD3<Double>(cos(h), 0, sin(h)), down = SIMD3<Double>(0, 0.17, 0)
            let ring: [(SIMD3<Double>, SIMD3<Double>)] = [(l, up), (r, up), (l, left), (l - down, left), (r, right), (r - down, right)]
            for (p, q) in ring { v.append(SCNVector3(p.x, p.y, p.z)); normals.append(SCNVector3(q.x, q.y, q.z)) }
            if i > 0 {
                let o = Int32(i * 6), e = o - 6, sides: [(Int32, Int32)] = [(0, 1), (3, 2), (4, 5)]
                for (p, q) in sides { let quad: [Int32] = [e + p, e + q, o + q, e + p, o + q, o + p]; index.append(contentsOf: quad) }
            }
        }
        let g = SCNGeometry(sources: [SCNGeometrySource(vertices: v), SCNGeometrySource(normals: normals)], elements: [SCNGeometryElement(indices: index, primitiveType: .triangles)])
        let m = Toy.mat(color); m.isDoubleSided = true; g.materials = [m]
        return SCNNode(geometry: g)
    }

    /// 流れる矢印と、走る乗り物
    private static func traffic(_ span: WorldMap.Span, _ mode: TravelLeg.Mode, in root: SCNNode, ride moves: Bool) -> [(Double) -> Void] {
        // 「いま」の台の下は通らない
        var s = span; if s.from == 0 { s.from = Diorama.radius }
        let length = max(0.6, s.to - s.from), count = max(3, Int(length / 0.8)), w = 0.34, h = 0.2, thick = 0.15
        let p = UIBezierPath(); p.move(to: CGPoint(x: -w, y: 0)); p.addLine(to: CGPoint(x: 0, y: h)); p.addLine(to: CGPoint(x: w, y: 0)); p.addLine(to: CGPoint(x: w, y: thick)); p.addLine(to: CGPoint(x: 0, y: h + thick)); p.addLine(to: CGPoint(x: -w, y: thick)); p.close()
        let shape = Toy.plate(p, depth: 0.035, Toy.mat(Toy.white))
        let arrows = (0..<count).map { _ -> SCNNode in let n = SCNNode().add(shape.clone().turn(-90, 0, 0)); root.addChildNode(n); return n }
        func edge(_ k: Double) -> Double { min(1, max(0.001, min(k, 1 - k) * length * 1.6)) }
        func lay(_ n: SCNNode, _ k: Double, y: Double, size: Double) {
            let u = s.from + length * k, q = WorldRoad.point(u, y: y); n.simdPosition = SIMD3<Float>(q); n.simdEulerAngles.y = Float(-WorldRoad.heading(u)); n.size(size)
        }
        var out: [(Double) -> Void] = [{ t in
            for (i, a) in arrows.enumerated() { let k = Beat.loop(t * 0.55 / length, 1, Double(i) / Double(count)); lay(a, k, y: WorldRoad.top + 0.02, size: edge(k)) }
        }]
        guard moves else { return out }
        // 行き先へ向かって走り、着いたらまた最初から
        let ride = SCNNode(), body = SCNNode().turn(0, 180, 0); ride.addChildNode(body); root.addChildNode(ride)
        let period = max(3.6, length * 1.15)
        func along(_ t: Double) -> Double { Beat.loop(t, period) }
        if mode == .walk || mode == .bike {
            let person = ToyPerson(top: Toy.orange); person.chest.add(Toy.box(0.34, 0.42, 0.2, Toy.yellow, r: 0.08).at(0, 0.06, -0.24)); body.addChildNode(person.root)
            if mode == .bike { body.addChildNode(Diorama.vehicle(.bike, Toy.red).node); person.root.at(0, 0, -0.24) }
            out.append { t in
                let k = along(t); lay(ride, k, y: WorldRoad.top, size: 0.62 * edge(k))
                if mode == .walk { person.walk(t, period: 0.8, stride: 28) } else { let a = Beat.wave(t, 0.8) * 20; person.pose(hip: 1.0, lean: 30, l: .init(fwd: 62, out: 6, bend: 16), r: .init(fwd: 62, out: 6, bend: 16), ll: .init(fwd: 58 + a, bend: 74), rl: .init(fwd: 58 - a, bend: 74)) }
            }
        } else {
            let v = Diorama.vehicle(mode, Toy.red); body.addChildNode(v.node)
            out.append { t in let k = along(t); lay(ride, k, y: WorldRoad.top + Beat.wave(t, 0.5) * 0.006, size: 0.56 * edge(k)); for w in v.wheels { w.turn(k * length * 280, 0, 0) } }
        }
        return out
    }

    /// 道の両側の木。まばらに置き、道と台を目立たせる
    private static func scenery(_ m: WorldMap, night: Bool) -> SCNNode {
        let root = SCNNode(), step = 5.2, first = Int(floor((m.stations.map(\.s).min() ?? 0) - 2) / step), last = Int((m.end + 16) / step)
        guard last > first else { return root }
        for i in first...last {
            let side = i % 2 == 0 ? -1.0 : 1.0, p = WorldRoad.point(Double(i) * step, side: side * (side > 0 ? 6.4 : 4.4), y: -0.37)
            root.addChildNode((i % 3 == 0 ? Toy.pine(1.5) : Toy.tree(1.4, Toy.leaf)).flattenedClone().at(p.x, p.y, p.z))
        }
        return root
    }

    /// 左端（anchor 0）・右端（1）をそろえて立てる。大きさは 1 = 1pt
    private static func sign(_ image: UIImage, anchor: Double) -> SCNNode {
        let g = SCNPlane(width: image.size.width, height: image.size.height), m = Toy.flat(image)
        m.diffuse.mipFilter = .linear; m.readsFromDepthBuffer = false; m.writesToDepthBuffer = false; m.blendMode = .alpha
        g.materials = [m]
        let n = SCNNode(geometry: g); n.renderingOrder = 100; n.castsShadow = false
        n.pivot = SCNMatrix4MakeTranslation(Float(image.size.width * (anchor - 0.5)), 0, 0)
        n.constraints = [SCNBillboardConstraint()]
        return n
    }

    private static func format() -> UIGraphicsImageRendererFormat { let f = UIGraphicsImageRendererFormat(); f.scale = 4; f.opaque = false; return f }

    private static func textImage(_ text: String, night: Bool) -> UIImage {
        let a: [NSAttributedString.Key: Any] = [.font: rounded(13, .bold), .foregroundColor: night ? UIColor(white: 1, alpha: 0.72) : UIColor(white: 0.2, alpha: 0.7)]
        let s = (text as NSString).size(withAttributes: a), size = CGSize(width: ceil(s.width) + 2, height: ceil(s.height))
        return UIGraphicsImageRenderer(size: size, format: format()).image { _ in (text as NSString).draw(at: CGPoint(x: 1, y: 0), withAttributes: a) }
    }

    private static func rounded(_ size: CGFloat, _ weight: UIFont.Weight) -> UIFont {
        let f = UIFont.monospacedDigitSystemFont(ofSize: size, weight: weight)
        return f.fontDescriptor.withDesign(.rounded).map { UIFont(descriptor: $0, size: size) } ?? f
    }

    private static func draw(_ p: WorldMap.Plate, night: Bool) -> UIImage {
        let small = p.small, h: CGFloat = small ? 26 : 44, icon: CGFloat = small ? 18 : 32, pad: CGFloat = small ? 4 : 6, most: CGFloat = small ? 84 : 116
        let ink = night ? UIColor.white : UIColor(white: 0.11, alpha: 1), soft = night ? UIColor(white: 1, alpha: 0.66) : UIColor(white: 0.36, alpha: 1)
        let time: [NSAttributedString.Key: Any] = [.font: rounded(small ? 12 : 13, .bold), .foregroundColor: small ? ink : soft]
        let cut = NSMutableParagraphStyle(); cut.lineBreakMode = .byTruncatingTail
        let title: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: small ? 12 : 15, weight: .semibold), .foregroundColor: ink, .paragraphStyle: cut]
        let tw = ceil((p.time as NSString).size(withAttributes: time).width), nw = min(most, ceil((p.title as NSString).size(withAttributes: title).width) + 1)
        let inner = small ? tw + (tw > 0 && nw > 1 ? 4 : 0) + nw : max(tw, nw), size = CGSize(width: pad + icon + 7 + inner + (small ? 8 : 12), height: h)
        return UIGraphicsImageRenderer(size: CGSize(width: size.width + 6, height: size.height + 6), format: format()).image { ctx in
            let r = CGRect(origin: CGPoint(x: 3, y: 2), size: size)
            ctx.cgContext.setShadow(offset: CGSize(width: 0, height: 1), blur: 2.5, color: UIColor(white: 0, alpha: 0.22).cgColor)
            (night ? Toy.rgb(0x353B4E) : UIColor.white).setFill(); UIBezierPath(roundedRect: r, cornerRadius: small ? 9 : 13).fill()
            ctx.cgContext.setShadow(offset: .zero, blur: 0, color: nil)
            let box = CGRect(x: r.minX + pad, y: r.midY - icon / 2, width: icon, height: icon)
            p.tint.setFill(); UIBezierPath(roundedRect: box, cornerRadius: small ? 5.5 : 9).fill()
            if let s = UIImage(systemName: p.symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: icon * 0.5, weight: .bold))?.withTintColor(.white, renderingMode: .alwaysOriginal) {
                let k = min(1, icon * 0.7 / max(s.size.width, s.size.height)), q = CGSize(width: s.size.width * k, height: s.size.height * k)
                s.draw(in: CGRect(x: box.midX - q.width / 2, y: box.midY - q.height / 2, width: q.width, height: q.height))
            }
            let x = box.maxX + 7
            if small {
                (p.time as NSString).draw(at: CGPoint(x: x, y: r.midY - 7.5), withAttributes: time)
                (p.title as NSString).draw(in: CGRect(x: x + tw + (tw > 0 ? 4 : 0), y: r.midY - 7.5, width: nw, height: 16), withAttributes: title)
            } else {
                (p.time as NSString).draw(at: CGPoint(x: x, y: r.minY + 5), withAttributes: time)
                (p.title as NSString).draw(in: CGRect(x: x, y: r.minY + 20, width: nw, height: 20), withAttributes: title)
            }
        }
    }
}
