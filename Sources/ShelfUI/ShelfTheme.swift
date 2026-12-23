import AppKit
import ShelfCore
import SwiftUI

// MARK: - Design Tokens ----------------------------------------------------------

public enum ShelfTheme {
    public static let bodyInsets = EdgeInsets(top: 8, leading: 18, bottom: 16, trailing: 18)
    public static let cardRadius: CGFloat = 14
    public static let floatingIslandRadius: CGFloat = 24
    public static let notchOpenRadius: CGFloat = 26

    public static let errorCoral = Color(red: 1, green: 0.45, blue: 0.42)
    public static let highlightBlue = Color(red: 0.45, green: 0.72, blue: 1)
    /// Reserved for "update available"; no badge or tool accent uses it.
    public static let updateGold = Color(red: 1, green: 0.84, blue: 0.25)
    public static let cardFill = Color.white.opacity(0.07)
    public static let rowFill = Color.white.opacity(0.08)
    public static let borderStroke = Color.white.opacity(0.13)
    public static let floatingFill = Color(red: 0.05, green: 0.05, blue: 0.06).opacity(0.95)
}

// MARK: - Slop Shelf Menu Bar Template Icon --------------------------------------

/// Crisp 16×16pt monochrome template icon for the macOS menu bar:
/// Unbroken Dynamic Island pill + S-curve Sloppr teardrop with true alpha punch-outs
/// so the real macOS menu bar wallpaper shines straight through the 3 dots and `+`.
public func makeShelfMenuBarIcon() -> NSImage {
    let img = NSImage(size: NSSize(width: 16, height: 16), flipped: true) { r in
        guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
        let s = min(r.width, r.height) / 16.0
        let pillH: CGFloat = 5.6
        let dropScale: CGFloat = ShelfBrand.shelfDripScale * 0.19
        let gap: CGFloat = ShelfBrand.shelfDripGap * 0.19
        let dropH: CGFloat = 84 * dropScale
        let totalH = pillH + gap + dropH
        let pillY = (16 - totalH) / 2
        let dropX = 8 - 50 * dropScale
        let dropY = pillY + pillH + gap - 8 * dropScale

        ctx.setFillColor(NSColor.black.cgColor)
        let pill = CGPath(
            roundedRect: CGRect(x: 1 * s, y: pillY * s, width: 14 * s, height: pillH * s),
            cornerWidth: 2.8 * s,
            cornerHeight: 2.8 * s,
            transform: nil
        )
        ctx.addPath(pill)
        ctx.fillPath()

        var tDrop = CGAffineTransform(translationX: dropX * s, y: dropY * s).scaledBy(x: dropScale * s, y: dropScale * s)
        if let dropCG = ShelfIconPaths.slopprTeardrop().cgPath.copy(using: &tDrop) {
            ctx.addPath(dropCG)
            ctx.fillPath()
        }

        // True transparent alpha cutouts (zero black fill, zero black outline)
        ctx.setBlendMode(.clear)
        let dotY = (pillY + pillH / 2) * s
        let dotR = 1.05 * s
        for cx in [4.4, 8.0, 11.6] as [CGFloat] {
            ctx.fillEllipse(in: CGRect(x: cx * s - dotR, y: dotY - dotR, width: dotR * 2, height: dotR * 2))
        }
        var tPlus = CGAffineTransform(translationX: dropX * s, y: dropY * s).scaledBy(x: dropScale * s, y: dropScale * s)
        if let plusCG = ShelfIconPaths.slopprPlus().cgPath.copy(using: &tPlus) {
            ctx.setStrokeColor(NSColor.black.cgColor)
            ctx.setLineWidth(11 * dropScale * s)
            ctx.setLineCap(.round)
            ctx.addPath(plusCG)
            ctx.strokePath()
        }
        return true
    }
    img.isTemplate = true
    img.accessibilityDescription = ShelfConfig.appName
    return img
}

// MARK: - Surface & Glass Modifiers ----------------------------------------------

public extension View {
    /// Liquid Glass on macOS 26+, crisp translucent dark fill on macOS 13–15.
    /// Tinted buttons stay solid colour so accent hues aren't washed out.
    @ViewBuilder
    func shelfGlass<S: Shape>(_ shape: S, tint: Color? = nil) -> some View {
        if let tint {
            self.background(shape.fill(tint))
        } else if #available(macOS 26, *) {
            self.background(shape.fill(Color.white.opacity(0.10)))
                .glassEffect(.regular.interactive(), in: shape)
        } else {
            self.background(shape.fill(Color.white.opacity(0.14)))
                .overlay(shape.stroke(Color.white.opacity(0.10), lineWidth: 0.75))
        }
    }
}

