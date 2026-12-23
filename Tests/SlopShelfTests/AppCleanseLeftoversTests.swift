import XCTest
@testable import AppCleanseTool
@testable import ShelfCore

/// Deletr: background programs, startup files by what they launch, Terminal shortcuts and hidden home folders.
final class AppCleanseLeftoversTests: XCTestCase {
    private let fm = FileManager.default
    private var root: URL!
    private var home: URL { root.appendingPathComponent("Home") }
    private var apps: URL { root.appendingPathComponent("Applications") }
    private var bin: URL { root.appendingPathComponent("Bin") }
    private var children: [Process] = []

    override func setUpWithError() throws {
        root = fm.temporaryDirectory.appendingPathComponent("deletr-leftovers-\(UUID().uuidString)")
        for dir in [home, apps, bin] { try fm.createDirectory(at: dir, withIntermediateDirectories: true) }
    }

    override func tearDownWithError() throws {
        for p in children where p.isRunning { kill(p.processIdentifier, SIGKILL) }
        try fm.removeItem(at: root)
    }

    private func makeApp(_ name: String, _ bundleID: String) throws -> URL {
        let app = apps.appendingPathComponent("\(name).app")
        try write("", to: app.appendingPathComponent("Contents/Resources/bin/tool"))
        try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": bundleID, "CFBundleName": name], format: .xml, options: 0)
            .write(to: app.appendingPathComponent("Contents/Info.plist"))
        return app
    }

    private func write(_ text: String, to url: URL) throws {
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    private func link(_ path: String, to target: String) throws {
        let url = home.appendingPathComponent(path)
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.createSymbolicLink(atPath: url.path, withDestinationPath: target)
    }

    private func startupFile(_ name: String, _ args: [String]) throws {
        let url = home.appendingPathComponent("Library/LaunchAgents/\(name)")
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: ["Label": name, "ProgramArguments": args], format: .xml, options: 0).write(to: url)
    }

    private func scan(_ app: URL) async -> AppScanResult {
        await AppCleanseEngine.scan(appURL: app, roots: .init(
            homeDirectory: home, systemLibrary: root.appendingPathComponent("SysLib"), applicationsDirs: [apps], darwinUserCacheDir: nil
        ))
    }

    private func names(_ items: [AppArtifact]) -> Set<String> { Set(items.map(\.url.lastPathComponent)) }

    /// Starts a real program from inside `folder`, under a name unlike the app's.
    private func startDaemon(in folder: URL, script: String) throws -> Process {
        let exe = folder.appendingPathComponent("odd-helper")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try fm.copyItem(at: URL(fileURLWithPath: "/bin/bash"), to: exe)
        // macOS kills copies of its own programs unless they're signed afresh
        let sign = Process()
        sign.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        sign.arguments = ["--force", "--sign", "-", exe.path]
        sign.standardError = FileHandle.nullDevice
        try sign.run()
        sign.waitUntilExit()
        let ready = root.appendingPathComponent("ready-\(UUID().uuidString)")
        let p = Process()
        p.executableURL = exe
        p.arguments = ["-c", script + "; : > '\(ready.path)'; while read -r _; do :; done"]
        // Waits on an open pipe: a loop of `sleep` would briefly show up as a second copy
        p.standardInput = Pipe()
        p.standardOutput = FileHandle.nullDevice
        try p.run()
        children.append(p)
        let deadline = Date().addingTimeInterval(5)
        while !fm.fileExists(atPath: ready.path), Date() < deadline { usleep(20_000) }
        XCTAssertTrue(fm.fileExists(atPath: ready.path), "The test daemon never started")
        return p
    }

    // MARK: Background programs

