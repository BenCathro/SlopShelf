import AppKit
import ServiceManagement
import ShelfCore
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Main Shelf Shell View --------------------------------------------------

public struct ShelfShellView: View {
    @ObservedObject public var model: ShelfModel
    @ObservedObject public var state: PanelState
    public weak var controller: NotchController?
    public let dropInManager: DropInToolManager
    public let updater: AppUpdater
    public var onToggleLogin: () -> Void
    public var onShowLog: () -> Void
    public var onOpenToolsFolder: () -> Void

    @Namespace private var pickerNamespace

    public init(
        model: ShelfModel,
        state: PanelState,
        controller: NotchController?,
        dropInManager: DropInToolManager,
        updater: AppUpdater,
        onToggleLogin: @escaping () -> Void,
        onShowLog: @escaping () -> Void,
        onOpenToolsFolder: @escaping () -> Void
    ) {
        self.model = model
        self.state = state
        self.controller = controller
        self.dropInManager = dropInManager
        self.updater = updater
        self.onToggleLogin = onToggleLogin
        self.onShowLog = onShowLog
        self.onOpenToolsFolder = onOpenToolsFolder
    }

    public var body: some View {
        if state.hasNotch {
            notchedBody
        } else {
            floatingBody
        }
    }

    // MARK: Notched MacBook Display (hardware-fused black notch)

