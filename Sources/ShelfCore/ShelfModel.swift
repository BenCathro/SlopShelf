import AppKit
import Combine
import Foundation
import SwiftUI

/// Special built-in utility panels shown from the Shelf header (`+` Library, Settings, Feedback).
public enum ShelfSystemPane: String, Equatable, Sendable {
    case library
    case settings
    case feedback
}

/// Central observable state for the Shelf: tools, enable/pin preferences, automatic badge aggregation, and smart input routing.
@MainActor
public final class ShelfModel: ObservableObject {
    @Published public private(set) var allTools: [ShelfTool] = []
    @Published public var selectedToolID: String = "" {
        didSet {
            if !selectedToolID.isEmpty {
                UserDefaults.standard.set(selectedToolID, forKey: "shelf.lastSelectedToolID")
            }
            if oldValue != selectedToolID { allTools.first { $0.id == oldValue }?.hidden() }
        }
    }
    @Published public var activeSystemPane: ShelfSystemPane? = nil {
        didSet { if activeSystemPane != nil { activeTool?.hidden() } }
    }
    @Published public var toolPickerOpen = false
    @Published public var pinned = false
    /// Direction of the last tool-settings swipe (+1 forward / -1 backward) for horizontal card transitions.
    @Published public var settingsSwipeDirection: Int = 1
    /// True while the pointer is hovering over the top Tool Settings card so two-finger swipes only scroll that box.
    public var hoveringToolSettings = false

    /// Automatically aggregated highest-priority badge across all enabled tools.
    @Published public private(set) var activeBadge: ShelfBadge?
    @Published public private(set) var activeBadgeToolID: String?

    /// Prefill payload when opening the 1-click Feedback pane from an error state or a specific tool.
    @Published public var feedbackPrefillTitle = ""
    @Published public var feedbackPrefillDetails = ""
    @Published public var feedbackToolID: String? = nil

    /// User preferences
    @Published public var openOnHover: Bool {
        didSet { UserDefaults.standard.set(openOnHover, forKey: "shelf.openOnHover") }
    }
    @Published public var hoverDelay: Double {
        didSet { UserDefaults.standard.set(hoverDelay, forKey: "shelf.hoverDelay") }
    }
    @Published public var nonNotchEnabled: Bool {
        didSet {
            UserDefaults.standard.set(nonNotchEnabled, forKey: "shelf.nonNotchEnabled")
            onDisplaysPreferenceChanged()
        }
    }
    @Published public var nonNotchActivePill: Bool {
        didSet {
            UserDefaults.standard.set(nonNotchActivePill, forKey: "shelf.nonNotchActivePill")
            onBadgeChanged()
        }
    }
    @Published public var soundEnabled: Bool {
        didSet { UserDefaults.standard.set(soundEnabled, forKey: "shelf.soundEnabled") }
    }
    @Published public var smartAutoSwitch: Bool {
        didSet { UserDefaults.standard.set(smartAutoSwitch, forKey: "shelf.smartAutoSwitch") }
    }
    /// Distributed notification name for live cross-process toggling of agent inspection mode.
    /// Send with object `"on"` / `"off"` (or nil / `"toggle"`).
    public static let agentInspectionNotification = Notification.Name("local.slopshelf.agentInspection")

    /// Ephemeral test mode for external visual inspection (e.g. Peekaboo): keeps the shelf open and
    /// drops island panels to `.normal` window level so capture tools can grab them. Never persisted
    /// to `UserDefaults` so the app can never get stuck in inspection mode across launches.
    @Published public var agentInspection: Bool = false {
        didSet {
            if agentInspection != oldValue {
                onAgentInspectionChanged()
            }
        }
    }

