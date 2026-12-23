import AppKit
import ShelfBrains
import ShelfCore
import ShelfUI
import SwiftUI

/// Sloppr, kept simple: it gives your coding agent what it needs to know, then shows the tool as it is being built.
@MainActor
public final class SlopprHandoverTool: ShelfTool {
    struct Project: Identifiable, Equatable {
        let id: String
        let name: String
        let folder: URL
        /// For a change to a tool you already have: the copy to go back to.
        var undoID: String?
        var isNew: Bool { undoID == nil }
    }

    @Published var idea = ""
    @Published var tweak = ""
    @Published var agents: [DetectedDesktopAgent] = []
    @Published var agentID: String? { didSet { store.set(agentID, for: "handoverAgent") } }
    @Published var projects: [Project] = []
    @Published var current: Project?
    @Published var preview: BrainTool?
    @Published var note = ""
    @Published var problem = ""

    let brains: BrainToolManager
    private let store = ShelfStore(toolID: "slopper")
    private let drafts: URL
    private let toolsRoot: URL
    private let dataRoot: URL
    private var draftBrain: BrainTool?
    private var showing = false
    private static let changesKey = "tool.slopper.changes"

    public init(brains: BrainToolManager, support: URL = ShelfPaths.support) {
        self.brains = brains
        drafts = support.appendingPathComponent("Drafts", isDirectory: true)
        toolsRoot = support.appendingPathComponent("Tools", isDirectory: true)
        dataRoot = support.appendingPathComponent("ToolData", isDirectory: true)
        super.init(manifest: ShelfToolManifest(
            id: "slopper", name: "Sloppr",
            tagline: "Have your coding agent build a tool, and watch it appear",
            details: "Describe a tool. Sloppr gives your coding agent the brief and shows the tool here while it is being built. Keep it when you're happy.",
            symbol: "wand.and.stars", category: .automation, accent: .purple, preferredSize: .standard,
            inPicker: true, defaultEnabled: ShelfConfig.isTrial, defaultPinned: true
        ))
        agentID = store.string("handoverAgent")
        refresh()
    }

    var agent: DetectedDesktopAgent? { agents.first { $0.id == agentID } ?? agents.first }

    // MARK: Shelf

    public override func makeIconView(size: CGFloat) -> AnyView { AnyView(SlopprIconView(size: size)) }
    public override func makeView() -> AnyView { AnyView(SlopprHandoverView(tool: self)) }
    public override var keepsOpen: Bool { !idea.isEmpty || !tweak.isEmpty }
    public override func opened(byHand: Bool) {
        showing = true
        agents = SlopperEngine.detectDesktopAgents()
        refresh()
        preview?.opened(byHand: byHand)
    }
    public override func closed() { showing = false; preview?.closed() }
    public override func didDisable() { draftBrain?.didDisable() }

    // MARK: Projects

    func refresh() {
        let fm = FileManager.default
        var found = ((try? fm.contentsOfDirectory(at: drafts, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? [])
            .compactMap { folder in manifest(in: folder).map { Project(id: folder.lastPathComponent, name: $0.name, folder: folder) } }
        for (id, undo) in changes {
            let folder = toolsRoot.appendingPathComponent(id)
            if let m = manifest(in: folder) { found.append(Project(id: id, name: m.name, folder: folder, undoID: undo)) }
        }
        projects = found.sorted { $0.name < $1.name }
        if let c = current { current = projects.first { $0.id == c.id && $0.isNew == c.isNew } }
        if current == nil { setPreview(nil) }
    }

    /// Tools being changed, and which saved copy each can go back to.
    private var changes: [String: String] {
        get { UserDefaults.standard.dictionary(forKey: Self.changesKey) as? [String: String] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: Self.changesKey) }
    }

    /// Only Swift tools: Sloppr can't preview the older web and script kinds.
    private func manifest(in folder: URL) -> DropInManifest? {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent("tool.json")),
              let m = try? JSONDecoder().decode(DropInManifest.self, from: data), m.kind == "swift" else { return nil }
        return m
    }

    func select(_ p: Project?) {
        note = ""
        problem = ""
        tweak = ""
        current = p
        guard let p else { setPreview(nil); return }
        if p.isNew {
            let id = "draft-\(p.id)"
            if draftBrain?.id != id {
                draftBrain?.didDisable()
                draftBrain = BrainTool(
                    manifest: ShelfToolManifest(id: id, name: p.name, tagline: "", symbol: "hammer.fill", accent: .purple),
                    source: .folder(p.folder), dataFolder: dataRoot.appendingPathComponent(id)
                )
                draftBrain?.host = host
                draftBrain?.didEnable()
            }
            setPreview(draftBrain)
        } else {
            let tool = brains.installed.first { $0.id == p.id }
            tool?.host = host
            tool?.didEnable()
            setPreview(tool)
        }
    }

