import AppKit
import AVFoundation
import CoreGraphics
import Darwin
import Foundation
import ServiceManagement

/// macOS Privacy & Security permissions used by Slop Shelf tools.
/// macOS TCC grants all permissions to the signed `Slop Shelf.app` bundle rather than individual tools.
public enum ShelfPermissionKind: String, CaseIterable, Identifiable, Codable, Sendable {
    case fullDiskAccess
    case appManagement
    case filesAndFolders
    case automation
    case screenRecording
    case microphone

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .fullDiskAccess: return "Full Disk Access"
        case .appManagement: return "App Management"
        case .filesAndFolders: return "Files & Folders"
        case .automation: return "Automation"
        case .screenRecording: return "Screen Recording"
        case .microphone: return "Microphone"
        }
    }

    public var symbol: String {
        switch self {
        case .fullDiskAccess: return "lock.shield"
        case .appManagement: return "app.badge.checkmark"
        case .filesAndFolders: return "folder.badge.person.crop"
        case .automation: return "gearshape.2"
        case .screenRecording: return "rectangle.dashed.badge.record"
        case .microphone: return "mic.fill"
        }
    }

    public var settingsURL: URL {
        let raw: String
        switch self {
        case .fullDiskAccess:
            raw = "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles"
        case .appManagement:
            raw = "x-apple.systempreferences:com.apple.preference.security?Privacy_AppBundles"
        case .filesAndFolders:
            raw = "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders"
        case .automation:
            raw = "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation"
        case .screenRecording:
            raw = "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"
        case .microphone:
            raw = "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone"
        }
        return URL(string: raw)!
    }

    /// True when macOS allows silent live probing without popping a system dialog.
    public var supportsLiveProbe: Bool {
        switch self {
        case .fullDiskAccess, .screenRecording, .microphone:
            return true
        case .appManagement, .filesAndFolders, .automation:
            return false
        }
    }

    /// Plain-English overview explaining why Slop Shelf generally requests this permission.
    public var generalExplanation: String {
        switch self {
        case .fullDiskAccess:
            return "\(ShelfConfig.appName) uses Full Disk Access so tools can inspect protected Library folders and read/restore items in your Bin. Check the tool list below for exact per-tool details."
        case .appManagement:
            return "\(ShelfConfig.appName) uses App Management so tools can remove or restore .app bundles inside /Applications. Check the tool list below for exact per-tool details."
        case .filesAndFolders:
            return "Files & Folders is a child permission of Full Disk Access. It lets \(ShelfConfig.appName) read and save files inside protected folders like Desktop, Documents, and Downloads. Check the tool list below for exact per-tool details."
        case .automation:
            return "\(ShelfConfig.appName) uses Automation so tools can coordinate with other installed apps via macOS Apple Events. Check the tool list below for exact per-tool details."
        case .screenRecording:
            return "\(ShelfConfig.appName) uses Screen Recording so screen capture and system-audio tools can record displays, windows, or regions. Check the tool list below for exact per-tool details."
        case .microphone:
            return "\(ShelfConfig.appName) uses Microphone access so audio and recording tools can capture voice input and monitor live mic levels. Check the tool list below for exact per-tool details."
        }
    }

    /// Clear instruction reminding the user to approve Slop Shelf (not the individual tool) in System Settings.
    public func enableGuidance(forTool toolName: String? = nil) -> String {
        let app = ShelfConfig.appName
        let toolSuffix = toolName.map { " rather than \($0)" } ?? " rather than individual tools"
        switch self {
        case .fullDiskAccess:
            return "In System Settings → Privacy & Security → Full Disk Access, turn on \"\(app)\" (macOS grants permissions to \(app) as a whole\(toolSuffix)). If it isn't listed yet, click + at the bottom and select SlopShelf.app."
        case .appManagement:
            return "In System Settings → Privacy & Security → App Management, turn on \"\(app)\" (macOS grants permissions to \(app) as a whole\(toolSuffix)). If it isn't listed yet, click + at the bottom and select SlopShelf.app (or drag SlopShelf.app into the list)."
        case .filesAndFolders:
            return "macOS only adds Desktop, Documents, and Downloads toggles to System Settings after \"\(app)\" requests access to them (or when Full Disk Access is enabled). Click Grant to trigger macOS's folder prompts, or open System Settings if you previously denied them."
        case .automation:
            return "In System Settings → Privacy & Security → Automation, expand \"\(app)\" and allow the target app (macOS grants permissions to \(app) as a whole\(toolSuffix))."
        case .screenRecording:
            return "In System Settings → Privacy & Security → Screen & System Audio Recording, turn on \"\(app)\" (macOS grants permissions to \(app) as a whole\(toolSuffix)). If it isn't listed yet, click + at the bottom and select SlopShelf.app. You may need to relaunch \(app) once enabled."
        case .microphone:
            return "In System Settings → Privacy & Security → Microphone, turn on \"\(app)\" (macOS grants permissions to \(app) as a whole\(toolSuffix))."
        }
    }
}

