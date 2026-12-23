import AppKit
import ShelfCore
import ShelfUI
import SlopWire
import SwiftUI
import XCTest
@testable import AppCleanseTool
@testable import ShelfBrains

/// Deletes only an app and files made here, inside a throwaway home folder, with a folder standing in for the Bin.
final class DeletrBrainTests: BrainTestCase {
    private var appName = "", bundleID = "", app: URL!, bin: URL!, admin: URL!
    private var fm: FileManager { .default }
    private var store: URL { data.appendingPathComponent("Library/Application Support/SlopShelf/Deletr") }
    private var files: [String: URL] {
        ["app": app, "caches": data.appendingPathComponent("Library/Caches/\(bundleID)"), "support": data.appendingPathComponent("Library/Application Support/\(appName)"),
         "logs": data.appendingPathComponent("Library/Logs/\(appName)"), "locked": data.appendingPathComponent("Library/Preferences/\(bundleID).plist")]
    }
    private func exists(_ key: String) -> Bool { fm.fileExists(atPath: files[key]!.path) }
    private var present: Set<String> { Set(files.keys.filter(exists)) }
    private var binned: Int { ((try? fm.contentsOfDirectory(atPath: bin.path)) ?? []).count }

    private func makeApp() throws {
        appName = "Zzthrow\(Int.random(in: 100_000...999_999))"
        bundleID = "test.\(appName.lowercased()).main"
        app = data.appendingPathComponent("Applications/\(appName).app")
        bin = data.appendingPathComponent("Stand-in Bin")
        admin = data.appendingPathComponent("admin")
        try fm.createDirectory(at: bin, withIntermediateDirectories: true)
        try fm.createDirectory(at: app.appendingPathComponent("Contents/MacOS"), withIntermediateDirectories: true)
        let info: NSDictionary = ["CFBundleIdentifier": bundleID, "CFBundleName": appName, "CFBundleExecutable": appName, "CFBundlePackageType": "APPL", "LSUIElement": true]
        try info.write(to: app.appendingPathComponent("Contents/Info.plist"))
        for key in ["caches", "support", "logs"] {
            try fm.createDirectory(at: files[key]!, withIntermediateDirectories: true)
            try Data(repeating: 7, count: 9_000).write(to: files[key]!.appendingPathComponent("data.bin"))
        }
        try fm.createDirectory(at: files["locked"]!.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: files["locked"]!)
        // A file the user can't change can only be deleted with admin approval
        try fm.setAttributes([.posixPermissions: 0o444], ofItemAtPath: files["locked"]!.path)
        try answerAdmin("rm -f '\(files["locked"]!.path)'")
    }
    private func answerAdmin(_ script: String) throws {
        try "#!/bin/sh\n\(script)\n".write(to: admin, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: admin.path)
    }

    private func make(wait: Double = 0) async throws -> BrainTool {
        try makeApp()
        let tool = builtIn(AppCleanseTool.toolManifest, env: ["SLOPSHELF_TEST_BIN": bin.path, "SLOPSHELF_TEST_ADMIN": admin.path, "SLOPSHELF_TEST_BIN_WAIT": "\(wait)"],
                           match: AppCleanseTool.match) { AnyView(DeletrIconView(size: $0)) }
        tool.didEnable()
        try await until("first screen", seconds: 10) { tool.status == .running }
        tool.opened(byHand: true)
        return tool
    }
    private func row(_ tool: BrainTool, _ file: String) -> SlopNode? {
        find(tool) { $0.kind == "card" && $0.children?.first?.children?.first.map { n in n.kind == "iconbutton" && n.text?.hasSuffix(" \(file)") == true } == true }
    }
    private func tick(_ tool: BrainTool, _ file: String) throws { tool.event(try XCTUnwrap(row(tool, file)?.children?.first?.children?.first, file).id, "tap") }
    private var deleteButton: (BrainTool) -> SlopNode? { { [self] tool in find(tool) { $0.kind == "button" && $0.symbol == "trash.fill" } } }

    /// Scans, then checks nothing outside the throwaway folder is listed.
    private func scan(_ tool: BrainTool, also extra: [URL] = []) async throws {
        _ = tool.handle(.files([app]))
        try await until("scan", seconds: 40) { deleteButton(tool) != nil && shows(tool, appName) }
        // Its home is the throwaway folder, which it shows as "~". The names are random, so they exist nowhere else.
        let listed = texts(tool.main).compactMap { t in AppArtifactCategory.allCases.first { t.hasPrefix("\($0.rawValue) · ") }.map { String(t.dropFirst($0.rawValue.count + 3)) } }
        let mine = (files.values + extra).map { "~" + $0.path.dropFirst(data.path.count) }
        guard Set(listed) == Set(mine), listed.count == mine.count else {
            XCTFail("Something unexpected is listed: \(listed)")
            throw ShelfError("Stopped before deleting anything")
        }
    }

