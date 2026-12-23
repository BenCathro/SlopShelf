import AppKit
@testable import ShelfCore
import SlopWire
import SwiftUI
import WebKit
import XCTest
@testable import ShelfBrains
@testable import SlopperTool

/// Uses a stand-in agent app, Bin and clipboard, so no real agent is opened and nothing of the user's is touched.
final class SlopprBrainTests: BrainTestCase {
    private let board = NSPasteboard(name: .init("slopshelf-test-\(getpid())"))
    private lazy var manager = BrainToolManager(dataRoot: support.appendingPathComponent("ToolData"))
    private var support: URL { data.appendingPathComponent("Library/Application Support/SlopShelf") }
    private var installed: URL { support.appendingPathComponent("Tools") }
    private var drafts: URL { support.appendingPathComponent("Drafts") }
    private var bin: URL { data.appendingPathComponent("Bin") }
    private var shelf = StandInShelf()

    /// Compiled drafts go in the real Caches folder, so take away any this test added. Tests run side by side, so each needs its own idea.
    private let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("SlopShelf")
    private var cachedBefore: [String] = []

    override func setUp() async throws {
        try await super.setUp()
        shelf = StandInShelf()
        cachedBefore = names(caches)
    }
    override func tearDown() async throws {
        let mine = names(drafts).map { "draft-\($0)" } + names(installed) + names(bin).map { "draft-" + $0.dropFirst(37) }
        manager.stopAll()
        try await super.tearDown()
        for name in Set(mine).subtracting(cachedBefore) { try? FileManager.default.removeItem(at: caches.appendingPathComponent(name)) }
        board.clearContents()
    }

