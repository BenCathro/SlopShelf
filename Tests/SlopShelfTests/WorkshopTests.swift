import AppCleanseTool
import DropZoneTool
import ShelfCore
import ShelfUI
import ShortcutsPickerTool
import SlopperTool
import SwiftUI
import VidRippaTool
import XCTest
import YTMusicTool
@testable import ShelfBrains

/// Sloppr and its drafts sit after the user's tools, with a line between.
@MainActor
final class WorkshopTests: XCTestCase {
    private var saved: [String: Any?] = [:]
    override func setUp() async throws {
        for key in ["shelf.pinnedTools", "shelf.knownTools", "shelf.disabledTools", "shelf.lastSelectedToolID"] {
            saved[key] = UserDefaults.standard.object(forKey: key)
            UserDefaults.standard.removeObject(forKey: key)
        }
    }
    override func tearDown() async throws { saved.forEach { UserDefaults.standard.set($1, forKey: $0) } }

    private func tool(_ id: String, _ name: String, _ symbol: String, draft: Bool = false) -> ShelfTool {
        BrainTool(manifest: ShelfToolManifest(id: id, name: name, tagline: "", symbol: symbol, isDevelopment: draft),
                  source: .program(URL(fileURLWithPath: "/usr/bin/true"), args: []), dataFolder: URL(fileURLWithPath: NSTemporaryDirectory()))
    }
    private func model(_ tools: [ShelfTool]) -> ShelfModel {
        let m = ShelfModel()
        m.setTools(tools, host: StandInShelf())
        m.setEnabled("slopper", enabled: true)
        return m
    }

    /// One test, because tests run side by side and these share the shelf's saved settings.
    func testWhatSitsWhereAndWhatRemoveDoes() throws {
        slopprAndDraftsStayRightOfTheLine()
        try removingYourOwnToolOnlyTakesItOffTheShelf()
    }

    private func slopprAndDraftsStayRightOfTheLine() {
        let m = model([tool("dev.a", "Cookr", "frying.pan.fill", draft: true), tool("slopper", "Sloppr", "wand.and.stars"), tool("one", "One", "star"), tool("two", "Two", "timer")])
        XCTAssertEqual(m.pinnedEnabledTools.map(\.id), ["one", "two", "slopper", "dev.a"])
        XCTAssertEqual(m.firstWorkshopToolID, "slopper")
        m.moveEnabledTool(fromID: "slopper", toID: "one")
        m.moveEnabledTool(id: "slopper", by: -1)
        m.moveEnabledTool(id: "two", by: 1)
        XCTAssertEqual(m.pinnedEnabledTools.map(\.id), ["one", "two", "slopper", "dev.a"], "Nothing crosses the line by dragging")
        m.moveEnabledTool(fromID: "two", toID: "one")
        XCTAssertEqual(m.pinnedEnabledTools.map(\.id), ["two", "one", "slopper", "dev.a"])
        m.setEnabled("slopper", enabled: false)
        XCTAssertEqual(m.firstWorkshopToolID, "dev.a")
        XCTAssertNil(model([tool("slopper", "Sloppr", "wand.and.stars")]).firstWorkshopToolID, "No line with nothing to its left")
    }

