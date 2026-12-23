import AppKit
import SwiftUI

// MARK: - Layout Constants -------------------------------------------------------

public enum ShelfMetrics {
    public static let notchFlare: CGFloat = 10
    public static let panelMargin: CGFloat = 14        // breathing room for spring overshoot on notched displays
    public static let notchLip: CGFloat = 6            // closed progress bar overhang below physical notch
    public static let floatingGapBelowMenuBar: CGFloat = 12
    public static let floatingShadowTop: CGFloat = 18
    public static let floatingShadowSide: CGFloat = 40
    public static let floatingShadowBottom: CGFloat = 50
    public static let floatingPillShadowTop: CGFloat = 12
    public static let floatingPillShadowSide: CGFloat = 24
    public static let floatingPillShadowBottom: CGFloat = 28
    public static let floatingPillSize = CGSize(width: 176, height: 28)
    public static let edgeTriggerSize = CGSize(width: 200, height: 4)
    public static let closeDelay: Double = 0.48
    public static let typingHold: Double = 10.0
    public static let openAnim: Double = 0.34
    public static let nudgeDuration: Double = 5.0
    public static let bounceEvery: Double = 20.0
}

// MARK: - Per-Display Panel State ------------------------------------------------

@MainActor
public final class PanelState: ObservableObject {
    public var isOpen = false
    @Published public var expanded = false
    @Published public var showContent = false
    @Published public var dragging = false
    @Published public var dragLabel = "Drop into Slop Shelf"
    @Published public var bouncing = false
    @Published public var bodyHeight: CGFloat = 140
    @Published public var retainedExtraHeight: CGFloat = 0
    @Published public var openWidth: CGFloat = ShelfSizeClass.standard.width
    /// On non-notch displays, true when the current open/close transition morphs
    /// directly from or back to a visible floating pill instead of sliding from the top screen edge.
    @Published public var floatingPillTransition = false
    /// Snapshot of the pill geometry & content used while morphing open/closed on non-notch displays.
    @Published public var transitionPillSize: CGSize = ShelfMetrics.floatingPillSize
    @Published public var transitionPillCornerRadius: CGFloat = 14
    @Published public var transitionPillBadge: ShelfBadge?
    @Published public var transitionPillToolID: String?
    @Published public var transitionPillDragLabel: String?

    public var heights: [String: CGFloat] = [:]
    public var maxBody: CGFloat = 700
    public let hasNotch: Bool
    public let notchSize: CGSize
    public let menuBarHeight: CGFloat

    public init(hasNotch: Bool, notchSize: CGSize, menuBarHeight: CGFloat = 0) {
        self.hasNotch = hasNotch
        self.notchSize = notchSize
        self.menuBarHeight = menuBarHeight
    }

    /// Distance from top of screen to visual top of the floating island on non-notch screens.
    /// Guarantees room for both the menu bar and an unclipped top elevation shadow.
    public var floatingTopInset: CGFloat {
        max(ShelfMetrics.floatingShadowTop, menuBarHeight + ShelfMetrics.floatingGapBelowMenuBar)
    }

    /// Top shadow padding inside the closed floating pill window (whose top edge sits at `visibleFrame.maxY`).
    /// Aligns the closed pill's top edge identically with `floatingTopInset` in screen coordinates so
    /// expanding from or collapsing back to the floating pill has zero vertical shift.
    public var floatingPillTopPad: CGFloat {
        max(ShelfMetrics.floatingPillShadowTop, floatingTopInset - menuBarHeight)
    }

    public var headerHeight: CGFloat {
        hasNotch ? max(notchSize.height, 34) : 36
    }

    public var openVisualSize: CGSize {
        let extra = hasNotch ? ShelfMetrics.notchFlare * 2 : 0
        return CGSize(width: openWidth + extra, height: headerHeight + bodyHeight)
    }

    public func openWindowSize(body: CGFloat, width: CGFloat) -> CGSize {
        if hasNotch {
            let extra = ShelfMetrics.notchFlare * 2
            return CGSize(
                width: width + extra + ShelfMetrics.floatingShadowSide * 2,
                height: headerHeight + body + ShelfMetrics.floatingShadowBottom
            )
        }
        return CGSize(
            width: width + ShelfMetrics.floatingShadowSide * 2,
            height: floatingTopInset + headerHeight + body + ShelfMetrics.floatingShadowBottom
        )
    }

    public func closedWindowSize(badge: ShelfBadge?, showNonNotchPill: Bool) -> CGSize {
        let visual = closedVisualSize(badge: badge, showNonNotchPill: showNonNotchPill)
        let isFloatingVisible = !hasNotch && (dragging || (badge != nil && showNonNotchPill))
        guard isFloatingVisible else { return visual }
        return CGSize(
            width: visual.width + ShelfMetrics.floatingPillShadowSide * 2,
            height: visual.height + floatingPillTopPad + ShelfMetrics.floatingPillShadowBottom
        )
    }

    /// Configures whether an opening transition from the closed state morphs out of a visible floating pill
    /// (active badge pill or drag pill) instead of sliding out from the top screen edge.
    public func prepareOpenTransition(badge: ShelfBadge?, toolID: String?, showNonNotchPill: Bool) {
        guard !showContent else { return }
        let hasVisiblePill = !hasNotch && (dragging || (showNonNotchPill && badge != nil))
        floatingPillTransition = hasVisiblePill
        if hasVisiblePill {
            transitionPillSize = closedVisualSize(badge: badge, showNonNotchPill: showNonNotchPill)
            transitionPillCornerRadius = dragging ? 18 : 14
            transitionPillBadge = dragging ? nil : badge
            transitionPillToolID = dragging ? nil : toolID
            transitionPillDragLabel = dragging ? dragLabel : nil
        } else {
            transitionPillBadge = nil
            transitionPillToolID = nil
            transitionPillDragLabel = nil
        }
    }

    /// Configures whether a closing transition collapses back into a visible floating pill
    /// or slides back behind the top screen edge. Returns the resulting `floatingPillTransition` flag
    /// so callers can commit it inside the same `withAnimation` transaction as `expanded = false`.
    public func prepareCloseTransition(badge: ShelfBadge?, toolID: String?, showNonNotchPill: Bool) -> Bool {
        let pillRemains = !hasNotch && showNonNotchPill && badge != nil
        if pillRemains {
            transitionPillSize = ShelfMetrics.floatingPillSize
            transitionPillCornerRadius = 14
            transitionPillBadge = badge
            transitionPillToolID = toolID
            transitionPillDragLabel = nil
        }
        return pillRemains
    }

