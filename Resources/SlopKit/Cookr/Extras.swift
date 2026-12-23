import AVFoundation
import CoreGraphics
import Foundation
import ScreenCaptureKit

// H. Permissions. Only copy the one your tool needs, and list it in tool.json with a plain reason.
//
// Every one follows the same steps:
//   1. Ask with `allow(…)` when the user presses the button that needs it, never when the tool opens.
//   2. If it's false, say how to change it and carry on. The game can always be finished without any of these.
//   3. macOS may then ask about Slop Shelf. If macOS says no, show `Permission(…)`, which opens System Settings.

extension Cookr {
    @UIBuilder var extrasNotes: [UI] {
        if let p = macSaidNo {
            Permission(p, why: "macOS isn't letting Slop Shelf do that yet.", onRetry: { self.macSaidNo = nil }, onDismiss: { self.macSaidNo = nil })
        }
        if !note.isEmpty {
            Banner(note, onDismiss: { self.note = "" }) { Button("Settings") { self.note = ""; self.showSettings() }.plain() }
        }
    }
    private func ask(_ p: SlopPermission, _ what: String) async -> Bool {
        if await allow(p) { return true }
        note = "\(what) is switched off for Cookr. You can allow it in Cookr's settings."
        return false
    }

    @UIBuilder var extrasButtons: [UI] {
        IconButton("music.note", "Play or pause kitchen music") { Task { await self.music() } }
        IconButton("shippingbox.fill", "Raid Downloads for a mystery ingredient") { Task { await self.raidDownloads() } }
    }

    // MARK: Files and folders

    private func raidDownloads() async {
        guard await ask(.filesAndFolders, "Using your folders") else { return }
        let downloads = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads").path
        // macOS may stop here to ask, so keep it off the main thread or the tool looks frozen
        let names = await Task.detached { try? FileManager.default.contentsOfDirectory(atPath: downloads) }.value
        guard let names else { macSaidNo = .filesAndFolders; return }
        guard let name = names.filter({ !$0.hasPrefix(".") }).randomElement() else { problem = "Your Downloads folder is empty."; return }
        add(.mystery(name))
    }

    // MARK: Controlling another app

    private func music() async {
        guard await ask(.automation, "Controlling other apps") else { return }
        let answer = await Task.detached { () -> String in
            let p = Process(), errors = Pipe()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            p.arguments = ["-e", "tell application \"Music\" to playpause"]
            p.standardError = errors
            do { try p.run() } catch { return error.localizedDescription }
            let said = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            p.waitUntilExit()
            return p.terminationStatus == 0 ? "" : said
        }.value
        if answer.contains("-1743") { macSaidNo = .automation } else if !answer.isEmpty { problem = "Music didn't respond." }
    }

    // MARK: Microphone

    var blowButton: UI {
        Button(listening ? "Blow now…" : "Blow on It", symbol: "wind") { Task { await self.blow() } }.disabled(listening)
    }
    private func blow() async {
        guard !listening, await ask(.microphone, "The microphone") else { return }
        guard await AVCaptureDevice.requestAccess(for: .audio) else { macSaidNo = .microphone; return }
        // Only the loudness is used. Nothing is kept.
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatAppleLossless, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 1]
        guard let recorder = try? AVAudioRecorder(url: URL(fileURLWithPath: "/dev/null"), settings: settings) else { problem = "Couldn't use the microphone."; return }
        recorder.isMeteringEnabled = true
        guard recorder.record() else { problem = "Couldn't use the microphone."; return }
        listening = true
        defer { recorder.stop(); listening = false }
        while cook?.isBoilingOver == true {
            recorder.updateMeters()
            if recorder.averagePower(forChannel: 0) > -18 { return calm() }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
    }

    // MARK: Screen and sound recording

    var clip: String? {
        get { let path = dishes.appendingPathComponent("Clip.mp4").path; return FileManager.default.fileExists(atPath: path) ? path : nil }
        set { if newValue == nil { try? FileManager.default.removeItem(at: dishes.appendingPathComponent("Clip.mp4")) } }
    }
    @UIBuilder func filmButtons(_ dish: Dish) -> [UI] {
        if let clip {
            Button("Clip", symbol: "film") {}.help("Drag it to Finder or any app").dragsOut([clip])
            IconButton("play.fill", "Watch the clip") { self.open(clip) }
        } else if dish.stars >= 4 {
            Button("Film It", symbol: "video.fill") { Task { await self.film() } }.tint(.red).disabled(filming)
        }
    }