// MARK: - Controls ---------------------------------------------------------------

/// Switch that stays blue when on even when another app is frontmost.
public struct ShelfSwitchStyle: ToggleStyle {
    public init() {}
    public func makeBody(configuration c: Configuration) -> some View {
        Button {
            withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) { c.isOn.toggle() }
        } label: {
            HStack(spacing: 8) {
                c.label
                Capsule()
                    .fill(c.isOn ? Color.blue : Color.white.opacity(0.2))
                    .frame(width: 34, height: 20)
                    .overlay(alignment: c.isOn ? .trailing : .leading) {
                        Circle().fill(.white).padding(2)
                    }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(c.isOn ? "On" : "Off")
    }
}

public struct ShelfPressStyle: ButtonStyle {
    public init() {}
    public func makeBody(configuration c: Configuration) -> some View {
        c.label
            .scaleEffect(c.isPressed ? 0.92 : 1)
            .opacity(c.isPressed ? 0.82 : 1)
            .animation(.easeOut(duration: 0.12), value: c.isPressed)
    }
}

public struct ShelfRoundButton: View {
    public let symbol: String
    public let name: String
    public var tint: Color?
    public var size: CGFloat
    public let action: () -> Void

    public init(symbol: String, name: String, tint: Color? = nil, size: CGFloat = 36, action: @escaping () -> Void) {
        self.symbol = symbol
        self.name = name
        self.tint = tint
        self.size = size
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size * 0.42, weight: .semibold))
                .foregroundColor(.white)
                .frame(width: size, height: size)
                .shelfGlass(Circle(), tint: tint)
                .contentShape(Circle())
        }
        .buttonStyle(ShelfPressStyle())
        .help(name)
        .accessibilityLabel(name)
    }
}

public struct ShelfCapsuleLabel: View {
    public let title: String
    public var chevron: Bool

    public init(title: String, chevron: Bool = true) {
        self.title = title
        self.chevron = chevron
    }

    public var body: some View {
        HStack(spacing: 4) {
            Text(title).lineLimit(1)
            if chevron {
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundColor(.secondary)
            }
        }
        .font(.system(size: 11.5, weight: .medium))
        .foregroundColor(.white)
        .padding(.horizontal, 10)
        .frame(height: 26)
        .shelfGlass(Capsule())
        .contentShape(Capsule())
    }
}

public struct ShelfCapsuleButton: View {
    public let title: String
    public var symbol: String?
    public var tint: Color?
    public var minWidth: CGFloat?
    public let action: () -> Void

    public init(_ title: String, symbol: String? = nil, tint: Color? = nil, minWidth: CGFloat? = nil, action: @escaping () -> Void) {
        self.title = title
        self.symbol = symbol
        self.tint = tint
        self.minWidth = minWidth
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let symbol {
                    Image(systemName: symbol).font(.system(size: 11, weight: .semibold))
                }
                Text(title).lineLimit(1)
            }
            .font(.system(size: 11.5, weight: .medium))
            .foregroundColor(.white)
            .padding(.horizontal, minWidth == nil ? 12 : 8)
            .frame(minWidth: minWidth, minHeight: 26, maxHeight: 26)
            .shelfGlass(Capsule(), tint: tint)
            .contentShape(Capsule())
        }
        .buttonStyle(ShelfPressStyle())
    }
}

/// Uniform icon-only capsule button with tooltip and accessibility label (used in Settings rows & footer bars).
public struct ShelfSymbolButton: View {
    public let symbol: String
    public let tooltip: String
    public var tint: Color?
    public var width: CGFloat
    public var height: CGFloat
    public var busy: Bool
    public let action: () -> Void

    public init(
        symbol: String,
        tooltip: String,
        tint: Color? = nil,
        width: CGFloat = 34,
        height: CGFloat = 26,
        busy: Bool = false,
        action: @escaping () -> Void
    ) {
        self.symbol = symbol
        self.tooltip = tooltip
        self.tint = tint
        self.width = width
        self.height = height
        self.busy = busy
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            Group {
                if busy {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: symbol)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(.white)
                }
            }
            .frame(width: width, height: height)
            .shelfGlass(Capsule(), tint: tint)
            .contentShape(Capsule())
        }
        .buttonStyle(ShelfPressStyle())
        .help(tooltip)
        .accessibilityLabel(tooltip)
    }
}

