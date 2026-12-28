// MyTime の音の一式を作る（音源は使わず、すべて計算で作る）。
//
// 使い方：
//   xcrun swiftc -O ios/tools/make-sound-library.swift -o /tmp/make-sounds && /tmp/make-sounds ios/MyTime/Sounds
//
// 決まり：場面ごとに、旋律も楽器の組み合わせも変える。音色は「楽団」の選び方で、同じ楽団の中でも場面で主役が替わる。
// 名前は mt_<音色>_<場面>.caf。場面と音色の一覧は Core の SoundLibrary.swift と同じにする。
// 通知の音は30秒まで。IMA4 で小さくする。

import Foundation

let rate = 44_100.0
struct Note { var at: Double; var midi: Double; var level: Double; var len: Double
    init(_ at: Double, _ midi: Double, _ level: Double = 0.8, _ len: Double = 0.45) { self.at = at; self.midi = midi; self.level = level; self.len = len } }
func hz(_ midi: Double) -> Double { 440 * pow(2, (midi - 69) / 12) }

struct Random { var s: UInt64 = 0x9E3779B97F4A7C15; mutating func next() -> Double { s ^= s << 13; s ^= s >> 7; s ^= s << 17; return Double(s % 2_000_001) / 1_000_000 - 1 } }

// MARK: 楽器

enum Voice: CaseIterable {
    // 打つ・はじく
    case celesta, vibes, tubular, marimba, kalimba, harp, guitar, koto, piano, ePiano, musicBox, pluck, drop, steel
    // 伸びる
    case strings, flute, clarinet, horn, bamboo, pad, choir, organ, trumpet, sax
    // 低音
    case bass, sub, timpani
    // 打楽器（高さは少しだけ効く）
    case shaker, block, triangle, clap, windBell, taiko, brush, handBell, hihat

