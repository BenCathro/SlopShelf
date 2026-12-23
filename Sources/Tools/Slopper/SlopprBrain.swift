import AppKit
import Foundation
import ShelfBrains
import ShelfCore
import SlopKit

/// Sloppr running outside the shelf. It takes the first request, hands it to your coding agent and shows the tool being built.
/// The rest of the conversation, including the list of things to test, happens with the agent.
public final class SlopprBrain: SlopTool {
    public static let manifest = ShelfToolManifest(
        id: "slopper", name: "Sloppr",
        tagline: "Have your coding agent build a tool, and watch it appear",
        details: "Describe a tool and Sloppr hands the request to your coding agent. Carry on the chat there while the tool appears here. Keep it when you're happy.",
        symbol: "wand.and.stars", category: .automation, accent: .purple, preferredSize: .standard,
        inPicker: true, defaultEnabled: false, defaultPinned: true
    )
    /// The other built-in tools, so an agent can say when one already does the job.
    public static var builtIn: [ShelfToolManifest] = []

    struct Project: Codable, Equatable {
        var id: String, name: String
        /// For a change to a tool you already have: the copy to go back to.
        var undoID: String?
        /// A web or script tool, made before tools were written in Swift. It is tried on the shelf rather than here.
        var older: Bool?
        var isNew: Bool { undoID == nil }
        /// Shown as a tool of its own beside Sloppr, with its own bar of buttons.
        var isDraft: Bool { isNew && older != true }
    }
    /// A tool or draft deleted here. It can be restored for as long as it's in the Bin.
    struct Deleted: Codable, Equatable {
        enum Place: String, Codable { case bin, emptied, restored }
        var key = UUID(), name: String, symbol: String, date = Date()
        var from: String, bin: String, isDraft: Bool, place = Place.bin
    }
    private struct Mine { let id: String, name: String, symbol: String, tagline: String }

    @Saved("idea") private var idea = ""
    @Saved("change") private var change = ""
    /// The tool whose change is being described, before anything has been handed over.
    @Saved("asking") private var asking: String? = nil
    @Saved("current") private var current: Project? = nil
    /// Tools being changed, and which saved copy each can go back to.
    @Saved("changes") private var changes: [String: String] = [:]
    @Saved("agent") private var agentID: String? = ShelfStore(toolID: "slopper").string("selectedDesktopApp")
    /// Newest first.
    @Saved("deleted") private var deleted: [Deleted] = []
    @Live private var showsLog = false
    /// macOS wouldn't let us look in the Bin or take something out of it.
    @Live private var binBlocked = false
    @Live private var agents: [DetectedDesktopAgent] = []
    @Live private var projects: [Project] = []
    @Live private var mine: [Mine] = []
    /// Tools you've taken off the shelf. They stay here until you delete them.
    @Live private var offShelf: Set<String> = []
    @Live private var note = ""
    @Live private var problem = ""
    @Live private var working = false

    private let drafts = ShelfPaths.draftTools
    private let toolsRoot = ShelfPaths.dropInTools
    private let dataRoot = ShelfPaths.support.appendingPathComponent("ToolData", isDirectory: true)
    private static let anyAgent = "any", anyAgentName = "Another Agent"

    public init() {}

    public func started() { refresh() }
    public func opened() { refresh() }
    public var staysOpen: Bool { !idea.isEmpty || !change.isEmpty }

    /// `nil` means the request is copied, for an agent Sloppr can't open.
    private var agent: DetectedDesktopAgent? {
        agentID == Self.anyAgent ? nil : agents.first { $0.id == agentID } ?? agents.first
    }

    // MARK: Screen

    public var body: [UI] {
        if !problem.isEmpty { Banner(problem, tone: .error, onDismiss: { self.problem = "" }).key("problem") }
        if !note.isEmpty { Banner(note, onDismiss: { self.note = "" }).key("note") }
        if let p = current { building(p) }
        else if let id = asking, let tool = mine.first(where: { $0.id == id }) { describeChange(tool) }
        else { home }
    }

