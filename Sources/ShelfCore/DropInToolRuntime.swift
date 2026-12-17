import AppKit
import Foundation
import SwiftUI
import WebKit

// MARK: - Drop-in Tool Manifest (`tool.json`) ------------------------------------

public struct DropInField: Codable, Identifiable, Sendable, Equatable {
    public let id: String
    public let label: String
    public let type: String          // "text" | "toggle" | "picker"
    public let placeholder: String?
    public let options: [String]?
    public let defaultValue: String?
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
    public let kind: String          // "script" | "web"
    public let entrypoint: String
    public let interpreter: String?
    public let interpreterArgs: [String]?
    public let accepts: [String]?    // ["files", "urls", "text"]
    public let fileExtensions: [String]?
    public let fields: [DropInField]?
    public let actionTitle: String?
    public let preferredHeight: Double?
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
    /// Any tool whose `id` is in `storeIDs` graduates out of `My Slop` (`isPersonal = false`) while remaining in Slop Store / Your Slop Shelf.
    public func loadInstalledTools(storeIDs: Set<String> = []) -> [DropInTool] {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(
            at: ShelfPaths.dropInTools,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }

        var loaded: [DropInTool] = []
        let decoder = JSONDecoder()
        for dir in entries.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            let manifestURL = dir.appendingPathComponent("tool.json")
            guard let data = try? Data(contentsOf: manifestURL),
                  let manifest = try? decoder.decode(DropInManifest.self, from: data) else {
                continue
            }
            let graduatedToStore = storeIDs.contains(manifest.id)
            loaded.append(DropInTool(definition: manifest, folderURL: dir, graduatedToStore: graduatedToStore))
        }
        return loaded
    }

    /// Loads usable Sloppr drafts currently toggled ON for "Test in shelf".
    /// Reuses existing `DropInTool` instances whose manifest hasn't changed (triggering live WebView hot-reload) to avoid UI flicker.
    public func loadDevDraftTools(
        testingDraftIDs: [String],
        existingTools: [ShelfTool] = [],
        draftsRoot: URL? = nil
    ) -> [DropInTool] {
        let fm = FileManager.default
        let root = draftsRoot ?? ShelfPaths.draftTools
        let decoder = JSONDecoder()
        let existingDevByID: [String: DropInTool] = Dictionary(
            uniqueKeysWithValues: existingTools
                .compactMap { $0 as? DropInTool }
                .filter(\.isDevelopment)
                .map { ($0.id, $0) }
        )

        var loaded: [DropInTool] = []
        for draftID in testingDraftIDs {
            let dir = root.appendingPathComponent(draftID, isDirectory: true)
            let manifestURL = dir.appendingPathComponent("tool.json")
            guard let data = try? Data(contentsOf: manifestURL),
                  let manifest = try? decoder.decode(DropInManifest.self, from: data) else {
                continue
            }
            let entryURL = dir.appendingPathComponent(manifest.entrypoint)
            guard fm.fileExists(atPath: entryURL.path) else { continue }

            let runtimeID = DropInTool.devToolID(forDraftID: draftID)
            if let existing = existingDevByID[runtimeID],
               existing.definition == manifest,
               existing.folderURL.standardizedFileURL == dir.standardizedFileURL {
                existing.reloadWebView()
                loaded.append(existing)
            } else {
                loaded.append(DropInTool(
                    definition: manifest,
                    folderURL: dir,
                    graduatedToStore: false,
                    isDevelopment: true,
                    draftID: draftID
                ))
            }
        }
        return loaded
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

        try fm.createDirectory(at: ShelfPaths.dropInTools, withIntermediateDirectories: true)
        let dst = ShelfPaths.dropInTools.appendingPathComponent(manifest.id, isDirectory: true)
        try DependencyManager.replaceAtomically(destination: dst, with: toolRoot)
        var cached = Set(UserDefaults.standard.stringArray(forKey: Self.cachedStoreIDsKey) ?? [])
        cached.insert(manifest.id)
        cached.insert(entry.id)
        UserDefaults.standard.set(Array(cached), forKey: Self.cachedStoreIDsKey)
        shelfLog("Installed drop-in tool '\(manifest.name)' (\(manifest.version))", category: "DropIn")
        onToolsChanged()
    }

    public func uninstall(id: String) {
        let dir = ShelfPaths.dropInTools.appendingPathComponent(id, isDirectory: true)
        try? FileManager.default.removeItem(at: dir)
        shelfLog("Uninstalled drop-in tool '\(id)'", category: "DropIn")
        onToolsChanged()
    }
}

// MARK: - Runtime Drop-In Tool ---------------------------------------------------

@MainActor
public final class DropInTool: ShelfTool {
    public static let devIDPrefix = "dev."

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

    @Published public var fieldValues: [String: String] = [:]
    @Published public var droppedFiles: [URL] = []
    @Published public var droppedText: String = ""
    @Published public var running = false
    @Published public var progress: Double?
    @Published public var statusText = ""
    @Published public var outputText = ""
    @Published public var resultFile: URL?
    @Published public var errorText = ""
    @Published public var webErrorText = ""
    @Published public var reloadToken = UUID()

