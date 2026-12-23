import AppKit
import Foundation
import SwiftUI
import UniformTypeIdentifiers
import WebKit

// MARK: - Drop-in Tool Manifest (`tool.json`) ------------------------------------

public struct DropInField: Codable, Identifiable, Sendable, Equatable {
    public let id: String
    public let label: String
    public let type: String          // "text" | "toggle" | "picker" | "folder"
    public let placeholder: String?
    public let options: [String]?
    public let defaultValue: String?

    public init(
        id: String,
        label: String,
        type: String,
        placeholder: String? = nil,
        options: [String]? = nil,
        defaultValue: String? = nil
    ) {
        self.id = id
        self.label = label
        self.type = type
        self.placeholder = placeholder
        self.options = options
        self.defaultValue = defaultValue
    }
}

public struct DropInPermission: Codable, Sendable, Equatable {
    public let kind: ShelfPermissionKind
    public let reason: String
    public let withoutPermission: String?
    public let optional: Bool?

    public init(
        kind: ShelfPermissionKind,
        reason: String,
        withoutPermission: String? = nil,
        optional: Bool? = nil
    ) {
        self.kind = kind
        self.reason = reason
        self.withoutPermission = withoutPermission
        self.optional = optional
    }
}

public struct DropInManifest: Codable, Sendable, Equatable {
    public let id: String
    public let name: String
    public let version: String
    public let tagline: String
    public let details: String?
    public let symbol: String
    public let category: ShelfCategory?
    public let accent: ShelfAccent?
    public let preferredSize: ShelfSizeClass?
    public let personal: Bool?
    public let kind: String          // "script" | "web" | "swift"
    public let entrypoint: String
    public let interpreter: String?
    public let interpreterArgs: [String]?
    public let accepts: [String]?    // ["files", "urls", "text"]
    public let fileExtensions: [String]?
    public let fields: [DropInField]?
    public let settings: [DropInField]?
    public let permissions: [DropInPermission]?
    public let actionTitle: String?
    public let preferredHeight: Double?

    public init(
        id: String,
        name: String,
        version: String,
        tagline: String,
        details: String? = nil,
        symbol: String,
        category: ShelfCategory? = nil,
        accent: ShelfAccent? = nil,
        preferredSize: ShelfSizeClass? = nil,
        personal: Bool? = nil,
        kind: String,
        entrypoint: String,
        interpreter: String? = nil,
        interpreterArgs: [String]? = nil,
        accepts: [String]? = nil,
        fileExtensions: [String]? = nil,
        fields: [DropInField]? = nil,
        settings: [DropInField]? = nil,
        permissions: [DropInPermission]? = nil,
        actionTitle: String? = nil,
        preferredHeight: Double? = nil
    ) {
        self.id = id
        self.name = name
        self.version = version
        self.tagline = tagline
        self.details = details
        self.symbol = symbol
        self.category = category
        self.accent = accent
        self.preferredSize = preferredSize
        self.personal = personal
        self.kind = kind
        self.entrypoint = entrypoint
        self.interpreter = interpreter
        self.interpreterArgs = interpreterArgs
        self.accepts = accepts
        self.fileExtensions = fileExtensions
        self.fields = fields
        self.settings = settings
        self.permissions = permissions
        self.actionTitle = actionTitle
        self.preferredHeight = preferredHeight
    }
}

// MARK: - Remote GitHub Tool Registry (`registry.json`) --------------------------

public struct RemoteToolCatalog: Codable, Sendable {
    public let tools: [RemoteToolEntry]
}

public struct RemoteToolEntry: Codable, Identifiable, Sendable, Equatable {
    public let id: String
    public let name: String
    public let version: String
    public let tagline: String
    public let symbol: String
    public let author: String?
    public let repo: String?
    public let archiveURL: String
}

/// Manages discovering, installing, updating, and uninstalling drop-in tools from GitHub.
@MainActor
public final class DropInToolManager: ObservableObject {
    @Published public var remoteCatalog: [RemoteToolEntry] = []
    @Published public var loadingCatalog = false
    @Published public var catalogError = ""
    @Published public var installingIDs: Set<String> = []

    public var onToolsChanged: () -> Void = {}
    private static let cachedStoreIDsKey = "shelf.cachedStoreToolIDs"

    public init() {}

    /// Loads all valid drop-in tools currently installed in `~/Library/Application Support/SlopShelf/Tools/`.
    /// Any tool whose `id` is in `storeIDs` graduates out of `DIY Slop` (`isPersonal = false`) while remaining in Slop Store / Your Slop Shelf.
    /// Reuses matching `existingTools` so a refresh never loses track of work a tool is running.
    public func loadInstalledTools(
        storeIDs: Set<String> = [],
        existingTools: [ShelfTool] = [],
        root: URL? = nil
    ) -> [DropInTool] {
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: root ?? ShelfPaths.dropInTools,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }

