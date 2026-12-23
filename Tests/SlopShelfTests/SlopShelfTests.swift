import SwiftUI
import WebKit
import XCTest
@testable import AppCleanseTool
@testable import DropZoneTool
@testable import ShelfCore
@testable import ShelfUI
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
        XCTAssertEqual(VidRippaFormat.startTimeFromURL("https://youtu.be/abc123?t=92"), 92)
        XCTAssertEqual(VidRippaFormat.startTimeFromURL("https://www.youtube.com/watch?v=abc123&t=1m05s"), 65)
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

        // YouTube Music URL → Playr (YT) (.exact beats VidRippa's .fallback)
        let ytmURL = URL(string: "https://music.youtube.com/watch?v=abc123")!
        let ytmRoute = model.bestTool(for: .webURL(ytmURL))
        XCTAssertEqual(ytmRoute?.tool.id, "ytmusic")
        XCTAssertEqual(ytmRoute?.tool.manifest.name, "Playr (YT)")
        XCTAssertEqual(ytmRoute?.match, .exact(label: "Play in Playr (YT)"))

        // Another known video site → VidRippa (.exact)
        let vimeoRoute = model.bestTool(for: .webURL(URL(string: "https://vimeo.com/123456")!))
        XCTAssertEqual(vimeoRoute?.tool.id, "vidrippa")
        XCTAssertEqual(vimeoRoute?.match, .exact(label: "Drop Vimeo link for VidRippr"))

        // Any other link, or a post that may be only text → VidRippa (.fallback)
        for link in ["https://example.com/clip", "https://x.com/someone/status/123"] {
            let route = model.bestTool(for: .webURL(URL(string: link)!))
            XCTAssertEqual(route?.tool.id, "vidrippa")
            XCTAssertEqual(route?.match, .fallback(label: "Drop video link for VidRippr"))
        }

        // Dropped file → Drop Zone (.preferred beats Shortcuts' .fallback!)
        let tmpFile = FileManager.default.temporaryDirectory.appendingPathComponent("test.mov")
        let fileRoute = model.bestTool(for: .files([tmpFile]))
        XCTAssertEqual(fileRoute?.tool.id, "dropzone")

        // Dropped text → Shortcuttr (.fallback)
        let textRoute = model.bestTool(for: .text("Hello world"))
        XCTAssertEqual(textRoute?.tool.id, "shortcuts")
        XCTAssertEqual(textRoute?.tool.manifest.name, "Shortcuttr")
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

    func testAppCleanseDeepScanCatchesVendorSubfoldersCrashReporterAndRelatedVersions() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("deletr-scan-test-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let appsDir = root.appendingPathComponent("Applications", isDirectory: true)
        let homeDir = root.appendingPathComponent("Home", isDirectory: true)
        let sysLib = root.appendingPathComponent("SysLib", isDirectory: true)
        let darwinCache = root.appendingPathComponent("DarwinCache", isDirectory: true)

        // Build a realistic 4K Video Downloader+.app bundle
        let appURL = appsDir.appendingPathComponent("4K Video Downloader+.app", isDirectory: true)
        let contentsDir = appURL.appendingPathComponent("Contents", isDirectory: true)
        try fm.createDirectory(at: contentsDir, withIntermediateDirectories: true)
        let plist: [String: Any] = [
            "CFBundleIdentifier": "com.openmedia.4kvideodownloaderplus",
            "CFBundleDisplayName": "4K Video Downloader+",
            "CFBundleName": "4K Video Downloader+",
            "CFBundleExecutable": "4kvideodownloaderplus"
        ]
        let plistData = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try plistData.write(to: contentsDir.appendingPathComponent("Info.plist"))

        // Helper to create files & folders
        func touchDir(_ rel: String) throws -> URL {
            let u = homeDir.appendingPathComponent(rel, isDirectory: true)
            try fm.createDirectory(at: u, withIntermediateDirectories: true)
            try Data("payload".utf8).write(to: u.appendingPathComponent("data.bin"))
            return u
        }
        func touchFile(_ base: URL, _ rel: String) throws -> URL {
            let u = base.appendingPathComponent(rel)
            try fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("plist".utf8).write(to: u)
            return u
        }

        // Direct items that previously slipped past 1-level scanning
        let vendorAppSupportPlus = try touchDir("Library/Application Support/4kdownload.com/4K Video Downloader+")
        let vendorCachePlus = try touchDir("Library/Caches/4kdownload.com/4K Video Downloader+")
        let vendorPrefPlus = try touchFile(homeDir, "Library/Preferences/com.4kdownload.4K Video Downloader+.plist")
        let crashPlist = try touchFile(homeDir, "Library/Application Support/CrashReporter/4kvideodownloaderplus_B9B826F9.plist")

        // Related / older-version / shared-vendor items
        let vendorAppSupportOld = try touchDir("Library/Application Support/4kdownload.com/4K Video Downloader")
        let sharedPref1 = try touchFile(homeDir, "Library/Preferences/com.4kdownload.Applications.plist")
        let sharedPref2 = try touchFile(homeDir, "Library/Preferences/com.4kdownload.ApplicationDirectories.plist")
        let oldDarwinCache = darwinCache.appendingPathComponent("com.openmedia.4kvideodownloader", isDirectory: true)
        try fm.createDirectory(at: oldDarwinCache, withIntermediateDirectories: true)

        // Unrelated app files that MUST NOT match
        let unrelated = try touchDir("Library/Application Support/SomeUnrelatedApp")
        let unrelatedPref = try touchFile(homeDir, "Library/Preferences/com.apple.Finder.plist")

        let roots = AppCleanseEngine.ScanRoots(
            homeDirectory: homeDir,
            systemLibrary: sysLib,
            applicationsDirs: [appsDir],
            darwinUserCacheDir: darwinCache
        )
        let res = await AppCleanseEngine.scan(appURL: appURL, roots: roots)

        let directPaths = Set(res.directArtifacts.map(\.id))
        let relatedPaths = Set(res.relatedArtifacts.map(\.id))

        XCTAssertTrue(directPaths.contains(appURL.standardizedFileURL.path))
        XCTAssertTrue(directPaths.contains(vendorAppSupportPlus.standardizedFileURL.path))
        XCTAssertTrue(directPaths.contains(vendorCachePlus.standardizedFileURL.path))
        XCTAssertTrue(directPaths.contains(vendorPrefPlus.standardizedFileURL.path))
        XCTAssertTrue(directPaths.contains(crashPlist.standardizedFileURL.path))
        XCTAssertTrue(res.directArtifacts.allSatisfy(\.selected))

        XCTAssertTrue(relatedPaths.contains(vendorAppSupportOld.standardizedFileURL.path))
        XCTAssertTrue(relatedPaths.contains(sharedPref1.standardizedFileURL.path))
        XCTAssertTrue(relatedPaths.contains(sharedPref2.standardizedFileURL.path))
        XCTAssertTrue(relatedPaths.contains(oldDarwinCache.standardizedFileURL.path))
        XCTAssertTrue(res.relatedArtifacts.allSatisfy { !$0.selected })
        XCTAssertTrue(res.relatedArtifacts.allSatisfy { $0.matchReason != nil })

        XCTAssertFalse(directPaths.contains(unrelated.standardizedFileURL.path))
        XCTAssertFalse(relatedPaths.contains(unrelated.standardizedFileURL.path))
        XCTAssertFalse(relatedPaths.contains(unrelatedPref.standardizedFileURL.path))
    }

    func testAppCleanseFlagsSimilarSiblingVersionOnlyWhenNotInstalled() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("deletr-4k-test-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let appsDir = root.appendingPathComponent("Applications", isDirectory: true)
        let homeDir = root.appendingPathComponent("Home", isDirectory: true)
        let sysLib = root.appendingPathComponent("SysLib", isDirectory: true)

        func makeApp(_ name: String, bundleID: String) throws -> URL {
            let url = appsDir.appendingPathComponent("\(name).app", isDirectory: true)
            let c = url.appendingPathComponent("Contents", isDirectory: true)
            try fm.createDirectory(at: c, withIntermediateDirectories: true)
            let pl: [String: Any] = ["CFBundleIdentifier": bundleID, "CFBundleName": name, "CFBundleExecutable": name]
            try PropertyListSerialization.data(fromPropertyList: pl, format: .xml, options: 0)
                .write(to: c.appendingPathComponent("Info.plist"))
            return url
        }

        let app4K = try makeApp("4K", bundleID: "com.acme.4k")
        let support4K = homeDir.appendingPathComponent("Library/Application Support/4K", isDirectory: true)
        let support4K2 = homeDir.appendingPathComponent("Library/Application Support/4K2", isDirectory: true)
        try fm.createDirectory(at: support4K, withIntermediateDirectories: true)
        try fm.createDirectory(at: support4K2, withIntermediateDirectories: true)

        let roots = AppCleanseEngine.ScanRoots(homeDirectory: homeDir, systemLibrary: sysLib, applicationsDirs: [appsDir], darwinUserCacheDir: nil)

        // 1. When 4K2 is NOT installed, 4K2 folder is surfaced as a Possibly Related item
        let res1 = await AppCleanseEngine.scan(appURL: app4K, roots: roots)
        XCTAssertTrue(res1.directArtifacts.contains { $0.id == support4K.standardizedFileURL.path })
        XCTAssertTrue(res1.relatedArtifacts.contains { $0.id == support4K2.standardizedFileURL.path })

        // 2. When 4K2.app IS still installed in /Applications, Deletr must NOT suggest removing 4K2's data
        _ = try makeApp("4K2", bundleID: "com.acme.4k2")
        let res2 = await AppCleanseEngine.scan(appURL: app4K, roots: roots)
        XCTAssertFalse(res2.relatedArtifacts.contains { $0.id == support4K2.standardizedFileURL.path })
    }

    func testAppCleanseLauncherStubCompanionAppsAndSoleVendorScan() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("deletr-launcher-test-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let appsDir = root.appendingPathComponent("Applications", isDirectory: true)
        let homeDir = root.appendingPathComponent("Home", isDirectory: true)
        let sysLib = root.appendingPathComponent("SysLib", isDirectory: true)
        let darwinCache = root.appendingPathComponent("DarwinCache", isDirectory: true)

        func makeAppBundle(at url: URL, plist: [String: Any], script: String? = nil) throws {
            let contents = url.appendingPathComponent("Contents", isDirectory: true)
            let macOS = contents.appendingPathComponent("MacOS", isDirectory: true)
            try fm.createDirectory(at: macOS, withIntermediateDirectories: true)
            let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            try data.write(to: contents.appendingPathComponent("Info.plist"))
            if let script, let exec = plist["CFBundleExecutable"] as? String {
                let execURL = macOS.appendingPathComponent(exec)
                try Data(script.utf8).write(to: execURL)
            }
        }

        func touchDir(_ base: URL, _ rel: String) throws -> URL {
            let u = base.appendingPathComponent(rel, isDirectory: true)
            try fm.createDirectory(at: u, withIntermediateDirectories: true)
            try Data("payload".utf8).write(to: u.appendingPathComponent("data.bin"))
            return u
        }

        func touchFile(_ base: URL, _ rel: String) throws -> URL {
            let u = base.appendingPathComponent(rel)
            try fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("plist".utf8).write(to: u)
            return u
        }

        // 1. Real target .app hidden deep in Application Support/Acme/webdeploy/production/<hash>/
        let prodHashDir = homeDir.appendingPathComponent("Library/Application Support/Acme/webdeploy/production/abc123", isDirectory: true)
        let realApp = prodHashDir.appendingPathComponent("Acme Studio.app", isDirectory: true)
        try makeAppBundle(at: realApp, plist: [
            "CFBundleIdentifier": "com.acme.studio360",
            "CFBundleName": "Studio",
            "CFBundleExecutable": "Acme Studio"
        ])
        // Embedded helper inside real app's Contents/Helpers
        let embeddedHelper = realApp.appendingPathComponent("Contents/Helpers/Acme Identity.app", isDirectory: true)
        try makeAppBundle(at: embeddedHelper, plist: [
            "CFBundleIdentifier": "com.acme.AcmeIdentity",
            "CFBundleName": "Acme Identity",
            "CFBundleExecutable": "Acme Identity"
        ])

        // 2. Thin shell-script launcher in ~/Applications plus companion utility & uninstaller
        let stubApp = appsDir.appendingPathComponent("Acme Studio.app", isDirectory: true)
        try makeAppBundle(
            at: stubApp,
            plist: [
                "CFBundleIdentifier": "com.acme.dls.streamer.scriptapp.Acme-Studio",
                "CFBundleName": "Acme Studio",
                "CFBundleDisplayName": "Acme Studio",
                "CFBundleExecutable": "Acme Studio"
            ],
            script: """
            #!/bin/sh
            realApp="Acme Studio"
            destfolder="\(prodHashDir.path)"
            STREAMERPATH="$destfolder/$realApp.app"
            open "$STREAMERPATH" --args "$@"
            """
        )

        let serviceUtilApp = appsDir.appendingPathComponent("Acme Studio Service Utility.app", isDirectory: true)
        try makeAppBundle(
            at: serviceUtilApp,
            plist: [
                "CFBundleIdentifier": "com.acme.dls.streamer.scriptapp.Acme-Studio-Service-Utility",
                "CFBundleName": "Acme Studio Service Utility",
                "CFBundleExecutable": "Acme Studio Service Utility"
            ],
            script: """
            #!/bin/sh
            realApp="Acme Studio"
            destfolder="\(prodHashDir.path)"
            exec "$destfolder/$realApp.app/Contents/MacOS/$realApp" "-serviceUtil" "$@"
            """
        )

        let removeApp = appsDir.appendingPathComponent("Remove Acme Studio.app", isDirectory: true)
        try makeAppBundle(
            at: removeApp,
            plist: [
                "CFBundleIdentifier": "com.acme.dls.streamer.scriptapp.Remove-Acme-Studio",
                "CFBundleName": "Remove Acme Studio",
                "CFBundleExecutable": "Remove Acme Studio"
            ],
            script: """
            #!/bin/sh
            STREAMERSDIR="$HOME/Library/Application Support/Acme/webdeploy/meta/streamer"
            "$STREAMERSDIR/streamer" -p uninstall
            """
        )

        // 3. Direct & related leftovers across Library, Darwin cache, and ~/.config
        let directSupport = try touchDir(homeDir, "Library/Application Support/Studio")
        let directCache = try touchDir(homeDir, "Library/Caches/Studio")
        let directHelperWebKit = try touchDir(homeDir, "Library/WebKit/com.acme.AcmeIdentity")
        let directPref = try touchFile(homeDir, "Library/Preferences/com.acme.studio360.plist")
        let directDarwin = try touchDir(darwinCache, "com.acme.studio360")

        let relatedMeta = try touchDir(homeDir, "Library/Application Support/Acme/webdeploy/meta")
        let relatedCommon = try touchDir(homeDir, "Library/Application Support/Acme/Common")
        let relatedLegacy = try touchDir(homeDir, "Library/Application Support/Acme/Acme Studio 360")
        let relatedProductCAM = try touchDir(homeDir, "Library/Application Support/Studio 360 CAM")
        let relatedStreamerCache = try touchDir(homeDir, "Library/Caches/com.Acme.streamer")
        let relatedStreamerLog = try touchFile(homeDir, "Library/Logs/acme.webdeploy.streamer.log")
        let relatedExtraPref = try touchFile(homeDir, "Library/Preferences/com.acme.StudioApp.plist")
        let relatedDotConfig = homeDir.appendingPathComponent(".config/Acme", isDirectory: true)
        try fm.createDirectory(at: relatedDotConfig, withIntermediateDirectories: true)

        let unrelatedDir = try touchDir(homeDir, "Library/Application Support/TotallyOtherApp")
        let unrelatedPref = try touchFile(homeDir, "Library/Preferences/com.apple.Finder.plist")

        let roots = AppCleanseEngine.ScanRoots(
            homeDirectory: homeDir,
            systemLibrary: sysLib,
            applicationsDirs: [appsDir],
            darwinUserCacheDir: darwinCache
        )

        // --- Case A: Sole Acme app installed ---
        let res = await AppCleanseEngine.scan(appURL: stubApp, roots: roots)
        let directPaths = Set(res.directArtifacts.map(\.id))
        let relatedPaths = Set(res.relatedArtifacts.map(\.id))
        let allPaths = res.artifacts.map(\.id)

        // Direct checks
        XCTAssertTrue(directPaths.contains(stubApp.standardizedFileURL.path))
        XCTAssertTrue(directPaths.contains(realApp.standardizedFileURL.path))
        XCTAssertTrue(directPaths.contains(serviceUtilApp.standardizedFileURL.path))
        XCTAssertTrue(directPaths.contains(removeApp.standardizedFileURL.path))
        XCTAssertTrue(directPaths.contains(directSupport.standardizedFileURL.path))
        XCTAssertTrue(directPaths.contains(directCache.standardizedFileURL.path))
        XCTAssertTrue(directPaths.contains(directHelperWebKit.standardizedFileURL.path))
        XCTAssertTrue(directPaths.contains(directPref.standardizedFileURL.path))
        XCTAssertTrue(directPaths.contains(directDarwin.standardizedFileURL.path))

        // Related checks
        XCTAssertTrue(relatedPaths.contains(relatedMeta.standardizedFileURL.path))
        XCTAssertTrue(relatedPaths.contains(relatedCommon.standardizedFileURL.path))
        XCTAssertTrue(relatedPaths.contains(relatedLegacy.standardizedFileURL.path))
        XCTAssertTrue(relatedPaths.contains(relatedProductCAM.standardizedFileURL.path))
        XCTAssertTrue(relatedPaths.contains(relatedStreamerCache.standardizedFileURL.path))
        XCTAssertTrue(relatedPaths.contains(relatedStreamerLog.standardizedFileURL.path))
        XCTAssertTrue(relatedPaths.contains(relatedExtraPref.standardizedFileURL.path))
        XCTAssertTrue(relatedPaths.contains(relatedDotConfig.standardizedFileURL.path))

        // Unrelated items never matched
        XCTAssertFalse(allPaths.contains(unrelatedDir.standardizedFileURL.path))
        XCTAssertFalse(allPaths.contains(unrelatedPref.standardizedFileURL.path))

        // Strict non-overlapping invariant: no artifact may be an ancestor of another artifact
        for a in allPaths {
            for b in allPaths where a != b {
                XCTAssertFalse(b.hasPrefix(a + "/"), "Overlapping artifacts: \(a) contains \(b)")
            }
        }

        // --- Case B: Another distinct Acme product (Acme CAD.app) is installed ---
        let siblingSuiteApp = appsDir.appendingPathComponent("Acme CAD.app", isDirectory: true)
        try makeAppBundle(at: siblingSuiteApp, plist: [
            "CFBundleIdentifier": "com.acme.cad",
            "CFBundleName": "Acme CAD",
            "CFBundleExecutable": "Acme CAD"
        ])
        let resWithSibling = await AppCleanseEngine.scan(appURL: stubApp, roots: roots)
        let allWithSibling = Set(resWithSibling.artifacts.map(\.id))

        // Must NOT touch Acme CAD.app or sole-vendor shared files when another Acme app is installed
        XCTAssertFalse(allWithSibling.contains(siblingSuiteApp.standardizedFileURL.path))
        XCTAssertFalse(allWithSibling.contains(relatedStreamerCache.standardizedFileURL.path))
        XCTAssertFalse(allWithSibling.contains(relatedStreamerLog.standardizedFileURL.path))
        XCTAssertFalse(allWithSibling.contains(relatedExtraPref.standardizedFileURL.path))
        XCTAssertFalse(allWithSibling.contains(relatedDotConfig.standardizedFileURL.path))
        // Direct target app & companions of Acme Studio are still caught
        XCTAssertTrue(resWithSibling.directArtifacts.contains { $0.id == realApp.standardizedFileURL.path })
        XCTAssertTrue(resWithSibling.directArtifacts.contains { $0.id == serviceUtilApp.standardizedFileURL.path })
        XCTAssertTrue(resWithSibling.directArtifacts.contains { $0.id == removeApp.standardizedFileURL.path })

        // Verify Deletr stays open during an active scan so the island never collapses mid-scan
        let tool = await MainActor.run { AppCleanseTool() }
        await MainActor.run {
            XCTAssertFalse(tool.keepsOpen)
            tool.model.scanning = true
            XCTAssertTrue(tool.keepsOpen)
            tool.model.scanning = false
            XCTAssertFalse(tool.keepsOpen)
        }
    }

    func testAppCleanseRecentlyDeletedReconcilesWithBinAndRecoversFiles() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("deletr-recover-test-\(UUID().uuidString)", isDirectory: true)
        let storeDir = root.appendingPathComponent("Store", isDirectory: true)
        let fakeTrash = root.appendingPathComponent("FakeBin", isDirectory: true)
        let origDir = root.appendingPathComponent("Original/Sub", isDirectory: true)
        try fm.createDirectory(at: storeDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: fakeTrash, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let trashedFile = fakeTrash.appendingPathComponent("com.test.sample.plist")
        let origFile = origDir.appendingPathComponent("com.test.sample.plist")
        try Data("hello-restore".utf8).write(to: trashedFile)

        let rec = AppCleanseTrashStore.addRecord(
            appName: "Sample App",
            bundleID: "com.test.sample",
            iconPNG: Data([0x89, 0x50, 0x4E, 0x47]),
            trashedItems: [
                TrashedArtifactRecord(
                    originalPath: origFile.path,
                    trashedPath: trashedFile.path,
                    sizeBytes: 13,
                    categoryRaw: AppArtifactCategory.preferences.rawValue
                )
            ],
            permanentlyRemovedCount: 0,
            in: storeDir
        )
        XCTAssertNotNil(rec)

        // While file is in Bin, reconcile keeps it
        let before = AppCleanseTrashStore.reconcileWithTrash(in: storeDir)
        XCTAssertEqual(before.records.count, 1)
        XCTAssertFalse(before.trashAccessBlocked)

        // Recover puts file back (even creating missing parent dirs) and removes the record
        let report = await AppCleanseEngine.recover(rec!, storeDir: storeDir)
        XCTAssertEqual(report.restoredCount, 1)
        XCTAssertTrue(report.failedItems.isEmpty)
        XCTAssertTrue(fm.fileExists(atPath: origFile.path))
        XCTAssertFalse(fm.fileExists(atPath: trashedFile.path))
        XCTAssertEqual(AppCleanseTrashStore.load(in: storeDir).count, 0)

        // Reconcile automatically prunes entries once items are emptied from Bin
        let ghostTrashed = fakeTrash.appendingPathComponent("gone.plist")
        _ = AppCleanseTrashStore.addRecord(
            appName: "Emptied App",
            bundleID: "com.test.emptied",
            iconPNG: nil,
            trashedItems: [
                TrashedArtifactRecord(originalPath: origFile.path, trashedPath: ghostTrashed.path, sizeBytes: 10, categoryRaw: "Preferences")
            ],
            permanentlyRemovedCount: 0,
            in: storeDir
        )
        let afterEmpty = AppCleanseTrashStore.reconcileWithTrash(in: storeDir)
        XCTAssertEqual(afterEmpty.records.count, 0)
    }

    func testAppCleansePrunesGhostEntryWhenAppBundleEmptiedAndUpdatesDeletionLog() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("deletr-log-test-\(UUID().uuidString)", isDirectory: true)
        let storeDir = root.appendingPathComponent("Store", isDirectory: true)
        let fakeTrash = root.appendingPathComponent("FakeBin", isDirectory: true)
        let origDir = root.appendingPathComponent("Original", isDirectory: true)
        try fm.createDirectory(at: storeDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: fakeTrash, withIntermediateDirectories: true)
        try fm.createDirectory(at: origDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        // 1. App whose .app bundle AND cache went to Bin; later the .app is emptied while cache remains
        let trashedApp = fakeTrash.appendingPathComponent("Ghost.app")
        let trashedCache = fakeTrash.appendingPathComponent("com.test.ghost.cache")
        try fm.createDirectory(at: trashedApp, withIntermediateDirectories: true)
        try Data("cache".utf8).write(to: trashedCache)

        let ghostRec = try XCTUnwrap(AppCleanseTrashStore.addRecord(
            appName: "Ghost",
            bundleID: "com.test.ghost",
            iconPNG: nil,
            trashedItems: [
                TrashedArtifactRecord(originalPath: "/Applications/Ghost.app", trashedPath: trashedApp.path, sizeBytes: 100, categoryRaw: AppArtifactCategory.appBundle.rawValue),
                TrashedArtifactRecord(originalPath: origDir.appendingPathComponent("cache").path, trashedPath: trashedCache.path, sizeBytes: 5, categoryRaw: AppArtifactCategory.userData.rawValue)
            ],
            permanentlyRemovedCount: 0,
            in: storeDir
        ))
        XCTAssertTrue(ghostRec.hadTrashedAppBundle)
        AppCleanseHistoryStore.append(
            DeletionLogEntry(
                recentlyDeletedID: ghostRec.id,
                appName: "Ghost",
                bundleID: "com.test.ghost",
                removedCount: 2,
                freedBytes: 105,
                trashedCount: 2,
                permanentlyRemovedCount: 0,
                status: .inBin,
                items: [
                    DeletionLogItem(originalPath: "/Applications/Ghost.app", categoryRaw: AppArtifactCategory.appBundle.rawValue, sizeBytes: 100, permanentlyRemoved: false)
                ]
            ),
            in: storeDir
        )

        // Remove only the .app from Bin — leftover cache remains
        try fm.removeItem(at: trashedApp)
        let reconciled = AppCleanseTrashStore.reconcileWithTrash(in: storeDir)
        XCTAssertTrue(reconciled.records.isEmpty, "Entry should be pruned once its trashed .app bundle is emptied")
        XCTAssertEqual(reconciled.prunedIDs, [ghostRec.id])

        // Deletion log entry automatically transitions to .emptied
        let logAfterEmpty = AppCleanseHistoryStore.load(in: storeDir)
        XCTAssertEqual(logAfterEmpty.count, 1)
        XCTAssertEqual(logAfterEmpty[0].status, .emptied)
        XCTAssertNotNil(logAfterEmpty[0].statusUpdatedAt)

        // 2. App whose .app was permanently removed (hadTrashedAppBundle == false) stays until data items are emptied,
        //    and transitions to .recovered when restored.
        let dataOnlyTrash = fakeTrash.appendingPathComponent("com.test.adminapp.plist")
        let dataOnlyOrig = origDir.appendingPathComponent("com.test.adminapp.plist")
        try Data("prefs".utf8).write(to: dataOnlyTrash)

        let adminRec = try XCTUnwrap(AppCleanseTrashStore.addRecord(
            appName: "AdminApp",
            bundleID: "com.test.adminapp",
            iconPNG: nil,
            trashedItems: [
                TrashedArtifactRecord(originalPath: dataOnlyOrig.path, trashedPath: dataOnlyTrash.path, sizeBytes: 5, categoryRaw: AppArtifactCategory.preferences.rawValue)
            ],
            permanentlyRemovedCount: 1,
            in: storeDir
        ))
        XCTAssertFalse(adminRec.hadTrashedAppBundle)
        AppCleanseHistoryStore.append(
            DeletionLogEntry(
                recentlyDeletedID: adminRec.id,
                appName: "AdminApp",
                bundleID: "com.test.adminapp",
                removedCount: 2,
                freedBytes: 5,
                trashedCount: 1,
                permanentlyRemovedCount: 1,
                status: .inBin
            ),
            in: storeDir
        )

        // Still in Bin -> stays listed
        XCTAssertEqual(AppCleanseTrashStore.reconcileWithTrash(in: storeDir).records.count, 1)

        // Recovering marks log entry .recovered
        let recReport = await AppCleanseEngine.recover(adminRec, storeDir: storeDir)
        XCTAssertEqual(recReport.restoredCount, 1)
        let logAfterRecover = AppCleanseHistoryStore.load(in: storeDir)
        XCTAssertEqual(logAfterRecover.first?.appName, "AdminApp")
        XCTAssertEqual(logAfterRecover.first?.status, .recovered)

        // Clearing history empties deletion_log.json
        AppCleanseHistoryStore.clear(in: storeDir)
        XCTAssertTrue(AppCleanseHistoryStore.load(in: storeDir).isEmpty)
    }

    func testAppCleanseSharedFoldersDontSuggestUnrelatedApps() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("deletr-shared-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: root) }
        let appsDir = root.appendingPathComponent("Applications", isDirectory: true)
        let home = root.appendingPathComponent("Home", isDirectory: true)

        func makeApp(_ name: String, _ bundleID: String) throws -> URL {
            let url = appsDir.appendingPathComponent("\(name).app", isDirectory: true)
            let c = url.appendingPathComponent("Contents", isDirectory: true)
            try fm.createDirectory(at: c, withIntermediateDirectories: true)
            try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": bundleID, "CFBundleName": name], format: .xml, options: 0)
                .write(to: c.appendingPathComponent("Info.plist"))
            return url
        }
        func caches(_ folder: String, _ children: [String]) throws {
            for child in children {
                try fm.createDirectory(at: home.appendingPathComponent("Library/Caches/\(folder)/\(child)"), withIntermediateDirectories: true)
            }
        }

        let target = try makeApp("The Unarchiver", "com.macpaw.site.theunarchiver")
        _ = try makeApp("RODE Central", "com.rode.central")
        _ = try makeApp("Gemini", "com.macpaw.site.gemini")
        // Known SDK folder, with no installed neighbour to give it away
        try caches("SentryCrash", ["The Unarchiver", "The Unarchiver 3", "TeamViewer", "Raycast"])
        // Unknown folder, given away by another maker's installed app
        try caches("MysterySDK", ["The Unarchiver", "RODE Central", "CommandPost"])
        // The maker's own folder still offers leftovers, even with another of its apps installed
        try caches("Paw Things", ["The Unarchiver", "Gemini", "Old Leftover"])

        let res = await AppCleanseEngine.scan(appURL: target, roots: AppCleanseEngine.ScanRoots(
            homeDirectory: home, systemLibrary: root.appendingPathComponent("SysLib"), applicationsDirs: [appsDir], darwinUserCacheDir: nil
        ))
        func names(_ items: [AppArtifact]) -> Set<String> {
            Set(items.filter { $0.category != .appBundle }.map { $0.url.pathComponents.suffix(2).joined(separator: "/") })
        }
        XCTAssertEqual(names(res.directArtifacts), ["SentryCrash/The Unarchiver", "MysterySDK/The Unarchiver", "Paw Things/The Unarchiver"])
        XCTAssertEqual(names(res.relatedArtifacts), ["SentryCrash/The Unarchiver 3", "Paw Things/Old Leftover"])
    }

    @MainActor
    func testAppCleanseSelectAllLeavesPossiblyRelatedAlone() {
        let model = AppCleanseModel()
        func art(_ name: String, _ confidence: AppArtifactConfidence) -> AppArtifact {
            AppArtifact(url: URL(fileURLWithPath: "/tmp/\(name)"), category: .userData, sizeBytes: 1, requiresAdmin: false, confidence: confidence, selected: false)
        }
        model.artifacts = [art("own1", .direct), art("own2", .direct), art("related", .related)]
        model.toggleMainSelection()
        XCTAssertEqual(model.artifacts.map(\.selected), [true, true, false])
        XCTAssertTrue(model.mainItemsSelected)

        model.setRelatedSelected(true)
        model.toggleMainSelection()
        XCTAssertEqual(model.selectedCount, 0, "Deselect All clears related items too")

        model.artifacts = [art("related", .related)]
        model.toggleMainSelection()
        XCTAssertEqual(model.selectedCount, 1, "Still usable when only related items remain")
    }

    // MARK: - Deletr Permanent-Deletion Safety

    private actor AdminScriptRecorder {
        private(set) var scripts: [String] = []
        func record(_ script: String) { scripts.append(script) }
    }

    private func makeCleanseSandbox(_ names: [String]) throws -> (root: URL, files: [URL]) {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("deletr-safety-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        let files = try names.map { name -> URL in
            let url = root.appendingPathComponent(name)
            try Data("keep me".utf8).write(to: url)
            return url
        }
        return (root, files)
    }

    func testAppCleanseFailedBinMoveNeverEscalatesToPermanentDelete() async throws {
        let (root, files) = try makeCleanseSandbox(["Stuck.app", "stuck.plist"])
        defer { try? FileManager.default.removeItem(at: root) }
        let items = [
            AppArtifact(url: files[0], category: .appBundle, sizeBytes: 7, requiresAdmin: false),
            AppArtifact(url: files[1], category: .preferences, sizeBytes: 7, requiresAdmin: false)
        ]

        for code in [NSFileWriteNoPermissionError, NSFeatureUnsupportedError] {
            let admin = AdminScriptRecorder()
            let report = await AppCleanseEngine.remove(
                items: items,
                bundleID: "",
                // Even blanket consent must not turn a Bin item into a permanent delete
                permanentDeletionConsent: Set(items.map(\.id)),
                moveToBin: { _ in throw NSError(domain: NSCocoaErrorDomain, code: code) },
                runAdminScript: { await admin.record($0) }
            )
            let scripts = await admin.scripts
            XCTAssertTrue(scripts.isEmpty, "A failed Bin move must never reach the admin rm step")
            XCTAssertTrue(files.allSatisfy { FileManager.default.fileExists(atPath: $0.path) })
            XCTAssertEqual(report.removedCount, 0)
            XCTAssertEqual(report.permanentlyRemovedCount, 0)
            XCTAssertEqual(report.failedItems.count, 2)
            XCTAssertEqual(report.binFailureCount, 2)
            XCTAssertEqual(report.needsAppManagementPermission, code == NSFileWriteNoPermissionError)
            XCTAssertTrue(try XCTUnwrap(report.failureReason(for: items[0])).hasPrefix("Couldn't move to the Bin"))
            XCTAssertEqual(report.failureText, "0 removed. 2 couldn't be moved to the Bin, so they were left in place.")
        }
    }

    func testAppCleansePermanentDeleteRequiresConsentForThatExactItem() async throws {
        let (root, files) = try makeCleanseSandbox(["approved.plist", "unapproved.plist", "stuck.plist"])
        defer { try? FileManager.default.removeItem(at: root) }
        let approved = AppArtifact(url: files[0], category: .preferences, sizeBytes: 7, requiresAdmin: true)
        let unapproved = AppArtifact(url: files[1], category: .preferences, sizeBytes: 7, requiresAdmin: true)
        let stuck = AppArtifact(url: files[2], category: .preferences, sizeBytes: 7, requiresAdmin: false)
        let admin = AdminScriptRecorder()
        let approvedURL = files[0]

        let report = await AppCleanseEngine.remove(
            items: [approved, unapproved, stuck],
            bundleID: "",
            permanentDeletionConsent: [approved.id],
            moveToBin: { _ in throw NSError(domain: NSCocoaErrorDomain, code: NSFileWriteUnknownError) },
            runAdminScript: { script in
                await admin.record(script)
                try FileManager.default.removeItem(at: approvedURL)
            }
        )
        let scripts = await admin.scripts
        XCTAssertEqual(scripts.count, 1)
        XCTAssertTrue(scripts[0].contains(approved.id))
        XCTAssertFalse(scripts[0].contains(unapproved.id))
        XCTAssertFalse(scripts[0].contains(stuck.id))
        XCTAssertEqual(report.permanentlyRemovedCount, 1)
        XCTAssertEqual(report.removedItems.map(\.permanentlyRemoved), [true])
        XCTAssertEqual(Set(report.failedItems.map(\.url.path)), [unapproved.id, stuck.id])
        XCTAssertEqual(report.binFailureCount, 1)
    }

    /// Asks the real `osascript` for its cancel error, without showing a prompt.
    private func realUserCancelledError() async throws -> Error {
        do {
            try await ProcessRunner.run(URL(fileURLWithPath: "/usr/bin/osascript"), ["-e", "error number -128"])
        } catch { return error }
        throw XCTSkip("osascript didn't report a cancel")
    }

    func testAppCleanseExplainsCancelledAdminPrompt() async throws {
        let cancel = try await realUserCancelledError()
        XCTAssertTrue(AppCleanseEngine.isUserCancelled(cancel))
        XCTAssertFalse(AppCleanseEngine.isUserCancelled(ShelfError("rm: /Library/x: Operation not permitted (1)")))

        let (root, files) = try makeCleanseSandbox(["Root.app", "user.plist"])
        defer { try? FileManager.default.removeItem(at: root) }
        let rootApp = AppArtifact(url: files[0], category: .appBundle, sizeBytes: 7, requiresAdmin: true)
        let userFile = AppArtifact(url: files[1], category: .preferences, sizeBytes: 7, requiresAdmin: false)
        func run(_ items: [AppArtifact], adminError: Error) async -> CleanseReport {
            await AppCleanseEngine.remove(
                items: items, bundleID: "", permanentDeletionConsent: [rootApp.id],
                moveToBin: { $0 }, runAdminScript: { _ in throw adminError }
            )
        }

        let cancelled = await run([rootApp], adminError: cancel)
        XCTAssertTrue(cancelled.onlyCancelled)
        XCTAssertFalse(cancelled.needsAppManagementPermission, "Cancelling isn't a permissions problem")
        XCTAssertEqual(cancelled.failureText, "You cancelled the admin prompt, so nothing was deleted.")
        XCTAssertTrue(FileManager.default.fileExists(atPath: files[0].path))

        let partial = await run([rootApp, userFile], adminError: cancel)
        XCTAssertEqual(partial.failureText, "1 removed. You cancelled the admin prompt, so 1 item wasn't deleted and is still in place.")

        // Genuine permission failures still get the App Management guidance
        let blocked = await run([rootApp], adminError: ShelfError("rm: Operation not permitted (1)"))
        XCTAssertFalse(blocked.onlyCancelled)
        XCTAssertTrue(blocked.needsAppManagementPermission)
        XCTAssertEqual(blocked.failureText, "0 removed. 1 couldn't be permanently deleted.")
    }

    func testAppCleanseExplainsCancelledRestorePrompt() async throws {
        let cancel = try await realUserCancelledError()
        let fm = FileManager.default
        let (root, files) = try makeCleanseSandbox(["Binned.app"])
        let locked = root.appendingPathComponent("Locked", isDirectory: true)
        let storeDir = root.appendingPathComponent("Store", isDirectory: true)
        try fm.createDirectory(at: storeDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: locked, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o555])
        defer {
            try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path)
            try? fm.removeItem(at: root)
        }
        let record = try XCTUnwrap(AppCleanseTrashStore.addRecord(
            appName: "Binned", bundleID: "com.test.binned", iconPNG: nil,
            trashedItems: [TrashedArtifactRecord(
                originalPath: locked.appendingPathComponent("Binned.app").path, trashedPath: files[0].path,
                sizeBytes: 7, categoryRaw: AppArtifactCategory.appBundle.rawValue
            )],
            permanentlyRemovedCount: 0, in: storeDir
        ))

        let cancelled = await AppCleanseEngine.recover(record, storeDir: storeDir, runAdminScript: { _ in throw cancel })
        XCTAssertFalse(cancelled.needsAppManagementPermission)
        XCTAssertEqual(cancelled.failedItems.first?.reason, "You cancelled the admin prompt, so Binned.app is still in the Bin.")
        XCTAssertEqual(cancelled.remainingRecord?.trashedItems.count, 1, "It must stay restorable")
        XCTAssertTrue(fm.fileExists(atPath: files[0].path))

        let blocked = await AppCleanseEngine.recover(record, storeDir: storeDir, runAdminScript: { _ in throw ShelfError("mv: Operation not permitted") })
        XCTAssertTrue(blocked.needsAppManagementPermission)
    }

    func testAppCleanseIgnoresItemsThatVanishBeforeBinMove() async throws {
        let (root, files) = try makeCleanseSandbox(["vanished.plist"])
        defer { try? FileManager.default.removeItem(at: root) }
        let report = await AppCleanseEngine.remove(
            items: [AppArtifact(url: files[0], category: .preferences, sizeBytes: 7, requiresAdmin: false)],
            bundleID: "",
            permanentDeletionConsent: [],
            moveToBin: { url in
                try FileManager.default.removeItem(at: url)
                throw NSError(domain: NSCocoaErrorDomain, code: NSFileNoSuchFileError)
            },
            runAdminScript: { _ in XCTFail("Must not ask for admin rights") }
        )
        XCTAssertEqual(report.removedCount, 0)
        XCTAssertTrue(report.failedItems.isEmpty)
        XCTAssertTrue(report.summaryText.contains("already gone"))
    }

    @MainActor
    func testAppCleanseLabelsPermanentDeletionsBeforeClicking() {
        let model = AppCleanseModel()
        model.artifacts = [
            AppArtifact(url: URL(fileURLWithPath: "/tmp/user.plist"), category: .preferences, sizeBytes: 1, requiresAdmin: false),
            AppArtifact(url: URL(fileURLWithPath: "/Library/LaunchDaemons/com.test.plist"), category: .preferences, sizeBytes: 1, requiresAdmin: true)
        ]
        XCTAssertEqual(model.cleanseButtonTitle, "Cleanse (2) · 1 Permanent")
        XCTAssertTrue(model.permanentDeletionWarning?.contains("com.test.plist") == true)

        model.toggle(model.artifacts[0].id)
        XCTAssertEqual(model.cleanseButtonTitle, "Delete Permanently (1)")

        model.toggle(model.artifacts[0].id)
        model.toggle(model.artifacts[1].id)
        XCTAssertEqual(model.cleanseButtonTitle, "Move to Bin (1)")
        XCTAssertNil(model.permanentDeletionWarning)
    }

    func testAppCleanseSummaryDistinguishesBinFromPermanent() {
        func summary(removed: Int, permanent: Int) -> String {
            CleanseReport(
                removedCount: removed, freedBytes: 10, failedItems: [], needsAppManagementPermission: false,
                trashedRecords: [], permanentlyRemovedCount: permanent
            ).summaryText
        }
        XCTAssertTrue(summary(removed: 2, permanent: 2).contains("All 2 items were permanently deleted"))
        XCTAssertFalse(summary(removed: 2, permanent: 2).contains("Bin"))
        XCTAssertTrue(summary(removed: 1, permanent: 1).contains("This item was permanently deleted"))
        XCTAssertTrue(summary(removed: 3, permanent: 1).contains("2 items were moved to the Bin"))
        XCTAssertTrue(summary(removed: 3, permanent: 1).contains("1 was permanently deleted"))
        XCTAssertFalse(summary(removed: 3, permanent: 0).contains("permanently"))
    }

    @MainActor
    func testTrashChangeMonitorDetectsChangesInDispatchSourceAndStatPollingModes() async throws {
        let fm = FileManager.default
        let fakeTrash = fm.temporaryDirectory.appendingPathComponent("deletr-monitor-test-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: fakeTrash, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: fakeTrash) }

        // 1. DispatchSource (O_EVTONLY) mode fires on deletion and stops cleanly
        let f1 = fakeTrash.appendingPathComponent("item1.txt")
        try Data("a".utf8).write(to: f1)

        var dsChanges = 0
        let dsMonitor = TrashChangeMonitor(
            trashURL: fakeTrash,
            pollInterval: 0.1,
            debounceNanoseconds: 30_000_000,
            forceStatPolling: false,
            onChange: { dsChanges += 1 }
        )
        dsMonitor.start(allowStatPolling: false)
        XCTAssertEqual(dsMonitor.mode, .dispatchSource)
        try fm.removeItem(at: f1)
        try await Task.sleep(nanoseconds: 150_000_000)
        XCTAssertGreaterThanOrEqual(dsChanges, 1)
        dsMonitor.stop()
        XCTAssertEqual(dsMonitor.mode, .stopped)

        // 2. Stat polling fallback respects allowStatPolling, detects changes, and stops when shouldContinuePolling becomes false
        let f2 = fakeTrash.appendingPathComponent("item2.txt")
        try Data("b".utf8).write(to: f2)

        var pollChanges = 0
        var keepPolling = true
        let pollMonitor = TrashChangeMonitor(
            trashURL: fakeTrash,
            pollInterval: 0.05,
            forceStatPolling: true,
            shouldContinuePolling: { keepPolling },
            onChange: { pollChanges += 1 }
        )
        // When not visible (allowStatPolling: false), fallback stays stopped
        pollMonitor.start(allowStatPolling: false)
        XCTAssertEqual(pollMonitor.mode, .stopped)

        // When visible (allowStatPolling: true), fallback runs and detects removal
        pollMonitor.start(allowStatPolling: true)
        XCTAssertEqual(pollMonitor.mode, .statPolling)
        try fm.removeItem(at: f2)
        try await Task.sleep(nanoseconds: 150_000_000)
        XCTAssertGreaterThanOrEqual(pollChanges, 1)

        // Auto-stops on next tick when tool is no longer visible
        keepPolling = false
        try await Task.sleep(nanoseconds: 120_000_000)
        XCTAssertEqual(pollMonitor.mode, .stopped)
    }

    @MainActor
    func testCentralizedPermissionsStatesGuidanceAndToolDeclarations() {
        let deletr = AppCleanseTool()
        let vidRippa = VidRippaTool()
        let dropZone = DropZoneTool()

        XCTAssertEqual(deletr.permissionRequirements.map(\.kind), [.fullDiskAccess, .appManagement])
        XCTAssertEqual(vidRippa.permissionRequirements.map(\.kind), [.filesAndFolders])
        XCTAssertEqual(dropZone.permissionRequirements.map(\.kind), [.filesAndFolders])

        // Every declared tool permission must explain both WHY it's needed and what works WITHOUT it
        for tool in [deletr, vidRippa, dropZone] as [ShelfTool] {
            for req in tool.permissionRequirements {
                XCTAssertFalse(req.reason.isEmpty, "Missing reason for \(tool.id) \(req.kind)")
                XCTAssertFalse(req.withoutPermission.isEmpty, "Missing withoutPermission note for \(tool.id) \(req.kind)")
            }
        }

        // Guidance always names Slop Shelf and links to System Settings
        for kind in ShelfPermissionKind.allCases {
            let guide = kind.enableGuidance(forTool: "Deletr")
            XCTAssertTrue(guide.contains(ShelfConfig.appName), "Expected \(kind) guidance to name Slop Shelf")
            XCTAssertTrue(kind.settingsURL.scheme == "x-apple.systempreferences")
        }

        // Verify 3-state transitions for App Management (Not Granted -> User Refused -> Granted -> Not Granted)
        // The macOS pop-up used to add Slop Shelf to this list; without it, people need to know about +
        XCTAssertTrue(ShelfPermissionKind.screenRecording.enableGuidance().contains("click +"))

        let savedPrev = ShelfPermissions.status(for: .appManagement)
        defer {
            switch savedPrev {
            case .granted: ShelfPermissions.markGranted(.appManagement)
            case .userRefused: ShelfPermissions.markRefused(.appManagement)
            case .notGranted: ShelfPermissions.markNotGranted(.appManagement)
            }
        }

        ShelfPermissions.markNotGranted(.appManagement)
        XCTAssertEqual(ShelfPermissions.status(for: .appManagement), .notGranted)
        XCTAssertEqual(ShelfPermissions.status(for: .appManagement).label, "Not Granted")

        ShelfPermissions.markRefused(.appManagement)
        XCTAssertEqual(ShelfPermissions.status(for: .appManagement), .userRefused)
        XCTAssertEqual(ShelfPermissions.status(for: .appManagement).label, "User Refused")

        ShelfPermissions.markGranted(.appManagement)
        XCTAssertEqual(ShelfPermissions.status(for: .appManagement), .granted)
        XCTAssertEqual(ShelfPermissions.status(for: .appManagement).label, "Granted")

        // Verify symbol toggle expands + pulses, ignores immediate spurious hover during expand animation,
        // clears pulse once settled, and clicking same symbol again collapses what it expanded
        let ui = ShelfPermissionsUIState()
        XCTAssertFalse(ui.isSectionExpanded)
        ui.toggleFocusPermissionBox(.fullDiskAccess)
        XCTAssertTrue(ui.isSectionExpanded)
        XCTAssertTrue(ui.expandedKinds.contains(.fullDiskAccess))
        XCTAssertEqual(ui.pulsingTarget, .permissionBox(.fullDiskAccess))

        // Immediate hover during expand grace window must NOT prematurely clear the pulse
        ui.clearPulseIfMatching(.permissionBox(.fullDiskAccess))
        XCTAssertEqual(ui.pulsingTarget, .permissionBox(.fullDiskAccess))

        // Once animation settles (grace elapsed), hovering clears the pulse cleanly
        ui.hoverClearGraceInterval = 0
        ui.clearPulseIfMatching(.permissionBox(.fullDiskAccess))
        XCTAssertNil(ui.pulsingTarget)
        ui.toggleFocusPermissionBox(.fullDiskAccess)
        XCTAssertFalse(ui.isSectionExpanded)
        XCTAssertFalse(ui.expandedKinds.contains(.fullDiskAccess))

        // Tool-reason symbol toggle expands + pulses specific tool row, clicking again collapses
        ui.toggleFocusToolReason(kind: .appManagement, toolID: "appcleanse")
        XCTAssertTrue(ui.isSectionExpanded)
        XCTAssertTrue(ui.expandedKinds.contains(.appManagement))
        XCTAssertEqual(ui.pulsingTarget, .toolReason(.appManagement, "appcleanse"))
        ui.toggleFocusToolReason(kind: .appManagement, toolID: "appcleanse")
        XCTAssertNil(ui.pulsingTarget)
        XCTAssertFalse(ui.isSectionExpanded)
        XCTAssertFalse(ui.expandedKinds.contains(.appManagement))

        // Active System Settings confirmation flow survives shelf close/reopen, then collapses once finished
        ui.togglePrompt(for: .appManagement)
        ui.awaitingConfirmKind = .appManagement
        ui.collapseIfIdle()
        XCTAssertTrue(ui.isSectionExpanded)
        XCTAssertEqual(ui.awaitingConfirmKind, .appManagement)

        ui.confirmGranted(.appManagement)
        ui.collapseIfIdle()
        XCTAssertFalse(ui.isSectionExpanded)
        XCTAssertNil(ui.awaitingConfirmKind)

        // Mirrored revoke flow for an already-granted permission keeps state intact until confirmed
        ui.togglePrompt(for: .appManagement)
        ui.awaitingRevokeKind = .appManagement
        ui.collapseIfIdle()
        XCTAssertTrue(ui.isSectionExpanded)
        XCTAssertEqual(ui.awaitingRevokeKind, .appManagement)

        ui.cancelRevoke(.appManagement)
        XCTAssertEqual(ShelfPermissions.status(for: .appManagement), .granted)

        ui.confirmRevoked(.appManagement)
        XCTAssertEqual(ShelfPermissions.status(for: .appManagement), .userRefused)
    }

    func testSlopperBuildsValidGeminiSetupURLsAndHardwareSummary() {
        let hw = SlopperEngine.hardwareProfile()
        XCTAssertGreaterThan(hw.ramGB, 0)
        XCTAssertGreaterThan(hw.cpuCores, 0)
        let cloudURL = SlopperEngine.cloudSetupGuideURL()
        XCTAssertNotNil(cloudURL)
        XCTAssertTrue(cloudURL!.absoluteString.contains("udm=50"))
        XCTAssertTrue(cloudURL!.absoluteString.contains("Antigravity"))

        let local16 = SlopperEngine.localSetupGuideURL(hardware: MacHardwareProfile(
            chip: "Apple M3", modelID: "Mac15,3", ramGB: 16, cpuCores: 8, freeDiskGB: 200, macOSVersion: "15.0"
        ))
        XCTAssertNotNil(local16)
        let decoded16 = local16!.absoluteString.removingPercentEncoding ?? ""
        XCTAssertTrue(decoded16.contains("Qwen4-35B-A3B"))
        XCTAssertTrue(decoded16.contains("Splash"))
        XCTAssertTrue(decoded16.contains("UD-IQ2_XXS"))
    }

    func testSlopperDraftBriefAndReadyToTestAutoDetection() throws {
        let tmpRoot = FileManager.default.temporaryDirectory.appendingPathComponent("slop-draft-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpRoot) }

        let brief = SlopperEngine.buildBriefMarkdown(
            folderURL: tmpRoot,
            slug: "color-pickr",
            roughIdea: "Quick eyedropper color picker",
            catalog: [
                ShelfToolSummary(id: "vidrippa", name: "VidRippr", tagline: "Video downloader", details: "", isNative: true, isInstalled: true)
            ],
            isEdit: false,
            isStoreUpdate: false,
            existingManifest: nil,
            issue: nil
        )
        XCTAssertTrue(brief.contains("Grill & Plan First"))
        XCTAssertTrue(brief.contains("VidRippr"))
        XCTAssertTrue(brief.contains("build-status.json"))

        try SlopperEngine.writeStatus(DraftBuildStatus(name: "Color Pickr", phase: .planning, step: "Interviewing…"), in: tmpRoot)
        let before = SlopperEngine.loadDraft(at: tmpRoot)
        XCTAssertNotNil(before)
        XCTAssertEqual(before?.isReadyToTest, false)

        // Write valid tool.json + index.html without updating build-status.json -> auto-flips to Ready to Test
        let manifestJSON = """
        {"id":"color-pickr","name":"Color Pickr","version":"1.0.0","tagline":"Pick colors","symbol":"eyedropper","kind":"web","entrypoint":"index.html"}
        """
        try manifestJSON.write(to: tmpRoot.appendingPathComponent("tool.json"), atomically: true, encoding: .utf8)
        try "<html><body>Hi</body></html>".write(to: tmpRoot.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)

        let after = SlopperEngine.loadDraft(at: tmpRoot)
        XCTAssertEqual(after?.isReadyToTest, true)
        XCTAssertEqual(after?.effectivePhase, .readyToTest)
    }

    func testDropInHistorySnapshotRestoreAndPreflightSecretScan() throws {
        let fm = FileManager.default
        let toolID = "test-snap-\(UUID().uuidString.prefix(8).lowercased())"
        let dir = fm.temporaryDirectory.appendingPathComponent("slop-snap-src-\(UUID().uuidString)", isDirectory: true)
        let histBase = fm.temporaryDirectory.appendingPathComponent("slop-snap-hist-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer {
            try? fm.removeItem(at: dir)
            try? fm.removeItem(at: histBase)
        }

        let manifestJSON = """
        {"id":"\(toolID)","name":"Snap Tool","version":"1.0.0","tagline":"Test","symbol":"hammer","kind":"web","entrypoint":"index.html"}
        """
        try manifestJSON.write(to: dir.appendingPathComponent("tool.json"), atomically: true, encoding: .utf8)
        try "<html>v1-working</html>".write(to: dir.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)

        let snap = try DropInToolHistory.snapshot(toolID: toolID, sourceFolder: dir, baseRoot: histBase)
        XCTAssertEqual(DropInToolHistory.listSnapshots(toolID: toolID, baseRoot: histBase).count, 1)
        try "<html>v2-broken sk-ant-secret12345</html>".write(to: dir.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)

        let check = DropInToolStoreService.preflightCheck(folderURL: dir)
        XCTAssertTrue(check.canSubmit)
        XCTAssertTrue(check.warnings.contains(where: { $0.contains("API key") }))

        try DropInToolHistory.restore(snapshot: snap, to: dir)
        let restored = try String(contentsOf: dir.appendingPathComponent("index.html"), encoding: .utf8)
        XCTAssertEqual(restored, "<html>v1-working</html>")
    }

    @MainActor
    func testGraduatedStoreToolMovesOutOfPersonalMySlop() {
        let manifest = DropInManifest(
            id: "grad-tool", name: "Grad Tool", version: "1.0.0", tagline: "Graduated",
            details: nil, symbol: "star", category: .utilities, accent: .blue, preferredSize: .standard,
            personal: true, kind: "web", entrypoint: "index.html", interpreter: nil, interpreterArgs: nil,
            accepts: nil, fileExtensions: nil, fields: nil, actionTitle: nil, preferredHeight: 240
        )
        let tmp = FileManager.default.temporaryDirectory
        let personalTool = DropInTool(definition: manifest, folderURL: tmp, graduatedToStore: false)
        let storeTool = DropInTool(definition: manifest, folderURL: tmp, graduatedToStore: true)
        XCTAssertTrue(personalTool.manifest.isPersonal)
        XCTAssertFalse(storeTool.manifest.isPersonal)
    }

    @MainActor
    func testEditButtonVisibilityAppliesOnlyToUserMadeTools() {
        let tmp = FileManager.default.temporaryDirectory
        let nativeTools: [ShelfTool] = [VidRippaTool(), DropZoneTool(), ShortcutsPickerTool(), YTMusicTool(), AppCleanseTool(), SlopperTool()]
        for tool in nativeTools {
            XCTAssertFalse(tool.isUserMade, "Native Slop Store tool '\(tool.id)' must not show Edit / Fix button")
        }

        let thirdPartyID = "community-store-tool-\(UUID().uuidString.prefix(8).lowercased())"
        DropInToolCreatorRegistry.removeAuthored(thirdPartyID)
        let thirdPartyManifest = DropInManifest(
            id: thirdPartyID, name: "Community Tool", version: "1.0.0", tagline: "From Store",
            details: nil, symbol: "star", category: .community, accent: .blue, preferredSize: .standard,
            personal: false, kind: "web", entrypoint: "index.html", interpreter: nil, interpreterArgs: nil,
            accepts: nil, fileExtensions: nil, fields: nil, actionTitle: nil, preferredHeight: 240
        )
        let thirdPartyTool = DropInTool(definition: thirdPartyManifest, folderURL: tmp, graduatedToStore: true)
        XCTAssertFalse(thirdPartyTool.isUserMade, "Third-party Slop Store tool must not show Edit / Fix button")

        // Personal tool vibe-coded in Sloppr -> user-made
        let personalManifest = DropInManifest(
            id: "my-personal-tool", name: "My Tool", version: "1.0.0", tagline: "Mine",
            details: nil, symbol: "wand.and.stars", category: .utilities, accent: .purple, preferredSize: .standard,
            personal: true, kind: "web", entrypoint: "index.html", interpreter: nil, interpreterArgs: nil,
            accepts: nil, fileExtensions: nil, fields: nil, actionTitle: nil, preferredHeight: 240
        )
        let personalTool = DropInTool(definition: personalManifest, folderURL: tmp, graduatedToStore: false)
        XCTAssertTrue(personalTool.isUserMade)

        // User-authored tool that graduated to Slop Store -> still user-made for its author
        let authoredStoreID = "authored-store-tool-\(UUID().uuidString.prefix(8).lowercased())"
        DropInToolCreatorRegistry.recordAuthored(authoredStoreID)
        defer { DropInToolCreatorRegistry.removeAuthored(authoredStoreID) }
        let authoredStoreManifest = DropInManifest(
            id: authoredStoreID, name: "Authored Store Tool", version: "1.0.0", tagline: "Shipped",
            details: nil, symbol: "star", category: .utilities, accent: .blue, preferredSize: .standard,
            personal: false, kind: "web", entrypoint: "index.html", interpreter: nil, interpreterArgs: nil,
            accepts: nil, fileExtensions: nil, fields: nil, actionTitle: nil, preferredHeight: 240
        )
        let authoredStoreTool = DropInTool(definition: authoredStoreManifest, folderURL: tmp, graduatedToStore: true)
        XCTAssertTrue(authoredStoreTool.isUserMade)

        // Dev draft mounted via "Test in shelf" -> user-made, marked isDevelopment, not polluting My Slop (isPersonal == false)
        let devTool = DropInTool(definition: personalManifest, folderURL: tmp, graduatedToStore: false, isDevelopment: true, draftID: "my-personal-tool")
        XCTAssertTrue(devTool.isUserMade)
        XCTAssertTrue(devTool.manifest.isDevelopment)
        XCTAssertFalse(devTool.manifest.isPersonal)
        XCTAssertEqual(devTool.id, "dev.my-personal-tool")
        XCTAssertEqual(DropInTool.draftID(fromDevToolID: devTool.id), "my-personal-tool")
    }

    @MainActor
    func testDevDraftMountsAtEndOfShelfAndHotReloadsCleanly() throws {
        let fm = FileManager.default
        let draftsRoot = fm.temporaryDirectory.appendingPathComponent("slop-dev-shelf-test-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: draftsRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: draftsRoot) }

        let usableDir = draftsRoot.appendingPathComponent("quick-timer", isDirectory: true)
        let incompleteDir = draftsRoot.appendingPathComponent("incomplete-draft", isDirectory: true)
        try fm.createDirectory(at: usableDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: incompleteDir, withIntermediateDirectories: true)

        let manifestJSON = """
        {"id":"quick-timer","name":"Quick Timer","version":"1.0.0","tagline":"Simple timer","symbol":"timer","kind":"web","entrypoint":"index.html"}
        """
        try manifestJSON.write(to: usableDir.appendingPathComponent("tool.json"), atomically: true, encoding: .utf8)
        try "<html>v1</html>".write(to: usableDir.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
        try manifestJSON.write(to: incompleteDir.appendingPathComponent("tool.json"), atomically: true, encoding: .utf8)
        // incompleteDir intentionally lacks index.html

        let manager = DropInToolManager()
        let firstLoad = manager.loadDevDraftTools(
            testingDraftIDs: ["quick-timer", "incomplete-draft"],
            existingTools: [],
            draftsRoot: draftsRoot
        )
        XCTAssertEqual(firstLoad.count, 1)
        let devTool = try XCTUnwrap(firstLoad.first)
        XCTAssertEqual(devTool.id, "dev.quick-timer")
        XCTAssertTrue(devTool.manifest.isDevelopment)
        let initialToken = devTool.reloadToken

        // Reloading with nothing changed must leave the running page alone
        _ = manager.loadDevDraftTools(testingDraftIDs: ["quick-timer"], existingTools: [devTool], draftsRoot: draftsRoot)
        XCTAssertEqual(devTool.reloadToken, initialToken)

        // An edited page reuses the instance and bumps reloadToken for live WebView hot-reload
        try "<html>v2 edited</html>".write(to: usableDir.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
        let secondLoad = manager.loadDevDraftTools(
            testingDraftIDs: ["quick-timer"],
            existingTools: [devTool],
            draftsRoot: draftsRoot
        )
        XCTAssertEqual(secondLoad.count, 1)
        XCTAssertTrue(secondLoad[0] === devTool)
        XCTAssertNotEqual(devTool.reloadToken, initialToken)

        // Verify ShelfModel always places dev tools at the far right / bottom of pinnedEnabledTools
        // even alongside an installed tool with the same slug and across regular-tool reordering.
        let model = ShelfModel()
        let vidRippa = VidRippaTool()
        let dropZone = DropZoneTool()
        let installedSameSlug = DropInTool(definition: devTool.definition, folderURL: usableDir, graduatedToStore: true)
        let dummyHost = DummyHost()
        model.setTools([vidRippa, dropZone, installedSameSlug, devTool], host: dummyHost)
        model.setEnabled(vidRippa.id, enabled: true)
        model.setEnabled(dropZone.id, enabled: true)
        model.setEnabled(installedSameSlug.id, enabled: true)

        XCTAssertEqual(model.pinnedEnabledTools.last?.id, "dev.quick-timer")
        XCTAssertFalse(model.pinnedToolIDs.contains("dev.quick-timer"))

        // Reordering regular tools keeps dev tool pinned at the end
        model.moveEnabledTool(fromID: dropZone.id, toID: vidRippa.id)
        XCTAssertEqual(model.pinnedEnabledTools.last?.id, "dev.quick-timer")
        // Attempting to move the dev tool has no effect on its anchored end position
        model.moveEnabledTool(id: "dev.quick-timer", by: -1)
        XCTAssertEqual(model.pinnedEnabledTools.last?.id, "dev.quick-timer")
    }

    @MainActor
    func testDevShelfRegistryToggleAndPrune() {
        let saved = DropInDevShelfRegistry.testingDraftIDs
        defer {
            for id in DropInDevShelfRegistry.testingDraftIDs {
                DropInDevShelfRegistry.setTesting(id, enabled: false)
            }
            for id in saved {
                DropInDevShelfRegistry.setTesting(id, enabled: true)
            }
        }

        let idA = "unit-test-dev-a-\(UUID().uuidString.prefix(6).lowercased())"
        let idB = "unit-test-dev-b-\(UUID().uuidString.prefix(6).lowercased())"
        DropInDevShelfRegistry.setTesting(idA, enabled: true)
        DropInDevShelfRegistry.setTesting(idB, enabled: true)
        XCTAssertTrue(DropInDevShelfRegistry.isTesting(idA))
        XCTAssertTrue(DropInDevShelfRegistry.isTesting(idB))

        DropInDevShelfRegistry.setTesting(idA, enabled: false)
        XCTAssertFalse(DropInDevShelfRegistry.isTesting(idA))
        XCTAssertTrue(DropInDevShelfRegistry.isTesting(idB))

        let kept = DropInDevShelfRegistry.prune(existingDraftFolderIDs: Set(saved))
        XCTAssertFalse(kept.contains(idB))
    }

    func testSlopperBriefAndHandoffInformAgentOfGuidedTestingWorkflow() {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("slop-brief-dev-test")
        let brief = SlopperEngine.buildBriefMarkdown(
            folderURL: tmp,
            slug: "json-fmt",
            roughIdea: "Format JSON fast",
            catalog: [],
            isEdit: false,
            isStoreUpdate: false,
            existingManifest: nil,
            issue: nil
        )
        XCTAssertTrue(brief.contains("do differently"))
        XCTAssertTrue(brief.contains("testChecklist"))
        XCTAssertTrue(brief.contains("hammer"))
        XCTAssertTrue(brief.contains("Your Slop Shelf"))
        XCTAssertTrue(brief.contains("hot-reload"))
        XCTAssertTrue(brief.contains("ready_to_test"))

        let prompt = SlopperEngine.handoffPrompt(
            folderURL: tmp,
            roughIdea: "Format JSON fast",
            isEdit: false,
            isStoreUpdate: false
        )
        XCTAssertTrue(prompt.contains("Set chat to local"))
        XCTAssertTrue(prompt.contains(tmp.path))
        XCTAssertTrue(prompt.contains("do differently"))
        XCTAssertTrue(prompt.contains("testChecklist"))
        XCTAssertTrue(prompt.contains("ready_to_test"))

        let fix = SlopperEngine.fixPrompt(
            folderURL: tmp,
            toolName: "JSON Formatter",
            problemDescription: "Copy button did nothing",
            isStoreUpdate: false
        )
        XCTAssertTrue(fix.contains(tmp.path))
        XCTAssertTrue(fix.contains("JSON Formatter"))
        XCTAssertTrue(fix.contains("Copy button did nothing"))
        XCTAssertTrue(fix.contains("testChecklist"))
    }

    @MainActor
    func testDevTestChecklistRegistryAndFallbackItems() {
        let draftID = "unit-test-checklist-\(UUID().uuidString.prefix(6).lowercased())"
        defer { DropInDevTestChecklistRegistry.clear(draftID: draftID) }

        let fallbackDraft = SlopDraftItem(
            id: draftID,
            folderURL: FileManager.default.temporaryDirectory.appendingPathComponent(draftID),
            status: DraftBuildStatus(name: "Test Tool", phase: .readyToTest, step: "Done"),
            manifest: nil,
            hasValidEntrypoint: true,
            hasCustomIcon: false,
            modifiedAt: Date()
        )
        XCTAssertEqual(fallbackDraft.resolvedTestChecklist.count, 3)

        let customDraft = SlopDraftItem(
            id: draftID,
            folderURL: FileManager.default.temporaryDirectory.appendingPathComponent(draftID),
            status: DraftBuildStatus(
                name: "Test Tool",
                phase: .readyToTest,
                step: "Done",
                testChecklist: ["Check audio mix", "Check GIF export"]
            ),
            manifest: nil,
            hasValidEntrypoint: true,
            hasCustomIcon: false,
            modifiedAt: Date()
        )
        XCTAssertEqual(customDraft.resolvedTestChecklist, ["Check audio mix", "Check GIF export"])

        XCTAssertFalse(DropInDevTestChecklistRegistry.hasStartedTesting(draftID))
        DropInDevTestChecklistRegistry.markStartedTesting(draftID)
        XCTAssertTrue(DropInDevTestChecklistRegistry.hasStartedTesting(draftID))

        DropInDevTestChecklistRegistry.setStatus(.passed, for: "Check audio mix", draftID: draftID)
        DropInDevTestChecklistRegistry.setStatus(.failed, for: "Check GIF export", draftID: draftID)
        DropInDevTestChecklistRegistry.setNote("GIF froze on frame 1", for: "Check GIF export", draftID: draftID)
        DropInDevTestChecklistRegistry.setGeneralNote("Add a 5s countdown shortcut", forDraftID: draftID)

        let res = DropInDevTestChecklistRegistry.results(forDraftID: draftID)
        XCTAssertEqual(res["Check audio mix"]?.status, .passed)
        XCTAssertEqual(res["Check GIF export"]?.status, .failed)
        XCTAssertEqual(res["Check GIF export"]?.note, "GIF froze on frame 1")
        XCTAssertEqual(DropInDevTestChecklistRegistry.generalNote(forDraftID: draftID), "Add a 5s countdown shortcut")

        let summary = SlopperEngine.failedTestsSummary(
            checklist: customDraft.resolvedTestChecklist,
            results: res,
            generalNotes: DropInDevTestChecklistRegistry.generalNote(forDraftID: draftID)
        )
        XCTAssertTrue(summary.contains("Check GIF export"))
        XCTAssertTrue(summary.contains("GIF froze on frame 1"))
        XCTAssertTrue(summary.contains("Add a 5s countdown shortcut"))
        XCTAssertFalse(summary.contains("Check audio mix"))

        DropInDevTestChecklistRegistry.clear(draftID: draftID)
        XCTAssertTrue(DropInDevTestChecklistRegistry.results(forDraftID: draftID).isEmpty)
        XCTAssertEqual(DropInDevTestChecklistRegistry.generalNote(forDraftID: draftID), "")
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

    @MainActor
    func testNonNotchFloatingPillAlignsVerticallyWithOpenIsland() {
        for menuBarHeight: CGFloat in [0, 24, 25, 32, 38] {
            let state = PanelState(hasNotch: false, notchSize: ShelfMetrics.edgeTriggerSize, menuBarHeight: menuBarHeight)
            XCTAssertGreaterThanOrEqual(state.floatingPillTopPad, ShelfMetrics.floatingPillShadowTop)
            // Closed pill sits inside a window anchored at visibleFrame.maxY (menuBarHeight below screen top),
            // while open island sits inside a window anchored at screen top with top pad `floatingTopInset`.
            XCTAssertEqual(
                menuBarHeight + state.floatingPillTopPad,
                state.floatingTopInset,
                accuracy: 0.001,
                "Mismatch for menuBarHeight=\(menuBarHeight)"
            )
        }
    }

    @MainActor
    func testNonNotchFloatingPillMorphTransitions() {
        let state = PanelState(hasNotch: false, notchSize: ShelfMetrics.edgeTriggerSize, menuBarHeight: 25)

        // 1. Opening when an error pill is visible morphs out of the pill (and snapshots badge/tool)
        state.prepareOpenTransition(badge: .failed, toolID: "vidrippa", showNonNotchPill: true)
        XCTAssertTrue(state.floatingPillTransition)
        XCTAssertEqual(state.transitionPillSize, ShelfMetrics.floatingPillSize)
        XCTAssertEqual(state.transitionPillCornerRadius, 14)
        XCTAssertEqual(state.transitionPillBadge, .failed)
        XCTAssertEqual(state.transitionPillToolID, "vidrippa")
        XCTAssertNil(state.transitionPillDragLabel)

        // 2. Closing while badge remains collapses back into the pill
        XCTAssertTrue(state.prepareCloseTransition(badge: .failed, toolID: "vidrippa", showNonNotchPill: true))
        XCTAssertEqual(state.transitionPillSize, ShelfMetrics.floatingPillSize)
        XCTAssertEqual(state.transitionPillBadge, .failed)

        // 3. Closing after badge was cleared slides back to top edge instead of collapsing to a pill
        XCTAssertFalse(state.prepareCloseTransition(badge: nil, toolID: nil, showNonNotchPill: true))
        XCTAssertFalse(state.prepareCloseTransition(badge: .failed, toolID: "vidrippa", showNonNotchPill: false))

        // 4. Mid-close interruption preserves current transition state
        state.showContent = true
        state.floatingPillTransition = true
        state.prepareOpenTransition(badge: nil, toolID: nil, showNonNotchPill: true)
        XCTAssertTrue(state.floatingPillTransition)

        // 5. Opening when idle (no pill visible) slides out from top edge
        state.showContent = false
        state.clearTransitionState()
        state.prepareOpenTransition(badge: nil, toolID: nil, showNonNotchPill: true)
        XCTAssertFalse(state.floatingPillTransition)
        state.prepareOpenTransition(badge: .failed, toolID: "vidrippa", showNonNotchPill: false)
        XCTAssertFalse(state.floatingPillTransition)

        // 6. Opening from an active drag pill morphs out of the 240x36 drag pill
        state.dragging = true
        state.dragLabel = "Park clip in Droppr"
        state.prepareOpenTransition(badge: nil, toolID: nil, showNonNotchPill: true)
        XCTAssertTrue(state.floatingPillTransition)
        XCTAssertEqual(state.transitionPillSize, CGSize(width: 240, height: 36))
        XCTAssertEqual(state.transitionPillCornerRadius, 18)
        XCTAssertEqual(state.transitionPillDragLabel, "Park clip in Droppr")

        // Closing after drop when a badge remains switches cleanly from drag label to badge pill
        XCTAssertTrue(state.prepareCloseTransition(badge: .ready, toolID: "dropzone", showNonNotchPill: true))
        XCTAssertNil(state.transitionPillDragLabel)
        XCTAssertEqual(state.transitionPillBadge, .ready)
        XCTAssertEqual(state.transitionPillSize, ShelfMetrics.floatingPillSize)

        // 7. Notched displays never use floatingPillTransition
        let notched = PanelState(hasNotch: true, notchSize: CGSize(width: 200, height: 34), menuBarHeight: 34)
        notched.prepareOpenTransition(badge: .failed, toolID: "vidrippa", showNonNotchPill: true)
        XCTAssertFalse(notched.floatingPillTransition)
        XCTAssertFalse(notched.prepareCloseTransition(badge: .failed, toolID: "vidrippa", showNonNotchPill: true))
    }

    // MARK: - Notification & Error Dismissal Tests

    @MainActor
    func testSlopperClearErrorAndDisconnectClearFailedBadge() {
        let tool = SlopperTool()
        tool.model.errorText = "Gemini CLI failed: authentication required"
        tool.badge = .failed

        tool.clearError()
        XCTAssertEqual(tool.model.errorText, "")
        XCTAssertNil(tool.badge)

        // Disconnecting also clears stale error and non-running badge
        tool.model.connectedAgentID = "gemini"
        tool.model.errorText = "Gemini CLI failed: exited with code 1"
        tool.badge = .failed
        tool.disconnectAgent()
        XCTAssertNil(tool.model.connectedAgentID)
        XCTAssertEqual(tool.model.errorText, "")
        XCTAssertNil(tool.badge)

        // Opening clears completed-build .done, .ready, and .failed badges without leaving a persistent draft badge
        tool.badge = .done
        tool.opened(byHand: true)
        XCTAssertNil(tool.badge)
        XCTAssertNil(tool.menuBarTitle)

        tool.badge = .ready
        tool.opened(byHand: true)
        XCTAssertNil(tool.badge)
        XCTAssertNil(tool.menuBarTitle)

        tool.badge = .failed
        tool.opened(byHand: true)
        XCTAssertNil(tool.badge)
    }

    @MainActor
    /// A tool in its own program sends each badge once, so the notch must not lag one behind.
    func testNotchFollowsTheLatestBadge() async throws {
        let model = ShelfModel(), tool = SlopperTool(), host = DummyHost()
        model.setTools([tool], host: host)
        model.setEnabled(tool.id, enabled: true)
        for badge: ShelfBadge? in [.progress(0.5), .done, nil] {
            tool.badge = badge
            try await Task.sleep(nanoseconds: 50_000_000)
            XCTAssertEqual(model.activeBadge, badge)
        }
    }

    @MainActor
    func testOpenAutoSwitchesForActionableNotificationsButIgnoresAmbientLiveBadges() {
        let model = ShelfModel()
        let dropZone = DropZoneTool()
        let slopper = SlopperTool()
        let ytMusic = YTMusicTool()
        let host = DummyHost()
        model.setTools([dropZone, slopper, ytMusic], host: host)
        model.setEnabled(dropZone.id, enabled: true)
        model.setEnabled(slopper.id, enabled: true)
        model.setEnabled(ytMusic.id, enabled: true)

        // User views Droppr last
        model.selectTool(id: dropZone.id)
        XCTAssertEqual(model.selectedToolID, dropZone.id)

        // Ambient .live badge (e.g. Playr YT playing background music) must NOT hijack mouseover
        ytMusic.badge = .live("Midnight City")
        model.recomputeBadge()
        XCTAssertEqual(model.activeBadgeToolID, ytMusic.id)
        model.prepareSelectionForOpen(toolID: nil, systemPane: nil, wasAlreadyOpen: false)
        XCTAssertEqual(model.selectedToolID, dropZone.id)

        // Actionable notifications & active work (.ready, .done, .failed, .progress, .recording) DO open the notifying tool
        for b: ShelfBadge in [.ready, .done, .failed, .progress(0.4), .recording("REC 00:05")] {
            model.selectTool(id: dropZone.id)
            slopper.badge = b
            model.recomputeBadge()
            XCTAssertEqual(model.activeBadgeToolID, slopper.id)

            model.prepareSelectionForOpen(toolID: nil, systemPane: nil, wasAlreadyOpen: false)
            XCTAssertEqual(model.selectedToolID, slopper.id, "Actionable badge \(b) should open notifying tool on mouseover")
        }

        // Once the notifying tool is opened, its one-shot notification clears so the next open stays on the last-viewed tool
        slopper.badge = .ready
        model.recomputeBadge()
        model.prepareSelectionForOpen(toolID: nil, systemPane: nil, wasAlreadyOpen: false)
        XCTAssertEqual(model.selectedToolID, slopper.id)
        slopper.opened(byHand: false)
        model.recomputeBadge()
        XCTAssertNil(slopper.badge)

        model.selectTool(id: dropZone.id)
        model.prepareSelectionForOpen(toolID: nil, systemPane: nil, wasAlreadyOpen: false)
        XCTAssertEqual(model.selectedToolID, dropZone.id)

        // Open system panes (Settings / Slop Manager) are never hijacked by badges
        slopper.badge = .ready
        model.recomputeBadge()
        model.prepareSelectionForOpen(toolID: nil, systemPane: .settings, wasAlreadyOpen: false)
        XCTAssertEqual(model.activeSystemPane, .settings)
        model.prepareSelectionForOpen(toolID: nil, systemPane: nil, wasAlreadyOpen: false)
        XCTAssertEqual(model.activeSystemPane, .settings)
    }

    @MainActor
    func testOpeningToolsClearsReadyDoneAndFailedBadges() {
        let shortcuts = ShortcutsPickerTool()
        for b: ShelfBadge in [.done, .ready, .failed] {
            shortcuts.badge = b
            shortcuts.opened(byHand: true)
            XCTAssertNil(shortcuts.badge)
        }

        let cleanse = AppCleanseTool()
        for b: ShelfBadge in [.done, .ready, .failed] {
            cleanse.badge = b
            cleanse.opened(byHand: true)
            XCTAssertNil(cleanse.badge)
        }

        let manifest = DropInManifest(
            id: "badge-clear-test",
            name: "Badge Clear Test",
            version: "1.0.0",
            tagline: "Test",
            symbol: "star",
            kind: "web",
            entrypoint: "index.html"
        )
        let dropIn = DropInTool(definition: manifest, folderURL: FileManager.default.temporaryDirectory)
        for b: ShelfBadge in [.done, .ready, .failed] {
            dropIn.badge = b
            dropIn.opened(byHand: true)
            XCTAssertNil(dropIn.badge)
        }
        // Active recording / progress / live badges on drop-in tools remain owned by the tool when opened
        dropIn.badge = .recording("REC 00:03")
        dropIn.opened(byHand: true)
        XCTAssertEqual(dropIn.badge, .recording("REC 00:03"))
    }

    @MainActor
    func testShortcutsAndAppCleanseClearNotificationBadges() {
        let shortcuts = ShortcutsPickerTool()
        shortcuts.model.lastError = "Shortcut failed"
        shortcuts.badge = .failed
        shortcuts.clearError()
        XCTAssertEqual(shortcuts.model.lastError, "")
        XCTAssertNil(shortcuts.badge)

        shortcuts.model.lastOutput = "Done!"
        shortcuts.badge = .done
        shortcuts.clearOutput()
        XCTAssertEqual(shortcuts.model.lastOutput, "")
        XCTAssertNil(shortcuts.badge)

        let cleanse = AppCleanseTool()
        cleanse.model.dismissedBlockedNotice = true
        cleanse.badge = .failed
        cleanse.clearReport()
        XCTAssertNil(cleanse.model.report)
        XCTAssertNil(cleanse.badge)
        cleanse.clearAll()
        XCTAssertFalse(cleanse.model.dismissedBlockedNotice)
    }

    func testEveryUpdateOffersItsReleasePage() {
        let pages = Dictionary(uniqueKeysWithValues: VidRippaDependencies.all.map { ($0.name, $0.releasePage("2.9.10")?.absoluteString) })
        XCTAssertEqual(pages["yt-dlp"], "https://github.com/yt-dlp/yt-dlp/releases/tag/2.9.10")
        XCTAssertEqual(pages["deno"], "https://github.com/denoland/deno/releases/tag/v2.9.10")
        for d in VidRippaDependencies.all {
            XCTAssertNotNil(ShelfLink(d.name, url: d.releasePage("1.0")), "\(d.name) needs a page to link to")
        }
        let app = AppReleaseInfo(
            version: "9.0.0", notes: "",
            zipURL: URL(string: "https://example.com/a.zip")!,
            htmlURL: URL(string: "https://github.com/BenCathro/SlopShelf/releases/tag/v9.0.0")!
        )
        XCTAssertEqual(app.pageLink?.title, "View 9.0.0 release page")
        XCTAssertEqual(app.pageLink?.url, app.htmlURL)
    }

    func testUpdateIsOnlyOfferedForNewerVersions() {
        XCTAssertFalse(ShelfVersion.isNewer("1.3.5", than: "1.3.5"))
        XCTAssertFalse(ShelfVersion.isNewer("1.3.4", than: "1.3.5"))
        XCTAssertTrue(ShelfVersion.isNewer("1.3.5", than: "1.3.4"))

        XCTAssertNil(ShelfUpdate([]), "No items means no notice")
        let update = ShelfUpdate([
            .init(name: "deno", current: "2.9.8", latest: "2.9.10", page: URL(string: "https://example.com/deno")),
            .init(name: "ffmpeg", current: "8.0", latest: "8.1", page: nil)
        ])
        XCTAssertEqual(update?.detail, "deno 2.9.8 → 2.9.10\nffmpeg 8.0 → 8.1")
        XCTAssertEqual(update?.links.map(\.title), ["View deno 2.9.10 release page"])
    }

    @MainActor
    func testStoreToolUpdatesAreMarkedButNeverForYourOwnTools() async {
        let manager = DropInToolManager()
        let id = "unit-update-\(UUID().uuidString.prefix(8).lowercased())"
        manager.remoteCatalog = [RemoteToolEntry(
            id: id, name: "Sample", version: "1.1.0", tagline: "", symbol: "star",
            author: nil, repo: "someone/sample", archiveURL: "https://example.com/a.zip"
        )]
        func tool(_ version: String, store: Bool = true, dev: Bool = false) -> DropInTool {
            DropInTool(
                definition: DropInManifest(id: id, name: "Sample", version: version, tagline: "", symbol: "star", kind: "web", entrypoint: "index.html"),
                folderURL: FileManager.default.temporaryDirectory, graduatedToStore: store, isDevelopment: dev
            )
        }
        let old = tool("1.0.0"), current = tool("1.1.0"), mine = tool("1.0.0", store: false), draft = tool("1.0.0", dev: true)
        manager.markUpdates(in: [old, current, mine, draft])
        XCTAssertEqual(old.availableUpdate?.detail, "Sample 1.0.0 → 1.1.0")
        XCTAssertEqual(old.availableUpdate?.links.first?.url.absoluteString, "https://github.com/someone/sample")
        XCTAssertNil(current.availableUpdate)
        XCTAssertNil(mine.availableUpdate, "A personal tool must never be replaced by a Store copy")
        XCTAssertNil(draft.availableUpdate)

        old.onInstallUpdate = { throw ShelfError("No connection") }
        await old.installUpdate()
        XCTAssertTrue(old.updateFailed)
        XCTAssertFalse(old.installingUpdate)
        XCTAssertNotNil(old.availableUpdate, "A failed update stays available to retry")

        old.onInstallUpdate = {}
        await old.installUpdate()
        XCTAssertNil(old.availableUpdate)
        XCTAssertFalse(old.updateFailed)
    }

    @MainActor
    func testFeedbackResultLinksToCreatedIssue() {
        func link(_ url: String?, browser: Bool = false) -> ShelfLink? {
            FeedbackSubmissionResult(openedInBrowser: browser, issueURL: url.flatMap(URL.init(string:))).issueLink
        }
        XCTAssertEqual(link("https://github.com/BenCathro/SlopShelf/issues/12")?.title, "View issue #12 on GitHub")
        XCTAssertNil(link(nil))
        XCTAssertNil(link("https://github.com/x/y/issues/new", browser: true), "Already open in the browser")
        XCTAssertNil(link("file:///etc/passwd"), "Only web links from the server are trusted")
    }

    @MainActor
    func testAppUpdaterStatusCanBeDismissed() {
        let updater = AppUpdater()
        updater.statusKind = .success
        updater.statusText = "You're on the latest version (1.0.0)."
        updater.clearStatus()
        XCTAssertEqual(updater.statusText, "")
        XCTAssertEqual(updater.statusKind, .info)
    }

    @MainActor
    func testDropInSettingsPersistencePermissionsAndEnvironment() throws {
        let uniqueID = "unit-test-settings-\(UUID().uuidString.prefix(8).lowercased())"
        let json = """
        {
          "id": "\(uniqueID)",
          "name": "Screenr Test",
          "version": "1.0.0",
          "tagline": "Island recorder test",
          "symbol": "record.circle",
          "accent": "purple",
          "kind": "web",
          "entrypoint": "index.html",
          "preferredHeight": 260,
          "settings": [
            { "id": "save_folder", "label": "Save Folder", "type": "folder", "defaultValue": "~/Movies" },
            { "id": "fps", "label": "Frame Rate", "type": "picker", "options": ["25 fps", "50 fps", "100 fps"], "defaultValue": "50 fps" },
            { "id": "match_hz", "label": "Match Display Hz", "type": "toggle", "defaultValue": "true" }
          ],
          "permissions": [
            { "kind": "screenRecording", "reason": "Captures your display." },
            { "kind": "microphone", "reason": "Records mic input.", "optional": true }
          ]
        }
        """
        let manifest = try JSONDecoder().decode(DropInManifest.self, from: Data(json.utf8))
        XCTAssertEqual(manifest.settings?.count, 3)
        XCTAssertEqual(manifest.permissions?.map(\.kind), [.screenRecording, .microphone])

        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(uniqueID, isDirectory: true)
        defer {
            let defaults = UserDefaults.standard
            defaults.removeObject(forKey: "tool.\(uniqueID).setting.save_folder")
            defaults.removeObject(forKey: "tool.\(uniqueID).setting.fps")
            defaults.removeObject(forKey: "tool.\(uniqueID).setting.match_hz")
            defaults.removeObject(forKey: "tool.\(uniqueID).setting.selected_mic")
            defaults.removeObject(forKey: "tool.\(uniqueID).setting.__extraKeys")
        }

        let tool = DropInTool(definition: manifest, folderURL: tmp)
        XCTAssertEqual(tool.settingValues["fps"], "50 fps")
        XCTAssertEqual(tool.settingValues["match_hz"], "true")
        XCTAssertEqual(tool.permissionRequirements.map(\.kind), [.screenRecording, .microphone])
        XCTAssertTrue(tool.permissionRequirements[1].optional)

        tool.setSetting("fps", value: "100 fps")
        tool.setSetting("selected_mic", value: "Shure MV7")

        // New instance for same tool ID should reload persisted settings (both declared and extra keys)
        let reloaded = DropInTool(definition: manifest, folderURL: tmp)
        XCTAssertEqual(reloaded.settingValues["fps"], "100 fps")
        XCTAssertEqual(reloaded.settingValues["selected_mic"], "Shure MV7")

        let env = reloaded.toolEnvironment()
        XCTAssertEqual(env["SLOP_SETTING_FPS"], "100 fps")
        XCTAssertEqual(env["SLOP_SETTING_SELECTED_MIC"], "Shure MV7")
        XCTAssertEqual(env["SLOP_TOOL_DIR"], tmp.path)
        XCTAssertTrue((env["SLOP_SETTINGS_JSON"] ?? "").contains("100 fps"))
    }

    @MainActor
    func testDropInToolResolveExecutablePreventsPathTraversal() throws {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("slop-exec-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmp) }

        let helperPy = tmp.appendingPathComponent("helper.py")
        try "print('ok')\n".write(to: helperPy, atomically: true, encoding: .utf8)

        let manifest = DropInManifest(
            id: "exec-test",
            name: "Exec Test",
            version: "1.0.0",
            tagline: "Test",
            symbol: "hammer",
            kind: "web",
            entrypoint: "index.html"
        )
        let tool = DropInTool(definition: manifest, folderURL: tmp)

        let resolved = try tool.resolveToolExecutable(relativePath: "helper.py")
        XCTAssertEqual(resolved.executable.path, "/usr/bin/env")
        XCTAssertEqual(resolved.prefixArgs, ["python3", helperPy.standardizedFileURL.path])

        XCTAssertThrowsError(try tool.resolveToolExecutable(relativePath: "../outside.sh"))
        XCTAssertThrowsError(try tool.resolveToolExecutable(relativePath: "/bin/ls"))
        XCTAssertThrowsError(try tool.resolveToolExecutable(relativePath: "~/secret.sh"))
        XCTAssertThrowsError(try tool.resolveToolExecutable(relativePath: "missing.py"))
    }

    func testSlopperBriefPassesIslandArchitectureSettingsAndDesignSystem() {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("slop-brief-arch-test")
        let brief = SlopperEngine.buildBriefMarkdown(
            folderURL: tmp,
            slug: "screenr",
            roughIdea: "Custom screen recorder",
            catalog: [],
            isEdit: false,
            isStoreUpdate: false,
            existingManifest: nil,
            issue: nil
        )
        XCTAssertTrue(brief.contains("NEVER Spawn a Separate App Window"))
        XCTAssertTrue(brief.contains("Main Island Face vs. Settings Page"))
        XCTAssertTrue(brief.contains("\"settings\""))
        XCTAssertTrue(brief.contains("Slop Shelf Visual Design System"))
        XCTAssertTrue(brief.contains("window.slopShelf.run"))
        XCTAssertTrue(brief.contains("window.slopShelf.spawn"))
        XCTAssertTrue(brief.contains("window.slopShelf.setBadge"))
        XCTAssertTrue(brief.contains("SLOP_SETTING_"))
        XCTAssertTrue(brief.contains("screenRecording"))
        XCTAssertTrue(brief.contains("500 KB"))

        let prompt = SlopperEngine.handoffPrompt(
            folderURL: tmp,
            roughIdea: "Custom screen recorder",
            isEdit: false,
            isStoreUpdate: false
        )
        XCTAssertTrue(prompt.contains("Island-Only UI"))
        XCTAssertTrue(prompt.contains("Settings page"))

        let fix = SlopperEngine.fixPrompt(
            folderURL: tmp,
            toolName: "Screenr",
            problemDescription: "Opened in separate window",
            isStoreUpdate: false
        )
        XCTAssertTrue(fix.contains("460px island"))
        XCTAssertTrue(fix.contains("Settings page"))
    }

    @MainActor
    func testBridgeV2RecordingBadgePriorityAndBriefDocs() throws {
        // Recording badge has highest priority so opening the shelf jumps straight to the recorder over Sloppr's .ready badge
        XCTAssertGreaterThan(ShelfBadge.recording("REC 00:05").priority, ShelfBadge.failed.priority)
        XCTAssertGreaterThan(ShelfBadge.recording("REC 00:05").priority, ShelfBadge.progress(0.5).priority)
        XCTAssertGreaterThan(ShelfBadge.recording("REC 00:05").priority, ShelfBadge.ready.priority)
        XCTAssertGreaterThan(ShelfBadge.recording("REC 00:05").priority, ShelfBadge.done.priority)
        XCTAssertGreaterThan(ShelfBadge.recording("REC 00:05").priority, ShelfBadge.live("Live").priority)

        let slopper = SlopperTool()
        let dropZone = DropZoneTool()
        let model = ShelfModel()
        let host = DummyHost()
        model.setTools([slopper, dropZone], host: host)
        model.setEnabled(slopper.id, enabled: true)
        model.setEnabled(dropZone.id, enabled: true)
        slopper.badge = .ready
        dropZone.badge = .recording("REC 00:12")
        model.recomputeBadge()
        XCTAssertEqual(model.activeBadgeToolID, dropZone.id)
        XCTAssertEqual(model.activeBadge, ShelfBadge.recording("REC 00:12"))

        // Brief documents Native Bridge v2 APIs
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("bridge-v2-\(UUID().uuidString)")
        let brief = SlopperEngine.buildBriefMarkdown(
            folderURL: tmp,
            slug: "screenr",
            roughIdea: "Bridge v2 check",
            catalog: [],
            isEdit: false,
            isStoreUpdate: false,
            existingManifest: nil,
            issue: nil
        )
        XCTAssertTrue(brief.contains("type: 'recording'"))
        XCTAssertTrue(brief.contains("window.slopShelf.sendToDroppr"))
        XCTAssertTrue(brief.contains("window.slopShelf.setMenuBarTitle"))
        XCTAssertTrue(brief.contains("window.slopShelf.closeShelf"))
        XCTAssertTrue(brief.contains("window.slopShelf.copyFiles"))
        XCTAssertTrue(brief.contains("window.slopShelf.shareFile"))
        XCTAssertTrue(brief.contains("slopshelf:lifecycle"))
    }

    @MainActor
    func testAgentInspectionIsEphemeralAndFiresCallback() {
        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: "shelf.agentInspection")

        let model = ShelfModel()
        XCTAssertFalse(model.agentInspection)

        var changes: [Bool] = []
        model.onAgentInspectionChanged = { changes.append(model.agentInspection) }

        model.agentInspection = true
        XCTAssertEqual(changes, [true])
        XCTAssertNil(defaults.object(forKey: "shelf.agentInspection"))
        // Fresh instance must never inherit inspection mode from UserDefaults
        XCTAssertFalse(ShelfModel().agentInspection)

        // Setting the same value is a no-op
        model.agentInspection = true
        XCTAssertEqual(changes, [true])

        model.agentInspection = false
        XCTAssertEqual(changes, [true, false])
    }

    @MainActor
    func testShouldStartAgentInspectionParsesFlagAndEnv() {
        XCTAssertFalse(ShelfModel.shouldStartAgentInspection(arguments: ["SlopShelf"], environment: [:]))
        XCTAssertTrue(ShelfModel.shouldStartAgentInspection(arguments: ["SlopShelf", "--agent-inspect"], environment: [:]))
        XCTAssertTrue(ShelfModel.shouldStartAgentInspection(arguments: ["SlopShelf"], environment: ["SLOPSHELF_AGENT_INSPECT": "1"]))
        XCTAssertTrue(ShelfModel.shouldStartAgentInspection(arguments: ["SlopShelf"], environment: ["SLOPSHELF_AGENT_INSPECT": "true"]))
        XCTAssertFalse(ShelfModel.shouldStartAgentInspection(arguments: ["SlopShelf"], environment: ["SLOPSHELF_AGENT_INSPECT": "0"]))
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
    func showFeedback(prefillTitle: String?, prefillDetails: String?, toolID: String?) {}
    func reloadDropInTools() {}
    func updateMenuBarSummary() {}
    func confirmModal(title: String, message: String, confirmTitle: String, cancelTitle: String) -> Bool { false }
    func alertModal(title: String, message: String) {}
}

// MARK: - Data Safety, Reload & Bridge Regressions

@MainActor
final class ShelfSafetyTests: XCTestCase {
    private let fm = FileManager.default
    private var root: URL!
    private var tools: URL { root.appendingPathComponent("Tools", isDirectory: true) }
    private var drafts: URL { root.appendingPathComponent("Drafts", isDirectory: true) }
    private var history: URL { root.appendingPathComponent("History", isDirectory: true) }
    private var bin: URL { root.appendingPathComponent("Bin", isDirectory: true) }

    override func setUp() async throws {
        root = fm.temporaryDirectory.appendingPathComponent("slop-safety-\(UUID().uuidString)", isDirectory: true)
        for dir in [tools, drafts, history, bin] {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
    }

    override func tearDown() async throws {
        try? fm.removeItem(at: root)
    }

    /// Stands in for the real Bin.
    private func moveToFakeBin(_ url: URL) throws {
        try fm.moveItem(at: url, to: bin.appendingPathComponent(url.lastPathComponent))
    }

    @discardableResult
    private func makeTool(_ id: String, folder: String? = nil, in parent: URL? = nil, page: String = "<p>hi</p>", kind: String = "web", entry: String = "index.html") throws -> URL {
        let dir = (parent ?? tools).appendingPathComponent(folder ?? id, isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        try #"{"id":"\#(id)","name":"T","version":"1.0.0","tagline":"t","symbol":"star","kind":"\#(kind)","entrypoint":"\#(entry)"}"#
            .write(to: dir.appendingPathComponent("tool.json"), atomically: true, encoding: .utf8)
        try write(page, to: dir.appendingPathComponent(entry))
        return dir
    }

    private func write(_ text: String, to url: URL) throws {
        try text.write(to: url, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    }

    /// A tool ID no earlier run has saved settings under; whatever this run saves is removed afterwards.
    private func uniqueID(_ name: String) -> String {
        let id = "\(name)-\(UUID().uuidString.lowercased())"
        addTeardownBlock {
            let defaults = UserDefaults.standard
            for key in defaults.dictionaryRepresentation().keys where key.hasPrefix("tool.\(id).") {
                defaults.removeObject(forKey: key)
            }
        }
        return id
    }

    private func read(_ url: URL) -> String? { try? String(contentsOf: url, encoding: .utf8) }

    private func waitUntil(_ seconds: Double = 5, _ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if condition() { return true }
            try? await Task.sleep(nanoseconds: 40_000_000)
        }
        return condition()
    }

    private func isAlive(_ pidFile: URL) -> Bool {
        guard let pid = read(pidFile).flatMap({ Int32($0.trimmingCharacters(in: .whitespacesAndNewlines)) }) else { return false }
        return kill(pid, 0) == 0
    }

    // MARK: Losing work

    func testUninstallAsksThenMovesTheRealFolderToTheBin() throws {
        // The folder's name differs from the tool's ID, as when someone renames it.
        let dir = try makeTool("mine", folder: "renamed-folder")
        let manager = DropInToolManager()
        let tool = try XCTUnwrap(manager.loadInstalledTools(root: tools).first)
        let host = FakeHost()
        tool.host = host

        host.confirmAnswer = false
        manager.confirmUninstall(tool)
        XCTAssertEqual(host.confirmations, 1)
        XCTAssertTrue(fm.fileExists(atPath: dir.path))

        XCTAssertThrowsError(try manager.uninstall(tool, moveToBin: { _ in throw ShelfError("no Bin") }))
        XCTAssertTrue(fm.fileExists(atPath: dir.path), "A failed Bin move must never fall back to deleting")

        try manager.uninstall(tool, moveToBin: moveToFakeBin)
        XCTAssertFalse(fm.fileExists(atPath: dir.path))
        XCTAssertEqual(read(bin.appendingPathComponent("renamed-folder/index.html")), "<p>hi</p>")
    }

    func testPublishingNeverSilentlyReplacesAnotherTool() throws {
        let existing = try makeTool("timer", page: "original")
        try write("notes", to: existing.appendingPathComponent("mine.txt"))
        let draft = try XCTUnwrap(SlopperEngine.loadDraft(at: makeTool("timer", folder: "new-idea", in: drafts, page: "new")))

        XCTAssertNotNil(SlopperEngine.toolReplaced(byPublishing: draft, toolsRoot: tools))
        XCTAssertThrowsError(try SlopperEngine.publishDraft(draft, toolsRoot: tools, historyRoot: history, moveToBin: moveToFakeBin))
        XCTAssertEqual(read(existing.appendingPathComponent("index.html")), "original")
        XCTAssertTrue(fm.fileExists(atPath: draft.folderURL.path))

        _ = try SlopperEngine.publishDraft(draft, replacingExisting: true, toolsRoot: tools, historyRoot: history, moveToBin: moveToFakeBin)
        DropInToolCreatorRegistry.removeAuthored("timer")
        XCTAssertEqual(read(existing.appendingPathComponent("index.html")), "new")
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: tools.path), ["timer"])
        XCTAssertEqual(read(bin.appendingPathComponent("timer (previous build)/mine.txt")), "notes")
        XCTAssertTrue(fm.fileExists(atPath: bin.appendingPathComponent("new-idea").path))
        let snapshot = try XCTUnwrap(DropInToolHistory.listSnapshots(toolID: "timer", baseRoot: history).first)
        XCTAssertEqual(read(snapshot.folderURL.appendingPathComponent("mine.txt")), "notes")
    }

    func testUnsafeToolIDsAreRejected() throws {
        for id in ["", " ", ".", "..", "../x", "a/b", "/tmp", ".hidden", "a\nb", "vidrippa", "dev.x"] {
            XCTAssertThrowsError(try DropInToolFiles.validateToolID(id), "'\(id)' must be rejected")
        }
        for id in ["screen-recorder", "My Tool", "a.b_c"] {
            XCTAssertNoThrow(try DropInToolFiles.validateToolID(id))
        }

        let keep = try makeTool("keep")
        let blank = try XCTUnwrap(SlopperEngine.loadDraft(at: makeTool("", folder: "blank", in: drafts)))
        XCTAssertThrowsError(try SlopperEngine.publishDraft(blank, replacingExisting: true, toolsRoot: tools, historyRoot: history, moveToBin: moveToFakeBin))
        XCTAssertTrue(fm.fileExists(atPath: keep.path))
    }

    func testRestoreSavesTheCurrentBuildAndKeepsGitHistory() throws {
        let dir = try makeTool("snap", page: "v1")
        let first = try DropInToolHistory.snapshot(toolID: "snap", sourceFolder: dir, baseRoot: history)
        // Fill the history so that saving the current build prunes the very snapshot being restored.
        for n in 2...5 {
            Thread.sleep(forTimeInterval: 0.003)
            try write("v\(n)", to: dir.appendingPathComponent("index.html"))
            try DropInToolHistory.snapshot(toolID: "snap", sourceFolder: dir, baseRoot: history)
        }
        try write("latest", to: dir.appendingPathComponent("index.html"))
        try fm.createDirectory(at: dir.appendingPathComponent(".git"), withIntermediateDirectories: true)
        try write("ref", to: dir.appendingPathComponent(".git/HEAD"))

        try DropInToolHistory.restore(snapshot: first, to: dir)
        XCTAssertEqual(read(dir.appendingPathComponent("index.html")), "v1")
        XCTAssertEqual(read(dir.appendingPathComponent(".git/HEAD")), "ref")

        let saved = try XCTUnwrap(DropInToolHistory.listSnapshots(toolID: "snap", baseRoot: history).first)
        XCTAssertEqual(saved.label, "Before restore")
        try DropInToolHistory.restore(snapshot: saved, to: dir)
        XCTAssertEqual(read(dir.appendingPathComponent("index.html")), "latest")
    }

    // MARK: Running work

    func testRefreshKeepsTrackOfRunningToolAndRemovalStopsIt() async throws {
        let pid = root.appendingPathComponent("pid")
        let dir = try makeTool("runner", page: "#!/bin/sh\necho $$ > '\(pid.path)'\nexec sleep 30\n", kind: "script", entry: "run.sh")
        let manager = DropInToolManager()
        let model = ShelfModel()
        let host = FakeHost()
        let tool = try XCTUnwrap(manager.loadInstalledTools(root: tools).first)
        model.setTools([tool], host: host)
        tool.executeScript()
        let started = await waitUntil { self.isAlive(pid) }
        XCTAssertTrue(started)

        // Even a half-saved tool.json must not drop a running tool.
        try write("{", to: dir.appendingPathComponent("tool.json"))
        let refreshed = manager.loadInstalledTools(existingTools: model.allTools, root: tools)
        XCTAssertTrue(refreshed.first === tool)
        model.setTools(refreshed, host: host)
        XCTAssertTrue(tool.hasActiveWork)
        XCTAssertTrue(isAlive(pid))

        model.setTools([], host: host)
        let stopped = await waitUntil { !self.isAlive(pid) }
        XCTAssertTrue(stopped, "Removing a tool must stop its process")
    }

    func testChangesDuringARunLoadOnceItFinishes() async throws {
        let dir = try makeTool("late", page: "#!/bin/sh\nsleep 1.5\n", kind: "script", entry: "run.sh")
        let manager = DropInToolManager()
        let tool = try XCTUnwrap(manager.loadInstalledTools(root: tools).first)
        let host = FakeHost()
        tool.host = host
        tool.executeScript()
        try write("#!/bin/sh\necho new\n", to: dir.appendingPathComponent("run.sh"))
        XCTAssertTrue(manager.loadInstalledTools(existingTools: [tool], root: tools).first === tool)
        XCTAssertEqual(host.reloads, 0)
        let reloaded = await waitUntil(8) { host.reloads == 1 }
        XCTAssertTrue(reloaded)
        XCTAssertFalse(tool.hasActiveWork)
    }

    func testCancelledRunCannotResetTheNextRun() async throws {
        try makeTool("again", page: "#!/bin/sh\nexec sleep 30\n", kind: "script", entry: "run.sh")
        let tool = try XCTUnwrap(DropInToolManager().loadInstalledTools(root: tools).first)
        tool.executeScript()
        try await Task.sleep(nanoseconds: 300_000_000)
        tool.cancelAllWork()
        XCTAssertEqual(tool.statusText, "Cancelled")
        tool.executeScript()
        try await Task.sleep(nanoseconds: 900_000_000)
        XCTAssertTrue(tool.running)
        XCTAssertEqual(tool.statusText, "Running…")
        tool.cancelAllWork()
    }

    // MARK: Web bridge

    /// Shows a web tool in an offscreen window, as the shelf would.
    private func show(_ tool: DropInTool) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 460, height: 300), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: tool.makeView())
        window.orderFrontRegardless()
        return window
    }

    func testBridgeWorksForTheToolPageOnly() async throws {
        let outside = root.appendingPathComponent("outside.html")
        try write("<script>try { webkit.messageHandlers.slopShelf.postMessage({action:'setMenuBarTitle', value:'outside'}) } catch (e) {}</script>", to: outside)
        try makeTool(uniqueID("bridge"), page: """
        <iframe srcdoc="<script>webkit.messageHandlers.slopShelf.postMessage({action:'setMenuBarTitle', value:'frame'})</script>"></iframe>
        <script>
        slopShelf.confirm({ title: 'ok?' }).then((yes) => {
            slopShelf.setSetting('answer', yes);
            setTimeout(() => { location.href = '\(outside.absoluteString)'; }, 300);
            setTimeout(() => { slopShelf.setSetting('stillHere', 'yes'); }, 900);
        });
        </script>
        """)
        let tool = try XCTUnwrap(DropInToolManager().loadInstalledTools(root: tools).first)
        let host = FakeHost()
        host.confirmAnswer = true
        tool.host = host
        let window = show(tool)
        defer { window.orderOut(nil) }

        let finished = await waitUntil(10) { tool.settingValues["stillHere"] == "yes" }
        XCTAssertTrue(finished, "The page must survive an attempt to navigate it elsewhere")
        XCTAssertEqual(tool.settingValues["answer"], "true")
        XCTAssertEqual(host.confirmations, 1)
        XCTAssertNil(tool.menuBarTitle, "Frames and other pages must not reach the bridge")
    }

    func testBridgeOriginAndFolderChecks() {
        XCTAssertTrue(DropInTool.acceptsBridgeMessage(isMainFrame: true, scheme: "file"))
        XCTAssertFalse(DropInTool.acceptsBridgeMessage(isMainFrame: false, scheme: "file"))
        XCTAssertFalse(DropInTool.acceptsBridgeMessage(isMainFrame: true, scheme: "https"))
        let folder = tools.appendingPathComponent("a")
        XCTAssertTrue(DropInTool.isToolPage(folder.appendingPathComponent("pages/two.html"), in: folder))
        XCTAssertFalse(DropInTool.isToolPage(tools.appendingPathComponent("ab/index.html"), in: folder))
        XCTAssertFalse(DropInTool.isToolPage(folder.appendingPathComponent("../b/index.html"), in: folder))
        XCTAssertFalse(DropInTool.isToolPage(URL(string: "https://example.com")!, in: folder))
    }

    func testRunHelperIsTrackedAndCancellable() async throws {
        let pid = root.appendingPathComponent("pid")
        let dir = try makeTool(uniqueID("helper"), page: "<script>slopShelf.run('go.sh').catch(() => slopShelf.setSetting('cancelled', 'yes'))</script>")
        try write("#!/bin/sh\necho $$ > '\(pid.path)'\nexec sleep 30\n", to: dir.appendingPathComponent("go.sh"))
        let tool = try XCTUnwrap(DropInToolManager().loadInstalledTools(root: tools).first)
        let window = show(tool)
        defer { window.orderOut(nil) }

        let started = await waitUntil(10) { self.isAlive(pid) }
        XCTAssertTrue(started)
        XCTAssertTrue(tool.hasActiveWork)
        tool.cancelAllWork()
        XCTAssertFalse(tool.hasActiveWork)
        let stopped = await waitUntil { !self.isAlive(pid) && tool.settingValues["cancelled"] == "yes" }
        XCTAssertTrue(stopped)
    }

    // MARK: Updater, Playr & displays

    func testUpdateSwapKeepsTheOldAppWhenItFails() async throws {
        func swap(newAppExists: Bool, readOnly: Bool) async throws -> (app: String?, hidden: [String]) {
            let base = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
            let apps = base.appendingPathComponent("Apps", isDirectory: true)
            let unpack = base.appendingPathComponent("unpack", isDirectory: true)
            let app = apps.appendingPathComponent("My App.app", isDirectory: true)
            let new = unpack.appendingPathComponent("New.app", isDirectory: true)
            for dir in [app, unpack] { try fm.createDirectory(at: dir, withIntermediateDirectories: true) }
            try write("old", to: app.appendingPathComponent("v"))
            if newAppExists {
                try fm.createDirectory(at: new, withIntermediateDirectories: true)
                try write("new", to: new.appendingPathComponent("v"))
            }
            let script = base.appendingPathComponent("swap.sh")
            try write(AppUpdater.relaunchScript, to: script)
            if readOnly { try fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: apps.path) }
            defer { try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: apps.path) }
            _ = try? await ProcessRunner.run(
                URL(fileURLWithPath: "/bin/sh"),
                [script.path, app.path, new.path, unpack.path, "99999999", "/usr/bin/true"]
            )
            return (read(app.appendingPathComponent("v")), try fm.contentsOfDirectory(atPath: apps.path))
        }
        let success = try await swap(newAppExists: true, readOnly: false)
        XCTAssertEqual(success.app, "new")
        XCTAssertEqual(success.hidden, ["My App.app"])
        let failed = try await swap(newAppExists: false, readOnly: false)
        XCTAssertEqual(failed.app, "old")
        XCTAssertEqual(failed.hidden, ["My App.app"])
        let blocked = try await swap(newAppExists: true, readOnly: true)
        XCTAssertEqual(blocked.app, "old")
    }

    func testPlayrSignOutOnlyMatchesYouTubeAndGoogle() {
        for name in ["youtube.com", "music.youtube.com", "google.com", "accounts.google.co.uk", "ytimg.com"] {
            XCTAssertTrue(YTMusicWebEngine.isYouTubeOrGoogleData(name), name)
        }
        for name in ["", "localhost", "Local documents on your computer", "example.com", "notyoutube.com", "googleish.com"] {
            XCTAssertFalse(YTMusicWebEngine.isYouTubeOrGoogleData(name), name)
        }
    }

    func testOpeningAnotherDisplayStillFinishesTheFirstClose() async throws {
        let screen = try XCTUnwrap(NSScreen.main ?? NSScreen.screens.first)
        let controller = NotchController(
            model: ShelfModel(),
            panelContent: { _, _, _ in AnyView(EmptyView()) },
            nudgeContent: { _, _, _, _, _, _, _ in AnyView(EmptyView()) }
        )
        let first = NotchPanel(screen: screen), second = NotchPanel(screen: screen)
        defer { [first, second].forEach { $0.orderOut(nil) } }
        controller.open(on: first, byHand: false, notify: false)
        controller.close()
        controller.open(on: second, byHand: false, notify: false)
        XCTAssertTrue(first.state.showContent)
        let closed = await waitUntil(2) { !first.state.showContent }
        XCTAssertTrue(closed)
        XCTAssertTrue(second.state.showContent)

        // Reopening the same panel mid-close must still cancel its own clean-up.
        controller.close()
        controller.open(on: second, byHand: false, notify: false)
        try await Task.sleep(nanoseconds: 700_000_000)
        XCTAssertTrue(second.state.showContent)
        controller.closeNow()
    }
}

@MainActor
private final class FakeHost: ShelfHostContext {
    var confirmAnswer = false
    var confirmations = 0
    var reloads = 0
    var isShelfOpen: Bool { false }
    var activePanelWindow: NSWindow? { nil }
    var activeHostScreen: NSScreen? { nil }
    var soundEnabled: Bool { false }
    func setHold(_ held: Bool) {}
    func releaseHold(for seconds: Double) {}
    func closeShelfNow() {}
    func openTool(id: String, byHand: Bool) {}
    func notifyClosedShelf(toolID: String, badge: ShelfBadge, message: String) {}
    func showFeedback(prefillTitle: String?, prefillDetails: String?, toolID: String?) {}
    func reloadDropInTools() { reloads += 1 }
    func updateMenuBarSummary() {}
    func confirmModal(title: String, message: String, confirmTitle: String, cancelTitle: String) -> Bool {
        XCTFail("This would close the shelf")
        return false
    }
    func confirmModalKeepingShelfOpen(title: String, message: String, confirmTitle: String, cancelTitle: String) -> Bool {
        confirmations += 1
        return confirmAnswer
    }
    func alertModal(title: String, message: String) {}
}