    public func clearTransitionState() {
        floatingPillTransition = false
        transitionPillBadge = nil
        transitionPillToolID = nil
        transitionPillDragLabel = nil
    }

    public func closedVisualSize(badge: ShelfBadge?, showNonNotchPill: Bool) -> CGSize {
        if dragging {
            if hasNotch {
                return CGSize(width: max(notchSize.width, 160) + 110, height: notchSize.height + 36)
            }
            return CGSize(width: 240, height: 36)
        }
        if hasNotch {
            var s = notchSize
            if badge != nil { s.height += ShelfMetrics.notchLip }
            if bouncing { s.height += 6 }
            return s
        } else {
            if badge != nil && showNonNotchPill {
                var s = ShelfMetrics.floatingPillSize
                if bouncing { s.height += 4; s.width += 8 }
                return s
            }
            return ShelfMetrics.edgeTriggerSize
        }
    }
}

// MARK: - Geometry Shapes --------------------------------------------------------

/// Seamless hardware notch silhouette (flat top with concave outward flares, rounded bottom).
public struct NotchShape: Shape {
    public var radius: CGFloat
    public var flare: CGFloat

    public init(radius: CGFloat, flare: CGFloat) {
        self.radius = radius
        self.flare = flare
    }

    public var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(radius, flare) }
        set { radius = newValue.first; flare = newValue.second }
    }

    public func path(in r: CGRect) -> Path {
        let f = max(0, min(flare, r.height / 2))
        let l = r.minX + f
        let x = r.maxX - f
        let k = max(0, min(radius, (r.height - f) / 2, (x - l) / 2))
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.minY))
        p.addQuadCurve(to: CGPoint(x: l, y: r.minY + f), control: CGPoint(x: l, y: r.minY))
        p.addLine(to: CGPoint(x: l, y: r.maxY - k))
        p.addArc(tangent1End: CGPoint(x: l, y: r.maxY), tangent2End: CGPoint(x: l + k, y: r.maxY), radius: k)
        p.addLine(to: CGPoint(x: x - k, y: r.maxY))
        p.addArc(tangent1End: CGPoint(x: x, y: r.maxY), tangent2End: CGPoint(x: x, y: r.maxY - k), radius: k)
        p.addLine(to: CGPoint(x: x, y: r.minY + f))
        p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.minY), control: CGPoint(x: x, y: r.minY))
        p.closeSubpath()
        return p
    }
}

public struct HeightPreferenceKey: PreferenceKey {
    public static var defaultValue: [String: CGFloat] = [:]
    public static func reduce(value: inout [String: CGFloat], nextValue: () -> [String: CGFloat]) {
        value.merge(nextValue()) { $1 }
    }
}

// MARK: - AppKit Hosting Panels --------------------------------------------------

/// Borderless non-activating panel anchored either behind a hardware notch or floating cleanly below the menu bar.
public final class NotchPanel: NSPanel {
    public let state: PanelState
    public let hostScreen: NSScreen
    public var lastKey = Date.distantPast
    /// Bumped when this panel opens or closes. Kept per panel so opening one display never cancels another's close.
    var closeGeneration = 0
    public var onEscape: () -> Void = {}

    public init(screen: NSScreen) {
        hostScreen = screen
        let notched = screen.safeAreaInsets.top > 0
        var size = ShelfMetrics.edgeTriggerSize
        if notched {
            if let l = screen.auxiliaryTopLeftArea, let r = screen.auxiliaryTopRightArea, r.minX > l.maxX {
                size = CGSize(width: r.minX - l.maxX, height: screen.safeAreaInsets.top)
            } else {
                // Safe fallback preserving physical notch height so the bar isn't buried inside the notch.
                size = CGSize(width: 200, height: screen.safeAreaInsets.top)
            }
        }
        let menuBar = max(0, screen.frame.maxY - screen.visibleFrame.maxY)
        state = PanelState(hasNotch: notched, notchSize: size, menuBarHeight: menuBar)
        state.maxBody = max(240, screen.visibleFrame.height * 0.80 - state.headerHeight)

        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        canHide = false
        isMovable = false
        appearance = NSAppearance(named: .darkAqua)
        level = Self.overMenuBarLevel
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        if notched {
            collectionBehavior.insert(.fullScreenAuxiliary)
        }
    }

    /// Above the menu bar (used for physical notched screens and the 4pt invisible idle top-edge trigger).
    public static let overMenuBarLevel = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
    /// Directly beneath the menu bar (used for open/active floating islands on non-notch screens so they glide under the glass menu bar!).
    public static let underMenuBarLevel = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue - 1)

    public override var canBecomeKey: Bool { state.isOpen }
    public override var canBecomeMain: Bool { false }
    public override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
    public override func cancelOperation(_ sender: Any?) { onEscape() }

    public override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown { lastKey = Date() }
        super.sendEvent(event)
    }

    /// Standard editing shortcuts (including ⌘⇧Z Redo and Caps Lock resilience) without stealing frontmost app focus.
    public override func performKeyEquivalent(with event: NSEvent) -> Bool {
        lastKey = Date()
        let mods = event.modifierFlags.intersection([.command, .shift, .option, .control])
        let key = (event.charactersIgnoringModifiers ?? "").lowercased()
        if mods == .command {
            let map = ["v": "paste:", "c": "copy:", "x": "cut:", "a": "selectAll:", "z": "undo:"]
            if let sel = map[key], firstResponder?.tryToPerform(Selector(sel), with: nil) == true {
                return true
            }
        } else if mods == [.command, .shift], key == "z" {
            if firstResponder?.tryToPerform(Selector(("redo:")), with: nil) == true {
                return true
            }
        }
        return super.performKeyEquivalent(with: event)
    }

    /// Places the panel:
    /// - Notched screens: flush with the top edge of `hostScreen.frame`.
    /// - Non-notch screens:
    ///   - `belowMenuBar == false`: invisible 4pt top-edge trigger strip at `hostScreen.frame.maxY`.
    ///   - `belowMenuBar == true`: floating cleanly below `hostScreen.visibleFrame.maxY` (zero app menu overlap!).
    public func place(_ size: CGSize, belowMenuBar: Bool) {
        let f = hostScreen.frame
        let topY: CGFloat
        if state.hasNotch || !belowMenuBar {
            topY = f.maxY
        } else {
            // Top of window sits flush with bottom of menu bar (zero menu overlap);
            // floatingShadowTop inside the view positions the visual island cleanly below with an unclipped top shadow.
            topY = hostScreen.visibleFrame.maxY
        }
        // Round dimensions up to whole points first so `y + height == topY` identically with zero subpixel top-edge shift.
        let w = size.width.rounded(.up)
        let h = size.height.rounded(.up)
        setFrame(
            NSRect(
                x: (f.midX - w / 2).rounded(),
                y: (topY - h).rounded(),
                width: w,
                height: h
            ),
            display: true
        )
    }
}

