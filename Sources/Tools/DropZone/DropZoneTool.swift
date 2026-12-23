import AppKit
import Foundation
import QuickLookThumbnailing
import ShelfCore
import ShelfUI
import SwiftUI

// MARK: - Staged File Model ------------------------------------------------------

@MainActor
public final class StagedFile: ObservableObject, Identifiable {
    public nonisolated let id: String          // standardized file path
    public let url: URL
    public let name: String
    public let isDirectory: Bool
    public let fileSize: Int64?
    @Published public var thumbnail: NSImage

    public init(url: URL) {
        let std = url.standardizedFileURL
        self.id = std.path
        self.url = std
        self.name = std.lastPathComponent
        let values = try? std.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey])
        self.isDirectory = values?.isDirectory ?? false
        self.fileSize = values?.fileSize.map(Int64.init)
        self.thumbnail = NSWorkspace.shared.icon(forFile: std.path)
    }

    public var formattedSize: String {
        if isDirectory { return "Folder" }
        guard let bytes = fileSize, bytes > 0 else { return url.pathExtension.uppercased() }
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    public func loadThumbnail() {
        guard !isDirectory else { return }
        let req = QLThumbnailGenerator.Request(
            fileAt: url,
            size: CGSize(width: 96, height: 96),
            scale: NSScreen.main?.backingScaleFactor ?? 2.0,
            representationTypes: .thumbnail
        )
        QLThumbnailGenerator.shared.generateBestRepresentation(for: req) { [weak self] rep, _ in
            guard let img = rep?.nsImage else { return }
            Task { @MainActor in
                self?.thumbnail = img
            }
        }
    }
}

// MARK: - DropZone ViewModel -----------------------------------------------------

@MainActor
public final class DropZoneModel: ObservableObject {
    private let store = ShelfStore(toolID: "dropzone")
    private let pathsKey = "tool.dropzone.stagedPaths"

    @Published public var items: [StagedFile] = []
    @Published public var keepAfterDrag: Bool {
        didSet { store.set(keepAfterDrag, for: "keepAfterDrag") }
    }
    @Published public var isDropTargeted = false

    public init() {
        keepAfterDrag = store.bool("keepAfterDrag", default: false)
        restorePersisted()
    }

    public func add(_ urls: [URL]) {
        let fm = FileManager.default
        var added = 0
        for raw in urls where raw.isFileURL {
            let std = raw.standardizedFileURL
            guard fm.fileExists(atPath: std.path),
                  !items.contains(where: { $0.id == std.path }) else { continue }
            let item = StagedFile(url: std)
            item.loadThumbnail()
            items.insert(item, at: 0)
            added += 1
        }
        if added > 0 { persist() }
    }

    public func remove(ids: Set<String>) {
        guard !ids.isEmpty else { return }
        items.removeAll { ids.contains($0.id) }
        persist()
    }

    public func clearAll() {
        items.removeAll()
        persist()
    }

    /// Removes references to files that were moved or deleted in Finder.
    public func pruneMissing() {
        let fm = FileManager.default
        let before = items.count
        items.removeAll { !fm.fileExists(atPath: $0.url.path) }
        if items.count != before { persist() }
    }

    public var totalSizeFormatted: String {
        let total = items.compactMap(\.fileSize).reduce(0, +)
        guard total > 0 else { return "" }
        return ByteCountFormatter.string(fromByteCount: total, countStyle: .file)
    }

    private func persist() {
        UserDefaults.standard.set(items.map(\.id), forKey: pathsKey)
    }

    private func restorePersisted() {
        let saved = UserDefaults.standard.stringArray(forKey: pathsKey) ?? []
        let urls = saved.map { URL(fileURLWithPath: $0) }
        add(urls.reversed())
    }
}

// MARK: - File Drop Zone Tool ----------------------------------------------------

@MainActor
public final class DropZoneTool: ShelfTool {
    public let model = DropZoneModel()
    private var filePicker: NSOpenPanel?

