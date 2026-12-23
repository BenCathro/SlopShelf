import ShelfCore
import SlopWire
import SwiftUI
import XCTest
@testable import ShelfBrains

/// Shared by tests that run real brains.
@MainActor
class BrainTestCase: XCTestCase {
    var data: URL!
    var tools: [BrainTool] = []
    /// A program with no bundle keeps its settings under its own name, whatever its home folder is,
    /// so each test runs the app under a name of its own.
    private(set) var settingsName = ""

    override func setUp() async throws {
        data = URL(fileURLWithPath: NSTemporaryDirectory()).resolvingSymlinksInPath().appendingPathComponent("brains-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: data, withIntermediateDirectories: true)
        // macOS can write a test's emptied settings file after the test has finished, so tidy up older ones here
        let prefs = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Preferences")
        for file in (try? FileManager.default.contentsOfDirectory(at: prefs, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        where file.lastPathComponent.hasPrefix("SlopShelfTest-") {
            if let date = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate, date.timeIntervalSinceNow < -300 {
                try? FileManager.default.removeItem(at: file)
            }
        }
        settingsName = "SlopShelfTest-\(UUID().uuidString)"
    }

    override func tearDown() async throws {
        let running = tools.compactMap(\.brainPID)
        tools.forEach { $0.didDisable() }
        try await until("every brain gone", seconds: 5) { running.allSatisfy { kill($0, 0) != 0 } }
        UserDefaults.standard.removePersistentDomain(forName: settingsName)
        CFPreferencesAppSynchronize(settingsName as CFString)
        try? FileManager.default.removeItem(at: data)
    }

    /// A built-in tool's brain: the real app started with `--brain`, but with a throwaway home folder.
    final func builtIn(_ manifest: ShelfToolManifest, idleSeconds: Double = 60, env: [String: String] = [:], match: ((ShelfInput) -> ShelfInputMatch)? = nil, icon: ((CGFloat) -> AnyView)? = nil) -> BrainTool {
        let built = Bundle(for: BrainTestCase.self).bundleURL.deletingLastPathComponent().appendingPathComponent("SlopShelf")
        let app = data.appendingPathComponent(settingsName)
        if !FileManager.default.fileExists(atPath: app.path) { try? FileManager.default.linkItem(at: built, to: app) }
        let tool = BrainTool(manifest: manifest, source: .program(app, args: ["--brain", manifest.id]),
                             dataFolder: data.appendingPathComponent("ToolData"), idleSeconds: idleSeconds, icon: icon, match: match)
        tool.environment = ["CFFIXED_USER_HOME": data.path].merging(env) { $1 }
        tools.append(tool)
        return tool
    }

    /// Stops every thread without ending the program, as a real freeze would.
    final func checkFreezeAndRestart(_ tool: BrainTool) async throws {
        let stuck = try XCTUnwrap(tool.brainPID)
        kill(stuck, SIGSTOP)
        tool.opened(byHand: true)
        try await until("freeze noticed", seconds: 8) { tool.status == .notResponding }
        XCTAssertNotNil(tool.main, "The last screen stays up")
        tool.restart()
        try await until("restarted", seconds: 5) { tool.status == .running }
        try await until("frozen one gone", seconds: 3) { kill(stuck, 0) != 0 }
    }

    final func crash(_ tool: BrainTool) async throws {
        let old = try XCTUnwrap(tool.brainPID)
        kill(old, SIGSEGV)
        try await until("back after a crash", seconds: 5) { tool.brainPID != nil && tool.brainPID != old && tool.status == .running && tool.restarted }
    }

    final func texts(_ node: SlopNode?) -> [String] {
        guard let node else { return [] }
        return [node.text, node.detail].compactMap { $0 } + (node.children ?? []).flatMap(texts)
    }
    final func shows(_ tool: BrainTool, _ text: String) -> Bool { texts(tool.main).contains { $0.contains(text) } }
    /// Sets one of the brain's settings before it starts.
    final func seed(_ key: String, _ value: Any) {
        CFPreferencesSetAppValue(key as CFString, value as CFPropertyList, settingsName as CFString)
        CFPreferencesAppSynchronize(settingsName as CFString)
    }
    /// Sets one of the brain's `@Saved` values before it starts.
    final func seedSaved(_ name: String, json: String) throws {
        let folder = data.appendingPathComponent("ToolData")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode([name: Data(json.utf8)]).write(to: folder.appendingPathComponent("saved.json"))
    }
    final func saved(_ key: String) -> Any? {
        CFPreferencesAppSynchronize(settingsName as CFString)
        return CFPreferencesCopyAppValue(key as CFString, settingsName as CFString)
    }

    @nonobjc final func until(_ what: String, seconds: Double = 30, _ check: () -> Bool) async throws {
        let end = Date().addingTimeInterval(seconds)
        while !check() {
            guard Date() < end else { return XCTFail("Timed out waiting for: \(what)") }
            try await Task.sleep(nanoseconds: 2_000_000)
        }
    }

    final func find(_ tool: BrainTool, in root: SlopNode? = nil, _ match: (SlopNode) -> Bool) -> SlopNode? {
        func search(_ n: SlopNode) -> SlopNode? {
            if match(n) { return n }
            for child in n.children ?? [] { if let found = search(child) { return found } }
            return nil
        }
        return (root ?? tool.main).flatMap(search)
    }
    final func button(_ tool: BrainTool, _ title: String) -> SlopNode? { find(tool) { $0.text == title && $0.live == true } }
    final func press(_ tool: BrainTool, _ title: String) throws { tool.event(try XCTUnwrap(button(tool, title), title).id, "tap") }

    final func memoryMB(_ pid: Int32) -> Double {
        var info = rusage_info_v4()
        let ok = withUnsafeMutablePointer(to: &info) { p in
            p.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
        }
        return ok == 0 ? Double(info.ri_phys_footprint) / 1_048_576 : -1
    }

    /// The tool's screen in a window of its own, for typing into.
    final func showWindow(_ tool: ShelfTool) async throws -> NSWindow {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 460, height: 700), styleMask: .titled, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: tool.makeView())
        try await Task.sleep(nanoseconds: 400_000_000)
        return window
    }
    final func fields(_ view: NSView) -> [NSTextField] { ((view as? NSTextField).map { [$0] } ?? []) + view.subviews.flatMap(fields) }
    final func snapshot(_ tool: ShelfTool, _ file: String) async throws {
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

    final func helperRunning(_ marker: String) -> Bool { !pids("sleep \(marker)").isEmpty }
    final func pids(_ command: String) -> [Int32] {
        var all = [Int32](repeating: 0, count: 8192)
        let n = proc_listallpids(&all, Int32(all.count * 4))
        return all.prefix(Int(n)).filter { pid in
            var size = 4096, bytes = [CChar](repeating: 0, count: 4096), mib = [CTL_KERN, KERN_PROCARGS2, pid]
            guard sysctl(&mib, 3, &bytes, &size, nil, 0) == 0, size > 4 else { return false }
            let words = bytes[4..<size].split(separator: 0).map { String(decoding: $0.map { UInt8(bitPattern: $0) }, as: UTF8.self) }
            return words.dropFirst().joined(separator: " ").contains(command)
        }
    }

}