    /// 1音を buf に足す
    func play(_ n: Note, gain: Double = 1, into buf: inout [Double], random: inout Random) {
        let f = hz(n.midi), start = Int(n.at * rate)
        func add(_ seconds: Double, _ body: (Double, Int) -> Double) {
            let count = min(Int(seconds * rate), buf.count - start)
            guard count > 0 else { return }
            for i in 0..<count {
                let tail = min(1, Double(count - i) / (0.02 * rate))     // 終わりのプツ音を防ぐ
                buf[start + i] += body(Double(i) / rate, i) * tail * n.level * gain
            }
        }
        func s(_ k: Double, _ t: Double) -> Double { f * k > 16_000 ? 0 : sin(2 * .pi * f * k * t) }
        /// 倍音ごとに減り方の違う、打つ楽器
        func struck(_ parts: [(k: Double, a: Double, d: Double)], _ seconds: Double, attack: Double = 0.002) {
            add(seconds) { t, _ in min(1, t / attack) * parts.reduce(0) { $0 + $1.a * exp(-$1.d * t) * s($1.k, t) } }
        }
        /// 息・弓で伸ばす楽器
        func blown(_ parts: [Double], attack: Double, release: Double, vibrato: Double, breath: Double) {
            var low = 0.0, r = random, phase = 0.0
            let total = n.len + release
            add(total) { t, _ in
                let depth = vibrato * min(1, max(0, (t - 0.18) / 0.25))
                phase += 2 * .pi * f * (1 + depth * sin(2 * .pi * 5.2 * t)) / rate
                var x = 0.0
                for (i, a) in parts.enumerated() where f * Double(i + 1) < 15_000 { x += a * sin(phase * Double(i + 1)) }
                low += 0.18 * (r.next() - low)
                let env = min(1, t / attack) * (t < n.len ? 1 : pow(max(0, 1 - (t - n.len) / release), 2))
                return (x + breath * low * (0.4 + exp(-18 * t))) * env
            }
            random = r
        }
        /// 弦をはじく（カープラス・ストロング）。soft は音のやわらかさ、hold は伸び
        func string(soft: Int, hold: Double, seconds: Double, buzz: Double = 0) {
            let period = max(2, Int((rate / f + 0.5).rounded()))   // 次の標本との平均で、周期が半標本ぶん縮む
            var line = (0..<period).map { _ in random.next() }
            for _ in 0..<soft { for i in 0..<period { line[i] = 0.5 * (line[i] + line[(i + 1) % period]) } }
            let peak = line.map(abs).max() ?? 1
            line = line.map { $0 / max(0.001, peak) * 0.75 }
            let keep = pow(0.001, 1 / (f * hold))
            let step = f * (Double(period) - 0.5) / rate            // 周期を整数にした音程のずれは、読む速さで直す
            var pos = 0.0, index = 0
            add(seconds) { t, _ in
                let a = line[index], b = line[(index + 1) % period]
                let v = a + (b - a) * pos
                pos += step
                while pos >= 1 { line[index] = keep * 0.5 * (line[index] + line[(index + 1) % period]); index = (index + 1) % period; pos -= 1 }
                return (buzz > 0 ? tanh(v * (1 + buzz * exp(-7 * t))) : v) * min(1, t / 0.0015)
            }
        }
        /// 雑音の打楽器
        func noise(_ seconds: Double, high: Double, decay: Double, attack: Double = 0.001) {
            var low = 0.0, r = random
            add(seconds) { t, _ in let x = r.next(); low += high * (x - low); return (x - low) * min(1, t / attack) * exp(-decay * t) }
            random = r
        }
        switch self {
        case .celesta: struck([(1, 0.8, 3.2), (2.0, 0.12, 5), (4.0, 0.22, 9), (8.1, 0.05, 22)], 1.8)
        case .vibes:   // 羽根が回って、音がゆれる
            add(2.4) { t, _ in min(1, t / 0.003) * (1 - 0.28 * (0.5 + 0.5 * sin(2 * .pi * 5.4 * t))) * (0.85 * exp(-1.9 * t) * s(1, t) + 0.18 * exp(-6 * t) * s(4, t) + 0.05 * exp(-14 * t) * s(10, t)) }
        case .tubular: struck([(0.5, 0.18, 1.0), (1, 0.55, 1.5), (1.19, 0.18, 2.4), (1.5, 0.24, 1.9), (2.0, 0.34, 2.2), (2.52, 0.14, 3.6), (3.01, 0.12, 4.5)], 3)
        case .marimba:
            var low = 0.0, r = random
            add(0.9) { t, _ in
                low += 0.25 * (r.next() - low)
                return min(1, t / 0.002) * (0.8 * exp(-6.5 * t) * s(1, t) + 0.2 * exp(-16 * t) * s(3.93, t) + 0.07 * exp(-38 * t) * s(9.2, t) + 0.35 * low * exp(-170 * t))
            }
            random = r
        case .kalimba: struck([(1, 0.85, 4.4), (2.0, 0.07, 7), (5.4, 0.18, 26), (8.9, 0.06, 45)], 1.3)
        case .harp: string(soft: 2, hold: 1.9, seconds: 2.0)
        case .guitar: string(soft: 5, hold: 1.5, seconds: 1.6)
        case .koto: string(soft: 0, hold: 1.2, seconds: 1.5, buzz: 1.6)
        case .piano:   // 弦のかたさで倍音がわずかに上へずれる。3本の弦のうなり
            add(2.2) { t, _ in
                var x = 0.0
                for k in 1...8 {
                    let q = Double(k), m = q * (1 + 0.00035 * q * q)
                    x += pow(0.56, q - 1) * exp(-(1.5 + 0.75 * q) * t) * (s(m, t) + 0.5 * s(m * 1.0009, t))
                }
                return 0.5 * x * min(1, t / 0.002)
            }
        case .ePiano:
            add(2.0) { t, _ in min(1, t / 0.004) * exp(-2.6 * t) * (0.72 * sin(2 * .pi * f * t + 1.1 * exp(-5 * t) * sin(2 * .pi * f * t)) + 0.1 * exp(-22 * t) * s(7, t)) }
        case .musicBox: struck([(1, 0.6, 3.4), (2.98, 0.2, 6), (6.2, 0.16, 11), (10.4, 0.06, 24)], 1.6, attack: 0.001)
        case .pluck:   // わずかにずらした2つの波を、すばやく閉じるふるいに通す
            var y1 = 0.0, y2 = 0.0
            add(1.0) { t, _ in
                var x = 0.0
                for d in [0.996, 1.004] { var k = 1.0; while k <= 14 && f * d * k < 14_000 { x += sin(2 * .pi * f * d * k * t) / k; k += 1 } }
                let g = 1 - exp(-2 * .pi * (600 + 5_600 * exp(-11 * t)) / rate)
                y1 += g * (x - y1); y2 += g * (y1 - y2)
                return 0.42 * y2 * min(1, t / 0.004) * exp(-4.6 * t)
            }
        case .drop:
            var phase = 0.0
            add(1.1) { t, _ in
                phase += 2 * .pi * f * (1 - 0.42 * exp(-46 * t)) / rate
                return min(1, t / 0.004) * (0.72 * exp(-6.2 * t) * sin(phase) + 0.16 * exp(-15 * t) * sin(2.02 * phase))
            }
        case .steel: struck([(1, 0.7, 3.6), (2.0, 0.42, 4.2), (3.0, 0.2, 6), (4.1, 0.12, 9), (5.2, 0.06, 14)], 1.4, attack: 0.006)
        case .strings:
            add(n.len + 0.5) { t, _ in
                var x = 0.0
                for d in [0.9958, 1, 1.0044] { for k in 1...9 { x += pow(0.62, Double(k - 1)) * s(Double(k) * d, t) } }
                let env = min(1, t / 0.14) * (t < n.len ? 1 : pow(max(0, 1 - (t - n.len) / 0.5), 2))
                return 0.14 * x * env
            }
        case .flute: blown([0.8, 0.22, 0.08, 0.03], attack: 0.045, release: 0.16, vibrato: 0.0045, breath: 0.22)
        case .clarinet: blown([0.72, 0.03, 0.34, 0.03, 0.16, 0.02, 0.07], attack: 0.035, release: 0.12, vibrato: 0.002, breath: 0.05)
        case .horn: blown([0.6, 0.44, 0.27, 0.15, 0.08, 0.04], attack: 0.06, release: 0.2, vibrato: 0.0015, breath: 0.03)
        case .bamboo: blown([0.8, 0.12, 0.2, 0.04], attack: 0.07, release: 0.22, vibrato: 0.009, breath: 0.6)
        case .pad:
            add(n.len + 0.7) { t, _ in
                let x = s(0.997, t) + s(1.003, t) + 0.4 * s(2.001, t) + 0.25 * s(0.5, t) + 0.14 * s(3.002, t)
                return 0.3 * x * min(1, t / 0.18) * (t < n.len ? 1 : pow(max(0, 1 - (t - n.len) / 0.7), 2))
            }
        case .choir:   // 4人の声を少しずつずらし、「あ」の口の形で倍音の強さを決める
            let tones: [(k: Double, a: Double)] = (1...16).compactMap { k in
                let h = f * Double(k); guard h < 6_000 else { return nil }
                func peak(_ c: Double, _ w: Double, _ g: Double) -> Double { g * exp(-pow((h - c) / w, 2)) }
                return (Double(k), (0.16 + peak(720, 330, 1) + peak(1_150, 300, 0.6) + peak(2_700, 500, 0.22)) / pow(Double(k), 0.7))
            }
            let singers: [(d: Double, v: Double, p: Double)] = [(0.9965, 5.1, 0), (0.9992, 5.6, 1.7), (1.0018, 4.8, 3.1), (1.0042, 5.9, 4.4)]
            add(n.len + 0.6) { t, _ in
                var x = 0.0
                for v in singers {
                    let phase = 2 * .pi * f * v.d * t - 0.004 * f / v.v * cos(2 * .pi * v.v * t + v.p) + v.p
                    for q in tones { x += q.a * sin(phase * q.k) }
                }
                return 0.16 * x * min(1, t / 0.11) * (t < n.len ? 1 : pow(max(0, 1 - (t - n.len) / 0.6), 2))
            }
        case .organ:
            let pipes: [(Double, Double)] = [(0.5, 0.35), (1, 0.8), (2, 0.5), (3, 0.24), (4, 0.26), (6, 0.1), (8, 0.1)]
            add(n.len + 0.18) { t, _ in
                let x = pipes.reduce(0.0) { $0 + $1.1 * s($1.0, t) }
                return 0.45 * x * min(1, t / 0.025) * (1 + 0.04 * sin(2 * .pi * 6 * t)) * (t < n.len ? 1 : max(0, 1 - (t - n.len) / 0.18))
            }
        case .trumpet, .sax:   // 吹き始めは丸く、すぐ明るくなる
            let bright = self == .trumpet; var r = random, low = 0.0, phase = 0.0
            let parts: [Double] = bright ? [0.5, 0.6, 0.62, 0.5, 0.36, 0.26, 0.18, 0.12, 0.08] : [0.75, 0.5, 0.42, 0.18, 0.26, 0.12, 0.1, 0.05]
            let attack = bright ? 0.03 : 0.045, release = 0.13
            add(n.len + release) { t, _ in
                let open = min(1, t / 0.09) * (0.75 + 0.25 * exp(-3 * t)), depth = 0.006 * min(1, max(0, (t - 0.2) / 0.25)), scoop = -0.018 * exp(-45 * t)
                phase += 2 * .pi * f * (1 + scoop + depth * sin(2 * .pi * 5.4 * t)) / rate
                var x = 0.0
                for (i, a) in parts.enumerated() where f * Double(i + 1) < 14_000 { x += a * pow(open, Double(i) * 0.55) * sin(phase * Double(i + 1)) }
                low += 0.25 * (r.next() - low)
                return 0.6 * (x + (bright ? 0.03 : 0.12) * low) * min(1, t / attack) * (t < n.len ? 1 : pow(max(0, 1 - (t - n.len) / release), 1.5))
            }
            random = r
        case .handBell: struck([(1, 0.75, 1.6), (2.0, 0.1, 3), (3.0, 0.34, 2.8), (4.1, 0.06, 6), (5.8, 0.05, 9)], 2.4, attack: 0.002)
        case .hihat: noise(0.09, high: 0.92, decay: 55)
        case .bass: string(soft: 9, hold: 0.9, seconds: 1.0)
        case .sub: add(0.6) { t, _ in min(1, t / 0.004) * exp(-5 * t) * (s(1, t) + 0.25 * s(2, t) + 0.1 * s(3, t)) }
        case .timpani: struck([(1, 0.8, 3.4), (1.5, 0.4, 5), (1.99, 0.24, 6), (2.44, 0.12, 8)], 1.2)
        case .shaker: noise(0.12, high: 0.75, decay: 42, attack: 0.012)
        case .brush: noise(0.25, high: 0.4, decay: 17, attack: 0.02)
        case .block: struck([(1, 0.8, 38), (2.6, 0.4, 60)], 0.2, attack: 0.001)
        case .triangle: struck([(1, 0.35, 3), (1.34, 0.3, 3.4), (1.79, 0.26, 4), (2.41, 0.2, 5)], 1.4, attack: 0.001)
        case .clap: for k in 0..<3 { var m = n; m.at += Double(k) * 0.011; m.level *= k == 2 ? 1 : 0.5; Voice.clapHit.play(m, gain: gain, into: &buf, random: &random) }
        case .windBell: struck([(1, 0.5, 1.7), (2.76, 0.3, 2.6), (5.4, 0.2, 5), (8.9, 0.07, 9)], 2.6, attack: 0.001)
        case .taiko:
            var phase = 0.0
            add(0.8) { t, _ in phase += 2 * .pi * f * (1 + 0.7 * exp(-30 * t)) / rate; return exp(-6 * t) * sin(phase) }
        case .clapHit: noise(0.16, high: 0.3, decay: 30)
        }
    }
    static let allCases: [Voice] = [.celesta, .vibes, .tubular, .marimba, .kalimba, .harp, .guitar, .koto, .piano, .ePiano, .musicBox, .pluck, .drop, .steel, .strings, .flute, .clarinet, .horn, .bamboo, .pad, .choir, .organ, .trumpet, .sax, .bass, .sub, .timpani, .shaker, .block, .triangle, .clap, .windBell, .taiko, .brush, .handBell, .hihat]
    case clapHit

