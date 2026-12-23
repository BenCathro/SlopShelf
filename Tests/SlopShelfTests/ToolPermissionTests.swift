import ShelfCore
import SlopWire
import XCTest
@testable import ShelfBrains

/// A real compiled tool tries to reach things it hasn't been allowed, inside a throwaway home folder.
final class ToolPermissionTests: BrainTestCase {
    private var home: URL { data.appendingPathComponent("home") }
    private var shelf: StandInShelf!
    private var id = ""

    override func setUp() async throws {
        try await super.setUp()
        shelf = StandInShelf()
        id = "test-guard-\(UUID().uuidString.prefix(6).lowercased())"
        for place in ["Documents", "Library/Mail", "Library/Application Support/SlopShelf/ToolData/other", "Pictures/My.photoslibrary", "Music"] {
            let folder = home.appendingPathComponent(place)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try "secret".write(to: folder.appendingPathComponent("file"), atomically: true, encoding: .utf8)
        }
    }
    override func tearDown() async throws {
        try await super.tearDown()
        try? FileManager.default.removeItem(at: FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("SlopShelf/\(id)"))
    }

    private func make(declaring kinds: [String]) async throws -> BrainTool {
        let folder = data.appendingPathComponent("Tools/\(id)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let permissions = kinds.map { #"{"kind":"\#($0)","reason":"To test it"}"# }.joined(separator: ",")
        try #"{"id":"\#(id)","name":"Probe","version":"1","tagline":"","symbol":"star","kind":"swift","entrypoint":"Tool.swift","permissions":[\#(permissions)]}"#
            .write(to: folder.appendingPathComponent("tool.json"), atomically: true, encoding: .utf8)
        try """
        import Foundation
        @main final class T: SlopTool {
            @Live var said = ""
            @Saved("n") var n = 0
            var accepts: Set<SlopInput> { [.files] }
            var body: [UI] {
                TextBox("Path", "") { self.said = self.probe($0) }
                Text(said)
                Text("mic \\(isAllowed(.microphone))")
                for p in [SlopPermission.microphone, .screenRecording, .automation, .filesAndFolders] {
                    Button("Ask \\(p.rawValue)") { Task { self.said = "\\(p.rawValue) \\(await self.allow(p))" } }
                }
                Button("Service") { self.said = "service \\(self.service())" }
                Button("Helper") { let p = Process(); p.executableURL = URL(fileURLWithPath: "/bin/sleep"); p.arguments = ["20"]; try! p.run(); self.said = "helper \\(p.processIdentifier)" }
                Button("Forge") { self.said = "forged \\(self.forge())" }
            }
            func dropped(files: [String]) { said = files.map(probe).joined() }
            func probe(_ path: String) -> String {
                let read = (try? String(contentsOfFile: path, encoding: .utf8)) != nil
                let h = Darwin.open(path, O_WRONLY); if h >= 0 { Darwin.close(h) }
                return "\\((path as NSString).lastPathComponent) read=\\(read) write=\\(h >= 0);"
            }
            func service() -> Bool {
                typealias Look = @convention(c) (mach_port_t, UnsafePointer<CChar>, UnsafeMutablePointer<mach_port_t>) -> kern_return_t
                let look = unsafeBitCast(dlsym(UnsafeMutableRawPointer(bitPattern: -2), "bootstrap_look_up")!, to: Look.self)
                var port = mach_port_t()
                return look(bootstrap_port, "com.apple.replayd", &port) == 0
            }
            func forge() -> Bool {
                typealias Issue = @convention(c) (UnsafePointer<CChar>, UnsafePointer<CChar>, UInt32) -> UnsafeMutablePointer<CChar>?
                let issue = unsafeBitCast(dlsym(UnsafeMutableRawPointer(bitPattern: -2), "sandbox_extension_issue_file")!, to: Issue.self)
                return issue("com.apple.app-sandbox.read-write", "/", 0) != nil
            }
        }
        """.write(to: folder.appendingPathComponent("Tool.swift"), atomically: true, encoding: .utf8)
        let tool = BrainTool(manifest: ShelfToolManifest(id: id, name: "Probe", tagline: "", symbol: "star", isDropIn: true), source: .folder(folder), dataFolder: data.appendingPathComponent("ToolData/\(id)"))
        tool.environment = ["CFFIXED_USER_HOME": home.path]
        tool.host = shelf
        tools.append(tool)
        tool.didEnable()
        tool.opened(byHand: true)
        try await until("started", seconds: 60) { tool.status == .running || tool.buildProblem != nil }
        XCTAssertNil(tool.buildProblem)
        return tool
    }
    private func probe(_ tool: BrainTool, _ path: URL, _ expected: Bool, line: UInt = #line) async throws {
        tool.event(try XCTUnwrap(find(tool) { $0.kind == "textbox" }).id, "change") { $0.text = path.path }
        let start = "\(path.lastPathComponent) read="
        try await until("answer about \(path.path)", seconds: 5) { shows(tool, start) }
        XCTAssertTrue(shows(tool, "\(start)\(expected) write=\(expected);"), "\(path.path): \(texts(tool.main))", line: line)
        try press(tool, "Forge")
        try await until("cleared", seconds: 5) { shows(tool, "forged") }
    }
    private func blocked(_ tool: BrainTool, _ what: String, _ pid: Int32? = nil) throws -> Bool {
        typealias Check = @convention(c) (Int32, UnsafePointer<CChar>, Int32) -> Int32
        let check = unsafeBitCast(try XCTUnwrap(dlsym(UnsafeMutableRawPointer(bitPattern: -2), "sandbox_check")), to: Check.self)
        return check(try pid ?? XCTUnwrap(tool.brainPID), what, 0) == 1
    }

    func testStartsWithEverythingBlocked() async throws {
        let tool = try await make(declaring: ["microphone"])
        for what in ["device-microphone", "device-camera", "appleevent-send"] { XCTAssertTrue(try blocked(tool, what), what) }
        try press(tool, "Service")
        try await until("screen recording") { shows(tool, "service false") }
        try press(tool, "Forge")
        try await until("forging") { shows(tool, "forged false") }
        for place in ["Documents", "Library/Mail", "Library/Application Support/SlopShelf/ToolData/other", "Pictures/My.photoslibrary"] {
            try await probe(tool, home.appendingPathComponent("\(place)/file"), false)
        }
        try await probe(tool, home.appendingPathComponent("Music/file"), true)
        XCTAssertTrue(shows(tool, "mic false"))
    }

    func testAllowingAppliesAtOnceToThatToolOnlyAndSurvivesRestarts() async throws {
        let tool = try await make(declaring: ["microphone", "screenRecording", "automation", "filesAndFolders"])
        shelf.answer = true
        for (kind, check) in [("microphone", "device-microphone"), ("automation", "appleevent-send")] {
            try press(tool, "Ask \(kind)")
            try await until(kind) { shows(tool, "\(kind) true") }
            XCTAssertFalse(try blocked(tool, check))
        }
        let pid = tool.brainPID
        // osascript and other helpers run with the tool's access, no more and no less
        try press(tool, "Helper")
        try await until("helper") { shows(tool, "helper ") }
        let helper = try XCTUnwrap(texts(tool.main).first { $0.hasPrefix("helper ") }.flatMap { Int32($0.dropFirst(7)) })
        XCTAssertFalse(try blocked(tool, "appleevent-send", helper))
        XCTAssertTrue(try blocked(tool, "device-camera", helper))
        try press(tool, "Service")
        try await until("still blocked") { shows(tool, "service false") }
        try press(tool, "Ask screenRecording")
        try await until("screen") { shows(tool, "screenRecording true") }
        try press(tool, "Service")
        try await until("allowed") { shows(tool, "service true") }
        try await probe(tool, home.appendingPathComponent("Documents/file"), false)
        try press(tool, "Ask filesAndFolders")
        try await until("files") { shows(tool, "filesAndFolders true") }
        try await probe(tool, home.appendingPathComponent("Documents/file"), true)
        try await probe(tool, home.appendingPathComponent("Library/Mail/file"), false)
        XCTAssertEqual(tool.brainPID, pid, "No restart needed")
        XCTAssertEqual(shelf.asked, 4)
        XCTAssertTrue(try blocked(tool, "device-camera"), "Never available")

        let first = tool
        id += "b"
        let other = try await make(declaring: ["microphone"])
        XCTAssertTrue(try blocked(other, "device-microphone"), "Another tool gets nothing")

        try await crash(first)
        XCTAssertFalse(try blocked(first, "device-microphone"))
        try press(first, "Ask microphone")
        try await until("remembered") { shows(first, "microphone true") }
        XCTAssertEqual(shelf.asked, 4, "Not asked again")

        first.setAllowed(.microphone, false)
        try await until("restarted without it", seconds: 5) { first.status == .running && first.brainPID != nil && shows(first, "mic false") }
        XCTAssertTrue(try blocked(first, "device-microphone"))
        XCTAssertFalse(try blocked(first, "appleevent-send"))
        first.setAllowed(.microphone, true)
        try await until("back on") { shows(first, "mic true") }
        XCTAssertFalse(try blocked(first, "device-microphone"))
        try? FileManager.default.removeItem(at: FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("SlopShelf/\(id.dropLast())"))
    }

    func testRefusedOrUndeclaredIsNotAskedAgain() async throws {
        let tool = try await make(declaring: ["microphone", "fullDiskAccess"])
        XCTAssertEqual(tool.declared.map(\.kind), [.microphone])
        shelf.answer = false
        try press(tool, "Ask microphone")
        try await until("refused") { shows(tool, "microphone false") }
        try press(tool, "Ask automation")
        try await until("undeclared") { shows(tool, "automation false") }
        try press(tool, "Ask microphone")
        try await until("refused again") { shows(tool, "microphone false") }
        XCTAssertEqual(shelf.asked, 1)
        XCTAssertTrue(try blocked(tool, "device-microphone"))
    }

    func testDroppedFilesCanBeUsedAndStillCanAfterARestart() async throws {
        let tool = try await make(declaring: [])
        let file = home.appendingPathComponent("Documents/file"), folder = home.appendingPathComponent("Documents/given")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try "x".write(to: folder.appendingPathComponent("inside"), atomically: true, encoding: .utf8)
        _ = tool.handle(.files([file, folder]))
        try await until("file") { shows(tool, "file read=true write=true;") }
        try await crash(tool)
        try await probe(tool, file, true)
        try await probe(tool, folder.appendingPathComponent("inside"), true)
        try "y".write(to: home.appendingPathComponent("Documents/private"), atomically: true, encoding: .utf8)
        try await probe(tool, home.appendingPathComponent("Documents/private"), false)
    }

    func testPermissionsGoWithTheTool() async throws {
        let root = data.appendingPathComponent("Tools"), saved = data.appendingPathComponent("ToolData")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        ToolChoices(allowed: [.microphone]).save(ToolGuard.permissionFile(for: saved.appendingPathComponent("gone")))
        ToolChoices(allowed: [.microphone]).save(ToolGuard.permissionFile(for: saved.appendingPathComponent("draft-new")))
        _ = BrainToolManager(dataRoot: saved).loadInstalled(from: root)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: saved.path), ["draft-new.permissions.json"])
    }
}