    private var runTask: Task<Void, Never>?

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
    }

    public func reloadWebView() {
        webErrorText = ""
        reloadToken = UUID()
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
                do {
                    try DropInToolHistory.restore(snapshot: snap, to: self.folderURL)
                    self.host?.reloadDropInTools()
                } catch {
                    self.host?.alertModal(title: "Couldn't restore build", message: error.localizedDescription)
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

    public override var hasActiveWork: Bool { running }
    public override var keepsOpen: Bool { !droppedFiles.isEmpty || !droppedText.isEmpty }

    public override func opened(byHand: Bool) {
        if badge == .done { badge = nil }
    }

    public override func cancelAllWork() {
        runTask?.cancel()
        runTask = nil
        running = false
        badge = nil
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
            return true
        case .webURL(let url):
            droppedText = url.absoluteString
            return true
        case .text(let s):
            droppedText = s
            return true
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

        var env: [String: String] = [:]
        for (k, v) in fieldValues {
            env["SLOP_FIELD_\(k.uppercased())"] = v
        }
        let payload: [String: Any] = [
            "files": droppedFiles.map(\.path),
            "text": droppedText
        ]
        if let json = try? JSONSerialization.data(withJSONObject: payload),
           let str = String(data: json, encoding: .utf8) {
            env["SLOP_INPUT_JSON"] = str
        }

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
                self.running = false
                self.progress = 1
                self.statusText = "Done"
                self.badge = .done
                self.host?.notifyClosedShelf(toolID: self.id, badge: .done, message: "\(self.manifest.name) finished")
            } catch is CancellationError {
                self.running = false
                self.statusText = "Cancelled"
                self.badge = nil
            } catch {
                self.running = false
                self.errorText = error.localizedDescription
                self.badge = .failed
                self.host?.notifyClosedShelf(toolID: self.id, badge: .failed, message: "\(self.manifest.name) failed")
            }
        }
    }

    public override func makeView() -> AnyView {
        if definition.kind == "web" {
            let htmlURL = folderURL.appendingPathComponent(definition.entrypoint)
            let h = CGFloat(definition.preferredHeight ?? 240)
            return AnyView(DropInWebToolContainerView(tool: self, htmlURL: htmlURL, folderURL: folderURL, height: h))
        }
        return AnyView(DropInScriptToolView(tool: self))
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
        VStack(alignment: .leading, spacing: 6) {
            if tool.isUserMade {
                HStack(spacing: 8) {
                    Text(tool.isDevelopment ? "Continue Building in Sloppr" : "Edit / Fix Bug in Sloppr")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(.white.opacity(0.92))
                    Spacer()
                    Button(action: onEditInSloppr) {
                        Image(systemName: "wrench.and.screwdriver")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundColor(tool.isDevelopment ? .orange : .purple)
                            .frame(width: 28, height: 24)
                            .background(Capsule().fill((tool.isDevelopment ? Color.orange : Color.purple).opacity(0.22)))
                    }
                    .buttonStyle(.plain)
                    .help(tool.isDevelopment
                          ? "Open this draft in Sloppr to copy its handoff prompt or publish it"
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
    let height: CGFloat
    @State private var copiedError = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            DropInWebToolView(
                htmlURL: htmlURL,
                folderURL: folderURL,
                height: height,
                reloadToken: tool.reloadToken,
                onWebError: { msg in
                    tool.webErrorText = msg
                }
            )
            .frame(width: tool.manifest.preferredSize.width, height: height)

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
    let htmlURL: URL
    let folderURL: URL
    let height: CGFloat
    let reloadToken: UUID
    let onWebError: @MainActor (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onWebError: onWebError) }

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        let controller = WKUserContentController()
        let themeJS = """
        (function() {
            const style = document.createElement('style');
            style.textContent = `:root {
                --shelf-bg: transparent;
                --shelf-surface: rgba(255,255,255,0.10);
                --shelf-border: rgba(255,255,255,0.14);
                --shelf-accent: #0A84FF;
                --shelf-text: #FFFFFF;
                --shelf-muted: rgba(255,255,255,0.62);
                --shelf-radius: 12px;
                color-scheme: dark;
                font-family: -apple-system, BlinkMacSystemFont, sans-serif;
            }
            body { margin: 0; background: transparent; color: var(--shelf-text); }`;
            document.documentElement.appendChild(style);
            const post = (payload) => {
                try { window.webkit.messageHandlers.slopShelf.postMessage(payload); } catch (_) {}
            };
            window.slopShelf = {
                copy: (text) => post({ action: 'copy', value: String(text) }),
                openURL: (url) => post({ action: 'openURL', value: String(url) })
            };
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

        let wv = WKWebView(frame: NSRect(x: 0, y: 0, width: ShelfSizeClass.standard.width, height: height), configuration: config)
        wv.setValue(false, forKey: "drawsBackground")
        context.coordinator.lastReloadToken = reloadToken
        wv.loadFileURL(htmlURL, allowingReadAccessTo: folderURL)
        return wv
    }

    func updateNSView(_ nsView: WKWebView, context: Context) {
        if context.coordinator.lastReloadToken != reloadToken {
            context.coordinator.lastReloadToken = reloadToken
            nsView.loadFileURL(htmlURL, allowingReadAccessTo: folderURL)
        }
    }

    final class Coordinator: NSObject, WKScriptMessageHandler {
        let onWebError: @MainActor (String) -> Void
        var lastReloadToken: UUID?

        init(onWebError: @escaping @MainActor (String) -> Void) {
            self.onWebError = onWebError
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let dict = message.body as? [String: Any],
                  let action = dict["action"] as? String,
                  let value = dict["value"] as? String else { return }
            switch action {
            case "copy":
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(value, forType: .string)
            case "openURL":
                if let url = URL(string: value), ["http", "https"].contains(url.scheme?.lowercased()) {
                    NSWorkspace.shared.open(url)
                }
            case "error":
                let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    Task { @MainActor in onWebError(String(trimmed.prefix(300))) }
                }
            default:
                break
            }
        }
    }
}
