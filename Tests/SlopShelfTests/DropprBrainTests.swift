import ShelfCore
import ShelfUI
import SlopWire
import SwiftUI
import XCTest
@testable import DropZoneTool
@testable import ShelfBrains

final class DropprBrainTests: BrainTestCase {
    private func make(idleSeconds: Double = 60) async throws -> BrainTool {
        let tool = builtIn(DropZoneTool.toolManifest, idleSeconds: idleSeconds, match: DropZoneTool.match) { AnyView(DropprIconView(size: $0)) }
        tool.didEnable()
        try await until("first screen", seconds: 10) { tool.status == .running }
        tool.opened(byHand: true)
        return tool
    }
    private func files(_ names: [String]) throws -> [URL] {
        try names.map {
            let url = data.appendingPathComponent($0)
            try Data(repeating: 1, count: 2_000).write(to: url)
            return url
        }
    }
    private func names(_ tool: BrainTool) -> [String] {
        (find(tool) { $0.kind == "grid" }?.children ?? []).compactMap { $0.files?.first.map { ($0 as NSString).lastPathComponent } }
    }

    func testParkRemoveDragKeepAndClear() async throws {
        let tool = try await make(), urls = try files(["a.txt", "b.txt", "c.txt"])
        XCTAssertTrue(shows(tool, "Drop files or folders here"))
        XCTAssertEqual(tool.canHandle(.files([urls[0]])), .preferred(label: "Park \"a.txt\" in Droppr"))
        XCTAssertEqual(tool.canHandle(.text("x")), .none)
        XCTAssertEqual(tool.menuBarItems().count, 0)

        _ = tool.handle(.files(urls))
        try await until("newest first") { names(tool) == ["c.txt", "b.txt", "a.txt"] }
        _ = tool.handle(.files([urls[1], data]))
        try await until("no copies, folders too") { names(tool).count == 4 && shows(tool, "Folder") }
        XCTAssertEqual(button(tool, "Drag All (4)")?.files?.count, 4)
        XCTAssertTrue(shows(tool, "4 items · 6 KB"))
        XCTAssertEqual(tool.menuBarItems().map(\.title), ["Droppr: 4 items staged", "Clear Droppr"])

        // The hover button and right-click menu
        tool.event(try XCTUnwrap(find(tool) { $0.files == [data.path] }).id, "remove")
        try await until("removed") { names(tool) == ["c.txt", "b.txt", "a.txt"] }
        let menu = try XCTUnwrap(find(tool) { $0.files == [urls[2].path] }?.menu)
        XCTAssertEqual(menu.compactMap(\.text), ["Reveal in Finder", "Open", "Share / AirDrop…", "Copy File Path", "Remove from Droppr"])
        tool.event(menu.last!.id, "tap")
        try await until("removed from menu") { names(tool) == ["b.txt", "a.txt"] }

        // Dragging clears, unless kept
        tool.dragEnded(try XCTUnwrap(find(tool) { $0.files == [urls[1].path] }).id, accepted: false)
        tool.dragEnded(try XCTUnwrap(find(tool) { $0.files == [urls[1].path] }).id, accepted: true)
        try await until("dragged one") { names(tool) == ["a.txt"] }
        let keep = try XCTUnwrap(tool.settings.flatMap { find(tool, in: $0) { $0.kind == "toggle" } })
        tool.event(keep.id, "change") { $0.on = true }
        try await until("keep on") { shows(tool, "Keep mode on") }
        tool.dragEnded(try XCTUnwrap(button(tool, "Drag 1 item")).id, accepted: true)
        try await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertEqual(names(tool), ["a.txt"])
        for url in urls { XCTAssertTrue(FileManager.default.fileExists(atPath: url.path), "Originals are never touched") }

        try press(tool, "Clear Droppr (originals untouched)")
        try await until("empty") { shows(tool, "Drop files or folders here") }
    }

    func testListSurvivesCrashFreezeSleepAndQuit() async throws {
        let tool = try await make(idleSeconds: 0.3), urls = try files(["a.txt", "b.txt"])
        _ = tool.handle(.files(urls))
        try await until("parked") { names(tool).count == 2 }
        try await crash(tool)
        XCTAssertEqual(names(tool), ["b.txt", "a.txt"])
        try await checkFreezeAndRestart(tool)
        XCTAssertEqual(names(tool), ["b.txt", "a.txt"])
        NSLog("MEASURED Droppr brain %.1f MB", memoryMB(try XCTUnwrap(tool.brainPID)))

        tool.closed()
        try await until("asleep", seconds: 3) { tool.brainPID == nil }
        XCTAssertEqual(names(tool).count, 2)
        try FileManager.default.removeItem(at: urls[0])
        tool.opened(byHand: true)
        try await until("deleted file dropped from the list") { names(tool) == ["b.txt"] }
        let pid = try XCTUnwrap(tool.brainPID)
        tool.didDisable()
        try await until("gone", seconds: 3) { kill(pid, 0) != 0 }
        XCTAssertEqual(saved("tool.dropzone.stagedPaths") as? [String], [urls[1].path])
    }

    /// Set BRAIN_SNAPSHOTS to a folder to compare the old and new screens.
    func testSnapshots() async throws {
        guard let path = ProcessInfo.processInfo.environment["BRAIN_SNAPSHOTS"] else { throw XCTSkip("Set BRAIN_SNAPSHOTS to run") }
        let tool = try await make(), old = DropZoneTool()
        try await snapshot(tool, "\(path)/droppr-empty-new.png")
        let urls = try files(["A rather long file name for a picture.png", "notes.txt", "report.pdf"]) + [URL(fileURLWithPath: "/System/Applications/Chess.app")]
        old.model.items = []
        try await snapshot(old, "\(path)/droppr-empty-old.png")
        _ = tool.handle(.files(urls))
        old.model.items = urls.reversed().map(StagedFile.init)
        try await until("shown") { names(tool).count == 4 }
        try await snapshot(tool, "\(path)/droppr-new.png")
        try await snapshot(old, "\(path)/droppr-old.png")
    }
}
