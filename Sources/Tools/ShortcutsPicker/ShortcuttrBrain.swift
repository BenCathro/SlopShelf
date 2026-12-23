import AppKit
import BrainBridge
import Combine
import Foundation
import ShelfCore
import SlopKit

/// Shortcuttr running outside the shelf.
public final class ShortcuttrBrain: ToolBrain {
    /// Kept between sleeps, so waking shows the list at once instead of loading it again.
    private struct Remembered: Codable, Equatable {
        var all: [String] = [], folders: [String] = [], inFolder: [String] = []
        var folder: String?
        /// Still set at the next start only if the brain was stopped part-way.
        var running: String?
    }

    public let tool = ShortcutsPickerTool()
    public let host = BrainHost()
    public var model: AnyPublisher<Void, Never> { tool.model.objectWillChange.eraseToAnyPublisher() }
    @Saved("list") private var remembered = Remembered()
    @Live private var copied = false
    private var m: ShortcutsModel { tool.model }

    public init() {}

    public func started() {
        startTool()
        makeTempFolder()
        m.allShortcuts = remembered.all.map(ShortcutEntry.init)
        m.folders = remembered.folders
        m.folderShortcuts = remembered.inFolder.map(ShortcutEntry.init)
        m.selectedFolder = remembered.folder
        if let name = remembered.running { m.lastError = "“\(name)” was stopped before it finished." }
        m.recomputeVisible()
        // Written down first, so a crash straight after it starts is still reported
        tool.willRun = { [weak self] in
            self?.changed()
            self?.saveNow()
        }
    }
    /// One folder for each brain. Any whose brain has gone were left by a crash.
    private func makeTempFolder() {
        let fm = FileManager.default, prefix = "slopshelf-shortcuttr-"
        for old in (try? fm.contentsOfDirectory(at: fm.temporaryDirectory, includingPropertiesForKeys: nil)) ?? [] where old.lastPathComponent.hasPrefix(prefix) {
            if let pid = Int32(old.lastPathComponent.dropFirst(prefix.count)), kill(pid, 0) != 0 { try? fm.removeItem(at: old) }
        }
        tool.tempFolder = fm.temporaryDirectory.appendingPathComponent("\(prefix)\(getpid())")
        try? fm.createDirectory(at: tool.tempFolder, withIntermediateDirectories: true)
    }
    public func changed() {
        let now = Remembered(all: m.allShortcuts.map(\.name), folders: m.folders, inFolder: m.folderShortcuts.map(\.name),
                             folder: m.selectedFolder, running: m.runningName)
        if now != remembered { remembered = now }
    }
    public func stopping() {
        stopTool()
        remembered.running = nil
        try? FileManager.default.removeItem(at: tool.tempFolder)
    }
    public var hasSomethingToKeep: Bool { !m.lastOutput.isEmpty || !m.lastError.isEmpty || m.loadingList }

    // MARK: Screen

    public var accepts: Set<SlopInput> { [.files, .text] }

