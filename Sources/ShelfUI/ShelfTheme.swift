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
    public static let cardFill = Color.white.opacity(0.07)
    public static let rowFill = Color.white.opacity(0.08)
    public static let borderStroke = Color.white.opacity(0.13)
    public static let floatingFill = Color(red: 0.05, green: 0.05, blue: 0.06).opacity(0.95)
}

// MARK: - Slop Shelf Glyph -------------------------------------------------------

/// Minimal Dynamic Island / shelf glyph for the menu bar and empty states.
public struct ShelfLogoShape: Shape {
    public init() {}
    public func path(in r: CGRect) -> Path {
        var p = Path()
        let topBar = CGRect(x: r.minX + r.width * 0.08, y: r.minY + r.height * 0.14,
                            width: r.width * 0.84, height: r.height * 0.34)
        p.addRoundedRect(in: topBar, cornerSize: CGSize(width: topBar.height / 2, height: topBar.height / 2))
        let shelfBar = CGRect(x: r.minX + r.width * 0.20, y: r.minY + r.height * 0.64,
                              width: r.width * 0.60, height: r.height * 0.20)
        p.addRoundedRect(in: shelfBar, cornerSize: CGSize(width: shelfBar.height / 2, height: shelfBar.height / 2))
        return p
    }
}

public func makeShelfMenuBarIcon() -> NSImage {
    let img = NSImage(size: NSSize(width: 16, height: 16), flipped: true) { r in
        guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
        ctx.addPath(ShelfLogoShape().path(in: r.insetBy(dx: 0.5, dy: 0.5)).cgPath)
        ctx.fillPath()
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
    public let action: () -> Void

    public init(_ title: String, symbol: String? = nil, tint: Color? = nil, action: @escaping () -> Void) {
        self.title = title
        self.symbol = symbol
        self.tint = tint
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
            .padding(.horizontal, 12)
            .frame(height: 26)
            .shelfGlass(Capsule(), tint: tint)
            .contentShape(Capsule())
        }
        .buttonStyle(ShelfPressStyle())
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

public struct ShelfErrorBanner: View {
    public let message: String
    public var onReport: (() -> Void)?

    public init(_ message: String, onReport: (() -> Void)? = nil) {
        self.message = message
        self.onReport = onReport
    }

    public var body: some View {
        VStack(spacing: 6) {
            Text(message)
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(ShelfTheme.errorCoral)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            if let onReport {
                Button(action: onReport) {
                    Label("Report this error on GitHub", systemImage: "ladybug")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
    }
}

// MARK: - Status Badges & Closed Progress Bars -----------------------------------

public struct ShelfBadgeView: View {
    public let badge: ShelfBadge
    public init(badge: ShelfBadge) { self.badge = badge }

    public var body: some View {
        switch badge {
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
                Capsule().fill(Color.white.opacity(0.22))
                switch badge {
                case .progress(.some(let f)):
                    Capsule()
                        .fill(Color.blue)
                        .frame(width: max(w * CGFloat(min(max(f, 0), 1)), 3))
                        .animation(.linear(duration: 0.25), value: f)
                case .progress(.none):
                    TimelineView(.animation(minimumInterval: 1 / 30)) { t in
                        let x = (sin(t.date.timeIntervalSinceReferenceDate * 2.6) + 1) / 2
                        Capsule().fill(Color.blue).frame(width: w * 0.3).offset(x: w * 0.7 * CGFloat(x))
                    }
                case .ready, .live:
                    Capsule().fill(Color.blue)
                case .done:
                    Capsule().fill(Color.green)
                case .failed:
                    Capsule().fill(Color.red)
                }
            }
        }
        .frame(height: 3)
    }
}