/// First-click responsive SwiftUI host view.
public final class FirstClickHost<V: View>: NSHostingView<V> {
    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Handles hover, clicks, and rich drag-and-drop (files, URLs, text) on the closed notch or edge trigger.
public final class NotchRootView: NSView {
    public var isOpen: () -> Bool = { false }
    public var openVisualHitRect: (NSRect) -> NSRect = { $0 }
    public var openRetainedSwipeRect: (NSRect) -> NSRect = { _ in .zero }
    public var onOutsideVisualClick: () -> Void = {}
    public var onHover: (Bool) -> Void = { _ in }
    public var onClick: () -> Void = {}
    public var onDragEvaluate: (ShelfInput) -> String? = { _ in nil }
    public var onDragActive: (Bool, String?) -> Void = { _, _ in }
    public var onDropInput: (ShelfInput) -> Bool = { _ in false }

    public override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([.fileURL, .URL, .string])
        addTrackingArea(NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
            owner: self
        ))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    public override func hitTest(_ point: NSPoint) -> NSView? {
        if isOpen() {
            if openVisualHitRect(bounds).contains(point) {
                return super.hitTest(point)
            }
            // Keep scroll-swipe events active in the transparent retained height below a newly shrunk tool
            if openRetainedSwipeRect(bounds).contains(point) {
                return self
            }
            return nil
        }
        return bounds.contains(point) ? self : nil
    }

    public override func mouseEntered(with event: NSEvent) { onHover(true) }
    public override func mouseMoved(with event: NSEvent) { onHover(true) }
    public override func mouseExited(with event: NSEvent) { onHover(false) }
    public override func mouseDown(with event: NSEvent) {
        if isOpen() {
            // Unhandled clicks inside the visible shelf (e.g. background/padding/missed clicks) bubble up here
            // from SwiftUI's hosting view — only close if the click was genuinely outside the visual shelf rect.
            let point = convert(event.locationInWindow, from: nil)
            if !openVisualHitRect(bounds).contains(point) {
                onOutsideVisualClick()
            }
        } else {
            onClick()
        }
    }

    private func extractInput(from info: NSDraggingInfo) -> ShelfInput? {
        let pb = info.draggingPasteboard

        // 1. Local file URLs (supports multi-file drops!)
        if let objs = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           !objs.isEmpty {
            return .files(objs)
        }

        // 2. Web URLs
        if let url = NSURL(from: pb) as URL?, let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" {
            return .webURL(url)
        }

        // 3. String (URL or plain text)
        if let raw = pb.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
            if !raw.contains(where: \.isWhitespace),
               let url = URL(string: raw),
               let scheme = url.scheme?.lowercased(),
               scheme == "http" || scheme == "https" {
                return .webURL(url)
            }
            return .text(raw)
        }
        return nil
    }

    public override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard let input = extractInput(from: sender),
              let label = onDragEvaluate(input) else { return [] }
        onDragActive(true, label)
        return .copy
    }

    public override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard let input = extractInput(from: sender),
              onDragEvaluate(input) != nil else { return [] }
        return .copy
    }

    public override func draggingExited(_ sender: NSDraggingInfo?) {
        onDragActive(false, nil)
    }

    public override func draggingEnded(_ sender: NSDraggingInfo) {
        onDragActive(false, nil)
    }

    public override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        onDragActive(false, nil)
        guard let input = extractInput(from: sender) else { return false }
        return onDropInput(input)
    }
}

// MARK: - Transient Below-Menu-Bar Nudge Toast -----------------------------------

@MainActor
public final class NudgeState: ObservableObject {
    @Published public var shown = false
}

public final class NudgePanel: NSPanel {
    public let state: NudgeState
    public static let size = CGSize(width: 360, height: 60)

    public init<Content: View>(on panel: NotchPanel, state: NudgeState, content: Content) {
        self.state = state
        let f = panel.hostScreen.frame
        let menuBottom = panel.hostScreen.visibleFrame.maxY
        let topY: CGFloat
        if panel.state.hasNotch {
            let notchBottom = f.maxY - max(f.maxY - menuBottom, panel.state.notchSize.height + ShelfMetrics.notchLip)
            topY = notchBottom
        } else {
            topY = menuBottom
        }
        super.init(
            contentRect: NSRect(
                x: (f.midX - Self.size.width / 2).rounded(),
                y: (topY - Self.size.height).rounded(),
                width: Self.size.width,
                height: Self.size.height
            ),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        isMovable = false
        level = panel.level
        collectionBehavior = panel.collectionBehavior
        contentView = FirstClickHost(rootView: content)
    }

    public override var canBecomeKey: Bool { false }
}

// MARK: - Shelf Window Controller ------------------------------------------------

/// Orchestrates all per-display panels, hover/click/drag triggers, two-finger swipes, auto-close, nudges, and reminders.
@MainActor
public final class NotchController: NSObject {
    public let model: ShelfModel
    public private(set) var panels: [NotchPanel] = []
    public private(set) var openPanel: NotchPanel?

    public var hold = false
    public var onClose: () -> Void = {}

    private let panelContentFactory: (_ model: ShelfModel, _ state: PanelState, _ controller: NotchController) -> AnyView
    private let nudgeContentFactory: (_ tool: ShelfTool?, _ badge: ShelfBadge, _ text: String, _ state: NudgeState, _ onHover: @escaping (Bool) -> Void, _ onClick: @escaping () -> Void, _ onDismiss: @escaping () -> Void) -> AnyView

    private var menuOpen = false
    private var entered = false
    private var outsideSince: Date?
    private var graceUntil = Date.distantPast
    private var suppressHoverUntilExit = false
    private var retainedBodyHeight: CGFloat = 0
    private var targetBodyHeight: CGFloat = 0
    private var watchTimer: Timer?
    private var hoverTimer: Timer?
    private var reminderTimer: Timer?
    private var swipeDelta: CGFloat = 0
    private var didSwipe = false
    private var monitors: [Any] = []
    private var closingGeneration = 0
    private var fitGeneration = 0
    private var nudges: [NudgePanel] = []
    private var nudgeGeneration = 0
    private var nudgeHoverTimer: Timer?

