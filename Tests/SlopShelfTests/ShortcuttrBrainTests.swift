import ShelfCore
import SlopWire
import SwiftUI
import XCTest
@testable import ShelfBrains
@testable import ShortcutsPickerTool

/// Uses a stand-in for Apple's `shortcuts` command, so the user's own shortcuts are never listed or run.
final class ShortcuttrBrainTests: BrainTestCase {
    private var marker = ""

    private func make(idleSeconds: Double = 60) async throws -> BrainTool {
        marker = "7\(Int.random(in: 100_000...999_999))"
        let cli = data.appendingPathComponent("shortcuts")
        try """
        #!/bin/sh
        case "$1 $2" in
        "list --folders") echo Work; echo Home;;
        "list -f") echo "Resize Image"; echo "Slow One";;
        "list ") i=1; echo "Resize Image"; echo "Slow One"; echo "Broken One"; while [ $i -le 27 ]; do echo "Extra $i"; i=$((i+1)); done;;
        "run Slow One") sleep \(marker) & wait;;
        "run Broken One") echo "Error: It broke" >&2; exit 1;;
        run*) shift 2; while [ $# -gt 0 ]; do case "$1" in -i) in="$in $(basename "$2") $(head -c 40 "$2")";; -o) out="$2";; esac; shift; done; echo "Got:$in" > "$out";;
        esac
        """.write(to: cli, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: cli.path)
        let tool = builtIn(ShortcutsPickerTool.toolManifest, idleSeconds: idleSeconds, env: ["SLOPSHELF_SHORTCUTS_CLI": cli.path], match: ShortcutsPickerTool.match)
        tool.didEnable()
        try await until("first screen", seconds: 10) { tool.status == .running }
        tool.opened(byHand: true)
        try await until("list", seconds: 10) { names(tool).count == 24 }
        return tool
    }
    private func names(_ tool: BrainTool) -> [String] {
        (find(tool) { $0.kind == "grid" }?.children ?? []).compactMap { texts($0).first }
    }
    private func card(_ tool: BrainTool, _ name: String) throws -> SlopNode {
        try XCTUnwrap(find(tool) { $0.kind == "grid" }?.children?.first { texts($0).first == name }, name)
    }
    private func run(_ tool: BrainTool, _ name: String) throws {
        let c = try card(tool, name)
        tool.event(try XCTUnwrap(find(tool, in: c) { $0.kind == "row" && $0.live == true }).id, "tap")
    }

    func testListSearchFoldersAndPins() async throws {
        let tool = try await make()
        XCTAssertTrue(shows(tool, "Showing 24 of 30"))
        XCTAssertEqual(tool.canHandle(.text("x")), .fallback(label: "Pass text to a Shortcut"))

        let box = try XCTUnwrap(find(tool) { $0.kind == "textbox" })
        tool.event(box.id, "change") { $0.text = "extra 2" }
        try await until("search") { names(tool) == ["Extra 2"] + (20...27).map { "Extra \($0)" } && tool.keepsOpen }
        tool.event(box.id, "change") { $0.text = "zzz" }
        try await until("no match") { shows(tool, "No shortcuts match “zzz”.") }
        tool.event(box.id, "change") { $0.text = "" }
        try await until("all again") { names(tool).count == 24 && !tool.keepsOpen }

        try press(tool, "Work")
        try await until("folder") { names(tool) == ["Resize Image", "Slow One"] }
        XCTAssertNil(button(tool, "Pinned"))
        tool.event(try XCTUnwrap(find(tool, in: try card(tool, "Slow One")) { $0.kind == "iconbutton" }).id, "tap")
        try await until("pinned") { button(tool, "Pinned") != nil }
        XCTAssertEqual(tool.menuBarItems().map(\.title), ["Run Shortcut: Slow One"])
        try press(tool, "All")
        try await until("pins first") { names(tool).first == "Slow One" && names(tool).count == 24 }
        let menu = try XCTUnwrap(try card(tool, "Slow One").menu)
        XCTAssertEqual(menu.compactMap(\.text), ["Run (Headless CLI)", "Run in Shortcuts App (Interactive)", "Unpin", "Edit in Shortcuts"])
        tool.event(menu[3].id, "tap")
        try await until("unpinned") { button(tool, "Pinned") == nil && names(tool).first == "Resize Image" }
    }

