import ShelfCore
import SlopWire
import SwiftUI
import XCTest
import YTMusicTool
@testable import ShelfBrains
@testable import SlopperTool

/// Runs the trial tools as real, separately compiled brains.
@MainActor
final class BrainToolTests: XCTestCase {
    private var data: URL!
    private var tools: [BrainTool] = []

    override func setUp() async throws {
        data = FileManager.default.temporaryDirectory.appendingPathComponent("brains-\(UUID().uuidString)")
    }

    override func tearDown() async throws {
        tools.forEach { $0.didDisable() }
        try? FileManager.default.removeItem(at: data)
    }

    private func make(_ name: String, idleSeconds: Double = 60) -> BrainTool {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("trial/\(name)")
        let tool = BrainTool(
            manifest: ShelfToolManifest(id: "test-\(name)", name: name, tagline: "", symbol: "timer"),
            source: .folder(folder), dataFolder: data.appendingPathComponent(name), idleSeconds: idleSeconds
        )
        tools.append(tool)
        return tool
    }

    private func until(_ what: String, seconds: Double = 30, _ check: () -> Bool) async throws {
        let end = Date().addingTimeInterval(seconds)
        while !check() {
            guard Date() < end else { return XCTFail("Timed out waiting for: \(what)") }
            try await Task.sleep(nanoseconds: 2_000_000)
        }
    }

    private func find(_ tool: BrainTool, _ match: (SlopNode) -> Bool) -> SlopNode? {
        func search(_ n: SlopNode) -> SlopNode? {
            if match(n) { return n }
            for child in n.children ?? [] { if let found = search(child) { return found } }
            return nil
        }
        return tool.main.flatMap(search)
    }
    private func button(_ tool: BrainTool, _ title: String) -> SlopNode? { find(tool) { $0.text == title && $0.live == true } }
    private func press(_ tool: BrainTool, _ title: String) throws { tool.event(try XCTUnwrap(button(tool, title), title).id, "tap") }

    private func memoryMB(_ pid: Int32) -> Double {
        var info = rusage_info_v4()
        let ok = withUnsafeMutablePointer(to: &info) { p in
            p.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
        }
        return ok == 0 ? Double(info.ri_phys_footprint) / 1_048_576 : -1
    }

    func testCrashKeepsShelfAndCountdown() async throws {
        let tool = make("timr")
        tool.didEnable()
        try await until("first screen") { tool.main != nil }
        tool.opened(byHand: true)
        tool.event(try XCTUnwrap(find(tool) { $0.kind == "textbox" }).id, "change") { $0.text = "Tea" }
        try press(tool, "Start")
        try await until("badge") { if case .live = tool.badge { return true }; return false }
        try await until("name") { find(tool) { $0.text == "Tea" } != nil }

        try press(tool, "Trial checks")
        try await until("checks") { button(tool, "Crash") != nil }
        let old = tool.brainPID
        try press(tool, "Crash")
        try await until("restart", seconds: 5) { tool.brainPID != nil && tool.brainPID != old && tool.status == .running && tool.badge != nil }
        XCTAssertTrue(tool.restarted)
        XCTAssertNotNil(button(tool, "Stop"), "The countdown should have carried on")
        XCTAssertNotNil(find(tool) { $0.text == "Tea" })
    }

    func testRepeatedCrashesStopTrying() async throws {
        let tool = make("timr")
        tool.didEnable()
        for _ in 1...3 {
            try await until("ready") { tool.status == .running && button(tool, "Trial checks") != nil }
            tool.event(button(tool, "Trial checks")!.id, "tap")
            try await until("checks") { button(tool, "Crash") != nil }
            let old = tool.brainPID
            try press(tool, "Crash")
            try await until("exit", seconds: 5) { tool.brainPID != old }
        }
        try await until("gives up") { if case .failed = tool.status { return true }; return false }
        XCTAssertNotNil(tool.main, "The last screen should stay up")
        tool.restart()
        try await until("manual restart") { tool.status == .running }
    }

