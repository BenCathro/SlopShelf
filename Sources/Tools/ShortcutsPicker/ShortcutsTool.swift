import AppKit
import Foundation
import ShelfCore
import ShelfUI
import SwiftUI

// MARK: - Shortcuts Model --------------------------------------------------------

public struct ShortcutEntry: Identifiable, Equatable, Sendable {
    public var id: String { name }
    public let name: String
}

@MainActor
public final class ShortcutsModel: ObservableObject {
    private let pinnedKey = "tool.shortcuts.pinnedNames"

    @Published public var allShortcuts: [ShortcutEntry] = []
    @Published public var folders: [String] = []
    @Published public var selectedFolder: String? = nil   // nil = All, "__pinned__" = Pinned
    @Published public var folderShortcuts: [ShortcutEntry] = []
    @Published public var searchText = ""
    @Published public var pinnedNames: [String] = []

    @Published public var loadingList = false
    @Published public var runningName: String? = nil
    @Published public var stagedFiles: [URL] = []
    @Published public var stagedText: String = ""
    @Published public var lastOutput = ""
    @Published public var lastError = ""
    @Published public var lastRanName = ""

    /// Cached filtered list so SwiftUI doesn't re-filter/sort on unrelated renders.
    @Published public private(set) var visibleShortcuts: [ShortcutEntry] = []

    public init() {
        pinnedNames = UserDefaults.standard.stringArray(forKey: pinnedKey) ?? []
    }

    public func isPinned(_ name: String) -> Bool {
        pinnedNames.contains(name)
    }

    public func togglePinned(_ name: String) {
        if let idx = pinnedNames.firstIndex(of: name) {
            pinnedNames.remove(at: idx)
        } else {
            pinnedNames.insert(name, at: 0)
        }
        UserDefaults.standard.set(pinnedNames, forKey: pinnedKey)
        recomputeVisible()
    }

    public func recomputeVisible() {
        let base: [ShortcutEntry]
        if selectedFolder == "__pinned__" {
            let set = Set(allShortcuts.map(\.name))
            base = pinnedNames.filter { set.contains($0) }.map { ShortcutEntry(name: $0) }
        } else if selectedFolder != nil {
            base = folderShortcuts
        } else {
            // Pinned shortcuts float to the top when viewing All
            let pinnedSet = Set(pinnedNames)
            let pinned = pinnedNames.compactMap { n in allShortcuts.first(where: { $0.name == n }) }
            let rest = allShortcuts.filter { !pinnedSet.contains($0.name) }
            base = pinned + rest
        }

        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if q.isEmpty {
            visibleShortcuts = base
        } else {
            visibleShortcuts = base.filter { $0.name.lowercased().contains(q) }
        }
    }

    public var hasStagedInput: Bool {
        !stagedFiles.isEmpty || !stagedText.isEmpty
    }

    public func clearInput() {
        stagedFiles = []
        stagedText = ""
    }
}

// MARK: - Shortcuts CLI Service --------------------------------------------------

public enum ShortcutsCLI {
    private static let exe: URL = {
        #if DEBUG
        // Tests use a stand-in, so they never run the user's own shortcuts
        if let path = ProcessInfo.processInfo.environment["SLOPSHELF_SHORTCUTS_CLI"] { return URL(fileURLWithPath: path) }
        #endif
        return URL(fileURLWithPath: "/usr/bin/shortcuts")
    }()