        let existing = existingTools.compactMap { $0 as? DropInTool }.filter { !$0.isDevelopment }
        return entries.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }).compactMap { dir in
            reconcile(folder: dir, existing: existing) { manifest in
                // Swift tools run as separate brains (see BrainTool)
                manifest.kind == "swift" ? nil : DropInTool(definition: manifest, folderURL: dir, graduatedToStore: storeIDs.contains(manifest.id))
            }
        }
    }

    /// Loads usable Sloppr drafts currently toggled ON for "Test in shelf".
    /// Reuses existing `DropInTool` instances, hot-reloading the web page only when the draft's own files changed.
    public func loadDevDraftTools(
        testingDraftIDs: [String],
        existingTools: [ShelfTool] = [],
        draftsRoot: URL? = nil
    ) -> [DropInTool] {
        let root = draftsRoot ?? ShelfPaths.draftTools
        let existing = existingTools.compactMap { $0 as? DropInTool }.filter(\.isDevelopment)
        return testingDraftIDs.compactMap { draftID in
            let dir = root.appendingPathComponent(draftID, isDirectory: true)
            return reconcile(folder: dir, existing: existing) { manifest in
                guard manifest.kind != "swift", FileManager.default.fileExists(atPath: dir.appendingPathComponent(manifest.entrypoint).path) else { return nil }
                return DropInTool(
                    definition: manifest,
                    folderURL: dir,
                    graduatedToStore: false,
                    isDevelopment: true,
                    draftID: draftID
                )
            }
        }
    }

    /// Picks the tool to show for `folder`: the existing one while it is busy or still matches, otherwise a new one.
    private func reconcile(
        folder: URL,
        existing: [DropInTool],
        make: (DropInManifest) -> DropInTool?
    ) -> DropInTool? {
        guard FileManager.default.fileExists(atPath: folder.path) else { return nil }
        let current = existing.first { $0.folderURL.standardizedFileURL.path == folder.standardizedFileURL.path }
        let fingerprint = DropInToolFiles.fingerprint(of: folder)

        if let current, current.isBusy {
            // Swapping or reloading now would strand or kill its work, so catch up once it finishes.
            current.reloadPending = true
            return current
        }
        guard let manifest = DropInToolFiles.manifest(in: folder), let fresh = make(manifest) else { return nil }
        if let current, current.definition == manifest, current.graduatedToStore == fresh.graduatedToStore {
            if current.loadedFingerprint != fingerprint {
                current.loadedFingerprint = fingerprint
                if manifest.kind == "web" { current.reloadWebView() }
            }
            return current
        }
        fresh.loadedFingerprint = fingerprint
        return fresh
    }

    public var remoteCatalogIDs: Set<String> {
        let cached = Set(UserDefaults.standard.stringArray(forKey: Self.cachedStoreIDsKey) ?? [])
        return cached.union(remoteCatalog.map(\.id))
    }

    public func refreshCatalog() async {
        guard !loadingCatalog else { return }
        loadingCatalog = true
        catalogError = ""
        defer { loadingCatalog = false }

        do {
            var req = URLRequest(url: ShelfConfig.toolsRegistryURL)
            req.cachePolicy = .reloadIgnoringLocalCacheData
            req.setValue("SlopShelf/\(ShelfConfig.appVersion)", forHTTPHeaderField: "User-Agent")
            let (data, resp) = try await DependencyManager.quickSession.data(for: req)
            if let http = resp as? HTTPURLResponse, http.statusCode >= 400 {
                throw ShelfError("Registry unavailable (HTTP \(http.statusCode))")
            }
            let catalog = try JSONDecoder().decode(RemoteToolCatalog.self, from: data)
            let prevIDs = remoteCatalogIDs
            remoteCatalog = catalog.tools
            let liveIDs = Set(catalog.tools.map(\.id))
            UserDefaults.standard.set(Array(liveIDs), forKey: Self.cachedStoreIDsKey)
            if liveIDs != prevIDs {
                onToolsChanged()
            }
        } catch {
            catalogError = "Couldn't load GitHub tool catalog: \(error.localizedDescription)"
            shelfLog(catalogError, category: "DropIn")
        }
    }

    /// Downloads a `.zip` drop-in tool archive from GitHub and unpacks it into `ShelfPaths.dropInTools/<id>`.
    public func install(_ entry: RemoteToolEntry) async throws {
        guard !installingIDs.contains(entry.id) else { return }
        installingIDs.insert(entry.id)
        defer { installingIDs.remove(entry.id) }

        let zipFile = try await DependencyManager.download(entry.archiveURL, label: entry.name) { _, _, _ in }
        let fm = FileManager.default
        defer { try? fm.removeItem(at: zipFile) }

        let staging = fm.temporaryDirectory.appendingPathComponent("slopshelf-tool-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: staging) }
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        try await ProcessRunner.run(URL(fileURLWithPath: "/usr/bin/ditto"), ["-x", "-k", zipFile.path, staging.path], logCategory: "DropIn")

        // Find the folder containing `tool.json` (handles archives with or without a single wrapper directory)
        let toolRoot: URL
        if fm.fileExists(atPath: staging.appendingPathComponent("tool.json").path) {
            toolRoot = staging
        } else if let nested = (try? fm.contentsOfDirectory(at: staging, includingPropertiesForKeys: nil))?
            .first(where: { fm.fileExists(atPath: $0.appendingPathComponent("tool.json").path) }) {
            toolRoot = nested
        } else {
            throw ShelfError("\(entry.name) archive is missing tool.json.")
        }

        // Validate manifest before installing
        let data = try Data(contentsOf: toolRoot.appendingPathComponent("tool.json"))
        let manifest = try JSONDecoder().decode(DropInManifest.self, from: data)
        guard manifest.id == entry.id else {
            throw ShelfError("\(entry.name) wasn't installed because its ID doesn't match its Slop Store listing.")
        }
        try DropInToolFiles.install(id: manifest.id, from: toolRoot)
        var cached = Set(UserDefaults.standard.stringArray(forKey: Self.cachedStoreIDsKey) ?? [])
        cached.insert(manifest.id)
        cached.insert(entry.id)
        UserDefaults.standard.set(Array(cached), forKey: Self.cachedStoreIDsKey)
        shelfLog("Installed drop-in tool '\(manifest.name)' (\(manifest.version))", category: "DropIn")
        onToolsChanged()
    }

    /// Marks installed Slop Store tools that have a newer version in the catalogue.
    /// Skips tools you made or are testing, so a Store copy never replaces your own work.
    public func markUpdates(in tools: [ShelfTool]) {
        for case let tool as DropInTool in tools where !tool.installingUpdate {
            guard !tool.isUserMade,
                  let entry = remoteCatalog.first(where: { $0.id == tool.id }),
                  ShelfVersion.isNewer(entry.version, than: tool.definition.version) else {
                tool.availableUpdate = nil
                continue
            }
            tool.availableUpdate = ShelfUpdate([.init(
                name: entry.name,
                current: tool.definition.version,
                latest: entry.version,
                page: entry.repo.flatMap { URL(string: $0.contains("://") ? $0 : "https://github.com/\($0)") }
            )])
            tool.onInstallUpdate = { [weak self, weak tool] in
                guard let self, tool != nil else { return }
                // install(_:) saves the current build first
                try await self.install(entry)
            }
        }
    }

    /// Takes a tool off the shelf. One you made is only switched off, because Sloppr is where it lives and is deleted.
    /// One from the Slop Store is uninstalled, since it can be installed again.
    public func remove(_ tool: ShelfTool, from model: ShelfModel) {
        let name = tool.manifest.name, listed = remoteCatalogIDs.contains(tool.id)
        if let draft = DropInTool.draftID(fromDevToolID: tool.id) {
            let host = tool.host
            host?.setDraftTestingInShelf(draftID: draft, enabled: false)
            model.removedNotice = RemovedNotice(toolID: tool.id, message: "Closed “\(name)”. The draft is still in Sloppr, under In progress.") {
                host?.setDraftTestingInShelf(draftID: draft, enabled: true)
            }
        } else if tool.manifest.isDropIn && !tool.staysInSloppr {
            guard confirmUninstall(tool) else { return }
            let back = listed ? "To get it back, install it again from the Slop Store tab." : "To get it back, move its folder from the Bin to your Tools folder."
            model.removedNotice = RemovedNotice(toolID: tool.id, message: "Uninstalled “\(name)”. Its files are in the Bin. \(back)", undo: nil)
        } else {
            model.setEnabled(tool.id, enabled: false)
            let place = !tool.manifest.isDropIn ? "Find it in the Slop Store tab."
                : "Find it in the \(listed ? "Slop Store" : "DIY Slop") tab, or change or delete it in Sloppr."
            model.removedNotice = RemovedNotice(toolID: tool.id, message: "Removed “\(name)” from your shelf. \(place)") { [weak model] in
                model?.setEnabled(tool.id, enabled: true)
            }
        }
    }

    /// Asks first, then moves the tool's folder to the Bin.
    @discardableResult
    public func confirmUninstall(_ tool: ShelfTool?) -> Bool {
        guard let tool, tool.installedFolder != nil, let host = tool.host else { return false }
        let running = tool.hasActiveWork ? " It's still running, so it will be stopped first." : ""
        guard host.confirmModalKeepingShelfOpen(
            title: "Remove “\(tool.manifest.name)”?",
            message: "Its folder will move to the Bin, so you can still get it back.\(running)",
            confirmTitle: "Move to Bin",
            cancelTitle: "Keep"
        ) else { return false }
        do {
            try uninstall(tool)
            return true
        } catch {
            host.alertModalKeepingShelfOpen(
                title: "Couldn't remove “\(tool.manifest.name)”",
                message: "Nothing was deleted. \(error.localizedDescription)"
            )
            return false
        }
    }

    /// Stops the tool and moves its folder to the Bin. If that fails, the folder stays where it is.
    public func uninstall(_ tool: ShelfTool, moveToBin: (URL) throws -> Void = DropInToolFiles.moveToBin) throws {
        guard let folder = tool.installedFolder else { return }
        tool.cancelAllWork()
        try moveToBin(folder)
        shelfLog("Moved drop-in tool '\(tool.id)' to the Bin", category: "DropIn")
        onToolsChanged()
    }
}

// MARK: - Runtime Drop-In Tool ---------------------------------------------------

@MainActor
public final class DropInTool: ShelfTool {
    public nonisolated static let devIDPrefix = "dev."

    public static func devToolID(forDraftID draftID: String) -> String {
        "\(devIDPrefix)\(draftID)"
    }

    public static func draftID(fromDevToolID toolID: String) -> String? {
        guard toolID.hasPrefix(devIDPrefix) else { return nil }
        let suffix = String(toolID.dropFirst(devIDPrefix.count))
        return suffix.isEmpty ? nil : suffix
    }

    public let definition: DropInManifest
    public let folderURL: URL
    public let graduatedToStore: Bool
    public let isDevelopment: Bool
    public let draftID: String?

    private let store: ShelfStore
    private static let extraSettingKeysStoreKey = "setting.__extraKeys"

    @Published public var fieldValues: [String: String] = [:]
    @Published public var settingValues: [String: String] = [:]
    @Published public var droppedFiles: [URL] = []
    @Published public var droppedText: String = ""
    @Published public var running = false
    @Published public var progress: Double?
    @Published public var statusText = ""
    @Published public var outputText = ""
    @Published public var resultFile: URL?
    @Published public var errorText = ""
    @Published public var webErrorText = ""
    @Published public var webHeight: CGFloat
    @Published public var webKeepsOpen = false
    @Published public var reloadToken = UUID()

    private var runTask: Task<Void, Never>?
    /// Identifies the current script run, so a cancelled run that finishes late can't overwrite the next one's state.
    private var currentRunID: UUID?
    private var activeWebTasks: [String: Task<Void, Never>] = [:]
    /// State of the tool's files when they were last loaded, and whether newer ones are waiting for work to finish.
    var loadedFingerprint: Int?
    var reloadPending = false
    /// True while replacing or reloading this tool would interrupt something.
    var isBusy: Bool { hasActiveWork || (webKeepsOpen && webScriptDispatcher != nil) }
    private weak var folderPicker: NSOpenPanel?
    fileprivate var webScriptDispatcher: ((String) -> Void)?

    var onInstallUpdate: (() async throws -> Void)?

    public override var installedFolder: URL? { isDevelopment ? nil : folderURL }

    public override func installUpdate() async {
        guard !installingUpdate, let onInstallUpdate else { return }
        guard !hasActiveWork else {
            updateFailed = true
            updateStatus = "Finish what's running first, then update."
            return
        }
        installingUpdate = true
        updateFailed = false
        updateStatus = "Updating…"
        defer { installingUpdate = false }
        do {
            try await onInstallUpdate()
            availableUpdate = nil
            updateStatus = ""
        } catch {
            updateFailed = true
            updateStatus = "Update failed: \(error.localizedDescription)"
        }
    }

    public init(
        definition: DropInManifest,
        folderURL: URL,
        graduatedToStore: Bool = false,
        isDevelopment: Bool = false,
        draftID: String? = nil
    ) {
        self.definition = definition
        self.folderURL = folderURL
        self.graduatedToStore = graduatedToStore
        self.isDevelopment = isDevelopment
        self.store = ShelfStore(toolID: definition.id)
        self.webHeight = Self.clampedWebHeight(CGFloat(definition.preferredHeight ?? 240))
        let resolvedDraftID = isDevelopment ? (draftID ?? definition.id) : nil
        self.draftID = resolvedDraftID
        let runtimeID = resolvedDraftID.map(Self.devToolID(forDraftID:)) ?? definition.id
        super.init(manifest: ShelfToolManifest(
            id: runtimeID,
            name: definition.name,
            tagline: definition.tagline,
            details: definition.details ?? definition.tagline,
            symbol: definition.symbol,
            category: definition.category ?? .community,
            accent: definition.accent ?? .purple,
            preferredSize: definition.preferredSize ?? .standard,
            inPicker: true,
            defaultEnabled: true,
            defaultPinned: true,
            isDropIn: true,
            isPersonal: isDevelopment ? false : (graduatedToStore ? false : (definition.personal ?? true)),
            isDevelopment: isDevelopment,
            version: definition.version
        ))
        for f in definition.fields ?? [] {
            fieldValues[f.id] = f.defaultValue ?? ""
        }
        loadPersistedSettings()
    }