    private func removingYourOwnToolOnlyTakesItOffTheShelf() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("slop-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func dropIn(_ id: String, personal: Bool) -> ShelfTool {
            BrainTool(manifest: ShelfToolManifest(id: id, name: id, tagline: "", symbol: "star", isDropIn: true, isPersonal: personal), source: .folder(folder), dataFolder: folder)
        }
        let mine = dropIn("mine", personal: true), store = dropIn("store", personal: false), host = StandInShelf()
        let m = ShelfModel()
        m.setTools([mine, store], host: host)
        for id in ["mine", "store"] { m.setEnabled(id, enabled: true) }
        DropInToolManager().remove(mine, from: m)
        XCTAssertEqual(host.asked, 0, "Nothing is lost, so there's nothing to ask")
        XCTAssertFalse(m.isEnabled("mine"))
        XCTAssertTrue(ShelfModel.savedDisabledToolIDs.contains("mine"), "Sloppr can tell")
        XCTAssertTrue(m.allTools.contains { $0 === mine })
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.path))
        XCTAssertTrue(m.removedNotice?.message.contains("DIY Slop tab, or change or delete it in Sloppr") == true)
        m.removedNotice?.undo?()
        XCTAssertTrue(m.isEnabled("mine"))
        XCTAssertNil(m.removedNotice)
        DropInToolManager().remove(store, from: m)
        XCTAssertNil(m.removedNotice, "Said no, so it's still there")
        XCTAssertEqual(host.asked, 1, "One from the Slop Store is still uninstalled, after asking")
        XCTAssertTrue(m.isEnabled("store"))
        let builtIn = tool("builtin", "Built", "star"), draft = tool("dev.idea", "Idea", "star", draft: true)
        m.setTools([builtIn, draft], host: host)
        m.setEnabled("builtin", enabled: true)
        DropInToolManager().remove(builtIn, from: m)
        XCTAssertTrue(m.removedNotice?.message.contains("Slop Store tab") == true)
        host.testing = ["idea"]
        DropInToolManager().remove(draft, from: m)
        XCTAssertEqual(host.testing, [])
        XCTAssertTrue(m.removedNotice?.message.contains("In progress") == true)
        m.removedNotice?.undo?()
        XCTAssertEqual(host.testing, ["idea"])
    }

    /// Set BRAIN_SNAPSHOTS to a folder to save pictures of the top of the shelf.
    func testSnapshots() async throws {
        guard let path = ProcessInfo.processInfo.environment["BRAIN_SNAPSHOTS"] else { throw XCTSkip("Set BRAIN_SNAPSHOTS to run") }
        _ = NSApplication.shared
        // The app's own names and logos
        func own(_ manifest: ShelfToolManifest, icon: ((CGFloat) -> AnyView)? = nil) -> BrainTool {
            BrainTool(manifest: manifest, source: .program(URL(fileURLWithPath: "/usr/bin/true"), args: []), dataFolder: URL(fileURLWithPath: NSTemporaryDirectory()), icon: icon)
        }
        let m = model([
            own(VidRippaTool.toolManifest) { AnyView(VidRipprIconView(size: $0)) }, own(DropZoneTool.toolManifest) { AnyView(DropprIconView(size: $0)) },
            own(ShortcutsPickerTool.toolManifest), own(YTMusicTool.toolManifest), own(AppCleanseTool.toolManifest) { AnyView(DeletrIconView(size: $0)) },
            BrainTool(manifest: ShelfToolManifest(id: "mini", name: "Droppr mini", tagline: "Drop files here, then drag them out", symbol: "tray", accent: .purple, isDropIn: true, isPersonal: true),
                      source: .folder(URL(fileURLWithPath: "/usr/bin")), dataFolder: URL(fileURLWithPath: NSTemporaryDirectory())),
            own(SlopprBrain.manifest) { AnyView(SlopprIconView(size: $0)) }, tool("dev.a", "Cookr", "frying.pan.fill", draft: true),
        ])
        m.allTools.forEach { m.setEnabled($0.id, enabled: true) }
        for id in ["shortcuts", "vidrippa"] { m.allTools.first { $0.id == id }?.availableUpdate = ShelfUpdate([.init(name: id, current: "1.0", latest: "2.0", page: nil)]) }
        for (name, selected, open) in [("tool", "dropzone", false), ("sloppr", "slopper", false), ("update", "shortcuts", false), ("library", "dropzone", false), ("draft", "dev.a", false), ("picker", "slopper", true), ("picker-draft", "dev.a", true), ("picker-left", "dropzone", true)] {
            m.selectTool(id: selected)
            m.toolPickerOpen = open
            m.activeSystemPane = name == "library" ? .library : nil
            if name == "library" { DropInToolManager().remove(try XCTUnwrap(m.allTools.first { $0.id == "mini" }), from: m) }
            let state = PanelState(hasNotch: false, notchSize: .zero)
            state.isOpen = true; state.expanded = true; state.showContent = true; state.bodyHeight = name == "library" ? 560 : 150
            let view = NSHostingView(rootView: ShelfShellView(model: m, state: state, controller: nil, dropInManager: DropInToolManager(), updater: AppUpdater(), onToggleLogin: {}, onShowLog: {}, onOpenToolsFolder: {})
                .environment(\.colorScheme, .dark).background(Color.black))
            view.frame = NSRect(x: 0, y: 0, width: 520, height: name == "library" ? 680 : 260)
            let window = NSWindow(contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = view
            try await Task.sleep(nanoseconds: 600_000_000)
            let rep = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: rep)
            try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: "\(path)/dots-\(name).png"))
            window.close()
        }
    }
}
