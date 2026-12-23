import AppKit
import ShelfCore
import ShelfUI
import SwiftUI

/// Under a tool that's still being made: what to do with it next. Sloppr does the work, so this asks the shelf to pass it on.
struct DraftBar: View {
    @ObservedObject var tool: BrainTool
    let draftID: String
    let folder: URL

    static let shelveHelp = "Happy with it? This moves it out of Sloppr to sit with your other tools. You can still change or remove it later."
    /// Sloppr's example has no request, because nobody asked an agent for it.
    private var hasRequest: Bool { FileManager.default.fileExists(atPath: folder.appendingPathComponent("BRIEF.md").path) }

    var body: some View {
        HStack(spacing: 8) {
            Label("Draft", systemImage: "hammer.fill").font(.system(size: 11, weight: .semibold)).foregroundColor(ShelfTheme.slopprDevColor)
                .help(hasRequest ? "It updates each time your agent saves" : "Only an example, so try anything")
            Spacer(minLength: 4)
            ShelfCapsuleMenu(title: "Options", name: "Draft options") {
                if hasRequest {
                    Button("Open My Agent") { ask("agent") }
                    Button("Copy Request for a New Chat") { ask("copy") }
                }
                Button("Show Folder") { NSWorkspace.shared.open(folder) }
                Divider()
                Button("Close, but Keep the Draft") { tool.host?.setDraftTestingInShelf(draftID: draftID, enabled: false) }
                Button("Discard Draft…", role: .destructive) { ask("discard") }
            }
            ShelfCapsuleButton("Put on My Shelf", symbol: "tray.and.arrow.down.fill", tint: ShelfTheme.slopprDevColor) { ask("shelve") }
                .disabled(tool.main == nil || tool.buildProblem != nil)
                .help(tool.buildProblem == nil ? Self.shelveHelp : "It needs to work before it can go on your shelf")
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
        .background(ShelfTheme.slopprDevColor.opacity(0.12))
        .overlay(alignment: .top) { Rectangle().fill(ShelfTheme.slopprDevColor.opacity(0.3)).frame(height: 0.75) }
    }

    private func ask(_ action: String) { tool.host?.askSloppr(action, draftID: draftID) }
}