    public init(
        model: ShelfModel,
        panelContent: @escaping (_ model: ShelfModel, _ state: PanelState, _ controller: NotchController) -> AnyView,
        nudgeContent: @escaping (_ tool: ShelfTool?, _ badge: ShelfBadge, _ text: String, _ state: NudgeState, _ onHover: @escaping (Bool) -> Void, _ onClick: @escaping () -> Void, _ onDismiss: @escaping () -> Void) -> AnyView
    ) {
        self.model = model
        self.panelContentFactory = panelContent
        self.nudgeContentFactory = nudgeContent
        super.init()

        model.onDisplaysPreferenceChanged = { [weak self] in self?.rebuild() }
        model.onBadgeChanged = { [weak self] in self?.badgeDidChange() }

        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(screenParametersDidChange), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        nc.addObserver(self, selector: #selector(menuBegan), name: NSMenu.didBeginTrackingNotification, object: nil)
        nc.addObserver(self, selector: #selector(menuEnded), name: NSMenu.didEndTrackingNotification, object: nil)
        nc.addObserver(self, selector: #selector(resignedKey(_:)), name: NSWindow.didResignKeyNotification, object: nil)

        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        monitors = [
            NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] e in
                MainActor.assumeIsolated { self?.handleScrollSwipe(e) == true } ? nil : e
            },
            NSEvent.addLocalMonitorForEvents(matching: .leftMouseUp) { [weak self] e in
                MainActor.assumeIsolated { self?.handleLocalMouseUp(e) }
                return e
            },
            NSEvent.addGlobalMonitorForEvents(matching: clicks) { [weak self] _ in
                MainActor.assumeIsolated { self?.clickedElsewhere() }
            },
            NSEvent.addLocalMonitorForEvents(matching: clicks) { [weak self] e in
                MainActor.assumeIsolated {
                    if let self, let w = e.window, w !== self.openPanel, w.level.rawValue < NSWindow.Level.popUpMenu.rawValue {
                        self.clickedElsewhere()
                    }
                }
                return e
            }
        ].compactMap { $0 }

        rebuild()
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
        for m in monitors { NSEvent.removeMonitor(m) }
    }

    @objc private func menuBegan() { menuOpen = true }
    @objc private func menuEnded() { menuOpen = false; graceUntil = Date().addingTimeInterval(1) }

    // MARK: - Display Setup

    private struct ScreenGeometryKey: Equatable {
        let displayID: UInt32
        let frame: NSRect
        let visibleFrame: NSRect
        let safeTop: CGFloat
    }

    private var lastScreenGeometry: [ScreenGeometryKey] = []

    private func currentTargetScreenGeometry() -> [ScreenGeometryKey] {
        let all = NSScreen.screens
        let notched = all.filter { $0.safeAreaInsets.top > 0 }
        let targets = model.nonNotchEnabled || notched.isEmpty ? all : notched
        return targets.map { s in
            let id = (s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
            return ScreenGeometryKey(
                displayID: id,
                frame: s.frame,
                visibleFrame: s.visibleFrame,
                safeTop: s.safeAreaInsets.top
            )
        }
    }

    @objc private func screenParametersDidChange() {
        let geom = currentTargetScreenGeometry()
        // Pure display refresh-rate / color-profile changes keep identical screen frames & notch geometry.
        // Skip tearing down panels so active tools (e.g. screen recorders locking display Hz) stay intact!
        if !panels.isEmpty && geom == lastScreenGeometry {
            return
        }
        rebuild()
    }

    @objc public func rebuild() {
        closeNow()
        hideNudges()
        panels.forEach {
            $0.closeGeneration += 1
            $0.orderOut(nil)
        }

        let all = NSScreen.screens
        let notched = all.filter { $0.safeAreaInsets.top > 0 }
        let targets = model.nonNotchEnabled || notched.isEmpty ? all : notched
        lastScreenGeometry = currentTargetScreenGeometry()

        panels = targets.map(makePanel)
        for p in panels {
            placeClosed(p)
            p.orderFrontRegardless()
        }
    }

    private func makePanel(_ screen: NSScreen) -> NotchPanel {
        let p = NotchPanel(screen: screen)
        let root = NotchRootView(frame: .zero)
        let host = FirstClickHost(rootView: panelContentFactory(model, p.state, self))
        host.sizingOptions = []
        host.autoresizingMask = [.width, .height]
        root.addSubview(host)
        p.contentView = root
        p.onEscape = { [weak self] in self?.close() }

        root.isOpen = { [weak p] in p?.state.isOpen ?? false }
        root.openVisualHitRect = { [weak p] bounds in
            guard let p else { return bounds }
            let visual = p.state.openVisualSize
            let topInset = p.state.hasNotch ? 0 : p.state.floatingTopInset
            return NSRect(
                x: (bounds.width - visual.width) / 2,
                y: bounds.height - topInset - visual.height,
                width: visual.width,
                height: visual.height
            )
        }
        root.openRetainedSwipeRect = { [weak self, weak p] bounds in
            guard let self, let p, self.retainedBodyHeight > p.state.bodyHeight + 1 else { return .zero }
            let visual = p.state.openVisualSize
            let topInset = p.state.hasNotch ? 0 : p.state.floatingTopInset
            let retainedTotal = p.state.headerHeight + self.retainedBodyHeight
            return NSRect(
                x: (bounds.width - visual.width) / 2,
                y: max(0, bounds.height - topInset - retainedTotal),
                width: visual.width,
                height: retainedTotal
            )
        }
        root.onOutsideVisualClick = { [weak self] in
            self?.clickedElsewhere()
        }
        root.onHover = { [weak self, weak p] inside in
            if let p { self?.hovered(p, inside) }
        }
        root.onClick = { [weak self, weak p] in
            if let p { self?.clicked(p) }
        }
        root.onDragEvaluate = { [weak self] input in
            self?.model.bestTool(for: input)?.match.dropLabel
        }
        root.onDragActive = { [weak self, weak p] active, label in
            guard let self, let p, !p.state.isOpen else { return }
            if p.state.dragging == active && (label == nil || p.state.dragLabel == label) { return }
            p.state.dragging = active
            if let label { p.state.dragLabel = label }
            self.placeClosed(p)
        }
        root.onDropInput = { [weak self, weak p] input in
            guard let self, let p else { return false }
            guard let routed = self.model.bestTool(for: input) else {
                p.state.dragging = false
                self.placeClosed(p)
                return false
            }
            if routed.tool.handle(input) {
                self.model.selectTool(id: routed.tool.id)
                if !p.state.isOpen {
                    self.open(on: p, toolID: routed.tool.id, byHand: false, notify: false)
                } else {
                    p.state.dragging = false
                    self.fit(p)
                }
                return true
            }
            p.state.dragging = false
            self.placeClosed(p)
            return false
        }
        return p
    }

    private func placeClosed(_ p: NotchPanel) {
        let showPill = model.nonNotchActivePill && model.activeBadge != nil
        let belowMenuBar = !p.state.hasNotch && (p.state.dragging || showPill)
        if model.agentInspection {
            p.level = .normal
        } else if !p.state.hasNotch {
            // 4pt idle edge trigger stays over the menu bar so bezel hover/drag always fires;
            // visible floating pills sit cleanly underneath the menu bar level.
            p.level = belowMenuBar ? NotchPanel.underMenuBarLevel : NotchPanel.overMenuBarLevel
        } else {
            p.level = NotchPanel.overMenuBarLevel
        }
        let size = p.state.closedWindowSize(badge: model.activeBadge, showNonNotchPill: model.nonNotchActivePill)
        p.place(size, belowMenuBar: belowMenuBar)
    }

    /// Applies ephemeral agent inspection mode: when on, opens the shelf and drops every panel
    /// (both notched and non-notched) to `.normal` window level (`isHeld` keeps it open without hover);
    /// when off, restores the normal menu-bar levels and lets the shelf auto-close as usual.
    public func applyAgentInspection() {
        ShelfLogger.shared.log("applyAgentInspection: \(model.agentInspection ? "ON" : "OFF")", category: "Agent")
        if model.agentInspection {
            for p in panels { p.level = .normal }
            if openPanel == nil { open(byHand: false, notify: false) }
        } else {
            for p in panels {
                if p === openPanel {
                    p.level = p.state.hasNotch ? NotchPanel.overMenuBarLevel : NotchPanel.underMenuBarLevel
                } else {
                    placeClosed(p)
                }
            }
        }
    }

    // MARK: - Badge & Reminder Bounce

    private func badgeDidChange() {
        for p in panels where !p.state.showContent {
            placeClosed(p)
        }
        scheduleReminderIfNeeded()
    }

    private func scheduleReminderIfNeeded() {
        reminderTimer?.invalidate()
        reminderTimer = nil
        switch model.activeBadge {
        case .ready, .done, .failed:
            break
        default:
            return
        }
        bounce()
        reminderTimer = Timer.scheduledTimer(withTimeInterval: ShelfMetrics.bounceEvery, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.bounce() }
        }
    }

    private func bounce() {
        guard openPanel == nil, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        for p in panels where !p.state.showContent && !p.state.dragging {
            let showPill = model.nonNotchActivePill && model.activeBadge != nil
            guard p.state.hasNotch || showPill else { continue }
            let base = p.state.closedWindowSize(badge: model.activeBadge, showNonNotchPill: model.nonNotchActivePill)
            p.place(
                CGSize(width: base.width + 16 + (p.state.hasNotch ? ShelfMetrics.panelMargin * 2 : 0),
                       height: base.height + 10 + (p.state.hasNotch ? ShelfMetrics.panelMargin : 0)),
                belowMenuBar: !p.state.hasNotch
            )
            p.contentView?.layoutSubtreeIfNeeded()
            DispatchQueue.main.async { [weak self, weak p] in
                guard let self, let p, self.panels.contains(where: { $0 === p }), !p.state.showContent else { return }
                withAnimation(.easeOut(duration: 0.14)) { p.state.bouncing = true }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) { [weak self, weak p] in
                guard let self, let p, self.panels.contains(where: { $0 === p }) else { return }
                withAnimation(.spring(response: 0.34, dampingFraction: 0.34)) { p.state.bouncing = false }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { [weak self, weak p] in
                guard let self, let p, self.panels.contains(where: { $0 === p }), !p.state.showContent, !p.state.dragging else { return }
                self.placeClosed(p)
            }
        }
    }

    // MARK: - Transient Nudges (Below Menu Bar)

    public func nudge(toolID: String, badge: ShelfBadge, text: String) {
        guard openPanel == nil else { return }
        nudgeGeneration += 1
        let gen = nudgeGeneration
        nudges.forEach { $0.orderOut(nil) }

        let tool = model.allTools.first { $0.id == toolID }
        nudges = panels.filter { !$0.state.dragging }.map { p in
            let state = NudgeState()
            let content = nudgeContentFactory(
                tool,
                badge,
                text,
                state,
                { [weak self, weak p] hovering in
                    if let p { self?.nudgeHovered(panel: p, toolID: toolID, hovering: hovering) }
                },
                { [weak self, weak p] in
                    if let p { self?.nudgeClicked(panel: p, toolID: toolID) }
                },
                { [weak self] in
                    self?.dismissNudges()
                }
            )
            let np = NudgePanel(on: p, state: state, content: content)
            np.orderFrontRegardless()
            DispatchQueue.main.async {
                withAnimation(.spring(response: 0.40, dampingFraction: 0.72)) { state.shown = true }
            }
            return np
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + ShelfMetrics.nudgeDuration) { [weak self] in
            if let self, self.nudgeGeneration == gen { self.hideNudges() }
        }
    }

    public func dismissNudges() {
        nudgeGeneration += 1
        hideNudges()
    }

    private func hideNudges() {
        nudgeHoverTimer?.invalidate()
        nudgeHoverTimer = nil
        let old = nudges
        nudges = []
        for n in old {
            withAnimation(.easeIn(duration: 0.18)) { n.state.shown = false }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            old.forEach { $0.orderOut(nil) }
        }
    }

    private func nudgeHovered(panel: NotchPanel, toolID: String, hovering: Bool) {
        nudgeHoverTimer?.invalidate()
        nudgeHoverTimer = nil
        if hovering {
            // Cancel auto-dismiss immediately so the pill never disappears as the user reaches for it!
            nudgeGeneration += 1
            nudgeHoverTimer = Timer.scheduledTimer(withTimeInterval: 0.14, repeats: false) { [weak self, weak panel] _ in
                MainActor.assumeIsolated {
                    guard let self, let panel else { return }
                    self.nudgeHoverTimer = nil
                    self.open(on: panel, toolID: toolID, byHand: false)
                }
            }
        } else {
            // Pointer left without opening — dismiss cleanly after a short grace period
            let gen = nudgeGeneration
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                if let self, self.nudgeGeneration == gen { self.hideNudges() }
            }
        }
    }

    private func nudgeClicked(panel: NotchPanel, toolID: String) {
        nudgeHoverTimer?.invalidate()
        nudgeHoverTimer = nil
        open(on: panel, toolID: toolID, byHand: false)
    }

    // MARK: - Opening & Tool Switching

    private func isMouseOverTrigger(_ p: NotchPanel) -> Bool {
        let mouse = NSEvent.mouseLocation
        return p.frame.insetBy(dx: -4, dy: -4).contains(mouse)
    }

    private func hovered(_ p: NotchPanel, _ inside: Bool) {
        guard !p.state.isOpen, !p.state.dragging, openPanel == nil || openPanel === p else { return }
        guard inside, isMouseOverTrigger(p) else {
            suppressHoverUntilExit = false
            hoverTimer?.invalidate()
            hoverTimer = nil
            return
        }
        guard model.openOnHover, !suppressHoverUntilExit, hoverTimer == nil, NSEvent.pressedMouseButtons == 0 else { return }
        hoverTimer = Timer.scheduledTimer(withTimeInterval: model.hoverDelay, repeats: false) { [weak self, weak p] _ in
            MainActor.assumeIsolated {
                guard let self, let p else { return }
                self.hoverTimer = nil
                if self.isMouseOverTrigger(p), NSEvent.pressedMouseButtons == 0 {
                    self.open(on: p, byHand: false)
                }
            }
        }
    }

    private func clicked(_ p: NotchPanel) {
        suppressHoverUntilExit = false
        hoverTimer?.invalidate()
        hoverTimer = nil
        open(on: p, byHand: false)
    }

    public func open(on panel: NotchPanel? = nil, toolID: String? = nil, systemPane: ShelfSystemPane? = nil, byHand: Bool, notify: Bool = true) {
        model.prepareSelectionForOpen(toolID: toolID, systemPane: systemPane, wasAlreadyOpen: openPanel != nil)

        let mouse = NSEvent.mouseLocation
        guard let p = panel ?? openPanel ?? panels.first(where: { $0.hostScreen.frame.contains(mouse) }) ?? panels.first else {
            return
        }
        if let other = openPanel, other !== p { closeNow() }

        closingGeneration += 1
        p.closeGeneration += 1
        fitGeneration += 1
        hoverTimer?.invalidate()
        hoverTimer = nil
        openPanel = p
        hideNudges()
        entered = !byHand
        outsideSince = nil
        graceUntil = Date().addingTimeInterval(1.0)

        let targetWidth = model.currentWidth
        p.state.openWidth = targetWidth

        if !p.state.isOpen {
            p.state.prepareOpenTransition(
                badge: model.activeBadge,
                toolID: model.activeBadgeToolID,
                showNonNotchPill: model.nonNotchActivePill
            )
            p.state.dragging = false
            p.state.bouncing = false
            p.state.bodyHeight = min(p.state.heights[model.currentContentID] ?? 120, p.state.maxBody)
            targetBodyHeight = p.state.bodyHeight
            retainedBodyHeight = p.state.bodyHeight
            p.state.retainedExtraHeight = 0
            p.state.isOpen = true
            p.state.showContent = true
            if model.agentInspection {
                p.level = .normal
            } else if !p.state.hasNotch {
                // Place under the menu bar, anchored to screen top so the island glides down underneath the glass menu bar!
                p.level = NotchPanel.underMenuBarLevel
            } else {
                p.level = NotchPanel.overMenuBarLevel
            }
            // Keep the open transparent canvas at full maxBody height & wide width while open so switching between
            // Settings, Slop Manager, and tools NEVER calls setFrame() — zero vertical jump and zero clipping!
            let canvasSize = p.state.openWindowSize(
                body: p.state.maxBody,
                width: max(ShelfSizeClass.wide.width, targetWidth)
            )
            p.place(canvasSize, belowMenuBar: false)
            afterLayout(p) {
                withAnimation(.spring(response: ShelfMetrics.openAnim, dampingFraction: 0.82)) {
                    p.state.expanded = true
                }
            }
        } else {
            fit(p)
        }

        p.orderFrontRegardless()
        if byHand { p.makeKey() }
        if notify, model.activeSystemPane == nil {
            model.activeTool?.opened(byHand: byHand)
        }

        watchTimer?.invalidate()
        let t = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.watchTick() }
        }
        RunLoop.main.add(t, forMode: .common)
        watchTimer = t
    }