    var isDrum: Bool { [.shaker, .block, .triangle, .clap, .windBell, .taiko, .brush, .hihat].contains(self) }

    /// 楽器どうしの大きさをそろえる倍率（1音を鳴らして測る）
    static let balance: [Voice: Double] = {
        var out: [Voice: Double] = [:]
        for v in allCases {
            var buf = [Double](repeating: 0, count: Int(0.6 * rate)), r = Random()
            let midi: Double = [.bass, .sub, .timpani, .taiko].contains(v) ? 45 : 79
            v.play(Note(0, midi, 1, 0.45), into: &buf, random: &r)
            let rms = (buf.prefix(Int(0.35 * rate)).reduce(0) { $0 + $1 * $1 } / (0.35 * rate)).squareRoot()
            out[v] = (v.isDrum ? 0.09 : 0.2) / max(0.001, rms)
        }
        return out
    }()
}

// MARK: 楽団（設定の「音色」）

enum Tone: String, CaseIterable {
    case glass, wood, harp, keys, synth, drop, choir, brass

    /// 主役になる4つの楽器。場面によって替わる
    var leads: [Voice] {
        switch self {
        case .glass: [.celesta, .vibes, .musicBox, .tubular]
        case .wood: [.marimba, .kalimba, .clarinet, .guitar]
        case .harp: [.harp, .flute, .horn, .strings]
        case .keys: [.ePiano, .guitar, .vibes, .piano]
        case .synth: [.pluck, .steel, .ePiano, .pad]
        case .drop: [.koto, .drop, .bamboo, .kalimba]
        case .choir: [.handBell, .choir, .organ, .piano]
        case .brass: [.trumpet, .sax, .vibes, .horn]
        }
    }
    var pad: Voice { switch self { case .glass, .harp: .strings; case .wood: .flute; case .keys, .synth: .pad; case .drop: .bamboo; case .choir: .choir; case .brass: .horn } }
    var bass: Voice { switch self { case .glass, .keys, .wood, .choir, .brass: .bass; case .harp: .timpani; case .synth: .sub; case .drop: .taiko } }
    var spark: Voice { switch self { case .glass: .triangle; case .wood: .musicBox; case .harp: .celesta; case .keys: .celesta; case .synth: .musicBox; case .drop: .windBell; case .choir: .celesta; case .brass: .vibes } }
    /// 軽い打楽器と、拍を打つ打楽器
    var light: Voice { switch self { case .glass: .triangle; case .wood, .drop: .shaker; case .harp: .triangle; case .keys: .brush; case .synth: .shaker; case .choir: .triangle; case .brass: .hihat } }
    var beat: Voice { switch self { case .glass, .wood, .drop: .block; case .harp: .timpani; case .keys: .block; case .synth, .brass: .clap; case .choir: .timpani } }

    var room: Double { switch self { case .glass: 0.26; case .wood: 0.17; case .harp: 0.30; case .keys: 0.17; case .synth: 0.2; case .drop: 0.32; case .choir: 0.38; case .brass: 0.16 } }
    /// 楽団ごとの高さ
    var shift: Double { switch self { case .glass: 0; case .wood: -5; case .harp: -2; case .keys: -5; case .synth: -3; case .drop: -2; case .choir: -5; case .brass: -4 } }
}

// MARK: 場面ごとの曲

enum Part { case lead(Int), pad, bass, spark, light, beat }
struct Scene { let name: String; var seconds: Double; var gain: Double; var parts: [(Part, [Note])] }
func line(_ midi: [Double], step: Double, from: Double = 0, level: Double = 0.8, len: Double = 0.3) -> [Note] { midi.enumerated().map { Note(from + Double($0.offset) * step, $0.element, level, len) } }
func chord(_ midi: [Double], at: Double = 0, level: Double = 0.4, len: Double = 0.8) -> [Note] { midi.map { Note(at, $0, level, len) } }
func hits(_ at: [Double], _ level: Double = 0.6, midi: Double = 84) -> [Note] { at.map { Note($0, midi, level) } }

