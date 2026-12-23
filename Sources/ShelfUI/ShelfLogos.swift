import AppKit
import CoreGraphics
import ShelfCore
import SwiftUI

// MARK: - Brand Colour Tokens & Shared 100×100 Optical Keyline Geometry ----------

public enum ShelfBrand {
    public static let dropprBlue = Color(red: 0.184, green: 0.545, blue: 1.0)      // #2F8BFF
    public static let dropprLayerTop = Color(red: 0.749, green: 0.859, blue: 0.996) // #BFDBFE
    public static let dropprLayerMid = Color(red: 0.576, green: 0.773, blue: 0.992) // #93C5FD
    public static let dropprLayerBot = Color(red: 0.376, green: 0.647, blue: 0.980) // #60A5FA
    public static let vidRipprRed = Color(red: 1.0, green: 0.231, blue: 0.278)    // #FF3B47
    public static let deletrAmber = Color(red: 1.0, green: 0.624, blue: 0.039)    // #FF9F0A
    public static let pillBlack = Color(red: 0.020, green: 0.020, blue: 0.027)    // #050507

    public static let slopGradientColors: [Color] = [dropprBlue, vidRipprRed, deletrAmber]

    /// Locked Slop Shelf teardrop & composition parameters.
    public static let teardropTipRadius: CGFloat = 3.0
    public static let teardropNeckLength: CGFloat = 28.0
    public static let shelfDripScale: CGFloat = 0.40
    public static let shelfDripGap: CGFloat = 0.5
    public static let shelfPillBorderWidth: CGFloat = 1.4
}

/// Shared pure-math `CGPath` geometry on a standardized `100×100` optical keyline grid
/// (dense squares inside `12..88`, tapered points up to `8..92`).
public enum ShelfIconPaths {
    /// VidRippr: Solid downward play triangle (`radius = 6`, `+6` kiss overlap) + equal-width rounded bar.
    public static func vidRipprTriangle() -> Path {
        let r: CGFloat = 6
        let left: CGFloat = 13, right: CGFloat = 87, mid: CGFloat = 50
        let topY: CGFloat = 12
        let barY: CGFloat = 76
        let tipY: CGFloat = barY + 6 // +6 kiss into the bar top
        let pts = [CGPoint(x: left, y: topY), CGPoint(x: right, y: topY), CGPoint(x: mid, y: tipY)]

        var p = Path()
        for i in 0..<3 {
            let prev = pts[(i + 2) % 3]
            let curr = pts[i]
            let next = pts[(i + 1) % 3]
            let v1 = CGPoint(x: prev.x - curr.x, y: prev.y - curr.y)
            let v2 = CGPoint(x: next.x - curr.x, y: next.y - curr.y)
            let l1 = hypot(v1.x, v1.y)
            let l2 = hypot(v2.x, v2.y)
            let off = min(r * 1.45, l1 * 0.35, l2 * 0.35)
            let start = CGPoint(x: curr.x + (v1.x / l1) * off, y: curr.y + (v1.y / l1) * off)
            let end = CGPoint(x: curr.x + (v2.x / l2) * off, y: curr.y + (v2.y / l2) * off)
            if i == 0 { p.move(to: start) } else { p.addLine(to: start) }
            p.addQuadCurve(to: end, control: curr)
        }
        p.closeSubpath()
        return p
    }

    public static func vidRipprBar() -> Path {
        Path(roundedRect: CGRect(x: 13, y: 76, width: 74, height: 12), cornerRadius: 6, style: .continuous)
    }