/// Consistent red circle-with-slash remove button used across Slop Store, Your Slop Shelf, My Slop, and Tool Settings.
public struct ShelfRemoveButton: View {
    public let tooltip: String
    public var width: CGFloat
    public let action: () -> Void

    public init(tooltip: String = "Remove Tool", width: CGFloat = 34, action: @escaping () -> Void) {
        self.tooltip = tooltip
        self.width = width
        self.action = action
    }

    public var body: some View {
        ShelfSymbolButton(
            symbol: "nosign",
            tooltip: tooltip,
            tint: Color.red.opacity(0.72),
            width: width,
            height: 26,
            action: action
        )
    }
}

/// Subtle capsule showing a tool's or Slop Shelf's maturity (`Beta (should work)` / `Alpha (might work)`).
public struct ShelfMaturityBadge: View {
    public let maturity: ShelfMaturity

    public init(_ maturity: ShelfMaturity) {
        self.maturity = maturity
    }

    private var fg: Color {
        switch maturity {
        case .beta: return ShelfTheme.highlightBlue
        case .alpha: return .orange
        case .stable: return .green
        }
    }

    private var bg: Color {
        switch maturity {
        case .beta: return Color.blue.opacity(0.18)
        case .alpha: return Color.orange.opacity(0.16)
        case .stable: return Color.green.opacity(0.18)
        }
    }

    public var body: some View {
        Text(maturity.label)
            .font(.system(size: 9.5, weight: .semibold))
            .foregroundColor(fg)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 6)
            .padding(.vertical, 1.5)
            .background(Capsule().fill(bg))
            .help(maturity.helpText)
    }
}

/// Purple Sloppr accent colour used for in-development / in-test tools mounted from Sloppr.
/// Distinct from blue (running), white/grey (idle), red (error), and green (done/ready).
public extension ShelfTheme {
    static let slopprDevColor = Color.purple
}

/// Sloppr-purple capsule indicating a draft mounted live on the shelf while testing.
public struct ShelfDevBadge: View {
    public var compact: Bool

    public init(compact: Bool = false) {
        self.compact = compact
    }

    public var body: some View {
        Text(compact ? "TEST" : "In Test")
            .font(.system(size: compact ? 8.5 : 9.5, weight: .bold, design: compact ? .monospaced : .default))
            .foregroundColor(ShelfTheme.slopprDevColor)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, compact ? 4.5 : 6)
            .padding(.vertical, compact ? 1 : 1.5)
            .background(Capsule().fill(ShelfTheme.slopprDevColor.opacity(0.22)))
            .overlay(Capsule().stroke(ShelfTheme.slopprDevColor.opacity(0.45), lineWidth: 0.6))
            .help("Sloppr Test Build — live draft mounted for testing")
    }
}

/// Sloppr-purple tag that tells personal tools apart from the built-in ones.
public struct ShelfMySlopBadge: View {
    public init() {}

    public var body: some View {
        Text("My Slop")
            .font(.system(size: 9.5, weight: .semibold))
            .foregroundColor(ShelfTheme.slopprDevColor)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 6)
            .padding(.vertical, 1.5)
            .background(Capsule().fill(ShelfTheme.slopprDevColor.opacity(0.22)))
            .help("A personal tool, not one of Slop Shelf's own")
    }
}

/// Clean Apple macOS Settings–style row: left-aligned label, right-aligned uniform control or symbol button.
public struct ShelfSettingsRow<Control: View>: View {
    public let label: String
    public var detail: String?
    @ViewBuilder public let control: () -> Control

    public init(_ label: String, detail: String? = nil, @ViewBuilder control: @escaping () -> Control) {
        self.label = label
        self.detail = detail
        self.control = control
    }

    public var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(label)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(.white)
                if let detail, !detail.isEmpty {
                    Text(detail)
                        .font(.system(size: 10.5))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            control()
        }
        .frame(minHeight: 26)
        .accessibilityElement(children: .combine)
    }
}

public struct ShelfCapsuleMenu<Items: View>: View {
    public let title: String
    public let name: String
    @ViewBuilder public var items: () -> Items

