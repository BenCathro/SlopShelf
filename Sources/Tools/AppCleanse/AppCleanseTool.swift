import AppKit
import Darwin
import Foundation
import ShelfCore
import ShelfUI
import SwiftUI

/// Watches `~/.Trash` (or any target directory in tests) for additions/empties.
/// Uses a zero-polling `DispatchSource` (`O_EVTONLY`) when permitted (Full Disk Access granted),
/// and falls back to lightweight `stat()` (`st_mtimespec` + `st_nlink`) polling when FDA is absent
/// and `allowStatPolling` is true (i.e. while Deletr is actively visible).
@MainActor
public final class TrashChangeMonitor {
    public enum Mode: Equatable {
        case stopped
        case dispatchSource
        case statPolling
    }

    private struct StatStamp: Equatable {
        let mtimeSec: Int
        let mtimeNsec: Int
        let nlink: UInt16
    }

    public private(set) var mode: Mode = .stopped

    private let trashURL: URL
    private let pollInterval: TimeInterval
    private let debounceNanoseconds: UInt64
    private let forceStatPolling: Bool
    private let shouldContinuePolling: (() -> Bool)?
    private let onChange: @MainActor () -> Void

    private var source: DispatchSourceFileSystemObject?
    private var debounceTask: Task<Void, Never>?
    private var pollTimer: Timer?
    private var lastStamp: StatStamp?

    public init(
        trashURL: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash"),
        pollInterval: TimeInterval = 1.5,
        debounceNanoseconds: UInt64 = 250_000_000,
        forceStatPolling: Bool = false,
        shouldContinuePolling: (() -> Bool)? = nil,
        onChange: @escaping @MainActor () -> Void
    ) {
        self.trashURL = trashURL
        self.pollInterval = pollInterval
        self.debounceNanoseconds = debounceNanoseconds
        self.forceStatPolling = forceStatPolling
        self.shouldContinuePolling = shouldContinuePolling
        self.onChange = onChange
    }

    public func start(allowStatPolling: Bool) {
        if mode == .dispatchSource { return }
        if mode == .statPolling {
            if !allowStatPolling { stop() }
            return
        }

        if !forceStatPolling {
            let fd = open(trashURL.path, O_EVTONLY)
            if fd >= 0 {
                let src = DispatchSource.makeFileSystemObjectSource(
                    fileDescriptor: fd,
                    eventMask: [.write, .delete, .rename, .extend, .attrib],
                    queue: .main
                )
                src.setEventHandler { [weak self] in
                    Task { @MainActor [weak self] in
                        self?.scheduleChange()
                    }
                }
                src.setCancelHandler {
                    close(fd)
                }
                src.resume()
                source = src
                mode = .dispatchSource
                return
            }
        }

        guard allowStatPolling else { return }
        lastStamp = currentStatStamp()
        let timer = Timer(timeInterval: pollInterval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.pollTick()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer
        mode = .statPolling
    }

    public func stop() {
        debounceTask?.cancel()
        debounceTask = nil
        source?.cancel()
        source = nil
        pollTimer?.invalidate()
        pollTimer = nil
        lastStamp = nil
        mode = .stopped
    }

    private func scheduleChange() {
        debounceTask?.cancel()
        let delay = debounceNanoseconds
        debounceTask = Task { [weak self] in
            if delay > 0 {
                try? await Task.sleep(nanoseconds: delay)
            }
            guard !Task.isCancelled, let self else { return }
            self.onChange()
        }
    }

    private func pollTick() {
        if let check = shouldContinuePolling, !check() {
            stop()
            return
        }
        let stamp = currentStatStamp()
        if stamp != lastStamp {
            lastStamp = stamp
            onChange()
        }
    }

    private func currentStatStamp() -> StatStamp? {
        var st = stat()
        guard stat(trashURL.path, &st) == 0 else { return nil }
        return StatStamp(
            mtimeSec: st.st_mtimespec.tv_sec,
            mtimeNsec: st.st_mtimespec.tv_nsec,
            nlink: st.st_nlink
        )
    }
}

@MainActor
public final class AppCleanseModel: ObservableObject {
    @Published public var scanning = false
    @Published public var cleansing = false
    @Published public var recoveringID: UUID? = nil
    @Published public var scanResult: AppScanResult?
    @Published public var artifacts: [AppArtifact] = []
    @Published public var report: CleanseReport?
    @Published public var recoverReport: RecoverReport?
    @Published public var recentlyDeleted: [RecentlyDeletedApp] = []
    @Published public var deletionHistory: [DeletionLogEntry] = []
    @Published public var historyExpanded = false
    @Published public var cachedIcons: [UUID: NSImage] = [:]
    @Published public var trashAccessBlocked = false
    @Published public var dismissedTrashNotice = false
    @Published public var isDropTargeted = false
    @Published public var dismissedBlockedNotice = false
    /// Says what happened to a removal that was cut short.
    @Published public var interruptedNotice: String?

