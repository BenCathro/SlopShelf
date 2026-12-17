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

        // YouTube Music URL → Playr (YT) (.exact beats VidRippa's .fallback)
        let ytmURL = URL(string: "https://music.youtube.com/watch?v=abc123")!
        let ytmRoute = model.bestTool(for: .webURL(ytmURL))
        XCTAssertEqual(ytmRoute?.tool.id, "ytmusic")
        XCTAssertEqual(ytmRoute?.tool.manifest.name, "Playr (YT)")
        XCTAssertEqual(ytmRoute?.match, .exact(label: "Play in Playr (YT)"))

        // Generic video URL → VidRippa (.fallback)
        let vimeoURL = URL(string: "https://vimeo.com/123456")!
        let vimeoRoute = model.bestTool(for: .webURL(vimeoURL))
        XCTAssertEqual(vimeoRoute?.tool.id, "vidrippa")
        XCTAssertEqual(vimeoRoute?.match, .fallback(label: "Drop video link for VidRippr"))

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

        // Second load with unchanged tool.json reuses instance and bumps reloadToken for live WebView hot-reload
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

    func testSlopperBriefAndHandoffInformAgentOfTestInShelfWorkflow() {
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
        XCTAssertTrue(brief.contains("Test in shelf"))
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
        XCTAssertTrue(prompt.contains("Test in shelf"))
        XCTAssertTrue(prompt.contains("ready_to_test"))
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

        // Opening clears completed-build .done badge (while allowing any live on-disk draft badge to remain accurate)
        tool.badge = .done
        tool.opened(byHand: true)
        XCTAssertNotEqual(tool.badge, .done)
        if tool.model.drafts.isEmpty {
            XCTAssertNil(tool.badge)
        }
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

    @MainActor
    func testAppUpdaterStatusAndAvailableUpdateCanBeDismissed() {
        let updater = AppUpdater()
        updater.statusKind = .success
        updater.statusText = "You're on the latest version (1.0.0)."
        updater.clearStatus()
        XCTAssertEqual(updater.statusText, "")
        XCTAssertEqual(updater.statusKind, .info)

        updater.availableUpdate = AppReleaseInfo(
            version: "2.0.0",
            notes: "Release notes",
            zipURL: URL(string: "https://example.com/app.zip")!,
            htmlURL: URL(string: "https://example.com/releases")!
        )
        updater.statusKind = .info
        updater.statusText = "Slop Shelf 2.0.0 is available."
        updater.dismissAvailableUpdate()
        XCTAssertNil(updater.availableUpdate)
        XCTAssertEqual(updater.statusText, "")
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