    public static func clampedWebHeight(_ raw: CGFloat) -> CGFloat {
        min(max(raw.isFinite ? raw : 240, 120), 640)
    }

    private func loadPersistedSettings() {
        var loaded: [String: String] = [:]
        for s in definition.settings ?? [] {
            if let saved = store.string("setting.\(s.id)") {
                loaded[s.id] = saved
            } else {
                loaded[s.id] = s.defaultValue ?? ""
            }
        }
        if let rawKeys = store.string(Self.extraSettingKeysStoreKey),
           let data = rawKeys.data(using: .utf8),
           let extraKeys = try? JSONDecoder().decode([String].self, from: data) {
            for key in extraKeys where loaded[key] == nil {
                if let saved = store.string("setting.\(key)") {
                    loaded[key] = saved
                }
            }
        }
        settingValues = loaded
    }

    /// Updates a tool setting, persists it in `ShelfStore`, and notifies any live WebView immediately.
    public func setSetting(_ id: String, value: String) {
        let trimmedID = id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedID.isEmpty else { return }
        settingValues[trimmedID] = value
        store.set(value, for: "setting.\(trimmedID)")

        let declaredIDs = Set((definition.settings ?? []).map(\.id))
        if !declaredIDs.contains(trimmedID) {
            var extraKeys: [String] = []
            if let raw = store.string(Self.extraSettingKeysStoreKey),
               let data = raw.data(using: .utf8),
               let decoded = try? JSONDecoder().decode([String].self, from: data) {
                extraKeys = decoded
            }
            if !extraKeys.contains(trimmedID) {
                extraKeys.append(trimmedID)
                if let encoded = try? JSONEncoder().encode(extraKeys),
                   let str = String(data: encoded, encoding: .utf8) {
                    store.set(str, for: Self.extraSettingKeysStoreKey)
                }
            }
        }
        dispatchWebEvent(name: "slopshelf:settings", payload: settingValues)
    }

    private var pageCrashes: [Date] = []
    /// macOS runs the page in a program of its own. If that stops, the shelf is fine but the page would stay blank.
    func pageStopped() {
        shelfLog("\(id): its page stopped unexpectedly", category: "DropIn")
        pageCrashes = pageCrashes.filter { $0.timeIntervalSinceNow > -60 } + [Date()]
        let again = pageCrashes.count < 3
        if again { reloadWebView() } else { cancelAllWebProcesses() }
        webErrorText = again ? "\(manifest.name) stopped and was restarted." : "\(manifest.name) keeps stopping. The rest of your shelf isn't affected."
    }

    public func reloadWebView() {
        cancelAllWebProcesses()
        webErrorText = ""
        webKeepsOpen = false
        badge = nil
        menuBarTitle = nil
        host?.updateMenuBarSummary()
        reloadToken = UUID()
    }

    public override var permissionRequirements: [ShelfPermissionRequirement] {
        (definition.permissions ?? []).map { p in
            ShelfPermissionRequirement(
                kind: p.kind,
                reason: p.reason,
                withoutPermission: p.withoutPermission ?? "",
                optional: p.optional ?? false
            )
        }
    }

