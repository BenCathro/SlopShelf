import AppKit
import SwiftUI

/// Visual status shown on the closed notch bar or floating mini-pill.
public enum ShelfBadge: Equatable, Sendable {
    case recording(String)  // active recording (red Knight Rider scanner under notch + highest priority)
    case progress(Double?)  // nil = indeterminate
    case ready              // something waiting for user action
    case done
    case failed
    case live(String)       // ambient live text (e.g., track title / timer)

    public var priority: Int {
        switch self {
        case .recording: return 6
        case .failed: return 5
        case .progress: return 4
        case .ready: return 3
        case .done: return 2
        case .live: return 1
        }
    }

    /// True when this badge represents an active task or unacknowledged notification
    /// that should open the notifying tool on shelf mouseover.
    /// Ambient `.live` status (e.g. background music playback) stays passive so it doesn't hijack the shelf.
    public var autoOpensOnShelfHover: Bool {
        switch self {
        case .recording, .failed, .progress, .ready, .done:
            return true
        case .live:
            return false
        }
    }
}

/// Standardized tool panel width classes. Tools should stay `.standard` unless they genuinely need another width.
public enum ShelfSizeClass: String, Codable, Sendable {
    case compact   // 380pt
    case standard  // 460pt (default)
    case wide      // 560pt

    public var width: CGFloat {
        switch self {
        case .compact: return 380
        case .standard: return 460
        case .wide: return 560
        }
    }
}

public enum ShelfCategory: String, Codable, CaseIterable, Sendable {
    case media = "Media"
    case files = "Files"
    case automation = "Automation"
    case utilities = "Utilities"
    case community = "Community"
}

/// Semantic accent colour for a tool's header icon and status pill.
public enum ShelfAccent: String, Codable, Sendable {
    case blue, red, green, orange, purple, pink, teal, indigo, monochrome

    public var color: Color {
        switch self {
        case .blue: return .blue
        case .red: return Color(red: 1, green: 0.14, blue: 0.25)
        case .green: return .green
        case .orange: return .orange
        case .purple: return .purple
        case .pink: return .pink
        case .teal: return .teal
        case .indigo: return .indigo
        case .monochrome: return .white
        }
    }
}

/// Honest maturity label shown next to tool names in Slop Store / Your Slop Shelf and in Settings.
public enum ShelfMaturity: String, Codable, Equatable, Sendable {
    case alpha
    case beta
    case stable

    public var label: String {
        switch self {
        case .alpha: return "Alpha (might work)"
        case .beta: return "Beta (should work)"
        case .stable: return "Stable"
        }
    }

    public var helpText: String {
        switch self {
        case .alpha: return "Alpha — early build, might work"
        case .beta: return "Beta — tested and should work"
        case .stable: return "Stable release"
        }
    }
}

/// Metadata describing a tool (both built-in Swift tools and GitHub drop-in tools).
public struct ShelfToolManifest: Equatable, Sendable {
    public let id: String
    public let name: String
    public let tagline: String
    public let details: String
    public let symbol: String
    public let category: ShelfCategory
    public let accent: ShelfAccent
    public let maturity: ShelfMaturity
    public let preferredSize: ShelfSizeClass
    public let inPicker: Bool
    public let defaultEnabled: Bool
    public let defaultPinned: Bool
    public let isDropIn: Bool
    public let isPersonal: Bool
    public let isDevelopment: Bool
    public let version: String?

    public init(
        id: String,
        name: String,
        tagline: String,
        details: String = "",
        symbol: String,
        category: ShelfCategory = .utilities,
        accent: ShelfAccent = .blue,
        maturity: ShelfMaturity = .alpha,
        preferredSize: ShelfSizeClass = .standard,
        inPicker: Bool = true,
        defaultEnabled: Bool = true,
        defaultPinned: Bool = true,
        isDropIn: Bool = false,
        isPersonal: Bool = false,
        isDevelopment: Bool = false,
        version: String? = nil
    ) {
        self.id = id
        self.name = name
        self.tagline = tagline
        self.details = details.isEmpty ? tagline : details
        self.symbol = symbol
        self.category = category
        self.accent = accent
        self.maturity = maturity
        self.preferredSize = preferredSize
        self.inPicker = inPicker
        self.defaultEnabled = defaultEnabled
        self.defaultPinned = defaultPinned
        self.isDropIn = isDropIn
        self.isPersonal = isPersonal
        self.isDevelopment = isDevelopment
        self.version = version
    }
}

/// Unified payload for drag-and-drop and clipboard smart auto-switching.
public enum ShelfInput: Equatable, Sendable {
    case webURL(URL)
    case files([URL])
    case text(String)
}

/// Confidence score returned by a tool for smart auto-switching.
public enum ShelfInputMatch: Comparable, Sendable {
    case none
    case fallback(label: String)
    case preferred(label: String)
    case exact(label: String)

    private var rank: Int {
        switch self {
        case .none: return 0
        case .fallback: return 1
        case .preferred: return 2
        case .exact: return 3
        }
    }

