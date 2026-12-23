import XCTest
@testable import YTMusicTool

/// Asks YouTube Music for a real song, very quietly. Needs the internet, so it only runs with `PLAYR_LIVE=1`.
@MainActor
final class PlayrLiveTests: XCTestCase {
    func testASongPlaysOrSaysWhyNot() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["PLAYR_LIVE"] == "1", "Set PLAYR_LIVE=1 to ask for a real song")
        let engine = YTMusicWebEngine()
        defer { engine.stop() }
        var track = YTMusicTrack()
        engine.onTrackUpdate = { track = $0 }
        engine.targetVolume = 0.02
        engine.ensureStarted()
        try await Task.sleep(nanoseconds: 4_000_000_000)
        // A fresh browser profile gets the cookie page first: turn the optional cookies down
        let reject = """
        (() => {
          if (!location.host.startsWith('consent.')) return false;
          [...document.querySelectorAll('button, input[type=submit]')].find(b => /reject all/i.test(b.textContent + b.value + b.ariaLabel))?.click();
          return true;
        })()
        """
        if try await engine.webView?.evaluateJavaScript(reject) as? Bool == true {
            try await Task.sleep(nanoseconds: 4_000_000_000)
        }

        engine.playShelfItem(YTMusicShelfItem(id: "song", title: "Thinking out Loud", subtitle: "", artworkURL: nil, href: "watch?v=lp-EO5I60KA"))
        var first: Double?
        for _ in 0..<20 {
            try await Task.sleep(nanoseconds: 1_000_000_000)
            await engine.pollTrackState()
            if track.isPlaying, let start = first, track.elapsed > start { break }
            if track.isPlaying, first == nil { first = track.elapsed }
            if track.playbackProblem != nil { break }
        }
        print("Playr live result: playing \(track.isPlaying), at \(track.elapsed)s, problem: \(track.playbackProblem ?? "none"), signed in: \(engine.isSignedIn)")
        if let problem = track.playbackProblem {
            XCTAssertFalse(track.isPlaying, "Said it was playing while YouTube refused: \(problem)")
        } else {
            XCTAssertTrue(track.isPlaying && track.elapsed > (first ?? .infinity), "No sound and no reason given")
        }
    }
}
