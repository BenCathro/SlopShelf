import XCTest
@testable import ShelfCore
@testable import VidRippaTool

final class SlopShelfTests: XCTestCase {

    // MARK: - ShelfVersion Tests

    func testVersionComparisonHandlesNumericSegmentsAndSubstrings() {
        // Previously `!have.contains(latest)` failed on substring cases like "2026.12.10" vs "2026.12.1" or "7.1.1" vs "7.1"
        XCTAssertFalse(ShelfVersion.isNewer("2026.12.1", than: "2026.12.10"))
        XCTAssertTrue(ShelfVersion.isNewer("2026.12.10", than: "2026.12.1"))
        XCTAssertFalse(ShelfVersion.isNewer("7.1", than: "7.1.1"))
        XCTAssertTrue(ShelfVersion.isNewer("7.1.2", than: "7.1.1"))
        XCTAssertFalse(ShelfVersion.isNewer("v1.0.0", than: "1.0.0"))
        XCTAssertTrue(ShelfVersion.isNewer("v1.1.0", than: "1.0.9"))
        XCTAssertFalse(ShelfVersion.isNewer("2026.03.05", than: "2026.3.5"))
    }

    // MARK: - Logger Redaction Tests

    func testLogRedactionStripsHomeDirectory() {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let raw = "Saved file to \(home)/Movies/Client Project/render.mov"
        let redacted = ShelfLogger.redact(raw)
        XCTAssertFalse(redacted.contains(home))
        XCTAssertTrue(redacted.contains("~/Movies/Client Project/render.mov"))
    }

    // MARK: - Drop-In Manifest Parsing Tests

    func testDropInManifestDecodesCleanly() throws {
        let json = """
        {
          "id": "pdf-shrink",
          "name": "PDF Shrink",
          "version": "1.0.0",
          "tagline": "Compress PDFs",
          "symbol": "doc.zipper",
          "kind": "script",
          "entrypoint": "run.py",
          "interpreter": "/usr/bin/env",
          "interpreterArgs": ["python3"],
          "accepts": ["files"],
          "fileExtensions": ["pdf"],
          "fields": [
            { "id": "quality", "label": "Quality", "type": "picker", "options": ["screen", "ebook"], "defaultValue": "ebook" }
          ],
          "actionTitle": "Compress"
        }
        """
        let manifest = try JSONDecoder().decode(DropInManifest.self, from: Data(json.utf8))
        XCTAssertEqual(manifest.id, "pdf-shrink")
        XCTAssertEqual(manifest.fileExtensions, ["pdf"])
        XCTAssertEqual(manifest.fields?.first?.defaultValue, "ebook")
    }

    // MARK: - VidRippa Format & Edge Case Tests

    func testIntermediateStreamFileDetectionDoesNotRejectFLV() {
        XCTAssertTrue(VidRippaFormat.isIntermediateStreamFile("src.f137.mp4"))
        XCTAssertTrue(VidRippaFormat.isIntermediateStreamFile("src.f251.webm"))
        XCTAssertFalse(VidRippaFormat.isIntermediateStreamFile("src.flv"))
        XCTAssertFalse(VidRippaFormat.isIntermediateStreamFile("src.f4v"))
        XCTAssertFalse(VidRippaFormat.isIntermediateStreamFile("src.mkv"))
    }

    func testTimeParsingAndURLStartExtraction() {
        XCTAssertEqual(VidRippaFormat.parseTime("1:32"), 92)
        XCTAssertEqual(VidRippaFormat.parseTime("1:02:03"), 3723)
        XCTAssertEqual(VidRippaFormat.parseTime("1m32s"), 92)
        XCTAssertEqual(VidRippaFormat.parseTime("92"), 92)
        XCTAssertNil(VidRippaFormat.parseTime("not-a-time"))
        XCTAssertEqual(VidRippaFormat.startTimeFromURL("https://youtu.be/abc123?t=92"), "1:32")
        XCTAssertEqual(VidRippaFormat.startTimeFromURL("https://www.youtube.com/watch?v=abc123&t=1m05s"), "1:05")
    }

    func testSafeNameSanitizesColonsAndInvalidChars() {
        XCTAssertEqual(VidRippaFormat.safeName("Title: Part 1 / Cut?"), "Title - Part 1 Cut")
        XCTAssertEqual(VidRippaFormat.safeName("   ...   "), "video")
    }

    func testEditorConversionRules() {
        XCTAssertFalse(VideoEditor.resolve.needsConvert("h264", vp9HW: false, av1HW: false))
        XCTAssertFalse(VideoEditor.resolve.needsConvert("hevc", vp9HW: false, av1HW: false))
        XCTAssertFalse(VideoEditor.resolve.needsConvert("av1", vp9HW: true, av1HW: true))
        XCTAssertTrue(VideoEditor.resolve.needsConvert("av1", vp9HW: true, av1HW: false))
        XCTAssertTrue(VideoEditor.finalcut.needsConvert("vp9", vp9HW: true, av1HW: true))
        XCTAssertTrue(VideoEditor.premiere.needsConvert("av1", vp9HW: true, av1HW: true))
    }

    @MainActor
    func testSmartInputRoutingMatchesYouTubeExactAndWebFallback() {
        let model = ShelfModel()
        let vidRippa = VidRippaTool()
        let dummyHost = DummyHost()
        model.setTools([vidRippa], host: dummyHost)

        let ytURL = URL(string: "https://www.youtube.com/watch?v=dQw4w9WgXcQ")!
        let ytRoute = model.bestTool(for: .webURL(ytURL))
        XCTAssertEqual(ytRoute?.tool.id, "vidrippa")
        XCTAssertEqual(ytRoute?.match, .exact(label: "Drop YouTube link for VidRippa"))

        let vimeoURL = URL(string: "https://vimeo.com/123456")!
        let vimeoRoute = model.bestTool(for: .webURL(vimeoURL))
        XCTAssertEqual(vimeoRoute?.tool.id, "vidrippa")
        XCTAssertEqual(vimeoRoute?.match, .fallback(label: "Drop video link for VidRippa"))
    }
}

@MainActor
private final class DummyHost: ShelfHostContext {
    var isShelfOpen: Bool { false }
    var activePanelWindow: NSWindow? { nil }
    var activeHostScreen: NSScreen? { nil }
    var soundEnabled: Bool { false }
    func setHold(_ held: Bool) {}
    func releaseHold(for seconds: Double) {}
    func closeShelfNow() {}
    func openTool(id: String, byHand: Bool) {}
    func notifyClosedShelf(toolID: String, badge: ShelfBadge, message: String) {}
    func showFeedback(prefillTitle: String?, prefillDetails: String?) {}
    func updateMenuBarSummary() {}
    func confirmModal(title: String, message: String, confirmTitle: String, cancelTitle: String) -> Bool { false }
    func alertModal(title: String, message: String) {}
}