    public static let toolManifest = ShelfToolManifest(
        id: "dropzone",
        name: "Droppr",
        tagline: "Park files & folders to drag anywhere, AirDrop, or Share",
        details: "A reference-only staging tray for moving files across apps and Spaces. Supports real multi-file drag-out (Drag All), QuickLook thumbnails, 1-click AirDrop/Share, and optional Keep mode. Never moves or deletes original files.",
        symbol: "tray.and.arrow.down.fill",
        category: .files,
        accent: .blue,
        preferredSize: .standard,
        inPicker: true,
        defaultEnabled: false,
        defaultPinned: true
    )

    public init() {
        super.init(manifest: Self.toolManifest)
        refreshBadge()
    }

    public override var permissionRequirements: [ShelfPermissionRequirement] { Self.permissions }
    public static let permissions: [ShelfPermissionRequirement] = [
        ShelfPermissionRequirement(
            kind: .filesAndFolders,
            reason: "Reads file metadata and QuickLook thumbnails for items parked from Desktop, Documents, or Downloads across relaunches.",
            withoutPermission: "Can still park, preview, drag, and AirDrop files from unprotected folders like ~/Movies or external drives.",
            optional: true
        )
    ]

    public override func makeIconView(size: CGFloat) -> AnyView {
        AnyView(DropprIconView(size: size))
    }

    public override func makeView() -> AnyView {
        AnyView(DropZoneView(
            model: model,
            onBrowse: { [weak self] in self?.browseFiles() },
            onRemove: { [weak self] ids in
                self?.model.remove(ids: ids)
                self?.refreshBadge()
            },
            onClearAll: { [weak self] in
                self?.model.clearAll()
                self?.refreshBadge()
            },
            onDropURLs: { [weak self] urls in
                self?.model.add(urls)
                self?.refreshBadge()
            },
            onDragCompleted: { [weak self] draggedIDs in
                guard let self, !self.model.keepAfterDrag else { return }
                self.model.remove(ids: draggedIDs)
                self.refreshBadge()
            },
            onHoldChange: { [weak self] held in
                if held { self?.host?.setHold(true) }
                else { self?.host?.releaseHold(for: 1.5) }
            }
        ))
    }

    public override func makeSettingsView() -> AnyView? {
        AnyView(DropZoneSettingsSection(model: model))
    }

    public override var keepsOpen: Bool { false }

    public override func opened(byHand: Bool) {
        model.pruneMissing()
        refreshBadge()
    }

    public override func canHandle(_ input: ShelfInput) -> ShelfInputMatch { Self.match(input) }
    public static func match(_ input: ShelfInput) -> ShelfInputMatch {
        if case .files(let urls) = input, !urls.isEmpty {
            let label = urls.count == 1
                ? "Park \"\(urls[0].lastPathComponent)\" in Droppr"
                : "Park \(urls.count) items in Droppr"
            return .preferred(label: label)
        }
        return .none
    }

    public override func handle(_ input: ShelfInput) -> Bool {
        guard case .files(let urls) = input, !urls.isEmpty else { return false }
        model.add(urls)
        refreshBadge()
        return true
    }

    public override func menuBarItems() -> [NSMenuItem] {
        guard !model.items.isEmpty else { return [] }
        let title = "Droppr: \(model.items.count) \(model.items.count == 1 ? "item" : "items") staged"
        let openItem = NSMenuItem(title: title, action: #selector(menuOpenDropZone), keyEquivalent: "")
        openItem.target = self
        let clearItem = NSMenuItem(title: "Clear Droppr", action: #selector(menuClearDropZone), keyEquivalent: "")
        clearItem.target = self
        return [openItem, clearItem]
    }

    @objc private func menuOpenDropZone() {
        host?.openTool(id: id, byHand: true)
    }

    @objc private func menuClearDropZone() {
        model.clearAll()
        refreshBadge()
    }

    private func refreshBadge() {
        // Keep closed shelf clean when idle — only show subtle count if user wants, or keep nil so it doesn't nag.
        badge = nil
    }

    private func browseFiles() {
        if let filePicker { filePicker.makeKeyAndOrderFront(nil); return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = "Add to Droppr"
        filePicker = panel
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
            self.filePicker = nil
            self.host?.releaseHold(for: resp == .OK ? 2 : 4)
            if resp == .OK {
                self.model.add(panel.urls)
                self.refreshBadge()
            }
            if let front, front != NSRunningApplication.current {
                if #available(macOS 14, *) { NSApp.yieldActivation(to: front) }
                front.activate(options: [])
            }
        }
    }
}