    public var directArtifacts: [AppArtifact] { artifacts.filter { $0.confidence == .direct } }
    public var relatedArtifacts: [AppArtifact] { artifacts.filter { $0.confidence == .related } }

    public var selectedCount: Int { artifacts.filter(\.selected).count }
    public var selectedBytes: Int64 { artifacts.filter(\.selected).reduce(0) { $0 + $1.sizeBytes } }
    public var selectedPermanentItems: [AppArtifact] { artifacts.filter { $0.selected && $0.deletesPermanently } }

    public var cleanseButtonTitle: String {
        let permanent = selectedPermanentItems.count
        if permanent == 0 { return "Move to Bin (\(selectedCount))" }
        if permanent == selectedCount { return "Delete Permanently (\(permanent))" }
        return "Cleanse (\(selectedCount)) · \(permanent) Permanent"
    }

    /// Shown above the Cleanse button whenever the current selection includes irreversible deletions.
    public var permanentDeletionWarning: String? {
        let items = selectedPermanentItems
        guard !items.isEmpty else { return nil }
        let subject = items.count == 1 ? "“\(items[0].url.lastPathComponent)”" : "\(items.count) items marked Permanent"
        return "\(subject) will be permanently deleted, not moved to the Bin. This can't be undone. macOS will ask for admin approval."
    }
    /// Programs that will be stopped, given what's ticked.
    public var processesToStop: [AppProcess] {
        let ids = Set(artifacts.filter(\.selected).map(\.id))
        return scanResult?.processes.filter { ids.contains($0.artifactID) } ?? []
    }

    /// Shown above the Cleanse button so nothing is stopped without warning.
    public var processesNotice: String? {
        let stopping = processesToStop
        guard !stopping.isEmpty else { return nil }
        let names = Set(stopping.map(\.name)).sorted()
        let shown = names.prefix(3).joined(separator: ", ") + (names.count > 3 ? " and \(names.count - 3) more" : "")
        return "\(stopping.count) running \(stopping.count == 1 ? "program" : "programs") will be stopped first: \(shown)."
    }

    /// "Select All" never ticks an item with a warning; those are chosen one by one.
    public var allRelatedSelected: Bool {
        let rel = relatedArtifacts.filter { $0.warning == nil }
        return !rel.isEmpty && rel.allSatisfy(\.selected)
    }

    public func toggle(_ id: String) {
        if let idx = artifacts.firstIndex(where: { $0.id == id }) {
            artifacts[idx].selected.toggle()
        }
    }

    /// The main Select All covers only the app's own files; Possibly Related has its own button.
    /// Falls back to everything when only related items are left (e.g. after a partial cleanse).
    private var mainSelectionItems: [AppArtifact] {
        directArtifacts.isEmpty ? artifacts.filter { $0.warning == nil } : directArtifacts
    }
    public var mainItemsSelected: Bool { !mainSelectionItems.isEmpty && mainSelectionItems.allSatisfy(\.selected) }