    func testRunningAppIsQuitAndPermanentItemsAreOptional() async throws {
        let tool = try await make()
        // A real running app, to check it is asked to quit
        try await ProcessRunner.run(URL(fileURLWithPath: "/usr/bin/xcrun"), ["swiftc", "-o", app.appendingPathComponent("Contents/MacOS/\(appName)").path, {
            let source = data.appendingPathComponent("main.swift")
            try "import AppKit\nNSApplication.shared.setActivationPolicy(.accessory)\nNSApplication.shared.run()\n".write(to: source, atomically: true, encoding: .utf8)
            return source.path
        }()])
        let running = try await NSWorkspace.shared.openApplication(at: app, configuration: { let c = NSWorkspace.OpenConfiguration(); c.activates = false; return c }())
        defer { running.forceTerminate() }

        XCTAssertEqual(tool.canHandle(.files([app])), .exact(label: "Delete \(appName) with Deletr"))
        XCTAssertEqual(tool.canHandle(.files([bin])), .none)
        try await scan(tool)
        XCTAssertTrue(shows(tool, "Running"))
        XCTAssertTrue(tool.keepsOpen)
        XCTAssertEqual(deleteButton(tool)?.text, "Cleanse (5) · 1 Permanent")
        XCTAssertTrue(shows(tool, "“\(bundleID).plist” will be permanently deleted, not moved to the Bin."))

        // Untick the permanent one
        try tick(tool, "\(bundleID).plist")
        try await until("no longer permanent") { deleteButton(tool)?.text == "Move to Bin (4)" && !shows(tool, "will be permanently deleted") }
        tool.event(try XCTUnwrap(deleteButton(tool)).id, "tap")
        try await until("done, and the app was quit", seconds: 10) { shows(tool, "Cleansed 4 items") && running.isTerminated }
        XCTAssertEqual(present, ["locked"])
    }

