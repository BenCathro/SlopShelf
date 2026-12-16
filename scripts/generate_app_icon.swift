#!/usr/bin/env swift
// Generates Slop Shelf's multi-resolution optically mastered `Resources/AppIcon.icns`
// using native CoreGraphics + `iconutil` (zero external dependencies).
//
// Optical mastering rules:
// - 16px, 32px (< 48pt): Monochrome dark-glass squircle with true transparent alpha cutouts
// - 64px, 128px (~48–64pt): Full-colour with 3.0pt #050507 drip border (zero outer glow)
// - 256px, 512px, 1024px (>= 128pt): Full-colour with 2.0pt #050507 drip border (zero outer glow)

import AppKit
import CoreGraphics
import Foundation

// MARK: - Locked Brand Colours

let cs = CGColorSpaceCreateDeviceRGB()
func rgba(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: cs, components: [r, g, b, a])!
}

let dropprBlue = rgba(0.184, 0.545, 1.0)      // #2F8BFF
let dropprTop  = rgba(0.749, 0.859, 0.996)    // #BFDBFE
let dropprMid  = rgba(0.576, 0.773, 0.992)    // #93C5FD
let dropprBot  = rgba(0.376, 0.647, 0.980)    // #60A5FA
let vidRed     = rgba(1.0, 0.231, 0.278)      // #FF3B47
let deletrAmb  = rgba(1.0, 0.624, 0.039)      // #FF9F0A
let pillBlack  = rgba(0.020, 0.020, 0.027)    // #050507

let slopGradient = CGGradient(
    colorsSpace: cs,
    colors: [dropprBlue, vidRed, deletrAmb] as CFArray,
    locations: [0.0, 0.5, 1.0]
)!

// MARK: - Pure 100×100 Optical Keyline Geometry (Top-Left Origin)

func vidRipprTriangle() -> CGPath {
    let r: CGFloat = 6
    let pts = [CGPoint(x: 13, y: 12), CGPoint(x: 87, y: 12), CGPoint(x: 50, y: 82)]
    let p = CGMutablePath()
    for i in 0..<3 {
        let prev = pts[(i + 2) % 3], curr = pts[i], next = pts[(i + 1) % 3]
        let v1 = CGPoint(x: prev.x - curr.x, y: prev.y - curr.y)
        let v2 = CGPoint(x: next.x - curr.x, y: next.y - curr.y)
        let l1 = hypot(v1.x, v1.y), l2 = hypot(v2.x, v2.y)
        let off = min(r * 1.45, l1 * 0.35, l2 * 0.35)
        let s = CGPoint(x: curr.x + (v1.x / l1) * off, y: curr.y + (v1.y / l1) * off)
        let e = CGPoint(x: curr.x + (v2.x / l2) * off, y: curr.y + (v2.y / l2) * off)
        if i == 0 { p.move(to: s) } else { p.addLine(to: s) }
        p.addQuadCurve(to: e, control: curr)
    }
    p.closeSubpath()
    return p
}

func slopprTeardrop(tipR: CGFloat = 3.0, neckLen: CGFloat = 28.0) -> CGPath {
    let apexY: CGFloat = 8
    let cy = apexY + tipR
    let theta: CGFloat = 22 * .pi / 180
    let cosT = cos(theta), sinT = sin(theta)
    let tx = 50 + tipR * cosT
    let ty = cy - tipR * sinT
    let ltx = 50 - tipR * cosT
    let c1x = tx + sinT * neckLen
    let c1y = ty + cosT * neckLen
    let lc1x = 100 - c1x

    let p = CGMutablePath()
    p.addArc(center: CGPoint(x: 50, y: cy), radius: tipR, startAngle: .pi + theta, endAngle: -theta, clockwise: false)
    p.addCurve(to: CGPoint(x: 82, y: 62), control1: CGPoint(x: c1x, y: c1y), control2: CGPoint(x: 82, y: 43))
    p.addCurve(to: CGPoint(x: 50, y: 92), control1: CGPoint(x: 82, y: 79), control2: CGPoint(x: 68, y: 92))
    p.addCurve(to: CGPoint(x: 18, y: 62), control1: CGPoint(x: 32, y: 92), control2: CGPoint(x: 18, y: 79))
    p.addCurve(to: CGPoint(x: ltx, y: ty), control1: CGPoint(x: 18, y: 43), control2: CGPoint(x: lc1x, y: c1y))
    p.closeSubpath()
    return p
}