    /// Selecting ticks only the main items; deselecting always clears everything.
    public func toggleMainSelection() {
        if mainItemsSelected {
            for i in artifacts.indices { artifacts[i].selected = false }
        } else {
            let ids = Set(mainSelectionItems.map(\.id))
            for i in artifacts.indices where ids.contains(artifacts[i].id) { artifacts[i].selected = true }
        }
    }

    public func setRelatedSelected(_ flag: Bool) {
        for i in artifacts.indices where artifacts[i].confidence == .related && (!flag || artifacts[i].warning == nil) {
            artifacts[i].selected = flag
        }
    }

    public func reset() {
        scanResult = nil
        artifacts = []
        report = nil
        dismissedBlockedNotice = false
    }
}

@MainActor
public final class AppCleanseTool: ShelfTool {
    public let model = AppCleanseModel()
    private var appPicker: NSOpenPanel?
    private var choosingApp = false
    private var workTask: Task<Void, Never>?
    private var refreshTask: Task<Void, Never>?
    private var trashMonitor: TrashChangeMonitor?
    private var activeObserver: NSObjectProtocol?
    private var isEnabledState = false
    private var isVisibleState = false

    public static let toolManifest = ShelfToolManifest(
        id: "appcleanse",
        name: "Deletr",
        tagline: "Deep-uninstall apps, hidden helpers, plists & admin daemons",
        details: "Drag any .app icon into the notch to scan 30+ user & system Library locations (including vendor subfolders, CrashReporter, Containers, LaunchAgents/Daemons & caches), stop background programs, find Terminal shortcuts and hidden home folders, flag possibly related older versions, move user files safely to the Bin with 1-click Recover, and permanently delete root-protected items (clearly labelled first) with one Touch ID / Admin prompt.",
        symbol: "sparkles.rectangle.stack.fill",
        category: .utilities,
        accent: .orange,
        preferredSize: .standard,
        inPicker: true,
        defaultEnabled: false,
        defaultPinned: true
    )

    public init() {
        super.init(manifest: Self.toolManifest)
    }

    public override var permissionRequirements: [ShelfPermissionRequirement] { Self.permissions }
    public static let permissions: [ShelfPermissionRequirement] = [
        ShelfPermissionRequirement(
            kind: .fullDiskAccess,
            reason: "Scans protected Library folders for hidden leftovers and checks/recovers Recently Deleted items in your Bin.",
            withoutPermission: "Still scans and removes app bundles, standard Library data, caches, and preferences, but skips TCC-protected folders and cannot check or restore items in the Bin.",
            optional: true
        ),
        ShelfPermissionRequirement(
            kind: .appManagement,
            reason: "Allows removing and restoring .app bundles inside /Applications without macOS blocking the operation.",
            withoutPermission: "Still finds and cleans an app's Library data, caches, and preferences, but you'll need to drag the .app out of /Applications manually.",
            optional: false
        )
    ]

    public override func makeIconView(size: CGFloat) -> AnyView {
        AnyView(DeletrIconView(size: size))
    }

    public override func makeView() -> AnyView {
        AnyView(AppCleanseView(
            model: model,
            onPickApp: { [weak self] in self?.chooseApp() },
            onInspectURL: { [weak self] url in self?.inspectApp(url) },
            onRescan: { [weak self] in
                guard let url = self?.model.scanResult?.appURL else { return }
                self?.inspectApp(url)
            },
            onCleanse: { [weak self] in self?.runCleanse() },
            onRecover: { [weak self] record in self?.recoverDeleted(record) },
            onRefreshTrash: { [weak self] in self?.refreshRecentlyDeleted() },
            onClearHistory: { [weak self] in self?.clearHistory() },
            onClear: { [weak self] in self?.clearAll() },
            onDismissReport: { [weak self] in self?.clearReport() },
            onDismissRecoverReport: { [weak self] in self?.model.recoverReport = nil }
        ))
    }

    public override func makeSettingsView() -> AnyView? {
        nil
    }