    private func make(agent: Bool = true, idleSeconds: Double = 60) async throws -> BrainTool {
        let agents = data.appendingPathComponent("Agents")
        for folder in [agents, bin, installed] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        if agent {
            // Only ever looked for: Sloppr notes that it would have opened it
            try FileManager.default.createDirectory(at: agents.appendingPathComponent("Codex.app/Contents"), withIntermediateDirectories: true)
            let info = ["CFBundleIdentifier": "local.slopshelf.test-agent.\(UUID().uuidString)", "CFBundleExecutable": "run", "CFBundlePackageType": "APPL", "LSUIElement": "1"]
            try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: agents.appendingPathComponent("Codex.app/Contents/Info.plist"))
        }
        let tool = builtIn(SlopprBrain.manifest, idleSeconds: idleSeconds, env: ["SLOPSHELF_TEST_AGENTS": agents.path, "SLOPSHELF_TEST_BIN": bin.path])
        tool.previews = ToolPreviews(manager: manager, dataRoot: support.appendingPathComponent("ToolData"))
        shelf.reload = { [manager, installed] in _ = manager.loadInstalled(from: installed) }
        shelf.reload()
        tool.host = shelf
        tool.didEnable()
        try await until("first screen", seconds: 10) { tool.status == .running }
        tool.opened(byHand: true)
        return tool
    }
    private func type(_ tool: BrainTool, _ text: String) throws { tool.event(try XCTUnwrap(find(tool) { $0.kind == "textbox" }).id, "change") { $0.text = text } }
    private func ready(_ tool: BrainTool, _ title: String) -> Bool { button(tool, title).map { $0.disabled != true } ?? false }
    private func names(_ folder: URL) -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { !$0.hasPrefix(".") }.sorted() }
    private var timesOpened: Int { ((try? String(contentsOf: data.appendingPathComponent("opened"), encoding: .utf8)) ?? "").split(separator: "\n").count }
    private func screen(_ tool: BrainTool?) -> String { texts(tool?.main).joined(separator: "|") }
    private func code(_ text: String) -> String { "import Foundation\n@main final class T: SlopTool { @Saved(\"n\") var n = 0\nvar body: [UI] { Text(\"\(text) \\(n)\"); Button(\"Add\") { self.n += 1 }; Button(\"Freeze\") { while true { sleep(1) } } } }" }

    private func startDraft(_ tool: BrainTool, _ idea: String) async throws -> URL {
        try type(tool, idea)
        try await until("can hand over") { ready(tool, "Hand Over") && tool.keepsOpen }
        try press(tool, "Hand Over")
        try await until("draft") { button(tool, "Keep") != nil }
        return drafts.appendingPathComponent(try XCTUnwrap(names(drafts).first))
    }

    func testTheExampleCanBeTriedThenKept() async throws {
        let tool = try await make()
        try press(tool, "Try the Example")
        try await until("preview", seconds: 60) { self.screen(self.tools.first { $0.id == "draft-cookr" } ?? tool.previews?.current).contains("Pick up to four") }
        XCTAssertNil(button(tool, "Open Codex"))
        XCTAssertEqual(names(drafts), ["cookr"])
        try press(tool, "Keep")
        try await until("asked about its permissions") { shelf.asked == 1 }
        XCTAssertEqual(names(installed), [])
        try await until("ready again") { ready(tool, "Keep") }
        shelf.answer = true
        try press(tool, "Keep")
        try await until("kept") { names(installed) == ["cookr"] }
        XCTAssertEqual(DropInToolFiles.manifest(in: installed.appendingPathComponent("cookr"))?.permissions?.count, 4)
    }

    func testProjectsGetTheExampleButKeptToolsDoNot() async throws {
        let tool = try await make()
        let folder = try await startDraft(tool, "Water my plants \(UUID().uuidString.prefix(5))")
        XCTAssertTrue(names(folder.appendingPathComponent("Example")).contains("Extras.swift"))
        try code("Plants").write(to: folder.appendingPathComponent("Tool.swift"), atomically: true, encoding: .utf8)
        try press(tool, "Keep")
        try await until("kept") { !names(installed).isEmpty }
        XCTAssertEqual(names(installed.appendingPathComponent(folder.lastPathComponent)), ["Tool.swift", "tool.json"])
        XCTAssertEqual(shelf.asked, 0, "Nothing to warn about")
    }

    func testRequestIsHandedOverThenKeptChangedAndUndone() async throws {
        let tool = try await make()
        let folder = try await startDraft(tool, "Count my \"cups\" of tea"), id = folder.lastPathComponent
        try await until("agent opened", seconds: 10) { timesOpened == 1 }
        XCTAssertTrue(board.string(forType: .string)?.contains("BRIEF.md and GUIDE.md in \(folder.path)") == true)
        XCTAssertFalse(tool.keepsOpen, "Nothing is half typed any more")
        XCTAssertNil(find(tool) { $0.kind == "textbox" }, "The rest of the chat is with the agent")
        let brief = try String(contentsOf: folder.appendingPathComponent("BRIEF.md"), encoding: .utf8)
        for part in ["> Count my \"cups\" of tea", "checklist in this chat", "- Playr"] { XCTAssertTrue(brief.contains(part), part) }
        // The check in the brief is what the agent will run, so it has to work as written
        let command = try XCTUnwrap(brief.components(separatedBy: "```").dropFirst().first)
        try await ProcessRunner.run(URL(fileURLWithPath: "/bin/zsh"), ["-c", command.trimmingCharacters(in: .whitespacesAndNewlines)], logCategory: "Test")

        let previews = try XCTUnwrap(tool.previews)
        try await until("starter") { screen(previews.current).contains("Waiting for your agent") }
        let file = folder.appendingPathComponent("Tool.swift"), json = folder.appendingPathComponent("tool.json")
        try "nonsense(".write(to: file, atomically: true, encoding: .utf8)
        try await until("problem shown") { previews.current?.buildProblem != nil }
        XCTAssertNotNil(previews.current?.main, "The working version stays up")
        try code("Cups:").write(to: file, atomically: true, encoding: .utf8)
        try await until("new version") { screen(previews.current).contains("Cups: 0") }
        try press(try XCTUnwrap(previews.current), "Add")
        try await until("used") { screen(previews.current).contains("Cups: 1") }
        // The id isn't the agent's to choose
        try String(contentsOf: json, encoding: .utf8).replacingOccurrences(of: "\"\(id)\"", with: "\"../../evil\"").write(to: json, atomically: true, encoding: .utf8)

        let draft = try XCTUnwrap(previews.current?.brainPID)
        try press(tool, "Keep")
        try await until("kept") { shelf.opened == [id] && names(drafts).isEmpty }
        XCTAssertNil(previews.current)
        try await until("draft stopped", seconds: 3) { kill(draft, 0) != 0 }
        XCTAssertEqual(manager.installed.map(\.id), [id])
        XCTAssertEqual(names(installed.appendingPathComponent(id)), ["Tool.swift", "tool.json"])
        let state = try JSONDecoder().decode([String: Data].self, from: Data(contentsOf: support.appendingPathComponent("ToolData/\(id)/saved.json")))
        XCTAssertEqual(state["n"], Data("1".utf8), "What was set up while trying it comes along")

        // Changing it starts with a request too, and saves a copy only once that is sent
        tool.request(id)
        try await until("asks what to change") { find(tool) { $0.detail == "What should change?" } != nil }
        XCTAssertTrue(DropInToolHistory.listSnapshots(toolID: id, baseRoot: support.appendingPathComponent(ShelfPaths.toolHistory.lastPathComponent)).isEmpty)
        try type(tool, "Call them mugs")
        try await until("can hand over") { ready(tool, "Hand Over") }
        try press(tool, "Hand Over")
        try await until("changing") { button(tool, "Undo Changes") != nil }
        try await until("agent opened again", seconds: 10) { timesOpened == 2 }
        let live = installed.appendingPathComponent(id)
        XCTAssertTrue(try String(contentsOf: live.appendingPathComponent("BRIEF.md"), encoding: .utf8).contains("> Call them mugs"))
        try code("Mugs:").write(to: live.appendingPathComponent("Tool.swift"), atomically: true, encoding: .utf8)
        try await until("change shown") { screen(previews.current).contains("Mugs:") }
        XCTAssertTrue(previews.current === manager.installed.first)

        shelf.answer = false
        try press(tool, "Undo Changes")
        try await until("asked") { shelf.asked == 1 && ready(tool, "Undo Changes") }
        XCTAssertTrue(try String(contentsOf: live.appendingPathComponent("Tool.swift"), encoding: .utf8).contains("Mugs"), "Cancel changes nothing")
        shelf.answer = true
        try press(tool, "Undo Changes")
        try await until("undone") { button(tool, "Change") != nil }
        XCTAssertTrue(try String(contentsOf: live.appendingPathComponent("Tool.swift"), encoding: .utf8).contains("Cups"))
        XCTAssertEqual(names(installed), [id])
        XCTAssertEqual(names(bin).count, 2)
    }

    func testCrashAndFreezeKeepTheDraftAndThePreview() async throws {
        let tool = try await make()
        let folder = try await startDraft(tool, "Egg timer")
        let previews = try XCTUnwrap(tool.previews)
        try code("Tea").write(to: folder.appendingPathComponent("Tool.swift"), atomically: true, encoding: .utf8)
        try await until("preview") { screen(previews.current).contains("Tea 0") }
        let preview = try XCTUnwrap(previews.current), pid = preview.brainPID

        try await crash(tool)
        XCTAssertNotNil(button(tool, "Keep"), "Back at the same draft")
        XCTAssertTrue(previews.current === preview && preview.brainPID == pid, "Sloppr crashing doesn't touch the preview")
        try await checkFreezeAndRestart(tool)
        XCTAssertTrue(previews.current === preview && preview.brainPID == pid)

        // The other way round
        let sloppr = tool.brainPID
        kill(try XCTUnwrap(preview.brainPID), SIGSEGV)
        try await until("preview back", seconds: 5) { preview.brainPID != pid && preview.status == .running }
        try press(preview, "Freeze")
        try await until("preview stuck", seconds: 8) { preview.status == .notResponding }
        XCTAssertEqual(tool.brainPID, sloppr)
        XCTAssertEqual(tool.status, .running)

        // Even stuck, it can be thrown away
        shelf.answer = true
        let stuck = try XCTUnwrap(preview.brainPID)
        try press(tool, "Discard")
        try await until("discarded") { find(tool) { $0.detail == "What should your tool do?" } != nil }
        XCTAssertEqual(names(bin).count, 1)
        XCTAssertTrue(names(drafts).isEmpty)
        try await until("stuck one gone", seconds: 5) { kill(stuck, 0) != 0 }
    }

    func testQuitStopsSlopprAndThePreview() async throws {
        let tool = try await make()
        _ = try await startDraft(tool, "Nap timer")
        let previews = try XCTUnwrap(tool.previews)
        try await until("preview") { previews.current?.status == .running }
        let pids = [try XCTUnwrap(tool.brainPID), try XCTUnwrap(previews.current?.brainPID)]
        tool.didDisable()
        try await until("both gone", seconds: 3) { pids.allSatisfy { kill($0, 0) != 0 } }
        tool.didEnable()
        try await until("same draft again") { tool.status == .running && previews.current?.status == .running && button(tool, "Keep") != nil }
    }

    private func webTool(in folder: URL, id: String, name: String, page: String) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try #"{"id":"\#(id)","name":"\#(name)","version":"1.0.0","tagline":"","symbol":"star","kind":"web","entrypoint":"index.html"}"#
            .write(to: folder.appendingPathComponent("tool.json"), atomically: true, encoding: .utf8)
        try page.write(to: folder.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
    }

    /// Tools made before Swift ones must still be listed, tried, kept, changed and undone.
    func testOlderWebDraftsAndToolsStillWork() async throws {
        seed("tool.slopper.selectedDesktopApp", "codex")
        try webTool(in: drafts.appendingPathComponent("old-recorder"), id: "old-recorder", name: "Recorder", page: "one")
        let tool = try await make()
        try press(tool, "Open")
        try await until("draft") { shows(tool, "This is a web tool") }
        XCTAssertNil(tool.previews?.current)
        try press(tool, "Show on Shelf")
        try await until("on the shelf") { shelf.testing == ["old-recorder"] && shelf.opened == [DropInTool.devToolID(forDraftID: "old-recorder")] }
        try press(tool, "Copy the request, for a new chat")
        try await until("copied") { board.string(forType: .string)?.contains("SLOP_BRIEF.md") == true }

        try press(tool, "Keep")
        try await until("kept") { shelf.opened.last == "old-recorder" && names(drafts).isEmpty }
        XCTAssertEqual(shelf.testing, [])
        let live = installed.appendingPathComponent("old-recorder")
        XCTAssertEqual(names(installed), ["old-recorder"])

        tool.request("old-recorder")
        try await until("asks") { find(tool) { $0.detail == "What should change?" } != nil }
        try type(tool, "Bigger button")
        try await until("can hand over") { ready(tool, "Hand Over") }
        try press(tool, "Hand Over")
        try await until("changing") { button(tool, "Undo Changes") != nil }
        try await until("agent opened", seconds: 10) { timesOpened == 1 }
        XCTAssertTrue(try String(contentsOf: live.appendingPathComponent("SLOP_BRIEF.md"), encoding: .utf8).hasSuffix("> Bigger button\n"))
        try "two".write(to: live.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
        shelf.answer = true
        try press(tool, "Undo Changes")
        try await until("undone") { button(tool, "Change") != nil }
        XCTAssertEqual(try String(contentsOf: live.appendingPathComponent("index.html"), encoding: .utf8), "one")
    }

    func testWebDraftNeverReplacesAnotherToolWithoutAsking() async throws {
        try webTool(in: drafts.appendingPathComponent("second"), id: "first", name: "Second", page: "new")
        try webTool(in: installed.appendingPathComponent("first"), id: "first", name: "First", page: "mine")
        let tool = try await make()
        let page = installed.appendingPathComponent("first/index.html")
        try press(tool, "Open")
        try await until("draft") { button(tool, "Keep") != nil }
        try press(tool, "Keep")
        try await until("asked") { shelf.asked == 1 && ready(tool, "Keep") }
        XCTAssertEqual(try String(contentsOf: page, encoding: .utf8), "mine")
        XCTAssertEqual(names(drafts), ["second"])
    }

    /// The page is a separate program. One that keeps stopping must not be restarted for ever.
    func testCrashedWebPageComesBack() async throws {
        let folder = installed.appendingPathComponent("page")
        try webTool(in: folder, id: "page", name: "Page", page: "<title>hello</title>")
        let tool = DropInTool(definition: try XCTUnwrap(DropInToolFiles.manifest(in: folder)), folderURL: folder)
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: -5000, y: 0, width: 460, height: 300), styleMask: [], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: tool.makeView())
        window.orderBack(nil)
        defer { window.close() }
        func web(_ v: NSView?) -> WKWebView? { (v as? WKWebView) ?? v?.subviews.lazy.compactMap { web($0) }.first }
        func page() -> Int32 { (web(window.contentView)?.value(forKey: "_webProcessIdentifier") as? Int32) ?? 0 }
        var last: Int32 = 0
        for n in 1...3 {
            try await until("page \(n)", seconds: 10) { page() > 1 && page() != last && web(window.contentView)?.title == "hello" }
            last = page()
            kill(last, SIGKILL)
            try await until("noticed \(n)", seconds: 10) { tool.webErrorText.contains(n < 3 ? "was restarted" : "keeps stopping") && page() != last }
        }
    }

    /// A crash or a sleep mustn't lose what was being typed.
    func testTypingSurvivesACrash() async throws {
        let tool = try await make()
        try type(tool, "A half finished ide")
        try await until("saved") { tool.keepsOpen }
        try await crash(tool)
        XCTAssertEqual(find(tool) { $0.kind == "textbox" }?.text, "A half finished ide")
    }

    func testNoAgentOffersGuidesAndCopies() async throws {
        let tool = try await make(agent: false)
        XCTAssertTrue(shows(tool, "No coding agent found"))
        XCTAssertNotNil(button(tool, "Agent Apps"))
        XCTAssertNotNil(button(tool, "Free Local Agent"))
        XCTAssertTrue(texts(tool.settings).contains("Setup Guides"))
        try type(tool, "Tea timer")
        try await until("can copy") { ready(tool, "Copy Request") }
        try press(tool, "Copy Request")
        try await until("copied") { shows(tool, "Copied.") && board.string(forType: .string)?.contains("BRIEF.md") == true }
        XCTAssertNil(find(tool) { ($0.text ?? "").hasPrefix("Open ") })
        XCTAssertEqual(timesOpened, 0)
    }

    func testAnotherAgentCanBeChosen() async throws {
        let tool = try await make()
        let choice = try XCTUnwrap(find(tool) { $0.kind == "choice" })
        XCTAssertEqual(choice.text, "Codex")
        tool.event(try XCTUnwrap(choice.children?.last).id, "tap")
        try await until("chosen") { button(tool, "Copy Request") != nil }
    }

    func testGuidesMentionWhatSwiftToolsNeed() throws {
        let mac = SlopperEngine.hardwareProfile()
        for url in [SlopperEngine.cloudSetupGuideURL(swiftTools: true), SlopperEngine.localSetupGuideURL(hardware: mac, swiftTools: true)] {
            let text = try XCTUnwrap(URLComponents(url: try XCTUnwrap(url), resolvingAgainstBaseURL: false)?.queryItems?.last?.value)
            XCTAssertTrue(text.contains("xcode-select --install"))
            XCTAssertFalse(text.contains("HTML/JS") || text.contains("Re-scan"))
        }
        XCTAssertFalse(try XCTUnwrap(SlopperEngine.cloudSetupGuideURL()).absoluteString.contains("xcode-select"), "The everyday Sloppr is unchanged")
    }

    /// Set BRAIN_SNAPSHOTS to a folder to save pictures.
    func testSnapshots() async throws {
        guard let path = ProcessInfo.processInfo.environment["BRAIN_SNAPSHOTS"] else { throw XCTSkip("Set BRAIN_SNAPSHOTS to run") }
        let bare = try await make(agent: false)
        try await snapshot(bare, "\(path)/sloppr-setup.png")
        bare.didDisable()
        let tool = try await make()
        try await until("agent") { button(tool, "Hand Over") != nil || find(tool) { $0.kind == "choice" } != nil }
        try type(tool, "A tool that counts how many cups of tea I've had today and tells me to stop when I reach six, then starts again in the morning")
        try await until("typed") { ready(tool, "Hand Over") }
        try await snapshot(tool, "\(path)/sloppr-home.png")
        try press(tool, "Hand Over")
        try await until("draft") { button(tool, "Keep") != nil }
        let folder = drafts.appendingPathComponent(try XCTUnwrap(names(drafts).first))
        try code("Cups of tea:").write(to: folder.appendingPathComponent("Tool.swift"), atomically: true, encoding: .utf8)
        try await until("preview") { screen(tool.previews?.current).contains("Cups of tea") }
        try await snapshot(tool, "\(path)/sloppr-building.png")
        try press(tool, "Keep")
        try await until("kept") { !shelf.opened.isEmpty }
        tool.request(shelf.opened[0])
        try await until("change") { find(tool) { $0.detail == "What should change?" } != nil }
        try await snapshot(tool, "\(path)/sloppr-change.png")
    }
}

