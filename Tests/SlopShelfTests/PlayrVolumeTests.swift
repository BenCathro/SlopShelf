import WebKit
import XCTest
@testable import YTMusicTool

/// YouTube's page turns itself up to full when the track changes. Uses a stand-in page, so it makes no sound.
@MainActor
final class PlayrVolumeTests: XCTestCase {
    func testThePageCannotTurnTheMusicUp() async throws {
        let engine = YTMusicWebEngine()
        defer { engine.stop() }
        engine.targetVolume = 0.2
        engine.ensureStarted()
        let page = try XCTUnwrap(engine.webView)
        func load() async throws {
            page.loadHTMLString("<title>stand-in</title><video></video><script>document.querySelector('video').volume = 1</script>", baseURL: nil)
            for _ in 0..<100 {
                if try await page.evaluateJavaScript("document.title === 'stand-in' && document.readyState === 'complete'") as? Bool == true { return }
                try await Task.sleep(nanoseconds: 50_000_000)
            }
            XCTFail("The stand-in page didn't load")
        }
        func volume(_ js: String) async throws -> Double { try await page.evaluateJavaScript("(() => { \(js) })()") as? Double ?? -1 }
        let nextTrack = "const v = document.querySelector('video'); v.volume = 1; return v.volume"
        let newPlayer = "const v = document.createElement('video'); v.play().catch(() => {}); return v.volume"

        try await load()
        var now = try await volume("return document.querySelector('video').volume")
        XCTAssertEqual(now, 0.2, accuracy: 0.001, "As the page loads")
        now = try await volume(nextTrack)
        XCTAssertEqual(now, 0.2, accuracy: 0.001, "When the track changes")
        now = try await volume(newPlayer)
        XCTAssertEqual(now, 0.2, accuracy: 0.001, "When the page makes a new player")

        // Playr's own slider and mute still work, and the next page starts the same way
        for (level, muted, expected) in [(0.6, false, 0.6), (0.6, true, 0)] {
            engine.setVolume(level, muted: muted)
            for _ in 0..<40 {
                now = try await volume("return document.querySelector('video').volume")
                if abs(now - expected) < 0.001 { break }
                try await Task.sleep(nanoseconds: 50_000_000)
            }
            XCTAssertEqual(now, expected, accuracy: 0.001)
            now = try await volume(nextTrack)
            XCTAssertEqual(now, expected, accuracy: 0.001)
            try await load()
            now = try await volume(nextTrack)
            XCTAssertEqual(now, expected, accuracy: 0.001, "After loading another page")
        }
    }
}