    private var notchedBody: some View {
        let size = state.expanded
            ? state.openVisualSize
            : state.closedVisualSize(badge: model.activeBadge, showNonNotchPill: model.nonNotchActivePill)
        let shape = NotchShape(radius: state.expanded ? ShelfTheme.notchOpenRadius : 10, flare: state.expanded ? ShelfMetrics.notchFlare : 0)

        return VStack(spacing: 0) {
            ZStack(alignment: .top) {
                Color.black
                if state.showContent {
                    openChrome
                        .frame(width: state.openWidth)
                        .scaleEffect(state.expanded ? 1 : 0.72, anchor: .top)
                        .blur(radius: state.expanded ? 0 : 7)
                        .opacity(state.expanded ? 1 : 0)
                } else {
                    closedNotchedContent
                }
            }
            .frame(width: size.width, height: size.height, alignment: .top)
            .clipShape(shape)
            .overlay(
                shape.stroke(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(state.expanded ? 0.14 : 0),
                            Color.white.opacity(state.expanded ? 0.24 : 0)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 1
                )
            )
            // Stronger two-layer Apple Dark Mode elevation shadow so the island separates cleanly over dark & light apps
            .shadow(
                color: Color.black.opacity(state.expanded ? 0.55 : 0),
                radius: 4,
                x: 0,
                y: 2
            )
            .shadow(
                color: Color.black.opacity(state.expanded ? 0.68 : 0),
                radius: 18,
                x: 0,
                y: 10
            )

            // Invisible non-zero-alpha catcher keeps WindowServer delivering trackpad swipes when shrinking from a taller tool!
            if state.showContent && state.retainedExtraHeight > 1 {
                Color.black.opacity(0.005)
                    .frame(width: size.width, height: state.retainedExtraHeight)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .environment(\.colorScheme, .dark)
    }

    @ViewBuilder
    private var closedNotchedContent: some View {
        if state.dragging {
            VStack(spacing: 0) {
                Color.clear.frame(height: state.notchSize.height)
                Label(state.dragLabel, systemImage: "arrow.down.circle")
                    .font(.callout.weight(.medium))
                    .foregroundColor(.white)
                    .frame(height: 34)
            }
        } else if let b = model.activeBadge {
            ShelfTabProgressBar(badge: b)
                .padding(.horizontal, 12)
                .padding(.bottom, 2)
                .frame(maxHeight: .infinity, alignment: .bottom)
        }
    }

    // MARK: Non-Notch Display (Option 1: Invisible idle trigger + Floating Island below menu bar)

    private var floatingBody: some View {
        let showMiniPill = !state.showContent && !state.dragging && model.nonNotchActivePill && model.activeBadge != nil
        let isInvisibleTrigger = !state.showContent && !state.dragging && !showMiniPill
        let isPillMorph = state.showContent && state.floatingPillTransition
        let isExpandedVisual = state.showContent && (!isPillMorph || state.expanded)

        let size: CGSize = if state.showContent {
            (isPillMorph && !state.expanded) ? state.transitionPillSize : state.openVisualSize
        } else {
            state.closedVisualSize(badge: model.activeBadge, showNonNotchPill: model.nonNotchActivePill)
        }
        let cornerRadius: CGFloat = if state.showContent {
            (isPillMorph && !state.expanded) ? state.transitionPillCornerRadius : ShelfTheme.floatingIslandRadius
        } else {
            state.dragging ? 18 : 14
        }
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let topPad: CGFloat = isInvisibleTrigger
            ? 0
            : (state.showContent ? state.floatingTopInset : state.floatingPillTopPad)
        // Slide physically out from the top screen bezel underneath the translucent/Liquid Glass menu bar
        // only when transitioning from/to the invisible top-edge trigger; when a pill is visible, morph in place.
        let slideOffset: CGFloat = (state.showContent && !state.expanded && !isPillMorph)
            ? -(state.floatingTopInset + size.height + 20)
            : 0
        let livePillBadge: ShelfBadge? = (model.nonNotchActivePill ? model.activeBadge : nil) ?? state.transitionPillBadge
        let livePillToolID: String? = (model.nonNotchActivePill && model.activeBadge != nil)
            ? model.activeBadgeToolID
            : state.transitionPillToolID

        return VStack(spacing: 0) {
            ZStack(alignment: .top) {
                if isInvisibleTrigger {
                    // Invisible non-zero-alpha top-edge trigger strip — zero menu bar clutter when idle!
                    Color.black.opacity(0.005)
                } else {
                    ShelfTheme.floatingFill
                    if state.showContent {
                        openChrome
                            .frame(width: state.openWidth)
                            .scaleEffect(isExpandedVisual ? 1 : 0.72, anchor: .top)
                            .blur(radius: isExpandedVisual ? 0 : 7)
                            .opacity(isExpandedVisual ? 1 : 0)

                        if isPillMorph && !state.expanded {
                            if let dragLabel = state.transitionPillDragLabel {
                                Label(dragLabel, systemImage: "arrow.down.circle.fill")
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .foregroundColor(.white)
                                    .frame(width: state.transitionPillSize.width, height: state.transitionPillSize.height)
                                    .allowsHitTesting(false)
                                    .transition(.opacity)
                                    .zIndex(1)
                            } else if let b = livePillBadge {
                                floatingActivePill(badge: b, toolID: livePillToolID)
                                    .frame(width: state.transitionPillSize.width, height: state.transitionPillSize.height)
                                    .allowsHitTesting(false)
                                    .transition(.opacity)
                                    .zIndex(1)
                            }
                        }
                    } else if state.dragging {
                        Label(state.dragLabel, systemImage: "arrow.down.circle.fill")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if let b = model.activeBadge {
                        floatingActivePill(badge: b, toolID: model.activeBadgeToolID)
                    }
                }
            }
            .frame(width: size.width, height: size.height, alignment: .top)
            .clipShape(shape)
            .overlay(
                shape.stroke(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(isInvisibleTrigger ? 0 : 0.28),
                            Color.white.opacity(isInvisibleTrigger ? 0 : 0.16)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 1
                )
            )
            // Two-layer Apple Dark Mode floating elevation shadow (contact + ambient), unclipped on all 4 sides
            .shadow(
                color: Color.black.opacity(isInvisibleTrigger ? 0 : (isExpandedVisual ? 0.50 : 0.35)),
                radius: isExpandedVisual ? 4 : 2,
                x: 0,
                y: isExpandedVisual ? 2 : 1
            )
            .shadow(
                color: Color.black.opacity(isInvisibleTrigger ? 0 : (isExpandedVisual ? 0.65 : 0.45)),
                radius: isExpandedVisual ? 18 : 10,
                x: 0,
                y: isExpandedVisual ? 10 : 5
            )
            .offset(y: slideOffset)

            // Invisible non-zero-alpha catcher keeps WindowServer delivering trackpad swipes when shrinking from a taller tool!
            if state.showContent && state.retainedExtraHeight > 1 {
                Color.black.opacity(0.005)
                    .frame(width: size.width, height: state.retainedExtraHeight)
            }
        }
        .padding(.top, topPad)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .environment(\.colorScheme, .dark)
    }

    private func floatingActivePill(badge: ShelfBadge, toolID: String?) -> some View {
        let badgeTool = model.allTools.first { $0.id == toolID }
        let isRecording: Bool = {
            if case .recording = badge { return true }
            return false
        }()
        return ZStack(alignment: .bottom) {
            HStack(spacing: 8) {
                if let badgeTool {
                    badgeTool.makeIconView(size: 12)
                } else {
                    ShelfLogoView(size: 13)
                }
                if case .recording(let text) = badge {
                    Text(text)
                        .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                        .foregroundColor(.white)
                        .lineLimit(1)
                } else if case .live(let text) = badge {
                    Text(text)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(.white)
                        .lineLimit(1)
                } else {
                    ShelfTabProgressBar(badge: badge)
                }
                if case .progress = badge {
                    EmptyView()
                } else {
                    ShelfBadgeView(badge: badge)
                }
            }
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if isRecording {
                ShelfTabProgressBar(badge: badge)
                    .padding(.horizontal, 10)
                    .padding(.bottom, 2)
            }
        }
    }

    // MARK: Open Shelf Chrome (Notch-Safe Header + Top Animated Picker & Notification Dots)

    private var openChrome: some View {
        let showTopStrip = model.activeSystemPane == nil && model.pinnedEnabledTools.count > 1

        return VStack(spacing: 0) {
            headerBar
                .padding(.horizontal, 12)
                .frame(height: state.headerHeight)

            ScrollView(.vertical) {
                VStack(spacing: 0) {
                    if showTopStrip {
                        topToolStrip
                    }
                    if model.activeSystemPane == nil {
                        UpdateNoticeStrip(tool: model.activeTool.flatMap { model.isEnabled($0.id) ? $0 : nil }, updater: updater) { toolID in
                            if let toolID { controller?.openToolSettings(id: toolID) }
                            else { controller?.toggleSystemPane(.settings) }
                        }
                    }
                    currentBodyView
                        .id(model.currentContentID)
                }
                .background(GeometryReader { g in
                    Color.clear.preference(key: HeightPreferenceKey.self, value: [model.currentContentID: g.size.height])
                })
            }
            .frame(height: state.bodyHeight)
            .onPreferenceChange(HeightPreferenceKey.self) { measured in
                DispatchQueue.main.async {
                    state.heights.merge(measured) { $1 }
                    if let c = controller, let p = c.openPanel, p.state === state {
                        c.fit(p)
                    }
                }
            }
        }
    }

    /// Top header strictly constrained to left & right ears on notched displays so nothing ever bleeds behind the camera.
    private var headerBar: some View {
        let earWidth = state.hasNotch
            ? max(92, (state.openWidth - state.notchSize.width) / 2 - 12)
            : nil

        return HStack(spacing: 0) {
            activeToolHeaderButton
                .frame(maxWidth: earWidth ?? .infinity, alignment: .leading)

            if state.hasNotch {
                Spacer(minLength: state.notchSize.width)
            } else {
                Spacer(minLength: 6)
            }

            HStack(spacing: 2) {
                headerIcon(
                    "plus",
                    name: "Slop Manager",
                    active: model.activeSystemPane == .library
                ) { controller?.toggleSystemPane(.library) }

                headerIcon(
                    model.pinned ? "pin.fill" : "pin",
                    name: model.pinned ? "Unpin shelf" : "Keep shelf open",
                    active: model.pinned
                ) { model.pinned.toggle() }

                headerIcon(
                    "gearshape",
                    name: "Settings",
                    active: model.activeSystemPane == .settings || model.activeSystemPane == .feedback
                ) { controller?.toggleSystemPane(.settings) }
                .overlay(alignment: .topTrailing) { AppUpdateDot(updater: updater) }
            }
            .frame(maxWidth: earWidth, alignment: .trailing)
        }
    }

    @ViewBuilder
    private var activeToolHeaderButton: some View {
        let pinned = model.pinnedEnabledTools
        if let pane = model.activeSystemPane {
            Button {
                controller?.toggleSystemPane(.library)
            } label: {
                HStack(spacing: 6) {
                    ShelfLogoView(size: 14)
                    Text("Slop Manager")
                        .font(.system(size: 12.5, weight: .bold))
                        .foregroundColor(.white)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .padding(.horizontal, 6)
                .frame(height: 26)
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .help(pane == .library ? "Return to active tool" : "Open Slop Manager")
            .accessibilityLabel("Slop Manager")
        } else if let active = model.activeTool, model.isEnabled(active.id) {
            let canPick = pinned.count > 1
            Button {
                if canPick {
                    controller?.toggleToolPicker()
                } else {
                    controller?.selectTool(id: active.id)
                }
            } label: {
                HStack(spacing: 5) {
                    active.makeIconView(size: 13)
                    Text(active.manifest.name)
                        .font(.system(size: 12.5, weight: .bold))
                        .foregroundColor(.white)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    if active.manifest.isDevelopment {
                        ShelfDevBadge(compact: true)
                    }
                    if pinned.count > 1 {
                        Image(systemName: "chevron.down")
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundColor(.secondary)
                            .rotationEffect(.degrees(model.toolPickerOpen ? 180 : 0))
                    }
                }
                .padding(.horizontal, 6)
                .frame(height: 26)
                .background(
                    Capsule().fill(Color.white.opacity(model.toolPickerOpen ? 0.14 : 0))
                )
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .help(pinned.count > 1 ? "Switch tool (or swipe with two fingers)" : active.manifest.name)
            .accessibilityLabel(active.manifest.name)
        } else {
            HStack(spacing: 6) {
                ShelfLogoView(size: 14)
                Text(ShelfConfig.appName)
                    .font(.system(size: 12.5, weight: .bold))
                    .foregroundColor(.white)
                    .lineLimit(1)
            }
            .padding(.leading, 4)
        }
    }

    /// Unified top dot bar (directly under the notch / header) that fans smoothly into the full Tool Picker.
    /// Each dot doubles as a live notification light for its tool and jumps straight to that tool when clicked.
    private var topToolStrip: some View {
        let pinned = model.pinnedEnabledTools
        let workshopStart = model.firstWorkshopToolID

        return Group {
            if model.toolPickerOpen {
                ScrollViewReader { scroll in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(pinned) { tool in
                            if tool.id == workshopStart {
                                Capsule()
                                    .fill(ShelfTheme.slopprDevColor.opacity(0.45))
                                    .frame(width: 1.5, height: 28)
                            }
                            let selected = model.selectedToolID == tool.id
                            let isDev = tool.manifest.isDevelopment
                            Button {
                                controller?.selectTool(id: tool.id, collapsePicker: true)
                            } label: {
                                VStack(spacing: 4) {
                                    ZStack {
                                        // Sloppr is square, so it doesn't look like one of your tools or one of its drafts
                                        let shape = tool.isWorkshop ? AnyShape(RoundedRectangle(cornerRadius: 10, style: .continuous)) : AnyShape(Circle())
                                        shape
                                            .fill(tool.isInWorkshop
                                                  ? ShelfTheme.slopprDevColor.opacity(selected ? 0.28 : 0.14)
                                                  : Color.white.opacity(selected ? 0.20 : 0.08))
                                            .frame(width: 34, height: 34)
                                            .overlay(
                                                Group {
                                                    if tool.isInWorkshop {
                                                        shape.stroke(
                                                            ShelfTheme.slopprDevColor.opacity(selected ? 0.95 : 0.58),
                                                            style: StrokeStyle(lineWidth: selected ? 1.3 : 1.0, dash: isDev ? [3, 2] : [])
                                                        )
                                                    } else {
                                                        shape.stroke(
                                                            Color.white.opacity(selected ? 0.45 : 0.10),
                                                            lineWidth: selected ? 1.2 : 0.75
                                                        )
                                                    }
                                                }
                                            )
                                        tool.makeIconView(size: 15)
                                    }
                                    .overlay(alignment: .bottomTrailing) {
                                        if isDev {
                                            Image(systemName: "hammer.fill")
                                                .font(.system(size: 7.5, weight: .bold))
                                                .foregroundColor(.white)
                                                .frame(width: 13, height: 13)
                                                .background(Circle().fill(ShelfTheme.slopprDevColor))
                                                .offset(x: 2, y: 2)
                                        }
                                    }
                                    Text(tool.manifest.name)
                                        .font(.system(size: 10, weight: selected ? .semibold : .medium))
                                        .foregroundColor(selected ? .white : (isDev ? ShelfTheme.slopprDevColor.opacity(0.92) : .secondary))
                                        .lineLimit(1)
                                    ToolNotificationDot(tool: tool, isSelected: selected)
                                        .matchedGeometryEffect(id: tool.id, in: pickerNamespace)
                                }
                                .frame(minWidth: 52)
                                .contentShape(Rectangle())
                            }
                            .id(tool.id)
                            .buttonStyle(ShelfPressStyle())
                            .help(toolStripTooltip(for: tool))
                            .accessibilityLabel(toolStripTooltip(for: tool))
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 6)
                    .frame(minWidth: state.openWidth)
                }
                // Drafts are at the far end, which a full shelf pushes out of sight
                .onAppear { scroll.scrollTo(model.selectedToolID, anchor: .center) }
                }
                .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .top)))
            } else {
                HStack(spacing: 2) {
                    ForEach(pinned) { tool in
                        if tool.id == workshopStart {
                            Capsule()
                                .fill(ShelfTheme.slopprDevColor.opacity(0.50))
                                .frame(width: 1.5, height: 8)
                                .padding(.horizontal, 3)
                        }
                        let selected = model.selectedToolID == tool.id
                        Button {
                            controller?.selectTool(id: tool.id, collapsePicker: true)
                        } label: {
                            ToolNotificationDot(tool: tool, isSelected: selected)
                                .matchedGeometryEffect(id: tool.id, in: pickerNamespace)
                                .frame(width: 16, height: 14)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(toolStripTooltip(for: tool))
                        .accessibilityLabel(toolStripTooltip(for: tool))
                    }
                }
                .padding(.top, 2)
                .padding(.bottom, 2)
                .frame(maxWidth: .infinity)
            }
        }
    }

    private func toolStripTooltip(for tool: ShelfTool) -> String {
        let base = tool.manifest.isDevelopment ? "\(tool.manifest.name) (Draft)" : tool.manifest.name
        guard let badge = tool.badge else {
            return tool.availableUpdate == nil ? base : "\(base) — Update available"
        }
        switch badge {
        case .recording(let text): return "\(base) — \(text)"
        case .progress(.some(let f)): return "\(base) — \(Int(min(max(f, 0), 1) * 100))%"
        case .progress(.none): return "\(base) — Running"
        case .ready: return "\(base) — Ready"
        case .done: return "\(base) — Done"
        case .failed: return "\(base) — Error"
        case .live(let text): return "\(base) — \(text)"
        }
    }

    private func headerIcon(_ symbol: String, name: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundColor(active ? .white : .gray)
                .frame(width: 26, height: 26)
                .background(Circle().fill(Color.white.opacity(active ? 0.14 : 0)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(name)
        .accessibilityLabel(name)
    }

    @ViewBuilder
    private var currentBodyView: some View {
        switch model.activeSystemPane {
        case .library:
            ToolLibraryView(
                model: model,
                dropInManager: dropInManager,
                onSelectTool: { controller?.selectTool(id: $0) },
                onOpenToolSettings: { controller?.openToolSettings(id: $0) },
                onOpenToolsFolder: onOpenToolsFolder
            )
        case .settings:
            ShelfSettingsView(
                model: model,
                dropInManager: dropInManager,
                updater: updater,
                onToggleLogin: onToggleLogin,
                onShowLog: onShowLog,
                onOpenFeedback: { controller?.toggleSystemPane(.feedback) },
                onSelectToolInSettings: { id, dir in
                    controller?.selectToolInSettings(id: id, direction: dir)
                },
                onHoldChange: { held in
                    if held { controller?.hold = true }
                    else { controller?.releaseHold(for: 3) }
                }
            )
        case .feedback:
            ShelfFeedbackView(
                model: model,
                onDone: { controller?.toggleSystemPane(.settings) }
            )
        case nil:
            if let tool = model.activeTool, model.isEnabled(tool.id) {
                // A Swift draft draws its own bar
                if tool is DropInTool, tool.manifest.isDevelopment {
                    VStack(spacing: 0) {
                        tool.makeView()
                        DevToolStatusBarView(tool: tool)
                    }
                } else {
                    tool.makeView()
                }
            } else {
                VStack(spacing: 12) {
                    ShelfAppIconView(size: 48)
                    VStack(spacing: 4) {
                        Text("Welcome to Slop Shelf")
                            .font(.system(size: 15, weight: .semibold))
                        Text("Your shelf starts clean. Pick only the tools you want from the Slop Store.")
                            .font(.system(size: 12))
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    ShelfCapsuleButton("Browse Slop Store", symbol: "plus", tint: .blue) {
                        controller?.toggleSystemPane(.library)
                    }
                }
                .padding(EdgeInsets(top: 14, leading: 22, bottom: 18, trailing: 22))
                .frame(width: ShelfSizeClass.standard.width)
            }
        }
    }

}

// MARK: - Sloppr Test Build Footer + General Notes -------------------------------

private struct DevToolStatusBarView: View {
    let tool: ShelfTool
    @State private var generalNote = ""

    private var draftID: String? {
        DropInTool.draftID(fromDevToolID: tool.id)
    }

    var body: some View {
        let hasNote = !generalNote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                HStack(spacing: 5) {
                    Image(systemName: "hammer.fill")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(ShelfTheme.slopprDevColor)
                    Text("Sloppr Test Build · live draft")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundColor(ShelfTheme.slopprDevColor)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)

                Button {
                    if let dropIn = tool as? DropInTool {
                        dropIn.reloadWebView()
                    }
                    tool.host?.reloadDropInTools()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(.white.opacity(0.85))
                        .frame(width: 22, height: 20)
                        .background(Capsule().fill(Color.white.opacity(0.10)))
                }
                .buttonStyle(.plain)
                .help("Reload test tool")
                .accessibilityLabel("Reload test tool")

                if let draftID {
                    Button {
                        tool.host?.openSlopprForDraft(draftID: draftID, showHandoff: false)
                    } label: {
                        Text(ShelfConfig.usesOldTools ? "Checklist" : "Sloppr")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 8)
                            .frame(height: 20)
                            .background(Capsule().fill(ShelfTheme.slopprDevColor.opacity(0.38)))
                    }
                    .buttonStyle(.plain)
                    .help("Back to Sloppr")

                    Button {
                        tool.host?.openSlopprForDraft(draftID: draftID, showHandoff: true)
                    } label: {
                        Image(systemName: "wrench.and.screwdriver")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundColor(.white)
                            .frame(width: 22, height: 20)
                            .background(
                                Capsule().fill(
                                    hasNote
                                        ? ShelfTheme.slopprDevColor
                                        : ShelfTheme.slopprDevColor.opacity(0.28)
                                )
                            )
                    }
                    .buttonStyle(.plain)
                    .help(hasNote ? "Send notes & fix in Sloppr" : "Edit / Fix in Sloppr")
                    .accessibilityLabel("Edit / Fix in Sloppr")

                    Button {
                        tool.host?.setDraftTestingInShelf(draftID: draftID, enabled: false)
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundColor(.secondary)
                            .frame(width: 20, height: 20)
                            .background(Circle().fill(Color.white.opacity(0.08)))
                    }
                    .buttonStyle(.plain)
                    .help("Stop testing in shelf (keeps draft in Sloppr)")
                    .accessibilityLabel("Stop testing in shelf")
                }
            }

            if let draftID {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 5) {
                        Image(systemName: "note.text")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundColor(ShelfTheme.slopprDevColor.opacity(0.9))
                        Text("General Notes")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundColor(.white.opacity(0.8))
                        Spacer()
                        if hasNote {
                            Button("Clear") {
                                generalNote = ""
                                DropInDevTestChecklistRegistry.setGeneralNote("", forDraftID: draftID)
                            }
                            .buttonStyle(.plain)
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundColor(.secondary)
                            .help("Clear general testing notes")
                        }
                    }

                    TextField(
                        "",
                        text: Binding(
                            get: { generalNote },
                            set: { newVal in
                                generalNote = newVal
                                DropInDevTestChecklistRegistry.setGeneralNote(newVal, forDraftID: draftID)
                            }
                        ),
                        prompt: Text("Jot down little issues or feature ideas while testing…").foregroundColor(.gray.opacity(0.8)),
                        axis: .vertical
                    )
                    .textFieldStyle(.plain)
                    .font(.system(size: 11))
                    .foregroundColor(.white)
                    .lineLimit(2...4)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.black.opacity(0.24))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .stroke(ShelfTheme.slopprDevColor.opacity(0.28), lineWidth: 0.75)
                    )
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(ShelfTheme.slopprDevColor.opacity(0.12))
        .overlay(alignment: .top) {
            Rectangle().fill(ShelfTheme.slopprDevColor.opacity(0.28)).frame(height: 0.75)
        }
        .frame(width: tool.manifest.preferredSize.width)
        .onAppear {
            if let draftID {
                generalNote = DropInDevTestChecklistRegistry.generalNote(forDraftID: draftID)
            }
        }
        .onChange(of: tool.id) { _ in
            if let draftID {
                generalNote = DropInDevTestChecklistRegistry.generalNote(forDraftID: draftID)
            } else {
                generalNote = ""
            }
        }
    }
}

// MARK: - Live Tool Notification Dot ---------------------------------------------

/// Each tool's dot directly observes `tool.badge` so background tools light up in real time
/// (red = failed, blue = running, green = done/ready, accent = live media).
/// A gold ring means an update is waiting; it stays visible around any badge colour.
private struct ToolNotificationDot: View {
    @ObservedObject var tool: ShelfTool
    let isSelected: Bool

    private var isDev: Bool {
        tool.manifest.isDevelopment
    }

    private var dotColor: Color {
        switch tool.badge {
        case .recording: return Color(red: 1, green: 0.27, blue: 0.23)
        case .failed: return .red
        case .progress: return .blue
        case .done, .ready: return .green
        case .live: return tool.manifest.accent.color
        case nil:
            if hasUpdate { return ShelfTheme.updateGold }
            if tool.isInWorkshop {
                return ShelfTheme.slopprDevColor.opacity(isSelected ? 1.0 : 0.88)
            }
            return Color.white.opacity(isSelected ? 0.95 : 0.30)
        }
    }

    private var hasNotification: Bool {
        tool.badge != nil
    }

    private var hasUpdate: Bool {
        tool.availableUpdate != nil
    }

    var body: some View {
        let size: CGFloat = (isSelected || hasNotification) ? 6 : 5
        ZStack {
            if isDev {
                Circle()
                    .stroke(
                        ShelfTheme.slopprDevColor.opacity(isSelected ? 0.95 : 0.65),
                        style: StrokeStyle(lineWidth: 1, dash: [2, 1.5])
                    )
                    .frame(width: 10, height: 10)
            } else if hasUpdate {
                Circle()
                    .stroke(ShelfTheme.updateGold.opacity(0.85), lineWidth: 1)
                    .frame(width: 11, height: 11)
            }
            // Sloppr is the teardrop from its logo: neither one of your tools nor a draft
            (tool.isWorkshop ? AnyShape(SlopprTeardropShape()) : AnyShape(Circle()))
                .fill(dotColor)
                .frame(width: size + (tool.isWorkshop ? 4 : 0), height: size + (tool.isWorkshop ? 4 : 0))
                .shadow(color: (hasNotification || (tool.isInWorkshop && isSelected)) ? dotColor.opacity(0.75) : .clear, radius: 3)
        }
        .animation(.easeInOut(duration: 0.2), value: tool.badge)
        .animation(.easeInOut(duration: 0.2), value: isSelected)
    }
}

// MARK: - Update Notices ---------------------------------------------------------

/// One line under the dots: the active tool's update, and Slop Shelf's own. Takes no space when there are none.
private struct UpdateNoticeStrip: View {
    let tool: ShelfTool?
    @ObservedObject var updater: AppUpdater
    /// Passes the tool's id, or nil for Slop Shelf itself.
    let onOpen: (String?) -> Void

    var body: some View {
        HStack(spacing: 6) {
            if let tool { ToolUpdateNotice(tool: tool) { onOpen(tool.id) } }
            if updater.availableUpdate != nil {
                ShelfUpdateNotice(ShelfConfig.appName) { onOpen(nil) }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 18)
    }
}

private struct ToolUpdateNotice: View {
    @ObservedObject var tool: ShelfTool
    let action: () -> Void

    var body: some View {
        if tool.availableUpdate != nil {
            ShelfUpdateNotice(tool.manifest.name, action: action)
        }
    }
}

private struct ToolUpdateSettingsRow: View {
    @ObservedObject var tool: ShelfTool

    var body: some View {
        if let update = tool.availableUpdate {
            ShelfUpdateRow(
                detail: tool.updateStatus.isEmpty ? update.detail : tool.updateStatus,
                failed: tool.updateFailed,
                busy: tool.installingUpdate,
                links: update.links
            ) {
                Task { await tool.installUpdate() }
            }
        }
    }
}

/// Gold dot on the Settings gear while a Slop Shelf update is waiting.
private struct AppUpdateDot: View {
    @ObservedObject var updater: AppUpdater

    var body: some View {
        if updater.availableUpdate != nil {
            Circle()
                .fill(ShelfTheme.updateGold)
                .frame(width: 6, height: 6)
                .offset(x: -3, y: 3)
                .allowsHitTesting(false)
                .accessibilityLabel("Slop Shelf update available")
        }
    }
}

// MARK: - Below-Menu-Bar Nudge Toast View ----------------------------------------

public struct ShelfNudgeView: View {
    public let tool: ShelfTool?
    public let badge: ShelfBadge
    public let text: String
    @ObservedObject public var state: NudgeState
    public let onHover: (Bool) -> Void
    public let onClick: () -> Void
    public var onDismiss: (() -> Void)?

    public init(
        tool: ShelfTool?,
        badge: ShelfBadge,
        text: String,
        state: NudgeState,
        onHover: @escaping (Bool) -> Void,
        onClick: @escaping () -> Void,
        onDismiss: (() -> Void)? = nil
    ) {
        self.tool = tool
        self.badge = badge
        self.text = text
        self.state = state
        self.onHover = onHover
        self.onClick = onClick
        self.onDismiss = onDismiss
    }

    public var body: some View {
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                if let tool {
                    tool.makeIconView(size: 13)
                } else {
                    ShelfLogoView(size: 14)
                }
                Text(text)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundColor(.white)
                    .lineLimit(1)
                    .truncationMode(.tail)
                ShelfBadgeView(badge: badge)
            }
            .contentShape(Rectangle())
            .onHover(perform: onHover)
            .onTapGesture(perform: onClick)

            if let onDismiss {
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundColor(.secondary)
                        .frame(width: 18, height: 18)
                        .background(Circle().fill(Color.white.opacity(0.10)))
                        .contentShape(Circle())
                }
                .buttonStyle(ShelfPressStyle())
                .help("Dismiss notification")
                .accessibilityLabel("Dismiss notification")
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, onDismiss == nil ? 14 : 8)
        .frame(height: 34)
        .background(Capsule().fill(ShelfTheme.floatingFill))
        .overlay(Capsule().stroke(ShelfTheme.borderStroke, lineWidth: 0.75))
        .shadow(color: .black.opacity(0.24), radius: 2, x: 0, y: 1)
        .shadow(color: .black.opacity(0.32), radius: 8, x: 0, y: 4)
        .contentShape(Capsule())
        .scaleEffect(state.shown ? 1 : 0.65, anchor: .top)
        .offset(y: state.shown ? 0 : -8)
        .opacity(state.shown ? 1 : 0)
        .padding(.top, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .environment(\.colorScheme, .dark)
    }
}

// MARK: - `+` Slop Manager (Slop Store / Your Slop Shelf / My Slop) ------------

public struct ToolLibraryView: View {
    @ObservedObject public var model: ShelfModel
    @ObservedObject public var dropInManager: DropInToolManager
    public var onSelectTool: (String) -> Void
    public var onOpenToolSettings: (String) -> Void
    public var onOpenToolsFolder: () -> Void

    @State private var tab = 0   // 0 = Slop Store, 1 = Your Slop Shelf, 2 = My Slop
    @State private var expandedIDs: Set<String> = []
    @State private var draggingToolID: String? = nil
    @State private var installError = ""

    private let storeActionWidth: CGFloat = 62

    private static let storeTooltip = "A selection of pre made slop. Verified minimum 5 Slops."
    private static let shelfTooltip = "Organize the slop you've slapped on your shelf."
    private static let mySlopTooltip = "Your home grown organic slop"

    public var body: some View {
        let addedCount = model.pinnedEnabledTools.count
        let personalCount = personalTools.count

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                tabButton("Slop Store", index: 0, tooltip: Self.storeTooltip)
                tabButton(addedCount > 0 ? "Your Slop Shelf (\(addedCount))" : "Your Slop Shelf", index: 1, tooltip: Self.shelfTooltip)
                tabButton(personalCount > 0 ? "My Slop (\(personalCount))" : "My Slop", index: 2, tooltip: Self.mySlopTooltip)
                Spacer(minLength: 4)
                Button {
                    Task { await dropInManager.refreshCatalog() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(.secondary)
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.plain)
                .help("Refresh Slop Store catalog")

                Button(action: onOpenToolsFolder) {
                    Image(systemName: "folder")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(.secondary)
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.plain)
                .help("Open drop-in Tools folder")
            }

            switch tab {
            case 0: slopStoreList
            case 1: shelfSlopList
            default: mySlopList
            }

            if !installError.isEmpty {
                ShelfErrorBanner(installError, onDismiss: { installError = "" })
            }
        }
        .padding(ShelfTheme.bodyInsets)
        .frame(width: ShelfSizeClass.standard.width)
        .onAppear {
            if dropInManager.remoteCatalog.isEmpty && !dropInManager.loadingCatalog {
                Task { await dropInManager.refreshCatalog() }
            }
        }
    }

    private var personalTools: [ShelfTool] {
        let storeIDs = dropInManager.remoteCatalogIDs
        return model.allTools.filter { $0.manifest.isDropIn && $0.manifest.isPersonal && !storeIDs.contains($0.id) }
    }

    private func tabButton(_ title: String, index: Int, tooltip: String) -> some View {
        let active = tab == index
        return Button {
            withAnimation(.easeInOut(duration: 0.16)) { tab = index }
        } label: {
            Text(title)
                .font(.system(size: 11.5, weight: active ? .semibold : .medium))
                .foregroundColor(active ? .white : .secondary)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, 9)
                .frame(height: 26)
                .background(Capsule().fill(Color.white.opacity(active ? 0.16 : 0.05)))
        }
        .buttonStyle(.plain)
        .help(tooltip)
    }