    /// Returns true when launched with `--agent-inspect` or `SLOPSHELF_AGENT_INSPECT=1|true`.
    public static func shouldStartAgentInspection(
        arguments: [String] = CommandLine.arguments,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> Bool {
        if arguments.contains("--agent-inspect") { return true }
        if let raw = environment["SLOPSHELF_AGENT_INSPECT"]?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
           raw == "1" || raw == "true" || raw == "yes" {
            return true
        }
        return false
    }

    @Published public private(set) var disabledToolIDs: Set<String>
    /// Says where a tool went when it leaves the shelf, until it's dismissed, undone or the screen changes.
    @Published public var removedNotice: RemovedNotice?
    private static let disabledKey = "shelf.disabledTools"
    /// For Sloppr, which runs outside the shelf but shares its settings.
    public static var savedDisabledToolIDs: Set<String> { Set(UserDefaults.standard.stringArray(forKey: disabledKey) ?? []) }
    @Published public private(set) var pinnedToolIDs: [String]

    public var onDisplaysPreferenceChanged: () -> Void = {}
    public var onBadgeChanged: () -> Void = {}
    public var onMenuBarNeedsRefresh: () -> Void = {}
    public var onAgentInspectionChanged: () -> Void = {}

    private var toolCancellables: [AnyCancellable] = []
    private var lastClipboardCount = -1

    public init() {
        let d = UserDefaults.standard
        openOnHover = d.object(forKey: "shelf.openOnHover") as? Bool ?? true
        hoverDelay = d.object(forKey: "shelf.hoverDelay") as? Double ?? 0.3
        nonNotchEnabled = d.object(forKey: "shelf.nonNotchEnabled") as? Bool ?? true
        nonNotchActivePill = d.object(forKey: "shelf.nonNotchActivePill") as? Bool ?? true
        soundEnabled = d.object(forKey: "shelf.soundEnabled") as? Bool ?? true
        smartAutoSwitch = d.object(forKey: "shelf.smartAutoSwitch") as? Bool ?? true
        disabledToolIDs = Set(d.stringArray(forKey: Self.disabledKey) ?? [])
        pinnedToolIDs = d.stringArray(forKey: "shelf.pinnedTools") ?? []
        selectedToolID = d.string(forKey: "shelf.lastSelectedToolID") ?? ""
        lastClipboardCount = NSPasteboard.general.changeCount
    }

    /// Replaces the active tool roster (built-in native tools + installed drop-in tools) and wires automatic badge observers.
    public func setTools(_ tools: [ShelfTool], host: ShelfHostContext) {
        // Stop anything a departing tool is still running; once it leaves the roster nothing else can.
        for old in allTools where !tools.contains(where: { $0 === old }) {
            old.cancelAllWork()
            old.didDisable()
        }
        allTools = tools
        for t in tools { t.host = host }

        // Ensure newly discovered tools with defaultPinned get added to pinnedToolIDs once
        let knownKey = "shelf.knownTools"
        var known = Set(UserDefaults.standard.stringArray(forKey: knownKey) ?? [])
        var pinnedChanged = false
        var disabledChanged = false

        for t in tools where !t.manifest.isDevelopment && !known.contains(t.id) {
            known.insert(t.id)
            if !t.manifest.defaultEnabled {
                disabledToolIDs.insert(t.id)
                disabledChanged = true
            }
            if t.manifest.defaultPinned && !pinnedToolIDs.contains(t.id) {
                pinnedToolIDs.append(t.id)
                pinnedChanged = true
            }
        }
        UserDefaults.standard.set(Array(known), forKey: knownKey)
        if pinnedChanged { persistPinned() }
        if disabledChanged { persistDisabled() }

        // Ensure a valid selection exists
        if enabledTools.first(where: { $0.id == selectedToolID }) == nil {
            selectedToolID = pinnedEnabledTools.first?.id ?? enabledTools.first?.id ?? ""
        }

        // Notify tools of their initial enabled/disabled state so disabled tools do zero background work
        for t in tools {
            if disabledToolIDs.contains(t.id) {
                t.didDisable()
            } else {
                t.didEnable()
            }
        }

        // Observe every tool's badge & menuBarTitle automatically.
        // These fire just before the change, so look on the next turn or the notch keeps showing the old one.
        toolCancellables.removeAll()
        for t in tools {
            t.$badge
                .dropFirst()
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in self?.recomputeBadge() }
                .store(in: &toolCancellables)
            t.$menuBarTitle
                .dropFirst()
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in self?.onMenuBarNeedsRefresh() }
                .store(in: &toolCancellables)
        }
        recomputeBadge()
    }

    // MARK: - Filtered rosters

    public var enabledTools: [ShelfTool] {
        allTools.filter { $0.manifest.inPicker && !disabledToolIDs.contains($0.id) }
    }

    public var pinnedEnabledTools: [ShelfTool] {
        let regularEnabled = enabledTools.filter { !$0.isInWorkshop }
        let workshop = enabledTools.filter(\.isWorkshop) + enabledTools.filter { $0.manifest.isDevelopment }
        let regularByID = Dictionary(regularEnabled.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let orderedRegular = pinnedToolIDs.compactMap { regularByID[$0] }
        let baseRegular = orderedRegular.isEmpty ? regularEnabled : orderedRegular
        return baseRegular + workshop
    }

    /// Sloppr and its drafts come after your tools, with a line between. This is the one the line goes in front of.
    public var firstWorkshopToolID: String? {
        let shown = pinnedEnabledTools
        guard let i = shown.firstIndex(where: \.isInWorkshop), i > 0 else { return nil }
        return shown[i].id
    }

    public var activeTool: ShelfTool? {
        allTools.first { $0.id == selectedToolID }
    }

    public var currentWidth: CGFloat {
        if activeSystemPane != nil { return ShelfSizeClass.standard.width }
        return activeTool?.manifest.preferredSize.width ?? ShelfSizeClass.standard.width
    }

    public var currentContentID: String {
        if let pane = activeSystemPane { return "system.\(pane.rawValue)" }
        return selectedToolID
    }

    // MARK: - Enable / Pin management

    public func isEnabled(_ id: String) -> Bool {
        !disabledToolIDs.contains(id)
    }

    public func setEnabled(_ id: String, enabled: Bool) {
        if enabled {
            if removedNotice?.toolID == id { removedNotice = nil }
            disabledToolIDs.remove(id)
            if !pinnedToolIDs.contains(id) {
                pinnedToolIDs.append(id)
                persistPinned()
            }
            allTools.first(where: { $0.id == id })?.didEnable()
        } else {
            // Cancel any active work and stop background timers before disabling
            if let tool = allTools.first(where: { $0.id == id }) {
                tool.cancelAllWork()
                tool.didDisable()
            }
            disabledToolIDs.insert(id)
            if selectedToolID == id {
                selectedToolID = pinnedEnabledTools.first?.id ?? enabledTools.first?.id ?? ""
            }
        }
        persistDisabled()
        recomputeBadge()
        onMenuBarNeedsRefresh()
    }

    public func isPinned(_ id: String) -> Bool {
        pinnedToolIDs.contains(id)
    }

    public func moveEnabledTool(fromID sourceID: String, toID destinationID: String) {
        guard sourceID != destinationID else { return }
        var order = pinnedEnabledTools.filter { !$0.isInWorkshop }.map(\.id)
        guard let fromIdx = order.firstIndex(of: sourceID),
              let toIdx = order.firstIndex(of: destinationID) else { return }
        let moved = order.remove(at: fromIdx)
        order.insert(moved, at: toIdx)
        // Preserve any currently-disabled IDs at the end while storing the new swipe order
        let remaining = pinnedToolIDs.filter { !order.contains($0) }
        pinnedToolIDs = order + remaining
        persistPinned()
    }

    public func moveEnabledTool(id: String, by offset: Int) {
        var order = pinnedEnabledTools.filter { !$0.isInWorkshop }.map(\.id)
        guard let idx = order.firstIndex(of: id) else { return }
        let target = idx + offset
        guard order.indices.contains(target) else { return }
        let moved = order.remove(at: idx)
        order.insert(moved, at: target)
        let remaining = pinnedToolIDs.filter { !order.contains($0) }
        pinnedToolIDs = order + remaining
        persistPinned()
    }

    public func togglePinned(_ id: String) {
        if let idx = pinnedToolIDs.firstIndex(of: id) {
            pinnedToolIDs.remove(at: idx)
        } else {
            pinnedToolIDs.append(id)
        }
        persistPinned()
    }

    public func selectTool(id: String) {
        guard allTools.contains(where: { $0.id == id }) else { return }
        activeSystemPane = nil
        selectedToolID = id
    }

    /// Switches which tool's settings are displayed inside the swipeable Tool Settings card without leaving `.settings`.
    public func selectToolInSettings(id: String, direction: Int = 1) {
        guard allTools.contains(where: { $0.id == id }) else { return }
        settingsSwipeDirection = direction >= 0 ? 1 : -1
        selectedToolID = id
    }

    public func toggleSystemPane(_ pane: ShelfSystemPane) {
        toolPickerOpen = false
        hoveringToolSettings = false
        if activeSystemPane == pane {
            activeSystemPane = nil
        } else {
            activeSystemPane = pane
        }
    }

    private func persistDisabled() {
        UserDefaults.standard.set(Array(disabledToolIDs), forKey: Self.disabledKey)
    }

    private func persistPinned() {
        UserDefaults.standard.set(pinnedToolIDs, forKey: "shelf.pinnedTools")
    }

    // MARK: - Automatic badge aggregation

    public func recomputeBadge() {
        var bestTool: ShelfTool?
        var bestBadge: ShelfBadge?

        for t in enabledTools {
            guard let b = t.badge else { continue }
            if let existing = bestBadge {
                if b.priority > existing.priority {
                    bestTool = t
                    bestBadge = b
                }
            } else {
                bestTool = t
                bestBadge = b
            }
        }

        let changed = activeBadge != bestBadge || activeBadgeToolID != bestTool?.id
        activeBadge = bestBadge
        activeBadgeToolID = bestTool?.id
        if changed {
            onBadgeChanged()
            onMenuBarNeedsRefresh()
        }
    }

    // MARK: - Smart Input Routing (Drag & Clipboard Auto-Switching)

    public func bestTool(for input: ShelfInput) -> (tool: ShelfTool, match: ShelfInputMatch)? {
        var winner: (ShelfTool, ShelfInputMatch)?
        for tool in enabledTools {
            let match = tool.canHandle(input)
            guard match > .none else { continue }
            if let current = winner {
                if match > current.1 { winner = (tool, match) }
            } else {
                winner = (tool, match)
            }
        }
        return winner
    }

    /// Resolves which tool or system pane should be shown when opening the shelf.
    /// Switches to a newly copied clipboard match or an actionable notification badge (`.recording`, `.failed`,
    /// `.progress`, `.ready`, `.done`), while ignoring passive ambient `.live` badges so the shelf otherwise
    /// reopens to the most recently viewed tool (or open Settings/Manager screen).
    public func prepareSelectionForOpen(
        toolID: String? = nil,
        systemPane: ShelfSystemPane? = nil,
        wasAlreadyOpen: Bool = false
    ) {
        if let pane = systemPane {
            activeSystemPane = pane
        } else if let toolID {
            selectTool(id: toolID)
        } else if !wasAlreadyOpen && activeSystemPane == nil {
            if let clipTool = checkClipboardAutoSwitch() {
                selectTool(id: clipTool.id)
            } else if let badge = activeBadge, badge.autoOpensOnShelfHover, let badgeToolID = activeBadgeToolID {
                selectTool(id: badgeToolID)
            }
        }
    }

    /// Checks whether a new clipboard item should smart-auto-switch to a specific enabled tool on open.
    public func checkClipboardAutoSwitch() -> ShelfTool? {
        guard smartAutoSwitch else { return nil }
        let pb = NSPasteboard.general
        guard pb.changeCount != lastClipboardCount else { return nil }
        lastClipboardCount = pb.changeCount

        guard let raw = pb.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else { return nil }

        let input: ShelfInput
        if !raw.contains(where: \.isWhitespace),
           let url = URL(string: raw),
           let scheme = url.scheme?.lowercased(),
           scheme == "http" || scheme == "https" {
            input = .webURL(url)
        } else {
            input = .text(raw)
        }

        // Only auto-switch on high-confidence matches (.preferred or .exact) so normal copied prose doesn't hijack the shelf.
        guard let routed = bestTool(for: input), routed.match >= .preferred(label: "") else { return nil }
        return routed.tool
    }
}

/// A tool has left the shelf: where to find it, and how to put it straight back.
public struct RemovedNotice {
    public let toolID: String
    public let message: String
    public let undo: (() -> Void)?
}
