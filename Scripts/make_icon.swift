#!/usr/bin/env swift
// Draws the Hushbox app icon and writes Resources/AppIcon.icns.
//   swift Scripts/make_icon.swift
import AppKit

let size: CGFloat = 1024
let outDir = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "Resources")

func color(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: a)
}

func drawIcon(in ctx: CGContext) {
    let cs = CGColorSpaceCreateDeviceRGB()

    // macOS icon grid: 824×824 body centred on a 1024 canvas.
    let body = CGRect(x: 100, y: 100, width: 824, height: 824)
    let bodyPath = CGPath(roundedRect: body, cornerWidth: 185, cornerHeight: 185, transform: nil)

    // Drop shadow
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: color(0x000000, 0.35))
    ctx.addPath(bodyPath)
    ctx.setFillColor(color(0x2A1B7A))
    ctx.fillPath()
    ctx.restoreGState()

    // Background gradient (violet → deep indigo)
    ctx.saveGState()
    ctx.addPath(bodyPath)
    ctx.clip()
    let bg = CGGradient(colorsSpace: cs, colors: [color(0x8B6CFF), color(0x4B2FD6), color(0x1E1360)] as CFArray,
                        locations: [0, 0.55, 1])!
    ctx.drawLinearGradient(bg, start: CGPoint(x: 300, y: 924), end: CGPoint(x: 724, y: 100),
                           options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    // Soft top highlight
    let glow = CGGradient(colorsSpace: cs, colors: [color(0xFFFFFF, 0.28), color(0xFFFFFF, 0)] as CFArray,
                          locations: [0, 1])!
    ctx.drawRadialGradient(glow, startCenter: CGPoint(x: 400, y: 900), startRadius: 0,
                           endCenter: CGPoint(x: 400, y: 900), endRadius: 560, options: [])
    ctx.restoreGState()

    // ---- The box ----
    let boxBody = CGRect(x: 287, y: 250, width: 450, height: 360)
    let lid = CGRect(x: 262, y: 632, width: 500, height: 120)
    let white = CGGradient(colorsSpace: cs, colors: [color(0xFFFFFF), color(0xE4DCFF)] as CFArray,
                           locations: [0, 1])!

    for (rect, radius) in [(boxBody, CGFloat(64)), (lid, CGFloat(44))] {
        let p = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 24, color: color(0x10083A, 0.45))
        ctx.addPath(p)
        ctx.setFillColor(color(0xFFFFFF))
        ctx.fillPath()
        ctx.restoreGState()

        ctx.saveGState()
        ctx.addPath(p)
        ctx.clip()
        ctx.drawLinearGradient(white, start: CGPoint(x: rect.midX, y: rect.maxY),
                               end: CGPoint(x: rect.midX, y: rect.minY), options: [])
        ctx.restoreGState()
    }

    // Lid handle slot
    let slot = CGPath(roundedRect: CGRect(x: 452, y: 680, width: 120, height: 24),
                      cornerWidth: 12, cornerHeight: 12, transform: nil)
    ctx.addPath(slot)
    ctx.setFillColor(color(0x4B2FD6, 0.35))
    ctx.fillPath()

    // Keyhole
    let keyhole = CGMutablePath()
    keyhole.addEllipse(in: CGRect(x: 512 - 52, y: 440, width: 104, height: 104))
    keyhole.move(to: CGPoint(x: 512 - 26, y: 462))
    keyhole.addLine(to: CGPoint(x: 512 - 40, y: 318))
    keyhole.addQuadCurve(to: CGPoint(x: 512 - 28, y: 304), control: CGPoint(x: 512 - 41, y: 304))
    keyhole.addLine(to: CGPoint(x: 512 + 28, y: 304))
    keyhole.addQuadCurve(to: CGPoint(x: 512 + 40, y: 318), control: CGPoint(x: 512 + 41, y: 304))
    keyhole.addLine(to: CGPoint(x: 512 + 26, y: 462))
    keyhole.closeSubpath()
    ctx.saveGState()
    ctx.addPath(keyhole)
    ctx.clip()
    let hole = CGGradient(colorsSpace: cs, colors: [color(0x3A22B8), color(0x1E1360)] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(hole, start: CGPoint(x: 512, y: 544), end: CGPoint(x: 512, y: 304), options: [])
    ctx.restoreGState()
}

func render(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let gc = NSGraphicsContext(bitmapImageRep: rep)!
    let ctx = gc.cgContext
    ctx.interpolationQuality = .high
    ctx.scaleBy(x: CGFloat(px) / size, y: CGFloat(px) / size)
    drawIcon(in: ctx)
    gc.flushGraphics()
    return rep.representation(using: .png, properties: [:])!
}

let fm = FileManager.default
let iconset = fm.temporaryDirectory.appendingPathComponent("Hushbox-\(UUID().uuidString).iconset")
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