    public func selectTool(id: String, collapsePicker: Bool = true) {
        let changed = model.selectedToolID != id || model.activeSystemPane != nil
        if collapsePicker && model.toolPickerOpen {
            withAnimation(.spring(response: 0.34, dampingFraction: 0.80)) {
                model.toolPickerOpen = false
            }
        }
        guard changed else { return }
        openPanel?.makeFirstResponder(nil)
        withAnimation(.easeInOut(duration: 0.18)) {
            model.selectTool(id: id)
        }
        model.activeTool?.opened(byHand: false)
        if let p = openPanel { fit(p) }
    }

    public func toggleToolPicker() {
        guard model.pinnedEnabledTools.count > 1 || model.activeSystemPane != nil else { return }
        let returningToTool = model.activeSystemPane != nil
        if returningToTool {
            model.activeSystemPane = nil
        }
        withAnimation(.spring(response: 0.34, dampingFraction: 0.80)) {
            model.toolPickerOpen.toggle()
        }
        if returningToTool {
            model.activeTool?.opened(byHand: false)
        }
        if let p = openPanel { fit(p) }
    }

    public func toggleSystemPane(_ pane: ShelfSystemPane) {
        openPanel?.makeFirstResponder(nil)
        withAnimation(.easeInOut(duration: 0.18)) {
            model.toggleSystemPane(pane)
        }
        if model.activeSystemPane == nil {
            model.activeTool?.opened(byHand: false)
        }
        if let p = openPanel { fit(p) }
    }

