// MyTime の音の一式を作る（音源は使わず、すべて計算で作る）。
//
// 使い方：
//   xcrun swiftc -O ios/tools/make-sound-library.swift -o /tmp/make-sounds && /tmp/make-sounds ios/MyTime/Sounds
//
// 決まり：旋律で「何の知らせか」、音色で「雰囲気」が分かる。
// 名前は mt_<音色>_<場面>.caf。場面と音色の一覧は Core の SoundLibrary.swift と同じにする。
// 通知の音は30秒まで。IMA4 で小さくする。

import Foundation

let rate = 44_100.0
struct Note { var at: Double; var midi: Double; var level: Double; init(_ at: Double, _ midi: Double, _ level: Double = 0.8) { self.at = at; self.midi = midi; self.level = level } }
func hz(_ midi: Double) -> Double { 440 * pow(2, (midi - 69) / 12) }

struct Random { var s: UInt64 = 0x9E3779B97F4A7C15; mutating func next() -> Double { s ^= s << 13; s ^= s >> 7; s ^= s << 17; return Double(s % 2_000_001) / 1_000_000 - 1 } }

// MARK: 音色

enum Tone: String, CaseIterable {
    case glass, wood, harp, keys, synth, drop

    /// 1音を buf に足す
    func play(_ n: Note, into buf: inout [Double], random: inout Random) {
        let f = hz(n.midi), start = Int(n.at * rate)
        func add(_ seconds: Double, _ body: (Double, Int) -> Double) {
            let count = min(Int(seconds * rate), buf.count - start)
            guard count > 0 else { return }
            for i in 0..<count {
                let t = Double(i) / rate
                let tail = min(1, Double(count - i) / (0.02 * rate))     // 終わりのプツ音を防ぐ
                buf[start + i] += body(t, i) * tail * n.level
            }
        }
        switch self {
        case .glass:   // 倍音をわずかにずらした、澄んだ鈴
            let parts: [(Double, Double, Double)] = [(1, 0.62, 2.6), (2.001, 0.26, 3.6), (3.012, 0.14, 5.5), (4.17, 0.09, 8), (5.43, 0.05, 12)]
            add(2.2) { t, _ in
                let a = min(1, t / 0.003)
                return a * parts.reduce(0) { $1.0 * f > 15_000 ? $0 : $0 + $1.1 * exp(-$1.2 * t) * sin(2 * .pi * f * $1.0 * t) }
            }
        case .wood:    // マリンバ：短い胴鳴りと、ばちの当たる音
            var low = 0.0
            var r = random
            add(0.9) { t, _ in
                let body = 0.78 * exp(-6.5 * t) * sin(2 * .pi * f * t)
                    + 0.20 * exp(-16 * t) * sin(2 * .pi * f * 3.93 * t) + 0.07 * exp(-38 * t) * sin(2 * .pi * f * 9.2 * t)
                low += 0.25 * (r.next() - low)
                return min(1, t / 0.002) * (body + 0.35 * low * exp(-170 * t))
            }
            random = r
        case .harp:    // 弦をはじく（カープラス・ストロング）
            let period = max(2, Int((rate / f + 0.5).rounded()))   // 次の標本との平均で、周期が半標本ぶん縮む
            var line = (0..<period).map { _ in random.next() }
            for _ in 0..<2 { for i in 0..<period { line[i] = 0.5 * (line[i] + line[(i + 1) % period]) } }   // 角をとる
            let peak = line.map(abs).max() ?? 1
            line = line.map { $0 / max(0.001, peak) * 0.75 }
            // 高い音ほど早く消えるので、周期に合わせて減りを弱める
            let keep = pow(0.001, 1 / (f * 1.9))
            // 周期を整数にした音程のずれは、読む速さで直す
            let step = f * (Double(period) - 0.5) / rate
            var pos = 0.0, index = 0
            add(2.0) { t, _ in
                let a = line[index], next = (index + 1) % period, b = line[next]
                let value = a + (b - a) * pos
                pos += step
                while pos >= 1 {
                    line[index] = keep * 0.5 * (line[index] + line[(index + 1) % period])
                    index = (index + 1) % period; pos -= 1
                }
                return value * min(1, t / 0.0015)
            }
        case .keys:    // やわらかいエレクトリックピアノ（FM）
            add(2.0) { t, _ in
                let bark = 1.1 * exp(-5 * t) * sin(2 * .pi * f * t)
                let tine = 0.10 * exp(-22 * t) * sin(2 * .pi * min(f * 7, 9_000) * t)
                return min(1, t / 0.004) * exp(-2.6 * t) * (0.72 * sin(2 * .pi * f * t + bark) + tine)
            }
        case .synth:   // わずかにずらした2つの波を、開いて閉じるふるいに通す
            var y1 = 0.0, y2 = 0.0
            add(1.2) { t, _ in
                var x = 0.0
                for d in [0.9965, 1.0035] {
                    var k = 1.0
                    while k <= 14 && f * d * k < 14_000 { x += sin(2 * .pi * f * d * k * t) / k; k += 1 }
                }
                let cut = 700 + 5_200 * exp(-9 * t)
                let g = 1 - exp(-2 * .pi * cut / rate)
                y1 += g * (x - y1); y2 += g * (y1 - y2)
                return 0.42 * y2 * min(1, t / 0.005) * exp(-4.2 * t)
            }
        case .drop:    // 水のしずく：下から音程へ跳ね上がり、丸く消える
            var phase = 0.0
            add(1.1) { t, _ in
                let bend = 1 - 0.42 * exp(-46 * t)
                phase += 2 * .pi * f * bend / rate
                let ring = 0.72 * exp(-6.2 * t) * sin(phase)
                let bubble = 0.16 * exp(-15 * t) * sin(2.02 * phase)
                return min(1, t / 0.004) * (ring + bubble)
            }
        }
    }

