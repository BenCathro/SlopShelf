import AppKit
import ServiceManagement
import ShelfCore
import SwiftUI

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

    public init(
        model: ShelfModel,
        state: PanelState,
        controller: NotchController,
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

        return ZStack(alignment: .top) {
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
        let size = state.showContent
            ? state.openVisualSize
            : state.closedVisualSize(badge: model.activeBadge, showNonNotchPill: model.nonNotchActivePill)
        let cornerRadius: CGFloat = state.showContent ? ShelfTheme.floatingIslandRadius : (state.dragging ? 18 : 14)
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let topPad: CGFloat = isInvisibleTrigger ? 0 : (state.showContent ? state.floatingTopInset : ShelfMetrics.floatingPillShadowTop)
        // Slide physically out from the top screen bezel underneath the translucent/Liquid Glass menu bar!
        let slideOffset: CGFloat = (state.showContent && !state.expanded)
            ? -(state.floatingTopInset + size.height + 20)
            : 0

        return ZStack(alignment: .top) {
            if isInvisibleTrigger {
                // Invisible top-edge trigger strip — zero menu bar clutter when idle!
                Color.white.opacity(0.001)
            } else {
                ShelfTheme.floatingFill
                if state.showContent {
                    openChrome
                        .frame(width: state.openWidth)
                } else if state.dragging {
                    Label(state.dragLabel, systemImage: "arrow.down.circle.fill")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let b = model.activeBadge {
                    floatingActivePill(badge: b)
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
            color: Color.black.opacity(isInvisibleTrigger ? 0 : (state.showContent ? 0.50 : 0.35)),
            radius: state.showContent ? 4 : 2,
            x: 0,
            y: state.showContent ? 2 : 1
        )
        .shadow(
            color: Color.black.opacity(isInvisibleTrigger ? 0 : (state.showContent ? 0.65 : 0.45)),
            radius: state.showContent ? 18 : 10,
            x: 0,
            y: state.showContent ? 10 : 5
        )
        .offset(y: slideOffset)
        .padding(.top, topPad)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .environment(\.colorScheme, .dark)
    }

    private func floatingActivePill(badge: ShelfBadge) -> some View {
        let badgeTool = model.allTools.first { $0.id == model.activeBadgeToolID }
        return HStack(spacing: 8) {
            if let badgeTool {
                badgeTool.makeIconView(size: 12)
            } else {
                ShelfLogoShape().fill(Color.white).frame(width: 12, height: 12)
            }
            if case .live(let text) = badge {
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
    }

    // MARK: Open Shelf Chrome (Pinned Favorites + `+` Library + Pin + Settings)

    private var openChrome: some View {
        VStack(spacing: 0) {
            headerBar
                .padding(.leading, 14)
                .padding(.trailing, 10)
                .frame(height: state.headerHeight)

            ScrollView(.vertical) {
                currentBodyView
                    .background(GeometryReader { g in
                        Color.clear.preference(key: HeightPreferenceKey.self, value: [model.currentContentID: g.size.height])
                    })
                    .id(model.currentContentID)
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
        .overlay(alignment: .bottom) {
            let pinned = model.pinnedEnabledTools
            if model.activeSystemPane == nil && pinned.count > 1 {
                HStack(spacing: 5) {
                    ForEach(pinned) { t in
                        Circle()
                            .fill(Color.white.opacity(t.id == model.selectedToolID ? 0.9 : 0.28))
                            .frame(width: 5, height: 5)
                    }
                }
                .padding(.bottom, 5)
            }
        }
    }

    private var headerBar: some View {
        let pinned = model.pinnedEnabledTools
        return HStack(spacing: 4) {
            if pinned.isEmpty {
                HStack(spacing: 6) {
                    ShelfLogoShape().fill(Color.white).frame(width: 14, height: 14)
                    Text(ShelfConfig.appName).font(.system(size: 13, weight: .bold)).foregroundColor(.white)
                }
            } else if pinned.count == 1, let only = pinned.first {
                Button { controller?.selectTool(id: only.id) } label: {
                    HStack(spacing: 6) {
                        only.makeIconView(size: 13)
                        Text(only.manifest.name)
                            .font(.system(size: 13, weight: .bold))
                            .foregroundColor(.white)
                    }
                    .padding(.horizontal, 6)
                    .frame(height: 26)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } else {
                // Pinned favorites quick-switcher strip (also navigable via two-finger horizontal swipe)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        ForEach(pinned) { tool in
                            let selected = model.activeSystemPane == nil && model.selectedToolID == tool.id
                            Button { controller?.selectTool(id: tool.id) } label: {
                                HStack(spacing: 5) {
                                    tool.makeIconView(size: 12)
                                    if selected {
                                        Text(tool.manifest.name)
                                            .font(.system(size: 12, weight: .semibold))
                                            .foregroundColor(.white)
                                            .lineLimit(1)
                                    }
                                }
                                .padding(.horizontal, selected ? 9 : 7)
                                .frame(height: 24)
                                .background(
                                    Capsule().fill(Color.white.opacity(selected ? 0.14 : 0.0))
                                )
                                .contentShape(Capsule())
                            }
                            .buttonStyle(.plain)
                            .help(tool.manifest.name)
                            .accessibilityLabel(tool.manifest.name)
                        }
                    }
                }
            }

            Spacer(minLength: 4)

            headerIcon(
                "plus",
                name: "Tools & GitHub Library",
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
                onOpenToolsFolder: onOpenToolsFolder
            )
        case .settings:
            ShelfSettingsView(
                model: model,
                updater: updater,
                onToggleLogin: onToggleLogin,
                onShowLog: onShowLog,
                onOpenFeedback: { controller?.toggleSystemPane(.feedback) }
            )
        case .feedback:
            ShelfFeedbackView(
                model: model,
                onDone: { controller?.toggleSystemPane(.settings) }
            )
        case nil:
            if let tool = model.activeTool {
                tool.makeView()
            } else {
                VStack(spacing: 10) {
                    Text("No tools enabled")
                        .font(.system(size: 14, weight: .semibold))
                    Text("Click + in the top right to enable built-in tools or install from GitHub.")
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                    ShelfCapsuleButton("Open Tool Library", symbol: "plus", tint: .blue) {
                        controller?.toggleSystemPane(.library)
                    }
                }
                .padding(ShelfTheme.bodyInsets)
                .frame(width: ShelfSizeClass.standard.width)
            }
        }
    }
}

// MARK: - Below-Menu-Bar Nudge Toast View ----------------------------------------

public struct ShelfNudgeView: View {
    public let tool: ShelfTool?
    public let badge: ShelfBadge
    public let text: String
    @ObservedObject public var state: NudgeState
    public let onClick: () -> Void

    public init(tool: ShelfTool?, badge: ShelfBadge, text: String, state: NudgeState, onClick: @escaping () -> Void) {
        self.tool = tool
        self.badge = badge
        self.text = text
        self.state = state
        self.onClick = onClick
    }

    public var body: some View {
        HStack(spacing: 8) {
            if let tool {
                tool.makeIconView(size: 13)
            } else {
                ShelfLogoShape().fill(Color.white).frame(width: 13, height: 13)
            }
            Text(text)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundColor(.white)
                .lineLimit(1)
                .truncationMode(.tail)
            ShelfBadgeView(badge: badge)
        }
        .padding(.horizontal, 14)
        .frame(height: 34)
        .background(Capsule().fill(ShelfTheme.floatingFill))
        .overlay(Capsule().stroke(ShelfTheme.borderStroke, lineWidth: 0.75))
        .shadow(color: .black.opacity(0.24), radius: 2, x: 0, y: 1)
        .shadow(color: .black.opacity(0.32), radius: 8, x: 0, y: 4)
        .contentShape(Capsule())
        .onTapGesture(perform: onClick)
        .scaleEffect(state.shown ? 1 : 0.65, anchor: .top)
        .offset(y: state.shown ? 0 : -8)
        .opacity(state.shown ? 1 : 0)
        .padding(.top, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .environment(\.colorScheme, .dark)
    }
}

// MARK: - `+` Tool Library (Enable/Pin Built-in + Browse/Install from GitHub) ----

public struct ToolLibraryView: View {
    @ObservedObject public var model: ShelfModel
    @ObservedObject public var dropInManager: DropInToolManager
    public var onSelectTool: (String) -> Void
    public var onOpenToolsFolder: () -> Void

    @State private var tab = 0   // 0 = Installed, 1 = GitHub Catalog
    @State private var installError = ""

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                tabButton("My Tools", index: 0)
                tabButton("Install from GitHub", index: 1)
                Spacer()
                Button(action: onOpenToolsFolder) {
                    Image(systemName: "folder")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(.secondary)
                        .frame(width: 26, height: 26)
                }
                .buttonStyle(.plain)
                .help("Open drop-in Tools folder")
            }

            if tab == 0 {
                installedList
            } else {
                githubCatalogList
            }
        }
        .padding(ShelfTheme.bodyInsets)
        .frame(width: ShelfSizeClass.standard.width)
    }

    private func tabButton(_ title: String, index: Int) -> some View {
        let active = tab == index
        return Button {
            withAnimation(.easeInOut(duration: 0.16)) { tab = index }
            if index == 1 && dropInManager.remoteCatalog.isEmpty {
                Task { await dropInManager.refreshCatalog() }
            }
        } label: {
            Text(title)
                .font(.system(size: 12, weight: active ? .semibold : .medium))
                .foregroundColor(active ? .white : .secondary)
                .padding(.horizontal, 11)
                .frame(height: 26)
                .background(Capsule().fill(Color.white.opacity(active ? 0.16 : 0.05)))
        }
        .buttonStyle(.plain)
    }

    private var installedList: some View {
        VStack(spacing: 8) {
            ForEach(model.allTools.filter(\.manifest.inPicker)) { tool in
                HStack(spacing: 10) {
                    tool.makeIconView(size: 15)
                        .frame(width: 28, height: 28)
                        .background(Circle().fill(Color.white.opacity(0.08)))

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(tool.manifest.name)
                                .font(.system(size: 12.5, weight: .semibold))
                            if tool.manifest.isDropIn {
                                Text("GitHub")
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .padding(.horizontal, 5).padding(.vertical, 1)
                                    .background(Capsule().fill(Color.purple.opacity(0.3)))
                            }
                        }
                        Text(tool.manifest.tagline)
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 6)

                    if model.isEnabled(tool.id) {
                        Button { model.togglePinned(tool.id) } label: {
                            Image(systemName: model.isPinned(tool.id) ? "star.fill" : "star")
                                .font(.system(size: 12))
                                .foregroundColor(model.isPinned(tool.id) ? .yellow : .secondary)
                                .frame(width: 24, height: 24)
                        }
                        .buttonStyle(.plain)
                        .help(model.isPinned(tool.id) ? "Remove from favorite bar" : "Pin to favorite bar")
                    }

                    if tool.manifest.isDropIn {
                        Button { dropInManager.uninstall(id: tool.id) } label: {
                            Image(systemName: "trash")
                                .font(.system(size: 11.5))
                                .foregroundColor(.secondary)
                                .frame(width: 24, height: 24)
                        }
                        .buttonStyle(.plain)
                        .help("Uninstall drop-in tool")
                    }

                    Toggle("", isOn: Binding(
                        get: { model.isEnabled(tool.id) },
                        set: { model.setEnabled(tool.id, enabled: $0) }
                    ))
                    .toggleStyle(ShelfSwitchStyle())
                    .labelsHidden()
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(ShelfTheme.cardFill))
                .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .onTapGesture {
                    if model.isEnabled(tool.id) { onSelectTool(tool.id) }
                }
            }
        }
    }

    private var githubCatalogList: some View {
        VStack(spacing: 10) {
            if dropInManager.loadingCatalog {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Loading GitHub tool catalog…").font(.system(size: 12)).foregroundColor(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 54)
            } else if !dropInManager.catalogError.isEmpty {
                VStack(spacing: 8) {
                    Text(dropInManager.catalogError)
                        .font(.system(size: 11.5))
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                    ShelfCapsuleButton("Retry", symbol: "arrow.clockwise") {
                        Task { await dropInManager.refreshCatalog() }
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            } else if dropInManager.remoteCatalog.isEmpty {
                VStack(spacing: 8) {
                    Text("No remote tools published in the registry yet.")
                        .font(.system(size: 12)).foregroundColor(.secondary)
                    Text("Publish a registry.json in your GitHub tools repo to install drop-in tools in 1 click.")
                        .font(.system(size: 11)).foregroundColor(.secondary).multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
            } else {
                ForEach(dropInManager.remoteCatalog) { entry in
                    let installed = model.allTools.contains { $0.id == entry.id }
                    let busy = dropInManager.installingIDs.contains(entry.id)
                    HStack(spacing: 10) {
                        Image(systemName: entry.symbol)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(.purple)
                            .frame(width: 28, height: 28)
                            .background(Circle().fill(Color.white.opacity(0.08)))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(entry.name).font(.system(size: 12.5, weight: .semibold))
                            Text(entry.tagline).font(.system(size: 11)).foregroundColor(.secondary).lineLimit(1)
                        }
                        Spacer()
                        if busy {
                            ProgressView().controlSize(.small)
                        } else if installed {
                            Text("Installed")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundColor(.green)
                        } else {
                            ShelfCapsuleButton("Install", tint: .blue) {
                                installError = ""
                                Task {
                                    do { try await dropInManager.install(entry) }
                                    catch { installError = error.localizedDescription }
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 10).padding(.vertical, 7)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(ShelfTheme.cardFill))
                }
            }

            if !installError.isEmpty {
                ShelfErrorBanner(installError)
            }
        }
    }
}

// MARK: - Settings View ----------------------------------------------------------

public struct ShelfSettingsView: View {
    @ObservedObject public var model: ShelfModel
    @ObservedObject public var updater: AppUpdater
    public var onToggleLogin: () -> Void
    public var onShowLog: () -> Void
    public var onOpenFeedback: () -> Void

    @State private var atLogin = SMAppService.mainApp.status == .enabled

    public var body: some View {
        VStack(spacing: 10) {
            if let rel = updater.availableUpdate {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.down.circle.fill").foregroundColor(.blue)
                    Text("Slop Shelf \(rel.version) available")
                        .font(.system(size: 12, weight: .semibold))
                    Spacer()
                    ShelfCapsuleButton(updater.updating ? "Updating…" : "Update & Relaunch", tint: .blue) {
                        Task { await updater.installAvailableUpdate() }
                    }
                }
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.blue.opacity(0.18)))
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
            row("Open at login") {
                Toggle("", isOn: Binding(
                    get: { atLogin },
                    set: { _ in
                        onToggleLogin()
                        atLogin = SMAppService.mainApp.status == .enabled
                    }
                ))
            }

            if !updater.statusText.isEmpty {
                Text(updater.statusText)
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
            }

            HStack(spacing: 8) {
                ShelfCapsuleButton("Report Issue", symbol: "ladybug", tint: .blue, action: onOpenFeedback)
                ShelfCapsuleButton(updater.checking ? "Checking…" : "Check Updates") {
                    Task { await updater.checkForUpdates(silent: false) }
                }
                ShelfCapsuleButton("Show Log", action: onShowLog)
            }
            .padding(.top, 2)

            Text("\(ShelfConfig.appName) \(ShelfConfig.appVersion)")
                .font(.system(size: 11))
                .foregroundColor(.secondary)
        }
        .toggleStyle(ShelfSwitchStyle())
        .controlSize(.mini)
        .labelsHidden()
        .padding(EdgeInsets(top: 10, leading: 22, bottom: 14, trailing: 22))
        .frame(width: ShelfSizeClass.standard.width)
        .onAppear {
            // Always refresh in case the user changed Open at Login via menu bar or System Settings
            atLogin = SMAppService.mainApp.status == .enabled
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
    @State private var errorMessage = ""

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Report Issue to GitHub").font(.system(size: 14, weight: .semibold))
                Spacer()
                Button("Back", action: onDone)
                    .buttonStyle(.plain)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(.secondary)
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
                Text(statusMessage).font(.system(size: 11.5, weight: .medium)).foregroundColor(.green)
            }
            if !errorMessage.isEmpty {
                ShelfErrorBanner(errorMessage)
            }

            HStack {
                Text(ShelfConfig.feedbackEndpoint == nil
                     ? "Opens a pre-filled GitHub Issue with diagnostics."
                     : "Sends straight to GitHub Issues — no login needed.")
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
        let enabled = model.enabledTools.map(\.manifest.name)
        Task {
            defer { sending = false }
            do {
                let res = try await FeedbackReporter.submit(
                    category: category,
                    title: title,
                    message: details,
                    includeDiagnostics: includeDiagnostics,
                    enabledTools: enabled
                )
                statusMessage = res.openedInBrowser
                    ? "Opened pre-filled issue on GitHub!"
                    : "Sent! Created GitHub issue."
                title = ""
                details = ""
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}
