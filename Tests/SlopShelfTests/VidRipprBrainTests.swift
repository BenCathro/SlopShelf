import AppKit
import ShelfCore
import ShelfUI
import SlopWire
import SwiftUI
import XCTest
@testable import ShelfBrains
@testable import VidRippaTool

/// Uses stand-ins for yt-dlp and ffmpeg, so nothing is fetched from the internet.
final class VidRipprBrainTests: BrainTestCase {
    private var marker = "", movies: URL!

    private func script(_ name: String, _ text: String) throws {
        let file = data.appendingPathComponent("bin/\(name)")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try ("#!/bin/sh\n" + text).write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
    }

    private func make(asked: Bool = true, bin: String? = nil) async throws -> BrainTool {
        marker = "8\(Int.random(in: 100_000...999_999))"
        movies = data.appendingPathComponent("My Movies")
        try FileManager.default.createDirectory(at: movies, withIntermediateDirectories: true)
        try script("yt-dlp", """
        for a in "$@"; do last="$a"; case "$p" in -o) out="${a%src.*}";; --load-info-json) info="$a";; esac; p="$a"; done
        case "$1" in --version) echo 2026.01.01; exit;; esac
        case "$*" in *" -J "*)
          case "$last" in *missing*) echo "ERROR: Video unavailable" >&2; exit 1;; esac
          id=$(basename "$last")
          echo '{"id":"'$id'","title":"The '$id' video","channel":"Test Channel","duration":60,"epoch":'$(date +%s)',"formats":[
            {"format_id":"137","vcodec":"avc1.64","acodec":"none","width":1920,"height":1080,"fps":25,"vbr":4000,"tbr":4000,"ext":"mp4","protocol":"https"},
            {"format_id":"136","vcodec":"avc1.64","acodec":"none","width":1280,"height":720,"fps":25,"vbr":2000,"tbr":2000,"ext":"mp4","protocol":"https"},
            {"format_id":"140","vcodec":"none","acodec":"mp4a.40.2","abr":128,"tbr":128,"ext":"m4a","protocol":"https"}]}'; exit;;
        esac
        echo "[download] Destination: x"
        echo "YTG 500 1000 NA NA NA"
        echo part > "${out}src.f137.mp4"
        if grep -q '"id":"slow' "$info"; then sleep \(marker) & wait; fi
        if grep -q '"id":"bad' "$info"; then echo "ERROR: The download broke" >&2; exit 1; fi
        echo "$*" > "${out}src.mkv"
        """)
        for name in ["deno", "yt-dlp-app/yt-dlp_macos"] { try script(name, "echo x 1.0") }
        try script("ffprobe", """
        echo '{"streams":[{"codec_type":"video","codec_name":"h264"},{"codec_type":"audio","codec_name":"aac"}],"format":{"duration":"60"}}'
        """)
        try script("ffmpeg", """
        case "$1" in -version) echo ffmpeg version 8.0; exit;; esac
        while [ $# -gt 0 ]; do [ "$1" = -i ] && in="$2"; last="$1"; shift; done
        echo out_time_us=30000000; cp "$in" "$last"
        """)
        // The link on the user's own clipboard and the update check aren't part of these tests
        try seedSaved("notes", json: """
        {"clipSeen":\(NSPasteboard.general.changeCount),"lastSubmitted":"","lastUpdateCheck":\(Date().timeIntervalSinceReferenceDate),"updates":[]}
        """)
        if asked { seed("tool.vidrippa.editorAsked", true) }
        seed("tool.vidrippa.lastFolder", movies.path)
        let tool = builtIn(VidRippaTool.toolManifest, env: ["SLOPSHELF_BIN": bin ?? data.appendingPathComponent("bin").path], match: VidRippaTool.match) {
            AnyView(VidRipprIconView(size: $0))
        }
        tool.didEnable()
        try await until("first screen", seconds: 10) { tool.status == .running }
        tool.opened(byHand: true)
        return tool
    }
    private func link(_ id: String) -> URL { URL(string: "https://example.test/\(id)")! }
    private func look(_ tool: BrainTool, _ id: String) async throws {
        _ = tool.handle(.webURL(link(id)))
        try await until("details for \(id)", seconds: 10) { shows(tool, "The \(id) video") && button(tool, "Download") != nil }
    }
    private func files(_ folder: URL? = nil) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: (folder ?? movies).path)) ?? []).sorted()
    }
    private var records: [String] { files(data.appendingPathComponent("ToolData/Downloads")) }

    func testLinkOptionsAndDownload() async throws {
        let tool = try await make(asked: false)
        try await until("editor question") { shows(tool, "Where do you edit?") }
        try press(tool, "DaVinci Resolve")
        try await until("link box") { find(tool) { $0.kind == "textbox" } != nil }
        XCTAssertEqual(tool.canHandle(.webURL(URL(string: "https://youtu.be/abc")!)), .exact(label: "Drop YouTube link for VidRippr"))
        XCTAssertEqual(tool.menuBarItems().map(\.title), ["VidRippa: Download Video…", "Open VidRippa Folder", "Check for VidRippr Updates…"])
        XCTAssertEqual(tool.menuBarItems().first?.keyEquivalent, "d")

        tool.event(try XCTUnwrap(find(tool) { $0.kind == "textbox" }).id, "change") { $0.text = "nonsense" }
        try await until("not a link") { shows(tool, "That doesn't look like a link.") && tool.keepsOpen }
        tool.event(try XCTUnwrap(find(tool) { $0.kind == "textbox" }).id, "change") { $0.text = "https://example.test/missing" }
        try await until("bad link") { shows(tool, "Couldn't read that link: Video unavailable") && button(tool, "Try again") != nil }

        try await look(tool, "fast")
        XCTAssertTrue(shows(tool, "Original quality, no re-encode"))
        XCTAssertNotNil(button(tool, "My Movies"))
        tool.event(try XCTUnwrap(find(tool) { $0.help == "More options" }).id, "tap")
        try await until("options") { shows(tool, "Frame rate") }
        let quality = try XCTUnwrap(find(tool) { $0.kind == "choice" && $0.detail == "Quality" })
        XCTAssertEqual(quality.children?.compactMap { $0.cells?.first }, ["1920×1080", "1280×720"])
        XCTAssertEqual(quality.children?.first?.on, true)
        tool.event(quality.children![1].id, "tap")
        try await until("720p chosen") { find(tool) { $0.kind == "choice" && $0.detail == "Quality" }?.text?.hasPrefix("720p") == true }

        tool.event(try XCTUnwrap(find(tool) { $0.kind == "toggle" }).id, "change") { $0.on = true }
        try await until("time boxes") { find(tool) { $0.detail == "To end" } != nil }
        try press(tool, "Download")
        try await until("needs a start") { shows(tool, "Start time not recognised") }
        tool.event(try XCTUnwrap(find(tool) { $0.detail == "From 1:32" }).id, "change") { $0.text = "0:10" }
        tool.event(try XCTUnwrap(find(tool) { $0.detail == "To end" }).id, "change") { $0.text = "0:20" }
        try await until("times in") { find(tool) { $0.detail == "To end" }?.text == "0:20" }
        try press(tool, "Download")
        try await until("saved", seconds: 10) { shows(tool, "Saved to My Movies") }
        XCTAssertEqual(files().count, 1, "Only the finished file, with no working folder left: \(files())")
        XCTAssertTrue(files()[0].hasPrefix("Test Channel - The fast video ("), files()[0])
        let arguments = try String(contentsOf: movies.appendingPathComponent(files()[0]), encoding: .utf8)
        XCTAssertTrue(arguments.contains("-f 136+140") && arguments.contains("--download-sections *10.0-20.0"), arguments)
        XCTAssertEqual(records, [])
        XCTAssertFalse(tool.hasActiveWork)
        XCTAssertNil(tool.badge)
        NSLog("MEASURED VidRippr brain %.1f MB", memoryMB(try XCTUnwrap(tool.brainPID)))
    }

    func testCancelFailRetryAndSeveralAtOnce() async throws {
        let tool = try await make()
        try await look(tool, "slow1")
        try press(tool, "Download")
        try await until("running", seconds: 10) { helperRunning(marker) && tool.hasActiveWork && tool.menuBarTitle?.hasSuffix("%") == true }
        XCTAssertEqual(records.count, 1)
        try press(tool, "Download another (this one carries on)")
        try await look(tool, "bad")
        try press(tool, "Download")
        try await until("failed", seconds: 10) { shows(tool, "The download broke") }
        XCTAssertTrue(shows(tool, "The slow1 video"), "The other download carries on")
        XCTAssertTrue(helperRunning(marker))
        try press(tool, "Try another quality")
        try await until("back to the details") { button(tool, "Download") != nil && shows(tool, "Frame rate") && !shows(tool, "The download broke") }
        try press(tool, "Clear this video")
        try await until("cleared") { find(tool) { $0.kind == "textbox" } != nil }

        try press(tool, "Cancel download")
        try await until("cancelled", seconds: 5) { !helperRunning(marker) && !tool.hasActiveWork && files().isEmpty && records.isEmpty }
        XCTAssertNil(tool.badge)
        XCTAssertNil(tool.menuBarTitle)
    }

    func testCrashAndFreezeWhileDownloading() async throws {
        let tool = try await make()
        // Another download's working folder, which must be left alone
        let other = movies.appendingPathComponent(".vidrippa-other-ABC123")
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        for stop in ["crash", "freeze"] {
            try await look(tool, "slow-\(stop)")
            try press(tool, "Download")
            try await until("running", seconds: 10) { helperRunning(marker) }
            XCTAssertEqual(files().count, 2)
            if stop == "crash" { try await crash(tool) } else { try await checkFreezeAndRestart(tool) }
            try await until("helpers stopped", seconds: 3) { !helperRunning(marker) }
            XCTAssertTrue(shows(tool, "VidRippr stopped before this finished"))
            XCTAssertFalse(tool.hasActiveWork)
            XCTAssertEqual(records, [])
            try await until("tidied", seconds: 4) { files() == [other.lastPathComponent] }
            try press(tool, "Try another quality")
            try await until("ready to try again") { button(tool, "Download") != nil && shows(tool, "The slow-\(stop) video") }
            try press(tool, "Clear this video")
            try await until("cleared") { find(tool) { $0.kind == "textbox" } != nil }
        }
    }

    func testQuitWhileDownloading() async throws {
        let tool = try await make()
        try await look(tool, "slow")
        try press(tool, "Download")
        try await until("running", seconds: 10) { helperRunning(marker) && tool.hasActiveWork }
        let pid = try XCTUnwrap(tool.brainPID)
        tool.didDisable()
        try await until("all gone", seconds: 3) { kill(pid, 0) != 0 && !helperRunning(marker) }
        XCTAssertEqual(files(), [])
        XCTAssertEqual(records, [])
    }

    /// A real download with the real tools, from a small video served by this Mac.
    /// Set VIDRIPPR_BIN to a folder holding yt-dlp, deno, ffmpeg and ffprobe.
    func testRealToolsOnALocalVideo() async throws {
        guard let bin = ProcessInfo.processInfo.environment["VIDRIPPR_BIN"] else { throw XCTSkip("Set VIDRIPPR_BIN to run") }
        let site = data.appendingPathComponent("site"), port = Int.random(in: 20_000...60_000)
        try FileManager.default.createDirectory(at: site, withIntermediateDirectories: true)
        try await ProcessRunner.run(URL(fileURLWithPath: "\(bin)/ffmpeg"), [
            "-v", "error", "-f", "lavfi", "-i", "testsrc=size=640x360:rate=25:duration=4", "-f", "lavfi", "-i", "sine=duration=4",
            "-c:v", "h264_videotoolbox", "-c:a", "aac", "-shortest", site.appendingPathComponent("clip.mp4").path
        ])
        let server = Task { try? await ProcessRunner.run(URL(fileURLWithPath: "/usr/bin/python3"), ["-m", "http.server", "\(port)", "--bind", "127.0.0.1", "-d", site.path]) }
        defer { server.cancel() }
        try await Task.sleep(nanoseconds: 800_000_000)
        let tool = try await make(bin: bin)
        _ = tool.handle(.webURL(URL(string: "http://127.0.0.1:\(port)/clip.mp4")!))
        try await until("details", seconds: 40) { button(tool, "Download") != nil }
        try press(tool, "Download")
        try await until("saved", seconds: 40) { shows(tool, "Saved to My Movies") || shows(tool, "Download failed") }
        XCTAssertTrue(shows(tool, "Saved to My Movies"), texts(tool.main).joined(separator: " | "))
        XCTAssertEqual(files().count, 1)
        let probe = try await ProcessRunner.run(URL(fileURLWithPath: "\(bin)/ffprobe"), ["-v", "error", "-show_entries", "stream=codec_name", "-of", "csv=p=0", movies.appendingPathComponent(files()[0]).path])
        XCTAssertTrue(probe.contains("h264") && probe.contains("aac"), probe)
    }

    func testSnapshots() async throws {
        guard let path = ProcessInfo.processInfo.environment["BRAIN_SNAPSHOTS"] else { throw XCTSkip("Set BRAIN_SNAPSHOTS to run") }
        let tool = try await make()
        try await snapshot(tool, "\(path)/vidrippr-link-new.png")
        try await look(tool, "slow")
        tool.event(try XCTUnwrap(find(tool) { $0.help == "More options" }).id, "tap")
        try await until("options") { shows(tool, "Frame rate") }
        try await snapshot(tool, "\(path)/vidrippr-details-new.png")
        try press(tool, "Download")
        try await until("running", seconds: 10) { helperRunning(marker) }
        try await snapshot(tool, "\(path)/vidrippr-job-new.png")

        let old = VidRippaTool()
        old.form.askEditor = false
        try await snapshot(old, "\(path)/vidrippr-link-old.png")
        let raw = try await ProcessRunner.run(data.appendingPathComponent("bin/yt-dlp"), ["x", "-J", "slow"])
        let info = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(raw.utf8)) as? MediaJSON)
        old.form.folder = "My Movies"
        old.form.info = info
        old.form.more = true
        try await snapshot(old, "\(path)/vidrippr-details-old.png")
        let job = DownloadJob(DownloadRequest(url: "x", start: nil, end: nil, dest: movies, info: info), try XCTUnwrap(old.form.cachedPlan))
        job.dlFraction = 0.5
        job.status = "Downloading"
        old.form.jobs = [job]
        old.form.current = job
        try await snapshot(old, "\(path)/vidrippr-job-old.png")
    }
}