    public override func makeIconView(size: CGFloat) -> AnyView {
        let customIconURL = folderURL.appendingPathComponent("icon.svg")
        if FileManager.default.fileExists(atPath: customIconURL.path),
           let nsImg = NSImage(contentsOf: customIconURL) {
            return AnyView(
                Image(nsImage: nsImg)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: size, height: size)
                    .accessibilityHidden(true)
            )
        }
        return super.makeIconView(size: size)
    }

    public override func makeSettingsView() -> AnyView? {
        AnyView(DropInToolSettingsView(
            tool: self,
            onEditInSloppr: { [weak self] in
                guard let self else { return }
                if let draftID = self.draftID {
                    self.host?.openSlopprForDraft(draftID: draftID, showHandoff: true)
                } else {
                    self.host?.openSlopprToEdit(toolID: self.id)
                }
            },
            onRestoreSnapshot: { [weak self] snap in
                guard let self else { return }
                let running = self.hasActiveWork ? " It's still running, so it will be stopped first." : ""
                guard self.host?.confirmModalKeepingShelfOpen(
                    title: "Restore previous build?",
                    message: "Replace “\(self.manifest.name)” with the build from \(snap.displayDate) (v\(snap.version))? Your current build is saved first, so you can switch back.\(running)",
                    confirmTitle: "Restore Build",
                    cancelTitle: "Cancel"
                ) == true else { return }
                self.cancelAllWork()
                do {
                    try DropInToolHistory.restore(snapshot: snap, to: self.folderURL)
                    self.host?.reloadDropInTools()
                } catch {
                    self.host?.alertModalKeepingShelfOpen(title: "Couldn't restore build", message: error.localizedDescription)
                }
            },
            onReportIssue: { [weak self] in
                guard let self else { return }
                self.host?.showFeedback(
                    prefillTitle: "[\(self.manifest.name)] ",
                    prefillDetails: "",
                    toolID: self.id
                )
            },
            onOpenFolder: { [weak self] in
                guard let self else { return }
                NSWorkspace.shared.open(self.folderURL)
            }
        ))
    }

    public override var hasActiveWork: Bool { running || !activeWebTasks.isEmpty }
    public override var keepsOpen: Bool { webKeepsOpen || !droppedFiles.isEmpty || !droppedText.isEmpty }

    public override func opened(byHand: Bool) {
        if badge == .done || badge == .ready || badge == .failed { badge = nil }
        dispatchWebEvent(name: "slopshelf:lifecycle", payload: ["event": "opened", "byHand": byHand])
    }

    public override func closed() {
        dispatchWebEvent(name: "slopshelf:lifecycle", payload: ["event": "closed"])
        reloadWhenIdle()
    }

    /// Picks up file changes that arrived mid-run. The delay lets a page react to its helper finishing (e.g. start a follow-up step).
    private func reloadWhenIdle() {
        guard reloadPending else { return }
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard let self, self.reloadPending, !self.isBusy else { return }
            self.reloadPending = false
            self.host?.reloadDropInTools()
        }
    }

    public override func cancelAllWork() {
        runTask?.cancel()
        runTask = nil
        currentRunID = nil
        if running {
            running = false
            progress = nil
            statusText = "Cancelled"
        }
        cancelAllWebProcesses()
        webKeepsOpen = false
        badge = nil
        menuBarTitle = nil
        host?.updateMenuBarSummary()
        reloadWhenIdle()
    }

    private func cancelAllWebProcesses() {
        for task in activeWebTasks.values {
            task.cancel()
        }
        activeWebTasks.removeAll()
    }

    public func clearError() {
        errorText = ""
        if badge == .failed { badge = nil }
    }

    public func clearOutput() {
        outputText = ""
        if badge == .done { badge = nil }
    }

    public override func canHandle(_ input: ShelfInput) -> ShelfInputMatch {
        let accepts = Set(definition.accepts ?? [])
        switch input {
        case .files(let urls):
            guard accepts.contains("files"), !urls.isEmpty else { return .none }
            if let exts = definition.fileExtensions, !exts.isEmpty {
                let allowed = Set(exts.map { $0.lowercased() })
                if urls.allSatisfy({ allowed.contains($0.pathExtension.lowercased()) }) {
                    return .preferred(label: "Drop for \(manifest.name)")
                }
                return .none
            }
            return .fallback(label: "Drop for \(manifest.name)")
        case .webURL:
            return accepts.contains("urls") ? .fallback(label: "Send URL to \(manifest.name)") : .none
        case .text:
            return accepts.contains("text") ? .fallback(label: "Send text to \(manifest.name)") : .none
        }
    }

    public override func handle(_ input: ShelfInput) -> Bool {
        switch input {
        case .files(let urls):
            droppedFiles = urls
        case .webURL(let url):
            droppedText = url.absoluteString
        case .text(let s):
            droppedText = s
        }
        dispatchWebEvent(name: "slopshelf:input", payload: currentInputPayload())
        return true
    }

    /// Resolves a relative script/executable inside `folderURL`, strictly rejecting path traversal or external paths.
    public func resolveToolExecutable(relativePath: String) throws -> (executable: URL, prefixArgs: [String]) {
        let trimmed = relativePath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw ShelfError("Script path cannot be empty.")
        }
        guard !trimmed.hasPrefix("/"), !trimmed.hasPrefix("~") else {
            throw ShelfError("Script path must be relative to the tool folder.")
        }
        let rootPath = folderURL.standardizedFileURL.path
        let candidate = folderURL.appendingPathComponent(trimmed).standardizedFileURL
        guard candidate.path.hasPrefix(rootPath + "/") else {
            throw ShelfError("Script path escapes the tool folder.")
        }
        let fm = FileManager.default
        guard fm.fileExists(atPath: candidate.path) else {
            throw ShelfError("Script '\(trimmed)' not found in tool folder.")
        }
        if fm.isExecutableFile(atPath: candidate.path) {
            return (candidate, [])
        }
        switch candidate.pathExtension.lowercased() {
        case "py":
            return (URL(fileURLWithPath: "/usr/bin/env"), ["python3", candidate.path])
        case "sh", "zsh":
            return (URL(fileURLWithPath: "/bin/zsh"), [candidate.path])
        default:
            throw ShelfError("Script '\(trimmed)' is not executable (run chmod +x or use .py / .sh / .zsh).")
        }
    }

    /// Only a page loaded from the tool's own folder may use `window.slopShelf`.
    nonisolated static func acceptsBridgeMessage(isMainFrame: Bool, scheme: String) -> Bool {
        isMainFrame && scheme.lowercased() == "file"
    }

    nonisolated static func isToolPage(_ url: URL, in folder: URL) -> Bool {
        guard url.isFileURL else { return false }
        let root = folder.resolvingSymlinksInPath().standardizedFileURL.path
        return url.resolvingSymlinksInPath().standardizedFileURL.path.hasPrefix(root + "/")
    }

    public func currentInputPayload() -> [String: Any] {
        [
            "files": droppedFiles.map(\.path),
            "text": droppedText
        ]
    }

    public func toolEnvironment(extra: [String: String] = [:]) -> [String: String] {
        var env: [String: String] = [
            "SLOP_TOOL_DIR": folderURL.path,
            "SLOP_TOOL_ID": definition.id
        ]
        for (k, v) in settingValues {
            env["SLOP_SETTING_\(k.uppercased())"] = v
        }
        if let json = try? JSONSerialization.data(withJSONObject: settingValues),
           let str = String(data: json, encoding: .utf8) {
            env["SLOP_SETTINGS_JSON"] = str
        }
        for (k, v) in fieldValues {
            env["SLOP_FIELD_\(k.uppercased())"] = v
        }
        if let json = try? JSONSerialization.data(withJSONObject: currentInputPayload()),
           let str = String(data: json, encoding: .utf8) {
            env["SLOP_INPUT_JSON"] = str
        }
        for (k, v) in extra {
            env[k] = v
        }
        return env
    }

    public func pickFolder(prompt: String? = nil, message: String? = nil, initialPath: String? = nil, completion: @escaping @MainActor (String?) -> Void) {
        if let existing = folderPicker {
            existing.makeKeyAndOrderFront(nil)
            completion(nil)
            return
        }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = (prompt?.isEmpty == false) ? prompt! : "Choose"
        if let message, !message.isEmpty { panel.message = message }
        if let initialPath, !initialPath.isEmpty {
            let expanded = (initialPath as NSString).expandingTildeInPath
            if FileManager.default.fileExists(atPath: expanded) {
                panel.directoryURL = URL(fileURLWithPath: expanded, isDirectory: true)
            }
        }

        folderPicker = panel
        host?.setHold(true)
        if let n = host?.activePanelWindow, let screen = host?.activeHostScreen {
            panel.level = NSWindow.Level(rawValue: n.level.rawValue + 1)
            let f = screen.visibleFrame
            panel.setFrameOrigin(NSPoint(x: f.midX - panel.frame.width / 2, y: f.midY - panel.frame.height / 2))
        }
        NSApp.activate(ignoringOtherApps: true)
        panel.begin { [weak self] resp in
            Task { @MainActor in
                guard let self else { return }
                self.folderPicker = nil
                self.host?.releaseHold(for: 1.5)
                if resp == .OK, let url = panel.url {
                    completion(url.path)
                } else {
                    completion(nil)
                }
            }
        }
    }

    fileprivate func dispatchWebEvent(name: String, payload: Any) {
        guard definition.kind == "web", let dispatcher = webScriptDispatcher else { return }
        guard JSONSerialization.isValidJSONObject(payload),
              let data = try? JSONSerialization.data(withJSONObject: payload),
              let jsonStr = String(data: data, encoding: .utf8),
              let nameData = try? JSONEncoder().encode(name),
              let nameJSON = String(data: nameData, encoding: .utf8) else { return }
        let js = "window.dispatchEvent(new CustomEvent(\(nameJSON), { detail: \(jsonStr) }));"
        dispatcher(js)
    }

    fileprivate func resolveWebRequest(reqId: String, ok: Bool, payload: Any) {
        guard let dispatcher = webScriptDispatcher else { return }
        guard let idData = try? JSONEncoder().encode(reqId),
              let idJSON = String(data: idData, encoding: .utf8) else { return }
        let payloadJSON: String
        if payload is NSNull {
            payloadJSON = "null"
        } else if let b = payload as? Bool {
            payloadJSON = b ? "true" : "false"
        } else if let s = payload as? String,
                  let d = try? JSONEncoder().encode(s),
                  let j = String(data: d, encoding: .utf8) {
            payloadJSON = j
        } else if JSONSerialization.isValidJSONObject(payload),
                  let d = try? JSONSerialization.data(withJSONObject: payload),
                  let j = String(data: d, encoding: .utf8) {
            payloadJSON = j
        } else {
            payloadJSON = "null"
        }
        dispatcher("window.__slopResolve && window.__slopResolve(\(idJSON), \(ok ? "true" : "false"), \(payloadJSON));")
    }

    fileprivate func applyWebBadge(_ dict: [String: Any]?) {
        guard let dict, let type = dict["type"] as? String else {
            badge = nil
            return
        }
        switch type {
        case "recording":
            let text = (dict["text"] as? String ?? "REC").trimmingCharacters(in: .whitespacesAndNewlines)
            badge = .recording(String((text.isEmpty ? "REC" : text).prefix(24)))
        case "live":
            let text = (dict["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            badge = text.isEmpty ? nil : .live(String(text.prefix(24)))
        case "progress":
            if let v = dict["value"] as? Double {
                badge = .progress(min(max(v, 0), 1))
            } else {
                badge = .progress(nil)
            }
        case "ready": badge = .ready
        case "done": badge = .done
        case "failed": badge = .failed
        default: badge = nil
        }
    }

    private func existingFileURLs(from raw: Any?) -> [URL] {
        var paths: [String] = []
        if let s = raw as? String, !s.isEmpty {
            paths = [s]
        } else if let arr = raw as? [String] {
            paths = arr.filter { !$0.isEmpty }
        }
        let fm = FileManager.default
        return paths.compactMap { p in
            let expanded = (p as NSString).expandingTildeInPath
            let url = URL(fileURLWithPath: expanded).standardizedFileURL
            return fm.fileExists(atPath: url.path) ? url : nil
        }
    }

    public func pickFiles(
        multiple: Bool = false,
        extensions: [String] = [],
        prompt: String? = nil,
        message: String? = nil,
        initialPath: String? = nil,
        completion: @escaping @MainActor ([String]) -> Void
    ) {
        if let existing = folderPicker {
            existing.makeKeyAndOrderFront(nil)
            completion([])
            return
        }
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = multiple
        panel.prompt = (prompt?.isEmpty == false) ? prompt! : "Choose"
        if let message, !message.isEmpty { panel.message = message }
        let types = extensions.compactMap { UTType(filenameExtension: $0.trimmingCharacters(in: CharacterSet(charactersIn: "."))) }
        if !types.isEmpty { panel.allowedContentTypes = types }
        if let initialPath, !initialPath.isEmpty {
            let expanded = (initialPath as NSString).expandingTildeInPath
            if FileManager.default.fileExists(atPath: expanded) {
                panel.directoryURL = URL(fileURLWithPath: expanded, isDirectory: true)
            }
        }
        folderPicker = panel
        host?.setHold(true)
        if let n = host?.activePanelWindow, let screen = host?.activeHostScreen {
            panel.level = NSWindow.Level(rawValue: n.level.rawValue + 1)
            let f = screen.visibleFrame
            panel.setFrameOrigin(NSPoint(x: f.midX - panel.frame.width / 2, y: f.midY - panel.frame.height / 2))
        }
        NSApp.activate(ignoringOtherApps: true)
        panel.begin { [weak self] resp in
            Task { @MainActor in
                guard let self else { return }
                self.folderPicker = nil
                self.host?.releaseHold(for: 1.5)
                if resp == .OK {
                    completion(panel.urls.map(\.path))
                } else {
                    completion([])
                }
            }
        }
    }

    fileprivate func handleWebMessage(_ dict: [String: Any]) {
        guard let action = dict["action"] as? String else { return }
        let reqId = dict["reqId"] as? String

        switch action {
        case "copy":
            if let value = dict["value"] as? String {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(value, forType: .string)
            }
        case "copyFiles":
            let urls = existingFileURLs(from: dict["paths"])
            if !urls.isEmpty {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.writeObjects(urls as [NSURL])
            }
        case "readClipboard":
            guard let reqId else { return }
            let pb = NSPasteboard.general
            let text = pb.string(forType: .string) ?? ""
            let urls = (pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
            resolveWebRequest(reqId: reqId, ok: true, payload: [
                "text": text,
                "files": urls.map(\.path)
            ])
        case "openURL":
            if let value = dict["value"] as? String,
               let url = URL(string: value),
               ["http", "https"].contains(url.scheme?.lowercased()) {
                NSWorkspace.shared.open(url)
            }
        case "openFile":
            if let url = existingFileURLs(from: dict["path"]).first {
                NSWorkspace.shared.open(url)
            }
        case "shareFile":
            let urls = existingFileURLs(from: dict["paths"])
            if !urls.isEmpty, let win = host?.activePanelWindow, let contentView = win.contentView {
                host?.setHold(true)
                let picker = NSSharingServicePicker(items: urls)
                let anchor = NSRect(x: contentView.bounds.midX - 1, y: max(24, contentView.bounds.minY + 32), width: 2, height: 2)
                picker.show(relativeTo: anchor, of: contentView, preferredEdge: .minY)
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
                    self?.host?.releaseHold(for: 2.0)
                }
            }
        case "error":
            if let value = dict["value"] as? String {
                let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    webErrorText = String(trimmed.prefix(300))
                }
            }
        case "setBadge":
            applyWebBadge(dict["badge"] as? [String: Any])
        case "setMenuBarTitle":
            if let raw = dict["value"] as? String {
                let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                menuBarTitle = trimmed.isEmpty ? nil : String(trimmed.prefix(20))
            } else {
                menuBarTitle = nil
            }
            host?.updateMenuBarSummary()
        case "notify":
            let msg = (dict["message"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !msg.isEmpty {
                let badgeKind: ShelfBadge
                if let b = dict["badge"] as? [String: Any], let t = b["type"] as? String {
                    switch t {
                    case "recording": badgeKind = .recording(b["text"] as? String ?? msg)
                    case "failed": badgeKind = .failed
                    case "ready": badgeKind = .ready
                    case "live": badgeKind = .live(b["text"] as? String ?? msg)
                    default: badgeKind = .done
                    }
                } else {
                    badgeKind = .done
                }
                host?.notifyClosedShelf(toolID: id, badge: badgeKind, message: msg)
            }
        case "setKeepsOpen":
            webKeepsOpen = (dict["value"] as? Bool) ?? false
            if !webKeepsOpen { reloadWhenIdle() }
        case "hold":
            if (dict["value"] as? Bool) == true {
                host?.setHold(true)
            } else {
                host?.releaseHold(for: 1.5)
            }
        case "closeShelf":
            host?.closeShelfNow()
        case "openTool":
            if let targetID = dict["toolId"] as? String, !targetID.isEmpty {
                host?.openTool(id: targetID, byHand: true)
            }
        case "openSettings":
            host?.openToolSettings(id: id)
        case "sendToDroppr":
            let urls = existingFileURLs(from: dict["paths"])
            let open = (dict["open"] as? Bool) ?? false
            let ok = !urls.isEmpty && (host?.routeInput(.files(urls), toToolID: "dropzone", open: open) ?? false)
            if let reqId {
                resolveWebRequest(reqId: reqId, ok: true, payload: ["ok": ok, "count": ok ? urls.count : 0])
            }
        case "sendToTool":
            let targetID = dict["toolId"] as? String
            let open = (dict["open"] as? Bool) ?? true
            var routed = false
            let urls = existingFileURLs(from: dict["files"])
            if !urls.isEmpty {
                routed = host?.routeInput(.files(urls), toToolID: targetID, open: open) ?? false
            } else if let urlStr = dict["url"] as? String, let u = URL(string: urlStr) {
                routed = host?.routeInput(.webURL(u), toToolID: targetID, open: open) ?? false
            } else if let text = dict["text"] as? String, !text.isEmpty {
                routed = host?.routeInput(.text(text), toToolID: targetID, open: open) ?? false
            }
            if let reqId {
                resolveWebRequest(reqId: reqId, ok: true, payload: ["ok": routed])
            }
        case "playSound":
            let name = (dict["name"] as? String) ?? "pop"
            host?.playSound(name)
        case "haptic":
            let style = (dict["style"] as? String ?? "tap").lowercased()
            let pattern: NSHapticFeedbackManager.FeedbackPattern = {
                switch style {
                case "success", "level": return .levelChange
                case "warning", "alignment": return .alignment
                default: return .generic
                }
            }()
            NSHapticFeedbackManager.defaultPerformer.perform(pattern, performanceTime: .default)
        case "getPermissions":
            guard let reqId else { return }
            var map: [String: String] = [:]
            for req in permissionRequirements {
                let status = ShelfPermissions.status(for: req.kind)
                let val: String
                switch status {
                case .granted: val = "granted"
                case .userRefused: val = "userRefused"
                case .notGranted: val = "notGranted"
                }
                map[req.kind.rawValue] = val
            }
            resolveWebRequest(reqId: reqId, ok: true, payload: map)
        case "requestPermission":
            if let raw = dict["kind"] as? String, let kind = ShelfPermissionKind(rawValue: raw) {
                let prompted = ShelfPermissions.requestDirectPromptIfAvailable(for: kind) { _ in }
                if !prompted {
                    ShelfPermissions.openSystemSettings(for: kind)
                }
            }
        case "confirm":
            guard let reqId else { return }
            let title = (dict["title"] as? String) ?? manifest.name
            let message = (dict["message"] as? String) ?? ""
            let confirmTitle = (dict["confirmTitle"] as? String) ?? "OK"
            let cancelTitle = (dict["cancelTitle"] as? String) ?? "Cancel"
            // Closing the shelf would destroy the page that is waiting for this answer.
            let confirmed = host?.confirmModalKeepingShelfOpen(title: title, message: message, confirmTitle: confirmTitle, cancelTitle: cancelTitle) ?? false
            resolveWebRequest(reqId: reqId, ok: true, payload: confirmed)
        case "alert":
            let title = (dict["title"] as? String) ?? manifest.name
            let message = (dict["message"] as? String) ?? ""
            host?.alertModalKeepingShelfOpen(title: title, message: message)
        case "setHeight":
            if let h = dict["value"] as? Double {
                webHeight = Self.clampedWebHeight(CGFloat(h))
            } else if let h = dict["value"] as? Int {
                webHeight = Self.clampedWebHeight(CGFloat(h))
            }
        case "revealInFinder":
            if let raw = dict["path"] as? String, !raw.isEmpty {
                let expanded = (raw as NSString).expandingTildeInPath
                let url = URL(fileURLWithPath: expanded)
                if FileManager.default.fileExists(atPath: url.path) {
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                }
            }
        case "getSettings":
            if let reqId {
                resolveWebRequest(reqId: reqId, ok: true, payload: settingValues)
            }
        case "setSetting":
            if let key = dict["id"] as? String, let val = dict["value"] as? String {
                setSetting(key, value: val)
                if let reqId { resolveWebRequest(reqId: reqId, ok: true, payload: settingValues) }
            } else if let reqId {
                resolveWebRequest(reqId: reqId, ok: false, payload: "Missing id or value")
            }
        case "getInput":
            if let reqId {
                resolveWebRequest(reqId: reqId, ok: true, payload: currentInputPayload())
            }
        case "clearInput":
            droppedFiles = []
            droppedText = ""
            if let reqId { resolveWebRequest(reqId: reqId, ok: true, payload: currentInputPayload()) }
        case "pickFolder":
            guard let reqId else { return }
            pickFolder(
                prompt: dict["prompt"] as? String,
                message: dict["message"] as? String,
                initialPath: dict["initialPath"] as? String
            ) { [weak self] path in
                self?.resolveWebRequest(reqId: reqId, ok: true, payload: path ?? NSNull())
            }
        case "pickFiles":
            guard let reqId else { return }
            pickFiles(
                multiple: (dict["multiple"] as? Bool) ?? false,
                extensions: (dict["extensions"] as? [String]) ?? [],
                prompt: dict["prompt"] as? String,
                message: dict["message"] as? String,
                initialPath: dict["initialPath"] as? String
            ) { [weak self] paths in
                self?.resolveWebRequest(reqId: reqId, ok: true, payload: paths)
            }
        case "run":
            guard let reqId else { return }
            let script = dict["script"] as? String ?? ""
            let args = dict["args"] as? [String] ?? []
            let extraEnv = dict["env"] as? [String: String] ?? [:]
            runWebScript(reqId: reqId, script: script, args: args, extraEnv: extraEnv)
        case "spawn":
            guard let reqId else { return }
            let script = dict["script"] as? String ?? ""
            let args = dict["args"] as? [String] ?? []
            let extraEnv = dict["env"] as? [String: String] ?? [:]
            spawnWebScript(reqId: reqId, script: script, args: args, extraEnv: extraEnv)
        case "kill":
            if let runId = dict["runId"] as? String, let task = activeWebTasks.removeValue(forKey: runId) {
                task.cancel()
            }
        default:
            break
        }
    }

    private func runWebScript(reqId: String, script: String, args: [String], extraEnv: [String: String]) {
        do {
            let resolved = try resolveToolExecutable(relativePath: script)
            let env = toolEnvironment(extra: extraEnv)
            let workingDir = folderURL
            let category = "Tool:\(id)"
            let taskID = UUID().uuidString
            activeWebTasks[taskID] = Task { [weak self] in
                guard let self else { return }
                defer {
                    self.activeWebTasks.removeValue(forKey: taskID)
                    self.reloadWhenIdle()
                }
                let errBox = ThreadSafeLineBuffer()
                do {
                    let stdout = try await ProcessRunner.run(
                        resolved.executable,
                        resolved.prefixArgs + args,
                        extraEnv: env,
                        workingDirectory: workingDir,
                        logCategory: category,
                        onErrLine: { line in errBox.append(line) }
                    )
                    self.resolveWebRequest(reqId: reqId, ok: true, payload: [
                        "ok": true,
                        "code": 0,
                        "stdout": stdout,
                        "stderr": errBox.joined()
                    ])
                } catch is CancellationError {
                    self.resolveWebRequest(reqId: reqId, ok: false, payload: "Cancelled")
                } catch {
                    self.resolveWebRequest(reqId: reqId, ok: true, payload: [
                        "ok": false,
                        "code": 1,
                        "stdout": "",
                        "stderr": errBox.joined(),
                        "error": error.localizedDescription
                    ])
                }
            }
        } catch {
            resolveWebRequest(reqId: reqId, ok: false, payload: error.localizedDescription)
        }
    }

    private func spawnWebScript(reqId: String, script: String, args: [String], extraEnv: [String: String]) {
        do {
            let resolved = try resolveToolExecutable(relativePath: script)
            let runId = UUID().uuidString
            let env = toolEnvironment(extra: extraEnv)
            let workingDir = folderURL
            let category = "Tool:\(id)"

            let task = Task { [weak self] in
                guard let self else { return }
                defer { self.reloadWhenIdle() }
                do {
                    _ = try await ProcessRunner.run(
                        resolved.executable,
                        resolved.prefixArgs + args,
                        extraEnv: env,
                        workingDirectory: workingDir,
                        logCategory: category,
                        onErrLine: { [weak self] line in
                            Task { @MainActor [weak self] in
                                self?.dispatchWebEvent(name: "slopshelf:proc", payload: [
                                    "runId": runId,
                                    "event": "stderr",
                                    "line": line
                                ])
                            }
                        },
                        onLine: { [weak self] line in
                            Task { @MainActor [weak self] in
                                self?.dispatchWebEvent(name: "slopshelf:proc", payload: [
                                    "runId": runId,
                                    "event": "stdout",
                                    "line": line
                                ])
                            }
                        }
                    )
                    self.activeWebTasks.removeValue(forKey: runId)
                    self.dispatchWebEvent(name: "slopshelf:proc", payload: [
                        "runId": runId,
                        "event": "exit",
                        "code": 0
                    ])
                } catch is CancellationError {
                    self.activeWebTasks.removeValue(forKey: runId)
                    self.dispatchWebEvent(name: "slopshelf:proc", payload: [
                        "runId": runId,
                        "event": "exit",
                        "code": -1,
                        "cancelled": true
                    ])
                } catch {
                    self.activeWebTasks.removeValue(forKey: runId)
                    self.dispatchWebEvent(name: "slopshelf:proc", payload: [
                        "runId": runId,
                        "event": "exit",
                        "code": 1,
                        "error": error.localizedDescription
                    ])
                }
            }
            activeWebTasks[runId] = task
            resolveWebRequest(reqId: reqId, ok: true, payload: ["runId": runId])
        } catch {
            resolveWebRequest(reqId: reqId, ok: false, payload: error.localizedDescription)
        }
    }

    public func executeScript() {
        guard !running else { return }
        let entry = folderURL.appendingPathComponent(definition.entrypoint)
        guard FileManager.default.fileExists(atPath: entry.path) else {
            errorText = "Entrypoint '\(definition.entrypoint)' not found."
            return
        }

        running = true
        progress = nil
        statusText = "Running…"
        outputText = ""
        errorText = ""
        resultFile = nil
        badge = .progress(nil)

        let env = toolEnvironment()
        let runID = UUID()
        currentRunID = runID

        let exe: URL
        var args: [String] = []
        if let interp = definition.interpreter, !interp.isEmpty {
            exe = URL(fileURLWithPath: interp)
            args = (definition.interpreterArgs ?? []) + [entry.path]
        } else {
            exe = entry
        }
        args += droppedFiles.map(\.path)

        runTask = Task { [weak self] in
            guard let self else { return }
            defer { self.reloadWhenIdle() }
            var outputLines: [String] = []
            do {
                _ = try await ProcessRunner.run(
                    exe,
                    args,
                    extraEnv: env,
                    workingDirectory: folderURL,
                    logCategory: "Tool:\(id)",
                    onLine: { line in
                        Task { @MainActor in
                            guard self.currentRunID == runID else { return }
                            if line.hasPrefix("SLOP_PROGRESS ") {
                                let rest = line.dropFirst("SLOP_PROGRESS ".count)
                                let parts = rest.split(separator: " ", maxSplits: 1)
                                if let f = Double(parts.first ?? "") {
                                    self.progress = min(max(f, 0), 1)
                                    self.badge = .progress(self.progress)
                                }
                                if parts.count > 1 { self.statusText = String(parts[1]) }
                            } else if line.hasPrefix("SLOP_RESULT_FILE ") {
                                let p = String(line.dropFirst("SLOP_RESULT_FILE ".count)).trimmingCharacters(in: .whitespacesAndNewlines)
                                self.resultFile = URL(fileURLWithPath: p)
                            } else {
                                outputLines.append(line)
                                self.outputText = outputLines.suffix(12).joined(separator: "\n")
                            }
                        }
                    }
                )
                guard self.currentRunID == runID else { return }
                self.running = false
                self.progress = 1
                self.statusText = "Done"
                self.badge = self.host?.isToolVisible(self.id) == true ? nil : .done
                self.host?.notifyClosedShelf(toolID: self.id, badge: .done, message: "\(self.manifest.name) finished")
            } catch is CancellationError {
                // cancelAllWork() has already updated the state.
            } catch {
                guard self.currentRunID == runID else { return }
                self.running = false
                self.errorText = error.localizedDescription
                self.badge = self.host?.isToolVisible(self.id) == true ? nil : .failed
                self.host?.notifyClosedShelf(toolID: self.id, badge: .failed, message: "\(self.manifest.name) failed")
            }
        }
    }

    public override func makeView() -> AnyView {
        if definition.kind == "web" {
            let htmlURL = folderURL.appendingPathComponent(definition.entrypoint)
            return AnyView(DropInWebToolContainerView(tool: self, htmlURL: htmlURL, folderURL: folderURL))
        }
        return AnyView(DropInScriptToolView(tool: self))
    }
}

private final class ThreadSafeLineBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var lines: [String] = []

    func append(_ line: String) {
        lock.lock()
        lines.append(line)
        if lines.count > 400 { lines.removeFirst() }
        lock.unlock()
    }

    func joined() -> String {
        lock.lock()
        let out = lines.joined(separator: "\n")
        lock.unlock()
        return out
    }
}

// MARK: - Built-in Drop-in Views -------------------------------------------------

private struct DropInScriptToolView: View {
    @ObservedObject var tool: DropInTool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !tool.droppedFiles.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "doc.on.doc").foregroundColor(.secondary)
                    Text(tool.droppedFiles.count == 1 ? tool.droppedFiles[0].lastPathComponent : "\(tool.droppedFiles.count) files ready")
                        .font(.system(size: 12, weight: .medium))
                        .lineLimit(1)
                    Spacer()
                    Button { tool.droppedFiles = [] } label: {
                        Image(systemName: "xmark.circle.fill").foregroundColor(.secondary)
                    }.buttonStyle(.plain)
                }
                .padding(.horizontal, 12).frame(height: 30)
                .background(Capsule().fill(Color.white.opacity(0.08)))
            }

            ForEach(tool.definition.fields ?? []) { field in
                HStack(spacing: 8) {
                    Text(field.label).font(.system(size: 12, weight: .medium))
                    Spacer()
                    switch field.type {
                    case "toggle":
                        Toggle("", isOn: Binding(
                            get: { tool.fieldValues[field.id] == "true" },
                            set: { tool.fieldValues[field.id] = $0 ? "true" : "false" }
                        )).labelsHidden()
                    case "picker":
                        Picker(field.label, selection: Binding(
                            get: { tool.fieldValues[field.id] ?? field.options?.first ?? "" },
                            set: { tool.fieldValues[field.id] = $0 }
                        )) {
                            ForEach(field.options ?? [], id: \.self) { Text($0).tag($0) }
                        }
                        .labelsHidden()
                        .frame(maxWidth: 160)
                    default:
                        TextField(field.placeholder ?? "", text: Binding(
                            get: { tool.fieldValues[field.id] ?? "" },
                            set: { tool.fieldValues[field.id] = $0 }
                        ))
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                        .padding(.horizontal, 10).frame(width: 180, height: 26)
                        .background(Capsule().fill(Color.white.opacity(0.12)))
                    }
                }
            }

            if tool.running {
                VStack(alignment: .leading, spacing: 4) {
                    Text(tool.statusText).font(.system(size: 11.5, weight: .medium)).foregroundColor(.secondary)
                    if let f = tool.progress {
                        ProgressView(value: f).tint(.blue)
                    } else {
                        ProgressView().progressViewStyle(.linear)
                    }
                }
            }

            if !tool.outputText.isEmpty {
                HStack(alignment: .top, spacing: 8) {
                    Text(tool.outputText)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(.secondary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button { tool.clearOutput() } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundColor(.secondary)
                            .frame(width: 20, height: 20)
                            .background(Circle().fill(Color.white.opacity(0.08)))
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help("Dismiss output")
                    .accessibilityLabel("Dismiss output")
                }
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white.opacity(0.06)))
            }

            if !tool.errorText.isEmpty {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.circle.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(Color(red: 1, green: 0.45, blue: 0.42))
                        .padding(.top, 1.5)
                    Text(tool.errorText)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(Color(red: 1, green: 0.45, blue: 0.42))
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(tool.errorText, forType: .string)
                    } label: {
                        Image(systemName: "doc.on.doc")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundColor(.secondary)
                            .frame(width: 20, height: 20)
                            .background(Circle().fill(Color.white.opacity(0.08)))
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help("Copy error for your AI agent")
                    .accessibilityLabel("Copy error")
                    Button { tool.clearError() } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundColor(.secondary)
                            .frame(width: 20, height: 20)
                            .background(Circle().fill(Color.white.opacity(0.08)))
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help("Dismiss error")
                    .accessibilityLabel("Dismiss error")
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.red.opacity(0.14)))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color.red.opacity(0.26), lineWidth: 0.75))
            }

            HStack(spacing: 8) {
                if let file = tool.resultFile {
                    Button { NSWorkspace.shared.activateFileViewerSelecting([file]) } label: {
                        Label("Show in Finder", systemImage: "folder")
                            .font(.system(size: 12, weight: .medium))
                            .padding(.horizontal, 12).frame(height: 30)
                            .background(Capsule().fill(Color.white.opacity(0.14)))
                    }.buttonStyle(.plain)
                }
                Spacer()
                if tool.running {
                    Button { tool.cancelAllWork() } label: {
                        Text("Cancel")
                            .font(.system(size: 12, weight: .semibold)).foregroundColor(.white)
                            .padding(.horizontal, 14).frame(height: 30)
                            .background(Capsule().fill(Color.red.opacity(0.85)))
                    }.buttonStyle(.plain)
                } else {
                    Button { tool.executeScript() } label: {
                        Text(tool.definition.actionTitle ?? "Run")
                            .font(.system(size: 12, weight: .semibold)).foregroundColor(.white)
                            .padding(.horizontal, 16).frame(height: 30)
                            .background(Capsule().fill(Color.blue))
                    }.buttonStyle(.plain)
                }
            }
        }
        .padding(EdgeInsets(top: 8, leading: 18, bottom: 16, trailing: 18))
        .frame(width: tool.manifest.preferredSize.width)
    }
}