/// 起床：弦の和音とゆっくりの分散和音から始まり、低音・もう1つの主役・打楽器が順に加わる
let wakeParts: [(Part, [Note])] = {
    let chords: [[Double]] = [[60, 67, 72, 76], [57, 64, 72, 76], [65, 69, 72, 77], [67, 71, 74, 79], [60, 67, 76, 79], [65, 72, 77, 81], [67, 74, 79, 83], [72, 76, 79, 84]]
    let song: [[Double]] = [[], [], [84, 81], [83, 86], [88, 86, 84], [89, 88, 84], [86, 88, 91], [91, 88, 84]]
    var arp: [Note] = [], pad: [Note] = [], bass: [Note] = [], tune: [Note] = [], light: [Note] = [], beat: [Note] = [], spark: [Note] = []
    var at = 0.0
    for (bar, c) in chords.enumerated() {
        let grow = 0.26 + 0.62 * Double(bar) / 7, step = bar < 4 ? 0.40 : 0.27
        let order = bar < 4 ? [0, 1, 2, 3, 2, 1] : [0, 2, 1, 3, 2, 3, 1, 3], long = Double(order.count) * step
        for (i, k) in order.enumerated() { arp.append(Note(at + Double(i) * step, c[k], grow * (i == 0 ? 1 : 0.75))) }
        pad += chord([c[0], c[2], c[3]], at: at, level: 0.22 + 0.2 * grow, len: long)
        if bar >= 2 { bass.append(Note(at, c[0] - 12, 0.7 * grow)); bass.append(Note(at + long / 2, c[0] - 12, 0.5 * grow)) }
        for (i, m) in song[bar].enumerated() { tune.append(Note(at + Double(i) * long / Double(song[bar].count), m, 0.9 * grow, long / Double(song[bar].count) * 0.8)) }
        if bar >= 4 { light += hits(stride(from: at, to: at + long, by: step).map { $0 }, 0.5 * grow) }
        if bar >= 5 { beat += hits([at + long / 4, at + long * 3 / 4], 0.7 * grow, midi: 72) }
        if bar >= 6 { spark.append(Note(at + long / 2, c[3] + 12, 0.45)) }
        at += long
    }
    return [(.lead(0), arp), (.pad, pad), (.bass, bass), (.lead(1), tune + line([84, 88, 91, 96], step: 0.11, from: at, level: 0.95)), (.light, light), (.beat, beat), (.spark, spark + [Note(at + 0.4, 96, 0.7)])]
}()

/// 呼びかけ（場面の短い動機）のあとに続く、主題と結び。
/// 主題は旋律・ハモり・和音・低音・拍を重ね、最後は和音をほどいて鈴で閉じる
enum Groove { case still, arp, walk, drive }
struct Theme {
    /// 主題の始まり（秒）と、1拍の長さ
    var at: Double, beat: Double, groove: Groove
    /// 2拍ごとの和音
    var chords: [[Double]]
    /// 旋律（拍・高さ・長さ）
    var tune: [(Double, Double, Double)]
    /// 旋律を受け持つ楽器と、伴奏の楽器
    var lead: Int, comp: Int
}

func compose(_ scene: Scene, _ t: Theme) -> Scene {
    var out = scene, tune: [Note] = [], under: [Note] = [], comp: [Note] = [], pad: [Note] = [], bass: [Note] = [], light: [Note] = [], beat: [Note] = [], spark: [Note] = []
    let end = t.at + Double(t.chords.count) * 2 * t.beat
    for (b, m, len) in t.tune {
        let at = t.at + b * t.beat, c = t.chords[min(t.chords.count - 1, Int(b / 2))]
        tune.append(Note(at, m, 0.8, len * t.beat * 0.92))
        // 旋律のすぐ下の和音の音で、寄りそう
        let below = c.flatMap { p in [p - 12, p, p + 12, p + 24] }.filter { $0 <= m - 3 }.max() ?? m - 12
        under.append(Note(at + 0.012, below, 0.4, len * t.beat * 0.9))
    }
    for (i, c) in t.chords.enumerated() {
        let at = t.at + Double(i) * 2 * t.beat, grow = 0.75 + 0.25 * Double(i) / Double(max(1, t.chords.count - 1))
        pad += chord(Array(c.prefix(3)), at: at, level: 0.26 * grow, len: 2 * t.beat * 0.95)
        let half = t.beat / 2
        switch t.groove {
        case .still: bass.append(Note(at, c[0] - 12, 0.4 * grow)); comp.append(Note(at + t.beat, c[1], 0.3)); comp.append(Note(at + t.beat + half, c[2], 0.26))
        case .arp:
            for (k, o) in [0, 1, 2, 1].enumerated() { comp.append(Note(at + Double(k) * half, c[o], (k == 0 ? 0.46 : 0.34) * grow)) }
            bass.append(Note(at, c[0] - 12, 0.6 * grow)); light += hits([at + t.beat], 0.32 * grow)
        case .walk:
            bass += [Note(at, c[0] - 12, 0.75 * grow), Note(at + t.beat, c[2] - 12, 0.62 * grow)]
            comp += chord([c[1], c[2]], at: at + half, level: 0.36 * grow, len: half * 0.6) + chord([c[1], c[2]], at: at + half * 3, level: 0.36 * grow, len: half * 0.6)
            light += hits([at, at + half, at + t.beat, at + half * 3], 0.36 * grow); beat += hits([at + t.beat], 0.5 * grow, midi: 76)
        case .drive:
            bass += (0..<4).map { Note(at + Double($0) * half, c[0] - 12 + ($0 == 3 ? 7 : 0), 0.78 * grow) }
            comp += (0..<4).map { Note(at + Double($0) * half, c[[0, 2, 1, 2][$0]], 0.42 * grow) }
            light += hits((0..<8).map { at + Double($0) * half / 2 }, 0.3 * grow); beat += hits([at + half, at + half * 3], 0.62 * grow, midi: 74)
        }
    }
    // 結び：最後の和音を下からほどく
    let last = t.chords[t.chords.count - 1], roll = [last[0], last[1], last[2], last[0] + 12, last[1] + 12]
    comp += roll.enumerated().map { Note(end + Double($0.offset) * 0.055, $0.element, 0.5) }
    pad += chord(Array(last.prefix(3)), at: end, level: 0.32, len: 1.1); bass.append(Note(end, last[0] - 12, 0.7))
    tune.append(Note(end + 0.2, last[0] + 24, 0.7, 0.9)); spark += [Note(end + 0.36, last[2] + 24, 0.34), Note(end + 0.5, last[0] + 36, 0.28)]
    if t.groove == .still { spark.removeLast() }
    out.parts += [(.lead(t.lead), tune), (.lead(t.comp), comp), (.lead(t.lead == 1 ? 2 : 1), under), (.pad, pad), (.bass, bass), (.light, light), (.beat, beat), (.spark, spark)]
    out.seconds = end + 2.1
    return out
}

let C: [Double] = [60, 64, 67], Dm: [Double] = [62, 65, 69], Em: [Double] = [64, 67, 71], F: [Double] = [65, 69, 72], G: [Double] = [55, 59, 62], Am: [Double] = [57, 60, 64]
let Csus: [Double] = [60, 65, 67], Fmaj: [Double] = [53, 60, 64], G7: [Double] = [55, 62, 65], Bb: [Double] = [58, 62, 65], E7: [Double] = [52, 59, 62], D7: [Double] = [62, 66, 69]

