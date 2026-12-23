import AppKit
import ShelfCore
import ShelfUI
import SlopWire
import SwiftUI
import UniformTypeIdentifiers

/// The whole tool: its screen, plus the shelf's own notes when the brain is starting, stuck or broken.
struct BrainToolView: View {
    @ObservedObject var tool: BrainTool
    @State private var targeted = false

    var body: some View {
        if tool.manifest.isDevelopment, case .folder(let folder) = tool.source, let id = DropInTool.draftID(fromDevToolID: tool.id) {
            VStack(spacing: 0) {
                droppable
                DraftBar(tool: tool, draftID: id, folder: folder)
            }
            .frame(width: tool.manifest.preferredSize.width)
        } else {
            droppable
        }
    }

    @ViewBuilder private var droppable: some View {
        if tool.takesFiles {
            screen.environment(\.filesOverTool, targeted).onDrop(of: [.fileURL], isTargeted: $targeted) { drop($0, on: tool) }
        } else {
            screen
        }
    }

    private var screen: some View {
        VStack(spacing: 10) {
            switch tool.status {
            case .notResponding:
                ShelfBanner("\(tool.manifest.name) isn't responding. The rest of your shelf is fine.", style: .warning, trailing: { restart })
            case .failed(let reason):
                ShelfBanner(reason, style: .error, trailing: { restart })
            default:
                if tool.restarted {
                    ShelfBanner("\(tool.manifest.name) stopped and was restarted.", style: .info)
                }
            }
            if let problem = tool.buildProblem {
                ShelfBanner(tool.main == nil ? problem : "The latest change doesn't work yet, so this is the previous version.\n\(problem)", style: .warning, lineLimit: 6)
            }
            if let main = tool.main {
                BrainNodeView(node: main, tool: tool)
            } else if tool.status == .preparing {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Getting \(tool.manifest.name) ready…").font(.system(size: 12)).foregroundColor(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 60)
            }
        }
        .padding(ShelfTheme.bodyInsets)
        .frame(width: tool.manifest.preferredSize.width)
    }

    private var restart: some View { ShelfCapsuleButton("Restart") { tool.restart() } }
}

/// The tool's own settings, then a switch for each thing a personal tool may ask to use.
struct BrainSettingsView: View {
    @ObservedObject var tool: BrainTool
    var body: some View {
        VStack(spacing: 10) {
            if let settings = tool.settings { BrainNodeView(node: settings, tool: tool) }
            ToolPermissionRows(tool: tool)
        }
    }
}

struct ToolPermissionRows: View {
    @ObservedObject var tool: BrainTool
    var body: some View {
        VStack(spacing: 10) {
            ForEach(tool.declared, id: \.kind) { need in
                ShelfSettingsRow("Allow \(need.kind.title)", detail: need.reason) {
                    Toggle("", isOn: Binding(get: { tool.choices.allowed.contains(need.kind) }, set: { tool.setAllowed(need.kind, $0) }))
                        .labelsHidden().toggleStyle(ShelfSwitchStyle())
                        .accessibilityLabel("Allow \(tool.manifest.name) to \(need.kind.use)")
                }
            }
        }
    }
}

public extension ShelfPermissionKind {
    /// Finishes “Allow Timr to …”.
    var use: String {
        switch self {
        case .microphone: return "use the microphone"
        case .screenRecording: return "record the screen and its sound"
        case .automation: return "control other apps"
        case .filesAndFolders: return "use your Desktop, Documents, Downloads and iCloud Drive folders and other disks"
        case .fullDiskAccess: return "read everything on this Mac"
        case .appManagement: return "change other apps"
        }
    }
}

private struct FilesOverTool: EnvironmentKey { static let defaultValue = false }
private extension EnvironmentValues {
    /// True while files are being dragged over the tool, so its drop area can light up.
    var filesOverTool: Bool { get { self[FilesOverTool.self] } set { self[FilesOverTool.self] = newValue } }
}