    public override func didEnable() {
        isEnabledState = true
        installActiveObserverIfNeeded()
        if !model.cleansing { model.interruptedNotice = CleanseJournal.finishInterrupted(bin: AppCleanseEngine.testBin) ?? model.interruptedNotice }
        refreshRecentlyDeleted()
    }

    public override func didDisable() {
        isEnabledState = false
        isVisibleState = false
        trashMonitor?.stop()
        removeActiveObserver()
    }

    public override func opened(byHand: Bool) {
        isVisibleState = true
        if badge == .done || badge == .ready || badge == .failed { badge = nil }
        // Re-check the Bin every time Deletr is brought to the front so emptied items disappear automatically
        refreshRecentlyDeleted()
        updateTrashMonitoring()
    }

    public override func closed() {
        isVisibleState = false
        updateTrashMonitoring()
    }

    public override var keepsOpen: Bool { model.scanning || model.scanResult != nil || model.cleansing || model.recoveringID != nil }
    public override var hasActiveWork: Bool { model.scanning || model.cleansing || model.recoveringID != nil }

    public override func cancelAllWork() {
        workTask?.cancel()
        workTask = nil
        refreshTask?.cancel()
        refreshTask = nil
        model.scanning = false
        model.cleansing = false
        model.recoveringID = nil
        badge = nil
    }

    public func clearAll() {
        model.reset()
        if !hasActiveWork { badge = nil }
        refreshRecentlyDeleted()
    }

    public func clearReport() {
        model.report = nil
        if badge == .failed || badge == .done { badge = nil }
    }

    public override func canHandle(_ input: ShelfInput) -> ShelfInputMatch { Self.match(input) }
    public static func match(_ input: ShelfInput) -> ShelfInputMatch {
        if case .files(let urls) = input,
           urls.count == 1,
           urls[0].pathExtension.lowercased() == "app" {
            return .exact(label: "Delete \(urls[0].deletingPathExtension().lastPathComponent) with Deletr")
        }
        return .none
    }

    public override func handle(_ input: ShelfInput) -> Bool {
        guard case .files(let urls) = input,
              let app = urls.first(where: { $0.pathExtension.lowercased() == "app" }) else { return false }
        inspectApp(app)
        return true
    }

    /// Reconciles stored Recently Deleted entries with the macOS Bin off the main actor, loads deletion history, and refreshes cached icons.
    public func refreshRecentlyDeleted() {
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            let (result, history) = await Task.detached(priority: .utility) {
                let res = AppCleanseTrashStore.reconcileWithTrash()
                let hist = AppCleanseHistoryStore.load()
                return (res, hist)
            }.value
            guard !Task.isCancelled, let self else { return }
            self.model.recentlyDeleted = result.records
            self.model.deletionHistory = history
            self.model.trashAccessBlocked = result.trashAccessBlocked
            if !result.trashAccessBlocked {
                self.model.dismissedTrashNotice = false
            }

            // Cache icon images on @MainActor so SwiftUI never hits disk inside body
            let validIDs = Set(result.records.map(\.id))
            self.model.cachedIcons = self.model.cachedIcons.filter { validIDs.contains($0.key) }
            for rec in result.records where self.model.cachedIcons[rec.id] == nil {
                if let img = AppCleanseTrashStore.iconImage(for: rec) {
                    self.model.cachedIcons[rec.id] = img
                }
            }
            self.updateTrashMonitoring()
        }
    }

    public func clearHistory() {
        AppCleanseHistoryStore.clear()
        model.deletionHistory = []
        model.historyExpanded = false
    }

    private func updateTrashMonitoring() {
        guard isEnabledState, !model.recentlyDeleted.isEmpty else {
            trashMonitor?.stop()
            return
        }
        let visible = isVisibleState && (host?.isToolVisible(id) ?? true)
        let monitor = trashMonitor ?? {
            let m = TrashChangeMonitor(
                shouldContinuePolling: { [weak self] in
                    guard let self else { return false }
                    return self.isEnabledState
                        && self.isVisibleState
                        && !self.model.recentlyDeleted.isEmpty
                        && (self.host?.isToolVisible(self.id) ?? true)
                },
                onChange: { [weak self] in
                    self?.refreshRecentlyDeleted()
                }
            )
            self.trashMonitor = m
            return m
        }()
        monitor.start(allowStatPolling: visible)
    }