    func testFrozenBrainIsNoticedAndRestarted() async throws {
        let tool = make("timr")
        tool.didEnable()
        try await until("first screen") { tool.status == .running }
        tool.opened(byHand: true)
        try press(tool, "Trial checks")
        try await until("checks") { button(tool, "Freeze") != nil }
        try press(tool, "Freeze")
        try await until("noticed", seconds: 8) { tool.status == .notResponding }
        let stuck = try XCTUnwrap(tool.brainPID)
        tool.restart()
        try await until("restarted") { tool.status == .running }
        try await until("stuck one gone", seconds: 3) { kill(stuck, 0) != 0 }
    }

    func testSleepsWhenIdleAndWakesForAClick() async throws {
        let tool = make("timr", idleSeconds: 0.3)
        tool.didEnable()
        try await until("first screen") { tool.main != nil }
        try await until("asleep", seconds: 5) { tool.brainPID == nil }
        XCTAssertNotNil(button(tool, "Start"), "Its screen stays ready while asleep")
        try press(tool, "Start")
        try await until("woke and started", seconds: 5) { button(tool, "Stop") != nil }
        try await Task.sleep(nanoseconds: 800_000_000)
        XCTAssertNotNil(tool.brainPID, "A running timer must not be put to sleep")
    }

    func testDroppedFilesAppearAndClearAfterDragging() async throws {
        let tool = make("droppr-mini")
        tool.didEnable()
        try await until("first screen") { tool.main != nil }
        XCTAssertEqual(tool.canHandle(.files([data])), .preferred(label: "Drop file in droppr-mini"))
        let files = ["/System/Library/CoreServices/Finder.app", "/System/Library/CoreServices/Dock.app"]
        XCTAssertTrue(tool.handle(.files(files.map { URL(fileURLWithPath: $0) })))
        try await until("tiles") { button(tool, "Drag All (2)") != nil }
        XCTAssertEqual(button(tool, "Drag All (2)")?.files, files)
        tool.dragEnded(try XCTUnwrap(find(tool) { $0.kind == "tile" }).id, accepted: true)
        try await until("one left") { button(tool, "Drag 1 item")?.files == [files[1]] }
    }

    func testSpeedAndMemory() async throws {
        let tool = make("timr")
        tool.didEnable()
        try await until("first screen") { tool.status == .running }
        tool.opened(byHand: true)
        var times: [Double] = []
        for i in 0..<200 {
            let start = DispatchTime.now()
            await withCheckedContinuation { c in
                var waiting = true
                tool.whenScreenArrives { if waiting { waiting = false; c.resume() } }
                tool.event(find(tool) { $0.kind == "slider" }!.id, "change") { $0.value = Double(i % 59 + 1) }
            }
            times.append(Double(DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds) / 1e6)
        }
        times.sort()
        let memory = memoryMB(try XCTUnwrap(tool.brainPID))
        NSLog("MEASURED change→screen median %.2f ms, 95%% %.2f ms, worst %.2f ms; brain memory %.1f MB", times[100], times[190], times[199], memory)

        // Cold wake: from asleep to a fresh screen
        tool.whenScreenArrives {}
        tool.didDisable()
        let start = Date()
        tool.didEnable()
        try await until("awake") { tool.status == .running }
        NSLog("MEASURED wake %.0f ms", Date().timeIntervalSince(start) * 1000)
        XCTAssertLessThan(times[190], 8, "Should fit within one frame of a 120 Hz screen")
        XCTAssertLessThan(memory, 30)
    }