@MainActor private func drop(_ providers: [NSItemProvider], on tool: BrainTool) -> Bool {
    Task { @MainActor in
        var urls: [URL] = []
        for p in providers where p.canLoadObject(ofClass: URL.self) {
            let url: URL? = await withCheckedContinuation { c in _ = p.loadObject(ofClass: URL.self) { u, _ in c.resume(returning: u) } }
            if let url { urls.append(url) }
        }
        if !urls.isEmpty { _ = tool.handle(.files(urls)) }
    }
    return true
}

/// Draws one node and everything inside it, using the shelf's own controls.
struct BrainNodeView: View {
    let node: SlopNode
    let tool: BrainTool
    @Environment(\.filesOverTool) private var filesOver
    @Environment(\.multilineTextAlignment) private var multiline

    @ViewBuilder var body: some View {
        // Left bare, a spacer takes only the room that's left over. Wrapped, it takes an equal share and cuts buttons short.
        if node.kind == "spacer" { Spacer(minLength: 4) } else {
            decorated.disabled(node.disabled == true).opacity(node.disabled == true ? 0.5 : 1)
        }
    }

    /// Kinds that are only clickable when the brain asks for it.
    @ViewBuilder private var tappable: some View {
        if node.live == true, node.files == nil, ["tile", "card", "row", "column", "picture"].contains(node.kind) {
            Button(action: tap) { content.contentShape(Rectangle()) }.buttonStyle(ShelfPressStyle())
        } else {
            content
        }
    }

    @ViewBuilder private var decorated: some View {
        let base = tappable
            .frame(width: node.width.map { CGFloat($0) })
            .frame(maxWidth: node.fill == true ? .infinity : nil, alignment: Alignment(horizontal: alignment, vertical: .center))
            .overlay {
                if let files = node.files, node.kind != "text" {
                    ShelfFileDragSource(
                        urls: files.map { URL(fileURLWithPath: $0) },
                        onBegan: { tool.dragBegan() },
                        onFinished: { tool.dragEnded(node.id, accepted: $0) }
                    )
                }
            }
            .overlay(alignment: .topTrailing) {
                if let name = node.remove { BrainRemoveButton(name: name) { tool.event(node.id, "remove") } }
            }
        if let items = node.menu {
            base.help(node.help ?? "").contextMenu { BrainMenuItems(items: items, tool: tool) }
        } else if let help = node.help {
            base.help(help)
        } else {
            base
        }
    }

    private var kids: some View {
        ForEach(node.children ?? []) { BrainNodeView(node: $0, tool: tool) }
    }

    private func tap() { tool.event(node.id, "tap") }
    private var tint: Color? { brainColour(node.tint) }

