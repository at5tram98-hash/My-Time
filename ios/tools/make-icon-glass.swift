// My Time のアプリアイコン（Liquid Glass 風：すりガラスの時計と、つやのある進み具合の輪）
// ライト・ダーク・色合いの3枚を描いて PNG にする
//   swift tools/make-icon-glass.swift <出力フォルダ>
import AppKit
import CoreGraphics

let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."
let S: CGFloat = 1024
let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255, blue: CGFloat(hex & 0xff) / 255, alpha: a)
}
func gradient(_ cs: [CGColor], _ locs: [CGFloat]? = nil) -> CGGradient {
    CGGradient(colorsSpace: sRGB, colors: cs as CFArray, locations: locs)!
}
let all: CGGradientDrawingOptions = [.drawsBeforeStartLocation, .drawsAfterEndLocation]

enum Style { case light, dark, tinted }

func draw(_ style: Style, to file: String) {
    let g = CGContext(data: nil, width: Int(S), height: Int(S), bitsPerComponent: 8, bytesPerRow: 0, space: sRGB,
                      bitmapInfo: style == .light ? CGImageAlphaInfo.noneSkipLast.rawValue : CGImageAlphaInfo.premultipliedLast.rawValue)!
    g.translateBy(x: 0, y: S); g.scaleBy(x: 1, y: -1) // 上を y=0 に

    // 背景：あたたかい橙から赤へ。左上に光、右下に桃色の照り返し
    let background: (CGContext) -> Void = { g in
        switch style {
        case .light:
            g.drawLinearGradient(gradient([rgb(0xFFB340), rgb(0xFF6A3D), rgb(0xF2234F)], [0, 0.5, 1]), start: .zero, end: CGPoint(x: S, y: S), options: all)
            g.drawRadialGradient(gradient([rgb(0xFFFFFF, 0.42), rgb(0xFFFFFF, 0)]), startCenter: CGPoint(x: 170, y: 110), startRadius: 0,
                                 endCenter: CGPoint(x: 170, y: 110), endRadius: 640, options: [])
            g.drawRadialGradient(gradient([rgb(0xFF5FA2, 0.55), rgb(0xFF5FA2, 0)]), startCenter: CGPoint(x: 940, y: 960), startRadius: 0,
                                 endCenter: CGPoint(x: 940, y: 960), endRadius: 520, options: [])
        case .dark:
            g.drawLinearGradient(gradient([rgb(0x2A1D1F), rgb(0x0C0909)]), start: .zero, end: CGPoint(x: 0, y: S), options: all)
            g.drawRadialGradient(gradient([rgb(0xFF5A36, 0.40), rgb(0xFF5A36, 0)]), startCenter: CGPoint(x: 512, y: 540), startRadius: 0,
                                 endCenter: CGPoint(x: 512, y: 540), endRadius: 560, options: [])
        case .tinted:
            g.setFillColor(rgb(0x000000)); g.fill(CGRect(x: 0, y: 0, width: S, height: S))
        }
    }
    background(g)

    let c = CGPoint(x: 512, y: 512), r: CGFloat = 352
    let disc = CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)

    // 浮いた影
    if style != .tinted {
        g.saveGState()
        g.setShadow(offset: CGSize(width: 0, height: 30), blur: 70, color: style == .light ? rgb(0x8A1020, 0.45) : rgb(0x000000, 0.75))
        g.setFillColor(rgb(0xFFFFFF, 0.2)); g.fillEllipse(in: disc)
        g.restoreGState()
    }

    // すりガラスの文字盤：背景の色がうっすら透け、白く曇る
    g.saveGState()
    g.addEllipse(in: disc); g.clip()
    background(g)
    let frost: [CGColor] = switch style {
    case .light: [rgb(0xFFFFFF, 0.86), rgb(0xFFF4EE, 0.74), rgb(0xFFE2DA, 0.66)]
    case .dark: [rgb(0x5A4446, 0.62), rgb(0x34282A, 0.62), rgb(0x1E1718, 0.70)]
    case .tinted: [rgb(0xFFFFFF, 0.30), rgb(0xFFFFFF, 0.18), rgb(0xFFFFFF, 0.12)]
    }
    g.drawLinearGradient(gradient(frost, [0, 0.55, 1]), start: CGPoint(x: disc.minX, y: disc.minY), end: CGPoint(x: disc.maxX, y: disc.maxY), options: all)
    // 左上のつや
    g.drawRadialGradient(gradient([rgb(0xFFFFFF, style == .dark ? 0.22 : 0.5), rgb(0xFFFFFF, 0)]),
                         startCenter: CGPoint(x: c.x - r * 0.45, y: c.y - r * 0.55), startRadius: 0,
                         endCenter: CGPoint(x: c.x - r * 0.45, y: c.y - r * 0.55), endRadius: r * 0.9, options: [])
    // ふちの内側の厚み（下側がほんのり光る）
    g.drawRadialGradient(gradient([rgb(0xFFFFFF, 0), rgb(0xFFFFFF, 0), rgb(0xFFFFFF, style == .dark ? 0.16 : 0.35)], [0, 0.84, 1]),
                         startCenter: CGPoint(x: c.x, y: c.y - r * 0.05), startRadius: 0,
                         endCenter: CGPoint(x: c.x, y: c.y - r * 0.05), endRadius: r * 1.02, options: [])
    g.restoreGState()

    // ガラスのふち：左上は強く、右下は淡く
    g.saveGState()
    g.addPath(CGPath(ellipseIn: disc.insetBy(dx: 4, dy: 4), transform: nil).copy(strokingWithWidth: 8, lineCap: .round, lineJoin: .round, miterLimit: 10)); g.clip()
    g.drawLinearGradient(gradient([rgb(0xFFFFFF, 1), rgb(0xFFFFFF, 0.4), rgb(0xFFFFFF, 0.06), rgb(0xFFFFFF, 0.6)], [0, 0.4, 0.7, 1]),
                         start: CGPoint(x: disc.minX, y: disc.minY), end: CGPoint(x: disc.maxX, y: disc.maxY), options: all)
    g.restoreGState()

    // 進み具合の輪（12時から反時計回りに9時まで＝4分の3）
    let ringR: CGFloat = 262, ringW: CGFloat = 74
    let track = CGMutablePath(); track.addEllipse(in: CGRect(x: c.x - ringR, y: c.y - ringR, width: 2 * ringR, height: 2 * ringR))
    g.saveGState()
    g.addPath(track.copy(strokingWithWidth: ringW, lineCap: .butt, lineJoin: .round, miterLimit: 10))
    g.setFillColor(style == .light ? rgb(0xE9DCD8, 0.75) : style == .dark ? rgb(0xFFFFFF, 0.10) : rgb(0xFFFFFF, 0.14)); g.fillPath()
    g.restoreGState()

    let arc = CGMutablePath()
    // y を下向きにしているので、時計回りの見た目は clockwise: false
    arc.addArc(center: c, radius: ringR, startAngle: -.pi / 2, endAngle: .pi, clockwise: false)
    let arcShape = arc.copy(strokingWithWidth: ringW, lineCap: .round, lineJoin: .round, miterLimit: 10)
    if style != .tinted {
        g.saveGState()
        g.setShadow(offset: CGSize(width: 0, height: 10), blur: 22, color: rgb(0xC0102E, style == .light ? 0.35 : 0.6))
        g.addPath(arcShape); g.setFillColor(rgb(0xFF4040)); g.fillPath()
        g.restoreGState()
    }
    g.saveGState()
    g.addPath(arcShape); g.clip()
    let ink: [CGColor] = style == .tinted ? [rgb(0xFFFFFF), rgb(0xE0E0E0)] : [rgb(0xFF2D55), rgb(0xFF4B3A), rgb(0xFF9F0A)]
    g.drawLinearGradient(gradient(ink), start: CGPoint(x: c.x + ringR, y: c.y - ringR), end: CGPoint(x: c.x - ringR, y: c.y + ringR), options: all)
    // 輪の上側のつや（ガラスの帯のように）
    g.drawRadialGradient(gradient([rgb(0xFFFFFF, 0.55), rgb(0xFFFFFF, 0)]), startCenter: CGPoint(x: c.x - 40, y: c.y - ringR - 40), startRadius: 0,
                         endCenter: CGPoint(x: c.x - 40, y: c.y - ringR - 40), endRadius: 300, options: [])
    let inner = CGMutablePath()
    inner.addArc(center: c, radius: ringR + ringW / 2 - 10, startAngle: -.pi / 2, endAngle: .pi, clockwise: false)
    g.addPath(inner.copy(strokingWithWidth: 8, lineCap: .round, lineJoin: .round, miterLimit: 10))
    g.setFillColor(rgb(0xFFFFFF, style == .tinted ? 0.4 : 0.45)); g.fillPath()
    g.restoreGState()

    // 針（4時）
    let hands = CGMutablePath()
    hands.move(to: CGPoint(x: c.x, y: c.y - 170)); hands.addLine(to: c)
    hands.addLine(to: CGPoint(x: c.x + 118 * cos(.pi / 6), y: c.y + 118 * sin(.pi / 6)))
    let handShape = hands.copy(strokingWithWidth: 34, lineCap: .round, lineJoin: .round, miterLimit: 10)
    let handColor: CGColor = switch style { case .light: rgb(0x1C1C1E); case .dark: rgb(0xF4F4F6); case .tinted: rgb(0xFFFFFF) }
    g.saveGState()
    if style != .tinted { g.setShadow(offset: CGSize(width: 0, height: 8), blur: 14, color: rgb(0x000000, 0.25)) }
    g.addPath(handShape); g.setFillColor(handColor); g.fillPath()
    g.restoreGState()
    // 中心
    g.setFillColor(handColor); g.fillEllipse(in: CGRect(x: c.x - 30, y: c.y - 30, width: 60, height: 60))
    g.setFillColor(style == .tinted ? rgb(0x000000) : rgb(0xFF3B30)); g.fillEllipse(in: CGRect(x: c.x - 13, y: c.y - 13, width: 26, height: 26))

    let rep = NSBitmapImageRep(cgImage: g.makeImage()!)
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(out)/\(file)"))
}

draw(.light, to: "AppIcon-1024.png")
draw(.dark, to: "AppIcon-1024-dark.png")
draw(.tinted, to: "AppIcon-1024-tinted.png")
print("ok")