/// Declares a macOS permission used by a tool, with a clear reason and what still works without it.
public struct ShelfPermissionRequirement: Equatable, Hashable, Sendable {
    public let kind: ShelfPermissionKind
    public let reason: String
    public let withoutPermission: String
    public let optional: Bool

    public init(
        kind: ShelfPermissionKind,
        reason: String,
        withoutPermission: String = "",
        optional: Bool = false
    ) {
        self.kind = kind
        self.reason = reason
        self.withoutPermission = withoutPermission
        self.optional = optional
    }
}

/// Three clear authorization states for every macOS permission in Slop Shelf.
public enum ShelfPermissionStatus: String, Equatable, Sendable {
    case granted
    case notGranted
    case userRefused

    public var label: String {
        switch self {
        case .granted: return "Granted"
        case .notGranted: return "Not Granted"
        case .userRefused: return "User Refused"
        }
    }
}

/// Centralized permission probing, user decision persistence, and System Settings deep-linking.
public enum ShelfPermissions {

    private enum StoredDecision: String {
        case granted
        case refused
    }

    private static func decisionKey(for kind: ShelfPermissionKind) -> String {
        "shelf.permission.decision.\(kind.rawValue)"
    }

    private static func storedDecision(for kind: ShelfPermissionKind) -> StoredDecision? {
        guard let raw = UserDefaults.standard.string(forKey: decisionKey(for: kind)) else { return nil }
        return StoredDecision(rawValue: raw)
    }