    @ViewBuilder private var content: some View {
        switch node.kind {
        // Layout
        case "column":
            VStack(alignment: alignment, spacing: node.spacing ?? 10) { kids }
                .multilineTextAlignment(alignment == .leading ? .leading : alignment == .trailing ? .trailing : .center)
                .frame(maxWidth: .infinity, alignment: Alignment(horizontal: alignment, vertical: .center))
        case "row":
            HStack(spacing: node.spacing ?? 8) { kids }
        case "card":
            VStack(alignment: alignment, spacing: node.spacing ?? 8) { kids }
                .padding(.horizontal, node.style == "compact" ? 9 : 12).padding(.vertical, node.style == "compact" ? 6 : 10)
                .frame(maxWidth: .infinity, alignment: Alignment(horizontal: alignment, vertical: .center))
                .background(RoundedRectangle(cornerRadius: node.style == "compact" ? 10 : ShelfTheme.cardRadius, style: .continuous)
                    .fill(node.on == true && filesOver ? Color.blue.opacity(0.14) : tint.map { $0.opacity(0.18) } ?? ShelfTheme.cardFill))
                .overlay(RoundedRectangle(cornerRadius: ShelfTheme.cardRadius, style: .continuous)
                    .stroke(node.on == true && filesOver ? Color.blue.opacity(0.7) : .clear, lineWidth: 1.2))
        case "grid":
            LazyVGrid(columns: [GridItem(.adaptive(minimum: node.min ?? 94), spacing: node.spacing ?? 8)], spacing: node.spacing ?? 8) { kids }
        case "tile":
            BrainTile { VStack(spacing: node.spacing ?? 4) { kids } }
        case "scroll":
            ScrollView(.vertical) { LazyVStack(spacing: node.spacing ?? 5) { kids } }
                .frame(maxHeight: node.size ?? 160)
        case "strip":
            ScrollView(.horizontal, showsIndicators: false) { HStack(spacing: node.spacing ?? 6) { kids } }
        case "divider": Divider()
        case "setting": ShelfSettingsRow(node.text ?? "", detail: node.detail) { HStack(spacing: 6) { kids } }

        // Showing things
        case "text": text
        case "symbol" where node.style == "boxed":
            Image(systemName: node.symbol ?? "questionmark").font(.system(size: node.size ?? 10, weight: .bold)).foregroundColor(.white)
                .frame(width: 24, height: 24)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill((tint ?? .white).opacity(0.32)))
        case "symbol":
            Image(systemName: node.symbol ?? "questionmark").font(.system(size: node.size ?? 14, weight: .semibold)).foregroundColor(tint ?? .white)
        case "banner":
            ShelfBanner(
                node.text ?? "", style: bannerStyle, symbol: node.symbol, monospaced: node.mono == true, lineLimit: node.lines,
                dismissLabel: node.style == "error" ? "Dismiss error" : "Dismiss notice",
                onDismiss: node.live == true ? tap : nil,
                trailing: { kids },
                footer: {
                    if node.report == true {
                        Button { tool.event(node.id, "report") } label: {
                            Label("Report this error on GitHub", systemImage: "ladybug").font(.system(size: 11, weight: .medium)).foregroundColor(.secondary)
                        }
                        .buttonStyle(.plain).padding(.leading, 20)
                    }
                }
            )
        case "permission":
            if let kind = ShelfPermissionKind(rawValue: node.symbol ?? "") {
                ShelfPermissionCallout(
                    kind: kind, toolName: tool.manifest.name, why: node.text ?? "", optional: node.on == true, style: bannerStyle,
                    retryTitle: node.detail, onRetry: tap, onDismiss: { tool.event(node.id, "dismiss") }
                )
            }
        case "tag":
            HStack(spacing: 3) {
                if let s = node.symbol { Image(systemName: s) }
                Text(node.text ?? "")
            }
            .font(.system(size: 9, weight: .semibold))
            .foregroundColor(tint ?? .white)
            .padding(.horizontal, 5.5).padding(.vertical, 1.5)
            .background(Capsule().fill((tint ?? .white).opacity(0.2)))
            .fixedSize()
        case "status":
            if let badge = BrainTool.badge(SlopBadge(kind: node.style ?? "", text: node.text, value: node.value)) { ShelfBadgeView(badge: badge).frame(width: 18) }
        case "toolicon": tool.makeIconView(size: node.size ?? 28)
        case "progress":
            if let v = node.value { ProgressView(value: min(max(v, 0), 1)).tint(tint ?? .blue) }
            else if node.style == "bar" { ProgressView().progressViewStyle(.linear) }
            else { ProgressView().controlSize(.small) }
        case "dial": BrainDial(node: node, tint: tint ?? .blue)
        case "clock":
            TimelineView(.periodic(from: Date(timeIntervalSince1970: node.until ?? node.from ?? 0), by: 1)) { t in
                Text(clockText(node, at: t.date)).font(.system(size: node.size ?? 20, weight: .semibold)).monospacedDigit()
            }
        case "picture": BrainPicture(source: node.url ?? "", width: node.width ?? node.size ?? 60, height: node.size ?? 60)
        case "fileicon": ShelfFileThumbnail(path: node.url ?? "", size: node.size ?? 44)

        // Controls
        case "button" where node.style == "plain":
            Button(action: tap) {
                Text(node.text ?? "").font(.system(size: node.size ?? 11, weight: .medium)).foregroundColor(tint ?? .secondary).contentShape(Rectangle())
            }.buttonStyle(.plain)
        case "button": ShelfCapsuleButton(node.text ?? "", symbol: node.symbol, tint: tint, minWidth: node.width.map { CGFloat($0) }, action: tap).keyboardShortcut(node.main == true ? .defaultAction : nil)
        case "iconbutton" where node.style == "plain":
            Button(action: tap) {
                Image(systemName: node.symbol ?? "questionmark").font(.system(size: node.size ?? 11, weight: .semibold)).foregroundColor(tint ?? .secondary)
                    .frame(width: 22, height: 22).contentShape(Rectangle())
            }.buttonStyle(.plain).help(node.text ?? "").accessibilityLabel(node.text ?? "")
        case "iconbutton" where node.size != nil:
            ShelfRoundButton(symbol: node.symbol ?? "questionmark", name: node.text ?? "", tint: tint, size: node.size ?? 32, action: tap)
                .keyboardShortcut(node.main == true ? .defaultAction : nil)
        case "pills":
            HStack(spacing: 5) {
                ForEach(node.children ?? []) { o in
                    Button { tool.event(o.id, "tap") } label: {
                        HStack(spacing: 4) {
                            if let s = o.symbol { Image(systemName: s).font(.system(size: 9)).foregroundColor(.yellow) }
                            Text(o.text ?? "").lineLimit(1).fixedSize()
                        }
                            .font(.system(size: 10.5, weight: o.on == true ? .semibold : .medium))
                            .foregroundColor(o.on == true ? .white : .secondary)
                            .padding(.horizontal, 8).frame(height: 20)
                            .background(Capsule().fill(Color.white.opacity(o.on == true ? 0.16 : 0.05)))
                    }.buttonStyle(.plain)
                }
            }
        case "playbar": BrainPlaybackBar(node: node, tool: tool)
        case "equaliser": BrainEqualiser(playing: node.on == true, colour: tint ?? .white)
        case "iconbutton": ShelfSymbolButton(symbol: node.symbol ?? "questionmark", tooltip: node.text ?? "", tint: tint, action: tap)
        case "textbox": BrainTextBox(node: node, tool: tool)
        case "slider": BrainSlider(node: node, tool: tool)
        case "toggle": BrainToggle(node: node, tool: tool)
        case "choice" where node.style == "columns": BrainColumnMenu(node: node, tool: tool)
        case "choice":
            ShelfCapsuleMenu(title: node.text ?? "", name: node.detail ?? "") { BrainMenuItems(items: node.children ?? [], tool: tool) }
        case "droparea": BrainDropArea(node: node, tool: tool) { kids }

        // From a newer kit than this shelf: show what's inside rather than nothing
        default: VStack(spacing: 8) { kids }
        }
    }

    private var alignment: HorizontalAlignment {
        switch node.align {
        case "leading": return .leading
        case "trailing": return .trailing
        default: return .center
        }
    }

    private var bannerStyle: ShelfBannerStyle {
        switch node.style {
        case "success": return .success
        case "warning": return .warning
        case "error": return .error
        default: return .info
        }
    }

    private var text: some View {
        let t = Text(node.text ?? ""), caption = node.style == "caption", number = node.style == "number"
        let font: Font
        switch node.style {
        case "title": font = .system(size: node.size ?? 14, weight: .semibold)
        case "caption": font = .system(size: node.size ?? 11, weight: node.bold == true ? .semibold : .regular)
        case "number": font = .system(size: node.size ?? 12, weight: .medium).monospacedDigit()
        case "mono": font = .system(size: node.size ?? 11, design: .monospaced)
        default: font = .system(size: node.size ?? 12.5, weight: node.bold == true ? .semibold : .regular)
        }
        return t.font(font)
            .foregroundColor(tint ?? (caption ? .secondary : .white))
            .multilineTextAlignment(node.align == "trailing" ? .trailing : node.align == "leading" ? .leading : multiline)
            .truncationMode(node.cut == "middle" ? .middle : .tail)
            .lineLimit(node.lines ?? (number ? 1 : nil))
            .fixedSize(horizontal: number, vertical: node.lines == nil)
            // Shortened text gets the free space before a Spacer does
            .layoutPriority(node.lines == nil || node.fill == true ? 0 : 1)
    }
}