    /// Opens the Settings pane with a specific tool focused in the swipeable Tool Settings box.
    public func openToolSettings(id: String) {
        openPanel?.makeFirstResponder(nil)
        if !model.isEnabled(id) {
            model.setEnabled(id, enabled: true)
        }
        withAnimation(.easeInOut(duration: 0.18)) {
            model.toolPickerOpen = false
            model.selectedToolID = id
            model.activeSystemPane = .settings
        }
        if let p = openPanel { fit(p) }
    }

    /// Switches the active tool inside the Settings Tool-Settings box with a directional horizontal slide.
    public func selectToolInSettings(id: String, direction: Int = 1) {
        guard model.selectedToolID != id else { return }
        withAnimation(.spring(response: 0.30, dampingFraction: 0.84)) {
            model.selectToolInSettings(id: id, direction: direction)
        }
        if let p = openPanel { fit(p) }
    }

    /// Animates panel frame to match the active tool's measured height & width class.
    /// When shrinking to a shorter tool while the cursor is lower down, preserves `retainedBodyHeight`
    /// so the shelf stays open and two-finger swipes keep working without the cursor falling outside.
    public func fit(_ p: NotchPanel) {
        guard p === openPanel, p.state.isOpen else { return }
        let wantWidth = model.currentWidth
        let wantHeight = min(p.state.heights[model.currentContentID] ?? p.state.bodyHeight, p.state.maxBody)
        let widthChanged = abs(wantWidth - p.state.openWidth) > 0.5
        let heightChanged = abs(wantHeight - p.state.bodyHeight) > 0.5 || abs(wantHeight - targetBodyHeight) > 0.5
        let minNeededSize = p.state.openWindowSize(body: max(wantHeight, retainedBodyHeight), width: max(wantWidth, p.state.openWidth))
        let windowTooSmall = p.frame.height < minNeededSize.height - 0.5 || p.frame.width < minNeededSize.width - 0.5
        guard widthChanged || heightChanged || windowTooSmall else { return }

        fitGeneration += 1
        let myFitGen = fitGeneration
        let growing = wantHeight > p.state.bodyHeight || wantWidth > p.state.openWidth || windowTooSmall
        targetBodyHeight = wantHeight
        let mouse = NSEvent.mouseLocation
        let topInset = p.state.hasNotch ? 0 : p.state.floatingTopInset
        let newVisualBottom = p.frame.maxY - topInset - p.state.headerHeight - wantHeight

        if !growing && isPointerKeepingOpen(p) && mouse.y < newVisualBottom {
            // Cursor is in the lower region of the previous taller tool — retain that active footprint!
            retainedBodyHeight = max(retainedBodyHeight, p.state.bodyHeight)
            graceUntil = Date().addingTimeInterval(0.6)
        } else if growing {
            retainedBodyHeight = max(retainedBodyHeight, wantHeight)
        } else {
            retainedBodyHeight = wantHeight
        }
        p.state.retainedExtraHeight = max(0, retainedBodyHeight - wantHeight)

        let targetWindowBody = max(wantHeight, retainedBodyHeight)
        let requiredSize = p.state.openWindowSize(body: targetWindowBody, width: max(wantWidth, p.state.openWidth))
        if p.frame.height < requiredSize.height - 0.5 || p.frame.width < requiredSize.width - 0.5 {
            p.place(
                p.state.openWindowSize(
                    body: max(p.state.maxBody, targetWindowBody),
                    width: max(ShelfSizeClass.wide.width, max(wantWidth, p.state.openWidth))
                ),
                belowMenuBar: false
            )
        }

        afterLayout(p) { [weak self] in
            guard let self, self.fitGeneration == myFitGen else { return }
            withAnimation(.spring(response: 0.30, dampingFraction: 0.86)) {
                p.state.openWidth = wantWidth
                p.state.bodyHeight = wantHeight
            }
        }
    }