    @UIBuilder private var home: [UI] {
        TextBox("What should your tool do?", idea, onSubmit: { self.start() }) { self.idea = $0 }.lines(4).key("idea")
        handOverRow(enabled: !Self.blank(idea)) { self.start() }.key("hand over")
        if agents.isEmpty {
            Card {
                Text("No coding agent found").bold()
                Text("Sloppr needs an agent app that can work with files on this Mac. These guides help you set one up.").style(.caption).aligned(.leading)
                Row { guideButtons; Spacer(); IconButton("arrow.clockwise", "Look for agents again") { self.refresh() } }
            }
        }
        if !projects.isEmpty {
            heading("In progress")
            ForEach(projects, key: { "project-\($0.id)" }) { p in
                self.row(p.name, symbol: p.isNew ? "hammer.fill" : "slider.horizontal.3", button: "Open") { self.show(p) }
            }
        }
        if mine.isEmpty, projects.isEmpty, BrainBuilder.example != nil {
            row("See what a tool can do", symbol: "frying.pan.fill", button: "Try the Example") { self.tryExample() }.key("example")
        }
        let settled = mine.filter { t in !projects.contains { $0.id == t.id } }
        if !settled.isEmpty {
            heading("Your tools")
            ForEach(settled, key: { "mine-\($0.id)" }) { t in
                Card {
                    Row {
                        Symbol(t.symbol).size(13).tint(.purple).width(20)
                        Text(t.name).bold().lines(1)
                        if self.offShelf.contains(t.id) { Text("Not on your shelf").style(.caption).lines(1) }
                        Spacer()
                        if self.offShelf.contains(t.id) { IconButton("tray.and.arrow.down", "Put \(t.name) on your shelf") { self.toolsChanged(open: t.id) } }
                        IconButton("trash", "Delete \(t.name)") { self.delete(t) }.disabled(self.working)
                        Button("Change") { self.requested(t.id) }
                    }
                }.compact()
            }
        }
        deletedTools
    }

    // MARK: Deleted tools

    private static let logDate: DateFormatter = {
        let f = DateFormatter()
        (f.dateStyle, f.timeStyle, f.doesRelativeDateFormatting) = (.medium, .short, true)
        return f
    }()

    @UIBuilder private var deletedTools: [UI] {
        let inBin = deleted.filter { $0.place == .bin }
        if !inBin.isEmpty {
            heading("Recently deleted")
            if binBlocked {
                Permission(ShelfPermissionKind.fullDiskAccess.rawValue, why: "Sloppr needs Full Disk Access to take tools back out of your Bin. You can also drag them out yourself.",
                           optional: true, tone: .info, retry: "Check Bin", onRetry: { self.refresh() }, onDismiss: { self.binBlocked = false })
            }
            if inBin.count > 3 { ScrollList(height: 150) { ForEach(inBin, key: \.key.uuidString) { self.inBinRow($0) } } }
            else { ForEach(inBin, key: \.key.uuidString) { self.inBinRow($0) } }
        }
        if !deleted.isEmpty {
            Row(spacing: 6) {
                Row(spacing: 6) {
                    Symbol("list.bullet.rectangle").size(11).tint(.grey)
                    Text("Deletion Log").size(11.5).bold()
                    Text("(\(deleted.count))").style(.caption).size(10.5)
                    Symbol(showsLog ? "chevron.down" : "chevron.right").size(9.5).tint(.grey)
                }.onTap { self.showsLog.toggle() }.help(showsLog ? "Hide the deletion log" : "Show every tool deleted here, and when").key("log title")
                Spacer()
                if showsLog {
                    Button("Clear") { self.deleted.removeAll { $0.place != .bin } }.plain().size(10.5)
                        .disabled(inBin.count == deleted.count).help("Clear everything that's no longer in the Bin")
                }
            }.key("log")
            if showsLog {
                if deleted.count > 4 { ScrollList(height: 165) { ForEach(deleted, key: \.key.uuidString) { self.logRow($0) } } }
                else { ForEach(deleted, key: { "log-\($0.key)" }) { self.logRow($0) } }
            }
        }
    }
    private func inBinRow(_ d: Deleted) -> UI {
        Card {
            Row {
                Symbol(d.symbol).size(13).tint(.grey).width(20)
                Text(d.name).bold().lines(1)
                Spacer()
                Button("Restore", symbol: "arrow.uturn.backward") { self.restore(d) }.disabled(working).help("Take \(d.name) back out of the Bin")
            }
        }.compact()
    }
    private func logRow(_ d: Deleted) -> UI {
        Card {
            Row {
                Column(spacing: 1.5, align: .leading) {
                    Text(d.name).size(11.5).bold().lines(1)
                    Text("\(d.isDraft ? "Draft discarded" : "Deleted") \(Self.logDate.string(from: d.date))").style(.caption).size(10).lines(1)
                }
                Spacer()
                switch d.place {
                case .bin: Tag("In Bin").tint(.orange)
                case .emptied: Tag("Emptied").tint(.grey)
                case .restored: Tag("Restored").tint(.green)
                }
            }
        }.compact()
    }