    private func toggleExpanded(_ id: String) {
        withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
            if expandedIDs.contains(id) { expandedIDs.remove(id) }
            else { expandedIDs.insert(id) }
        }
    }

    // MARK: Tab 0 — Slop Store (Uniform Open / Install / Remove + Left-Aligned Description)

    private var slopStoreList: some View {
        let nativeTools = model.allTools.filter { $0.manifest.inPicker && !$0.manifest.isDropIn }

        return VStack(alignment: .leading, spacing: 8) {
            Text(Self.storeTooltip)
                .font(.system(size: 10.5))
                .foregroundColor(.secondary)

            ForEach(nativeTools) { tool in
                let installed = model.isEnabled(tool.id)
                let expanded = expandedIDs.contains(tool.id)
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 10) {
                        tool.makeIconView(size: 15)
                            .frame(width: 28, height: 28)
                            .background(Circle().fill(Color.white.opacity(0.08)))

                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(tool.manifest.name)
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .lineLimit(1)
                                ShelfMaturityBadge(tool.manifest.maturity)
                            }
                            Text(tool.manifest.tagline)
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 4)

                        Button { toggleExpanded(tool.id) } label: {
                            Image(systemName: "chevron.down")
                                .font(.system(size: 10.5, weight: .bold))
                                .foregroundColor(.secondary)
                                .rotationEffect(.degrees(expanded ? 180 : 0))
                                .frame(width: 24, height: 24)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(expanded ? "Hide info" : "More info")

                        if installed {
                            ShelfCapsuleButton("Open", minWidth: storeActionWidth) {
                                onSelectTool(tool.id)
                            }
                        } else {
                            ShelfCapsuleButton("Install", tint: .blue, minWidth: storeActionWidth) {
                                model.setEnabled(tool.id, enabled: true)
                                onSelectTool(tool.id)
                            }
                        }
                    }

                    if expanded {
                        VStack(alignment: .leading, spacing: 8) {
                            Divider().opacity(0.25)
                            HStack(alignment: .top, spacing: 10) {
                                Text(tool.manifest.details)
                                    .font(.system(size: 11.5))
                                    .foregroundColor(.secondary)
                                    .multilineTextAlignment(.leading)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .frame(maxWidth: .infinity, alignment: .leading)

                                // Reserve the exact right action-button column so descriptions never bleed under buttons
                                Group {
                                    if installed {
                                        ShelfRemoveButton(tooltip: "Remove Tool", width: storeActionWidth) {
                                            model.setEnabled(tool.id, enabled: false)
                                        }
                                    } else {
                                        Color.clear.frame(width: storeActionWidth, height: 1)
                                    }
                                }
                                .frame(width: storeActionWidth, alignment: .trailing)
                            }
                        }
                        .padding(.top, 8)
                        .transition(.opacity)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(ShelfTheme.cardFill))
            }

            // Public GitHub Drop-In Tools
            if dropInManager.loadingCatalog {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini)
                    Text("Checking GitHub for community tools…")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                }
                .padding(.top, 4)
            } else if !dropInManager.remoteCatalog.isEmpty {
                Text("Community Tools (GitHub)")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(.secondary)
                    .padding(.top, 4)

                ForEach(dropInManager.remoteCatalog) { entry in
                    let installed = model.allTools.contains { $0.id == entry.id }
                    let busy = dropInManager.installingIDs.contains(entry.id)
                    let expanded = expandedIDs.contains(entry.id)

                    VStack(alignment: .leading, spacing: 0) {
                        HStack(spacing: 10) {
                            Image(systemName: entry.symbol)
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundColor(.purple)
                                .frame(width: 28, height: 28)
                                .background(Circle().fill(Color.white.opacity(0.08)))
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(entry.name).font(.system(size: 12.5, weight: .semibold))
                                    Text("v\(entry.version)")
                                        .font(.system(size: 9.5, weight: .medium))
                                        .foregroundColor(.secondary)
                                }
                                Text(entry.tagline).font(.system(size: 11)).foregroundColor(.secondary).lineLimit(1)
                            }
                            Spacer(minLength: 4)

                            Button { toggleExpanded(entry.id) } label: {
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 10.5, weight: .bold))
                                    .foregroundColor(.secondary)
                                    .rotationEffect(.degrees(expanded ? 180 : 0))
                                    .frame(width: 24, height: 24)
                            }
                            .buttonStyle(.plain)
                            .help(expanded ? "Hide info" : "More info")

                            if busy {
                                ProgressView().controlSize(.small)
                                    .frame(width: storeActionWidth, height: 26)
                            } else if installed {
                                ShelfCapsuleButton("Open", minWidth: storeActionWidth) {
                                    model.setEnabled(entry.id, enabled: true)
                                    onSelectTool(entry.id)
                                }
                            } else {
                                ShelfCapsuleButton("Install", tint: .blue, minWidth: storeActionWidth) {
                                    installError = ""
                                    Task {
                                        do { try await dropInManager.install(entry) }
                                        catch { installError = error.localizedDescription }
                                    }
                                }
                            }
                        }

                        if expanded {
                            VStack(alignment: .leading, spacing: 8) {
                                Divider().opacity(0.25)
                                HStack(alignment: .top, spacing: 10) {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(entry.tagline)
                                            .font(.system(size: 11.5))
                                            .foregroundColor(.secondary)
                                            .multilineTextAlignment(.leading)
                                            .fixedSize(horizontal: false, vertical: true)
                                        if let author = entry.author {
                                            Text("Author: \(author)")
                                                .font(.system(size: 10.5))
                                                .foregroundColor(.secondary)
                                        }
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)

                                    Group {
                                        if installed {
                                            ShelfRemoveButton(tooltip: "Remove Tool", width: storeActionWidth) {
                                                dropInManager.confirmUninstall(model.allTools.first { $0.id == entry.id })
                                            }
                                        } else {
                                            Color.clear.frame(width: storeActionWidth, height: 1)
                                        }
                                    }
                                    .frame(width: storeActionWidth, alignment: .trailing)
                                }
                            }
                            .padding(.top, 8)
                            .transition(.opacity)
                        }
                    }
                    .padding(.horizontal, 10).padding(.vertical, 8)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(ShelfTheme.cardFill))
                }
            }
        }
    }

    // MARK: Tab 1 — Your Slop Shelf (Drag Handle to Reorder Swipe Order + Remove)

    private var shelfSlopList: some View {
        let active = model.pinnedEnabledTools
        let regularTools = active.filter { !$0.manifest.isDevelopment }
        let devTools = active.filter { $0.manifest.isDevelopment }
        let personalIDs = Set(personalTools.map(\.id))

        return VStack(alignment: .leading, spacing: 8) {
            Text(active.isEmpty ? Self.shelfTooltip : "\(Self.shelfTooltip) Drag the handle to set swipe order.")
                .font(.system(size: 10.5))
                .foregroundColor(.secondary)

            if active.isEmpty {
                VStack(spacing: 8) {
                    Text("No tools on your shelf yet.")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundColor(.secondary)
                    ShelfCapsuleButton("Browse Slop Store", tint: .blue) {
                        withAnimation(.easeInOut(duration: 0.16)) { tab = 0 }
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
            } else {
                ForEach(regularTools) { tool in
                    HStack(spacing: 9) {
                        Image(systemName: "line.3.horizontal")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(.secondary)
                            .frame(width: 20, height: 24)
                            .opacity(tool.isWorkshop ? 0 : 1)
                            .help(tool.isWorkshop ? "Sloppr stays after your tools" : "Drag to reorder swipe position")

                        tool.makeIconView(size: 15)
                            .frame(width: 28, height: 28)
                            .background(Circle().fill(Color.white.opacity(0.08)))

                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(tool.manifest.name)
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .lineLimit(1)
                                // One or the other: both would squeeze out the name
                                if personalIDs.contains(tool.id) { ShelfMySlopBadge() } else { ShelfMaturityBadge(tool.manifest.maturity) }
                            }
                            Text(tool.manifest.tagline)
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 6)

                        if tool.isUserMade {
                            ShelfSymbolButton(symbol: "wrench.and.screwdriver", tooltip: "Edit / Fix \(tool.manifest.name) in Sloppr") {
                                tool.host?.openSlopprToEdit(toolID: tool.id)
                            }
                        }
                        ShelfSymbolButton(symbol: "gearshape", tooltip: "\(tool.manifest.name) Settings") {
                            onOpenToolSettings(tool.id)
                        }
                        ShelfRemoveButton(tooltip: "Remove Tool") {
                            if tool.manifest.isDropIn {
                                dropInManager.confirmUninstall(tool)
                            } else {
                                model.setEnabled(tool.id, enabled: false)
                            }
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(draggingToolID == tool.id ? Color.blue.opacity(0.20) : ShelfTheme.cardFill)
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .onTapGesture { onSelectTool(tool.id) }
                    .onDrag {
                        draggingToolID = tool.id
                        return NSItemProvider(object: tool.id as NSString)
                    }
                    .onDrop(of: [.text], delegate: ToolReorderDropDelegate(
                        targetID: tool.id,
                        draggingID: $draggingToolID,
                        model: model
                    ))
                    .contextMenu {
                        Button("Move Up") { model.moveEnabledTool(id: tool.id, by: -1) }
                        Button("Move Down") { model.moveEnabledTool(id: tool.id, by: 1) }
                        Divider()
                        Button("Remove", role: .destructive) {
                            if tool.manifest.isDropIn { dropInManager.confirmUninstall(tool) }
                            else { model.setEnabled(tool.id, enabled: false) }
                        }
                    }
                }

                if !devTools.isEmpty {
                    HStack {
                        HStack(spacing: 5) {
                            Image(systemName: "hammer.fill")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundColor(ShelfTheme.slopprDevColor)
                            Text("Drafts")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundColor(ShelfTheme.slopprDevColor)
                        }
                        Spacer()
                        Text("Beside Sloppr until you put them on your shelf")
                            .font(.system(size: 10))
                            .foregroundColor(.secondary)
                    }
                    .padding(.top, regularTools.isEmpty ? 0 : 4)

                    ForEach(devTools) { tool in
                        let draftID = DropInTool.draftID(fromDevToolID: tool.id)
                        HStack(spacing: 9) {
                            Image(systemName: "hammer.fill")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundColor(ShelfTheme.slopprDevColor)
                                .frame(width: 20, height: 24)
                                .help("Still being made in Sloppr")

                            tool.makeIconView(size: 15)
                                .frame(width: 28, height: 28)
                                .background(Circle().fill(ShelfTheme.slopprDevColor.opacity(0.18)))

                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(tool.manifest.name)
                                        .font(.system(size: 12.5, weight: .semibold))
                                        .lineLimit(1)
                                    ShelfDevBadge()
                                }
                                Text(tool.manifest.tagline)
                                    .font(.system(size: 11))
                                    .foregroundColor(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 6)

                            if tool is DropInTool {
                                ShelfSymbolButton(symbol: "wrench.and.screwdriver", tooltip: "Edit / Fix \(tool.manifest.name) in Sloppr") {
                                    if let draftID { tool.host?.openSlopprForDraft(draftID: draftID, showHandoff: true) }
                                }
                            }
                            ShelfSymbolButton(symbol: "gearshape", tooltip: "\(tool.manifest.name) Settings") {
                                onOpenToolSettings(tool.id)
                            }
                            ShelfRemoveButton(tooltip: "Close, but keep the draft in Sloppr") {
                                if let draftID {
                                    tool.host?.setDraftTestingInShelf(draftID: draftID, enabled: false)
                                }
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(ShelfTheme.slopprDevColor.opacity(0.10))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .stroke(ShelfTheme.slopprDevColor.opacity(0.40), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .onTapGesture { onSelectTool(tool.id) }
                    }
                }
            }
        }
    }

    // MARK: Tab 2 — My Slop (Personal Vibe-Coded Local Tools)

    private var mySlopList: some View {
        let personal = personalTools
        return VStack(alignment: .leading, spacing: 10) {
            Text(Self.mySlopTooltip)
                .font(.system(size: 10.5))
                .foregroundColor(.secondary)

            if personal.isEmpty {
                VStack(spacing: 10) {
                    SlopprIconView(size: 28)
                    Text("No personal tools yet")
                        .font(.system(size: 13, weight: .semibold))
                    Text("Use Sloppr to vibe-code your own private tools right onto your shelf, or drop a tool folder into Tools/.")
                        .font(.system(size: 11.5))
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                    HStack(spacing: 8) {
                        ShelfCapsuleButton("Open Sloppr", symbol: "plus", tint: .purple) {
                            model.setEnabled("slopper", enabled: true)
                            onSelectTool("slopper")
                        }
                        ShelfCapsuleButton("Open Folder", symbol: "folder", action: onOpenToolsFolder)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
            } else {
                ForEach(personal) { tool in
                    let installed = model.isEnabled(tool.id)
                    HStack(spacing: 8) {
                        tool.makeIconView(size: 15)
                            .frame(width: 28, height: 28)
                            .background(Circle().fill(Color.purple.opacity(0.22)))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(tool.manifest.name).font(.system(size: 12.5, weight: .semibold))
                            Text(tool.manifest.tagline).font(.system(size: 11)).foregroundColor(.secondary).lineLimit(1)
                        }
                        Spacer(minLength: 4)
                        if installed {
                            ShelfCapsuleButton("Open", minWidth: 54) { onSelectTool(tool.id) }
                        } else {
                            ShelfCapsuleButton("Install", tint: .blue, minWidth: 54) {
                                model.setEnabled(tool.id, enabled: true)
                                onSelectTool(tool.id)
                            }
                        }
                        ShelfSymbolButton(symbol: "wrench.and.screwdriver", tooltip: "Edit / Fix \(tool.manifest.name) in Sloppr") {
                            tool.host?.openSlopprToEdit(toolID: tool.id)
                        }
                        ShelfSymbolButton(symbol: "gearshape", tooltip: "\(tool.manifest.name) Settings") {
                            onOpenToolSettings(tool.id)
                        }
                        ShelfRemoveButton(tooltip: "Remove Tool") {
                            dropInManager.confirmUninstall(tool)
                        }
                    }
                    .padding(.horizontal, 10).padding(.vertical, 7)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(ShelfTheme.cardFill))
                }

                HStack {
                    Spacer()
                    ShelfCapsuleButton("New with Sloppr", symbol: "plus", tint: .purple) {
                        model.setEnabled("slopper", enabled: true)
                        onSelectTool("slopper")
                    }
                }
            }
        }
    }
}

private struct ToolReorderDropDelegate: DropDelegate {
    let targetID: String
    @Binding var draggingID: String?
    let model: ShelfModel

    func dropEntered(info: DropInfo) {
        guard let sourceID = draggingID, sourceID != targetID else { return }
        withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
            model.moveEnabledTool(fromID: sourceID, toID: targetID)
        }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        draggingID = nil
        return true
    }
}

// MARK: - Split Settings View (Swipeable Tool Settings + Slop Shelf Settings) ----

public struct ShelfSettingsView: View {
    @ObservedObject public var model: ShelfModel
    public let dropInManager: DropInToolManager
    @ObservedObject public var updater: AppUpdater
    public var onToggleLogin: () -> Void
    public var onShowLog: () -> Void
    public var onOpenFeedback: () -> Void
    public var onSelectToolInSettings: (String, Int) -> Void
    public var onHoldChange: ((Bool) -> Void)? = nil

    @State private var atLogin = SMAppService.mainApp.status == .enabled
    @ObservedObject private var permissionsUI = ShelfPermissionsUIState.shared

    public var body: some View {
        let pinned = model.pinnedEnabledTools
        let activeTool = model.activeTool.flatMap { model.isEnabled($0.id) ? $0 : nil } ?? pinned.first

        return VStack(alignment: .leading, spacing: 10) {
            // 1. Swipeable Active Tool-Specific Settings Section (with matching Shelf tool dots above)
            if let tool = activeTool {
                VStack(spacing: 6) {
                    if pinned.count > 1 {
                        let workshopStart = model.firstWorkshopToolID
                        HStack(spacing: 2) {
                            ForEach(Array(pinned.enumerated()), id: \.element.id) { idx, t in
                                if t.id == workshopStart {
                                    Capsule()
                                        .fill(ShelfTheme.slopprDevColor.opacity(0.50))
                                        .frame(width: 1.5, height: 8)
                                        .padding(.horizontal, 3)
                                }
                                let selected = t.id == tool.id
                                Button {
                                    let currentIdx = pinned.firstIndex(where: { $0.id == tool.id }) ?? 0
                                    onSelectToolInSettings(t.id, idx >= currentIdx ? 1 : -1)
                                } label: {
                                    ToolNotificationDot(tool: t, isSelected: selected)
                                        .frame(width: 16, height: 14)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .help(t.manifest.isDevelopment ? "\(t.manifest.name) Settings (Draft)" : "\(t.manifest.name) Settings")
                                .accessibilityLabel("\(t.manifest.name) Settings")
                            }
                        }
                        .frame(maxWidth: .infinity)
                    }

                    // Only this Tool Settings card swipes horizontally; Slop Shelf Settings below stays fixed & adjusts height
                    ZStack {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 6) {
                                tool.makeIconView(size: 13)
                                Text("\(tool.manifest.name) Settings")
                                    .font(.system(size: 12.5, weight: .bold))
                                    .foregroundColor(.white)
                                if tool.manifest.isDevelopment {
                                    ShelfDevBadge()
                                } else {
                                    Text("v\(tool.manifest.version ?? ShelfConfig.appVersion)")
                                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                                        .foregroundColor(.secondary)
                                }
                                if !tool.permissionRequirements.isEmpty {
                                    HStack(spacing: 4) {
                                        ForEach(tool.permissionRequirements, id: \.kind) { req in
                                            ShelfPermissionSymbolButton(
                                                kind: req.kind,
                                                status: permissionsUI.status(for: req.kind),
                                                size: 11,
                                                tooltipPlacement: .below
                                            ) {
                                                permissionsUI.toggleFocusToolReason(kind: req.kind, toolID: tool.id)
                                            }
                                        }
                                    }
                                }
                                Spacer()
                            }
                            .zIndex(50)

                            ToolUpdateSettingsRow(tool: tool)

                            if let customSettings = tool.makeSettingsView() {
                                customSettings
                            }

                            let removeLabel = tool.manifest.isDevelopment
                                ? "Close \"\(tool.manifest.name)\", but Keep the Draft"
                                : "Remove \"\(tool.manifest.name)\" from My Shelf"
                            ShelfSettingsRow(removeLabel) {
                                ShelfRemoveButton(tooltip: removeLabel) {
                                    if tool.manifest.isDevelopment, let draftID = DropInTool.draftID(fromDevToolID: tool.id) {
                                        tool.host?.setDraftTestingInShelf(draftID: draftID, enabled: false)
                                    } else if tool.manifest.isDropIn {
                                        dropInManager.confirmUninstall(tool)
                                    } else {
                                        model.setEnabled(tool.id, enabled: false)
                                    }
                                }
                            }
                        }
                        .padding(11)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(ShelfTheme.cardFill))
                        .id(tool.id)
                        .transition(
                            .asymmetric(
                                insertion: .move(edge: model.settingsSwipeDirection >= 0 ? .trailing : .leading)
                                    .combined(with: .opacity),
                                removal: .move(edge: model.settingsSwipeDirection >= 0 ? .leading : .trailing)
                                    .combined(with: .opacity)
                            )
                        )
                    }
                    .clipped()
                    .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .onHover { model.hoveringToolSettings = $0 }
                }

                Divider().opacity(0.3)
            }

            // 2. Global Slop Shelf Settings Section (never swipes; glides vertically as Tool Settings height changes)
            VStack(spacing: 10) {
                HStack(spacing: 6) {
                    ShelfLogoView(size: 13)
                    Text("Slop Shelf Settings")
                        .font(.system(size: 12.5, weight: .bold))
                        .foregroundColor(.white)
                    Spacer()
                }

                if let rel = updater.availableUpdate {
                    let installFailed = updater.statusKind == .error
                    ShelfUpdateRow(
                        detail: updater.updating || installFailed
                            ? updater.statusText
                            : "\(ShelfConfig.appVersion) → \(rel.version)",
                        failed: installFailed,
                        busy: updater.updating,
                        links: [rel.pageLink].compactMap { $0 },
                        actionTitle: "Update & Relaunch"
                    ) {
                        Task { await updater.installAvailableUpdate() }
                    }
                }

                row("Open when pointing at the notch / top edge") { Toggle("", isOn: $model.openOnHover) }
                if model.openOnHover {
                    row("Wait before opening") {
                        Text(String(format: "%.1f s", model.hoverDelay)).monospacedDigit().foregroundColor(.secondary)
                        Slider(value: $model.hoverDelay, in: 0.1...1.0).frame(width: 120)
                    }
                }
                row("Enable on displays without a notch") { Toggle("", isOn: $model.nonNotchEnabled) }
                if model.nonNotchEnabled {
                    row("Show floating status pill below menu bar") { Toggle("", isOn: $model.nonNotchActivePill) }
                }
                row("Smart auto-switch on clipboard / drop") { Toggle("", isOn: $model.smartAutoSwitch) }
                row("Play sound on alerts") { Toggle("", isOn: $model.soundEnabled) }
                #if DEBUG
                row("Agent inspection (debug capture)") { Toggle("", isOn: $model.agentInspection) }
                #endif
                row("Open at login") {
                    Toggle("", isOn: Binding(
                        get: { atLogin },
                        set: { _ in
                            onToggleLogin()
                            atLogin = SMAppService.mainApp.status == .enabled
                        }
                    ))
                }

                ShelfPermissionsSettingsSection(tools: model.enabledTools, uiState: permissionsUI)

                if !updater.statusText.isEmpty && updater.availableUpdate == nil {
                    ShelfBanner(
                        updater.statusText,
                        style: updaterBannerStyle(updater.statusKind),
                        dismissLabel: "Dismiss status",
                        onDismiss: { updater.clearStatus() }
                    )
                }

                HStack(spacing: 10) {
                    ShelfSymbolButton(
                        symbol: "ladybug",
                        tooltip: "Report Issue",
                        width: 46,
                        height: 28,
                        action: onOpenFeedback
                    )
                    ShelfSymbolButton(
                        symbol: "arrow.triangle.2.circlepath",
                        tooltip: "Check for Updates",
                        width: 46,
                        height: 28,
                        busy: updater.checking
                    ) {
                        Task { await updater.checkForUpdates(silent: false) }
                    }
                    ShelfSymbolButton(
                        symbol: "scroll",
                        tooltip: "Show Log",
                        width: 46,
                        height: 28,
                        action: onShowLog
                    )
                }
                .padding(.top, 2)

                HStack(spacing: 6) {
                    Text("\(ShelfConfig.appName) \(ShelfConfig.displayVersion)")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                    ShelfMaturityBadge(ShelfConfig.appMaturity)
                }
            }
        }
        .toggleStyle(ShelfSwitchStyle())
        .controlSize(.mini)
        .labelsHidden()
        .padding(EdgeInsets(top: 8, leading: 22, bottom: 14, trailing: 22))
        .frame(width: ShelfSizeClass.standard.width)
        .onAppear {
            // Always refresh in case the user changed Open at Login or macOS Permissions in System Settings
            atLogin = SMAppService.mainApp.status == .enabled
            permissionsUI.onHoldChange = onHoldChange
            permissionsUI.refresh()
        }
        .onDisappear {
            model.hoveringToolSettings = false
            // Keep active System Settings Grant/Revoke prompts intact if the shelf closes while switching to System Settings;
            // otherwise collapse cleanly back to default when leaving Settings.
            permissionsUI.collapseIfIdle()
        }
    }

    private func updaterBannerStyle(_ kind: AppUpdater.StatusKind) -> ShelfBannerStyle {
        switch kind {
        case .info: return .info
        case .success: return .success
        case .warning: return .warning
        case .error: return .error
        }
    }

    private func row<C: View>(_ label: String, @ViewBuilder _ control: () -> C) -> some View {
        HStack(spacing: 8) {
            Text(label)
            Spacer()
            control()
        }
        .font(.system(size: 12.5, weight: .medium))
        .frame(minHeight: 20)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - 1-Click Feedback → GitHub Issues Sheet ---------------------------------

public struct ShelfFeedbackView: View {
    @ObservedObject public var model: ShelfModel
    public var onDone: () -> Void

    @State private var category: FeedbackCategory = .bug
    @State private var title = ""
    @State private var details = ""
    @State private var includeDiagnostics = true
    @State private var sending = false
    @State private var statusMessage = ""
    @State private var issueLink: ShelfLink?
    @State private var errorMessage = ""

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Report Issue to GitHub").font(.system(size: 14, weight: .semibold))
                Spacer()
                Button("Back") {
                    model.feedbackToolID = nil
                    onDone()
                }
                    .buttonStyle(.plain)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(.secondary)
            }

            if let tid = model.feedbackToolID {
                let toolName = model.allTools.first(where: { $0.id == tid })?.manifest.name ?? tid
                HStack(spacing: 6) {
                    Image(systemName: "tag.fill")
                        .font(.system(size: 10))
                        .foregroundColor(.purple)
                    Text("Tool: \(toolName) (routes back to creator in Sloppr)")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundColor(.secondary)
                    Spacer()
                    Button { model.feedbackToolID = nil } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Remove tool tag")
                }
                .padding(.horizontal, 9).frame(height: 24)
                .background(Capsule().fill(Color.purple.opacity(0.16)))
            }

            HStack(spacing: 6) {
                ForEach(FeedbackCategory.allCases) { cat in
                    let active = category == cat
                    Button { category = cat } label: {
                        Text(cat.title)
                            .font(.system(size: 11.5, weight: active ? .semibold : .medium))
                            .foregroundColor(active ? .white : .secondary)
                            .padding(.horizontal, 10).frame(height: 24)
                            .background(Capsule().fill(Color.white.opacity(active ? 0.18 : 0.06)))
                    }
                    .buttonStyle(.plain)
                }
            }

            TextField("", text: $title, prompt: Text("Short summary (optional)").foregroundColor(.gray))
                .textFieldStyle(.plain)
                .font(.system(size: 12.5))
                .padding(.horizontal, 12).frame(height: 30)
                .shelfGlass(Capsule())

            TextEditor(text: $details)
                .font(.system(size: 12))
                .scrollContentBackground(.hidden)
                .padding(8)
                .frame(height: 76)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.09)))
                .overlay(alignment: .topLeading) {
                    if details.isEmpty {
                        Text("What happened, or what tool/change would help?")
                            .font(.system(size: 12))
                            .foregroundColor(.gray)
                            .padding(.horizontal, 13).padding(.vertical, 10)
                            .allowsHitTesting(false)
                    }
                }

            Toggle("Attach system info & redacted recent logs", isOn: $includeDiagnostics)
                .toggleStyle(ShelfSwitchStyle())
                .font(.system(size: 11.5, weight: .medium))

            if !statusMessage.isEmpty {
                ShelfBanner(
                    statusMessage,
                    style: .success,
                    dismissLabel: "Dismiss notice",
                    onDismiss: { statusMessage = "" },
                    trailing: { EmptyView() },
                    footer: { ShelfLinkRow([issueLink].compactMap { $0 }) }
                )
            }
            if !errorMessage.isEmpty {
                ShelfErrorBanner(errorMessage, onDismiss: { errorMessage = "" })
            }

            HStack {
                Text(ShelfConfig.feedbackEndpoint == nil
                     ? "Opens a pre-filled GitHub Issue with diagnostics."
                     : "Posts publicly on GitHub — no login needed.")
                    .font(.system(size: 10.5))
                    .foregroundColor(.secondary)
                Spacer()
                ShelfCapsuleButton(sending ? "Sending…" : "Send to GitHub", symbol: "paperplane.fill", tint: .blue) {
                    send()
                }
            }
        }
        .padding(ShelfTheme.bodyInsets)
        .frame(width: ShelfSizeClass.standard.width)
        .onAppear {
            if !model.feedbackPrefillTitle.isEmpty {
                title = model.feedbackPrefillTitle
                model.feedbackPrefillTitle = ""
            }
            if !model.feedbackPrefillDetails.isEmpty {
                details = model.feedbackPrefillDetails
                model.feedbackPrefillDetails = ""
            }
        }
    }

    private func send() {
        guard !sending else { return }
        sending = true
        errorMessage = ""
        statusMessage = ""
        issueLink = nil
        let enabled = model.enabledTools.map(\.manifest.name)
        Task {
            defer { sending = false }
            do {
                let res = try await FeedbackReporter.submit(
                    category: category,
                    title: title,
                    message: details,
                    includeDiagnostics: includeDiagnostics,
                    enabledTools: enabled,
                    toolID: model.feedbackToolID
                )
                statusMessage = res.openedInBrowser
                    ? "Opened pre-filled issue on GitHub!"
                    : "Sent! Created GitHub issue."
                issueLink = res.issueLink
                title = ""
                details = ""
                model.feedbackToolID = nil
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}