    /// 響きの量
    var room: Double { switch self { case .glass: 0.26; case .wood: 0.15; case .harp: 0.24; case .keys: 0.17; case .synth: 0.19; case .drop: 0.32 } }
    /// 聞こえる大きさをそろえる（すぐ消える弦は、少し持ち上げる）
    var drive: Double { self == .harp ? 2.2 : self == .synth ? 1.6 : 1.25 }
    /// 音色ごとの高さ（しずくと弦は少し低いほうがきれいに鳴る）
    var shift: Double { switch self { case .glass: 0; case .wood: -5; case .harp: 0; case .keys: -5; case .synth: -7; case .drop: -2 } }
}

// MARK: 旋律（場面ごと）

struct Scene { var name: String; var seconds: Double; var gain: Double; var notes: [Note] }
func line(_ midi: [Double], step: Double, from: Double = 0, level: Double = 0.8) -> [Note] { midi.enumerated().map { Note(from + Double($0.offset) * step, $0.element, level) } }

/// 起床：低くゆっくりの分散和音から、少しずつ明るく大きくなる
let wake: [Note] = {
    let chords: [[Double]] = [[60, 67, 72, 76], [57, 64, 72, 76], [65, 69, 72, 77], [67, 71, 74, 79], [60, 67, 76, 79], [65, 72, 77, 81], [67, 74, 79, 83], [72, 76, 79, 84]]
    var out: [Note] = []
    var at = 0.0
    for (bar, c) in chords.enumerated() {
        let grow = 0.28 + 0.66 * Double(bar) / 7, step = bar < 4 ? 0.40 : 0.27
        let order = bar < 4 ? [0, 1, 2, 3, 2, 1] : [0, 2, 1, 3, 2, 3, 1, 3]
        for (i, k) in order.enumerated() { out.append(Note(at + Double(i) * step, c[k] + (bar >= 6 ? 12 : 0) * (k == 3 ? 1 : 0), grow * (i == 0 ? 1 : 0.8))) }
        at += Double(order.count) * step
    }
    out += line([84, 88, 91, 96], step: 0.11, from: at, level: 0.95)
    return out
}()