func slopprPlus() -> CGPath {
    let p = CGMutablePath()
    p.move(to: CGPoint(x: 50, y: 51)); p.addLine(to: CGPoint(x: 50, y: 75))
    p.move(to: CGPoint(x: 38, y: 63)); p.addLine(to: CGPoint(x: 62, y: 63))
    return p
}

func dropprCradle() -> CGPath {
    let p = CGMutablePath()
    p.move(to: CGPoint(x: 16, y: 47))
    p.addLine(to: CGPoint(x: 16, y: 68))
    p.addCurve(to: CGPoint(x: 36, y: 88), control1: CGPoint(x: 16, y: 79), control2: CGPoint(x: 25, y: 88))
    p.addLine(to: CGPoint(x: 64, y: 88))
    p.addCurve(to: CGPoint(x: 84, y: 68), control1: CGPoint(x: 75, y: 88), control2: CGPoint(x: 84, y: 79))
    p.addLine(to: CGPoint(x: 84, y: 47))
    return p
}

func deletrCross() -> CGPath {
    let p = CGMutablePath()
    p.move(to: CGPoint(x: 36, y: 36)); p.addLine(to: CGPoint(x: 64, y: 64))
    p.move(to: CGPoint(x: 64, y: 36)); p.addLine(to: CGPoint(x: 36, y: 64))
    return p
}