private struct DropInToolSettingsView: View {
    @ObservedObject var tool: DropInTool
    var onEditInSloppr: () -> Void
    var onRestoreSnapshot: (ToolSnapshot) -> Void
    var onReportIssue: () -> Void
    var onOpenFolder: () -> Void

    @State private var snapshots: [ToolSnapshot] = []

    var body: some View {
        let declaredSettings = tool.definition.settings ?? []
        VStack(alignment: .leading, spacing: 6) {
            if !declaredSettings.isEmpty {
                ForEach(declaredSettings) { field in
                    HStack(spacing: 8) {
                        Text(field.label)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(.white.opacity(0.92))
                        Spacer()
                        switch field.type {
                        case "toggle":
                            Toggle("", isOn: Binding(
                                get: { tool.settingValues[field.id] == "true" },
                                set: { tool.setSetting(field.id, value: $0 ? "true" : "false") }
                            ))
                            .toggleStyle(.switch)
                            .controlSize(.small)
                            .labelsHidden()
                        case "picker":
                            Picker(field.label, selection: Binding(
                                get: { tool.settingValues[field.id] ?? field.options?.first ?? "" },
                                set: { tool.setSetting(field.id, value: $0) }
                            )) {
                                ForEach(field.options ?? [], id: \.self) { Text($0).tag($0) }
                            }
                            .labelsHidden()
                            .controlSize(.small)
                            .frame(maxWidth: 170)
                        case "folder":
                            let rawPath = tool.settingValues[field.id] ?? field.defaultValue ?? ""
                            let displayPath = rawPath.isEmpty
                                ? (field.placeholder ?? "Choose…")
                                : (rawPath as NSString).abbreviatingWithTildeInPath
                            Button {
                                tool.pickFolder(prompt: "Select", message: field.label, initialPath: rawPath) { chosen in
                                    if let chosen { tool.setSetting(field.id, value: chosen) }
                                }
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "folder")
                                        .font(.system(size: 10.5, weight: .semibold))
                                    Text(displayPath)
                                        .font(.system(size: 11, weight: .medium))
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                }
                                .foregroundColor(.white.opacity(0.9))
                                .padding(.horizontal, 9)
                                .frame(maxWidth: 185, minHeight: 24, maxHeight: 24)
                                .background(Capsule().fill(Color.white.opacity(0.11)))
                            }
                            .buttonStyle(.plain)
                            .help(rawPath.isEmpty ? "Choose folder for \(field.label)" : rawPath)
                        default:
                            TextField(field.placeholder ?? "", text: Binding(
                                get: { tool.settingValues[field.id] ?? "" },
                                set: { tool.setSetting(field.id, value: $0) }
                            ))
                            .textFieldStyle(.plain)
                            .font(.system(size: 11.5))
                            .padding(.horizontal, 9)
                            .frame(width: 170, height: 24)
                            .background(Capsule().fill(Color.white.opacity(0.11)))
                        }
                    }
                }
                Divider().opacity(0.25).padding(.vertical, 2)
            }