func brainColour(_ name: String?) -> Color? {
    switch name {
    case "blue": return .blue
    case "red": return ShelfAccent.red.color
    case "green": return .green
    case "orange": return .orange
    case "purple": return .purple
    case "pink": return .pink
    case "teal": return .teal
    case "indigo": return .indigo
    case "yellow": return .yellow
    case "white": return .white
    case "grey": return .secondary
    default: return nil
    }
}

func clockText(_ node: SlopNode, at now: Date) -> String {
    let t = now.timeIntervalSince1970
    let seconds = Int(node.until.map { max(0, ($0 - t).rounded(.up)) } ?? max(0, t - (node.from ?? t)))
    return seconds >= 3600
        ? String(format: "%d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
        : String(format: "%d:%02d", seconds / 60, seconds % 60)
}

private struct BrainMenuItems: View {
    let items: [SlopNode]
    let tool: BrainTool
    var body: some View {
        ForEach(items) { item in
            if item.kind == "divider" { Divider() } else {
                Button { tool.event(item.id, "tap") } label: {
                    if item.on == true { Label(item.text ?? "", systemImage: "checkmark") } else { Text(item.text ?? "") }
                }
            }
        }
    }
}

private struct BrainRemoveButton: View {
    let name: String
    let action: () -> Void
    @State private var hovering = false
    var body: some View {
        // Watches the whole tile without catching clicks or drags meant for it
        ZStack(alignment: .topTrailing) {
            HoverWatcher { hovering = $0 }
            Button(action: action) {
                Image(systemName: "xmark.circle.fill").font(.system(size: 13)).foregroundColor(.white.opacity(0.85))
                    .background(Circle().fill(Color.black.opacity(0.6)))
            }
            .buttonStyle(.plain).padding(3).help(name).accessibilityLabel(name)
            .opacity(hovering ? 1 : 0).allowsHitTesting(hovering)
        }
    }
}

private struct HoverWatcher: NSViewRepresentable {
    let changed: (Bool) -> Void
    func makeNSView(context: Context) -> Watcher { let w = Watcher(); w.changed = changed; return w }
    func updateNSView(_ v: Watcher, context: Context) { v.changed = changed }
    final class Watcher: NSView {
        var changed: (Bool) -> Void = { _ in }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        }
        override func mouseEntered(with event: NSEvent) { changed(true) }
        override func mouseExited(with event: NSEvent) { changed(false) }
    }
}