    public static func parseLines(_ output: String) -> [String] {
        output
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    public static func listAll() async throws -> [String] {
        let out = try await ProcessRunner.run(exe, ["list"], logCategory: "Shortcuts")
        return parseLines(out)
    }

    public static func listFolders() async throws -> [String] {
        let out = try await ProcessRunner.run(exe, ["list", "--folders"], logCategory: "Shortcuts")
        return parseLines(out)
    }

    public static func listInFolder(_ folder: String) async throws -> [String] {
        let out = try await ProcessRunner.run(exe, ["list", "-f", folder], logCategory: "Shortcuts")
        return parseLines(out)
    }

    /// Runs a shortcut via `/usr/bin/shortcuts run`, passing files via `-i` (not stdin!) and capturing text output cleanly.
    public static func run(name: String, files: [URL], text: String, tempFolder: URL = FileManager.default.temporaryDirectory) async throws -> String {
        var args = ["run", name]
        var tempInputFile: URL?
        defer {
            if let f = tempInputFile { try? FileManager.default.removeItem(at: f) }
        }

        if !files.isEmpty {
            for f in files {
                args += ["-i", f.path]
            }
        } else if !text.isEmpty {
            let tmp = tempFolder
                .appendingPathComponent("slopshelf-shortcut-in-\(UUID().uuidString).txt")
            try text.write(to: tmp, atomically: true, encoding: .utf8)
            tempInputFile = tmp
            args += ["-i", tmp.path]
        }

        let tempOut = tempFolder
            .appendingPathComponent("slopshelf-shortcut-out-\(UUID().uuidString).txt")
        defer { try? FileManager.default.removeItem(at: tempOut) }
        args += ["-o", tempOut.path, "--output-type", "public.plain-text"]

        let stdout = try await ProcessRunner.run(exe, args, logCategory: "Shortcuts")
        if let fileOut = try? String(contentsOf: tempOut, encoding: .utf8),
           !fileOut.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return fileOut.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return stdout.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Opens a shortcut in the Shortcuts editor.
    public static func openInEditor(name: String) {
        Task {
            _ = try? await ProcessRunner.run(exe, ["view", name], logCategory: "Shortcuts")
        }
    }

    /// Launches a shortcut via URL scheme — ideal for interactive shortcuts with GUI prompts that hang headless CLI execution.
    public static func runViaURLScheme(name: String, text: String = "") {
        var comps = URLComponents(string: "shortcuts://run-shortcut")
        var items = [URLQueryItem(name: "name", value: name)]
        if !text.isEmpty {
            items.append(URLQueryItem(name: "input", value: "text"))
            items.append(URLQueryItem(name: "text", value: text))
        }
        comps?.queryItems = items
        if let url = comps?.url {
            NSWorkspace.shared.open(url)
        }
    }
}

// MARK: - Apple Shortcuts ShelfTool ----------------------------------------------

@MainActor
public final class ShortcutsPickerTool: ShelfTool {
    public let model = ShortcutsModel()

    /// Where input and output wait while a shortcut runs.
    var tempFolder = FileManager.default.temporaryDirectory
    private var refreshTask: Task<Void, Never>?
    private var runTask: Task<Void, Never>?
    /// Identifies the current run, so a cancelled one that finishes late can't reset the next.
    private var currentRunID: UUID?
    private var lastLoadedAt = Date.distantPast

    public static let toolManifest = ShelfToolManifest(
        id: "shortcuts",
        name: "Shortcuttr",
        tagline: "Search, pin, and run Apple Shortcuts with file or text input",
        details: "Search and filter Apple Shortcuts by folder, pin favorites to the top and menu bar, drop files or text directly as shortcut input, copy text outputs, cancel hung runs, or launch interactive shortcuts in the Shortcuts app.",
        symbol: "square.stack.3d.up.fill",
        category: .automation,
        accent: .indigo,
        preferredSize: .standard,
        inPicker: true,
        defaultEnabled: false,
        defaultPinned: true
    )

    public init() {
        super.init(manifest: Self.toolManifest)
    }

    public override func makeView() -> AnyView {
        AnyView(ShortcutsView(
            model: model,
            onRefresh: { [weak self] in self?.refreshList(force: true) },
            onSelectFolder: { [weak self] folder in self?.selectFolder(folder) },
            onRun: { [weak self] name in self?.runShortcut(name: name) },
            onRunInteractive: { [weak self] name in
                ShortcutsCLI.runViaURLScheme(name: name, text: self?.model.stagedText ?? "")
            },
            onCancel: { [weak self] in self?.cancelAllWork() },
            onEdit: { name in ShortcutsCLI.openInEditor(name: name) },
            onDismissOutput: { [weak self] in self?.clearOutput() },
            onDismissError: { [weak self] in self?.clearError() },
            onReportError: { [weak self] err in
                self?.host?.showFeedback(prefillTitle: "Shortcuttr error", prefillDetails: err)
            }
        ))
    }

    public override func makeSettingsView() -> AnyView? {
        let onRefresh: () -> Void = { [weak self] in self?.refreshList(force: true) }
        return AnyView(VStack(alignment: .leading, spacing: 6) {
            ShelfSettingsRow("Refresh Shortcuts List") {
                ShelfSymbolButton(symbol: "arrow.clockwise", tooltip: "Refresh shortcuts list", action: onRefresh)
            }
            ShelfSettingsRow("Open Shortcuts App") {
                ShelfSymbolButton(symbol: "arrow.up.forward.app", tooltip: "Open Shortcuts app") {
                    NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Shortcuts.app"))
                }
            }
        })
    }

    public override var hasActiveWork: Bool { model.runningName != nil }
    public override var keepsOpen: Bool { model.hasStagedInput || !model.searchText.isEmpty }

    public override func cancelAllWork() {
        runTask?.cancel()
        runTask = nil
        currentRunID = nil
        model.runningName = nil
        badge = nil
        menuBarTitle = nil
    }

    public func clearOutput() {
        model.lastOutput = ""
        if badge == .done { badge = nil }
    }

    public func clearError() {
        model.lastError = ""
        if badge == .failed { badge = nil }
    }

    public override func opened(byHand: Bool) {
        if badge == .done || badge == .ready || badge == .failed { badge = nil }
        if model.allShortcuts.isEmpty || Date().timeIntervalSince(lastLoadedAt) > 60 {
            refreshList(force: false)
        }
    }

    public override func canHandle(_ input: ShelfInput) -> ShelfInputMatch { Self.match(input) }
    public static func match(_ input: ShelfInput) -> ShelfInputMatch {
        switch input {
        case .files(let urls) where !urls.isEmpty:
            return .fallback(label: "Pass \(urls.count) file(s) to a Shortcut")
        case .text(let s) where !s.isEmpty:
            return .fallback(label: "Pass text to a Shortcut")
        default:
            return .none
        }
    }

    public override func handle(_ input: ShelfInput) -> Bool {
        switch input {
        case .files(let urls):
            model.stagedFiles = urls
            model.stagedText = ""
            return true
        case .text(let s):
            model.stagedText = s
            model.stagedFiles = []
            return true
        case .webURL(let u):
            model.stagedText = u.absoluteString
            model.stagedFiles = []
            return true
        }
    }

    public override func menuBarItems() -> [NSMenuItem] {
        let pinned = model.pinnedNames.prefix(5)
        guard !pinned.isEmpty else { return [] }
        return pinned.map { name in
            let item = NSMenuItem(title: "Run Shortcut: \(name)", action: #selector(menuRunShortcut(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = name
            return item
        }
    }

    @objc private func menuRunShortcut(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String else { return }
        runShortcut(name: name)
    }

    private static let listError = "Couldn't list shortcuts"

    func refreshList(force: Bool) {
        if !force && model.loadingList { return }
        refreshTask?.cancel()
        model.loadingList = true
        // Opening the tool refreshes too, which mustn't take away news of a shortcut that failed
        if force || model.lastError.hasPrefix(Self.listError) { model.lastError = "" }

        refreshTask = Task { [weak self] in
            guard let self else { return }
            defer { self.model.loadingList = false }
            do {
                async let names = ShortcutsCLI.listAll()
                async let folders = ShortcutsCLI.listFolders()
                let (allNames, allFolders) = try await (names, folders)
                guard !Task.isCancelled else { return }
                self.model.allShortcuts = allNames.map { ShortcutEntry(name: $0) }
                self.model.folders = allFolders
                self.lastLoadedAt = Date()
                if let folder = self.model.selectedFolder, folder != "__pinned__", !allFolders.contains(folder) { self.model.selectedFolder = nil }
                if let folder = self.model.selectedFolder, folder != "__pinned__" {
                    await self.loadFolder(folder)
                }
                self.model.recomputeVisible()
            } catch is CancellationError {
                return
            } catch {
                self.model.lastError = "\(Self.listError): \(error.localizedDescription)"
            }
        }
    }

    func selectFolder(_ folder: String?) {
        model.selectedFolder = folder
        if let folder, folder != "__pinned__" {
            Task { [weak self] in
                await self?.loadFolder(folder)
                self?.model.recomputeVisible()
            }
        } else {
            model.recomputeVisible()
        }
    }

    private func loadFolder(_ folder: String) async {
        do {
            let names = try await ShortcutsCLI.listInFolder(folder)
            model.folderShortcuts = names.map { ShortcutEntry(name: $0) }
        } catch {
            model.folderShortcuts = []
        }
    }

    /// Called just before a shortcut starts.
    var willRun: () -> Void = {}

    func runShortcut(name: String) {
        runTask?.cancel()
        let runID = UUID()
        currentRunID = runID
        model.runningName = name
        model.lastRanName = name
        model.lastError = ""
        model.lastOutput = ""
        badge = .progress(nil)
        menuBarTitle = name

        let files = model.stagedFiles
        let text = model.stagedText
        willRun()

        runTask = Task { [weak self] in
            guard let self else { return }
            do {
                let output = try await ShortcutsCLI.run(name: name, files: files, text: text, tempFolder: self.tempFolder)
                guard !Task.isCancelled else { return }
                self.model.runningName = nil
                self.model.lastOutput = output
                self.model.clearInput()
                self.badge = self.host?.isToolVisible(self.id) == true ? nil : .done
                self.menuBarTitle = nil
                self.host?.notifyClosedShelf(toolID: self.id, badge: .done, message: "Ran \(name)")
            } catch is CancellationError {
                // Either cancelAllWork() has reset the state, or a newer run now owns it.
            } catch {
                guard self.currentRunID == runID else { return }
                self.model.runningName = nil
                self.model.lastError = "“\(name)” failed: \(error.localizedDescription)"
                self.badge = self.host?.isToolVisible(self.id) == true ? nil : .failed
                self.menuBarTitle = nil
                self.host?.notifyClosedShelf(toolID: self.id, badge: .failed, message: "Shortcut failed: \(name)")
            }
        }
    }
}