            if tool.isUserMade {
                HStack(spacing: 8) {
                    Text(tool.isDevelopment ? "Continue Building in Sloppr" : "Edit / Fix Bug in Sloppr")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(.white.opacity(0.92))
                    Spacer()
                    Button(action: onEditInSloppr) {
                        Image(systemName: "wrench.and.screwdriver")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundColor(.purple)
                            .frame(width: 28, height: 24)
                            .background(Capsule().fill(Color.purple.opacity(0.22)))
                    }
                    .buttonStyle(.plain)
                    .help(tool.isDevelopment
                          ? "Describe a bug or change in Sloppr to copy a fix prompt"
                          : "Start an edit or bug-fix session in Sloppr (auto-saves a rollback snapshot)")
                }
            }

            if !tool.isDevelopment && !snapshots.isEmpty {
                HStack(spacing: 8) {
                    Text("Restore Previous Build")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(.white.opacity(0.92))
                    Spacer()
                    Menu {
                        ForEach(snapshots) { snap in
                            Button("\(snap.displayDate) (v\(snap.version))") {
                                onRestoreSnapshot(snap)
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "clock.arrow.circlepath")
                            Text("\(snapshots.count)")
                        }
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(.orange)
                        .padding(.horizontal, 8)
                        .frame(height: 24)
                        .background(Capsule().fill(Color.orange.opacity(0.20)))
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .help("Restore a snapshot saved before an earlier edit")
                }
            }

            if !tool.isDevelopment {
                HStack(spacing: 8) {
                    Text("Report Bug / Request Feature")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(.white.opacity(0.92))
                    Spacer()
                    Button(action: onReportIssue) {
                        Image(systemName: "exclamationmark.bubble")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundColor(.secondary)
                            .frame(width: 28, height: 24)
                            .background(Capsule().fill(Color.white.opacity(0.10)))
                    }
                    .buttonStyle(.plain)
                    .help("Report an issue or request a feature for \(tool.manifest.name)")
                }
            }

            HStack(spacing: 8) {
                Text(tool.isDevelopment ? "Open Draft Folder" : "Open Tool Folder")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(.white.opacity(0.92))
                Spacer()
                Button(action: onOpenFolder) {
                    Image(systemName: "folder")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(.secondary)
                        .frame(width: 28, height: 24)
                        .background(Capsule().fill(Color.white.opacity(0.10)))
                }
                .buttonStyle(.plain)
                .help("Reveal \(tool.manifest.name) in Finder")
            }
        }
        .onAppear {
            snapshots = DropInToolHistory.listSnapshots(toolID: tool.id)
        }
    }
}

