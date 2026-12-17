import AppKit
import Foundation
import ShelfCore
import ShelfUI
import SwiftUI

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
    @Published public var cachedIcons: [UUID: NSImage] = [:]
    @Published public var trashAccessBlocked = false
    @Published public var dismissedTrashNotice = false
    @Published public var isDropTargeted = false
    @Published public var dismissedBlockedNotice = false

    public var directArtifacts: [AppArtifact] { artifacts.filter { $0.confidence == .direct } }
    public var relatedArtifacts: [AppArtifact] { artifacts.filter { $0.confidence == .related } }

    public var selectedCount: Int { artifacts.filter(\.selected).count }
    public var selectedBytes: Int64 { artifacts.filter(\.selected).reduce(0) { $0 + $1.sizeBytes } }
    public var selectedNeedsAdmin: Bool { artifacts.contains { $0.selected && $0.requiresAdmin } }
    public var allRelatedSelected: Bool {
        let rel = relatedArtifacts
        return !rel.isEmpty && rel.allSatisfy(\.selected)
    }

    public func toggle(_ id: String) {
        if let idx = artifacts.firstIndex(where: { $0.id == id }) {
            artifacts[idx].selected.toggle()
        }
    }

    public func setAllSelected(_ flag: Bool) {
        for i in artifacts.indices { artifacts[i].selected = flag }
    }

    public func setRelatedSelected(_ flag: Bool) {
        for i in artifacts.indices where artifacts[i].confidence == .related {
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
    private var workTask: Task<Void, Never>?
    private var refreshTask: Task<Void, Never>?

    public init() {
        super.init(manifest: ShelfToolManifest(
            id: "appcleanse",
            name: "Deletr",
            tagline: "Deep-uninstall apps, hidden helpers, plists & admin daemons",
            details: "Drag any .app icon into the notch to scan 30+ user & system Library locations (including vendor subfolders, CrashReporter, Containers, LaunchAgents/Daemons & caches), flag possibly related older versions, move user files safely to the Bin with 1-click Recover, and batch root-protected items into one Touch ID / Admin prompt.",
            symbol: "sparkles.rectangle.stack.fill",
            category: .utilities,
            accent: .orange,
            preferredSize: .standard,
            inPicker: true,
            defaultEnabled: false,
            defaultPinned: true
        ))
    }

    public override var permissionRequirements: [ShelfPermissionRequirement] {
        [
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
    }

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
            onClear: { [weak self] in self?.clearAll() },
            onDismissReport: { [weak self] in self?.clearReport() },
            onDismissRecoverReport: { [weak self] in self?.model.recoverReport = nil }
        ))
    }

    public override func makeSettingsView() -> AnyView? {
        nil
    }

    public override func didEnable() {
        refreshRecentlyDeleted()
    }

    public override func opened(byHand: Bool) {
        // Re-check the Bin every time Deletr is brought to the front so emptied items disappear automatically
        refreshRecentlyDeleted()
    }

    public override var keepsOpen: Bool { model.scanResult != nil || model.cleansing || model.recoveringID != nil }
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

    public override func canHandle(_ input: ShelfInput) -> ShelfInputMatch {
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

    /// Reconciles stored Recently Deleted entries with the macOS Bin off the main actor and refreshes cached icons.
    public func refreshRecentlyDeleted() {
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            let result = await Task.detached(priority: .utility) {
                AppCleanseTrashStore.reconcileWithTrash()
            }.value
            guard !Task.isCancelled, let self else { return }
            self.model.recentlyDeleted = result.records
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
        }
    }

    private func inspectApp(_ url: URL) {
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
            self.badge = nil
        }
    }

    private func runCleanse() {
        guard let scan = model.scanResult, model.selectedCount > 0 else { return }
        let items = model.artifacts
        // Snapshot the app icon *before* the .app bundle is moved to the Bin
        let iconPNG = AppCleanseTrashStore.captureAppIconPNG(for: scan.appURL)

        model.cleansing = true
        model.recoverReport = nil
        badge = .progress(nil)
        host?.setHold(true)

        workTask = Task { [weak self] in
            let rep = await AppCleanseEngine.remove(items: items, bundleID: scan.bundleID)
            if rep.needsAppManagementPermission {
                ShelfPermissions.markNotGranted(.appManagement)
            } else if items.contains(where: { $0.selected && $0.category == .appBundle && $0.url.path.hasPrefix("/Applications/") }) && rep.removedCount > 0 {
                ShelfPermissions.markGranted(.appManagement)
            }

            if !rep.trashedRecords.isEmpty {
                AppCleanseTrashStore.addRecord(
                    appName: scan.appName,
                    bundleID: scan.bundleID,
                    iconPNG: iconPNG,
                    trashedItems: rep.trashedRecords,
                    permanentlyRemovedCount: rep.permanentlyRemovedCount
                )
            }
            guard let self else { return }
            self.model.cleansing = false
            self.model.report = rep
            self.host?.releaseHold(for: 4)
            self.refreshRecentlyDeleted()

            if rep.failedItems.isEmpty {
                self.model.scanResult = nil
                self.model.artifacts = []
                self.badge = .done
                self.host?.notifyClosedShelf(toolID: self.id, badge: .done, message: "Cleansed \(scan.appName)")
            } else {
                // Keep only remaining blocked items visible so user can fix permissions in 1 click
                let failedPaths = Set(rep.failedItems.map { $0.url.standardizedFileURL.path })
                self.model.artifacts = self.model.artifacts.filter { failedPaths.contains($0.id) }
                self.badge = .failed
            }
        }
    }

    private func recoverDeleted(_ record: RecentlyDeletedApp) {
        guard model.recoveringID == nil else { return }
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
            self.badge = rep.failedItems.isEmpty ? .done : .failed
            self.host?.releaseHold(for: 4)
            self.refreshRecentlyDeleted()
        }
    }

    private func chooseApp() {
        if let appPicker { appPicker.makeKeyAndOrderFront(nil); return }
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