    public init(title: String, name: String, @ViewBuilder items: @escaping () -> Items) {
        self.title = title
        self.name = name
        self.items = items
    }

    public var body: some View {
        Menu { items() } label: { ShelfCapsuleLabel(title: title) }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .help(name)
            .accessibilityLabel(name)
    }
}

public enum ShelfBannerStyle: Equatable, Sendable {
    case info
    case success
    case warning
    case error

    public var symbol: String {
        switch self {
        case .info: return "info.circle.fill"
        case .success: return "checkmark.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .error: return "exclamationmark.circle.fill"
        }
    }

    public var accentColor: Color {
        switch self {
        case .info: return ShelfTheme.highlightBlue
        case .success: return .green
        case .warning: return .orange
        case .error: return ShelfTheme.errorCoral
        }
    }

    public var textColor: Color {
        switch self {
        case .error: return ShelfTheme.errorCoral
        case .info, .success, .warning: return .white
        }
    }

    public var backgroundFill: Color {
        switch self {
        case .info: return Color.blue.opacity(0.15)
        case .success: return Color.green.opacity(0.14)
        case .warning: return Color.orange.opacity(0.15)
        case .error: return Color.red.opacity(0.14)
        }
    }

    public var borderStroke: Color {
        switch self {
        case .info: return Color.blue.opacity(0.26)
        case .success: return Color.green.opacity(0.25)
        case .warning: return Color.orange.opacity(0.26)
        case .error: return Color.red.opacity(0.26)
        }
    }
}

/// Consistent inline notification banner (info, success, warning, error) with a built-in dismiss button.
public struct ShelfBanner<Trailing: View, Footer: View>: View {
    public let message: String
    public let style: ShelfBannerStyle
    public var symbol: String?
    public var monospaced: Bool
    public var lineLimit: Int?
    public var dismissLabel: String
    public var onDismiss: (() -> Void)?
    @ViewBuilder public let trailing: () -> Trailing
    @ViewBuilder public let footer: () -> Footer

    public init(
        _ message: String,
        style: ShelfBannerStyle = .info,
        symbol: String? = nil,
        monospaced: Bool = false,
        lineLimit: Int? = nil,
        dismissLabel: String = "Dismiss notification",
        onDismiss: (() -> Void)? = nil,
        @ViewBuilder trailing: @escaping () -> Trailing,
        @ViewBuilder footer: @escaping () -> Footer
    ) {
        self.message = message
        self.style = style
        self.symbol = symbol
        self.monospaced = monospaced
        self.lineLimit = lineLimit
        self.dismissLabel = dismissLabel
        self.onDismiss = onDismiss
        self.trailing = trailing
        self.footer = footer
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: symbol ?? style.symbol)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(style.accentColor)
                    .padding(.top, 1.5)

                Text(message)
                    .font(monospaced ? .system(size: 11.5, design: .monospaced) : .system(size: 11.5, weight: .medium))
                    .foregroundColor(style.textColor)
                    .multilineTextAlignment(.leading)
                    .lineLimit(lineLimit)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)

                trailing()

                if let onDismiss {
                    Button(action: onDismiss) {
                        Image(systemName: "xmark")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundColor(.secondary)
                            .frame(width: 20, height: 20)
                            .background(Circle().fill(Color.white.opacity(0.08)))
                            .contentShape(Circle())
                    }
                    .buttonStyle(ShelfPressStyle())
                    .help(dismissLabel)
                    .accessibilityLabel(dismissLabel)
                }
            }

            footer()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(style.backgroundFill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(style.borderStroke, lineWidth: 0.75)
        )
    }
}

public extension ShelfBanner where Trailing == EmptyView, Footer == EmptyView {
    init(
        _ message: String,
        style: ShelfBannerStyle = .info,
        symbol: String? = nil,
        monospaced: Bool = false,
        lineLimit: Int? = nil,
        dismissLabel: String = "Dismiss notification",
        onDismiss: (() -> Void)? = nil
    ) {
        self.init(
            message,
            style: style,
            symbol: symbol,
            monospaced: monospaced,
            lineLimit: lineLimit,
            dismissLabel: dismissLabel,
            onDismiss: onDismiss,
            trailing: { EmptyView() },
            footer: { EmptyView() }
        )
    }
}