    private func installActiveObserverIfNeeded() {
        guard activeObserver == nil else { return }
        activeObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self,
                      self.isEnabledState,
                      self.isVisibleState,
                      !self.model.recentlyDeleted.isEmpty,
                      (self.host?.isToolVisible(self.id) ?? true) else { return }
                self.refreshRecentlyDeleted()
            }
        }
    }

    private func removeActiveObserver() {
        if let obs = activeObserver {
            NotificationCenter.default.removeObserver(obs)
            activeObserver = nil
        }
    }

    func inspectApp(_ url: URL) {
        // A removal in progress must run to its end
        guard !model.cleansing, model.recoveringID == nil else { return }
        model.interruptedNotice = nil
        workTask?.cancel()
        model.report = nil
        model.recoverReport = nil
        model.dismissedBlockedNotice = false
        model.scanning = true
        model.scanResult = nil
        model.artifacts = []
        badge = .progress(nil)

        workTask = Task { [weak self] in
            let res = await AppCleanseEngine.scan(appURL: url)
            guard !Task.isCancelled, let self else { return }
            self.model.scanning = false
            self.model.scanResult = res
            self.model.artifacts = res.artifacts
            if self.host?.isToolVisible(self.id) == false {
                self.badge = .ready
                self.host?.notifyClosedShelf(
                    toolID: self.id,
                    badge: .ready,
                    message: "\(res.appName) scan ready (\(res.artifacts.count) \(res.artifacts.count == 1 ? "item" : "items"))"
                )
            } else {
                self.badge = nil
            }
        }
    }

    func runCleanse() {
        guard !model.cleansing, let scan = model.scanResult, model.selectedCount > 0 else { return }
        let items = model.artifacts
        // Consent covers exactly the items labelled Permanent at the moment of the click
        let consent = Set(model.selectedPermanentItems.map(\.id))
        // Snapshot the app icon *before* the .app bundle is moved to the Bin
        let iconPNG = AppCleanseTrashStore.captureAppIconPNG(for: scan.appURL)

        guard let journal = CleanseJournal(appName: scan.appName, bundleID: scan.bundleID, iconPNG: iconPNG, items: items, consent: consent) else {
            host?.alertModal(title: "Nothing was deleted", message: "Deletr couldn't save the note it needs to undo this. Check that your disk isn't full, then try again.")
            return
        }

        model.cleansing = true
        model.recoverReport = nil
        badge = .progress(nil)
        host?.setHold(true)

        workTask = Task { [weak self] in
            let rep = await AppCleanseEngine.remove(items: items, bundleID: scan.bundleID, permanentDeletionConsent: consent, journal: journal)
            if rep.needsAppManagementPermission {
                ShelfPermissions.markNotGranted(.appManagement)
            } else if rep.removedItems.contains(where: { $0.categoryRaw == AppArtifactCategory.appBundle.rawValue && $0.originalPath.hasPrefix("/Applications/") }) {
                ShelfPermissions.markGranted(.appManagement)
            }

            var addedRecord: RecentlyDeletedApp? = nil
            if !rep.trashedRecords.isEmpty {
                addedRecord = AppCleanseTrashStore.addRecord(
                    id: journal.id,
                    appName: scan.appName,
                    bundleID: scan.bundleID,
                    iconPNG: iconPNG,
                    trashedItems: rep.trashedRecords,
                    permanentlyRemovedCount: rep.permanentlyRemovedCount
                )
            }
            if rep.removedCount > 0 {
                let entry = DeletionLogEntry(
                    id: addedRecord == nil ? journal.id : UUID(),
                    recentlyDeletedID: addedRecord?.id,
                    appName: scan.appName,
                    bundleID: scan.bundleID,
                    deletedAt: addedRecord?.deletedAt ?? Date(),
                    removedCount: rep.removedCount,
                    freedBytes: rep.freedBytes,
                    trashedCount: rep.trashedRecords.count,
                    permanentlyRemovedCount: rep.permanentlyRemovedCount,
                    status: rep.trashedRecords.isEmpty ? .permanentlyDeleted : .inBin,
                    items: rep.removedItems
                )
                AppCleanseHistoryStore.append(entry)
            }
            journal.finish()
            guard let self else { return }
            self.model.cleansing = false
            self.model.report = rep
            self.host?.releaseHold(for: 4)
            self.refreshRecentlyDeleted()

            if rep.failedItems.isEmpty {
                self.model.scanResult = nil
                self.model.artifacts = []
                self.badge = self.host?.isToolVisible(self.id) == true ? nil : .done
                self.host?.notifyClosedShelf(toolID: self.id, badge: .done, message: "Cleansed \(scan.appName)")
            } else {
                // Keep only remaining blocked items visible so user can fix permissions in 1 click
                let failedPaths = Set(rep.failedItems.map { $0.url.standardizedFileURL.path })
                self.model.artifacts = self.model.artifacts.filter { failedPaths.contains($0.id) }
                self.badge = self.host?.isToolVisible(self.id) == true ? nil : (rep.onlyCancelled ? .ready : .failed)
            }
        }
    }

    func recoverDeleted(_ record: RecentlyDeletedApp) {
        guard model.recoveringID == nil, !model.cleansing else { return }
        model.recoveringID = record.id
        model.recoverReport = nil
        badge = .progress(nil)
        host?.setHold(true)

        workTask = Task { [weak self] in
            let rep = await AppCleanseEngine.recover(record)
            if rep.needsAppManagementPermission {
                ShelfPermissions.markNotGranted(.appManagement)
            } else if rep.restoredCount > 0 && record.trashedItems.contains(where: { $0.originalPath.hasPrefix("/Applications/") && $0.originalPath.hasSuffix(".app") }) && rep.failedItems.isEmpty {
                ShelfPermissions.markGranted(.appManagement)
            }
            guard let self else { return }
            self.model.recoveringID = nil
            self.model.recoverReport = rep
            self.badge = self.host?.isToolVisible(self.id) == true ? nil : (rep.failedItems.isEmpty ? .done : .failed)
            self.host?.releaseHold(for: 4)
            self.refreshRecentlyDeleted()
        }
    }

    func chooseApp() {
        if let appPicker { appPicker.makeKeyAndOrderFront(nil); return }
        guard !choosingApp else { return }
        choosingApp = true
        Task {
            let chosen = await host?.choose(ShelfFileRequest(.app, button: "Scan App", startIn: URL(fileURLWithPath: "/Applications")))
            choosingApp = false
            guard let chosen else { return showAppPanel() }
            if let app = chosen.first { inspectApp(app) }
        }
    }

    private func showAppPanel() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.applicationBundle]
        panel.prompt = "Scan App"
        appPicker = panel
        host?.setHold(true)
        let front = NSWorkspace.shared.frontmostApplication
        if let win = host?.activePanelWindow, let screen = host?.activeHostScreen {
            panel.level = NSWindow.Level(rawValue: win.level.rawValue + 1)
            let f = screen.visibleFrame
            panel.setFrameOrigin(NSPoint(x: f.midX - panel.frame.width / 2, y: f.midY - panel.frame.height / 2))
        }
        NSApp.activate(ignoringOtherApps: true)
        panel.begin { [weak self] resp in
            guard let self else { return }
            self.appPicker = nil
            self.host?.releaseHold(for: resp == .OK ? 3 : 4)
            if resp == .OK, let url = panel.url {
                self.inspectApp(url)
            }
            if let front, front != NSRunningApplication.current {
                if #available(macOS 14, *) { NSApp.yieldActivation(to: front) }
                front.activate(options: [])
            }
        }
    }
}