    private func delete(folder: URL, name: String, symbol: String, isDraft: Bool) throws {
        let place = try bin(folder)
        deleted.insert(Deleted(name: name, symbol: symbol, from: folder.path, bin: place.path, isDraft: isDraft), at: 0)
        deleted = Array(deleted.prefix(100))
        saveNow()
    }
    private enum Found { case yes, no, blocked }
    private func look(_ path: String) -> Found {
        var info = stat()
        if lstat(path, &info) == 0 { return .yes }
        return errno == ENOENT || errno == ENOTDIR ? .no : .blocked
    }
    /// The Bin can be emptied, or something put back from it, without Sloppr knowing.
    private func checkBin() {
        binBlocked = false
        for i in deleted.indices where deleted[i].place == .bin {
            switch look(deleted[i].bin) {
            case .yes: break
            case .blocked: binBlocked = true
            case .no: deleted[i].place = look(deleted[i].from) == .yes ? .restored : .emptied
            }
        }
    }
    private func restore(_ d: Deleted) {
        note = ""
        guard !working, let i = deleted.firstIndex(where: { $0.key == d.key }) else { return }
        attempt {
            let from = URL(fileURLWithPath: d.from)
            guard look(d.from) == .no else { throw ShelfError("There's already a tool in “\(d.name)”'s old place, so it was left in the Bin.") }
            do {
                try FileManager.default.createDirectory(at: from.deletingLastPathComponent(), withIntermediateDirectories: true)
                try FileManager.default.moveItem(at: URL(fileURLWithPath: d.bin), to: from)
            } catch {
                refresh()
                if deleted[i].place == .emptied { throw ShelfError("“\(d.name)” is no longer in the Bin.") }
                binBlocked = [NSFileReadNoPermissionError, NSFileWriteNoPermissionError].contains((error as NSError).code)
                throw binBlocked ? ShelfError("macOS wouldn't let Sloppr take “\(d.name)” out of the Bin.") : error
            }
            deleted[i].place = .restored
            saveNow()
            refresh()
            note = "Restored “\(d.name)”. It's back under \(d.isDraft ? "In progress" : "Your tools")."
            toolsChanged(open: nil)
        }
    }

    @UIBuilder private func describeChange(_ tool: Mine) -> [UI] {
        Row {
            IconButton("chevron.left", "Back") { self.asking = nil }
            Text("Change \(tool.name)").style(.title).size(13).lines(1)
            Spacer()
        }
        TextBox("What should change?", change, onSubmit: { self.startChange(tool.id) }) { self.change = $0 }.lines(4).key("change")
        handOverRow(enabled: !Self.blank(change)) { self.startChange(tool.id) }
    }

    @UIBuilder private func building(_ p: Project) -> [UI] {
        Row {
            IconButton("chevron.left", "Back") { self.select(nil) }
            Text(p.name).style(.title).size(13).lines(1)
            Spacer()
            IconButton("folder", "Show its folder") { self.open(self.folder(of: p).path) }
        }
        Divider()
        let ready = !p.isNew || SlopperEngine.loadDraft(at: folder(of: p))?.isReadyToTest == true
        Row {
            Text(!ready ? "Waiting for your agent's first version." : p.isNew ? "This is a web tool, so you try it on the shelf." : "Try the new version on your shelf.").style(.caption)
            Spacer()
            Button("Show on Shelf", symbol: "play.fill") { p.isNew ? self.testDraft(p.id, true) : self.toolsChanged(open: p.id) }.disabled(!ready)
        }
        Divider()
        Text("Carry on the chat in \(agent?.kind.displayName ?? "your agent"). The tool updates each time it saves.").style(.caption)
        Row {
            if let agent {
                Button("Open \(agent.kind.displayName)", symbol: "arrow.up.right") { SlopperEngine.openDesktopAgent(agent, folderURL: self.folder(of: p)) }
            }
            IconButton("doc.on.doc", "Copy the request, for a new chat") { self.copyRequest(p) }
            Spacer()
            Button(p.isNew ? "Discard" : "Undo Changes") { self.discard(p) }.disabled(working)
            Button(p.isNew ? Self.shelve : "Keep Changes", symbol: p.isNew ? "tray.and.arrow.down.fill" : "checkmark") { self.keep(p) }.tint(.purple).disabled(working)
                .help(p.isNew ? "Happy with it? This puts it with your other tools. You can still change it, or take it off again, later." : "Happy with the new version? This finishes the change.")
        }
    }