    /// The serving animation: a few big emoji, changed ten times a second for three seconds.
    @UIBuilder func platingUp(_ dish: Dish) -> [UI] {
        let garnish = ["✨", "🌿", "🎉", "⭐️"]
        Column(spacing: 6) {
            Text((0..<7).map { ($0 + frame) % 3 == 0 ? garnish[($0 + frame / 3) % 4] : "　" }.joined()).size(22)
            Text(dish.emoji).size(min(30 + Double(frame) * 3, 84))
            Text(String(repeating: "★", count: min(frame / 5, dish.stars)) + " ").size(24).tint(.yellow)
            Text(frame > 22 ? dish.name : " ").style(.title)
        }
    }
    func plateUp() async {
        guard frame < 0 else { return }
        for n in 0..<32 {
            frame = n
            if n % 5 == 0, n < 25 { play(n == 20 ? "Hero" : "Tink") }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        frame = -1
    }

    private func film() async {
        guard !filming, frame < 0 else { return }
        guard #available(macOS 15, *) else { problem = "Filming needs macOS 15 or later."; return }
        guard await ask(.screenRecording, "Recording the screen") else { return }
        // Without a window of its own, a tool has to wake macOS's screen system first
        _ = CGMainDisplayID()
        // Only check: asking would show a macOS pop-up as well as the shelf's own card, which opens the right setting
        guard CGPreflightScreenCaptureAccess() else { macSaidNo = .screenRecording; return }
        filming = true
        holdOpen(true)
        defer { filming = false; holdOpen(false) }
        do {
            let camera = try await Camera.start(saving: dishes.appendingPathComponent("Clip.mp4"))
            await plateUp()
            try await camera.stop()
        } catch {
            clip = nil
            problem = "Couldn't film it. \(error.localizedDescription)"
        }
    }
}

@available(macOS 15, *)
private final class Camera: NSObject, SCRecordingOutputDelegate, @unchecked Sendable {
    private var stream: SCStream?
    private let ended = AsyncStream<Error?>.makeStream()

    static func start(saving file: URL) async throws -> Camera {
        let everything = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        // The shelf started this tool, so it is the parent
        guard let shelf = everything.windows.filter({ $0.owningApplication?.processID == getppid() }).max(by: { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }),
              let display = everything.displays.first(where: { $0.frame.intersects(shelf.frame) }) else {
            throw NSError(domain: "Cookr", code: 1, userInfo: [NSLocalizedDescriptionKey: "Slop Shelf's window wasn't found."])
        }
        // Leave out every other app, so nothing private ends up in the clip
        let others = everything.applications.filter { $0.processID != getppid() }
        let setup = SCStreamConfiguration()
        let size = CGSize(width: 520, height: min(360, shelf.frame.height))
        setup.sourceRect = CGRect(x: shelf.frame.midX - size.width / 2 - display.frame.minX, y: shelf.frame.minY - display.frame.minY, width: size.width, height: size.height)
        setup.width = Int(size.width) * 2
        setup.height = Int(size.height / 2) * 4
        setup.showsCursor = false
        setup.capturesAudio = true

        let camera = Camera()
        let save = SCRecordingOutputConfiguration()
        save.outputURL = file
        save.outputFileType = .mp4
        try? FileManager.default.removeItem(at: file)
        let stream = SCStream(filter: SCContentFilter(display: display, excludingApplications: others, exceptingWindows: []), configuration: setup, delegate: nil)
        try stream.addRecordingOutput(SCRecordingOutput(configuration: save, delegate: camera))
        try await stream.startCapture()
        camera.stream = stream
        return camera
    }
    /// Returns once the file is complete.
    func stop() async throws {
        try await stream?.stopCapture()
        for await problem in ended.stream { if let problem { throw problem }; return }
    }
    func recordingOutputDidFinishRecording(_ output: SCRecordingOutput) { ended.continuation.yield(nil) }
    func recordingOutput(_ output: SCRecordingOutput, didFailWithError error: Error) { ended.continuation.yield(error) }
}