    func testAppCleanseFindsAndStopsBackgroundPrograms() async throws {
        let app = try makeApp("Acme", "com.acme.app")
        let other = try makeApp("Acme2", "com.other.app")
        let polite = try startDaemon(in: app.appendingPathComponent("Contents/Helpers"), script: "true")
        let stubborn = try startDaemon(in: app.appendingPathComponent("Contents/MacOS"), script: "trap '' TERM")
        let bystander = try startDaemon(in: other.appendingPathComponent("Contents/MacOS"), script: "true")

        let res = await scan(app)
        XCTAssertEqual(Set(res.processes.map(\.pid)), [polite.processIdentifier, stubborn.processIdentifier])
        XCTAssertEqual(Set(res.processes.map(\.name)), ["odd-helper"])

        let binDir = bin
        let report = await AppCleanseEngine.remove(
            items: res.artifacts, bundleID: "", permanentDeletionConsent: [],
            moveToBin: { url in
                XCTAssertTrue(AppProcessFinder.running(inside: [url]).isEmpty, "Must be stopped before it's moved")
                let dest = binDir.appendingPathComponent(url.lastPathComponent)
                try FileManager.default.moveItem(at: url, to: dest)
                return dest
            },
            runAdminScript: { _ in }
        )
        XCTAssertTrue(report.failedItems.isEmpty)
        XCTAssertNil(report.stillRunningText)
        polite.waitUntilExit()
        stubborn.waitUntilExit()
        XCTAssertTrue(bystander.isRunning, "Another app's program must be left alone")
    }

    func testAppCleanseLeavesProgramsOfUnselectedItemsRunning() async throws {
        let app = try makeApp("Acme", "com.acme.app")
        let daemon = try startDaemon(in: app.appendingPathComponent("Contents/MacOS"), script: "true")
        let items = [
            AppArtifact(url: app, category: .appBundle, sizeBytes: 1, requiresAdmin: false, selected: false),
            AppArtifact(url: apps.appendingPathComponent("gone"), category: .userData, sizeBytes: 1, requiresAdmin: false),
        ]
        _ = await AppCleanseEngine.remove(items: items, bundleID: "", permanentDeletionConsent: [], moveToBin: { _ in nil }, runAdminScript: { _ in })
        XCTAssertTrue(daemon.isRunning)

        // Nor when the only item it belongs to can't be removed without consent
        let admin = AppArtifact(url: app, category: .appBundle, sizeBytes: 1, requiresAdmin: true)
        _ = await AppCleanseEngine.remove(items: [admin], bundleID: "", permanentDeletionConsent: [], moveToBin: { _ in nil }, runAdminScript: { _ in })
        XCTAssertTrue(daemon.isRunning)
    }

    /// The shelf and its tools are separate programs in one app. Deletr must never stop them.
    func testAppCleanseNeverStopsItsOwnApp() async throws {
        let app = try makeApp("Acme", "com.acme.app")
        _ = try startDaemon(in: app.appendingPathComponent("Contents/MacOS"), script: "true")
        XCTAssertEqual(AppProcessFinder.running(inside: [app]).count, 1)
        XCTAssertTrue(AppProcessFinder.running(inside: [app], ownApp: app).isEmpty)
    }

    /// Stopping Deletr part-way must not force anything to quit, or go on to move files.
    func testAppCleanseForcesNothingOnceCancelled() async throws {
        let app = try makeApp("Acme", "com.acme.app")
        let stubborn = try startDaemon(in: app.appendingPathComponent("Contents/MacOS"), script: "trap '' TERM")
        let items = [AppArtifact(url: app, category: .appBundle, sizeBytes: 1, requiresAdmin: false)]
        let work = Task {
            await AppCleanseEngine.remove(items: items, bundleID: "", permanentDeletionConsent: [],
                                          moveToBin: { _ in XCTFail("Must not move anything"); return nil }, runAdminScript: { _ in })
        }
        try await Task.sleep(nanoseconds: 1_200_000_000)
        let start = Date()
        work.cancel()
        let report = await work.value
        XCTAssertLessThan(Date().timeIntervalSince(start), 1)
        XCTAssertEqual(report.removedCount, 0)
        XCTAssertTrue(stubborn.isRunning)
    }

    // MARK: Startup files