    private func handOverRow(enabled: Bool, _ action: @escaping () -> Void) -> UI {
        Row {
            if !agents.isEmpty {
                Choice("Coding agent", agents.map(\.kind.displayName) + [Self.anyAgentName], selected: agent?.kind.displayName ?? Self.anyAgentName) { self.choose($0) }
            }
            Spacer()
            Button(agent == nil ? "Copy Request" : "Hand Over", symbol: agent == nil ? "doc.on.doc" : "arrow.up.right", action).tint(.purple).disabled(!enabled)
        }
    }
    private func heading(_ t: String) -> UI { Row { Text(t).style(.caption).bold(); Spacer() } }
    private func row(_ name: String, symbol: String, button: String, _ action: @escaping () -> Void) -> UI {
        Card {
            Row {
                Symbol(symbol).size(13).tint(.purple).width(20)
                Text(name).bold().lines(1)
                Spacer()
                Button(button, action)
            }
        }.compact()
    }
    @UIBuilder private var guideButtons: [UI] {
        Button("Agent Apps", symbol: "cloud.fill") { self.guide(local: false) }.tint(.blue).help("Compare agent apps, using a Google search")
        Button("Free Local Agent", symbol: "desktopcomputer") { self.guide(local: true) }.tint(.purple)
            .help("Set up an agent that runs on this Mac. The Google search includes your Mac's model, memory and free space.")
    }

    public var settings: [UI] {
        SettingRow("Coding Agent", detail: agents.isEmpty ? "None found" : nil) {
            if !agents.isEmpty {
                Choice("Coding agent", agents.map(\.kind.displayName) + [Self.anyAgentName], selected: agent?.kind.displayName ?? Self.anyAgentName) { self.choose($0) }
            }
            IconButton("arrow.clockwise", "Look for agents again") { self.refresh() }
        }
        SettingRow("Setup Guides") { guideButtons }
        SettingRow("Example Tool") { Button("Try the Example") { self.tryExample() } }
        SettingRow("Drafts Folder") { IconButton("folder", "Show the drafts folder") { self.open(self.drafts.path) } }
    }

