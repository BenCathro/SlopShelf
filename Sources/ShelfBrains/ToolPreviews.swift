import Foundation
import ShelfCore
import ShelfUI
import SlopWire
import SwiftUI

/// Shows the tool being built inside Sloppr's screen. The preview is a program of its own that the shelf looks after,
/// so a fault in it can't stop Sloppr, and a fault in Sloppr can't stop it.
@MainActor
public final class ToolPreviews: ObservableObject {
    @Published private(set) var current: BrainTool?
    private let manager: BrainToolManager
    private let dataRoot: URL
    private var node: SlopNode?
    private var showing = false
    private weak var host: ShelfHostContext?

    /// Pass the result to one trusted built-in tool only: it lets that tool run code from any folder.
    public init(manager: BrainToolManager, dataRoot: URL = ShelfPaths.support.appendingPathComponent("ToolData", isDirectory: true)) {
        self.manager = manager
        self.dataRoot = dataRoot
        manager.onLoaded = { [weak self] in
            // An agent changing a tool's name makes the manager replace it
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.useInstalled() } }
        }
    }

    func show(_ screen: SlopNode?, host: ShelfHostContext?) {
        self.host = host
        func find(_ n: SlopNode) -> SlopNode? {
            if n.kind == "toolpreview" { return n }
            for child in n.children ?? [] { if let found = find(child) { return found } }
            return nil
        }
        let new = screen.flatMap(find)
        guard new?.url != node?.url || new?.on != node?.on else { return }
        node = new
        guard let new, let id = new.detail, let folder = new.url else { return use(nil) }
        guard new.on == true else { return useInstalled() }
        let draftID = "draft-\(id)"
        use(BrainTool(
            manifest: ShelfToolManifest(id: draftID, name: new.text ?? id, tagline: "", symbol: "hammer.fill", accent: .purple),
            source: .folder(URL(fileURLWithPath: folder)), dataFolder: dataRoot.appendingPathComponent(draftID)
        ))
    }

    private func useInstalled() {
        guard let node, node.on != true else { return }
        use(manager.installed.first { $0.id == node.detail })
    }

    private func use(_ tool: BrainTool?) {
        guard tool !== current else { return }
        if showing { current?.closed() }
        if let old = current, !manager.installed.contains(where: { $0 === old }) { old.didDisable() }
        tool?.host = host
        tool?.didEnable()
        if showing { tool?.opened(byHand: true) }
        current = tool
    }

    func opened() { showing = true; current?.opened(byHand: true) }
    func closed() { showing = false; current?.closed() }
    /// Stops a draft so its files can be moved.
    func stop() { node = nil; use(nil) }
}

/// So you can see what a tool may ask for before keeping it. The shelf reads this from the tool's files, not from the tool.
private struct PreviewPermissions: View {
    @ObservedObject var tool: BrainTool
    var body: some View {
        if !tool.declared.isEmpty {
            Divider().opacity(0.3)
            ToolPermissionRows(tool: tool)
        }
    }
}

struct ToolPreviewView: View {
    @ObservedObject var previews: ToolPreviews
    var body: some View {
        if let tool = previews.current {
            VStack(spacing: 10) {
                BrainToolView(tool: tool, inside: true)
                PreviewPermissions(tool: tool)
            }.id(ObjectIdentifier(tool))
        }
    }
}