    /// Sloppr: True rounded-tip circular arc (`tipR = 3.0`, `θ = 22°`) flowing with C1 tangency into a
    /// natural concave teardrop waist (`neckLen = 28`) and full round belly (`18..82`, `8..92`).
    public static func slopprTeardrop(
        tipR: CGFloat = ShelfBrand.teardropTipRadius,
        neckLen: CGFloat = ShelfBrand.teardropNeckLength
    ) -> Path {
        let apexY: CGFloat = 8
        let cy = apexY + tipR
        let theta: CGFloat = 22 * .pi / 180
        let cosT = cos(theta)
        let sinT = sin(theta)

        let tx = 50 + tipR * cosT
        let ty = cy - tipR * sinT
        let ltx = 50 - tipR * cosT

        let c1x = tx + sinT * neckLen
        let c1y = ty + cosT * neckLen
        let lc1x = 100 - c1x

        var p = Path()
        // Top circular rounded apex sweeping clockwise in top-left-origin SwiftUI coords
        // Angle from center (50, cy) to ltx is (pi + theta), to tx is (-theta)
        p.addArc(
            center: CGPoint(x: 50, y: cy),
            radius: tipR,
            startAngle: .radians(.pi + theta),
            endAngle: .radians(-theta),
            clockwise: false
        )
        p.addCurve(
            to: CGPoint(x: 82, y: 62),
            control1: CGPoint(x: c1x, y: c1y),
            control2: CGPoint(x: 82, y: 43)
        )
        p.addCurve(
            to: CGPoint(x: 50, y: 92),
            control1: CGPoint(x: 82, y: 79),
            control2: CGPoint(x: 68, y: 92)
        )
        p.addCurve(
            to: CGPoint(x: 18, y: 62),
            control1: CGPoint(x: 32, y: 92),
            control2: CGPoint(x: 18, y: 79)
        )
        p.addCurve(
            to: CGPoint(x: ltx, y: ty),
            control1: CGPoint(x: 18, y: 43),
            control2: CGPoint(x: lc1x, y: c1y)
        )
        p.closeSubpath()
        return p
    }

    public static func slopprPlus() -> Path {
        var p = Path()
        p.move(to: CGPoint(x: 50, y: 51))
        p.addLine(to: CGPoint(x: 50, y: 75))
        p.move(to: CGPoint(x: 38, y: 63))
        p.addLine(to: CGPoint(x: 62, y: 63))
        return p
    }

    /// Droppr: Open U-cradle shelf (`16..84`, `47..88`).
    public static func dropprCradle() -> Path {
        var p = Path()
        p.move(to: CGPoint(x: 16, y: 47))
        p.addLine(to: CGPoint(x: 16, y: 68))
        p.addCurve(to: CGPoint(x: 36, y: 88), control1: CGPoint(x: 16, y: 79), control2: CGPoint(x: 25, y: 88))
        p.addLine(to: CGPoint(x: 64, y: 88))
        p.addCurve(to: CGPoint(x: 84, y: 68), control1: CGPoint(x: 75, y: 88), control2: CGPoint(x: 84, y: 79))
        p.addLine(to: CGPoint(x: 84, y: 47))
        return p
    }

    /// Deletr: Rounded app squircle (`13..87`, `rx = 19`) + centered `×`.
    public static func deletrSquircle() -> Path {
        Path(roundedRect: CGRect(x: 13, y: 13, width: 74, height: 74), cornerRadius: 19, style: .continuous)
    }

    public static func deletrCross() -> Path {
        var p = Path()
        p.move(to: CGPoint(x: 36, y: 36))
        p.addLine(to: CGPoint(x: 64, y: 64))
        p.move(to: CGPoint(x: 64, y: 36))
        p.addLine(to: CGPoint(x: 36, y: 64))
        return p
    }

    fileprivate static func scaled(_ path: Path, by s: CGFloat, tx: CGFloat = 0, ty: CGFloat = 0) -> Path {
        path.applying(CGAffineTransform(translationX: tx, y: ty).scaledBy(x: s, y: s))
    }
}

// MARK: - 4 Flagship Tool Icon Views (100×100 Optical Keyline Grid) --------------

public struct VidRipprIconView: View {
    public let size: CGFloat
    public init(size: CGFloat) { self.size = size }