private struct DropInWebToolContainerView: View {
    @ObservedObject var tool: DropInTool
    let htmlURL: URL
    let folderURL: URL
    @State private var copiedError = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            DropInWebToolView(
                tool: tool,
                htmlURL: htmlURL,
                folderURL: folderURL,
                height: tool.webHeight,
                reloadToken: tool.reloadToken
            )
            .frame(width: tool.manifest.preferredSize.width, height: tool.webHeight)

            if !tool.webErrorText.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 11))
                        .foregroundColor(.orange)
                    Text(tool.webErrorText)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundColor(Color(red: 1, green: 0.55, blue: 0.5))
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(tool.webErrorText, forType: .string)
                        copiedError = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copiedError = false }
                    } label: {
                        Text(copiedError ? "Copied" : "Copy Error")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 7).frame(height: 20)
                            .background(Capsule().fill(Color.orange.opacity(0.35)))
                    }
                    .buttonStyle(.plain)
                    .help("Copy JavaScript error to paste into your AI agent")
                }
                .padding(.horizontal, 12).padding(.bottom, 8)
            }
        }
    }
}

private struct DropInWebToolView: NSViewRepresentable {
    let tool: DropInTool
    let htmlURL: URL
    let folderURL: URL
    let height: CGFloat
    let reloadToken: UUID

    func makeCoordinator() -> Coordinator { Coordinator(tool: tool) }

