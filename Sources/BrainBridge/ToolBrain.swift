import AppKit
import Combine
import ShelfCore
import SlopKit

/// Runs one of Slop Shelf's own tools inside a brain. The tool's logic is unchanged; only its screen is described afresh,
/// and `BrainHost` stands in for the shelf.
@MainActor
public protocol ToolBrain: SlopTool {
    associatedtype Tool: ShelfTool
    var tool: Tool { get }
    var host: BrainHost { get }
    /// What the screen is drawn from.
    var model: AnyPublisher<Void, Never> { get }
    /// True while something on screen would be lost if the brain slept.
    var hasSomethingToKeep: Bool { get }
    /// Shown in Finder when the user clicks the next "done" notification.
    var filesToReveal: [String] { get }
    /// Runs after anything has changed, once per redraw. Save here what must survive a sleep or a crash.
    func changed()
}

@MainActor
public extension ToolBrain {
    var hasSomethingToKeep: Bool { false }
    var filesToReveal: [String] { [] }
    func changed() {}
    var askBeforeQuitting: Bool { tool.hasActiveWork }
    var staysOpen: Bool { tool.keepsOpen }
    var menuBarTitle: String? { tool.menuBarTitle }
    var update: SlopUpdate? {
        guard let u = tool.availableUpdate else { return nil }
        var out = SlopUpdate(items: u.items.map { .init(name: $0.name, current: $0.current, latest: $0.latest, page: $0.page?.absoluteString) })
        (out.installing, out.status, out.failed) = (tool.installingUpdate, tool.updateStatus, tool.updateFailed)
        return out
    }

    func started() { startTool() }
    func startTool() {
        tool.host = host
        host.attach(self)
        tool.didEnable()
    }
    func opened() { host.opened(self) }
    func closed() { host.closed(self) }
    func badgeClicked() { _ = tool.badgeClicked() }
    func checkForUpdate() { Task { await tool.checkForUpdate() } }
    func installUpdate() { Task { await tool.installUpdate() } }
    func dropped(files: [String]) { _ = tool.handle(.files(files.map { URL(fileURLWithPath: $0) })) }
    func dropped(text: String) {
        if !text.contains(where: \.isWhitespace), let url = URL(string: text), ["http", "https"].contains(url.scheme?.lowercased() ?? "") {
            _ = tool.handle(.webURL(url))
        } else {
            _ = tool.handle(.text(text))
        }
    }

    func stopping() { stopTool() }
    /// Cancels the work, then waits until its helpers have stopped and its temporary folders are gone.
    func stopTool() {
        tool.cancelAllWork()
        let done = DispatchSemaphore(value: 0)
        Task.detached { await ProcessRegistry.shared.terminateAll(); done.signal() }
        _ = done.wait(timeout: .now() + 0.8)
    }
}

/// The shelf, as seen by a tool running in a brain.
@MainActor
public final class BrainHost: ShelfHostContext {
    public fileprivate(set) var visible = false
    private weak var brain: (any ToolBrain)?
    private var watching: Set<AnyCancellable> = []
    private var queued = false

    public init() {}

    fileprivate func attach(_ brain: any ToolBrain) {
        self.brain = brain
        // These fire just before the change, so look again on the next turn
        brain.tool.objectWillChange.sink { [weak self] _ in self?.changed() }.store(in: &watching)
        brain.model.sink { [weak self] in self?.changed() }.store(in: &watching)
        changed()
    }

    private func changed() {
        guard !queued else { return }
        queued = true
        DispatchQueue.main.async { MainActor.assumeIsolated { self.passOn() } }
    }
    private func passOn() {
        queued = false
        guard let brain else { return }
        let badge = brain.tool.badge.map(Self.badge)
        if brain.badge != badge { brain.badge = badge }
        brain.busy = brain.tool.hasActiveWork || brain.tool.keepsOpen || brain.tool.installingUpdate || brain.hasSomethingToKeep
        brain.changed()
        brain.redraw()
    }

    public static func badge(_ b: ShelfBadge) -> SlopBadge {
        switch b {
        case .recording(let t): return SlopBadge(kind: "recording", text: t)
        case .progress(let v): return SlopBadge(kind: "progress", value: v)
        case .ready: return SlopBadge(kind: "ready")
        case .done: return SlopBadge(kind: "done")
        case .failed: return SlopBadge(kind: "failed")
        case .live(let t): return SlopBadge(kind: "live", text: t)
        }
    }

    public func opened(_ brain: any ToolBrain) {
        visible = true
        brain.tool.opened(byHand: true)
    }

    public func closed(_ brain: any ToolBrain) {
        visible = false
        brain.tool.hidden()
        brain.tool.closed()
    }

    // MARK: ShelfHostContext

    public var isShelfOpen: Bool { visible }
    public func isToolVisible(_ id: String) -> Bool { visible }
    public var activePanelWindow: NSWindow? { nil }
    public var activeHostScreen: NSScreen? { nil }
    public var soundEnabled: Bool { false }     // The shelf plays the sounds

    public func setHold(_ held: Bool) { brain?.holdOpen(held) }
    public func releaseHold(for seconds: Double) { brain?.holdOpen(false) }
    public func closeShelfNow() { brain?.closeShelf() }
    public func openTool(id: String, byHand: Bool) { brain?.showTool() }
    public func openToolSettings(id: String) { brain?.showSettings() }
    public func notifyClosedShelf(toolID: String, badge: ShelfBadge, message: String) {
        notify(message, badge: badge, reveal: badge == .done ? brain?.filesToReveal ?? [] : [])
    }
    public func notify(_ message: String, badge: ShelfBadge, reveal: [String] = []) {
        brain?.notify(message, badge: Self.badge(badge), reveal: reveal)
    }
    public func showFeedback(prefillTitle: String?, prefillDetails: String?, toolID: String?) {
        brain?.feedback(prefillTitle ?? "", prefillDetails ?? "")
    }
    public func reloadDropInTools() {}
    public func updateMenuBarSummary() {}
    /// Can't wait for an answer here. Tools that run in a brain use `confirm` instead.
    public func confirmModal(title: String, message: String, confirmTitle: String, cancelTitle: String) -> Bool { false }
    public func alertModal(title: String, message: String) { brain?.alert(title, message) }
    public func confirm(title: String, message: String, confirmTitle: String, cancelTitle: String) async -> Bool {
        await brain?.confirm(title, message, button: confirmTitle) ?? false
    }
    public func choose(_ r: ShelfFileRequest) async -> [URL]? {
        await brain?.choose(r.kind.rawValue, button: r.button, message: r.message, startIn: r.startIn?.path).map { URL(fileURLWithPath: $0) }
    }
}