    public var body: some View {
        Canvas { ctx, sz in
            let s = min(sz.width, sz.height) / 100
            let fill = GraphicsContext.Shading.color(ShelfBrand.vidRipprRed)
            ctx.fill(ShelfIconPaths.scaled(ShelfIconPaths.vidRipprTriangle(), by: s), with: fill)
            ctx.fill(ShelfIconPaths.scaled(ShelfIconPaths.vidRipprBar(), by: s), with: fill)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

public struct DropprIconView: View {
    public let size: CGFloat
    public init(size: CGFloat) { self.size = size }

    public var body: some View {
        Canvas { ctx, sz in
            let s = min(sz.width, sz.height) / 100
            let layers: [(CGRect, Color)] = [
                (CGRect(x: 33, y: 13, width: 34, height: 10), ShelfBrand.dropprLayerTop),
                (CGRect(x: 31, y: 27, width: 38, height: 10), ShelfBrand.dropprLayerMid),
                (CGRect(x: 29, y: 41, width: 42, height: 10), ShelfBrand.dropprLayerBot),
            ]
            for (rect, color) in layers {
                let p = Path(roundedRect: rect, cornerRadius: 5, style: .continuous)
                ctx.fill(ShelfIconPaths.scaled(p, by: s), with: .color(color))
            }
            ctx.stroke(
                ShelfIconPaths.scaled(ShelfIconPaths.dropprCradle(), by: s),
                with: .color(ShelfBrand.dropprBlue),
                style: StrokeStyle(lineWidth: 13 * s, lineCap: .round, lineJoin: .round)
            )
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

public struct DeletrIconView: View {
    public let size: CGFloat
    public init(size: CGFloat) { self.size = size }

    public var body: some View {
        Canvas { ctx, sz in
            let s = min(sz.width, sz.height) / 100
            ctx.drawLayer { layer in
                layer.fill(
                    ShelfIconPaths.scaled(ShelfIconPaths.deletrSquircle(), by: s),
                    with: .color(ShelfBrand.deletrAmber)
                )
                layer.blendMode = .destinationOut
                layer.stroke(
                    ShelfIconPaths.scaled(ShelfIconPaths.deletrCross(), by: s),
                    with: .color(.white),
                    style: StrokeStyle(lineWidth: 11 * s, lineCap: .round)
                )
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

public struct SlopprIconView: View {
    public let size: CGFloat
    public init(size: CGFloat) { self.size = size }

    public var body: some View {
        Canvas { ctx, sz in
            let s = min(sz.width, sz.height) / 100
            let grad = GraphicsContext.Shading.linearGradient(
                Gradient(colors: ShelfBrand.slopGradientColors),
                startPoint: CGPoint(x: 18 * s, y: 50 * s),
                endPoint: CGPoint(x: 82 * s, y: 50 * s)
            )
            ctx.drawLayer { layer in
                layer.fill(ShelfIconPaths.scaled(ShelfIconPaths.slopprTeardrop(), by: s), with: grad)
                layer.blendMode = .destinationOut
                layer.stroke(
                    ShelfIconPaths.scaled(ShelfIconPaths.slopprPlus(), by: s),
                    with: .color(.white),
                    style: StrokeStyle(lineWidth: 9.5 * s, lineCap: .round)
                )
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// The outline of Sloppr's logo, for places too small to show the `+`.
public struct SlopprTeardropShape: Shape {
    public init() {}
    public func path(in rect: CGRect) -> Path {
        ShelfIconPaths.scaled(ShelfIconPaths.slopprTeardrop(), by: min(rect.width, rect.height) / 100, tx: rect.minX, ty: rect.minY)
    }
}

// MARK: - Slop Shelf Monochrome Glyph (True Alpha Punch-Outs, 12–16pt) -----------

/// Monochrome Slop Shelf glyph: unbroken Dynamic Island pill (3 transparent tool cutouts) +
/// S-curve Sloppr teardrop (transparent `+` cutout) letting the real background shine through.
public struct ShelfLogoView: View {
    public let size: CGFloat
    public var color: Color

    public init(size: CGFloat = 14, color: Color = .white) {
        self.size = size
        self.color = color
    }

    public var body: some View {
        Canvas { ctx, sz in
            let s = min(sz.width, sz.height) / 16
            let pillH: CGFloat = 5.6
            let dropScale: CGFloat = ShelfBrand.shelfDripScale * 0.19
            let gap: CGFloat = ShelfBrand.shelfDripGap * 0.19
            let dropH: CGFloat = 84 * dropScale
            let totalH = pillH + gap + dropH
            let pillY = (16 - totalH) / 2
            let dropX = 8 - 50 * dropScale
            let dropY = pillY + pillH + gap - 8 * dropScale

            ctx.drawLayer { layer in
                // Solid pill + teardrop silhouette
                let pill = Path(
                    roundedRect: CGRect(x: 1 * s, y: pillY * s, width: 14 * s, height: pillH * s),
                    cornerRadius: 2.8 * s,
                    style: .continuous
                )
                layer.fill(pill, with: .color(color))

                let drop = ShelfIconPaths.scaled(
                    ShelfIconPaths.slopprTeardrop(),
                    by: dropScale * s,
                    tx: dropX * s,
                    ty: dropY * s
                )
                layer.fill(drop, with: .color(color))

                // True transparent negative-space punch-outs (zero painted black fills!)
                layer.blendMode = .destinationOut
                let dotY = (pillY + pillH / 2) * s
                let dotR = 1.05 * s
                for cx in [4.4, 8.0, 11.6] as [CGFloat] {
                    let c = Path(ellipseIn: CGRect(x: cx * s - dotR, y: dotY - dotR, width: dotR * 2, height: dotR * 2))
                    layer.fill(c, with: .color(.white))
                }
                let plus = ShelfIconPaths.scaled(
                    ShelfIconPaths.slopprPlus(),
                    by: dropScale * s,
                    tx: dropX * s,
                    ty: dropY * s
                )
                layer.stroke(plus, with: .color(.white), style: StrokeStyle(lineWidth: 11 * dropScale * s, lineCap: .round))
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

// MARK: - Slop Shelf Full-Colour / Optical App Icon View (Welcome / About) -------

/// Optical size-adaptive Slop Shelf App Icon:
/// - `< 48pt`: crisp monochrome squircle with true transparent negative-space cutouts.
/// - `≥ 48pt`: full-colour Liquid Glass squircle with Droppr · VidRippr · Deletr inside the
///   Blue→Red→Amber bordered Dynamic Island pill and size-scaled `#050507`-bordered Sloppr drip below.
public struct ShelfAppIconView: View {
    public let size: CGFloat
    public init(size: CGFloat) { self.size = size }

    private var opticalDripRim: CGFloat {
        if size >= 110 { return 2.0 }
        if size >= 60 { return 3.0 }
        return 3.4
    }

    public var body: some View {
        Canvas { ctx, sz in
            let s = min(sz.width, sz.height) / 100
            let squircle = Path(roundedRect: CGRect(x: 2 * s, y: 2 * s, width: 96 * s, height: 96 * s), cornerRadius: 22 * s, style: .continuous)

            let bg = GraphicsContext.Shading.linearGradient(
                Gradient(colors: [
                    Color(red: 0.196, green: 0.216, blue: 0.259),
                    Color(red: 0.078, green: 0.090, blue: 0.114),
                ]),
                startPoint: .zero,
                endPoint: CGPoint(x: 100 * s, y: 100 * s)
            )
            ctx.fill(squircle, with: bg)

            let sqRim = GraphicsContext.Shading.linearGradient(
                Gradient(stops: [
                    .init(color: .white.opacity(0.48), location: 0),
                    .init(color: .white.opacity(0.08), location: 0.5),
                    .init(color: .white.opacity(0.22), location: 1),
                ]),
                startPoint: CGPoint(x: 50 * s, y: 0),
                endPoint: CGPoint(x: 50 * s, y: 100 * s)
            )
            ctx.stroke(
                Path(roundedRect: CGRect(x: 2.75 * s, y: 2.75 * s, width: 94.5 * s, height: 94.5 * s), cornerRadius: 21.25 * s, style: .continuous),
                with: sqRim,
                lineWidth: 1.5 * s
            )

            let dripScale = ShelfBrand.shelfDripScale
            let dripGap = ShelfBrand.shelfDripGap
            let pillH: CGFloat = size < 48 ? 29 : 30
            let dropH = 84 * dripScale
            let totalH = pillH + dripGap + dropH
            let pillY = (100 - totalH) / 2
            let dripX = 50 - 50 * dripScale
            let dripY = pillY + pillH + dripGap - 8 * dripScale

            if size < 48 {
                // Monochrome squircle with true transparent cutouts letting squircle gradient through
                ctx.drawLayer { layer in
                    let pill = Path(roundedRect: CGRect(x: 13 * s, y: pillY * s, width: 74 * s, height: pillH * s), cornerRadius: 14.5 * s, style: .continuous)
                    layer.fill(pill, with: .color(.white))
                    let drop = ShelfIconPaths.scaled(ShelfIconPaths.slopprTeardrop(), by: dripScale * s, tx: dripX * s, ty: dripY * s)
                    layer.fill(drop, with: .color(.white))

                    layer.blendMode = .destinationOut
                    let cy = (pillY + pillH / 2) * s
                    let r = 5.5 * s
                    for cx in [30, 50, 70] as [CGFloat] {
                        layer.fill(Path(ellipseIn: CGRect(x: cx * s - r, y: cy - r, width: r * 2, height: r * 2)), with: .color(.white))
                    }
                    let plus = ShelfIconPaths.scaled(ShelfIconPaths.slopprPlus(), by: dripScale * s, tx: dripX * s, ty: dripY * s)
                    layer.stroke(plus, with: .color(.white), style: StrokeStyle(lineWidth: 11 * dripScale * s, lineCap: .round))
                }
                return
            }

            // Full-colour: Black Dynamic Island Pill with Blue→Red→Amber border
            let pillRect = CGRect(x: 12 * s, y: pillY * s, width: 76 * s, height: pillH * s)
            let pillPath = Path(roundedRect: pillRect, cornerRadius: 15 * s, style: .continuous)
            let pillRimGrad = GraphicsContext.Shading.linearGradient(
                Gradient(colors: ShelfBrand.slopGradientColors),
                startPoint: CGPoint(x: 12 * s, y: (pillY + pillH / 2) * s),
                endPoint: CGPoint(x: 88 * s, y: (pillY + pillH / 2) * s)
            )
            ctx.fill(pillPath, with: .color(ShelfBrand.pillBlack))
            ctx.stroke(pillPath, with: pillRimGrad, lineWidth: ShelfBrand.shelfPillBorderWidth * s)

            // Sloppr teardrop with optical size-scaled #050507 outer border (stroke first, fill over it = paint-order: stroke fill)
            let dropPath = ShelfIconPaths.scaled(ShelfIconPaths.slopprTeardrop(), by: dripScale * s, tx: dripX * s, ty: dripY * s)
            ctx.stroke(
                dropPath,
                with: .color(ShelfBrand.pillBlack),
                style: StrokeStyle(lineWidth: (opticalDripRim * 2) * s, lineJoin: .round)
            )
            let dropGrad = GraphicsContext.Shading.linearGradient(
                Gradient(colors: ShelfBrand.slopGradientColors),
                startPoint: CGPoint(x: (dripX + 18 * dripScale) * s, y: (dripY + 50 * dripScale) * s),
                endPoint: CGPoint(x: (dripX + 82 * dripScale) * s, y: (dripY + 50 * dripScale) * s)
            )
            ctx.fill(dropPath, with: dropGrad)
            let plusPath = ShelfIconPaths.scaled(ShelfIconPaths.slopprPlus(), by: dripScale * s, tx: dripX * s, ty: dripY * s)
            ctx.stroke(plusPath, with: .color(ShelfBrand.pillBlack), style: StrokeStyle(lineWidth: 9.5 * dripScale * s, lineCap: .round))

            // 3 Flagship Tool Logos inside the pill: Droppr (left), VidRippr (center), Deletr (right)
            let iconScale: CGFloat = 0.17 * s
            let iconY = (pillY + 6.5) * s

            // 1. Droppr (left, x = 19.5)
            let dtx = 19.5 * s
            for (rect, col) in [
                (CGRect(x: 33, y: 13, width: 34, height: 10), ShelfBrand.dropprLayerTop),
                (CGRect(x: 31, y: 27, width: 38, height: 10), ShelfBrand.dropprLayerMid),
                (CGRect(x: 29, y: 41, width: 42, height: 10), ShelfBrand.dropprLayerBot),
            ] {
                let p = ShelfIconPaths.scaled(Path(roundedRect: rect, cornerRadius: 5, style: .continuous), by: iconScale, tx: dtx, ty: iconY)
                ctx.fill(p, with: .color(col))
            }
            ctx.stroke(
                ShelfIconPaths.scaled(ShelfIconPaths.dropprCradle(), by: iconScale, tx: dtx, ty: iconY),
                with: .color(ShelfBrand.dropprBlue),
                style: StrokeStyle(lineWidth: 13 * iconScale, lineCap: .round, lineJoin: .round)
            )

            // 2. VidRippr (center, x = 41.5)
            let vtx = 41.5 * s
            ctx.fill(ShelfIconPaths.scaled(ShelfIconPaths.vidRipprTriangle(), by: iconScale, tx: vtx, ty: iconY), with: .color(ShelfBrand.vidRipprRed))
            ctx.fill(ShelfIconPaths.scaled(ShelfIconPaths.vidRipprBar(), by: iconScale, tx: vtx, ty: iconY), with: .color(ShelfBrand.vidRipprRed))

            // 3. Deletr (right, x = 63.5)
            let xtx = 63.5 * s
            ctx.fill(ShelfIconPaths.scaled(ShelfIconPaths.deletrSquircle(), by: iconScale, tx: xtx, ty: iconY), with: .color(ShelfBrand.deletrAmber))
            ctx.stroke(
                ShelfIconPaths.scaled(ShelfIconPaths.deletrCross(), by: iconScale, tx: xtx, ty: iconY),
                with: .color(ShelfBrand.pillBlack),
                style: StrokeStyle(lineWidth: 11 * iconScale, lineCap: .round)
            )
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