@MainActor final class StandInShelf: ShelfHostContext {
    var reload: () -> Void = {}
    var opened: [String] = []
    var answer = false
    var asked = 0
    var whileAsking: () -> Void = {}
    var testing: [String] = []
    func setDraftTestingInShelf(draftID: String, enabled: Bool) { testing = enabled ? [draftID] : [] }
    var isShelfOpen: Bool { true }
    func isToolVisible(_ id: String) -> Bool { true }
    var activePanelWindow: NSWindow? { nil }
    var activeHostScreen: NSScreen? { nil }
    var soundEnabled: Bool { false }
    func setHold(_ held: Bool) {}
    func releaseHold(for seconds: Double) {}
    func closeShelfNow() {}
    func openTool(id: String, byHand: Bool) { opened.append(id) }
    func openToolSettings(id: String) {}
    func notifyClosedShelf(toolID: String, badge: ShelfBadge, message: String) {}
    func showFeedback(prefillTitle: String?, prefillDetails: String?, toolID: String?) {}
    func reloadDropInTools() { reload() }
    func updateMenuBarSummary() {}
    func confirmModal(title: String, message: String, confirmTitle: String, cancelTitle: String) -> Bool { asked += 1; return answer }
    func confirmModalKeepingShelfOpen(title: String, message: String, confirmTitle: String, cancelTitle: String) -> Bool { asked += 1; whileAsking(); return answer }
    func alertModal(title: String, message: String) {}
}