public extension ShelfBanner where Footer == EmptyView {
    init(
        _ message: String,
        style: ShelfBannerStyle = .info,
        symbol: String? = nil,
        monospaced: Bool = false,
        lineLimit: Int? = nil,
        dismissLabel: String = "Dismiss notification",
        onDismiss: (() -> Void)? = nil,
        @ViewBuilder trailing: @escaping () -> Trailing
    ) {
        self.init(
            message,
            style: style,
            symbol: symbol,
            monospaced: monospaced,
            lineLimit: lineLimit,
            dismissLabel: dismissLabel,
            onDismiss: onDismiss,
            trailing: trailing,
            footer: { EmptyView() }
        )
    }
}

/// Text links that open web pages, for banner footers (e.g. "View 1.4.0 release page ↗").
public struct ShelfLinkRow: View {
    public let links: [ShelfLink]

    public init(_ links: [ShelfLink]) { self.links = links }

    public var body: some View {
        if !links.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(links) { link in
                    Button { NSWorkspace.shared.open(link.url) } label: {
                        HStack(spacing: 4) {
                            Text(link.title).underline()
                            Image(systemName: "arrow.up.right").font(.system(size: 8.5, weight: .bold))
                        }
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(ShelfTheme.highlightBlue)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(link.url.absoluteString)
                    .accessibilityLabel("\(link.title), opens in your browser")
                }
            }
            .padding(.leading, 13)
        }
    }
}

/// The one-line "update available" notice shared by Slop Shelf and every tool. Information only: it opens Settings.
public struct ShelfUpdateNotice: View {
    public let name: String
    public let action: () -> Void

    public init(_ name: String, action: @escaping () -> Void) {
        self.name = name
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Circle().fill(ShelfTheme.updateGold).frame(width: 5, height: 5)
                Text("\(name) update available")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(ShelfTheme.updateGold)
                    .lineLimit(1)
                Image(systemName: "chevron.right")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundColor(ShelfTheme.updateGold.opacity(0.7))
            }
            .padding(.horizontal, 9)
            .frame(height: 20)
            .background(Capsule().fill(ShelfTheme.updateGold.opacity(0.12)))
            .contentShape(Capsule())
        }
        .buttonStyle(ShelfPressStyle())
        .padding(.top, 2)
        .help("Open Settings to update")
        .accessibilityLabel("\(name) update available. Opens Settings.")
    }
}

/// The Settings row where updates are installed, shared by Slop Shelf and every tool.
public struct ShelfUpdateRow: View {
    public let detail: String
    public var failed = false
    public let busy: Bool
    public let links: [ShelfLink]
    public let actionTitle: String
    public let action: () -> Void

    public init(detail: String, failed: Bool = false, busy: Bool, links: [ShelfLink], actionTitle: String = "Update", action: @escaping () -> Void) {
        self.detail = detail
        self.failed = failed
        self.busy = busy
        self.links = links
        self.actionTitle = actionTitle
        self.action = action
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .top, spacing: 7) {
                Circle().fill(ShelfTheme.updateGold).frame(width: 6, height: 6).padding(.top, 5)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Update available")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(ShelfTheme.updateGold)
                    Text(detail)
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundColor(failed ? ShelfTheme.errorCoral : .secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                ShelfCapsuleButton(busy ? "Updating…" : actionTitle, tint: .blue, action: action)
                    .disabled(busy)
            }
            ShelfLinkRow(links)
        }
        .padding(9)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(ShelfTheme.updateGold.opacity(0.08)))
    }
}

/// Consistent dismissible inline error card (Soft Coral Red text on 14% red fill).
public struct ShelfErrorBanner: View {
    public let message: String
    public var onDismiss: (() -> Void)?
    public var onReport: (() -> Void)?

    public init(_ message: String, onDismiss: (() -> Void)? = nil, onReport: (() -> Void)? = nil) {
        self.message = message
        self.onDismiss = onDismiss
        self.onReport = onReport
    }

    public var body: some View {
        ShelfBanner(
            message,
            style: .error,
            dismissLabel: "Dismiss error",
            onDismiss: onDismiss,
            trailing: { EmptyView() },
            footer: {
                if let onReport {
                    Button(action: onReport) {
                        Label("Report this error on GitHub", systemImage: "ladybug")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(.secondary)
                    }
                    .buttonStyle(.plain)
                    .padding(.leading, 20)
                }
            }
        )
    }
}