func renderIcon(pixelSize: Int, monochrome: Bool, dripRim: CGFloat) -> CGImage {
    let ctx = CGContext(
        data: nil,
        width: pixelSize,
        height: pixelSize,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: cs,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)

    // Flip to top-left origin on 0..100 coordinate grid, inset nicely for macOS HIG ~82.4% squircle canvas
    let canvas = CGFloat(pixelSize)
    let margin = canvas * 0.088
    let iconSize = canvas - margin * 2
    ctx.translateBy(x: margin, y: canvas - margin)
    ctx.scaleBy(x: iconSize / 100.0, y: -iconSize / 100.0)

    // 1. Liquid Glass Squircle Background
    let sqRect = CGRect(x: 0, y: 0, width: 100, height: 100)
    let squircle = CGPath(roundedRect: sqRect, cornerWidth: 22.5, cornerHeight: 22.5, transform: nil)
    ctx.saveGState()
    ctx.addPath(squircle)
    ctx.clip()
    let bgGrad = CGGradient(
        colorsSpace: cs,
        colors: [rgba(0.196, 0.216, 0.259), rgba(0.078, 0.090, 0.114)] as CFArray,
        locations: [0, 1]
    )!
    ctx.drawLinearGradient(bgGrad, start: CGPoint(x: 0, y: 0), end: CGPoint(x: 100, y: 100), options: [])
    ctx.restoreGState()

    // Specular rim stroke
    ctx.saveGState()
    let rimPath = CGPath(roundedRect: sqRect.insetBy(dx: 0.9, dy: 0.9), cornerWidth: 21.6, cornerHeight: 21.6, transform: nil)
    ctx.addPath(rimPath)
    ctx.setLineWidth(1.8)
    ctx.replacePathWithStrokedPath()
    ctx.clip()
    let rimGrad = CGGradient(
        colorsSpace: cs,
        colors: [rgba(1, 1, 1, 0.48), rgba(1, 1, 1, 0.08), rgba(1, 1, 1, 0.22)] as CFArray,
        locations: [0, 0.5, 1]
    )!
    ctx.drawLinearGradient(rimGrad, start: CGPoint(x: 50, y: 0), end: CGPoint(x: 50, y: 100), options: [])
    ctx.restoreGState()

    let dripScale: CGFloat = 0.40
    let dripGap: CGFloat = 0.5
    let pillH: CGFloat = monochrome ? 29 : 30
    let dropH: CGFloat = 84 * dripScale
    let totalH = pillH + dripGap + dropH
    let pillY = (100 - totalH) / 2
    let dripX = 50 - 50 * dripScale
    let dripY = pillY + pillH + dripGap - 8 * dripScale

    if monochrome {
        // Draw into a transparency layer so `.clear` punches cleanly through ONLY the white glyph,
        // letting the real dark squircle gradient show through the 3 dots & teardrop +!
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        ctx.setFillColor(rgba(1, 1, 1, 1))
        let pill = CGPath(roundedRect: CGRect(x: 13, y: pillY, width: 74, height: pillH), cornerWidth: 14.5, cornerHeight: 14.5, transform: nil)
        ctx.addPath(pill)
        ctx.fillPath()

        ctx.saveGState()
        ctx.translateBy(x: dripX, y: dripY)
        ctx.scaleBy(x: dripScale, y: dripScale)
        ctx.addPath(slopprTeardrop())
        ctx.fillPath()
        ctx.restoreGState()

        ctx.setBlendMode(.clear)
        let cy = pillY + pillH / 2
        for cx in [30.0, 50.0, 70.0] as [CGFloat] {
            ctx.fillEllipse(in: CGRect(x: cx - 5.5, y: cy - 5.5, width: 11, height: 11))
        }
        ctx.saveGState()
        ctx.translateBy(x: dripX, y: dripY)
        ctx.scaleBy(x: dripScale, y: dripScale)
        ctx.setStrokeColor(rgba(1, 1, 1, 1))
        ctx.setLineWidth(11)
        ctx.setLineCap(.round)
        ctx.addPath(slopprPlus())
        ctx.strokePath()
        ctx.restoreGState()

        ctx.endTransparencyLayer()
        return ctx.makeImage()!
    }

    // 2. Full-Colour Dynamic Island Pill + Synced Blue→Red→Amber Rim
    let pillRect = CGRect(x: 12, y: pillY, width: 76, height: pillH)
    let pillPath = CGPath(roundedRect: pillRect, cornerWidth: 15, cornerHeight: 15, transform: nil)
    ctx.setFillColor(pillBlack)
    ctx.addPath(pillPath)
    ctx.fillPath()

    ctx.saveGState()
    ctx.addPath(pillPath)
    ctx.setLineWidth(1.4)
    ctx.replacePathWithStrokedPath()
    ctx.clip()
    ctx.drawLinearGradient(slopGradient, start: CGPoint(x: 12, y: pillY + pillH / 2), end: CGPoint(x: 88, y: pillY + pillH / 2), options: [])
    ctx.restoreGState()

    // 3. Sloppr Teardrop with Optical #050507 Outer Border + Blue→Red→Amber Fill + #050507 Plus
    ctx.saveGState()
    ctx.translateBy(x: dripX, y: dripY)
    ctx.scaleBy(x: dripScale, y: dripScale)
    let dropPath = slopprTeardrop()

    // Outer border (paint-order: stroke fill -> stroke at 2x width first, then fill on top)
    ctx.setStrokeColor(pillBlack)
    ctx.setLineWidth((dripRim * 2) / dripScale)
    ctx.setLineJoin(.round)
    ctx.addPath(dropPath)
    ctx.strokePath()

    // Gradient fill
    ctx.saveGState()
    ctx.addPath(dropPath)
    ctx.clip()
    ctx.drawLinearGradient(slopGradient, start: CGPoint(x: 18, y: 50), end: CGPoint(x: 82, y: 50), options: [])
    ctx.restoreGState()

    // Matching #050507 plus
    ctx.setStrokeColor(pillBlack)
    ctx.setLineWidth(9.5)
    ctx.setLineCap(.round)
    ctx.addPath(slopprPlus())
    ctx.strokePath()
    ctx.restoreGState()

    // 4. Three Flagship Tool Icons inside the Pill: Droppr (left), VidRippr (center), Deletr (right)
    let iconScale: CGFloat = 0.17
    let iconY = pillY + 6.5

    // Droppr (left)
    ctx.saveGState()
    ctx.translateBy(x: 19.5, y: iconY)
    ctx.scaleBy(x: iconScale, y: iconScale)
    for (rect, col) in [
        (CGRect(x: 33, y: 13, width: 34, height: 10), dropprTop),
        (CGRect(x: 31, y: 27, width: 38, height: 10), dropprMid),
        (CGRect(x: 29, y: 41, width: 42, height: 10), dropprBot),
    ] {
        ctx.setFillColor(col)
        ctx.addPath(CGPath(roundedRect: rect, cornerWidth: 5, cornerHeight: 5, transform: nil))
        ctx.fillPath()
    }
    ctx.setStrokeColor(dropprBlue)
    ctx.setLineWidth(13)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.addPath(dropprCradle())
    ctx.strokePath()
    ctx.restoreGState()

    // VidRippr (center)
    ctx.saveGState()
    ctx.translateBy(x: 41.5, y: iconY)
    ctx.scaleBy(x: iconScale, y: iconScale)
    ctx.setFillColor(vidRed)
    ctx.addPath(vidRipprTriangle())
    ctx.fillPath()
    ctx.addPath(CGPath(roundedRect: CGRect(x: 13, y: 76, width: 74, height: 12), cornerWidth: 6, cornerHeight: 6, transform: nil))
    ctx.fillPath()
    ctx.restoreGState()

    // Deletr (right)
    ctx.saveGState()
    ctx.translateBy(x: 63.5, y: iconY)
    ctx.scaleBy(x: iconScale, y: iconScale)
    ctx.setFillColor(deletrAmb)
    ctx.addPath(CGPath(roundedRect: CGRect(x: 13, y: 13, width: 74, height: 74), cornerWidth: 19, cornerHeight: 19, transform: nil))
    ctx.fillPath()
    ctx.setStrokeColor(pillBlack)
    ctx.setLineWidth(11)
    ctx.setLineCap(.round)
    ctx.addPath(deletrCross())
    ctx.strokePath()
    ctx.restoreGState()

    return ctx.makeImage()!
}