/// A drop-down whose options line up in columns, which SwiftUI menus can't do.
private struct BrainColumnMenu: View {
    let node: SlopNode
    let tool: BrainTool
    @StateObject private var menu = Controller()

    var body: some View {
        Button { menu.show(node.children ?? []) { tool.event($0, "tap") } } label: { ShelfCapsuleLabel(title: node.text ?? "") }
            .buttonStyle(.plain)
            .background(Anchor(view: menu.anchor))
            .fixedSize()
            .help(node.detail ?? "")
            .accessibilityLabel("\(node.detail ?? ""): \(node.text ?? "")")
    }

    private struct Anchor: NSViewRepresentable {
        let view: NSView
        func makeNSView(context: Context) -> NSView { view }
        func updateNSView(_ v: NSView, context: Context) {}
    }

    @MainActor final class Controller: NSObject, ObservableObject {
        let anchor = NSView()
        private var pick: (String) -> Void = { _ in }

        func show(_ all: [SlopNode], pick: @escaping (String) -> Void) {
            self.pick = pick
            let chosen = all.filter { $0.on == true }, menu = NSMenu()
            menu.autoenablesItems = false
            menu.appearance = NSAppearance(named: .darkAqua)
            let style = columns(all.map { $0.cells ?? [] })
            for (i, o) in (chosen + all.filter { $0.on != true }).enumerated() {
                let selected = o.on == true
                let item = NSMenuItem(title: o.text ?? "", action: #selector(picked(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = o.id
                item.state = selected ? .on : .off
                item.attributedTitle = NSAttributedString(string: (o.cells ?? []).joined(separator: "\t"), attributes: [.font: font(selected), .paragraphStyle: style])
                item.setAccessibilityLabel((o.text ?? "") + (selected ? ", selected" : ""))
                menu.addItem(item)
                if i == 0, !chosen.isEmpty, all.count > 1 { menu.addItem(.separator()) }
            }
            menu.popUp(positioning: nil, at: NSPoint(x: 0, y: anchor.isFlipped ? anchor.bounds.maxY + 4 : -4), in: anchor)
        }

        @objc private func picked(_ item: NSMenuItem) { if let id = item.representedObject as? String { pick(id) } }
        private func font(_ selected: Bool) -> NSFont { .monospacedDigitSystemFont(ofSize: 13, weight: selected ? .bold : .regular) }

        /// Columns that are all numbers line up on the right.
        private func columns(_ rows: [[String]]) -> NSParagraphStyle {
            var x: CGFloat = 0, stops: [NSTextTab] = []
            for c in 0..<(rows.map(\.count).min() ?? 0) {
                let cells = rows.map { $0[c] }
                let w = cells.map { ceil(($0 as NSString).size(withAttributes: [.font: font(true)]).width) }.max() ?? 0
                let right = cells.contains { $0.first?.isNumber == true || $0.hasPrefix("~") }
                if c > 0 { stops.append(NSTextTab(textAlignment: right ? .right : .left, location: right ? x + w : x)) }
                x += w + (w > 0 ? 16 : 1)
            }
            let p = NSMutableParagraphStyle()
            p.tabStops = stops
            return p
        }
    }
}

private struct BrainTile<Content: View>: View {
    @ViewBuilder let content: () -> Content
    @State private var hovering = false
    var body: some View {
        content()
            .padding(.horizontal, 6).padding(.vertical, 7)
            .frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(hovering ? 0.13 : 0.06)))
            .onHover { hovering = $0 }
    }
}

