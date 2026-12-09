#!/usr/bin/env swift
// Draws the BetterCleaner app icon and writes every size into the AppIcon asset set.
//   swift scripts/make-icon.swift            (run from the repo root)
// Design: dark indigo squircle, a ring split into the three risk tiers (Safe green,
// Review amber, Risky red), and a white sparkle for "clean" in the middle.

import AppKit
import CoreGraphics

let canvas: CGFloat = 1024
let outDir = URL(fileURLWithPath: "App/Assets.xcassets/AppIcon.appiconset", isDirectory: true)

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: alpha)
}

/// Four-point sparkle: concave sides, centred on `c`, tip-to-centre radius `r`.
func sparkle(_ c: CGPoint, _ r: CGFloat, waist: CGFloat = 0.18) -> CGPath {
    let p = CGMutablePath()
    let w = r * waist
    p.move(to: CGPoint(x: c.x, y: c.y + r))
    p.addQuadCurve(to: CGPoint(x: c.x + r, y: c.y), control: CGPoint(x: c.x + w, y: c.y + w))
    p.addQuadCurve(to: CGPoint(x: c.x, y: c.y - r), control: CGPoint(x: c.x + w, y: c.y - w))
    p.addQuadCurve(to: CGPoint(x: c.x - r, y: c.y), control: CGPoint(x: c.x - w, y: c.y - w))
    p.addQuadCurve(to: CGPoint(x: c.x, y: c.y + r), control: CGPoint(x: c.x - w, y: c.y + w))
    p.closeSubpath()
    return p
}

func drawIcon(in ctx: CGContext) {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!

    // macOS icon grid: 824 pt body centred in the 1024 canvas, corner radius ~185.
    let body = CGRect(x: 100, y: 100, width: 824, height: 824)
    let bodyPath = CGPath(roundedRect: body, cornerWidth: 185, cornerHeight: 185, transform: nil)

    // Drop shadow under the body.
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: color(0x000000, 0.35))
    ctx.addPath(bodyPath)
    ctx.setFillColor(color(0x1B1F4A))
    ctx.fillPath()
    ctx.restoreGState()

    // Background gradient.
    ctx.saveGState()
    ctx.addPath(bodyPath)
    ctx.clip()
    let bg = CGGradient(colorsSpace: space,
                        colors: [color(0x3A3F9E), color(0x161A3D)] as CFArray,
                        locations: [0, 1])!
    ctx.drawLinearGradient(bg, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])
    // Soft glow behind the centre.
    let glow = CGGradient(colorsSpace: space,
                          colors: [color(0x8FA2FF, 0.35), color(0x8FA2FF, 0)] as CFArray,
                          locations: [0, 1])!
    ctx.drawRadialGradient(glow, startCenter: CGPoint(x: 512, y: 512), startRadius: 0,
                           endCenter: CGPoint(x: 512, y: 512), endRadius: 330, options: [])
    // Subtle top highlight.
    let sheen = CGGradient(colorsSpace: space,
                           colors: [color(0xFFFFFF, 0.14), color(0xFFFFFF, 0)] as CFArray,
                           locations: [0, 1])!
    ctx.drawLinearGradient(sheen, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 640), options: [])
    ctx.restoreGState()

    // Tier ring: Safe (big), Review, Risky (small), with gaps; starts at 12 o'clock, clockwise.
    let centre = CGPoint(x: 512, y: 512)
    let radius: CGFloat = 268
    let lineWidth: CGFloat = 64
    let gap: CGFloat = 0.36 // radians; must exceed lineWidth/radius (~0.24) so the round caps leave a visible gap
    let segments: [(share: CGFloat, top: UInt32, bottom: UInt32)] = [
        (0.58, 0x5BE38A, 0x22B35E), // Safe
        (0.27, 0xFFD25E, 0xF5A524), // Review
        (0.15, 0xFF7A70, 0xE5484D), // Risky
    ]
    // Faint track under the ring.
    ctx.saveGState()
    ctx.setLineWidth(lineWidth)
    ctx.setStrokeColor(color(0xFFFFFF, 0.07))
    ctx.addArc(center: centre, radius: radius, startAngle: 0, endAngle: .pi * 2, clockwise: false)
    ctx.strokePath()
    ctx.restoreGState()

    var angle = CGFloat.pi / 2 // 12 o'clock in CG (y up)
    let usable = CGFloat.pi * 2 - gap * CGFloat(segments.count)
    for seg in segments {
        let sweep = usable * seg.share
        let start = angle - gap / 2
        let end = start - sweep
        let arc = CGMutablePath()
        arc.addArc(center: centre, radius: radius, startAngle: start, endAngle: end, clockwise: true)
        let stroke = arc.copy(strokingWithWidth: lineWidth, lineCap: .round, lineJoin: .round, miterLimit: 10)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -4), blur: 10, color: color(0x000000, 0.35))
        ctx.addPath(stroke)
        ctx.setFillColor(color(seg.bottom))
        ctx.fillPath()
        ctx.restoreGState()
        ctx.saveGState()
        ctx.addPath(stroke)
        ctx.clip()
        let g = CGGradient(colorsSpace: space, colors: [color(seg.top), color(seg.bottom)] as CFArray,
                           locations: [0, 1])!
        ctx.drawLinearGradient(g, start: CGPoint(x: 512, y: 512 + radius + lineWidth),
                               end: CGPoint(x: 512, y: 512 - radius - lineWidth), options: [])
        ctx.restoreGState()
        angle = end - gap / 2
    }

    // Sparkles.
    func drawSparkle(_ path: CGPath, alpha: CGFloat) {
        ctx.saveGState()
        ctx.setShadow(offset: .zero, blur: 30, color: color(0xCFD8FF, 0.9 * alpha))
        ctx.addPath(path)
        ctx.setFillColor(color(0xFFFFFF, alpha))
        ctx.fillPath()
        ctx.restoreGState()
    }
    drawSparkle(sparkle(CGPoint(x: 500, y: 500), 150), alpha: 1)
    drawSparkle(sparkle(CGPoint(x: 612, y: 616), 54), alpha: 0.95)
    drawSparkle(sparkle(CGPoint(x: 416, y: 404), 30), alpha: 0.8)
}

func render(pixels: Int) -> Data {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let ctx = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                        space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.interpolationQuality = .high
    ctx.setShouldAntialias(true)
    let s = CGFloat(pixels) / canvas
    ctx.scaleBy(x: s, y: s)
    drawIcon(in: ctx)
    let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
    return rep.representation(using: .png, properties: [:])!
}

// macOS AppIcon slots: (point size, scale).
let slots: [(Int, Int)] = [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)]

try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
var images: [[String: String]] = []
for (pt, scale) in slots {
    let name = "icon_\(pt)x\(pt)\(scale == 2 ? "@2x" : "").png"
    try render(pixels: pt * scale).write(to: outDir.appendingPathComponent(name))
    images.append(["idiom": "mac", "size": "\(pt)x\(pt)", "scale": "\(scale)x", "filename": name])
}
let contents: [String: Any] = ["images": images, "info": ["author": "xcode", "version": 1]]
let json = try JSONSerialization.data(withJSONObject: contents, options: [.prettyPrinted, .sortedKeys])
try json.write(to: outDir.appendingPathComponent("Contents.json"))
let catalog = outDir.deletingLastPathComponent().appendingPathComponent("Contents.json")
try #"{ "info" : { "author" : "xcode", "version" : 1 } }"#.data(using: .utf8)!.write(to: catalog)
print("Wrote \(slots.count) icons to \(outDir.path)")
