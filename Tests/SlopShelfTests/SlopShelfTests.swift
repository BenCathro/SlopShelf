import XCTest
@testable import AppCleanseTool
@testable import DropZoneTool
@testable import ShelfCore
@testable import ShortcutsPickerTool
@testable import SlopperTool
@testable import VidRippaTool
@testable import YTMusicTool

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
    func testSmartInputRoutingAcrossAllBuiltInTools() {
        let model = ShelfModel()
        let vidRippa = VidRippaTool()
        let dropZone = DropZoneTool()
        let shortcuts = ShortcutsPickerTool()
        let ytMusic = YTMusicTool()
        let dummyHost = DummyHost()
        model.setTools([vidRippa, dropZone, shortcuts, ytMusic], host: dummyHost)
        // Explicitly enable tools for routing tests (new installs start with a raw shelf)
        for t in [vidRippa, dropZone, shortcuts, ytMusic] {
            model.setEnabled(t.id, enabled: true)
        }

        // YouTube video → VidRippa (.exact)
        let ytURL = URL(string: "https://www.youtube.com/watch?v=dQw4w9WgXcQ")!
        let ytRoute = model.bestTool(for: .webURL(ytURL))
        XCTAssertEqual(ytRoute?.tool.id, "vidrippa")
        XCTAssertEqual(ytRoute?.match, .exact(label: "Drop YouTube link for VidRippr"))

        // YouTube Music URL → YT Music (.exact beats VidRippa's .fallback)
        let ytmURL = URL(string: "https://music.youtube.com/watch?v=abc123")!
        let ytmRoute = model.bestTool(for: .webURL(ytmURL))
        XCTAssertEqual(ytmRoute?.tool.id, "ytmusic")

        // Generic video URL → VidRippa (.fallback)
        let vimeoURL = URL(string: "https://vimeo.com/123456")!
        let vimeoRoute = model.bestTool(for: .webURL(vimeoURL))
        XCTAssertEqual(vimeoRoute?.tool.id, "vidrippa")
        XCTAssertEqual(vimeoRoute?.match, .fallback(label: "Drop video link for VidRippr"))

        // Dropped file → Drop Zone (.preferred beats Shortcuts' .fallback!)
        let tmpFile = FileManager.default.temporaryDirectory.appendingPathComponent("test.mov")
        let fileRoute = model.bestTool(for: .files([tmpFile]))
        XCTAssertEqual(fileRoute?.tool.id, "dropzone")

        // Dropped text → Shortcuts (.fallback)
        let textRoute = model.bestTool(for: .text("Hello world"))
        XCTAssertEqual(textRoute?.tool.id, "shortcuts")
    }

    func testShortcutsCLIParsesLinesCleanly() {
        let raw = "  Compress Video \n\nQuick Note\n  Export Stills  \n"
        XCTAssertEqual(ShortcutsCLI.parseLines(raw), ["Compress Video", "Quick Note", "Export Stills"])
    }

    func testYTMusicParsesDesktopAndBrowserPayloads() {
        let desktopPayload: [String: Any] = [
            "title": "Midnight City",
            "artist": "M83",
            "album": "Hurry Up, We're Dreaming",
            "imageSrc": "https://lh3.googleusercontent.com/art.jpg",
            "isPaused": false,
            "elapsedSeconds": 42,
            "songDuration": 243,
            "isLiked": true
        ]
        let t1 = YTMusicBackend.parseDesktopJSON(desktopPayload, port: 26538)
        XCTAssertEqual(t1?.title, "Midnight City")
        XCTAssertEqual(t1?.artist, "M83")
        XCTAssertEqual(t1?.isPlaying, true)
        XCTAssertEqual(t1?.isLiked, true)
        XCTAssertEqual(t1?.source, .desktopApp(port: 26538))

        let browserPayload: [String: Any] = [
            "title": "Resonance",
            "artist": "HOME",
            "album": "Odyssey",
            "art": "https://lh3.googleusercontent.com/home.jpg",
            "playing": true,
            "elapsed": 12.5,
            "duration": 212.0,
            "liked": false
        ]
        let t2 = YTMusicBackend.parseBrowserJSON(browserPayload, browserName: "Chrome", bundleID: "com.google.Chrome")
        XCTAssertEqual(t2?.title, "Resonance")
        XCTAssertEqual(t2?.isPlaying, true)
        XCTAssertEqual(t2?.source, .browser(name: "Chrome", bundleID: "com.google.Chrome", jsEnabled: true))
    }

    @MainActor
    func testYTMusicClockFormatting() {
        XCTAssertEqual(YTMusicModel.formatClock(0), "0:00")
        XCTAssertEqual(YTMusicModel.formatClock(92), "1:32")
        XCTAssertEqual(YTMusicModel.formatClock(3665), "1:01:05")
        XCTAssertEqual(YTMusicModel.formatClock(.nan), "0:00")
    }

    @MainActor
    func testYTMusicShelfItemParsing() {
        let raw: [[String: Any]] = [
            ["id": "browse/MPREb_1", "title": "Random Access Memories", "subtitle": "Album • Daft Punk", "art": "https://lh3.googleusercontent.com/ram.jpg", "href": "browse/MPREb_1"],
            ["id": "", "title": "", "href": ""], // skipped
            ["id": "playlist?list=PL123", "title": "Editing Focus", "subtitle": "Playlist", "art": "", "href": "playlist?list=PL123"]
        ]
        let items = YTMusicWebEngine.parseShelfItemsJSON(raw)
        XCTAssertEqual(items.count, 2)
        XCTAssertEqual(items[0].title, "Random Access Memories")
        XCTAssertEqual(items[0].artworkURL?.absoluteString, "https://lh3.googleusercontent.com/ram.jpg")
        XCTAssertNil(items[1].artworkURL)
    }

    func testAppCleanseStrictMatchingAvoidsFalsePositives() {
        let profile = AppCleanseEngine.MatchProfile(
            bundleID: "com.acme.CoolApp",
            exactIdentifiers: ["com.acme.coolapp", "com.acme.coolapp.helper"],
            exactNames: ["coolapp"]
        )
        XCTAssertTrue(AppCleanseEngine.entryMatches("com.acme.CoolApp.plist", profile: profile))
        XCTAssertTrue(AppCleanseEngine.entryMatches("ABCD1234.com.acme.CoolApp", profile: profile))
        XCTAssertTrue(AppCleanseEngine.entryMatches("com.acme.CoolApp.helper.plist", profile: profile))
        XCTAssertTrue(AppCleanseEngine.entryMatches("CoolApp", profile: profile))
        XCTAssertFalse(AppCleanseEngine.entryMatches("com.apple.Safari.plist", profile: profile))
        XCTAssertFalse(AppCleanseEngine.entryMatches("CoolAppOtherThing", profile: profile))
        XCTAssertTrue(AppCleanseEngine.isSystemApp(URL(fileURLWithPath: "/System/Applications/Safari.app")))
        XCTAssertFalse(AppCleanseEngine.isSystemApp(URL(fileURLWithPath: "/Applications/Slack.app")))
    }

    func testSlopperBuildsValidGeminiSetupURLsAndHardwareSummary() {
        let hw = SlopperEngine.hardwareProfile()
        XCTAssertGreaterThan(hw.ramGB, 0)
        XCTAssertGreaterThan(hw.cpuCores, 0)
        let cloudURL = SlopperEngine.cloudSetupGuideURL()
        XCTAssertNotNil(cloudURL)
        XCTAssertTrue(cloudURL!.absoluteString.contains("udm=50"))
        let localURL = SlopperEngine.localSetupGuideURL(hardware: hw)
        XCTAssertNotNil(localURL)
        XCTAssertTrue(localURL!.absoluteString.contains("\(hw.ramGB)"))
    }

    @MainActor
    func testAppCleanseRoutesAppBundleWithExactPriorityOverDropZone() {
        let model = ShelfModel()
        let dropZone = DropZoneTool()
        let appCleanse = AppCleanseTool()
        let dummyHost = DummyHost()
        model.setTools([dropZone, appCleanse], host: dummyHost)
        model.setEnabled(dropZone.id, enabled: true)
        model.setEnabled(appCleanse.id, enabled: true)

        let appURL = URL(fileURLWithPath: "/Applications/Example.app")
        let route = model.bestTool(for: .files([appURL]))
        XCTAssertEqual(route?.tool.id, "appcleanse")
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
    func reloadDropInTools() {}
    func updateMenuBarSummary() {}
    func confirmModal(title: String, message: String, confirmTitle: String, cancelTitle: String) -> Bool { false }
    func alertModal(title: String, message: String) {}
}