    public var body: [UI] {
        Row {
            SearchBox("Search Apple Shortcuts…", m.searchText) { self.search($0) }
            IconButton("arrow.clockwise", "Refresh shortcuts list") { self.tool.refreshList(force: true) }.size(28)
        }
        Strip {
            Pills(folderPills, selected: m.selectedFolder ?? "") { self.tool.selectFolder($0.isEmpty ? nil : $0) }
        }
        if m.hasStagedInput {
            Card {
                Row {
                    Symbol(m.stagedFiles.isEmpty ? "text.quote" : "doc.on.doc").size(11.5).tint(.blue)
                    Text(stagedText).size(11.5).lines(1)
                    Spacer()
                    IconButton("xmark.circle.fill", "Clear staged input") { self.m.clearInput() }.plain()
                }
            }.compact().tint(.blue)
        }
        if let name = m.runningName {
            Card {
                Row {
                    Progress(nil)
                    Text("Running “\(name)”…").size(12).lines(1)
                    Spacer()
                    Button("Run Interactive") {
                        self.tool.cancelAllWork()
                        self.interactive(name)
                    }.plain().help("Open in Shortcuts app if this shortcut waits for a dialog prompt")
                    IconButton("xmark.circle.fill", "Cancel running shortcut") { self.tool.cancelAllWork() }.plain().size(14).tint(.red)
                }
            }.compact()
        }
        if !m.lastOutput.isEmpty {
            Banner(m.lastOutput, tone: .success, onDismiss: { self.tool.clearOutput() }) {
                IconButton(copied ? "checkmark" : "doc.on.doc", "Copy output") { self.copyOutput() }.plain().tint(copied ? .green : nil)
            }.mono().lines(3)
        }
        if !m.lastError.isEmpty {
            Banner(m.lastError, tone: .error, onDismiss: { self.tool.clearError() })
                .onReport { self.feedback("Shortcuttr error", self.m.lastError) }
        }
        if m.loadingList && m.allShortcuts.isEmpty {
            Row { Progress(nil); Text("Loading Apple Shortcuts…").size(12).tint(.grey) }
        } else if m.visibleShortcuts.isEmpty {
            Text(m.searchText.isEmpty ? "No shortcuts in this view." : "No shortcuts match “\(m.searchText)”.").size(12).tint(.grey)
        } else {
            Grid(minWidth: 180, spacing: 7) {
                ForEach(m.visibleShortcuts.prefix(24), key: \.name) { self.tile($0.name) }
            }
            if m.visibleShortcuts.count > 24 {
                Text("Showing 24 of \(m.visibleShortcuts.count) — type to filter or pin favorites").style(.caption).size(10.5)
            }
        }
    }

    @UIBuilder private func tile(_ name: String) -> [UI] {
        let pinned = m.isPinned(name), running = m.runningName == name
        Card {
            Row(spacing: 7) {
                Row(spacing: 7) {
                    if running { Progress(nil).width(24) } else { Symbol("play.fill").size(10).tint(.indigo).boxed() }
                    Text(name).size(12).lines(1).fill()
                }.onTap { self.tool.runShortcut(name: name) }
                IconButton(pinned ? "star.fill" : "star", pinned ? "Unpin shortcut" : "Pin to top") { self.m.togglePinned(name) }
                    .plain().size(10.5).tint(pinned ? .yellow : .grey)
            }
        }
        .compact().tint(running ? .indigo : nil)
        .menu {
            Button("Run (Headless CLI)") { self.tool.runShortcut(name: name) }
            Button("Run in Shortcuts App (Interactive)") { self.interactive(name) }
            Divider()
            Button(pinned ? "Unpin" : "Pin to Top") { self.m.togglePinned(name) }
            Button("Edit in Shortcuts") { ShortcutsCLI.openInEditor(name: name) }
        }
    }

    private var folderPills: [(id: String, name: String, symbol: String?)] {
        [("", "All", nil)] + (m.pinnedNames.isEmpty ? [] : [("__pinned__", "Pinned", "star.fill")]) + m.folders.map { ($0, $0, nil) }
    }
    private var stagedText: String {
        if m.stagedFiles.isEmpty { return "Input text: \(m.stagedText)" }
        return m.stagedFiles.count == 1 ? "Input: \(m.stagedFiles[0].lastPathComponent)" : "Input: \(m.stagedFiles.count) files"
    }

    public var settings: [UI] {
        SettingRow("Refresh Shortcuts List") { IconButton("arrow.clockwise", "Refresh shortcuts list") { self.tool.refreshList(force: true) } }
        SettingRow("Open Shortcuts App") { IconButton("arrow.up.forward.app", "Open Shortcuts app") { self.open("/System/Applications/Shortcuts.app") } }
    }
    public var menuBar: [UI] {
        ForEach(m.pinnedNames.prefix(5), key: { $0 }) { name in Button("Run Shortcut: \(name)") { self.tool.runShortcut(name: name) } }
    }

    // MARK: Actions

    private func search(_ text: String) {
        m.searchText = text
        m.recomputeVisible()
    }
    private func interactive(_ name: String) { ShortcutsCLI.runViaURLScheme(name: name, text: m.stagedText) }
    private func copyOutput() {
        copy(m.lastOutput)
        copied = true
        Task {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            copied = false
        }
    }
}