    private func choose(_ name: String) { agentID = agents.first { $0.kind.displayName == name }?.id ?? Self.anyAgent }
    private func guide(local: Bool) {
        let url = local ? SlopperEngine.localSetupGuideURL(hardware: SlopperEngine.hardwareProfile(), swiftTools: true) : SlopperEngine.cloudSetupGuideURL(swiftTools: true)
        if let url { open(url.absoluteString) }
    }
    private static func blank(_ s: String) -> Bool { s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    // MARK: Projects

    private func folder(of p: Project) -> URL {
        if !p.isNew, p.older == true, let folder = DropInToolFiles.installedFolder(id: p.id) { return folder }
        return (p.isNew ? drafts : toolsRoot).appendingPathComponent(p.id, isDirectory: true)
    }

    private func refresh() {
        agents = SlopperEngine.detectDesktopAgents()
        offShelf = ShelfModel.savedDisabledToolIDs
        checkBin()
        let installed = manifests(in: toolsRoot)
        mine = installed.map { Mine(id: $0.key, name: $0.value.name, symbol: $0.value.symbol, tagline: $0.value.tagline) }.sorted { $0.name < $1.name }
        // A web draft may not have a tool.json yet
        let drafted = SlopperEngine.loadAllDrafts().map { Project(id: $0.id, name: $0.displayName, older: $0.manifest?.kind == "swift" ? nil : true) }
        projects = (drafted + changes.compactMap { id, undo in
            installed[id].map { Project(id: id, name: $0.name, undoID: undo, older: $0.kind == "swift" ? nil : true) }
        }).sorted { $0.name < $1.name }
        if let c = current { current = projects.first { $0.id == c.id && $0.isNew == c.isNew && !$0.isDraft } }
        if let a = asking, installed[a] == nil { asking = nil }
    }

    private func manifests(in root: URL) -> [String: DropInManifest] {
        let folders = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
        return Dictionary(folders.compactMap { f in
            DropInToolFiles.manifest(in: f).map { ($0.kind == "swift" ? f.lastPathComponent : $0.id, $0) }
        }) { a, _ in a }
    }

    private func show(_ p: Project) {
        select(p.isDraft ? nil : p)
        if p.isDraft { testDraft(p.id, true) }
    }
    private func select(_ p: Project?) {
        note = ""
        problem = ""
        current = p
    }

    /// The shelf's "Edit in Sloppr" button, as well as Change here.
    public func requested(_ toolID: String) {
        refresh()
        // From the bar under a draft, such as "shelve dev.cookr"
        let words = toolID.split(separator: " ").map(String.init)
        if words.count == 2, let id = DropInTool.draftID(fromDevToolID: words[1]) {
            guard let p = projects.first(where: { $0.id == id && $0.isNew }) else { return }
            switch words[0] {
            case "shelve": keep(p)
            case "discard": discard(p)
            case "copy": copyRequest(p)
            case "agent":
                if let agent { return SlopperEngine.openDesktopAgent(agent, folderURL: folder(of: p)) }
                copyRequest(p)
                alert("Request copied", "Start a new chat with your agent and paste it.")
            default: break
            }
            return
        }
        if let draft = DropInTool.draftID(fromDevToolID: toolID) {
            if let p = projects.first(where: { $0.id == draft && $0.isNew }) { show(p) }
            return
        }
        select(projects.first { $0.id == toolID && !$0.isNew })
        guard current == nil else { return }
        guard mine.contains(where: { $0.id == toolID }) else { problem = "Sloppr couldn't find that tool."; return }
        if asking != toolID { change = "" }
        asking = toolID
    }

    // MARK: Handing over

    private func start() {
        let text = idea.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        attempt {
            let p = try create(idea: text)
            idea = ""
            refresh()
            show(p)
            handOver(p)
        }
    }

    private func startChange(_ id: String) {
        let text = change.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        attempt {
            try DropInToolFiles.validateToolID(id)
            guard let folder = DropInToolFiles.installedFolder(id: id), let m = DropInToolFiles.manifest(in: folder) else { throw ShelfError("Sloppr couldn't find that tool.") }
            let p = Project(id: id, name: m.name, undoID: try DropInToolHistory.snapshot(toolID: id, sourceFolder: folder).id, older: m.kind == "swift" ? nil : true)
            changes[id] = p.undoID
            if p.older == true {
                try writeOlderBrief(folder: folder, manifest: m, request: text)
            } else {
                try writeBrief(folder: folder, request: text, isNew: false)
            }
            (change, asking) = ("", nil)
            refresh()
            select(p)
            handOver(p)
        }
    }

    private func create(idea: String) throws -> Project {
        let fm = FileManager.default
        let taken = Set(Self.builtIn.map(\.id) + [Self.manifest.id])
        let base = SlopperEngine.makeSlug(from: idea)
        var id = base, n = 2
        while taken.contains(id) || [drafts, toolsRoot].contains(where: { fm.fileExists(atPath: $0.appendingPathComponent(id).path) }) { id = "\(base)-\(n)"; n += 1 }
        let folder = drafts.appendingPathComponent(id, isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = SlopperEngine.makeTitle(from: idea)
        // Before tool.json, so a draft that shows up in the list is always complete
        try Self.starter.write(to: folder.appendingPathComponent("Tool.swift"), atomically: true, encoding: .utf8)
        try writeBrief(folder: folder, request: idea, isNew: true)
        try write(DropInManifest(
            id: id, name: name, version: "1.0.0", tagline: String(idea.prefix(80)), symbol: "hammer.fill",
            accent: .purple, personal: true, kind: "swift", entrypoint: "Tool.swift"
        ), in: folder)
        return Project(id: id, name: name)
    }

    // MARK: The example

    private static let exampleID = "cookr", shelve = "Put on My Shelf"
    /// A draft like any other, so it can be tried, then kept or discarded.
    private func tryExample() {
        refresh()
        if let p = projects.first(where: { $0.id == Self.exampleID }) { return show(p) }
        if mine.contains(where: { $0.id == Self.exampleID }) { return toolsChanged(open: Self.exampleID) }
        attempt {
            guard let example = BrainBuilder.example else { throw ShelfError("The example is missing from this copy of Slop Shelf.") }
            let fm = FileManager.default, folder = drafts.appendingPathComponent(Self.exampleID, isDirectory: true)
            guard !fm.fileExists(atPath: folder.path) else { throw ShelfError("There's already a folder called cookr in your drafts.") }
            try fm.createDirectory(at: drafts, withIntermediateDirectories: true)
            try fm.copyItem(at: example, to: folder)
            refresh()
            if let p = projects.first(where: { $0.id == Self.exampleID }) { show(p) }
        }
    }

    private func request(_ p: Project) -> String {
        if p.older == true { return olderRequest(p) }
        return "Read BRIEF.md and GUIDE.md in \(folder(of: p).path), then \(p.isNew ? "build this Slop Shelf tool" : "make the change it asks for to this Slop Shelf tool") with me."
    }
    private func handOver(_ p: Project) {
        guard let agent else { return copyRequest(p) }
        SlopperEngine.launchDesktopAgent(agent, folderURL: folder(of: p), prompt: request(p))
        note = "Opened \(agent.kind.displayName). If the request isn't already there, start a new chat and paste it: it's copied."
    }
    private func copyRequest(_ p: Project) {
        SlopperEngine.copyForAgent(request(p))
        note = "Copied. Start a new chat with your agent and paste it."
    }

    // MARK: Finishing

    private func keep(_ p: Project) {
        if p.isNew, p.older == true { return keepOlder(p) }
        guard !working else { return }
        if p.isNew, (try? String(contentsOf: folder(of: p).appendingPathComponent("Tool.swift"), encoding: .utf8)) == Self.starter {
            return alert("“\(p.name)” isn't ready yet", "Your agent hasn't saved its first version. It appears here when it does.")
        }
        let new = newPermissions(p).map(\.use)
        let asks = new.isEmpty ? "" : "\n\n\(p.isNew ? "It" : "This version") can now ask to \(ListFormatter.localizedString(byJoining: new)). It can't do that until you allow it."
        working = true
        Task {
            let sure = p.isNew
                ? await confirm("Put “\(p.name)” on your shelf?", "If you're happy it's good enough, it joins your other tools on the shelf. You can still change it, or take it off again, later.\(asks)", button: Self.shelve)
                : new.isEmpty ? true : await confirm("Keep the changes to “\(p.name)”?", String(asks.dropFirst(2)), button: "Keep Changes")
            working = false
            guard sure else { return }
            finish(p) {
                if p.isNew { try self.install(p) } else { self.changes[p.id] = nil }
                return p.id
            }
        }
    }
    /// What this version may ask for that the one before it couldn't.
    private func newPermissions(_ p: Project) -> [ShelfPermissionKind] {
        guard p.older != true else { return [] }
        let before = p.undoID.flatMap { undo in DropInToolHistory.listSnapshots(toolID: p.id).first { $0.id == undo } }.flatMap { DropInToolFiles.manifest(in: $0.folderURL) }
        let had = Set((before?.permissions ?? []).map(\.kind))
        return BrainTool.askable.filter { kind in !had.contains(kind) && DropInToolFiles.manifest(in: folder(of: p))?.permissions?.contains { $0.kind == kind } == true }
    }

    private func keepOlder(_ p: Project) {
        guard !working else { return }
        problem = ""
        guard let draft = SlopperEngine.loadDraft(at: folder(of: p)), draft.isReadyToTest else {
            problem = "This draft isn't finished yet. Your agent still needs to add its files."
            return
        }
        working = true
        Task {
            var replace = false
            if let old = SlopperEngine.toolReplaced(byPublishing: draft) {
                replace = await confirm("Replace “\(old.name)”?", "It has the same ID as this draft. The version you have now is saved, then goes to the Bin.", button: "Replace")
                guard replace else { working = false; return }
            }
            working = false
            finish(p) {
                let kept = try SlopperEngine.publishDraft(draft, replacingExisting: replace, moveToBin: { _ = try self.bin($0) })
                self.forgetTesting(p)
                return kept.id
            }
        }
    }
    private func forgetTesting(_ p: Project) {
        DropInDevTestChecklistRegistry.clear(draftID: p.id)
        testDraft(p.id, false)
    }

    private func discard(_ p: Project) {
        guard !working else { return }
        working = true
        Task {
            let sure = await confirm(p.isNew ? "Discard “\(p.name)”?" : "Undo the changes to “\(p.name)”?",
                                     p.isNew ? "You can restore it from Sloppr until you empty the Bin." : "It goes back to how it was before. The changed version goes to the Bin.",
                                     button: p.isNew ? "Discard" : "Undo Changes")
            working = false
            guard sure else { return }
            finish(p) {
                if p.isNew {
                    let folder = self.folder(of: p)
                    try self.delete(folder: folder, name: p.name, symbol: DropInToolFiles.manifest(in: folder)?.symbol ?? "hammer.fill", isDraft: true)
                    try? FileManager.default.removeItem(at: BrainTool.permissionFile(for: self.dataRoot.appendingPathComponent("draft-\(p.id)")))
                } else { try self.goBack(p) }
                if p.isNew, p.older == true { self.forgetTesting(p) }
                return nil
            }
        }
    }

    private func delete(_ tool: Mine) {
        guard !working else { return }
        working = true
        Task {
            let sure = await confirm("Delete “\(tool.name)”?", "This deletes the tool itself, not just its place on your shelf. If it's running, it stops. You can restore it from Sloppr until you empty the Bin.", button: "Move to Bin")
            working = false
            guard sure else { return }
            attempt {
                guard let folder = DropInToolFiles.installedFolder(id: tool.id) else { throw ShelfError("Sloppr couldn't find that tool.") }
                try delete(folder: folder, name: tool.name, symbol: tool.symbol, isDraft: false)
                refresh()
                toolsChanged(open: nil)
            }
        }
    }

    /// Stops the draft first, so it isn't still using files that are about to move. `work` returns the tool to open afterwards.
    private func finish(_ p: Project, _ work: @escaping () throws -> String?) {
        guard !working else { return }
        working = true
        Task {
            if p.isDraft { await closeDraft(p.id) }
            defer { working = false }
            attempt {
                let next = try work()
                select(nil)
                refresh()
                toolsChanged(open: next ?? (p.isDraft ? Self.manifest.id : nil))
            }
            // Sloppr isn't on screen, so bring back the draft, then go where the reason is shown
            if !problem.isEmpty, p.isDraft { testDraft(p.id, true); showTool() }
        }
    }

    private func install(_ p: Project) throws {
        let from = folder(of: p)
        guard let m = DropInToolFiles.manifest(in: from), m.kind == "swift" else { throw ShelfError("tool.json is missing or isn't valid.") }
        let fm = FileManager.default
        let destination = toolsRoot.appendingPathComponent(p.id, isDirectory: true)
        guard !fm.fileExists(atPath: destination.path) else { throw ShelfError("You already have a tool called \(p.id).") }
        let staging = toolsRoot.appendingPathComponent(".new-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: staging) }
        try DropInToolHistory.copyToolContents(from: from, to: staging, skipping: [".DS_Store", ".git", "BRIEF.md", "GUIDE.md", "Example"])
        // The folder name decides the id, so an agent can't make this replace another tool
        try write(DropInManifest(
            id: p.id, name: m.name, version: m.version, tagline: m.tagline, details: m.details, symbol: m.symbol,
            category: m.category, accent: m.accent, preferredSize: m.preferredSize, personal: true, kind: "swift", entrypoint: m.entrypoint, permissions: m.permissions
        ), in: staging)
        try fm.moveItem(at: staging, to: destination)
        // Anything set up while trying it out comes along
        let data = dataRoot.appendingPathComponent(p.id)
        let tried = dataRoot.appendingPathComponent("draft-\(p.id)")
        if !fm.fileExists(atPath: data.path) { try? fm.moveItem(at: tried, to: data) }
        try? fm.moveItem(at: BrainTool.permissionFile(for: tried), to: BrainTool.permissionFile(for: data))
        DropInToolCreatorRegistry.recordAuthored(p.id)
        try bin(from)
    }

    /// The changed version goes to the Bin whole, including anything the saved copy leaves out.
    private func goBack(_ p: Project) throws {
        guard let snapshot = DropInToolHistory.listSnapshots(toolID: p.id).first(where: { $0.id == p.undoID }) else {
            throw ShelfError("The saved copy has gone, so the tool was left as it is.")
        }
        let fm = FileManager.default, live = folder(of: p)
        let staging = toolsRoot.appendingPathComponent(".undo-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: staging) }
        try DropInToolHistory.copyToolContents(from: snapshot.folderURL, to: staging, skipping: [".slop-snapshot.json"])
        try bin(live)
        try fm.moveItem(at: staging, to: live)
        changes[p.id] = nil
    }

    @discardableResult
    private func bin(_ folder: URL) throws -> URL {
        #if DEBUG
        if let stand = ProcessInfo.processInfo.environment["SLOPSHELF_TEST_BIN"] {
            let place = URL(fileURLWithPath: stand).appendingPathComponent("\(UUID().uuidString)-\(folder.lastPathComponent)")
            try FileManager.default.moveItem(at: folder, to: place)
            return place
        }
        #endif
        return try DropInToolFiles.binned(folder)
    }

    private func attempt(_ work: () throws -> Void) {
        problem = ""
        do { try work() } catch { problem = error.localizedDescription }
    }

    // MARK: What the agent is told

    private func write(_ m: DropInManifest, in folder: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(m).write(to: folder.appendingPathComponent("tool.json"), options: .atomic)
    }

    private func writeBrief(folder: URL, request: String, isNew: Bool) throws {
        let id = folder.lastPathComponent
        let others = (Self.builtIn.map { ($0.name, $0.tagline) } + mine.filter { $0.id != id }.map { ($0.name, $0.tagline) })
            .map { "- \($0.0): \($0.1)" }.joined(separator: "\n")
        let kit = BrainBuilder.kitFiles.map { "'\($0.path)'" }.joined(separator: " ")
        try """
        # Slop Shelf tool

        You are \(isNew ? "building" : "changing") a personal tool for Slop Shelf, a Mac app whose small tools live behind the notch.
        Work only in this folder: `\(folder.path)`
        Read `GUIDE.md` first. It covers everything a tool can use. `Example` holds a finished tool that shows most of it working; it isn't part of this one, so don't edit it.

        ## \(isNew ? "The idea" : "What should change")

        > \(request.replacingOccurrences(of: "\n", with: "\n> "))

        Sloppr only sent this first request. The rest of the conversation happens here with you: questions, feedback and later changes.

        ## How to work

        1. \(isNew ? "If one of the tools below already does the job, say so first." : "Read the existing code before changing it.")
        2. If the request is unclear, ask up to three short questions. Otherwise start.
        3. \(isNew ? "Replace the code in `Tool.swift` and set the name, tagline and symbol in `tool.json`. Get a simple version working first." : "Keep what already works, including anything the user has saved in the tool.")
        4. Check that it compiles before saying it's ready:

        ```
        cd '\(folder.path)' && xcrun swiftc -swift-version 5 -o "$TMPDIR/slop-check" -parse-as-library -target arm64-apple-macosx13.0 \(kit) *.swift
        ```

        5. The user can see the tool on Slop Shelf, beside Sloppr, and it updates each time you save. Give them a checklist in this chat: three to six short things to try,
           in plain words, covering the main job, anything that could go wrong and whether it remembers what it should after the shelf closes.
        6. Ask what didn't work, fix it, then list only what needs checking again. Keep track of the checklist here; Sloppr doesn't.
        7. When everything on it works, tell the user to press \(isNew ? "Put on My Shelf, under the tool" : "Keep Changes in Sloppr").
        \(others.isEmpty ? "" : "\n## Tools they already have\n\n\(others)\n")
        """.write(to: folder.appendingPathComponent("BRIEF.md"), atomically: true, encoding: .utf8)
        if let guide = BrainBuilder.guide { try guide.write(to: folder.appendingPathComponent("GUIDE.md"), atomically: true, encoding: .utf8) }
        let copy = folder.appendingPathComponent("Example")
        // Only its Swift files directly in the project folder are compiled, so this never becomes part of the tool
        if let example = BrainBuilder.example, !FileManager.default.fileExists(atPath: copy.path) { try FileManager.default.copyItem(at: example, to: copy) }
    }

    /// Web and script tools keep the brief they were made with.
    private func writeOlderBrief(folder: URL, manifest m: DropInManifest, request: String) throws {
        let brief = SlopperEngine.buildBriefMarkdown(folderURL: folder, slug: m.id, roughIdea: request, catalog: [], isEdit: true, isStoreUpdate: false, existingManifest: m, issue: nil)
        try (brief + "\n\n## What the user asked for\n\n> \(request.replacingOccurrences(of: "\n", with: "\n> "))\n").write(to: folder.appendingPathComponent("SLOP_BRIEF.md"), atomically: true, encoding: .utf8)
    }
    private func olderRequest(_ p: Project) -> String {
        let folder = folder(of: p)
        var text = "Read SLOP_BRIEF.md and the files in \(folder.path), then "
        text += p.isNew ? "carry on building this Slop Shelf tool with me." : "make the change it asks for at the end, with me."
        text += " Give me a short checklist of things to test in this chat, and keep track of it here."
        let notes = DropInDevTestChecklistRegistry.generalNote(forDraftID: p.id).trimmingCharacters(in: .whitespacesAndNewlines)
        if p.isNew, !notes.isEmpty { text += "\n\nMy notes from testing it:\n\(notes)" }
        return text
    }

    static let starter = """
    import Foundation

    @main
    final class Tool: SlopTool {
        var body: [UI] {
            Row {
                Progress(nil)
                Text("Waiting for your agent's first version…")
                Spacer()
            }
            Text("Your request is copied. If it isn't already in your agent's chat, paste it there. The tool appears here once your agent saves it.").style(.caption).lines(3).aligned(.leading)
        }
    }

    """
}