    public var dropLabel: String? {
        switch self {
        case .none: return nil
        case .fallback(let l), .preferred(let l), .exact(let l): return l
        }
    }

    public static func < (lhs: ShelfInputMatch, rhs: ShelfInputMatch) -> Bool {
        lhs.rank < rhs.rank
    }
}

/// Compact summary of a Slop Store tool shared with Sloppr's planning brief so agents avoid duplicating existing tools.
public struct ShelfToolSummary: Equatable, Sendable {
    public let id: String
    public let name: String
    public let tagline: String
    public let details: String
    public let isNative: Bool
    public let isInstalled: Bool

    public init(id: String, name: String, tagline: String, details: String, isNative: Bool, isInstalled: Bool) {
        self.id = id
        self.name = name
        self.tagline = tagline
        self.details = details
        self.isNative = isNative
        self.isInstalled = isInstalled
    }
}

/// Host capabilities exposed to every `ShelfTool` without coupling tools to `AppDelegate`.
@MainActor
public protocol ShelfHostContext: AnyObject {
    var isShelfOpen: Bool { get }
    func isToolVisible(_ id: String) -> Bool
    var activePanelWindow: NSWindow? { get }
    var activeHostScreen: NSScreen? { get }
    var soundEnabled: Bool { get }
    var catalogSummaries: [ShelfToolSummary] { get }
    var storeToolIDs: Set<String> { get }

    func setHold(_ held: Bool)
    func releaseHold(for seconds: Double)
    func closeShelfNow()
    func openTool(id: String, byHand: Bool)
    func openToolSettings(id: String)
    func routeInput(_ input: ShelfInput, toToolID: String?, open: Bool) -> Bool
    func playSound(_ name: String)
    func openSlopprToEdit(toolID: String)
    func openSlopprForDraft(draftID: String, showHandoff: Bool)
    func setDraftTestingInShelf(draftID: String, enabled: Bool)
    /// From the bar under a draft: "shelve", "discard", "agent" or "copy".
    func askSloppr(_ action: String, draftID: String)
    func notifyClosedShelf(toolID: String, badge: ShelfBadge, message: String)
    func showFeedback(prefillTitle: String?, prefillDetails: String?, toolID: String?)
    func reloadDropInTools()
    func updateMenuBarSummary()
    func confirmModal(title: String, message: String, confirmTitle: String, cancelTitle: String) -> Bool
    func alertModal(title: String, message: String)
    /// As `confirmModal` / `alertModal`, but the shelf stays open behind the dialog, so its content isn't destroyed.
    func confirmModalKeepingShelfOpen(title: String, message: String, confirmTitle: String, cancelTitle: String) -> Bool
    func alertModalKeepingShelfOpen(title: String, message: String)
    /// These two let a tool ask from outside the shelf's own program, where the answer can't come back at once.
    func confirm(title: String, message: String, confirmTitle: String, cancelTitle: String) async -> Bool
    /// `nil` means the tool should show its own file window.
    func choose(_ request: ShelfFileRequest) async -> [URL]?
}

public struct ShelfFileRequest: Sendable {
    public enum Kind: String, Sendable { case files, folder, app }
    public let kind: Kind
    public let button: String
    public let message: String?
    public let startIn: URL?
    public init(_ kind: Kind, button: String, message: String? = nil, startIn: URL? = nil) {
        self.kind = kind; self.button = button; self.message = message; self.startIn = startIn
    }
}

public extension ShelfHostContext {
    func isToolVisible(_ id: String) -> Bool { false }
    func confirmModalKeepingShelfOpen(title: String, message: String, confirmTitle: String, cancelTitle: String) -> Bool {
        confirmModal(title: title, message: message, confirmTitle: confirmTitle, cancelTitle: cancelTitle)
    }
    func confirm(title: String, message: String, confirmTitle: String, cancelTitle: String) async -> Bool {
        confirmModal(title: title, message: message, confirmTitle: confirmTitle, cancelTitle: cancelTitle)
    }
    func choose(_ request: ShelfFileRequest) async -> [URL]? { nil }
    func alertModalKeepingShelfOpen(title: String, message: String) { alertModal(title: title, message: message) }
    var catalogSummaries: [ShelfToolSummary] { [] }
    var storeToolIDs: Set<String> { [] }
    func openToolSettings(id: String) { openTool(id: id, byHand: true) }
    @discardableResult
    func routeInput(_ input: ShelfInput, toToolID: String?, open: Bool) -> Bool { false }
    func playSound(_ name: String) {}
    func openSlopprToEdit(toolID: String) { openTool(id: "slopper", byHand: true) }
    func openSlopprForDraft(draftID: String, showHandoff: Bool) { openTool(id: "slopper", byHand: true) }
    func setDraftTestingInShelf(draftID: String, enabled: Bool) {}
    func askSloppr(_ action: String, draftID: String) {}
    func showFeedback(prefillTitle: String?, prefillDetails: String?) {
        showFeedback(prefillTitle: prefillTitle, prefillDetails: prefillDetails, toolID: nil)
    }
}