/// 場面ごとの主題。旋律も拍子の速さも、すべて別
let themes: [String: Theme] = [
    "event": Theme(at: 1.0, beat: 0.42, groove: .arp, chords: [C, Am, F, G], tune: [(0, 79, 1), (1, 76, 0.5), (1.5, 79, 0.5), (2, 84, 1.5), (3.5, 83, 0.5), (4, 81, 1), (5, 84, 1), (6, 83, 1.8)], lead: 1, comp: 0),
    "start": Theme(at: 1.2, beat: 0.36, groove: .walk, chords: [C, F, G, C], tune: [(0, 79, 0.5), (0.5, 79, 0.5), (1, 84, 1), (2, 86, 0.5), (2.5, 84, 0.5), (3, 81, 1), (4, 83, 0.5), (4.5, 86, 0.5), (5, 91, 1), (6, 88, 2)], lead: 0, comp: 3),
    "class": Theme(at: 2.1, beat: 0.46, groove: .arp, chords: [F, C, Dm, G], tune: [(0, 77, 1), (1, 81, 1), (2, 79, 1), (3, 76, 1), (4, 74, 0.5), (4.5, 77, 0.5), (5, 81, 1), (6, 79, 2)], lead: 1, comp: 0),
    "shift": Theme(at: 1.3, beat: 0.34, groove: .walk, chords: [C, Bb, F, C], tune: [(0, 84, 0.5), (1, 82, 0.5), (1.5, 79, 0.5), (2, 82, 1), (3.5, 77, 0.5), (4, 81, 0.5), (4.5, 84, 0.5), (5, 86, 1), (6, 88, 1.6)], lead: 1, comp: 2),
    "leavesoon": Theme(at: 1.2, beat: 0.40, groove: .walk, chords: [Dm, G7, C, C], tune: [(0, 81, 0.5), (0.5, 77, 0.5), (1, 81, 1), (2, 83, 0.5), (2.5, 79, 0.5), (3, 83, 1), (4, 84, 1), (5, 79, 1), (6, 76, 1.6)], lead: 2, comp: 0),
    "leave": Theme(at: 2.5, beat: 0.31, groove: .drive, chords: [C, G, Am, F, C, G], tune: [(0, 84, 1), (1, 88, 0.5), (1.5, 86, 0.5), (2, 83, 1.5), (3.5, 79, 0.5), (4, 84, 1), (5, 88, 1), (6, 89, 1), (7, 88, 0.5), (7.5, 86, 0.5), (8, 88, 1.5), (9.5, 84, 0.5), (10, 86, 1.8)], lead: 1, comp: 0),
    "task": Theme(at: 0.95, beat: 0.37, groove: .arp, chords: [F, G, C], tune: [(0, 81, 0.5), (0.5, 84, 0.5), (1, 88, 1), (2, 86, 0.5), (2.5, 83, 0.5), (3, 79, 1), (4, 84, 1.8)], lead: 0, comp: 3),
    "missing": Theme(at: 1.3, beat: 0.36, groove: .walk, chords: [Am, E7, Am, F], tune: [(0, 81, 0.5), (0.5, 80, 0.5), (1, 81, 1), (2, 83, 0.5), (2.5, 80, 0.5), (3, 76, 1), (4, 84, 0.5), (4.5, 83, 0.5), (5, 81, 1), (6, 84, 1.6)], lead: 2, comp: 0),
    "check": Theme(at: 0.75, beat: 0.34, groove: .arp, chords: [C, F], tune: [(0, 88, 0.5), (0.5, 84, 0.5), (1, 86, 1), (2, 84, 0.5), (2.5, 81, 0.5), (3, 84, 1)], lead: 0, comp: 1),
    "due": Theme(at: 1.75, beat: 0.33, groove: .drive, chords: [Am, F, Dm, E7], tune: [(0, 81, 0.5), (0.5, 84, 0.5), (1, 88, 1), (2, 89, 0.5), (2.5, 88, 0.5), (3, 84, 1), (4, 86, 0.5), (4.5, 84, 0.5), (5, 81, 1), (6, 83, 0.5), (6.5, 80, 0.5), (7, 83, 1)], lead: 3, comp: 0),
    "quiz": Theme(at: 1.5, beat: 0.35, groove: .walk, chords: [C, D7, G7, C], tune: [(0, 76, 0.5), (0.5, 79, 0.5), (1, 84, 0.5), (1.5, 79, 0.5), (2, 78, 0.5), (2.5, 81, 0.5), (3, 86, 1), (4, 83, 0.5), (4.5, 86, 0.5), (5, 89, 1), (6, 88, 1.6)], lead: 0, comp: 2),
    "hurry": Theme(at: 2.55, beat: 0.28, groove: .drive, chords: [Am, G, F, G, Am], tune: [(0, 88, 0.5), (0.5, 88, 0.5), (1, 84, 1), (2, 86, 0.5), (2.5, 86, 0.5), (3, 83, 1), (4, 84, 0.5), (4.5, 86, 0.5), (5, 88, 1), (6, 91, 0.5), (6.5, 88, 0.5), (7, 86, 1), (8, 88, 1.8)], lead: 1, comp: 0),
    "bring": Theme(at: 1.05, beat: 0.36, groove: .walk, chords: [F, C, G, C], tune: [(0, 84, 0.5), (0.5, 81, 0.5), (1, 77, 1), (2, 79, 0.5), (2.5, 84, 0.5), (3, 88, 1), (4, 86, 0.5), (4.5, 83, 0.5), (5, 86, 1), (6, 84, 1.6)], lead: 1, comp: 3),
    "night": Theme(at: 3.1, beat: 0.66, groove: .still, chords: [Fmaj, C, Dm, C], tune: [(0, 76, 1.5), (1.5, 77, 0.5), (2, 79, 2), (4, 77, 1), (5, 74, 1), (6, 72, 2)], lead: 1, comp: 0),
    "meal": Theme(at: 1.7, beat: 0.38, groove: .walk, chords: [C, Am, Dm, G7], tune: [(0, 84, 0.5), (0.5, 79, 0.5), (1, 76, 0.5), (1.5, 79, 0.5), (2, 81, 1), (3, 84, 1), (4, 82, 0.5), (4.5, 81, 0.5), (5, 77, 1), (6, 79, 1.6)], lead: 3, comp: 2),
    "medicine": Theme(at: 1.25, beat: 0.46, groove: .still, chords: [G, C], tune: [(0, 83, 1), (1, 86, 1), (2, 88, 1.8)], lead: 1, comp: 0),
    "cleaning": Theme(at: 1.2, beat: 0.32, groove: .walk, chords: [G, C, D7, G], tune: [(0, 86, 0.5), (0.5, 83, 0.5), (1, 86, 0.5), (1.5, 91, 0.5), (2, 88, 1), (3, 84, 0.5), (3.5, 88, 0.5), (4, 90, 0.5), (4.5, 86, 0.5), (5, 81, 1), (6, 83, 1.6)], lead: 1, comp: 0),
    "rest": Theme(at: 1.5, beat: 0.58, groove: .still, chords: [Fmaj, C, Fmaj, C], tune: [(0, 81, 1.5), (1.5, 79, 0.5), (2, 76, 2), (4, 77, 1), (5, 81, 1), (6, 79, 2)], lead: 1, comp: 0),
    "restend": Theme(at: 1.4, beat: 0.42, groove: .arp, chords: [Am, F, G, C], tune: [(0, 76, 1), (1, 81, 1), (2, 81, 0.5), (2.5, 84, 0.5), (3, 86, 1), (4, 83, 0.5), (4.5, 86, 0.5), (5, 88, 1), (6, 91, 1.8)], lead: 0, comp: 3),
    "study": Theme(at: 1.5, beat: 0.40, groove: .arp, chords: [Em, F, G, Am], tune: [(0, 79, 0.5), (0.5, 83, 0.5), (1, 88, 1), (2, 84, 0.5), (2.5, 81, 0.5), (3, 77, 1), (4, 79, 0.5), (4.5, 83, 0.5), (5, 86, 1), (6, 84, 1.8)], lead: 3, comp: 0),
    "workout": Theme(at: 1.25, beat: 0.26, groove: .drive, chords: [Am, F, C, G, Am, F, G], tune: [(0, 81, 0.5), (1, 81, 0.5), (1.5, 84, 0.5), (2, 88, 1), (3, 86, 0.5), (3.5, 84, 0.5), (4, 79, 0.5), (5, 79, 0.5), (5.5, 84, 0.5), (6, 86, 1.5), (8, 88, 0.5), (9, 88, 0.5), (9.5, 91, 0.5), (10, 93, 1), (11, 91, 0.5), (11.5, 88, 0.5), (12, 86, 1), (13, 91, 1)], lead: 1, comp: 0),
    "bath": Theme(at: 1.7, beat: 0.56, groove: .still, chords: [C, Em, F, C], tune: [(0, 84, 1), (1, 83, 0.5), (1.5, 79, 0.5), (2, 76, 1), (3, 79, 1), (4, 81, 1.5), (5.5, 77, 0.5), (6, 76, 2)], lead: 1, comp: 0),
    "outing": Theme(at: 1.55, beat: 0.35, groove: .walk, chords: [C, F, G, Am, F, G], tune: [(0, 79, 0.5), (0.5, 84, 0.5), (1, 88, 1), (2, 86, 0.5), (2.5, 84, 0.5), (3, 81, 1), (4, 83, 0.5), (4.5, 86, 0.5), (5, 91, 1), (6, 88, 1.5), (7.5, 84, 0.5), (8, 86, 1), (9, 89, 1), (10, 91, 1.8)], lead: 1, comp: 0),
]