    private func afterLayout(_ p: NotchPanel, _ block: @escaping () -> Void) {
        p.contentView?.layoutSubtreeIfNeeded()
        let gen = closingGeneration
        DispatchQueue.main.async { [weak self] in
            if self?.closingGeneration == gen { block() }
        }
    }

    // MARK: - Closing Logic

    private var isTyping: Bool {
        guard let p = openPanel, p.isKeyWindow, p.firstResponder is NSTextView else { return false }
        return Date().timeIntervalSince(p.lastKey) < ShelfMetrics.typingHold
    }

    private var isHeld: Bool {
        hold || menuOpen || model.pinned || model.agentInspection || NSApp.modalWindow != nil || model.activeSystemPane == .feedback
    }

    private var activeToolKeepsOpen: Bool {
        model.activeSystemPane == nil && (model.activeTool?.keepsOpen ?? false)
    }

    /// True if pointer is inside the currently visible island bounds (plus top bezel corridor on non-notch screens).
    private func isPointerInsideCurrentVisual(_ p: NotchPanel) -> Bool {
        let mouse = NSEvent.mouseLocation
        let topInset = p.state.hasNotch ? 0 : p.state.floatingTopInset
        let visualTop = p.frame.maxY - topInset
        let visualBottom = visualTop - p.state.openVisualSize.height
        let minX = p.frame.midX - p.state.openVisualSize.width / 2 - 10
        let maxX = p.frame.midX + p.state.openVisualSize.width / 2 + 10
        let topLimit = p.state.hasNotch ? visualTop + 4 : p.hostScreen.frame.maxY + 4
        return mouse.x >= minX && mouse.x <= maxX && mouse.y >= visualBottom - 10 && mouse.y <= topLimit
    }

    /// True while the pointer is inside the visible island OR inside the retained footprint of the last taller tool.
    private func isPointerKeepingOpen(_ p: NotchPanel) -> Bool {
        let mouse = NSEvent.mouseLocation
        let topInset = p.state.hasNotch ? 0 : p.state.floatingTopInset
        let visualTop = p.frame.maxY - topInset
        let effectiveBody = max(p.state.bodyHeight, retainedBodyHeight)
        let effectiveBottom = visualTop - (p.state.headerHeight + effectiveBody)
        let minX = p.frame.midX - p.state.openVisualSize.width / 2 - 10
        let maxX = p.frame.midX + p.state.openVisualSize.width / 2 + 10
        let topLimit = p.state.hasNotch ? visualTop + 4 : p.hostScreen.frame.maxY + 4
        return mouse.x >= minX && mouse.x <= maxX && mouse.y >= effectiveBottom - 10 && mouse.y <= topLimit
    }