    func testBackgroundProgramIsStoppedAndHiddenFolderIsLeft() async throws {
        let tool = try await make()
        let helper = app.appendingPathComponent("Contents/Helpers/odd-helper")
        try fm.createDirectory(at: helper.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.copyItem(at: URL(fileURLWithPath: "/bin/bash"), to: helper)
        // macOS kills copies of its own programs unless they're signed afresh
        try await ProcessRunner.run(URL(fileURLWithPath: "/usr/bin/codesign"), ["--force", "--sign", "-", helper.path])
        let daemon = Process()
        daemon.executableURL = helper
        daemon.arguments = ["-c", "while read -r _; do :; done"]
        // Waits on an open pipe: a loop of `sleep` would briefly show up as a second copy
        daemon.standardInput = Pipe()
        try daemon.run()
        defer { if daemon.isRunning { kill(daemon.processIdentifier, SIGKILL) } }
        let hidden = data.appendingPathComponent(".\(appName.lowercased())")
        try fm.createDirectory(at: hidden, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: hidden.appendingPathComponent("daemon-keypair.json"))

        try await scan(tool, also: [hidden])
        let notice = "1 running program will be stopped first: odd-helper."
        XCTAssertTrue(shows(tool, notice))
        XCTAssertTrue(shows(tool, "Contains sign-in details or keys."))
        XCTAssertEqual(row(tool, hidden.lastPathComponent)?.children?.first?.children?.first?.symbol, "circle", "Starts unticked")
        if let path = ProcessInfo.processInfo.environment["BRAIN_SNAPSHOTS"] { try await snapshot(tool, "\(path)/deletr-background.png") }

        // The notice follows what's ticked
        try tick(tool, "\(appName).app")
        try await until("no notice") { !shows(tool, notice) }
        try tick(tool, "\(appName).app")
        try tick(tool, "\(bundleID).plist")
        try await until("notice is back") { shows(tool, notice) && deleteButton(tool)?.text == "Move to Bin (4)" }
        tool.event(try XCTUnwrap(deleteButton(tool)).id, "tap")
        try await until("done", seconds: 15) { shows(tool, "Cleansed 4 items") }
        XCTAssertFalse(daemon.isRunning)
        XCTAssertTrue(fm.fileExists(atPath: hidden.path))
    }

    func testDeleteAndRecover() async throws {
        let tool = try await make()
        try await scan(tool)
        try tick(tool, "\(bundleID).plist")
        try await until("only the Bin") { deleteButton(tool)?.text == "Move to Bin (4)" }
        // A double click must not start it twice
        let go = try XCTUnwrap(deleteButton(tool)).id
        tool.event(go, "tap")
        tool.event(go, "tap")
        try await until("done", seconds: 10) { shows(tool, "Cleansed 4 items") }
        XCTAssertTrue(shows(tool, "Everything was moved to the Bin"))
        XCTAssertEqual(present, ["locked"])
        XCTAssertEqual(binned, 4)
        try press(tool, "Done")
        try await until("listed") { button(tool, "Recover") != nil && shows(tool, "Recently Deleted") && shows(tool, "4 items") }

        // The list survives a sleep or restart
        try await crash(tool)
        try await until("still listed") { button(tool, "Recover") != nil }
        try press(tool, "Recover")
        try await until("recovered", seconds: 10) { shows(tool, "Restored \(appName) (4 items put back).") }
        XCTAssertEqual(present, Set(files.keys))
        XCTAssertEqual(binned, 0)
        try await until("off the list") { button(tool, "Recover") == nil }

        tool.event(try XCTUnwrap(find(tool) { $0.help == "Show log of deleted apps and timestamps" }).id, "tap")
        try await until("log") { shows(tool, "Restored") && button(tool, "Clear") != nil }
        try press(tool, "Clear")
        try await until("log cleared") { !shows(tool, "Deletion Log") }
        NSLog("MEASURED Deletr brain %.1f MB", memoryMB(try XCTUnwrap(tool.brainPID)))
    }

    func testPermanentDeleteNeedsApproval() async throws {
        let tool = try await make()
        try await scan(tool)
        try answerAdmin("echo 'execution error: User cancelled. (-128)' >&2; exit 1")
        // Leave only the permanent one ticked
        try press(tool, "Deselect All")
        try await until("nothing ticked") { deleteButton(tool)?.disabled == true }
        try tick(tool, "\(bundleID).plist")
        try await until("permanent only") { deleteButton(tool)?.text == "Delete Permanently (1)" }
        tool.event(deleteButton(tool)!.id, "tap")
        try await until("cancelled", seconds: 10) { shows(tool, "You cancelled the admin prompt, so nothing was deleted.") }
        XCTAssertEqual(present, Set(files.keys))
        XCTAssertEqual(binned, 0)

        try answerAdmin("rm -f '\(files["locked"]!.path)'")
        tool.event(try XCTUnwrap(deleteButton(tool)).id, "tap")
        try await until("deleted", seconds: 10) { shows(tool, "permanently deleted and can't be restored") }
        XCTAssertEqual(present, ["app", "caches", "support", "logs"])
        XCTAssertEqual(binned, 0)
        XCTAssertFalse(fm.fileExists(atPath: store.appendingPathComponent("removal_in_progress.json").path))
    }

    /// A click that was made on an older list of ticks must not delete anything.
    func testLateClickDeletesNothing() async throws {
        let tool = try await make()
        try await scan(tool)
        let go = try XCTUnwrap(deleteButton(tool)).id
        try tick(tool, "\(appName).app")
        tool.event(go, "tap")
        try await until("unticked") { deleteButton(tool)?.text?.contains("(4)") == true }
        try await Task.sleep(nanoseconds: 800_000_000)
        XCTAssertEqual(present, Set(files.keys))
        XCTAssertEqual(binned, 0)
        XCTAssertFalse(shows(tool, "Cleansing"))
    }

    func testCrashPartWayCanBeRecovered() async throws { try await stopPartWay { try await self.crash($0) } }
    func testFreezePartWayCanBeRecovered() async throws { try await stopPartWay { try await self.checkFreezeAndRestart($0) } }
    func testQuitPartWayCanBeRecovered() async throws {
        try await stopPartWay { tool in
            let pid = try XCTUnwrap(tool.brainPID)
            tool.didDisable()
            try await self.until("gone", seconds: 3) { kill(pid, 0) != 0 }
            tool.didEnable()
            try await self.until("back", seconds: 5) { tool.status == .running }
        }
    }

    private func stopPartWay(_ stop: (BrainTool) async throws -> Void) async throws {
        let tool = try await make(wait: 0.7)
        try await scan(tool)
        tool.event(try XCTUnwrap(deleteButton(tool)).id, "tap")
        // Stopped after the second move, before it could be noted
        try await until("part-way", seconds: 10) { binned == 2 && tool.hasActiveWork }
        // Another app dropped now must not cut it short
        _ = tool.handle(.files([app]))
        try await stop(tool)
        let moved = binned
        XCTAssertTrue((2...3).contains(moved), "\(moved)")
        try await until("explained", seconds: 5) { shows(tool, "Deletr was stopped while removing \(appName). \(moved) items are in the Bin and can be recovered below. \(5 - moved) items were left in place.") }
        XCTAssertTrue(exists("locked"), "Nothing permanent was deleted")
        try await until("nothing carries on", seconds: 2) { !tool.hasActiveWork }
        try await Task.sleep(nanoseconds: 900_000_000)
        XCTAssertEqual(binned, moved)
        try await until("can be recovered") { button(tool, "Recover") != nil }
        try press(tool, "Recover")
        try await until("recovered", seconds: 10) { shows(tool, "Restored \(appName) (\(moved) items put back).") }
        XCTAssertEqual(present, Set(files.keys))
        XCTAssertEqual(binned, 0)
        XCTAssertFalse(fm.fileExists(atPath: store.appendingPathComponent("removal_in_progress.json").path))
    }

    /// A Recover cut short after putting the app back must not lose the rest.
    func testRestOfAnInterruptedRecoverIsKept() throws {
        try makeApp()
        let cache = bin.appendingPathComponent("cache")
        try Data("x".utf8).write(to: cache)
        let record = try XCTUnwrap(AppCleanseTrashStore.addRecord(appName: appName, bundleID: bundleID, iconPNG: nil, trashedItems: [
            .init(originalPath: app.path, trashedPath: bin.appendingPathComponent("\(appName).app").path, sizeBytes: 1, categoryRaw: AppArtifactCategory.appBundle.rawValue),
            .init(originalPath: data.appendingPathComponent("cache").path, trashedPath: cache.path, sizeBytes: 1, categoryRaw: AppArtifactCategory.userData.rawValue)
        ], permanentlyRemovedCount: 0, in: store))
        let left = AppCleanseTrashStore.reconcileWithTrash(in: store).records
        XCTAssertEqual(left.map(\.id), [record.id])
        XCTAssertEqual(left.first?.trashedItems.map(\.trashedPath), [cache.path])
    }

    func testSnapshots() async throws {
        guard let path = ProcessInfo.processInfo.environment["BRAIN_SNAPSHOTS"] else { throw XCTSkip("Set BRAIN_SNAPSHOTS to run") }
        let tool = try await make(), old = AppCleanseTool()
        try await scan(tool)
        let related = AppArtifact(url: data.appendingPathComponent("Library/Old \(appName)"), category: .userData, sizeBytes: 5_000, requiresAdmin: false, confidence: .related, matchReason: "Older version")
        old.model.artifacts = [
            AppArtifact(url: app, category: .appBundle, sizeBytes: 4_096, requiresAdmin: false),
            AppArtifact(url: files["caches"]!, category: .userData, sizeBytes: 12_288, requiresAdmin: false),
            AppArtifact(url: files["locked"]!, category: .preferences, sizeBytes: 4_096, requiresAdmin: true), related
        ]
        old.model.scanResult = AppScanResult(appURL: app, appName: appName, bundleID: bundleID, isRunning: true, artifacts: old.model.artifacts, blockedDirectoryCount: 0, isSystemProtected: false)
        try await snapshot(tool, "\(path)/deletr-scan-new.png")
        try await snapshot(old, "\(path)/deletr-scan-old.png")
        tool.event(try XCTUnwrap(deleteButton(tool)).id, "tap")
        try await until("done", seconds: 10) { button(tool, "Done") != nil }
        try press(tool, "Done")
        try await until("listed") { button(tool, "Recover") != nil }
        tool.event(try XCTUnwrap(find(tool) { $0.help == "Show log of deleted apps and timestamps" }).id, "tap")
        try await until("log") { button(tool, "Clear") != nil }
        try await snapshot(tool, "\(path)/deletr-list-new.png")
        old.model.scanResult = nil
        old.model.recentlyDeleted = AppCleanseTrashStore.load(in: store)
        old.model.deletionHistory = AppCleanseHistoryStore.load(in: store)
        old.model.historyExpanded = true
        try await snapshot(old, "\(path)/deletr-list-old.png")
    }
}