    /// Set BRAIN_SNAPSHOTS to a folder to save pictures of the trial tools.
    func testSnapshots() async throws {
        guard let path = ProcessInfo.processInfo.environment["BRAIN_SNAPSHOTS"] else { throw XCTSkip("Set BRAIN_SNAPSHOTS to run") }
        let timr = make("timr"), droppr = make("droppr-mini")
        timr.didEnable(); droppr.didEnable()
        try await until("screens") { timr.main != nil && droppr.main != nil }
        try await snapshot(droppr, "\(path)/droppr-empty.png")
        _ = droppr.handle(.files(["Finder", "Dock", "Siri"].map { URL(fileURLWithPath: "/System/Library/CoreServices/\($0).app") }))
        try press(timr, "Start"); try press(timr, "Trial checks")
        try await until("updated") { button(droppr, "Drag All (3)") != nil && button(timr, "Crash") != nil }
        try await snapshot(timr, "\(path)/timr.png")
        try await snapshot(droppr, "\(path)/droppr.png")

        let sloppr = SlopprHandoverTool(brains: BrainToolManager(), support: data)
        defer { sloppr.didDisable() }
        sloppr.opened(byHand: true)
        _ = try sloppr.create(idea: "Count my cups of tea")
        sloppr.refresh()
        try await snapshot(sloppr, "\(path)/sloppr-home.png")
        sloppr.select(sloppr.projects.first)
        try await until("preview") { sloppr.preview?.main != nil }
        try await snapshot(sloppr, "\(path)/sloppr-building.png")

        // Playr's own screen code, with a made-up track, so no music or sign-in is needed
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let source = try String(contentsOf: root.appendingPathComponent("Sources/Tools/YTMusic/PlayrBrain.swift"), encoding: .utf8)
        let screen = try XCTUnwrap(source.components(separatedBy: "public var body: [UI] {").last?.components(separatedBy: "    public var settings").first)
        let fake = data.appendingPathComponent("playr")
        try FileManager.default.createDirectory(at: fake, withIntermediateDirectories: true)
        try ("""
        import Foundation
        struct Track { var hasTrack = true, title = "A Fairly Long Song Title That Has To Be Cut", artist = "Some Artist", album = "An Album", artworkURL: URL?, isPlaying = true, elapsed = 62.0, duration = 245.0, isLiked = true }
        struct Item { let id: String; var title: String { "Mix \\(id)" }; let artworkURL: URL? = nil; let subtitle = ""  }
        enum YTMusicSection: String, CaseIterable { case home = "Quick Picks", playlists = "Playlists", albums = "Albums" }
        struct Engine { func toggleLike() {}; func previousTrack() {}; func nextTrack() {}; func navigate(to: YTMusicSection) {}; func playShelfItem(_: Item) {} }
        @main final class Fake: SlopTool {
            let engine = Engine(); @Live var track = Track(); @Live var items = (1...9).map { Item(id: "\\($0)") }
            var positionAt = Date(), section = YTMusicSection.home, signedIn = true, volume = 0.6, muted = false
            func showWindow() {}; func pollSoon() {}; func togglePlay() {}; func seek(_: Double) {}; func setVolume(_: Double, muted: Bool) {}
            var body: [UI] {
        """ + screen + "}").write(to: fake.appendingPathComponent("Tool.swift"), atomically: true, encoding: .utf8)
        let playr = BrainTool(manifest: ShelfToolManifest(id: "test-playr", name: "Playr", tagline: "", symbol: "star"), source: .folder(fake), dataFolder: data)
        tools.append(playr)
        playr.didEnable()
        try await until("playr") { playr.main != nil || playr.buildProblem != nil }
        XCTAssertNil(playr.buildProblem)
        try await snapshot(playr, "\(path)/playr.png")
    }