let motifs: [Scene] = [
    // 予定と出発
    Scene(name: "event", seconds: 2.2, gain: 0.74, parts: [(.lead(0), line([76, 79], step: 0.15)), (.lead(1), [Note(0.3, 84, 0.85, 0.6)]), (.pad, chord([60, 67], at: 0.28, level: 0.3))]),
    Scene(name: "start", seconds: 2.8, gain: 0.82, parts: [(.lead(3), line([72, 76, 79], step: 0.11) + [Note(0.36, 84, 0.85, 0.8)]), (.pad, chord([60, 64, 67], at: 0.34, level: 0.42, len: 1.0)), (.bass, [Note(0.36, 48, 0.8)]), (.spark, [Note(0.5, 91, 0.45)])]),
    // 授業：学校の鐘に、低い弦と小さな鈴
    Scene(name: "class", seconds: 4.0, gain: 0.8, parts: [(.lead(3), line([76, 72, 74, 67], step: 0.46, len: 0.44)), (.pad, chord([60, 67], at: 0, level: 0.26, len: 0.9) + chord([55, 62], at: 0.92, level: 0.3, len: 1.2)), (.spark, [Note(1.38, 91, 0.4)])]),
    // 勤務：歩く低音と拍、明るい呼びかけ
    Scene(name: "shift", seconds: 2.6, gain: 0.8, parts: [(.bass, line([48, 55, 48, 55], step: 0.21, level: 0.85)), (.light, hits([0, 0.21, 0.42, 0.63], 0.55)), (.beat, hits([0.21, 0.63], 0.7, midi: 76)), (.lead(1), [Note(0.42, 74, 0.8, 0.2), Note(0.63, 79, 0.9, 0.5)]), (.lead(0), [Note(0.84, 84, 0.85), Note(0.84, 76, 0.45)])]),
    Scene(name: "leavesoon", seconds: 2.4, gain: 0.78, parts: [(.lead(2), [Note(0, 74, 0.8, 0.14), Note(0.17, 79, 0.85, 0.3)]), (.lead(0), [Note(0.56, 74), Note(0.72, 81)]), (.beat, hits([0, 0.56], 0.6, midi: 79)), (.bass, [Note(0.72, 50, 0.6)])]),
    // 出発：駆け上がりを2回、2つの楽器で掛け合う
    Scene(name: "leave", seconds: 3.6, gain: 0.9, parts: [(.lead(0), line([79, 84, 86, 91], step: 0.13)), (.lead(1), line([79, 84, 86, 91], step: 0.13, from: 0.76, level: 0.9, len: 0.13)), (.bass, [Note(0, 48, 0.8), Note(0.76, 53, 0.8), Note(1.52, 48, 0.9)]), (.light, hits((0..<12).map { Double($0) * 0.13 }, 0.45)), (.beat, hits([0.39, 1.15], 0.7, midi: 74)), (.lead(3), chord([79, 84, 88], at: 1.52, level: 0.6, len: 0.9)), (.pad, chord([60, 67], at: 1.5, level: 0.4, len: 1.1))]),
    // タスク
    Scene(name: "task", seconds: 2.2, gain: 0.78, parts: [(.lead(1), [Note(0, 72, 0.8, 0.14), Note(0.17, 79, 0.85, 0.24)]), (.lead(0), [Note(0.42, 81, 0.8), Note(0.42, 88, 0.35)]), (.beat, hits([0.17], 0.6, midi: 84)), (.bass, [Note(0.42, 53, 0.55)])]),
    Scene(name: "missing", seconds: 2.5, gain: 0.82, parts: [(.lead(2), [Note(0, 79, 0.8, 0.13), Note(0.16, 78, 0.8, 0.13), Note(0.32, 79, 0.8, 0.2)]), (.lead(0), [Note(0.64, 85, 0.85), Note(0.64, 79, 0.4)]), (.beat, hits([0.32, 0.48, 0.64], 0.65, midi: 72))]),
    Scene(name: "check", seconds: 1.8, gain: 0.74, parts: [(.beat, hits([0, 0.12], 0.75, midi: 86)), (.lead(1), [Note(0.26, 88, 0.8, 0.3)]), (.spark, [Note(0.26, 95, 0.4)])]),
    Scene(name: "due", seconds: 3.0, gain: 0.88, parts: [(.lead(3), line([81, 77, 81, 77], step: 0.18, len: 0.15)), (.bass, [Note(0, 45, 0.8), Note(0.36, 45, 0.8), Note(0.84, 40, 1)]), (.beat, hits([0, 0.18, 0.36, 0.54], 0.6, midi: 74)), (.lead(1), [Note(0.84, 76, 0.9, 0.7)]), (.pad, chord([57, 64], at: 0.84, level: 0.45, len: 0.9))]),
    Scene(name: "quiz", seconds: 2.6, gain: 0.78, parts: [(.lead(2), [Note(0, 88, 0.8, 0.16), Note(0.2, 84, 0.8, 0.24)]), (.lead(0), [Note(0.62, 88), Note(0.82, 84)]), (.light, hits([0, 0.2, 0.41, 0.62, 0.82], 0.5)), (.spark, [Note(1.03, 96, 0.5)])]),
    // 朝と夜
    Scene(name: "wake", seconds: 23, gain: 0.95, parts: wakeParts),
    Scene(name: "wakecheck", seconds: 7.5, gain: 0.95, parts: [
        (.lead(0), [0, 2].flatMap { k in line([76, 79, 84, 88], step: 0.14, from: Double(k) * 1.55, level: 0.6 + 0.12 * Double(k)) + [Note(Double(k) * 1.55 + 0.62, 91, 0.7 + 0.1 * Double(k))] }),
        (.lead(1), [1, 3].flatMap { k in line([76, 79, 84, 88], step: 0.14, from: Double(k) * 1.55, level: 0.6 + 0.12 * Double(k), len: 0.13) + [Note(Double(k) * 1.55 + 0.62, 91, 0.7 + 0.1 * Double(k), 0.6)] }),
        (.bass, (0..<4).map { Note(Double($0) * 1.55, 48, 0.6 + 0.1 * Double($0)) }), (.beat, (1..<4).flatMap { k in hits([Double(k) * 1.55 + 0.28, Double(k) * 1.55 + 0.62], 0.7, midi: 76) }), (.light, (2..<4).flatMap { k in hits((0..<8).map { Double(k) * 1.55 + Double($0) * 0.14 }, 0.5) })]),
    Scene(name: "hurry", seconds: 3.2, gain: 0.92, parts: [(.lead(0), line([84, 86, 84], step: 0.1, level: 0.75) + line([84, 86, 84], step: 0.1, from: 1.24, level: 0.95)), (.lead(1), line([79, 81, 79], step: 0.1, from: 0.62, level: 0.9, len: 0.1)), (.bass, [Note(0, 45, 0.8), Note(0.62, 45, 0.9), Note(1.24, 45, 1), Note(1.9, 52, 1)]), (.beat, hits([0, 0.31, 0.62, 0.93, 1.24, 1.55, 1.9], 0.75, midi: 79)), (.lead(3), [Note(1.9, 91, 0.95, 0.5), Note(1.9, 84, 0.6, 0.5)])]),
    Scene(name: "bring", seconds: 2.4, gain: 0.8, parts: [(.lead(1), [Note(0, 79, 0.8, 0.12), Note(0.14, 84, 0.8, 0.14)]), (.lead(0), [Note(0.34, 81), Note(0.48, 86)]), (.beat, hits([0, 0.34], 0.7, midi: 70)), (.light, hits([0.14, 0.48, 0.6], 0.55))]),
    Scene(name: "night", seconds: 4.4, gain: 0.64, parts: [(.lead(2), line([84, 79, 76], step: 0.42, level: 0.62, len: 0.4)), (.lead(0), [Note(1.26, 72, 0.7), Note(1.68, 67, 0.55)]), (.pad, chord([60, 64], at: 0, level: 0.3, len: 1.2) + chord([53, 60], at: 1.26, level: 0.36, len: 1.6)), (.spark, [Note(1.68, 88, 0.22)])]),
    // 生活
    Scene(name: "meal", seconds: 3.0, gain: 0.76, parts: [(.lead(3), [Note(0, 72, 0.8, 0.18), Note(0.2, 76, 0.8, 0.18), Note(0.4, 79, 0.8, 0.26)]), (.lead(0), [Note(0.72, 76, 0.65), Note(0.92, 84)]), (.bass, [Note(0, 48, 0.7), Note(0.4, 55, 0.6), Note(0.92, 48, 0.7)]), (.light, hits([0.2, 0.6, 0.72], 0.5)), (.spark, [Note(1.06, 91, 0.35)])]),
    Scene(name: "medicine", seconds: 2.3, gain: 0.72, parts: [(.lead(1), [Note(0, 86, 0.75, 0.17), Note(0.2, 88, 0.75, 0.3)]), (.lead(0), [Note(0.44, 86, 0.7), Note(0.44, 79, 0.5)]), (.pad, chord([67, 74], at: 0.2, level: 0.26, len: 0.7))]),
    Scene(name: "cleaning", seconds: 2.4, gain: 0.76, parts: [(.lead(0), line([79, 81, 84, 86, 88, 91], step: 0.075)), (.light, hits([0, 0.15, 0.3, 0.45, 0.6, 0.75], 0.65)), (.spark, [Note(0.55, 96, 0.6), Note(0.75, 100, 0.4)]), (.lead(1), [Note(0.55, 88, 0.6, 0.4)])]),
    // 休憩：息をつくような2音ずつ
    Scene(name: "rest", seconds: 2, gain: 0.64, parts: [(.lead(0), [Note(0, 79, 0.6), Note(0.34, 84, 0.6), Note(0.8, 77, 0.5), Note(1.14, 81, 0.5)]), (.pad, chord([53, 60, 64], at: 0, level: 0.3, len: 1.4))]),
    // 休憩の終わり：少しずつ目が覚めるように上がる
    Scene(name: "restend", seconds: 2, gain: 0.74, parts: [(.lead(0), [Note(0, 72, 0.5), Note(0.28, 76, 0.6), Note(0.5, 79, 0.7), Note(0.68, 84, 0.8)]), (.lead(2), [Note(0.68, 76, 0.5, 0.5)]), (.light, hits([0.9, 1.1], 0.4))]),
    // 勉強：時計の刻みと、ひらめき
    Scene(name: "study", seconds: 2, gain: 0.74, parts: [(.beat, hits([0, 0.25, 0.5, 0.75], 0.5, midi: 88)), (.lead(3), line([76, 83, 81, 88], step: 0.25, level: 0.7, len: 0.2)), (.spark, [Note(1.0, 95, 0.45)])]),
    // 運動：手拍子と足ぶみ
    Scene(name: "workout", seconds: 2, gain: 0.9, parts: [(.bass, line([45, 45, 48, 52], step: 0.26, level: 0.95)), (.beat, hits([0.26, 0.39, 0.78, 1.04], 0.85, midi: 74)), (.lead(3), [Note(0.52, 81, 0.9, 0.12), Note(0.65, 81, 0.9, 0.12), Note(0.78, 88, 1, 0.3)]), (.light, hits((0..<9).map { Double($0) * 0.13 }, 0.45))]),
    // お風呂：しずくが落ちて広がる
    Scene(name: "bath", seconds: 2, gain: 0.68, parts: [(.lead(0), [Note(0, 91, 0.6), Note(0.2, 88, 0.55), Note(0.36, 84, 0.5), Note(0.74, 79, 0.55), Note(0.98, 76, 0.5)]), (.spark, [Note(0.1, 96, 0.25), Note(0.86, 91, 0.22)]), (.pad, chord([60, 67], at: 0.2, level: 0.28, len: 1.2))]),
    // おでかけ：汽笛のような和音と、歩き出し
    Scene(name: "outing", seconds: 2, gain: 0.82, parts: [(.lead(3), chord([72, 76, 79], at: 0, level: 0.6, len: 0.16) + chord([72, 77, 81], at: 0.24, level: 0.7, len: 0.5)), (.bass, line([48, 55, 53, 55], step: 0.24, from: 0.5, level: 0.7)), (.light, hits([0.5, 0.62, 0.74, 0.98, 1.1, 1.22], 0.45)), (.lead(0), line([79, 81, 83], step: 0.12, from: 1.15, level: 0.7))]),
    // 操作
    Scene(name: "fxbegin", seconds: 1.0, gain: 0.5, parts: [(.lead(0), [Note(0, 76)]), (.lead(1), [Note(0.09, 83, 0.8, 0.2)]), (.bass, [Note(0, 52, 0.5)])]),
    Scene(name: "fxdone", seconds: 1.4, gain: 0.56, parts: [(.lead(0), line([79, 84], step: 0.075)), (.lead(3), [Note(0.15, 88, 0.8, 0.3)]), (.spark, [Note(0.2, 96, 0.35)])]),
    Scene(name: "fxall", seconds: 3.0, gain: 0.68, parts: [(.lead(0), line([72, 76, 79, 84, 88, 91], step: 0.085)), (.lead(1), [Note(0.62, 96, 0.7, 0.8), Note(0.62, 88, 0.5, 0.8)]), (.pad, chord([60, 67, 76], at: 0.6, level: 0.45, len: 1.0)), (.bass, [Note(0.62, 48, 0.8)]), (.light, hits([0, 0.17, 0.34, 0.51, 0.62], 0.5)), (.spark, line([96, 100, 103], step: 0.1, from: 0.8, level: 0.4))]),
    Scene(name: "fxstep", seconds: 0.8, gain: 0.46, parts: [(.beat, hits([0], 0.8, midi: 80)), (.lead(1), [Note(0.05, 88, 0.7, 0.12)])]),
    Scene(name: "fxon", seconds: 0.55, gain: 0.4, parts: [(.lead(2), [Note(0, 88, 0.8, 0.1)]), (.beat, hits([0], 0.5, midi: 91))]),
    Scene(name: "fxoff", seconds: 0.5, gain: 0.34, parts: [(.lead(0), [Note(0, 76)])]),
    Scene(name: "fxsave", seconds: 1.0, gain: 0.44, parts: [(.lead(3), [Note(0, 81, 0.8, 0.12)]), (.lead(0), [Note(0.1, 88, 0.8)])]),
    Scene(name: "fxundo", seconds: 0.9, gain: 0.42, parts: [(.lead(1), [Note(0, 86, 0.8, 0.09)]), (.lead(0), [Note(0.1, 79)]), (.light, hits([0.05], 0.7))]),
    Scene(name: "fxlock", seconds: 1.3, gain: 0.6, parts: [(.beat, hits([0, 0.08], 0.85, midi: 67)), (.lead(0), [Note(0.12, 72), Note(0.2, 67)]), (.bass, [Note(0.28, 48, 1)])]),
    Scene(name: "fxunlock", seconds: 1.6, gain: 0.6, parts: [(.beat, hits([0], 0.8, midi: 74)), (.lead(1), [Note(0.08, 67, 0.8, 0.1), Note(0.18, 72, 0.8, 0.14)]), (.lead(0), [Note(0.3, 79, 0.9)]), (.pad, chord([60, 67], at: 0.28, level: 0.35, len: 0.5))]),
    Scene(name: "fxerror", seconds: 0.9, gain: 0.46, parts: [(.lead(2), [Note(0, 68, 0.8, 0.1), Note(0.13, 67, 0.8, 0.2)]), (.bass, [Note(0.13, 43, 0.7)])]),
]