let scenes: [Scene] = [
    // 知らせ
    Scene(name: "event", seconds: 1.9, gain: 0.72, notes: line([76, 79, 84], step: 0.15)),
    Scene(name: "start", seconds: 2.4, gain: 0.8, notes: line([72, 76, 79], step: 0.11) + [Note(0.36, 84, 0.85), Note(0.36, 76, 0.45)]),
    Scene(name: "class", seconds: 3.2, gain: 0.78, notes: line([76, 72, 74, 67], step: 0.42)),
    Scene(name: "shift", seconds: 2.3, gain: 0.78, notes: [Note(0, 67), Note(0.14, 72), Note(0.42, 74), Note(0.56, 79), Note(0.56, 72, 0.4)]),
    Scene(name: "leavesoon", seconds: 2.2, gain: 0.78, notes: [Note(0, 74), Note(0.16, 79), Note(0.5, 74), Note(0.66, 81)]),
    Scene(name: "leave", seconds: 3.4, gain: 0.88, notes: line([79, 84, 86, 91], step: 0.13) + line([79, 84, 86, 91], step: 0.13, from: 0.75, level: 0.9) + [Note(1.5, 88, 0.9), Note(1.5, 84, 0.6), Note(1.5, 79, 0.5)]),
    Scene(name: "task", seconds: 2.0, gain: 0.76, notes: [Note(0, 72), Note(0.17, 79), Note(0.42, 81)]),
    Scene(name: "missing", seconds: 2.3, gain: 0.8, notes: [Note(0, 79), Note(0.16, 78), Note(0.32, 79), Note(0.56, 85, 0.85)]),
    Scene(name: "check", seconds: 1.7, gain: 0.72, notes: [Note(0, 84), Note(0.17, 84), Note(0.17, 88, 0.45)]),
    Scene(name: "due", seconds: 2.7, gain: 0.86, notes: line([81, 77, 81, 77], step: 0.17) + [Note(0.8, 76, 0.9), Note(0.8, 69, 0.55)]),
    Scene(name: "quiz", seconds: 2.4, gain: 0.76, notes: line([88, 84], step: 0.2) + line([88, 84], step: 0.2, from: 0.6)),
    Scene(name: "wake", seconds: 23, gain: 0.95, notes: wake),
    Scene(name: "wakecheck", seconds: 7.5, gain: 0.95, notes: (0..<4).flatMap { k in line([76, 79, 84, 88], step: 0.14, from: Double(k) * 1.55, level: 0.6 + 0.12 * Double(k)) + [Note(Double(k) * 1.55 + 0.62, 91, 0.6 + 0.12 * Double(k))] }),
    Scene(name: "hurry", seconds: 3.2, gain: 0.92, notes: (0..<3).flatMap { k in line([84, 86, 84], step: 0.1, from: Double(k) * 0.62, level: 0.7 + 0.1 * Double(k)) } + [Note(1.9, 91, 0.95)]),
    Scene(name: "bring", seconds: 2.2, gain: 0.78, notes: [Note(0, 79), Note(0.13, 84), Note(0.33, 81), Note(0.46, 86)]),
    Scene(name: "meal", seconds: 2.7, gain: 0.74, notes: [Note(0, 72), Note(0.2, 76), Note(0.4, 79), Note(0.7, 76, 0.65), Note(0.9, 84), Note(0.9, 79, 0.4)]),
    Scene(name: "medicine", seconds: 2.1, gain: 0.72, notes: [Note(0, 86), Note(0.2, 88), Note(0.4, 86), Note(0.4, 79, 0.45)]),
    Scene(name: "cleaning", seconds: 2.2, gain: 0.74, notes: line([79, 81, 84, 86, 88, 91], step: 0.075) + [Note(0.55, 96, 0.55)]),
    Scene(name: "night", seconds: 3.6, gain: 0.62, notes: line([84, 79, 76, 72], step: 0.36, level: 0.7) + [Note(1.44, 67, 0.5), Note(1.44, 76, 0.3)]),
    // 操作
    Scene(name: "fxbegin", seconds: 0.9, gain: 0.5, notes: [Note(0, 76), Note(0.08, 83)]),
    Scene(name: "fxdone", seconds: 1.2, gain: 0.56, notes: line([79, 84, 88], step: 0.075)),
    Scene(name: "fxall", seconds: 2.6, gain: 0.66, notes: line([72, 76, 79, 84, 88, 91], step: 0.085) + [Note(0.62, 96, 0.7), Note(0.62, 88, 0.5), Note(0.62, 84, 0.5)]),
    Scene(name: "fxstep", seconds: 0.7, gain: 0.46, notes: [Note(0, 84), Note(0.06, 91, 0.5)]),
    Scene(name: "fxon", seconds: 0.5, gain: 0.4, notes: [Note(0, 88)]),
    Scene(name: "fxoff", seconds: 0.5, gain: 0.34, notes: [Note(0, 79)]),
    Scene(name: "fxsave", seconds: 0.8, gain: 0.42, notes: [Note(0, 81), Note(0.09, 86)]),
    Scene(name: "fxundo", seconds: 0.8, gain: 0.42, notes: [Note(0, 86), Note(0.09, 79)]),
    Scene(name: "fxlock", seconds: 1.1, gain: 0.58, notes: [Note(0, 72), Note(0.1, 67), Note(0.2, 60, 0.9)]),
    Scene(name: "fxunlock", seconds: 1.3, gain: 0.58, notes: [Note(0, 60), Note(0.1, 67), Note(0.2, 72), Note(0.3, 79, 0.9)]),
    Scene(name: "fxerror", seconds: 0.8, gain: 0.44, notes: [Note(0, 68), Note(0.11, 67)]),
]