    /// Collapses the expanded top tool picker AFTER the user finishes clicking a control inside the tool body
    /// (on mouseUp so buttons never shift upward under the pointer mid-click!).
    private func handleLocalMouseUp(_ e: NSEvent) {
        guard model.toolPickerOpen, let p = openPanel, e.window === p else { return }
        let topInset = p.state.hasNotch ? 0 : p.state.floatingTopInset
        let pickerBottomInWindow = p.frame.height - topInset - p.state.headerHeight - 66
        if e.locationInWindow.y < pickerBottomInWindow {
            DispatchQueue.main.async { [weak self] in
                guard let self, self.model.toolPickerOpen else { return }
                withAnimation(.spring(response: 0.30, dampingFraction: 0.82)) {
                    self.model.toolPickerOpen = false
                }
                if let p = self.openPanel { self.fit(p) }
            }
        }
    }

    private func watchTick() {
        guard let p = openPanel else { return }
        if isPointerInsideCurrentVisual(p) {
            entered = true
            outsideSince = nil
            // Only release retained extra height once any active grow/shrink fit() has settled
            // (never shrink the NSWindow while bodyHeight is still animating up toward targetBodyHeight!).
            let settled = abs(p.state.bodyHeight - targetBodyHeight) < 1
            if settled && retainedBodyHeight > targetBodyHeight + 1 {
                retainedBodyHeight = targetBodyHeight
                p.state.retainedExtraHeight = 0
            }
            return
        }
        if isPointerKeepingOpen(p) {
            entered = true
            outsideSince = nil
            return
        }
        guard entered, !isHeld, !isTyping, !activeToolKeepsOpen,
              NSEvent.pressedMouseButtons == 0, Date() > graceUntil else {
            outsideSince = nil
            return
        }
        if outsideSince == nil { outsideSince = Date() }
        if Date().timeIntervalSince(outsideSince!) >= ShelfMetrics.closeDelay {
            close()
        }
    }

    private func clickedElsewhere() {
        guard openPanel != nil, !isHeld else { return }
        close()
    }

    @objc private func resignedKey(_ n: Notification) {
        guard let p = openPanel, n.object as? NSWindow === p else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.openPanel === p, !self.isHeld, !p.isKeyWindow,
                  !self.activeToolKeepsOpen, Date() > self.graceUntil,
                  !self.isPointerKeepingOpen(p) else { return }
            self.close()
        }
    }

    public func close() {
        guard let p = openPanel else { return }
        stopWatching()
        closingGeneration += 1
        p.closeGeneration += 1
        let gen = p.closeGeneration
        p.makeFirstResponder(nil)
        p.state.isOpen = false
        let collapseToPill = p.state.prepareCloseTransition(
            badge: model.activeBadge,
            toolID: model.activeBadgeToolID,
            showNonNotchPill: model.nonNotchActivePill
        )
        withAnimation(.spring(response: ShelfMetrics.openAnim, dampingFraction: 1.0)) {
            p.state.floatingPillTransition = collapseToPill
            p.state.expanded = false
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + ShelfMetrics.openAnim * 1.15) { [weak self, weak p] in
            guard let self, let p, p.closeGeneration == gen else { return }
            self.finishClose(p)
        }
    }

    public func closeNow() {
        guard let p = openPanel else { return }
        stopWatching()
        closingGeneration += 1
        p.closeGeneration += 1
        p.state.isOpen = false
        p.state.expanded = false
        finishClose(p)
    }

    public func releaseHold(for seconds: Double) {
        hold = false
        entered = true
        graceUntil = Date().addingTimeInterval(seconds)
    }

    private func stopWatching() {
        watchTimer?.invalidate()
        watchTimer = nil
        openPanel?.state.retainedExtraHeight = 0
        openPanel = nil
        hold = false
        retainedBodyHeight = 0
        targetBodyHeight = 0
        fitGeneration += 1
        model.toolPickerOpen = false
        model.hoveringToolSettings = false
        model.activeTool?.closed()
        onClose()
    }

    private func finishClose(_ p: NotchPanel) {
        p.state.showContent = false
        p.state.clearTransitionState()
        placeClosed(p)
        if openPanel == nil { suppressHoverUntilExit = isMouseOverTrigger(p) }
        if p.isKeyWindow { p.orderOut(nil) }
        p.orderFrontRegardless()
    }

    // MARK: - Two-Finger Horizontal Swipe Between Pinned Favorites

    /// Returns true if the pointer is currently over an actively scrollable horizontal ScrollView
    /// (such as YT Music's album/playlist carousel), so horizontal scrolling scrolls the carousel instead of switching tools.
    private func isOverHorizontalScroller(in panel: NotchPanel, at windowPoint: NSPoint) -> Bool {
        var view = panel.contentView?.hitTest(windowPoint)
        while let v = view {
            if let sv = v as? NSScrollView, let doc = sv.documentView {
                if doc.bounds.width > sv.contentView.bounds.width + 4 {
                    return true
                }
            }
            view = v.superview
        }
        return false
    }

    private func handleScrollSwipe(_ e: NSEvent) -> Bool {
        let pinned = model.pinnedEnabledTools
        let inToolSettings = model.activeSystemPane == .settings && model.hoveringToolSettings
        guard let p = openPanel, e.window === p,
              (model.activeSystemPane == nil || inToolSettings),
              pinned.count > 1,
              let currentIdx = pinned.firstIndex(where: { $0.id == model.selectedToolID }) else {
            return false
        }
        if e.phase == .began {
            swipeDelta = 0
            didSwipe = false
        }
        if !inToolSettings && isOverHorizontalScroller(in: p, at: e.locationInWindow) {
            return false
        }
        guard e.phase != [] || e.momentumPhase != [] else { return false }
        if e.momentumPhase != [] { return didSwipe }
        guard abs(e.scrollingDeltaX) > abs(e.scrollingDeltaY) || didSwipe else { return false }

        swipeDelta += e.isDirectionInvertedFromDevice ? e.scrollingDeltaX : -e.scrollingDeltaX
        if !didSwipe, abs(swipeDelta) > 50 {
            didSwipe = true
            let step = swipeDelta < 0 ? 1 : -1
            let nextIdx = currentIdx + step
            if pinned.indices.contains(nextIdx) {
                if inToolSettings {
                    selectToolInSettings(id: pinned[nextIdx].id, direction: step)
                } else {
                    selectTool(id: pinned[nextIdx].id, collapsePicker: false)
                }
            }
        }
        return true
    }
}
