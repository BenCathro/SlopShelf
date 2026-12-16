import AppKit
import Foundation
import ShelfCore
import ShelfUI
import SwiftUI

@MainActor
public final class AppCleanseModel: ObservableObject {
    @Published public var scanning = false
    @Published public var cleansing = false
    @Published public var scanResult: AppScanResult?
    @Published public var artifacts: [AppArtifact] = []
    @Published public var report: CleanseReport?
    @Published public var isDropTargeted = false

    public var selectedCount: Int { artifacts.filter(\.selected).count }
    public var selectedBytes: Int64 { artifacts.filter(\.selected).reduce(0) { $0 + $1.sizeBytes } }
    public var selectedNeedsAdmin: Bool { artifacts.contains { $0.selected && $0.requiresAdmin } }

    public func toggle(_ id: String) {
        if let idx = artifacts.firstIndex(where: { $0.id == id }) {
            artifacts[idx].selected.toggle()
        }
    }

    public func setAllSelected(_ flag: Bool) {
        for i in artifacts.indices { artifacts[i].selected = flag }
    }

    public func reset() {
        scanResult = nil
        artifacts = []
        report = nil
    }
}

@MainActor
public final class AppCleanseTool: ShelfTool {
    public let model = AppCleanseModel()
    private var appPicker: NSOpenPanel?
    private var workTask: Task<Void, Never>?

    public init() {
        super.init(manifest: ShelfToolManifest(
            id: "appcleanse",
            name: "Deletr",
            tagline: "Deep-uninstall apps, hidden helpers, plists & admin daemons",
            details: "Drag any .app icon into the notch to scan 28+ user & system Library locations (Containers, Group Containers, LaunchAgents, LaunchDaemons, PrivilegedHelperTools, HTTPStorages, WebKit & caches). Moves user files safely to Trash and batches root-protected items into a single macOS Touch ID / Admin prompt.",
            symbol: "sparkles.rectangle.stack.fill",
            category: .utilities,
            accent: .orange,
            preferredSize: .standard,
            inPicker: true,
            defaultEnabled: false,
            defaultPinned: true
        ))
    }

    public override func makeIconView(size: CGFloat) -> AnyView {
        AnyView(DeletrIconView(size: size))
    }

    public override func makeView() -> AnyView {
        AnyView(AppCleanseView(
            model: model,
            onPickApp: { [weak self] in self?.chooseApp() },
            onInspectURL: { [weak self] url in self?.inspectApp(url) },
            onCleanse: { [weak self] in self?.runCleanse() },
            onClear: { [weak self] in self?.model.reset() },
            onOpenFullDiskAccess: {
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
                    NSWorkspace.shared.open(url)
                }
            },
            onOpenAppManagement: {
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AppBundles") {
                    NSWorkspace.shared.open(url)
                }
            }
        ))
    }

    public override func makeSettingsView() -> AnyView? {
        AnyView(VStack(alignment: .leading, spacing: 6) {
            ShelfSettingsRow("Full Disk Access") {
                ShelfSymbolButton(symbol: "lock.shield", tooltip: "Open Full Disk Access in System Settings") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
                        NSWorkspace.shared.open(url)
                    }
                }
            }
            ShelfSettingsRow("App Management") {
                ShelfSymbolButton(symbol: "app.badge.checkmark", tooltip: "Open App Management in System Settings") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AppBundles") {
                        NSWorkspace.shared.open(url)
                    }
                }
            }
        })
    }

    public override var keepsOpen: Bool { model.scanResult != nil || model.cleansing }
    public override var hasActiveWork: Bool { model.scanning || model.cleansing }

    public override func cancelAllWork() {
        workTask?.cancel()
        workTask = nil
        model.scanning = false
        model.cleansing = false
        badge = nil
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

    private func inspectApp(_ url: URL) {
        workTask?.cancel()
        model.report = nil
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
        model.cleansing = true
        badge = .progress(nil)
        host?.setHold(true)

        workTask = Task { [weak self] in
            let rep = await AppCleanseEngine.remove(items: items, bundleID: scan.bundleID)
            guard let self else { return }
            self.model.cleansing = false
            self.model.report = rep
            self.host?.releaseHold(for: 4)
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