    private func snapshot(_ tool: ShelfTool, _ file: String) async throws {
        _ = NSApplication.shared
        let view = NSHostingView(rootView: tool.makeView().background(Color.black).environment(\.colorScheme, .dark))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 460, height: 400), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        window.setContentSize(view.fittingSize)
        try await Task.sleep(nanoseconds: 700_000_000)
        let rep = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: rep)
        try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: file))
    }

    func testStoppingABrainStopsItsHelpers() async throws {
        try await checkHelpersStop(gently: false)
        try await checkHelpersStop(gently: true)
    }

    /// Restarting while it is still compiling used to leave the tool never starting.
    func testRestartDuringFirstBuildStillStarts() async throws {
        let folder = data.appendingPathComponent("slow")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try "@main final class T: SlopTool { var body: [UI] { Text(\"\(UUID())\") } }".write(to: folder.appendingPathComponent("Tool.swift"), atomically: true, encoding: .utf8)
        let tool = BrainTool(manifest: ShelfToolManifest(id: "test-slow", name: "Slow", tagline: "", symbol: "star"), source: .folder(folder), dataFolder: data)
        tools.append(tool)
        tool.didEnable()
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertNil(tool.main)
        tool.restart()
        try await until("started") { tool.status == .running }
        try await Task.sleep(nanoseconds: 1_500_000_000)
        XCTAssertEqual(tool.status, .running)
    }

    private func checkHelpersStop(gently: Bool) async throws {
        let marker = "97\(Int.random(in: 1000...9999))"
        let p = try LineProcess(URL(fileURLWithPath: "/bin/sh"), ["-c", "trap '' TERM; sleep \(marker) & echo ready; wait; sleep \(marker)"], maxLine: 1000,
                                onLine: { _ in }, onError: { _ in }, onExit: { _ in })
        try await until("helper", seconds: 3) { helperRunning(marker) }
        if gently { p.stop(grace: 0.2) } else { p.killNow() }
        try await until("helper gone", seconds: 1) { !helperRunning(marker) }
    }

    private func helperRunning(_ marker: String) -> Bool { !pids("sleep \(marker)").isEmpty }
    private func pids(_ command: String) -> [Int32] {
        var all = [Int32](repeating: 0, count: 8192)
        let n = proc_listallpids(&all, Int32(all.count * 4))
        return all.prefix(Int(n)).filter { pid in
            var size = 4096, bytes = [CChar](repeating: 0, count: 4096), mib = [CTL_KERN, KERN_PROCARGS2, pid]
            guard sysctl(&mib, 3, &bytes, &size, nil, 0) == 0, size > 4 else { return false }
            let words = bytes[4..<size].split(separator: 0).map { String(decoding: $0.map { UInt8(bitPattern: $0) }, as: UTF8.self) }
            return words.dropFirst().joined(separator: " ").contains(command)
        }
    }

    /// A tool that starts a stubborn helper through `Process`, as real ones do, and a helper of that helper.
    private func helpedFolder() throws -> URL {
        let folder = data.appendingPathComponent("helped")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try """
        import Foundation
        @main final class T: SlopTool {
            @Live var marker = ""
            func dropped(text: String) {
                marker = text
                let p = Process()
                p.executableURL = URL(fileURLWithPath: "/bin/sh")
                p.arguments = ["-c", "trap '' TERM; (trap '' TERM; sleep \\(text); sleep \\(text)) & sleep \\(text); sleep \\(text)"]
                try! p.run()
                busy = true
            }
            var body: [UI] {
                Button("Crash") { fatalError() }
                Button("Freeze") { while true { sleep(1) } }
            }
        }
        """.write(to: folder.appendingPathComponent("Tool.swift"), atomically: true, encoding: .utf8)
        return folder
    }

    /// macOS hands a crashed program's helpers to another parent, so they used to carry on.
    func testCrashStopsHelpers() async throws {
        let folder = try helpedFolder()
        _ = try await BrainBuilder.build(id: "test-helped", folder: folder)
        @Sendable @MainActor func check(_ ending: String) async throws {
            let marker = "98\(Int.random(in: 1000...9999))"
            let tool = BrainTool(manifest: ShelfToolManifest(id: "test-helped", name: "Helped", tagline: "", symbol: "star"), source: .folder(folder), dataFolder: data.appendingPathComponent(ending))
            tools.append(tool)
            tool.didEnable()
            try await until("ready") { tool.status == .running }
            tool.opened(byHand: true)
            _ = tool.handle(.text(marker))
            try await until("helpers for \(ending)", seconds: 5) { pids("sleep \(marker)").count >= 2 }
            let old = try XCTUnwrap(tool.brainPID)
            switch ending {
            case "killed": kill(old, SIGKILL)
            case "disable": tool.didDisable()
            case "quit": await ProcessRegistry.shared.terminateAll()
            case "Freeze":
                try press(tool, ending)
                try await until("noticed", seconds: 8) { tool.status == .notResponding }
                XCTAssertTrue(helperRunning(marker), "Still there until Restart")
                tool.restart()
            default: try press(tool, ending)
            }
            if ending == "quit" { XCTAssertFalse(helperRunning(marker), "Nothing may be left once Quit has finished") }
            try await until("helpers gone after \(ending)", seconds: 3) { !helperRunning(marker) }
            try await until("brain gone after \(ending)", seconds: 3) { kill(old, 0) != 0 }
            tool.didDisable()
        }
        async let a: Void = check("Crash")
        async let b: Void = check("killed")
        async let c: Void = check("Freeze")
        async let d: Void = check("disable")
        _ = try await (a, b, c, d)
        try await check("quit")
    }

    /// If the shelf is force-stopped, even a frozen brain must go, along with its helpers.
    func testFrozenBrainGoesWhenTheShelfDoes() async throws {
        let program = try await BrainBuilder.build(id: "test-helped", folder: try helpedFolder())
        let marker = "96\(Int.random(in: 1000...9999))"
        let p = try LineProcess(program, maxLine: 1000, onLine: { _ in }, onError: { _ in }, onExit: { _ in })
        for line in [#"{"type":"hello","folder":"\#(data.path)"}"#, #"{"type":"drop","text":"\#(marker)"}"#] { p.write(Data(line.utf8)) }
        try await until("helper", seconds: 5) { helperRunning(marker) }
        p.write(Data(#"{"type":"event","id":"r/1","name":"tap","rev":1}"#.utf8))
        try await Task.sleep(nanoseconds: 200_000_000)
        p.stop(grace: 60)   // The brain only sees its input close, as when the shelf dies
        try await until("all gone", seconds: 6) { !helperRunning(marker) && !p.isRunning }
    }

    func testRemovingASwiftToolMovesItsFolder() throws {
        let folder = data.appendingPathComponent("mine")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let tool = BrainTool(manifest: ShelfToolManifest(id: "mine", name: "Mine", tagline: "", symbol: "star", isDropIn: true), source: .folder(folder), dataFolder: data)
        var moved: [URL] = []
        try DropInToolManager().uninstall(tool) { moved.append($0) }
        XCTAssertEqual(moved, [folder])
        XCTAssertNil(YTMusicTool().installedFolder, "Built-in tools have no folder to remove")
    }

    func testOddOrBuiltInIDsAreNotLoaded() throws {
        for (folder, id) in [("a", "../../evil"), ("b", ""), ("ytmusic", "ytmusic"), ("fine", "fine")] {
            let dir = data.appendingPathComponent(folder)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try #"{"id":"\#(id)","name":"X","version":"1","tagline":"","symbol":"star","kind":"swift","entrypoint":"Tool.swift"}"#
                .write(to: dir.appendingPathComponent("tool.json"), atomically: true, encoding: .utf8)
        }
        XCTAssertEqual(BrainToolManager().loadInstalled(from: data, reserved: ["ytmusic"]).map(\.id), ["fine"])
    }

    func testEchoesNeverOverwriteTyping() {
        var echo = EchoFilter<String>()
        echo.didSend("T"); echo.didSend("Te"); echo.didSend("Tea")
        XCTAssertNil(echo.incoming("T"))
        XCTAssertNil(echo.incoming("Tea"))
        XCTAssertEqual(echo.incoming("Pasta"), "Pasta")
    }

    func testBrokenCodeIsExplained() async throws {
        let folder = data.appendingPathComponent("broken")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try "@main final class Broken: SlopTool { var body: [UI] { Text(nope) } }".write(to: folder.appendingPathComponent("Tool.swift"), atomically: true, encoding: .utf8)
        do {
            _ = try await BrainBuilder.build(id: "test-broken", folder: folder)
            XCTFail("Should not compile")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("Tool.swift:1"), error.localizedDescription)
        }
    }
}

/// The simpler Sloppr: create, preview, keep, change and undo.
@MainActor
final class SlopprHandoverTests: XCTestCase {
    func testDraftIsPreviewedKeptChangedAndUndone() async throws {
        let support = FileManager.default.temporaryDirectory.appendingPathComponent("sloppr-\(UUID().uuidString)")
        let brains = BrainToolManager()
        let sloppr = SlopprHandoverTool(brains: brains, support: support)
        defer { sloppr.didDisable(); brains.stopAll(); try? FileManager.default.removeItem(at: support) }

        let p = try sloppr.create(idea: "Count my \"cups\" of tea")
        let brief = try String(contentsOf: p.folder.appendingPathComponent("BRIEF.md"), encoding: .utf8)
        XCTAssertTrue(brief.contains("> Count my \"cups\" of tea"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: p.folder.appendingPathComponent("GUIDE.md").path))

        // The check in the brief is what the agent will run, so it has to work as written
        let command = try XCTUnwrap(brief.components(separatedBy: "```").dropFirst().first)
        try await ProcessRunner.run(URL(fileURLWithPath: "/bin/zsh"), ["-c", command.trimmingCharacters(in: .whitespacesAndNewlines)], logCategory: "Test")

        sloppr.refresh()
        sloppr.select(sloppr.projects.first)
        let preview = try XCTUnwrap(sloppr.preview)
        try await wait("starter") { preview.main != nil }

        // The agent saves: broken first, then the guide's own example, with an id that isn't its to choose
        let file = p.folder.appendingPathComponent("Tool.swift")
        try "nonsense(".write(to: file, atomically: true, encoding: .utf8)
        try await wait("problem shown") { preview.buildProblem != nil }
        XCTAssertNotNil(preview.main, "The working version stays up")
        let guide = try XCTUnwrap(BrainBuilder.guide)
        let example = try XCTUnwrap(guide.components(separatedBy: "```swift\n").dropFirst().first?.components(separatedBy: "```").first)
        try example.write(to: file, atomically: true, encoding: .utf8)
        try await wait("new version") { "\(preview.main as Any)".contains("Count: 0") }
        XCTAssertNil(preview.buildProblem)
        let json = p.folder.appendingPathComponent("tool.json")
        try String(contentsOf: json, encoding: .utf8).replacingOccurrences(of: "\"\(p.id)\"", with: "\"../../evil\"").write(to: json, atomically: true, encoding: .utf8)

        try sloppr.install(p)
        let tools = support.appendingPathComponent("Tools")
        XCTAssertEqual(brains.loadInstalled(from: tools).map(\.id), [p.id])
        XCTAssertFalse(FileManager.default.fileExists(atPath: p.folder.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: tools.appendingPathComponent("\(p.id)/BRIEF.md").path))

        // Undo brings the old code back; the changed version goes to the Bin
        let live = tools.appendingPathComponent(p.id), code = live.appendingPathComponent("Tool.swift")
        let snapshot = try DropInToolHistory.snapshot(toolID: p.id, sourceFolder: live, baseRoot: support.appendingPathComponent("History"))
        try "changed".write(to: code, atomically: true, encoding: .utf8)
        try sloppr.goBack(.init(id: p.id, name: p.name, folder: live, undoID: snapshot.id), to: snapshot)
        XCTAssertEqual(try String(contentsOf: code, encoding: .utf8), example)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: tools.path), [p.id])
    }

    private func wait(_ what: String, _ check: () -> Bool) async throws {
        let end = Date().addingTimeInterval(20)
        while !check() {
            guard Date() < end else { throw ShelfError("Timed out: \(what)") }
            try await Task.sleep(nanoseconds: 5_000_000)
        }
    }
}