let scenes: [Scene] = motifs.map { s in themes[s.name].map { compose(s, $0) } ?? s }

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
    for (part, notes) in scene.parts {
        let voice: Voice, shift: Double
        switch part {
        case .lead(let k): voice = tone.leads[k]; shift = tone.shift
        case .pad: voice = tone.pad; shift = tone.shift
        case .bass: voice = tone.bass; shift = tone.shift
        case .spark: voice = tone.spark; shift = tone.shift
        case .light: voice = tone.light; shift = 0
        case .beat: voice = tone.beat; shift = tone.beat == .timpani ? -24 : 0
        }
        for n in notes {
            var m = n
            m.midi += shift
            // 笛と弦は高すぎるときつく、ホルンと管はさらに低いところがきれいに鳴る
            switch voice {
            case .choir, .trumpet, .sax: while m.midi > 83 { m.midi -= 12 }
            case .horn, .clarinet: while m.midi > 81 { m.midi -= 12 }
            case .strings, .bamboo, .pad, .guitar: while m.midi > 86 { m.midi -= 12 }
            case .bass, .sub, .timpani, .taiko: while m.midi > 57 { m.midi -= 12 }
            default: break
            }
            voice.play(m, gain: Voice.balance[voice] ?? 1, into: &buf, random: &random)
        }
    }
    buf = reverb(buf, mix: tone.room)
    var mean = 0.0                                   // 直流を除く
    for i in buf.indices { mean += 0.002 * (buf[i] - mean); buf[i] -= mean }
    let peak = buf.reduce(0) { max($0, abs($1)) }
    // 鳴っている所の大きさが音どうしでそろうように、軽くつぶす
    let loud = (buf.prefix(Int(0.8 * rate)).reduce(0) { $0 + $1 * $1 } / (0.8 * rate)).squareRoot() / max(0.001, peak)
    let drive = min(3, max(1.1, 0.34 / max(0.05, loud)))
    let fade = min(buf.count, Int(0.12 * rate))
    for i in buf.indices {
        buf[i] = tanh(buf[i] / max(0.001, peak) * drive) / tanh(drive) * scene.gain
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