    private func setPreview(_ tool: BrainTool?) {
        guard tool !== preview else { return }
        if showing { preview?.closed(); tool?.opened(byHand: true) }
        preview = tool
        if tool == nil { draftBrain?.didDisable(); draftBrain = nil }
    }

    // MARK: Handing over

    func start() {
        let text = idea.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        attempt {
            let project = try create(idea: text)
            idea = ""
            refresh()
            select(project)
            handOver("Read BRIEF.md and GUIDE.md in \(project.folder.path), then build this Slop Shelf tool with me: \(text)")
        }
    }

    func create(idea: String) throws -> Project {
        let fm = FileManager.default
        let taken = Set((host?.catalogSummaries ?? []).map(\.id) + brains.installed.map(\.id) + ["slopper"])
        let base = SlopperEngine.makeSlug(from: idea)
        var id = base, n = 2
        while taken.contains(id) || fm.fileExists(atPath: drafts.appendingPathComponent(id).path)
            || fm.fileExists(atPath: toolsRoot.appendingPathComponent(id).path) { id = "\(base)-\(n)"; n += 1 }
        let folder = drafts.appendingPathComponent(id, isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = SlopperEngine.makeTitle(from: idea)
        try write(DropInManifest(
            id: id, name: name, version: "1.0.0", tagline: String(idea.prefix(80)), symbol: "hammer.fill",
            accent: .purple, personal: true, kind: "swift", entrypoint: "Tool.swift"
        ), in: folder)
        try Self.starter.write(to: folder.appendingPathComponent("Tool.swift"), atomically: true, encoding: .utf8)
        try writeBrief(folder: folder, idea: idea, isNew: true)
        return Project(id: id, name: name, folder: folder)
    }

    public func change(toolID: String) {
        attempt {
            if !projects.contains(where: { $0.id == toolID && !$0.isNew }) {
                let folder = toolsRoot.appendingPathComponent(toolID)
                guard (try? DropInToolFiles.validateToolID(toolID)) != nil, manifest(in: folder) != nil else { throw ShelfError("Sloppr can only change Swift tools.") }
                changes[toolID] = try DropInToolHistory.snapshot(toolID: toolID, sourceFolder: folder).id
                try writeBrief(folder: folder, idea: nil, isNew: false)
                refresh()
            }
            select(projects.first { $0.id == toolID && !$0.isNew })
        }
    }

    func sendTweak() {
        guard let p = current else { return }
        attempt {
            try writeBrief(folder: p.folder, idea: nil, isNew: p.isNew)
            var text = "Read BRIEF.md and GUIDE.md in \(p.folder.path), then change this Slop Shelf tool."
            let wanted = tweak.trimmingCharacters(in: .whitespacesAndNewlines)
            text += wanted.isEmpty ? " Start by asking me what I'd like changed." : " What I'd like: \(wanted)"
            if let error = preview?.buildProblem { text += "\n\nIt doesn't compile at the moment:\n\(error)" }
            tweak = ""
            handOver(text)
        }
    }

    private func handOver(_ prompt: String) {
        guard let agent, let p = current else {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(prompt, forType: .string)
            note = "Copied. Paste it into your coding agent."
            return
        }
        SlopperEngine.launchDesktopAgent(agent, folderURL: p.folder, prompt: prompt)
        note = "Opened \(agent.kind.displayName). If the message isn't already there, paste it: it's copied."
    }

    // MARK: Finishing

    func keep() {
        guard let p = current else { return }
        attempt {
            if p.isNew { try install(p) } else { changes[p.id] = nil }
            select(nil)
            refresh()
            host?.reloadDropInTools()
            host?.openTool(id: p.id, byHand: true)
        }
    }

    func install(_ p: Project) throws {
        guard let m = manifest(in: p.folder) else { throw ShelfError("tool.json is missing or isn't valid.") }
        let fm = FileManager.default
        let destination = toolsRoot.appendingPathComponent(p.id, isDirectory: true)
        guard !fm.fileExists(atPath: destination.path) else { throw ShelfError("You already have a tool called \(p.id).") }
        draftBrain?.didDisable()
        draftBrain = nil
        let staging = fm.temporaryDirectory.appendingPathComponent("sloppr-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: staging) }
        try DropInToolHistory.copyToolContents(from: p.folder, to: staging, skipping: [".DS_Store", ".git", "BRIEF.md", "GUIDE.md"])
        // The folder name decides the id, so an agent can't make this replace another tool
        try write(DropInManifest(
            id: p.id, name: m.name, version: m.version, tagline: m.tagline, details: m.details, symbol: m.symbol,
            category: m.category, accent: m.accent, preferredSize: m.preferredSize, personal: true, kind: "swift", entrypoint: m.entrypoint
        ), in: staging)
        try fm.createDirectory(at: toolsRoot, withIntermediateDirectories: true)
        try fm.moveItem(at: staging, to: destination)
        // Anything set up while trying it out comes along
        let data = dataRoot.appendingPathComponent(p.id)
        if !fm.fileExists(atPath: data.path) { try? fm.moveItem(at: dataRoot.appendingPathComponent("draft-\(p.id)"), to: data) }
        try fm.trashItem(at: p.folder, resultingItemURL: nil)
        DropInToolCreatorRegistry.recordAuthored(p.id)
    }

    func discard() {
        guard let p = current else { return }
        let sure = host?.confirmModalKeepingShelfOpen(
            title: p.isNew ? "Discard “\(p.name)”?" : "Undo the changes to “\(p.name)”?",
            message: p.isNew ? "Its folder goes to the Bin." : "It goes back to how it was before. The changed version goes to the Bin.",
            confirmTitle: p.isNew ? "Discard" : "Undo Changes", cancelTitle: "Cancel"
        ) ?? false
        guard sure else { return }
        attempt {
            if let undo = p.undoID {
                guard let snapshot = DropInToolHistory.listSnapshots(toolID: p.id).first(where: { $0.id == undo }) else {
                    throw ShelfError("The saved copy has gone, so the tool was left as it is.")
                }
                try goBack(p, to: snapshot)
            } else {
                draftBrain?.didDisable()
                try FileManager.default.trashItem(at: p.folder, resultingItemURL: nil)
            }
            select(nil)
            refresh()
            host?.reloadDropInTools()
        }
    }

    /// The changed version goes to the Bin whole, including anything the saved copy leaves out.
    func goBack(_ p: Project, to snapshot: ToolSnapshot) throws {
        let fm = FileManager.default
        let staging = toolsRoot.appendingPathComponent(".undo-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: staging) }
        try DropInToolHistory.copyToolContents(from: snapshot.folderURL, to: staging, skipping: [".slop-snapshot.json"])
        try fm.trashItem(at: p.folder, resultingItemURL: nil)
        try fm.moveItem(at: staging, to: p.folder)
        changes[p.id] = nil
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

    private func writeBrief(folder: URL, idea: String?, isNew: Bool) throws {
        let brief = folder.appendingPathComponent("BRIEF.md")
        // Later changes shouldn't lose what the tool was for
        let old = (try? String(contentsOf: brief, encoding: .utf8))?.components(separatedBy: "\n> ").dropFirst().first?.components(separatedBy: "\n").first
        let others = (host?.catalogSummaries ?? []).map { "- \($0.name): \($0.tagline)" }.joined(separator: "\n")
        let kit = BrainBuilder.kitFiles.map { "'\($0.path)'" }.joined(separator: " ")
        try """
        # Slop Shelf tool

        You are \(isNew ? "building" : "changing") a personal tool for Slop Shelf, a Mac app whose small tools live behind the notch.
        Work only in this folder: `\(folder.path)`
        Read `GUIDE.md` first. It covers everything a tool can use.
        \((idea ?? old).map { "\n## The idea\n\n> \($0.replacingOccurrences(of: "\n", with: " "))\n" } ?? "")
        ## How to work

        1. \(isNew ? "If the idea is unclear, ask up to three short questions. Otherwise start." : "Read the existing code before changing it.")
        2. Replace the code in `Tool.swift` and set the name, tagline and symbol in `tool.json`.
        3. Get a simple version working first. The user can see the tool in Slop Shelf and it updates each time you save.
        4. Check that it compiles before saying it's ready:

        ```
        cd '\(folder.path)' && xcrun swiftc -swift-version 5 -typecheck -parse-as-library -target arm64-apple-macosx13.0 \(kit) *.swift
        ```

        5. Tell the user in plain words what to try. They press Keep in Sloppr when they're happy.
        \(others.isEmpty ? "" : "\n## Tools they already have\n\nSay so if one of these already does the job.\n\n\(others)\n")
        """.write(to: brief, atomically: true, encoding: .utf8)
        if let guide = BrainBuilder.guide { try guide.write(to: folder.appendingPathComponent("GUIDE.md"), atomically: true, encoding: .utf8) }
    }

    static let starter = """
    import Foundation

    @main
    final class Tool: SlopTool {
        var body: [UI] {
            Row {
                Progress(nil)
                Text("Waiting for your agent's first version…").style(.caption)
            }
        }
    }

    """
}

// MARK: - Screen

private struct SlopprHandoverView: View {
    @ObservedObject var tool: SlopprHandoverTool

    var body: some View {
        VStack(spacing: 0) {
            if let p = tool.current { building(p) } else { home }
        }
        .frame(width: ShelfSizeClass.standard.width)
    }

    private var messages: some View {
        Group {
            if !tool.problem.isEmpty { ShelfBanner(tool.problem, style: .error, onDismiss: { tool.problem = "" }) }
            if !tool.note.isEmpty { ShelfBanner(tool.note, style: .info, onDismiss: { tool.note = "" }) }
        }
    }

    private func field(_ prompt: String, _ text: Binding<String>, submit: @escaping () -> Void) -> some View {
        TextField("", text: text, prompt: Text(prompt).foregroundColor(.gray), axis: .vertical)
            .textFieldStyle(.plain)
            .font(.system(size: 13))
            .lineLimit(1...4)
            .padding(.horizontal, 12).padding(.vertical, 8)
            .shelfGlass(RoundedRectangle(cornerRadius: 15, style: .continuous))
            .onSubmit(submit)
    }

    private var home: some View {
        VStack(alignment: .leading, spacing: 10) {
            messages
            field("What should your tool do?", $tool.idea, submit: tool.start)
            HStack(spacing: 8) {
                if tool.agents.isEmpty {
                    Text("No coding agent found, so the brief will be copied for you to paste.").font(.system(size: 11)).foregroundColor(.secondary)
                } else {
                    agentMenu
                }
                Spacer()
                ShelfCapsuleButton(tool.agents.isEmpty ? "Copy Brief" : "Hand Over", symbol: "arrow.up.right", tint: .purple, action: tool.start)
                    .disabled(tool.idea.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            if !tool.projects.isEmpty {
                heading("In progress")
                ForEach(tool.projects) { p in
                    row(p.name, symbol: p.isNew ? "hammer.fill" : "slider.horizontal.3", button: "Open") { tool.select(p) }
                }
            }
            let mine = tool.brains.installed.filter { t in !tool.projects.contains { $0.id == t.id } }
            if !mine.isEmpty {
                heading("Your tools")
                ForEach(mine) { t in row(t.manifest.name, symbol: t.manifest.symbol, button: "Change") { tool.change(toolID: t.id) } }
            }
        }
        .padding(ShelfTheme.bodyInsets)
    }

    private var agentMenu: some View {
        ShelfCapsuleMenu(title: tool.agent?.kind.displayName ?? "", name: "Coding agent") {
            ForEach(tool.agents) { a in Button(a.kind.displayName) { tool.agentID = a.id } }
        }
    }

    private func heading(_ t: String) -> some View {
        Text(t).font(.system(size: 11, weight: .semibold)).foregroundColor(.secondary).padding(.top, 2)
    }

    private func row(_ name: String, symbol: String, button: String, action: @escaping () -> Void) -> some View {
        HStack(spacing: 9) {
            Image(systemName: symbol).font(.system(size: 13, weight: .semibold)).foregroundColor(.purple).frame(width: 20)
            Text(name).font(.system(size: 12.5, weight: .medium)).lineLimit(1)
            Spacer()
            ShelfCapsuleButton(button, action: action)
        }
        .padding(.leading, 10).padding(.trailing, 6).padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: ShelfTheme.cardRadius, style: .continuous).fill(ShelfTheme.cardFill))
    }

    private func building(_ p: SlopprHandoverTool.Project) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                ShelfSymbolButton(symbol: "chevron.left", tooltip: "Back") { tool.select(nil) }
                Text(p.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Spacer()
                ShelfSymbolButton(symbol: "folder", tooltip: "Show its folder") { NSWorkspace.shared.open(p.folder) }
                ShelfSymbolButton(symbol: "arrow.clockwise", tooltip: "Restart the tool") { tool.preview?.restart() }
            }
            .padding(.horizontal, 18).padding(.vertical, 6)
            Divider().opacity(0.5)
            if let preview = tool.preview { preview.makeView().padding(.top, 8) }
            Divider().opacity(0.5)
            VStack(spacing: 8) {
                messages
                field("What should change?", $tool.tweak, submit: tool.sendTweak)
                HStack(spacing: 8) {
                    ShelfCapsuleButton(tool.agent.map { "Send to \($0.kind.displayName)" } ?? "Copy for Agent", symbol: "arrow.up.right", action: tool.sendTweak)
                    Spacer()
                    ShelfCapsuleButton(p.isNew ? "Discard" : "Undo Changes", action: tool.discard)
                    ShelfCapsuleButton("Keep", symbol: "checkmark", tint: .purple, action: tool.keep)
                }
            }
            .padding(ShelfTheme.bodyInsets)
        }
    }
}