// MARK: - Status Badges & Closed Progress Bars -----------------------------------

public struct ShelfBadgeView: View {
    public let badge: ShelfBadge
    public init(badge: ShelfBadge) { self.badge = badge }

    public var body: some View {
        switch badge {
        case .recording:
            TimelineView(.animation(minimumInterval: 1 / 20)) { t in
                let pulse = 0.55 + 0.45 * ((sin(t.date.timeIntervalSinceReferenceDate * 4.2) + 1) / 2)
                Circle()
                    .fill(Color(red: 1, green: 0.27, blue: 0.23))
                    .frame(width: 9, height: 9)
                    .opacity(pulse)
                    .shadow(color: Color(red: 1, green: 0.23, blue: 0.19).opacity(0.75 * pulse), radius: 4)
            }
            .frame(width: 14, height: 14)
        case .progress(let f):
            ZStack {
                Circle().stroke(Color.white.opacity(0.25), lineWidth: 2.5)
                TimelineView(.animation(minimumInterval: 1 / 30, paused: f != nil)) { t in
                    Circle()
                        .trim(from: 0, to: CGFloat(max(f ?? 0.25, 0.03)))
                        .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                        .rotationEffect(.degrees(f != nil ? -90 : t.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1) * 360))
                }
            }
            .frame(width: 14, height: 14)
        case .ready:
            Image(systemName: "arrow.down.circle.fill").foregroundColor(.blue).font(.system(size: 15))
        case .done:
            Image(systemName: "checkmark.circle.fill").foregroundColor(.green).font(.system(size: 15))
        case .failed:
            Image(systemName: "exclamationmark.circle.fill").foregroundColor(.red).font(.system(size: 15))
        case .live:
            Image(systemName: "waveform").foregroundColor(.blue).font(.system(size: 13))
        }
    }
}

public struct ShelfTabProgressBar: View {
    public let badge: ShelfBadge
    public init(badge: ShelfBadge) { self.badge = badge }

    public var body: some View {
        GeometryReader { g in
            let w = g.size.width
            ZStack(alignment: .leading) {
                switch badge {
                case .recording:
                    Capsule().fill(Color(red: 1, green: 0.23, blue: 0.19).opacity(0.20))
                    TimelineView(.animation(minimumInterval: 1 / 30)) { t in
                        let phase = (sin(t.date.timeIntervalSinceReferenceDate * 2.15) + 1) / 2
                        let beamW = max(w * 0.36, 18)
                        Capsule()
                            .fill(
                                LinearGradient(
                                    colors: [
                                        Color(red: 1, green: 0.23, blue: 0.19).opacity(0.0),
                                        Color(red: 1, green: 0.27, blue: 0.23).opacity(0.65),
                                        Color(red: 1, green: 0.37, blue: 0.34),
                                        Color(red: 1, green: 0.27, blue: 0.23).opacity(0.65),
                                        Color(red: 1, green: 0.23, blue: 0.19).opacity(0.0)
                                    ],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )
                            .frame(width: beamW)
                            .shadow(color: Color(red: 1, green: 0.23, blue: 0.19).opacity(0.85), radius: 3)
                            .offset(x: (w - beamW) * CGFloat(phase))
                    }
                case .progress(.some(let f)):
                    Capsule().fill(Color.white.opacity(0.22))
                    Capsule()
                        .fill(Color.blue)
                        .frame(width: max(w * CGFloat(min(max(f, 0), 1)), 3))
                        .animation(.linear(duration: 0.25), value: f)
                case .progress(.none):
                    Capsule().fill(Color.white.opacity(0.22))
                    TimelineView(.animation(minimumInterval: 1 / 30)) { t in
                        let x = (sin(t.date.timeIntervalSinceReferenceDate * 2.6) + 1) / 2
                        Capsule().fill(Color.blue).frame(width: w * 0.3).offset(x: w * 0.7 * CGFloat(x))
                    }
                case .ready, .live:
                    Capsule().fill(Color.white.opacity(0.22))
                    Capsule().fill(Color.blue)
                case .done:
                    Capsule().fill(Color.white.opacity(0.22))
                    Capsule().fill(Color.green)
                case .failed:
                    Capsule().fill(Color.white.opacity(0.22))
                    Capsule().fill(Color.red)
                }
            }
        }
        .frame(height: 3)
    }
}