// MARK: - Emit .iconset & Compile AppIcon.icns

let root = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent().deletingLastPathComponent()
let resourcesDir = root.appendingPathComponent("Resources", isDirectory: true)
try FileManager.default.createDirectory(at: resourcesDir, withIntermediateDirectories: true)

let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("SlopShelfIcon-\(UUID().uuidString)", isDirectory: true)
let iconsetDir = tmpDir.appendingPathComponent("AppIcon.iconset", isDirectory: true)
try FileManager.default.createDirectory(at: iconsetDir, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: tmpDir) }

let slots: [(name: String, px: Int, mono: Bool, rim: CGFloat)] = [
    ("icon_16x16.png",        16,   true,  0.0),
    ("icon_16x16@2x.png",     32,   true,  0.0),
    ("icon_32x32.png",        32,   true,  0.0),
    ("icon_32x32@2x.png",     64,   false, 3.0),
    ("icon_128x128.png",      128,  false, 3.0),
    ("icon_128x128@2x.png",   256,  false, 2.0),
    ("icon_256x256.png",      256,  false, 2.0),
    ("icon_256x256@2x.png",   512,  false, 2.0),
    ("icon_512x512.png",      512,  false, 2.0),
    ("icon_512x512@2x.png",   1024, false, 2.0),
]

for slot in slots {
    let cg = renderIcon(pixelSize: slot.px, monochrome: slot.mono, dripRim: slot.rim)
    let rep = NSBitmapImageRep(cgImage: cg)
    guard let data = rep.representation(using: .png, properties: [:]) else {
        fatalError("Failed to encode \(slot.name)")
    }
    try data.write(to: iconsetDir.appendingPathComponent(slot.name))
}

let outICNS = resourcesDir.appendingPathComponent("AppIcon.icns")
let proc = Process()
proc.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
proc.arguments = ["-c", "icns", iconsetDir.path, "-o", outICNS.path]
try proc.run()
proc.waitUntilExit()
guard proc.terminationStatus == 0 else {
    fatalError("iconutil failed with status \(proc.terminationStatus)")
}
print("Generated multi-resolution optical icon: \(outICNS.path)")