    func testInputOutputErrorAndCancel() async throws {
        let tool = try await make()
        _ = tool.handle(.text("hello"))
        try await until("staged") { shows(tool, "Input text: hello") && tool.keepsOpen }
        try run(tool, "Resize Image")
        try await until("text passed on") { shows(tool, "Got:") && shows(tool, "hello") && !shows(tool, "Input text") }
        try press(tool, "Copy output")
        try await until("copied") { find(tool) { $0.symbol == "checkmark" } != nil }

        let file = data.appendingPathComponent("photo.txt")
        try "pixels".write(to: file, atomically: true, encoding: .utf8)
        _ = tool.handle(.files([file]))
        try await until("file staged") { shows(tool, "Input: photo.txt") }
        try run(tool, "Resize Image")
        try await until("file passed on") { shows(tool, "Got: photo.txt pixels") }

        try run(tool, "Broken One")
        try await until("error") { shows(tool, "“Broken One” failed: Error: It broke") && tool.badge == nil }
        XCTAssertEqual(find(tool) { $0.kind == "banner" }?.report, true)
        tool.event(try XCTUnwrap(find(tool) { $0.kind == "banner" }).id, "tap")
        try await until("dismissed") { !shows(tool, "failed") }

        try run(tool, "Slow One")
        try await until("running") { shows(tool, "Running “Slow One”") && helperRunning(marker) && tool.hasActiveWork && tool.menuBarTitle == "Slow One" }
        try press(tool, "Cancel running shortcut")
        try await until("cancelled", seconds: 3) { !shows(tool, "Running") && !helperRunning(marker) && !tool.hasActiveWork && tool.badge == nil }
        XCTAssertFalse(shows(tool, "failed"))
    }

    func testCrashFreezeAndQuitWhileRunning() async throws {
        let tool = try await make()
        try run(tool, "Slow One")
        try await until("running") { helperRunning(marker) }
        try await crash(tool)
        try await until("helper stopped", seconds: 3) { !helperRunning(marker) }
        // Opening it refreshes the list, which mustn't take the message away
        try await Task.sleep(nanoseconds: 700_000_000)
        XCTAssertTrue(shows(tool, "“Slow One” was stopped before it finished."))
        XCTAssertEqual(names(tool).count, 24)
        XCTAssertFalse(tool.hasActiveWork)

        try run(tool, "Slow One")
        try await until("running again") { helperRunning(marker) }
        try await checkFreezeAndRestart(tool)
        try await until("helper stopped again", seconds: 3) { !helperRunning(marker) }

        try run(tool, "Slow One")
        try await until("running a third time") { helperRunning(marker) }
        tool.didDisable()
        try await until("nothing left after quitting", seconds: 3) { !helperRunning(marker) }
        tool.didEnable()
        try await until("back", seconds: 5) { tool.status == .running }
        XCTAssertFalse(shows(tool, "was stopped"), "Quitting isn't a crash")
    }

    /// Ending a stuck tool from Activity Monitor must bring it back without pressing Restart.
    func testEndingAFrozenToolBringsItBack() async throws {
        let tool = try await make()
        let stuck = try XCTUnwrap(tool.brainPID)
        kill(stuck, SIGSTOP)
        tool.opened(byHand: true)
        try await until("freeze noticed", seconds: 8) { tool.status == .notResponding }
        kill(stuck, SIGKILL)
        try await until("back", seconds: 5) { tool.status == .running && tool.brainPID != nil && tool.brainPID != stuck }
        XCTAssertEqual(names(tool).count, 24)
    }

    func testSleepsReadyAndRunsFromTheMenuBar() async throws {
        let tool = try await make(idleSeconds: 0.3)
        tool.event(try XCTUnwrap(find(tool, in: try card(tool, "Slow One")) { $0.kind == "iconbutton" }).id, "tap")
        try await until("pinned") { tool.menuBarItems().count == 1 }
        NSLog("MEASURED Shortcuttr brain %.1f MB", memoryMB(try XCTUnwrap(tool.brainPID)))
        tool.closed()
        try await until("asleep", seconds: 5) { tool.brainPID == nil }
        XCTAssertEqual(names(tool).count, 24)
        let item = tool.menuBarItems()[0]
        _ = item.target?.perform(item.action, with: item)
        try await until("ran from the menu bar while asleep", seconds: 5) { helperRunning(marker) }
        try await Task.sleep(nanoseconds: 800_000_000)
        XCTAssertTrue(helperRunning(marker), "Not put to sleep while a shortcut runs")
    }

    func testSnapshots() async throws {
        guard let path = ProcessInfo.processInfo.environment["BRAIN_SNAPSHOTS"] else { throw XCTSkip("Set BRAIN_SNAPSHOTS to run") }
        let tool = try await make(), old = ShortcutsPickerTool()
        old.model.pinnedNames = []
        old.model.allShortcuts = ["Resize Image", "Slow One", "Broken One"].map(ShortcutEntry.init) + (1...27).map { ShortcutEntry(name: "Extra \($0)") }
        old.model.folders = ["Work", "Home"]
        old.model.recomputeVisible()
        _ = tool.handle(.text("hello"))
        try run(tool, "Resize Image")
        try await until("output") { shows(tool, "Got:") }
        _ = tool.handle(.text("some text"))
        try run(tool, "Slow One")
        try await until("running") { shows(tool, "Running") && shows(tool, "Input text") }
        old.model.stagedText = "some text"
        old.model.runningName = "Slow One"
        try await snapshot(tool, "\(path)/shortcuttr-new.png")
        try await snapshot(old, "\(path)/shortcuttr-old.png")
    }
}
