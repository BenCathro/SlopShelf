import AppCleanseTool
import AppKit
import DropZoneTool
import ServiceManagement
import ShelfBrains
import ShelfCore
import ShelfUI
import ShortcutsPickerTool
import SlopperTool
import SwiftUI
import VidRippaTool
import YTMusicTool

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, ShelfHostContext {
    let model = ShelfModel()
    let dropInManager = DropInToolManager()
    let updater = AppUpdater()

    lazy var vidRippa = VidRippaTool()
    lazy var dropZone = DropZoneTool()
    lazy var shortcutsPicker = ShortcutsPickerTool()
    lazy var ytMusic = YTMusicTool()
    lazy var appCleanse = AppCleanseTool()
    lazy var slopper = SlopperTool()
    let brainTools = BrainToolManager()
    var builtInTools: [ShelfTool] {
        ShelfConfig.usesOldTools ? [vidRippa, dropZone, shortcutsPicker, ytMusic, appCleanse, slopper] : separateTools
    }

    // Their work happens outside the shelf. The ones above are only for `usesOldTools`.
    lazy var sloppr = BuiltInBrain.sloppr()
    lazy var separateTools: [ShelfTool] = [BuiltInBrain.vidrippr, BuiltInBrain.droppr, BuiltInBrain.shortcuttr, BuiltInBrain.playr, BuiltInBrain.deletr, sloppr]
    private var toolWatchers: [ShelfDirectoryWatcher] = []

    var notch: NotchController!
    var statusItem: NSStatusItem!
    private var agentInspectionObserver: NSObjectProtocol?

    // MARK: - App Lifecycle

    func applicationDidFinishLaunching(_ notification: Notification) {
        Self.installEditMenu()

        dropInManager.onToolsChanged = { [weak self] in self?.reloadTools() }
        brainTools.onToolsChanged = { [weak self] in self?.reloadTools() }
        model.onMenuBarNeedsRefresh = { [weak self] in self?.updateMenuBarSummary() }
        reloadTools()
        if !ShelfConfig.usesOldTools { watchToolFolders() }

        notch = NotchController(
            model: model,
            panelContent: { [weak self] model, state, controller in
                guard let self else { return AnyView(EmptyView()) }
                return AnyView(ShelfShellView(
                    model: model,
                    state: state,
                    controller: controller,
                    dropInManager: self.dropInManager,
                    updater: self.updater,
                    onToggleLogin: { [weak self] in self?.toggleLogin() },
                    onShowLog: { [weak self] in self?.showLog() },
                    onOpenToolsFolder: { [weak self] in self?.openToolsFolder() }
                ))
            },
            nudgeContent: { tool, badge, text, state, onHover, onClick, onDismiss in
                AnyView(ShelfNudgeView(tool: tool, badge: badge, text: text, state: state, onHover: onHover, onClick: onClick, onDismiss: onDismiss))
            }
        )

        model.onAgentInspectionChanged = { [weak self] in self?.notch.applyAgentInspection() }
        if ShelfModel.shouldStartAgentInspection() {
            model.agentInspection = true
        }
        agentInspectionObserver = DistributedNotificationCenter.default().addObserver(
            forName: ShelfModel.agentInspectionNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let raw = (note.object as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            MainActor.assumeIsolated {
                guard let self else { return }
                switch raw {
                case "on", "1", "true": self.model.agentInspection = true
                case "off", "0", "false": self.model.agentInspection = false
                default: self.model.agentInspection.toggle()
                }
            }
        }

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.image = makeShelfMenuBarIcon()
        statusItem.button?.imagePosition = .imageLeading
        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false
        statusItem.menu = menu
        // Populate once so macOS knows the menu isn't empty; subsequent refreshes happen lazily in menuNeedsUpdate(_:).
        menuNeedsUpdate(menu)
        updateMenuBarSummary()

        // Complete any post-move migration (re-registers Open at Login for /Applications/SlopShelf.app)
        let reopenPermissions = ShelfPermissions.completePostMoveMigrationIfNeeded()

        // Launched at login → stay quiet; launched manually → open the shelf.
        let ev = NSAppleEventManager.shared().currentAppleEvent
        let atLogin = ev?.eventID == kAEOpenApplication &&
            ev?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem

        Task {
            if ShelfConfig.usesOldTools && model.isEnabled(vidRippa.id) {
                _ = await vidRippa.prepareOnLaunch()
            }
            if reopenPermissions {
                model.activeSystemPane = .settings
                notch.open(byHand: true)
            } else if !atLogin {
                notch.open(byHand: true)
            }
            // The test build must never offer to replace itself with a normal release
            guard !ShelfConfig.isTrial else { return }
            AppUpdater.cleanUpLeftovers()
            await updater.checkForUpdates(silent: true)
            await dropInManager.refreshCatalog()
            dropInManager.markUpdates(in: model.allTools)
            for tool in model.enabledTools { await tool.checkForUpdate() }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        notch.open(byHand: true)
        return false
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let busyTools = model.allTools.filter(\.hasActiveWork)
        guard !busyTools.isEmpty else { return .terminateNow }
        let names = busyTools.map(\.manifest.name).joined(separator: ", ")
        let quit = confirmModal(
            title: "Tasks are still running",
            message: "\(names) still has active work in progress. Quitting now will cancel it and clean up temporary files.",
            confirmTitle: "Quit & Cancel",
            cancelTitle: "Keep Running"
        )
        return quit ? .terminateNow : .terminateCancel
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let obs = agentInspectionObserver {
            DistributedNotificationCenter.default().removeObserver(obs)
            agentInspectionObserver = nil
        }
        for tool in model.allTools where tool.hasActiveWork {
            tool.cancelAllWork()
        }
        brainTools.stopAll()
        if !ShelfConfig.usesOldTools { separateTools.forEach { $0.didDisable() } }
        // Synchronously terminate any lingering child processes & remove active temp directories
        let sem = DispatchSemaphore(value: 0)
        Task.detached {
            await ProcessRegistry.shared.terminateAll()
            sem.signal()
        }
        _ = sem.wait(timeout: .now() + 2.5)
        ShelfLogger.shared.flush()
    }

    /// Picks up personal tools as they are added, changed or removed, and web drafts while they are being tried.
    private func watchToolFolders() {
        toolWatchers = [
            ShelfDirectoryWatcher(rootURL: ShelfPaths.dropInTools) { [weak self] in self?.reloadTools() },
            ShelfDirectoryWatcher(rootURL: ShelfPaths.draftTools) { [weak self] in
                if !DropInDevShelfRegistry.testingDraftIDs.isEmpty { self?.reloadTools() }
            }
        ]
        toolWatchers.forEach { $0.start() }
    }

    private func reloadTools() {
        let dropIns = dropInManager.loadInstalledTools(
            storeIDs: dropInManager.remoteCatalogIDs,
            existingTools: model.allTools
        )
        let devDrafts = dropInManager.loadDevDraftTools(
            testingDraftIDs: DropInDevShelfRegistry.testingDraftIDs,
            existingTools: model.allTools
        )
        dropInManager.markUpdates(in: dropIns)
        model.setTools(builtInTools + dropIns
            + brainTools.loadInstalled(reserved: Set(builtInTools.map(\.id))) + brainTools.loadDrafts(DropInDevShelfRegistry.testingDraftIDs) + devDrafts, host: self)
        updateMenuBarSummary()
    }

    // MARK: - Edit Menu (⌘C/⌘V/⌘X/⌘A/⌘Z/⌘⇧Z)

    static func installEditMenu() {
        let main = NSMenu()
        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        main.addItem(editItem)
        NSApp.mainMenu = main
    }

    // MARK: - ShelfHostContext

    var isShelfOpen: Bool { notch?.openPanel != nil }
    func isToolVisible(_ id: String) -> Bool {
        isShelfOpen && model.activeSystemPane == nil && model.selectedToolID == id
    }
    var activePanelWindow: NSWindow? { notch?.openPanel }
    var activeHostScreen: NSScreen? { notch?.openPanel?.hostScreen }
    var soundEnabled: Bool { model.soundEnabled }

    var storeToolIDs: Set<String> {
        dropInManager.remoteCatalogIDs
    }

    var catalogSummaries: [ShelfToolSummary] {
        var list: [ShelfToolSummary] = builtInTools
            .filter { $0.id != "slopper" }
            .map { tool in
                ShelfToolSummary(
                    id: tool.id,
                    name: tool.manifest.name,
                    tagline: tool.manifest.tagline,
                    details: tool.manifest.details,
                    isNative: true,
                    isInstalled: model.isEnabled(tool.id)
                )
            }
        let installedIDs = Set(model.allTools.map(\.id))
        for entry in dropInManager.remoteCatalog {
            list.append(ShelfToolSummary(
                id: entry.id,
                name: entry.name,
                tagline: entry.tagline,
                details: entry.tagline,
                isNative: false,
                isInstalled: installedIDs.contains(entry.id)
            ))
        }
        return list
    }

    func setHold(_ held: Bool) { notch?.hold = held }
    func releaseHold(for seconds: Double) { notch?.releaseHold(for: seconds) }
    func closeShelfNow() { notch?.closeNow() }

    func openTool(id: String, byHand: Bool) {
        // Sloppr can open a tool that was taken off the shelf
        if !model.isEnabled(id), model.allTools.contains(where: { $0.id == id }) { model.setEnabled(id, enabled: true) }
        notch?.open(toolID: id, byHand: byHand)
    }

    func openToolSettings(id: String) {
        notch?.openToolSettings(id: id)
    }

    @discardableResult
    func routeInput(_ input: ShelfInput, toToolID: String?, open: Bool) -> Bool {
        if let targetID = toToolID, !targetID.isEmpty {
            guard let tool = model.allTools.first(where: { $0.id == targetID }) else { return false }
            if !model.isEnabled(tool.id) {
                model.setEnabled(tool.id, enabled: true)
            }
            let accepted = tool.handle(input)
            if accepted && open {
                notch?.open(toolID: tool.id, byHand: true)
            }
            return accepted
        }
        guard let routed = model.bestTool(for: input) else { return false }
        let accepted = routed.tool.handle(input)
        if accepted && open {
            notch?.open(toolID: routed.tool.id, byHand: true)
        }
        return accepted
    }

    func playSound(_ name: String) {
        guard model.soundEnabled else { return }
        let soundName: NSSound.Name
        switch name.lowercased() {
        case "done", "success", "glass": soundName = "Glass"
        case "error", "failed", "basso": soundName = "Basso"
        case "tick", "tink": soundName = "Tink"
        default: soundName = "Pop"
        }
        let s = NSSound(named: soundName)
        s?.volume = 0.6
        s?.play()
    }

    func openSlopprToEdit(toolID: String) {
        if let draftID = DropInTool.draftID(fromDevToolID: toolID) {
            openSlopprForDraft(draftID: draftID, showHandoff: true)
            return
        }
        model.setEnabled("slopper", enabled: true)
        notch?.open(toolID: "slopper", byHand: true)
        guard ShelfConfig.usesOldTools else { return sloppr.request(toolID) }
        slopper.beginEditFromExternal(toolID: toolID)
    }

    func openSlopprForDraft(draftID: String, showHandoff: Bool) {
        model.setEnabled("slopper", enabled: true)
        notch?.open(toolID: "slopper", byHand: true)
        guard ShelfConfig.usesOldTools else { return sloppr.request(DropInTool.devToolID(forDraftID: draftID)) }
        slopper.openDraftFromExternal(draftID: draftID, showHandoff: showHandoff)
    }

    func setDraftTestingInShelf(draftID: String, enabled: Bool) {
        DropInDevShelfRegistry.setTesting(draftID, enabled: enabled)
        reloadTools()
        if ShelfConfig.usesOldTools { slopper.syncTestingInShelfState() }
    }

    func askSloppr(_ action: String, draftID: String) {
        if !model.isEnabled(sloppr.id) { model.setEnabled(sloppr.id, enabled: true) }
        sloppr.request("\(action) \(DropInTool.devToolID(forDraftID: draftID))")
    }

    func notifyClosedShelf(toolID: String, badge: ShelfBadge, message: String) {
        guard notch?.openPanel == nil else { return }
        notch?.nudge(toolID: toolID, badge: badge, text: message)
        guard model.soundEnabled else { return }
        let soundName: NSSound.Name
        switch badge {
        case .failed: soundName = "Basso"
        case .done: soundName = "Glass"
        default: soundName = "Pop"
        }
        let s = NSSound(named: soundName)
        s?.volume = 0.6
        s?.play()
    }

    func showFeedback(prefillTitle: String?, prefillDetails: String?, toolID: String?) {
        model.feedbackPrefillTitle = prefillTitle ?? ""
        model.feedbackPrefillDetails = prefillDetails ?? ""
        model.feedbackToolID = toolID
        notch?.open(systemPane: .feedback, byHand: true)
    }

    func reloadDropInTools() {
        reloadTools()
    }

    func updateMenuBarSummary() {
        guard let button = statusItem?.button else { return }
        if button.image == nil { button.image = makeShelfMenuBarIcon() }
        let activeTitles = model.enabledTools.compactMap(\.menuBarTitle).filter { !$0.isEmpty }
        button.title = activeTitles.first.map { " \($0)" } ?? ""
    }

    func confirmModal(title: String, message: String, confirmTitle: String, cancelTitle: String) -> Bool {
        notch?.closeNow()
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = title
        a.informativeText = message
        a.addButton(withTitle: confirmTitle)
        a.addButton(withTitle: cancelTitle)
        return a.runModal() == .alertFirstButtonReturn
    }

    func alertModal(title: String, message: String) {
        notch?.closeNow()
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = title
        a.informativeText = message
        a.runModal()
    }

    func confirmModalKeepingShelfOpen(title: String, message: String, confirmTitle: String, cancelTitle: String) -> Bool {
        runAlertOverShelf(title: title, message: message, buttons: [confirmTitle, cancelTitle]) == .alertFirstButtonReturn
    }

    func alertModalKeepingShelfOpen(title: String, message: String) {
        _ = runAlertOverShelf(title: title, message: message, buttons: [])
    }

    private func runAlertOverShelf(title: String, message: String, buttons: [String]) -> NSApplication.ModalResponse {
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = title
        a.informativeText = message
        buttons.forEach { a.addButton(withTitle: $0) }
        let wasHeld = notch?.hold ?? false
        let response = a.runModal(above: notch?.openPanel)
        // Give the pointer time to travel back before the shelf auto-closes.
        if notch?.openPanel != nil {
            notch.releaseHold(for: 1.5)
            notch.hold = wasHeld
        }
        return response
    }

    // MARK: - Menu Bar Dropdown (rebuilt lazily only when opened!)

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        addItem(menu, "Open Slop Shelf", #selector(openShelf), "s")
        addItem(menu, "Slop Store & My Shelf…", #selector(openLibrary))

        for tool in model.enabledTools {
            let toolItems = tool.menuBarItems()
            if !toolItems.isEmpty {
                menu.addItem(.separator())
                for item in toolItems { menu.addItem(item) }
            }
        }

        menu.addItem(.separator())
        addItem(menu, "Report Issue / Send Feedback…", #selector(openFeedback))
        addItem(menu, "Check for App Updates…", #selector(checkAppUpdates))
        addItem(menu, "Show Log", #selector(showLog))

        let login = addItem(menu, "Open at Login", #selector(toggleLogin))
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off

        menu.addItem(.separator())
        let quit = addItem(menu, "Quit \(ShelfConfig.appName)", #selector(NSApplication.terminate(_:)), "q")
        quit.target = NSApp
    }

    @discardableResult
    private func addItem(_ menu: NSMenu, _ title: String, _ sel: Selector, _ key: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: sel, keyEquivalent: key)
        item.target = self
        menu.addItem(item)
        return item
    }

    @objc private func openShelf() { notch.open(byHand: true) }
    @objc private func openLibrary() { notch.open(systemPane: .library, byHand: true) }
    @objc private func openFeedback() { notch.open(systemPane: .feedback, byHand: true) }
    @objc private func checkAppUpdates() {
        notch.open(systemPane: .settings, byHand: true)
        Task { await updater.checkForUpdates(silent: false) }
    }
    @objc private func showLog() { NSWorkspace.shared.open(ShelfPaths.logFile) }
    @objc private func openToolsFolder() { NSWorkspace.shared.open(ShelfPaths.dropInTools) }
    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            alertModal(title: "Couldn't change Open at Login", message: error.localizedDescription)
        }
    }
}

// MARK: - CLI Harness (for headless VidRippa verification) -----------------------

func cliMain(_ args: [String]) async -> Int32 {
    ShelfLogger.shared.setEchoToStderr(true)
    if args.contains("--check-tools") {
        for d in VidRippaDependencies.all {
            let have = await DependencyManager.installedVersion(d) ?? "missing"
            let latest = (try? await d.latestVersion()) ?? "?"
            print("\(d.name): installed \(have), latest \(latest)")
        }
        return 0
    }
    var pos: [String] = [], start: Double?, end: Double?, choice: String?, editor = VideoEditor.resolve
    var it = args.makeIterator()
    while let a = it.next() {
        switch a {
        case "--cli", "--plan", "--formats": continue
        case "--format": choice = it.next()
        case "--editor": editor = it.next().flatMap(VideoEditor.init) ?? editor
        case "--from": start = it.next().flatMap(VidRippaFormat.parseTime)
        case "--to": end = it.next().flatMap(VidRippaFormat.parseTime)
        default: pos.append(a)
        }
    }
    if args.contains("--formats"), let url = pos.first {
        do {
            let q = VidRippaFormat.qualityOptions(try await VidRippaPipeline.fetchInfo(url), editor: editor)
            for o in q { print("\(o.id.padding(toLength: 12, withPad: " ", startingAt: 0)) \(o.label)\(o.isBest ? "  <- best" : "")") }
            return 0
        } catch { print("FAILED: \(error.localizedDescription)"); return 1 }
    }
    if args.contains("--plan"), let url = pos.first {
        do {
            let p = VidRippaFormat.makePlan(try await VidRippaPipeline.fetchInfo(url), editor: editor, start: start, end: end, choice: choice)
            print("\(p.title) — \(p.channel) — \(VidRippaFormat.fmtClock(p.duration))")
            print(p.action)
            return 0
        } catch { print("FAILED: \(error.localizedDescription)"); return 1 }
    }
    guard pos.count == 2 else {
        print("usage: SlopShelf --cli URL DEST [--from T --to T] | --plan URL | --formats URL | --check-tools")
        return 2
    }
    let dest = URL(fileURLWithPath: pos[1])
    try? FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
    do {
        let out = try await VidRippaPipeline.process(
            DownloadRequest(url: pos[0], start: start, end: end, dest: dest, choice: choice, editor: editor),
            onTitle: { print("Title: \($0)") },
            progress: { stage, frac, detail in
                if let frac { print("  [\(stage)] \(Int(frac * 100))% — \(detail)") }
            }
        )
        print("OUTPUT: \(out.path)")
        return 0
    } catch {
        print("FAILED: \(error.localizedDescription)")
        return 1
    }
}

// MARK: - Entry Point ------------------------------------------------------------

@_cdecl("slopshelf_main")
public func slopShelfMain() { MainActor.assumeIsolated { SlopShelfEntry.main() } }

public enum SlopShelfEntry {
    @MainActor
    public static func main() {
        let args = CommandLine.arguments
        if args.contains("--program-names") {
            BuiltInBrain.programNames.forEach { print($0) }
            exit(0)
        }
        if args.contains("--cli") || args.contains("--plan") || args.contains("--formats") || args.contains("--check-tools") {
            let sem = DispatchSemaphore(value: 0)
            var code: Int32 = 0
            Task.detached {
                code = await cliMain(Array(args.dropFirst()))
                sem.signal()
            }
            sem.wait()
            ShelfLogger.shared.flush()
            exit(code)
        }
        if let i = args.firstIndex(of: "--brain"), i + 1 < args.count { BuiltInBrain.run(args[i + 1]) }
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }
}