private struct BrainDial: View {
    let node: SlopNode
    let tint: Color

    var body: some View {
        if let from = node.from, let until = node.until, until > from {
            TimelineView(.periodic(from: Date(timeIntervalSince1970: until), by: 0.5)) { t in
                ring((until - t.date.timeIntervalSince1970) / (until - from), clockText(node, at: t.date))
            }
        } else {
            ring(node.value ?? 0, node.text ?? "")
        }
    }

    private func ring(_ fraction: Double, _ text: String) -> some View {
        let size = node.size ?? 96, f = min(max(fraction, 0), 1)
        return ZStack {
            Circle().stroke(Color.white.opacity(0.12), lineWidth: 7)
            Circle().trim(from: 0, to: f)
                .stroke(tint, style: StrokeStyle(lineWidth: 7, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.linear(duration: 0.5), value: f)
            Text(text).font(.system(size: size * 0.21, weight: .semibold)).monospacedDigit()
        }
        .frame(width: size, height: size)
        .padding(4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
    }
}

private struct BrainPlaybackBar: View {
    let node: SlopNode
    let tool: BrainTool
    @State private var dragging: Double?

    var body: some View {
        TimelineView(.periodic(from: .now, by: node.on == true ? 0.5 : 3600)) { t in
            let duration = max(node.max ?? 1, 0.001)
            let moved = node.on == true ? t.date.timeIntervalSince1970 - (node.from ?? 0) : 0
            let now = min(max(dragging ?? (node.value ?? 0) + moved, 0), duration)
            VStack(spacing: 3) {
                GeometryReader { geo in
                    let w = max(geo.size.width, 1)
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.16)).frame(height: 5)
                        Capsule().fill(Color.white).frame(width: max(5, w * now / duration), height: 5)
                    }
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0)
                        .onChanged { dragging = min(max($0.location.x / w, 0), 1) * duration }
                        .onEnded { _ in if let d = dragging { tool.event(node.id, "change") { $0.value = d } } })
                }
                .frame(height: 15)
                HStack { Text(clock(now)); Spacer(); Text(clock(duration)) }
                    .font(.system(size: 10.5, weight: .medium)).monospacedDigit().foregroundColor(.secondary)
            }
        }
        // Hold the chosen spot until the player confirms it, so the bar never jumps back
        .onChange(of: node) { _ in dragging = nil }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Playback position")
    }

    private func clock(_ s: Double) -> String {
        let t = Int(s)
        return t >= 3600 ? String(format: "%d:%02d:%02d", t / 3600, t / 60 % 60, t % 60) : String(format: "%d:%02d", t / 60, t % 60)
    }
}