public extension ShelfTool {
    /// Sloppr, where tools are made rather than used.
    var isWorkshop: Bool { id == "slopper" }
    /// The older Sloppr can't delete a finished tool, so there it is still uninstalled from the shelf.
    var staysInSloppr: Bool { isUserMade && !ShelfConfig.usesOldTools }
    var isInWorkshop: Bool { isWorkshop || manifest.isDevelopment }
}

/// An update waiting for a tool. The shelf shows the notice, dot and Settings row for it, so tools only supply this.
public struct ShelfUpdate: Equatable, Sendable {
    public struct Item: Equatable, Sendable {
        public let name: String
        public let current: String
        public let latest: String
        public let page: URL?

        public init(name: String, current: String, latest: String, page: URL?) {
            self.name = name
            self.current = current
            self.latest = latest
            self.page = page
        }
    }

    public let items: [Item]

    /// Fails when there is nothing to update.
    public init?(_ items: [Item]) {
        guard !items.isEmpty else { return nil }
        self.items = items
    }

    public var detail: String {
        items.map { "\($0.name) \($0.current) → \($0.latest)" }.joined(separator: "\n")
    }

    public var links: [ShelfLink] {
        items.compactMap { ShelfLink("View \($0.name) \($0.latest) release page", url: $0.page) }
    }
}

/// Base class for all Slop Shelf tools (both compiled native tools and drop-in GitHub tools).
@MainActor
open class ShelfTool: ObservableObject, Identifiable {
    public let manifest: ShelfToolManifest
    public nonisolated var id: String { manifest.id }

    /// True when this tool is a user-authored drop-in tool (in development, personal, or authored in Sloppr).
    /// Built-in Slop Store tools and third-party Store tools return false and do not show an Edit / Fix button.
    public var isUserMade: Bool {
        manifest.isDropIn && (manifest.isDevelopment || manifest.isPersonal || DropInToolCreatorRegistry.isAuthored(id))
    }

    /// Published status badge observed automatically by `NotchController`.
    @Published public var badge: ShelfBadge?
    /// Optional concise menu bar status text (e.g., "42%" or "2 active").
    @Published public var menuBarTitle: String?

    /// Set when an update is waiting. Lights the tool's dot and shows the update notice and Settings row.
    @Published public var availableUpdate: ShelfUpdate?
    @Published public var installingUpdate = false
    /// Progress or failure text for the Settings update row (empty = show the version change).
    @Published public var updateStatus = ""
    @Published public var updateFailed = false

    public weak var host: ShelfHostContext?

    public init(manifest: ShelfToolManifest) {
        self.manifest = manifest
    }

    /// Where a personal or Slop Store tool is installed. Only tools that have one can be removed.
    open var installedFolder: URL? { nil }

    /// The tool's SwiftUI content.
    open func makeView() -> AnyView { AnyView(EmptyView()) }

    /// Optional tool-specific settings shown at the top of the Settings pane when this tool is active.
    open func makeSettingsView() -> AnyView? { nil }

    /// macOS permissions this tool may require, each with a clear user-facing explanation.
    /// Shown centrally in Slop Shelf Settings so users understand why Slop Shelf asks for access.
    open var permissionRequirements: [ShelfPermissionRequirement] { [] }

    /// Optional custom header glyph (defaults to `manifest.symbol`).
    open func makeIconView(size: CGFloat) -> AnyView {
        AnyView(
            Image(systemName: manifest.symbol)
                .font(.system(size: size, weight: .semibold))
                .foregroundColor(manifest.accent.color)
        )
    }

    /// Called when this tool becomes visible inside the open shelf.
    open func opened(byHand: Bool) {}

    /// Called when the shelf closes while this tool was active.
    open func closed() {}

    /// Called when another tool or pane replaces this one while the shelf stays open.
    open func hidden() {}

    /// Called when the user enables this tool (or at launch if enabled).
    open func didEnable() {}

    /// Called when the user disables this tool. Stop background timers/polling here.
    open func didDisable() {}

    /// Quietly looks for an update and sets `availableUpdate`. Called at launch; must never show a dialog.
    open func checkForUpdate() async {}

    /// Installs `availableUpdate`. Called by the Update button in Settings.
    open func installUpdate() async {}

    /// True when moving the pointer away should not auto-close the shelf (only clicking outside / Esc).
    open var keepsOpen: Bool { false }

    /// True while background work (downloads, encodes, uploads) is actively running.
    open var hasActiveWork: Bool { false }

    /// Called when the user confirms quitting while active work is running.
    open func cancelAllWork() {}

    /// Smart auto-switch evaluation for dropped inputs or newly copied clipboard content.
    open func canHandle(_ input: ShelfInput) -> ShelfInputMatch { .none }

    /// Handles a dropped or auto-routed input. Return true if accepted.
    open func handle(_ input: ShelfInput) -> Bool { false }

    /// Called when the user clicks a closed-shelf notification pill for this tool.
    /// Return true if handled directly (e.g. Reveal in Finder); return false to open the shelf to this tool.
    open func badgeClicked() -> Bool { false }

    /// Optional tool-specific items appended to the menu bar dropdown.
    open func menuBarItems() -> [NSMenuItem] { [] }
}