// MARK: 仕上げ

/// 小さな部屋の響き（くし形4本と全域通過2本）
func reverb(_ x: [Double], mix: Double) -> [Double] {
    var wet = [Double](repeating: 0, count: x.count)
    for (delay, back) in [(1_557, 0.78), (1_617, 0.77), (1_491, 0.79), (1_422, 0.80)] {
        var line = [Double](repeating: 0, count: delay), low = 0.0, k = 0
        for i in x.indices { let y = line[k]; low += 0.55 * (y - low); line[k] = x[i] + low * back; wet[i] += y * 0.25; k = (k + 1) % delay }
    }
    for delay in [556, 341] {
        var line = [Double](repeating: 0, count: delay), k = 0
        for i in wet.indices { let y = line[k]; let v = wet[i] + 0.5 * y; line[k] = v; wet[i] = y - 0.5 * v; k = (k + 1) % delay }
    }
    return zip(x, wet).map { $0 * (1 - mix * 0.4) + $1 * mix }
}

func render(_ scene: Scene, _ tone: Tone) -> [Double] {
    var buf = [Double](repeating: 0, count: Int(scene.seconds * rate)), random = Random()
    for n in scene.notes { var m = n; m.midi += tone.shift; tone.play(m, into: &buf, random: &random) }
    buf = reverb(buf, mix: tone.room)
    var mean = 0.0                                   // 直流を除く
    for i in buf.indices { mean += 0.002 * (buf[i] - mean); buf[i] -= mean }
    let peak = buf.reduce(0) { max($0, abs($1)) }
    let fade = min(buf.count, Int(0.12 * rate))
    for i in buf.indices {
        buf[i] = tanh(buf[i] / max(0.001, peak) * tone.drive) / tanh(tone.drive) * scene.gain
        if i >= buf.count - fade { buf[i] *= Double(buf.count - 1 - i) / Double(fade) }
    }
    return buf
}

func wav(_ x: [Double]) -> Data {
    var d = Data()
    func u32(_ v: Int) { withUnsafeBytes(of: UInt32(v).littleEndian) { d.append(contentsOf: $0) } }
    func u16(_ v: Int) { withUnsafeBytes(of: UInt16(v).littleEndian) { d.append(contentsOf: $0) } }
    let bytes = x.count * 2
    d.append(contentsOf: "RIFF".utf8); u32(36 + bytes); d.append(contentsOf: "WAVEfmt ".utf8); u32(16); u16(1); u16(1)
    u32(Int(rate)); u32(Int(rate) * 2); u16(2); u16(16); d.append(contentsOf: "data".utf8); u32(bytes)
    for v in x { withUnsafeBytes(of: Int16(max(-1, min(1, v)) * 32_000).littleEndian) { d.append(contentsOf: $0) } }
    return d
}

guard CommandLine.arguments.count > 1 else { print("出力先のフォルダを指定してください"); exit(1) }
let out = URL(fileURLWithPath: CommandLine.arguments[1])
let jobs = Tone.allCases.flatMap { t in scenes.map { (t, $0) } }
let lock = NSLock()
var failed = 0
DispatchQueue.concurrentPerform(iterations: jobs.count) { i in
    let (tone, scene) = jobs[i], name = "mt_\(tone.rawValue)_\(scene.name)"
    let x = render(scene, tone)
    let temp = FileManager.default.temporaryDirectory.appendingPathComponent(name + ".wav")
    try! wav(x).write(to: temp)
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/afconvert")
    p.arguments = ["-f", "caff", "-d", "ima4", "-c", "1", temp.path, out.appendingPathComponent(name + ".caf").path]
    try! p.run(); p.waitUntilExit()
    try? FileManager.default.removeItem(at: temp)
    let rms = (x.reduce(0) { $0 + $1 * $1 } / Double(x.count)).squareRoot(), peak = x.map(abs).max() ?? 0
    // 鳴りはじめの強い0.3秒の大きさ（音色どうしの聞こえ方をそろえる目安）
    let loud = (x.prefix(Int(0.5 * rate)).reduce(0) { $0 + $1 * $1 } / (0.5 * rate)).squareRoot()
    lock.lock(); if p.terminationStatus != 0 || !rms.isFinite || peak < 0.1 { failed += 1 }
    print(String(format: "%@ 秒%.1f 最大%.2f 平均%.3f 出だし%.3f", name, scene.seconds, peak, rms, loud)); lock.unlock()
}
print("合計 \(jobs.count) 件・失敗 \(failed)")
exit(failed == 0 ? 0 : 1)