private struct BrainEqualiser: View {
    let playing: Bool
    let colour: Color
    var body: some View {
        let still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        TimelineView(.animation(minimumInterval: 1 / 20, paused: !playing || still)) { t in
            HStack(alignment: .bottom, spacing: 2) {
                ForEach(0..<4, id: \.self) { i in
                    let wave = sin(t.date.timeIntervalSinceReferenceDate * (4.5 + Double(i) * 1.1) + Double(i) * 1.3)
                    Capsule().fill(playing ? colour : Color.white.opacity(0.25))
                        .frame(width: 2.5, height: !playing ? 3 : still ? 8 : 4 + (wave + 1) * 5.5)
                }
            }
            .frame(height: 15, alignment: .bottom)
        }
        .accessibilityHidden(true)
    }
}

private struct BrainPicture: View {
    let source: String
    let width: CGFloat
    let height: CGFloat
    var body: some View {
        Group {
            if source.hasPrefix("/"), let image = NSImage(contentsOfFile: source) {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
            } else {
                AsyncImage(url: source.hasPrefix("https://") ? URL(string: source) : nil) { $0.resizable().aspectRatio(contentMode: .fill) } placeholder: {
                    Color.white.opacity(0.08)
                }
            }
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: height * 0.16, style: .continuous))
    }
}

// MARK: - Controls that react at once
// Each keeps its own value while you use it and tells the brain afterwards, so typing and dragging never wait for a reply.

/// Tells a brain's echo of what was just typed apart from a real change made by the brain.
struct EchoFilter<Value: Equatable> {
    private var sent: [Value] = []
    mutating func didSend(_ v: Value) { sent.append(v); if sent.count > 200 { sent.removeFirst() } }
    /// Returns the value to show, or nil if this is only an echo.
    mutating func incoming(_ v: Value) -> Value? {
        if let i = sent.firstIndex(of: v) { sent.removeSubrange(...i); return nil }
        sent = []
        return v
    }
}

private struct BrainTextBox: View {
    let node: SlopNode
    let tool: BrainTool
    @State private var text = ""
    @State private var echo = EchoFilter<String>()
    @State private var cursorMoves = 0

    var body: some View {
        HStack(spacing: 6) {
            if let s = node.symbol { Image(systemName: s).font(.system(size: 11.5, weight: .medium)).foregroundColor(.secondary) }
            Group { if let places = node.clock { clock(places) } else { field } }
                .onAppear { text = node.text ?? "" }
                .onChange(of: node.text) { if let v = echo.incoming($0 ?? "") { text = v } }
            if node.symbol != nil, !text.isEmpty {
                Button { change("") } label: { Image(systemName: "xmark.circle.fill").font(.system(size: 11.5)).foregroundColor(.secondary) }
                    .buttonStyle(.plain).help("Clear").accessibilityLabel("Clear")
            }
        }
        .padding(.horizontal, 12).padding(.vertical, wraps ? 8 : 0).frame(height: wraps ? nil : node.size ?? 30)
        .shelfGlass(RoundedRectangle(cornerRadius: (node.size ?? 30) / 2, style: .continuous))
    }

