import ShelfCore
import SlopWire
import XCTest
@testable import ShelfBrains

/// The example that ships with Sloppr, compiled and played for real. It makes no permission requests that reach macOS.
final class CookrTests: BrainTestCase {
    private var shelf: StandInShelf!
    private var home: URL { data.appendingPathComponent("home") }
    private var saved: URL { data.appendingPathComponent("ToolData/cookr") }

    /// The pot cooks in real time, so compiling mustn't use any of it up.
    override func setUp() async throws {
        try await super.setUp()
        _ = try await BrainBuilder.build(id: "test-cookr", name: "Cookr", folder: XCTUnwrap(BrainBuilder.example))
    }

    private func make(idleSeconds: Double = 60) async throws -> BrainTool {
        shelf = StandInShelf()
        let folder = try XCTUnwrap(BrainBuilder.example)
        let tool = BrainTool(manifest: ShelfToolManifest(id: "test-cookr", name: "Cookr", tagline: "", symbol: "star", isDropIn: true), source: .folder(folder), dataFolder: saved, idleSeconds: idleSeconds)
        tool.environment = ["CFFIXED_USER_HOME": home.path]
        tool.host = shelf
        tools.append(tool)
        tool.didEnable()
        tool.opened(byHand: true)
        try await until("started", seconds: 60) { tool.status == .running || tool.buildProblem != nil }
        XCTAssertNil(tool.buildProblem)
        return tool
    }
    private func seed(_ values: [String: String]) throws {
        try FileManager.default.createDirectory(at: saved, withIntermediateDirectories: true)
        try JSONEncoder().encode(values.merging(["sound": "false"]) { a, _ in a }.mapValues { Data($0.utf8) }).write(to: saved.appendingPathComponent("saved.json"))
    }
    private let order = #"{"customer":"🧐","want":"smoky","avoid":"sweet"}"#
    private let logs = #"[{"id":"1","emoji":"🪵","name":"Log","tastes":["smoky",2]},{"id":"2","emoji":"🥓","name":"Bacon","tastes":["smoky",2,"salty",1]}]"#
    /// `done` is how cooked it is now, where 1 is just right.
    private func cooking(done: Double, boilsIn: Double, seconds: Double = 100) -> [String: String] {
        let now = Date().timeIntervalSinceReferenceDate
        return ["stage": #""cooking""#, "order": order, "pot": logs,
                "cook": #"{"start":\#(now - done * seconds),"seconds":\#(seconds),"boilsAt":\#(now + boilsIn),"calmed":false,"warned":false,"spilt":false}"#]
    }
    private func pressIcon(_ tool: BrainTool, _ help: String) throws {
        tool.event(try XCTUnwrap(find(tool) { $0.help == help || $0.text == help }, help).id, "tap")
    }

    func testAsksOnlyForWhatItLists() throws {
        let m = try XCTUnwrap(DropInToolFiles.manifest(in: XCTUnwrap(BrainBuilder.example)))
        XCTAssertEqual(Set((m.permissions ?? []).map(\.kind)), Set(ToolGuard.askable), "The example shows every permission a tool can have")
        XCTAssertFalse(try XCTUnwrap(BrainBuilder.guide).isEmpty)
    }

    func testCookingAGoodDish() async throws {
        try seed(cooking(done: 1, boilsIn: 60))
        let tool = try await make()
        try await until("smells right") { shows(tool, "Smells delicious!") }
        XCTAssertNotNil(tool.badge)
        XCTAssertTrue(tool.hasActiveWork, "Asks before quitting mid-cook")
        try press(tool, "Serve")
        try await until("served, after the animation", seconds: 8) { button(tool, "Next") != nil }
        XCTAssertTrue(shows(tool, "★★★★★"), texts(tool.main).joined(separator: "|"))
        XCTAssertNotNil(button(tool, "Film It"))
        let card = try XCTUnwrap(find(tool) { $0.text == "Recipe Card" }?.files?.first)
        XCTAssertTrue(try String(contentsOfFile: card, encoding: .utf8).contains("🪵 Log"))
        try press(tool, "Next")
        try await until("next") { shows(tool, "Best 5/5") && button(tool, "Cook")?.disabled == true }
    }

    func testBurntDishAndBoilingOver() async throws {
        try seed(cooking(done: 3, boilsIn: -1))
        let tool = try await make()
        try await until("on fire") { shows(tool, "It's on fire") && button(tool, "Stir") != nil }
        try press(tool, "Stir")
        try await until("calm") { button(tool, "Stir") == nil }
        try press(tool, "Serve")
        try await until("burnt") { shows(tool, "burnt to a crisp") }
        XCTAssertNil(button(tool, "Film It"))
    }

    func testPotSurvivesACrashAndTippingItOutAsksFirst() async throws {
        try seed(cooking(done: 0.1, boilsIn: 60))
        let tool = try await make()
        try await crash(tool)
        XCTAssertTrue(shows(tool, "Smells of nothing yet"))
        var carriedOn = false
        shelf.whileAsking = {
            DispatchQueue.main.async { carriedOn = true }
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        }
        try press(tool, "Tip It Out")
        try await until("asked") { shelf.asked == 1 }
        XCTAssertNotNil(button(tool, "Serve"), "Said no, so it's still cooking")
        try await until("other tools carry on during a question") { carriedOn }
        shelf.answer = true
        try press(tool, "Tip It Out")
        try await until("empty") { button(tool, "Cook") != nil }
    }

    func testPotKeepsCookingWithTheShelfClosed() async throws {
        try seed(cooking(done: 0.1, boilsIn: 60))
        let tool = try await make(idleSeconds: 0.2)
        let pid = tool.brainPID
        tool.closed()
        try await Task.sleep(nanoseconds: 1_000_000_000)
        XCTAssertEqual(tool.brainPID, pid)
    }

    func testDroppedThingsBecomeIngredients() async throws {
        let tool = try await make()
        let files = ["a", "b", "c", "d", "e"].map { data.appendingPathComponent("\($0).txt") }
        for f in files { try "x".write(to: f, atomically: true, encoding: .utf8) }
        _ = tool.handle(.files(files))
        try await until("full") { shows(tool, "The pot's full") }
        XCTAssertNotNil(find(tool) { $0.help == "a.txt" })
        let tile = try XCTUnwrap(find(tool) { $0.remove == "Take out a.txt" })
        tool.event(tile.id, "remove")
        try await until("gone") { find(tool) { $0.help == "a.txt" } == nil }
    }

    func testRefusingEverythingStillLeavesAGame() async throws {
        let tool = try await make()
        for name in ["Raid Downloads for a mystery ingredient", "Play or pause kitchen music"] {
            try pressIcon(tool, name)
            try await until("told: \(name)") { shows(tool, "You can allow it in Cookr's settings.") }
            tool.event(try XCTUnwrap(find(tool) { $0.kind == "banner" }).id, "tap")
            try await until("dismissed") { !shows(tool, "You can allow it") }
        }
        XCTAssertEqual(shelf.asked, 2)
        let downloads = home.appendingPathComponent("Downloads")
        try FileManager.default.createDirectory(at: downloads, withIntermediateDirectories: true)
        try "x".write(to: downloads.appendingPathComponent("tax.pdf"), atomically: true, encoding: .utf8)
        tool.setAllowed(.filesAndFolders, true)
        try await until("switched on") { tool.choices.allowed.contains(.filesAndFolders) }
        try pressIcon(tool, "Raid Downloads for a mystery ingredient")
        try await until("raided") { find(tool) { $0.help == "tax.pdf" } != nil }
    }

    /// Set BRAIN_SNAPSHOTS to a folder to save pictures of each stage.
    func testSnapshots() async throws {
        guard let path = ProcessInfo.processInfo.environment["BRAIN_SNAPSHOTS"] else { throw XCTSkip("Set BRAIN_SNAPSHOTS to run") }
        try seed(["order": order, "pot": logs, "best": "4"])
        var tool = try await make()
        try await snapshot(tool, "\(path)/cookr-1.png")
        tool.didDisable()
        try seed(cooking(done: 0.95, boilsIn: -1))
        tool = try await make()
        try await until("boiling") { button(tool, "Stir") != nil }
        try await snapshot(tool, "\(path)/cookr-2.png")
        try press(tool, "Serve")
        try await until("plating") { shows(tool, "★★★") }
        try await snapshot(tool, "\(path)/cookr-3.png")
        try await until("served") { button(tool, "Next") != nil }
        try await snapshot(tool, "\(path)/cookr-4.png")
    }
}