    private static func accentHex(for accent: ShelfAccent) -> String {
        switch accent {
        case .blue: return "#0A84FF"
        case .red: return "#FF2440"
        case .green: return "#30D158"
        case .orange: return "#FF9F0A"
        case .purple: return "#BF5AF2"
        case .pink: return "#FF375F"
        case .teal: return "#64D2FF"
        case .indigo: return "#5E5CE6"
        case .monochrome: return "#FFFFFF"
        }
    }

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        let controller = WKUserContentController()
        let accentHex = Self.accentHex(for: tool.manifest.accent)
        let initialSettingsJSON: String = {
            if let data = try? JSONSerialization.data(withJSONObject: tool.settingValues),
               let str = String(data: data, encoding: .utf8) {
                return str
            }
            return "{}"
        }()
        let initialInputJSON: String = {
            if let data = try? JSONSerialization.data(withJSONObject: tool.currentInputPayload()),
               let str = String(data: data, encoding: .utf8) {
                return str
            }
            return "{\"files\":[],\"text\":\"\"}"
        }()
        let themeJS = """
        (function() {
            const style = document.createElement('style');
            style.textContent = `:root {
                --shelf-bg: transparent;
                --shelf-card: rgba(255,255,255,0.07);
                --shelf-surface: rgba(255,255,255,0.10);
                --shelf-surface-hover: rgba(255,255,255,0.16);
                --shelf-border: rgba(255,255,255,0.14);
                --shelf-accent: \(accentHex);
                --shelf-blue: #0A84FF;
                --shelf-green: #30D158;
                --shelf-orange: #FF9F0A;
                --shelf-red: #FF736B;
                --shelf-text: #FFFFFF;
                --shelf-muted: rgba(255,255,255,0.62);
                --shelf-radius: 12px;
                --shelf-radius-card: 14px;
                color-scheme: dark;
                font-family: -apple-system, BlinkMacSystemFont, sans-serif;
            }
            * { box-sizing: border-box; }
            body { margin: 0; background: transparent; color: var(--shelf-text); -webkit-font-smoothing: antialiased; user-select: none; }
            input, textarea { user-select: text; }`;
            document.documentElement.appendChild(style);

            const pending = new Map();
            let seq = 1;
            const pageId = Math.random().toString(36).slice(2);
            window.__slopResolve = function(reqId, ok, payload) {
                const entry = pending.get(reqId);
                if (!entry) return;
                pending.delete(reqId);
                if (ok) entry.resolve(payload);
                else entry.reject(new Error(typeof payload === 'string' ? payload : 'Bridge error'));
            };
            const post = (payload) => {
                try { window.webkit.messageHandlers.slopShelf.postMessage(payload); } catch (_) {}
            };
            const request = (action, params) => new Promise((resolve, reject) => {
                const reqId = pageId + '-' + (seq++);
                pending.set(reqId, { resolve, reject });
                post(Object.assign({ action, reqId }, params || {}));
            });

            const bridge = {
                version: 2,
                capabilities: [
                    'recordingBadge', 'menuBarTitle', 'sendToDroppr', 'sendToTool',
                    'openTool', 'openSettings', 'closeShelf', 'hold', 'lifecycle',
                    'copyFiles', 'readClipboard', 'openFile', 'shareFile', 'pickFiles',
                    'playSound', 'haptic', 'permissions', 'confirm', 'alert'
                ],
                settings: \(initialSettingsJSON),
                input: \(initialInputJSON),
                copy: (text) => post({ action: 'copy', value: String(text) }),
                copyFiles: (paths) => post({ action: 'copyFiles', paths: Array.isArray(paths) ? paths.map(String) : [String(paths)] }),
                readClipboard: () => request('readClipboard'),
                openURL: (url) => post({ action: 'openURL', value: String(url) }),
                openFile: (path) => post({ action: 'openFile', path: String(path) }),
                shareFile: (paths) => post({ action: 'shareFile', paths: Array.isArray(paths) ? paths.map(String) : [String(paths)] }),
                notify: (message, badge) => post({ action: 'notify', message: String(message), badge: badge || null }),
                setBadge: (badge) => post({ action: 'setBadge', badge: badge || null }),
                setMenuBarTitle: (text) => post({ action: 'setMenuBarTitle', value: text == null ? '' : String(text) }),
                setKeepsOpen: (val) => post({ action: 'setKeepsOpen', value: Boolean(val) }),
                hold: (val) => post({ action: 'hold', value: Boolean(val) }),
                closeShelf: () => post({ action: 'closeShelf' }),
                setHeight: (px) => post({ action: 'setHeight', value: Number(px) }),
                revealInFinder: (path) => post({ action: 'revealInFinder', path: String(path) }),
                openTool: (toolId) => post({ action: 'openTool', toolId: String(toolId) }),
                openSettings: () => post({ action: 'openSettings' }),
                sendToDroppr: (paths, opts) => request('sendToDroppr', Object.assign({ paths: Array.isArray(paths) ? paths.map(String) : [String(paths)] }, opts || {})),
                sendToTool: (toolId, payload) => request('sendToTool', Object.assign({ toolId: toolId ? String(toolId) : null }, payload || {})),
                playSound: (name) => post({ action: 'playSound', name: String(name || 'pop') }),
                haptic: (style) => post({ action: 'haptic', style: String(style || 'tap') }),
                getPermissions: () => request('getPermissions'),
                requestPermission: (kind) => post({ action: 'requestPermission', kind: String(kind) }),
                confirm: (opts) => request('confirm', opts || {}),
                alert: (opts) => post(Object.assign({ action: 'alert' }, opts || {})),
                getSettings: () => request('getSettings').then((s) => { bridge.settings = s || {}; return bridge.settings; }),
                setSetting: (id, value) => request('setSetting', { id: String(id), value: String(value) }).then((s) => { bridge.settings = s || {}; return bridge.settings; }),
                getInput: () => request('getInput').then((inp) => { bridge.input = inp || { files: [], text: '' }; return bridge.input; }),
                clearInput: () => request('clearInput').then((inp) => { bridge.input = inp || { files: [], text: '' }; return bridge.input; }),
                pickFolder: (opts) => request('pickFolder', opts || {}),
                pickFiles: (opts) => request('pickFiles', opts || {}),
                run: (script, args, env) => request('run', { script: String(script), args: Array.isArray(args) ? args.map(String) : [], env: env || {} }),
                spawn: (script, args, env) => request('spawn', { script: String(script), args: Array.isArray(args) ? args.map(String) : [], env: env || {} }),
                kill: (runId) => post({ action: 'kill', runId: String(runId) })
            };
            window.addEventListener('slopshelf:settings', (e) => { if (e && e.detail) bridge.settings = e.detail; });
            window.addEventListener('slopshelf:input', (e) => { if (e && e.detail) bridge.input = e.detail; });
            window.slopShelf = bridge;

            window.addEventListener('error', (e) => {
                post({ action: 'error', value: (e.message || 'Script error') + (e.lineno ? ' (line ' + e.lineno + ')' : '') });
            });
            window.addEventListener('unhandledrejection', (e) => {
                post({ action: 'error', value: 'Unhandled promise: ' + String(e.reason || 'unknown') });
            });
            const origErr = console.error;
            console.error = function(...args) {
                try { post({ action: 'error', value: args.map(String).join(' ') }); } catch (_) {}
                if (origErr) origErr.apply(console, args);
            };
        })();
        """
        controller.addUserScript(WKUserScript(source: themeJS, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        controller.add(context.coordinator, name: "slopShelf")
        config.userContentController = controller

        let wv = WKWebView(frame: NSRect(x: 0, y: 0, width: tool.manifest.preferredSize.width, height: height), configuration: config)
        wv.setValue(false, forKey: "drawsBackground")
        wv.navigationDelegate = context.coordinator
        context.coordinator.webView = wv
        context.coordinator.lastReloadToken = reloadToken
        tool.webScriptDispatcher = { [weak wv] js in
            wv?.evaluateJavaScript(js, completionHandler: nil)
        }
        wv.loadFileURL(htmlURL, allowingReadAccessTo: folderURL)
        return wv
    }

    func updateNSView(_ nsView: WKWebView, context: Context) {
        context.coordinator.webView = nsView
        tool.webScriptDispatcher = { [weak nsView] js in
            nsView?.evaluateJavaScript(js, completionHandler: nil)
        }
        if context.coordinator.lastReloadToken != reloadToken {
            context.coordinator.lastReloadToken = reloadToken
            nsView.loadFileURL(htmlURL, allowingReadAccessTo: folderURL)
        }
    }

    static func dismantleNSView(_ nsView: WKWebView, coordinator: Coordinator) {
        nsView.navigationDelegate = nil
        nsView.configuration.userContentController.removeScriptMessageHandler(forName: "slopShelf")
        coordinator.tool?.webScriptDispatcher = nil
    }

    final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { tool?.pageStopped() }

        weak var tool: DropInTool?
        weak var webView: WKWebView?
        var lastReloadToken: UUID?

        init(tool: DropInTool) {
            self.tool = tool
        }

        /// The bridge can run helpers and read the clipboard, so the tool's page can't be replaced by a website.
        /// Links open in the browser; embedded frames may still load websites, but never get the bridge.
        func webView(
            _ webView: WKWebView,
            decidePolicyFor action: WKNavigationAction,
            decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
        ) {
            guard let url = action.request.url else { return decisionHandler(.cancel) }
            if let target = action.targetFrame, !target.isMainFrame { return decisionHandler(.allow) }
            if let folder = tool?.folderURL, DropInTool.isToolPage(url, in: folder) { return decisionHandler(.allow) }
            decisionHandler(.cancel)
            if action.navigationType == .linkActivated, action.sourceFrame.isMainFrame,
               ["http", "https"].contains(url.scheme?.lowercased() ?? "") {
                NSWorkspace.shared.open(url)
            }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            Task { @MainActor [weak self] in
                guard let tool = self?.tool else { return }
                tool.dispatchWebEvent(name: "slopshelf:settings", payload: tool.settingValues)
                tool.dispatchWebEvent(name: "slopshelf:input", payload: tool.currentInputPayload())
            }
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard DropInTool.acceptsBridgeMessage(
                isMainFrame: message.frameInfo.isMainFrame,
                scheme: message.frameInfo.securityOrigin.protocol
            ), let dict = message.body as? [String: Any] else { return }
            Task { @MainActor [weak self] in
                self?.tool?.handleWebMessage(dict)
            }
        }
    }
}