    private func change(_ new: String) {
        guard new != text else { return }
        text = new
        echo.didSend(new)
        tool.event(node.id, "change") { $0.text = new }
    }

    /// Grows with long text, up to this many lines.
    private var wraps: Bool { (node.lines ?? 1) > 1 }

    private var field: some View {
        TextField("", text: Binding(get: { text }, set: change), prompt: Text(node.detail ?? "").foregroundColor(.gray), axis: wraps ? .vertical : .horizontal)
            .lineLimit(1...(node.lines ?? 1))
            .textFieldStyle(.plain)
            .font(.system(size: 13, weight: .medium))
            .multilineTextAlignment(node.align == "centre" ? .center : .leading)
            .accessibilityLabel(node.detail ?? "")
            .onSubmit { tool.event(node.id, "submit") }
    }

    private func clock(_ places: Int) -> some View {
        ShelfClockField(node.help ?? "Time", digits: Binding(get: { text }, set: change), places: places, blank: node.detail ?? "",
                        cursorMoves: cursorMoves, onNext: { tool.moveCursor(after: node.id) })
            .onReceive(tool.cursorMoves) { if $0 == node.id { cursorMoves += 1 } }
    }
}

private struct BrainSlider: View {
    let node: SlopNode
    let tool: BrainTool
    @State private var value = 0.0
    @State private var echo = EchoFilter<Double>()

    var body: some View {
        let low = node.min ?? 0, high = max(node.max ?? 1, low + 0.0001)
        let binding = Binding(get: { min(max(value, low), high) }, set: { (new: Double) in
            let v = node.step.map { (new / $0).rounded() * $0 } ?? new
            guard v != value else { return }
            value = v
            echo.didSend(v)
            tool.event(node.id, "change") { $0.value = v }
        })
        Slider(value: binding, in: low...high)
            .controlSize(.small)
            .tint(brainColour(node.tint) ?? .white)
            .onAppear { value = node.value ?? low }
            .onChange(of: node.value) { if let new = $0, let v = echo.incoming(new) { value = v } }
    }
}

private struct BrainToggle: View {
    let node: SlopNode
    let tool: BrainTool
    @State private var on = false
    @State private var echo = EchoFilter<Bool>()

    var body: some View {
        Toggle(node.text ?? "", isOn: Binding(get: { on }, set: { new in
            on = new
            echo.didSend(new)
            tool.event(node.id, "change") { $0.on = new }
        }))
        .toggleStyle(ShelfSwitchStyle())
        .font(.system(size: 12, weight: .medium))
        .onAppear { on = node.on ?? false }
        .onChange(of: node.on) { if let v = echo.incoming($0 ?? false) { on = v } }
    }
}

private struct BrainDropArea<Content: View>: View {
    let node: SlopNode
    let tool: BrainTool
    @ViewBuilder let content: () -> Content
    @Environment(\.filesOverTool) private var targeted

    var body: some View {
        let colour = brainColour(node.tint) ?? .blue
        VStack(spacing: 8) {
            if let symbol = node.symbol {
                Image(systemName: symbol).font(.system(size: 22, weight: .semibold)).foregroundColor(.secondary)
            } else {
                tool.makeIconView(size: 28)
            }
            Text(targeted ? node.release ?? "Release to add" : node.text ?? "").font(.system(size: 13, weight: .semibold))
            if let detail = node.detail, !detail.isEmpty {
                Text(detail).font(.system(size: 11)).foregroundColor(.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            }
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: ShelfTheme.cardRadius, style: .continuous).fill(targeted ? colour.opacity(0.16) : ShelfTheme.cardFill))
        .overlay(RoundedRectangle(cornerRadius: ShelfTheme.cardRadius, style: .continuous)
            .strokeBorder(targeted ? colour.opacity(0.8) : Color.white.opacity(0.14), style: StrokeStyle(lineWidth: 1.2, dash: [5, 4])))
    }
}