    func testAppCleanseMatchesStartupFilesByWhatTheyLaunch() async throws {
        let app = try makeApp("Acme", "com.acme.app")
        _ = try makeApp("Acme.app2", "com.other.app")
        let tool = app.path + "/Contents/Resources/bin/tool"
        try link(".local/bin/acme-cli", to: tool)
        try startupFile("org.odd.name.plist", [tool, "--daemon"])
        try startupFile("org.via.link.plist", [home.appendingPathComponent(".local/bin/acme-cli").path])
        try startupFile("my.backup.plist", ["/usr/bin/rsync", app.path + "/", "/tmp/x"])
        try startupFile("neighbour.plist", ["/bin/echo", app.path + "2/Contents"])
        try startupFile("com.apple.thing.plist", [tool])

        let res = await scan(app)
        XCTAssertEqual(names(res.directArtifacts), ["Acme.app", "acme-cli", "org.odd.name.plist", "org.via.link.plist"])
        XCTAssertEqual(names(res.relatedArtifacts), ["my.backup.plist"])
        XCTAssertEqual(res.relatedArtifacts.map(\.selected), [false])
    }

    // MARK: Terminal shortcuts

    func testAppCleanseFindsTerminalShortcutsEvenWhenBroken() async throws {
        let app = try makeApp("Acme", "com.acme.app")
        try link(".local/bin/works", to: app.path + "/Contents/Resources/bin/tool")
        try link(".local/bin/broken", to: app.path + "/Contents/gone")
        try link(".local/bin/chained", to: "broken")
        try link(".local/bin/unrelated", to: "/bin/ls")
        try write("", to: home.appendingPathComponent(".local/bin/acme-file"))

        let res = await scan(app)
        XCTAssertEqual(names(res.directArtifacts), ["Acme.app", "works", "broken", "chained"])
        XCTAssertFalse(res.artifacts.contains(where: \.deletesPermanently), "A broken link can still go to the Bin")
    }

    // MARK: Hidden folders

    func testAppCleanseSuggestsHiddenFoldersWithWarnings() async throws {
        let app = try makeApp("Acme Tool", "com.acme.tool")
        _ = try makeApp("AcmeTool Pro", "com.acme.pro")
        try write("gitdir: /gone", to: home.appendingPathComponent(".acme-tool/worktrees/a/b/.git"))
        try write("x", to: home.appendingPathComponent(".acmetool/daemon-keypair.json"))
        try write("x", to: home.appendingPathComponent(".cache/acme tool/blob"))
        try write("x", to: home.appendingPathComponent(".acmetool-pro/x"))
        try write("x", to: home.appendingPathComponent("acmetool/visible"))

        let res = await scan(app)
        XCTAssertEqual(names(res.relatedArtifacts), [".acme-tool", ".acmetool", "acme tool"])
        XCTAssertFalse(res.relatedArtifacts.contains(where: \.selected))
        func warning(_ name: String) -> String? { res.artifacts.first { $0.url.lastPathComponent == name }?.warning }
        XCTAssertEqual(warning(".acme-tool"), "Contains code projects. Check for unsaved work first.")
        XCTAssertEqual(warning(".acmetool"), "Contains sign-in details or keys.")
        XCTAssertNil(warning("acme tool"))
    }

    func testAppCleanseNeverSuggestsSharedHiddenFolders() async throws {
        for (name, id) in [("SSH", "com.x.ssh"), ("Config", "com.x.config"), ("Git", "com.x.git")] {
            let app = try makeApp(name, id)
            try write("x", to: home.appendingPathComponent(".\(name.lowercased())/id_rsa"))
            let res = await scan(app)
            XCTAssertEqual(names(res.artifacts), ["\(name).app"])
        }
    }

    @MainActor
    func testAppCleanseBulkSelectSkipsItemsWithWarnings() {
        let model = AppCleanseModel()
        func art(_ name: String, warning: String? = nil) -> AppArtifact {
            AppArtifact(url: URL(fileURLWithPath: "/tmp/\(name)"), category: .userData, sizeBytes: 1, requiresAdmin: false, confidence: .related, warning: warning)
        }
        model.artifacts = [art("plain"), art("work", warning: "Contains code projects.")]
        model.setRelatedSelected(true)
        XCTAssertEqual(model.artifacts.map(\.selected), [true, false])
        XCTAssertTrue(model.allRelatedSelected)
        model.toggle(model.artifacts[1].id)
        model.setRelatedSelected(false)
        XCTAssertEqual(model.selectedCount, 0)
        model.toggleMainSelection()
        XCTAssertEqual(model.artifacts.map(\.selected), [true, false])

        model.artifacts = [art("work", warning: "Contains code projects.")]
        model.toggleMainSelection()
        XCTAssertEqual(model.selectedCount, 0)
    }
}