    private static func setStoredDecision(_ decision: StoredDecision?, for kind: ShelfPermissionKind) {
        let key = decisionKey(for: kind)
        if let decision {
            UserDefaults.standard.set(decision.rawValue, forKey: key)
        } else {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    /// Silently resolves the current permission status (`Granted`, `Not Granted`, or `User Refused`)
    /// without ever triggering an unexpected macOS system popup.
    public static func status(for kind: ShelfPermissionKind) -> ShelfPermissionStatus {
        switch kind {
        case .fullDiskAccess:
            if hasFullDiskAccess() {
                return .granted
            }
            return storedDecision(for: .fullDiskAccess) == .refused ? .userRefused : .notGranted

        case .filesAndFolders:
            // On macOS, Full Disk Access automatically covers Desktop, Documents & Downloads.
            if hasFullDiskAccess() {
                return .granted
            }
            switch storedDecision(for: .filesAndFolders) {
            case .granted: return .granted
            case .refused: return .userRefused
            case nil: return .notGranted
            }

        case .appManagement, .automation:
            switch storedDecision(for: kind) {
            case .granted: return .granted
            case .refused: return .userRefused
            case nil: return .notGranted
            }

        case .screenRecording:
            if CGPreflightScreenCaptureAccess() {
                return .granted
            }
            return storedDecision(for: .screenRecording) == .refused ? .userRefused : .notGranted

        case .microphone:
            switch AVCaptureDevice.authorizationStatus(for: .audio) {
            case .authorized:
                return .granted
            case .denied, .restricted:
                return .userRefused
            case .notDetermined:
                return storedDecision(for: .microphone) == .refused ? .userRefused : .notGranted
            @unknown default:
                return .notGranted
            }
        }
    }

    /// Records that the user explicitly chose to refuse this permission.
    public static func markRefused(_ kind: ShelfPermissionKind) {
        setStoredDecision(.refused, for: kind)
    }

    /// Records that the permission was confirmed granted (either by user confirmation after System Settings
    /// or automatically when a gated action succeeds).
    public static func markGranted(_ kind: ShelfPermissionKind) {
        setStoredDecision(.granted, for: kind)
    }

    /// Resets a previously granted/refused state back to `.notGranted` (e.g. if macOS blocks an action later).
    public static func markNotGranted(_ kind: ShelfPermissionKind) {
        setStoredDecision(nil, for: kind)
    }

    /// Probes TCC-protected paths (`TCC.db` / `~/.Trash`) using POSIX calls that never show a system dialog.
    public static func hasFullDiskAccess() -> Bool {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let fileProbes = [
            home.appendingPathComponent("Library/Application Support/com.apple.TCC/TCC.db").path,
            "/Library/Application Support/com.apple.TCC/TCC.db"
        ]
        for path in fileProbes {
            let fd = open(path, O_RDONLY)
            if fd >= 0 {
                close(fd)
                return true
            }
            if errno == EPERM || errno == EACCES {
                return false
            }
        }
        let trashPath = home.appendingPathComponent(".Trash").path
        if let dir = opendir(trashPath) {
            closedir(dir)
            return true
        }
        return false
    }

    /// Result of an explicit user-initiated request for protected user folders (Downloads, Desktop, Documents).
    public struct FilesAndFoldersRequestResult: Equatable, Sendable {
        public let grantedFolders: [String]
        public let deniedFolders: [String]
        public var anyGranted: Bool { !grantedFolders.isEmpty }
    }

    /// Explicitly requests macOS Files & Folders access for Downloads, Desktop, and Documents by opening each
    /// directory read-only off the main thread. This triggers macOS's native Allow / Don't Allow dialog on first
    /// use and registers those toggles inside System Settings → Privacy & Security → Files & Folders.
    public static func requestFilesAndFoldersAccess() async -> FilesAndFoldersRequestResult {
        await Task.detached(priority: .userInitiated) {
            let home = FileManager.default.homeDirectoryForCurrentUser
            let targets: [(label: String, path: String)] = [
                ("Downloads", home.appendingPathComponent("Downloads").path),
                ("Desktop", home.appendingPathComponent("Desktop").path),
                ("Documents", home.appendingPathComponent("Documents").path)
            ]
            var granted: [String] = []
            var denied: [String] = []
            for t in targets {
                guard FileManager.default.fileExists(atPath: t.path) else { continue }
                if let dir = opendir(t.path) {
                    closedir(dir)
                    granted.append(t.label)
                } else {
                    denied.append(t.label)
                }
            }
            return FilesAndFoldersRequestResult(grantedFolders: granted, deniedFolders: denied)
        }.value
    }

    @MainActor
    public static func openSystemSettings(for kind: ShelfPermissionKind) {
        NSWorkspace.shared.open(kind.settingsURL)
    }

    /// Triggers macOS's native consent prompt when it can grant the permission itself (Microphone if not yet determined).
    /// Returns true if a native prompt was presented directly (no need to jump straight to System Settings).
    /// Screen Recording is left out: its prompt can't grant anything, it only offers to open the same Settings panel.
    @MainActor
    public static func requestDirectPromptIfAvailable(for kind: ShelfPermissionKind, completion: @escaping @MainActor (Bool) -> Void) -> Bool {
        switch kind {
        case .microphone:
            if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
                AVCaptureDevice.requestAccess(for: .audio) { granted in
                    Task { @MainActor in
                        if granted { markGranted(.microphone) } else { markRefused(.microphone) }
                        completion(granted)
                    }
                }
                return true
            }
            return false
        default:
            return false
        }
    }

    public static var currentAppURL: URL {
        Bundle.main.bundleURL.standardizedFileURL
    }

    public static var isInstalledInApplications: Bool {
        currentAppURL.path.hasPrefix("/Applications/")
    }

    @MainActor
    public static func revealCurrentAppInFinder() {
        NSWorkspace.shared.activateFileViewerSelecting([currentAppURL])
    }

    // MARK: - Safe Move to /Applications (Preserves Assets, Links, Login Item & Permissions)

    public static let pendingLoginReregisterKey = "shelf.pendingLoginItemReregister"
    public static let pendingReopenPermissionsKey = "shelf.pendingReopenPermissions"
    public static let pendingReopenPermissionKindKey = "shelf.pendingReopenPermissionKind"
    public static let postMoveNoticeKey = "shelf.postMoveNotice"

    /// Called once at app launch to complete any post-move migration (e.g. re-pointing Open at Login to `/Applications/SlopShelf.app`).
    @MainActor
    public static func completePostMoveMigrationIfNeeded() -> Bool {
        let d = UserDefaults.standard
        if d.bool(forKey: pendingLoginReregisterKey) {
            d.removeObject(forKey: pendingLoginReregisterKey)
            if isInstalledInApplications {
                do {
                    try SMAppService.mainApp.register()
                    shelfLog("Re-registered Open at Login for \(currentAppURL.path)", category: "Installer")
                } catch {
                    shelfLog("Open at Login re-register after move failed: \(error.localizedDescription)", category: "Installer")
                }
            }
        }
        let shouldReopenPermissions = d.bool(forKey: pendingReopenPermissionsKey)
        if shouldReopenPermissions {
            d.removeObject(forKey: pendingReopenPermissionsKey)
        }
        return shouldReopenPermissions
    }

    /// Consumes the one-shot post-move confirmation payload when Settings opens after relaunching from `/Applications`.
    public static func consumePostMoveNotice() -> (message: String, reopenKind: ShelfPermissionKind?)? {
        let d = UserDefaults.standard
        guard d.bool(forKey: postMoveNoticeKey) else { return nil }
        d.removeObject(forKey: postMoveNoticeKey)
        let rawKind = d.string(forKey: pendingReopenPermissionKindKey)
        d.removeObject(forKey: pendingReopenPermissionKindKey)
        let kind = rawKind.flatMap(ShelfPermissionKind.init(rawValue:))
        guard isInstalledInApplications else { return nil }
        return (
            message: "Moved \(ShelfConfig.appName) to /Applications — all tools, settings, Login Item, and permissions are intact.",
            reopenKind: kind
        )
    }

    /// Safely installs/moves the running `SlopShelf.app` bundle into `/Applications/SlopShelf.app`:
    /// - All tool data, binaries, drop-ins, and logs live in `~/Library/Application Support/SlopShelf/` (preserved automatically).
    /// - UserDefaults & TCC permissions remain bound to `local.slopshelf.app` and the stable code signature.
    /// - Migrates `SMAppService.mainApp` (Open at Login) to the new `/Applications` path on relaunch.
    /// - Atomically copies with `ditto` (preserving symlinks & code signature), updates LaunchServices, removes the old bundle, and relaunches.
    @MainActor
    public static func moveToApplicationsAndRelaunch(reopenPermissions: Bool = true, reopenKind: ShelfPermissionKind? = nil) async throws {
        let sourceApp = currentAppURL
        guard sourceApp.pathExtension.lowercased() == "app" else {
            throw ShelfError("Slop Shelf isn't running from an .app bundle.")
        }
        guard !isInstalledInApplications else { return }

        let destDir = URL(fileURLWithPath: "/Applications", isDirectory: true)
        let destApp = destDir.appendingPathComponent(sourceApp.lastPathComponent, isDirectory: true)
        let fm = FileManager.default

        let wasLoginEnabled = SMAppService.mainApp.status == .enabled
        let shellQuote: (String) -> String = { "'" + $0.replacingOccurrences(of: "'", with: "'\\''") + "'" }

        // 1. Copy bundle atomically into `/Applications` while still running so any permission/cancel failure aborts cleanly.
        let canWriteDest = fm.isWritableFile(atPath: destDir.path)
            && (!fm.fileExists(atPath: destApp.path) || fm.isWritableFile(atPath: destApp.path))

        if canWriteDest {
            let staging = destDir.appendingPathComponent(".\(sourceApp.lastPathComponent).staging-\(UUID().uuidString)", isDirectory: true)
            defer { try? fm.removeItem(at: staging) }
            try await ProcessRunner.run(
                URL(fileURLWithPath: "/usr/bin/ditto"),
                [sourceApp.path, staging.path],
                logCategory: "Installer"
            )
            _ = try? await ProcessRunner.run(
                URL(fileURLWithPath: "/usr/bin/xattr"),
                ["-dr", "com.apple.quarantine", staging.path],
                logCategory: "Installer"
            )
            if fm.fileExists(atPath: destApp.path) {
                try fm.removeItem(at: destApp)
            }
            try fm.moveItem(at: staging, to: destApp)
        } else {
            // Single native macOS Touch ID / Admin prompt when `/Applications` requires elevation
            let staging = destDir.appendingPathComponent(".\(sourceApp.lastPathComponent).staging-\(UUID().uuidString)", isDirectory: true)
            let cmd = "/usr/bin/ditto \(shellQuote(sourceApp.path)) \(shellQuote(staging.path)) && (/usr/bin/xattr -dr com.apple.quarantine \(shellQuote(staging.path)) 2>/dev/null || true) && /bin/rm -rf \(shellQuote(destApp.path)) && /bin/mv \(shellQuote(staging.path)) \(shellQuote(destApp.path))"
            let escaped = cmd
                .replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"")
            let osa = "do shell script \"\(escaped)\" with administrator privileges"
            try await ProcessRunner.run(
                URL(fileURLWithPath: "/usr/bin/osascript"),
                ["-e", osa],
                logCategory: "Installer"
            )
        }

        // Verify the executable exists in `/Applications/SlopShelf.app` before touching Login Items or removing old copy
        let destExec = destApp.appendingPathComponent("Contents/MacOS/SlopShelf")
        guard fm.isExecutableFile(atPath: destExec.path) else {
            throw ShelfError("Move verification failed: \(destApp.path) appears incomplete.")
        }

        // 2. Migrate Open at Login so macOS points it at `/Applications/SlopShelf.app` after relaunch
        let defaults = UserDefaults.standard
        if wasLoginEnabled {
            defaults.set(true, forKey: pendingLoginReregisterKey)
            try? await SMAppService.mainApp.unregister()
        }
        if reopenPermissions {
            defaults.set(true, forKey: pendingReopenPermissionsKey)
            defaults.set(true, forKey: postMoveNoticeKey)
            if let reopenKind {
                defaults.set(reopenKind.rawValue, forKey: pendingReopenPermissionKindKey)
            }
        }
        defaults.synchronize()

        // 3. Hand off post-exit cleanup (unregister old LaunchServices entry, remove old bundle, register new bundle, relaunch)
        let pid = ProcessInfo.processInfo.processIdentifier
        let lsregister = "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
        let script = """
        #!/bin/sh
        while kill -0 \(pid) 2>/dev/null; do sleep 0.1; done
        if [ -x "$2/Contents/MacOS/SlopShelf" ]; then
          "\(lsregister)" -u "$1" >/dev/null 2>&1 || true
          rm -rf "$1" >/dev/null 2>&1 || true
          "\(lsregister)" -f "$2" >/dev/null 2>&1 || true
          open -n "$2"
        fi
        rm -f "$0"
        """
        let scriptURL = fm.temporaryDirectory.appendingPathComponent("slopshelf-move-\(UUID().uuidString).sh")
        try script.write(to: scriptURL, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)

        let helper = Process()
        helper.executableURL = URL(fileURLWithPath: "/bin/sh")
        helper.arguments = [scriptURL.path, sourceApp.path, destApp.path]
        try helper.run()

        shelfLog("Moved SlopShelf to \(destApp.path); relaunching…", category: "Installer")
        NSApp.terminate(nil)
    }
}
