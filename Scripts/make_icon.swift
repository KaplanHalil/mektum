#!/usr/bin/env swift
// Draws the Mektum app icon — a gold eight-pointed star (a classic motif of Ottoman
// tile and geometric art) with a keyhole, on navy — and writes Resources/AppIcon.icns.
//   swift Scripts/make_icon.swift
import AppKit

let outDir = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "Resources")
let cs = CGColorSpaceCreateDeviceRGB()
let ext: CGGradientDrawingOptions = [.drawsBeforeStartLocation, .drawsAfterEndLocation]

func color(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: a)
}

func gradient(_ cols: [UInt32], _ locs: [CGFloat]? = nil) -> CGGradient {
    CGGradient(colorsSpace: cs, colors: cols.map { color($0) } as CFArray, locations: locs)!
}

func fill(_ ctx: CGContext, _ path: CGPath, _ g: CGGradient, from: CGPoint, to: CGPoint,
          shadow: (dy: CGFloat, blur: CGFloat, color: CGColor)? = nil) {
    if let s = shadow {
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: s.dy), blur: s.blur, color: s.color)
        ctx.addPath(path); ctx.setFillColor(color(0x000000)); ctx.fillPath()
        ctx.restoreGState()
    }
    ctx.saveGState(); ctx.addPath(path); ctx.clip()
    ctx.drawLinearGradient(g, start: from, end: to, options: ext)
    ctx.restoreGState()
}

/// Eight-pointed star = two overlapping squares (16 vertices).
func star(center: CGPoint, radius R: CGFloat) -> CGPath {
    let p = CGMutablePath()
    let inner = R * 0.7654 // cos(45°) / cos(22.5°)
    for k in 0..<16 {
        let a = CGFloat(k) * .pi / 8 + .pi / 2
        let r = k % 2 == 0 ? R : inner
        let pt = CGPoint(x: center.x + r * cos(a), y: center.y + r * sin(a))
        k == 0 ? p.move(to: pt) : p.addLine(to: pt)
    }
    p.closeSubpath()
    return p
}

func keyhole(cx: CGFloat, top: CGFloat, r: CGFloat, height: CGFloat) -> CGPath {
    let p = CGMutablePath()
    let cy = top - r
    p.addEllipse(in: CGRect(x: cx - r, y: cy - r, width: 2 * r, height: 2 * r))
    let bottom = cy - height
    let wTop = r * 0.5, wBot = r * 0.78, rr = r * 0.25
    p.move(to: CGPoint(x: cx - wTop, y: cy - r * 0.4))
    p.addLine(to: CGPoint(x: cx - wBot, y: bottom + rr))
    p.addQuadCurve(to: CGPoint(x: cx - wBot + rr, y: bottom), control: CGPoint(x: cx - wBot, y: bottom))
    p.addLine(to: CGPoint(x: cx + wBot - rr, y: bottom))
    p.addQuadCurve(to: CGPoint(x: cx + wBot, y: bottom + rr), control: CGPoint(x: cx + wBot, y: bottom))
    p.addLine(to: CGPoint(x: cx + wTop, y: cy - r * 0.4))
    p.closeSubpath()
    return p
}

func drawIcon(in ctx: CGContext) {
    let center = CGPoint(x: 512, y: 512)
    let gold = gradient([0xF6DE9C, 0xD9AE55, 0xA87A28], [0, 0.5, 1])

    // macOS icon grid: 824×824 body on a 1024 canvas, navy gradient.
    let body = CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824),
                      cornerWidth: 185, cornerHeight: 185, transform: nil)
    fill(ctx, body, gradient([0x28406E, 0x15264A, 0x0A1428], [0, 0.55, 1]),
         from: CGPoint(x: 512, y: 924), to: CGPoint(x: 512, y: 100),
         shadow: (-12, 28, color(0x000000, 0.35)))
    ctx.saveGState(); ctx.addPath(body); ctx.clip()
    let glow = CGGradient(colorsSpace: cs, colors: [color(0xFFFFFF, 0.14), color(0xFFFFFF, 0)] as CFArray,
                          locations: [0, 1])!
    ctx.drawRadialGradient(glow, startCenter: CGPoint(x: 512, y: 980), startRadius: 0,
                           endCenter: CGPoint(x: 512, y: 980), endRadius: 620, options: [])
    ctx.restoreGState()

    // Gold star frame
    fill(ctx, star(center: center, radius: 330), gold, from: CGPoint(x: 380, y: 840), to: CGPoint(x: 650, y: 190),
         shadow: (-10, 26, color(0x000000, 0.5)))
    fill(ctx, star(center: center, radius: 286), gradient([0x1C3160, 0x0C1830]),
         from: CGPoint(x: 512, y: 800), to: CGPoint(x: 512, y: 230))

    // Thin inner ring
    ctx.addEllipse(in: CGRect(x: 512 - 175, y: 512 - 175, width: 350, height: 350))
    ctx.setStrokeColor(color(0xD9AE55, 0.5)); ctx.setLineWidth(6); ctx.strokePath()

    // Gold keyhole
    fill(ctx, keyhole(cx: 512, top: 640, r: 62, height: 200), gold,
         from: CGPoint(x: 512, y: 640), to: CGPoint(x: 512, y: 380))
}

func render(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let gc = NSGraphicsContext(bitmapImageRep: rep)!
    gc.cgContext.interpolationQuality = .high
    gc.cgContext.scaleBy(x: CGFloat(px) / 1024, y: CGFloat(px) / 1024)
    drawIcon(in: gc.cgContext)
    gc.flushGraphics()
    return rep.representation(using: .png, properties: [:])!
}

let fm = FileManager.default
let iconset = fm.temporaryDirectory.appendingPathComponent("Mektum-\(UUID().uuidString).iconset")
try fm.createDirectory(at: iconset, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    try render(base).write(to: iconset.appendingPathComponent("icon_\(base)x\(base).png"))
    try render(base * 2).write(to: iconset.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}
try fm.createDirectory(at: outDir, withIntermediateDirectories: true)
try render(1024).write(to: outDir.appendingPathComponent("AppIcon.png"))

let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", iconset.path, "-o", outDir.appendingPathComponent("AppIcon.icns").path]
try p.run()
p.waitUntilExit()
try? fm.removeItem(at: iconset)
print(p.terminationStatus == 0 ? "Wrote \(outDir.path)/AppIcon.icns" : "iconutil failed")
