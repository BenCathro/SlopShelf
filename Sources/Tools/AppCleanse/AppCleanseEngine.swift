import AppKit
import Foundation
import ShelfCore

// MARK: - Models -----------------------------------------------------------------

public enum AppArtifactCategory: String, CaseIterable, Sendable {
    case appBundle = "Application"
    case launchHelpers = "Launch Agents & Helpers"
    case userData = "Data & Caches"
    case preferences = "Preferences & State"
    case systemAdmin = "System / Admin Files"
}

public struct AppArtifact: Identifiable, Equatable, Sendable {
    public let id: String          // standardized path
    public let url: URL
    public let category: AppArtifactCategory
    public let sizeBytes: Int64
    public let requiresAdmin: Bool
    public var selected: Bool

    public init(url: URL, category: AppArtifactCategory, sizeBytes: Int64, requiresAdmin: Bool, selected: Bool = true) {
        let std = url.standardizedFileURL
        self.id = std.path
        self.url = std
        self.category = category
        self.sizeBytes = sizeBytes
        self.requiresAdmin = requiresAdmin
        self.selected = selected
    }

    public var displayPath: String {
        ShelfLogger.redact(url.path)
    }

    public var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: sizeBytes, countStyle: .file)
    }
}

public struct AppScanResult: Sendable {
    public let appURL: URL
    public let appName: String
    public let bundleID: String
    public let isRunning: Bool
    public let artifacts: [AppArtifact]
    public let blockedDirectoryCount: Int
    public let isSystemProtected: Bool

    public var totalBytes: Int64 {
        artifacts.reduce(0) { $0 + $1.sizeBytes }
    }
}

public struct CleanseReport: Sendable {
    public let removedCount: Int
    public let freedBytes: Int64
    public let failedItems: [(url: URL, reason: String)]
    public let needsAppManagementPermission: Bool
}

// MARK: - Deep Scanner & Permission-Smart Remover --------------------------------

public enum AppCleanseEngine {

    /// Strict matching tokens extracted from an app bundle's Info.plist, helper binaries, and entitlements.
    public struct MatchProfile: Sendable {
        public let bundleID: String
        public let exactIdentifiers: Set<String>     // bundleID, helper IDs, app group IDs
        public let exactNames: Set<String>           // app name / display name (len >= 4)
    }

    /// Safety guard: never allow cleansing macOS system apps in `/System/Applications`.
    public static func isSystemApp(_ url: URL) -> Bool {
        let path = url.standardizedFileURL.path
        return path.hasPrefix("/System/") || path.hasPrefix("/usr/")
    }

    public static func buildMatchProfile(for appURL: URL) async -> (name: String, bundleID: String, profile: MatchProfile) {
        let plistURL = appURL.appendingPathComponent("Contents/Info.plist")
        let plist = (NSDictionary(contentsOf: plistURL) as? [String: Any]) ?? [:]
        let bundleID = (plist["CFBundleIdentifier"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let displayName = (plist["CFBundleDisplayName"] as? String)
            ?? (plist["CFBundleName"] as? String)
            ?? appURL.deletingPathExtension().lastPathComponent
        let executable = plist["CFBundleExecutable"] as? String ?? ""

        var ids: Set<String> = []
        if !bundleID.isEmpty { ids.insert(bundleID.lowercased()) }

        // Privileged helper tool identifiers declared in Info.plist
        if let helpers = plist["SMPrivilegedExecutables"] as? [String: Any] {
            for k in helpers.keys where !k.isEmpty { ids.insert(k.lowercased()) }
        }

        // Embedded LoginItems & XPCServices bundle IDs
        let fm = FileManager.default
        for sub in ["Contents/Library/LoginItems", "Contents/XPCServices", "Contents/Library/SystemExtensions"] {
            let dir = appURL.appendingPathComponent(sub)
            if let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
                for item in items {
                    let subPlist = (NSDictionary(contentsOf: item.appendingPathComponent("Contents/Info.plist")) as? [String: Any]) ?? [:]
                    if let subID = subPlist["CFBundleIdentifier"] as? String, !subID.isEmpty {
                        ids.insert(subID.lowercased())
                    }
                }
            }
        }

        // Best-effort extraction of App Groups from code signature entitlements
        if let entXML = try? await ProcessRunner.run(
            URL(fileURLWithPath: "/usr/bin/codesign"),
            ["-d", "--entitlements", ":-", appURL.path],
            logCategory: "AppCleanse"
        ), let data = entXML.data(using: .utf8),
           let ent = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
           let groups = ent["com.apple.security.application-groups"] as? [String] {
            for g in groups where !g.isEmpty { ids.insert(g.lowercased()) }
        }

        var names: Set<String> = []
        for raw in [displayName, appURL.deletingPathExtension().lastPathComponent, executable] {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.count >= 4 {
                names.insert(trimmed.lowercased())
                let noSpaces = trimmed.replacingOccurrences(of: " ", with: "").lowercased()
                if noSpaces.count >= 4 { names.insert(noSpaces) }
            }
        }

        return (displayName, bundleID, MatchProfile(bundleID: bundleID, exactIdentifiers: ids, exactNames: names))
    }

    /// Strict matcher avoiding false positives on unrelated apps/system files.
    public static func entryMatches(_ entryName: String, profile: MatchProfile) -> Bool {
        let lower = entryName.lowercased()
        let stem = (entryName as NSString).deletingPathExtension.lowercased()

        // 1. Exact or prefix/suffix match on bundle ID, helper ID, or App Group ID
        for id in profile.exactIdentifiers where id.count >= 5 {
            if lower == id || stem == id { return true }
            if lower.hasPrefix(id + ".") || lower.hasPrefix(id + "-") || lower.hasPrefix(id + "_") { return true }
            // Group containers often look like `<TEAMID>.<bundleID>`
            if lower.hasSuffix("." + id) { return true }
        }

        // 2. Exact match on app name (e.g. `~/Library/Application Support/Slack` or `Slack.plist`)
        for name in profile.exactNames {
            if lower == name || stem == name { return true }
        }

        return false
    }

    /// Deeply scans all user & system Library locations, caches, containers, helpers, and launch agents/daemons.
    public static func scan(appURL: URL) async -> AppScanResult {
        let stdApp = appURL.standardizedFileURL
        let (appName, bundleID, profile) = await buildMatchProfile(for: stdApp)
        let running = await MainActor.run {
            !bundleID.isEmpty && !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
        }

        if isSystemApp(stdApp) {
            return AppScanResult(
                appURL: stdApp, appName: appName, bundleID: bundleID,
                isRunning: running, artifacts: [], blockedDirectoryCount: 0, isSystemProtected: true
            )
        }

        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser

        var seenPaths: Set<String> = []
        var found: [AppArtifact] = []
        var blockedCount = 0

        func addArtifact(_ url: URL, category: AppArtifactCategory) {
            let std = url.standardizedFileURL
            guard !seenPaths.contains(std.path) else { return }
            seenPaths.insert(std.path)
            let parentWritable = fm.isWritableFile(atPath: std.deletingLastPathComponent().path)
            let selfWritable = fm.isWritableFile(atPath: std.path)
            let needsAdmin = std.path.hasPrefix("/Library") || !parentWritable || !selfWritable
            let size = directorySize(std)
            found.append(AppArtifact(url: std, category: category, sizeBytes: size, requiresAdmin: needsAdmin))
        }

        // Always include the .app bundle itself first
        addArtifact(stdApp, category: .appBundle)

        let searchDirs: [(URL, AppArtifactCategory)] = [
            // User Library
            (home.appendingPathComponent("Library/Application Support"), .userData),
            (home.appendingPathComponent("Library/Caches"), .userData),
            (home.appendingPathComponent("Library/Containers"), .userData),
            (home.appendingPathComponent("Library/Group Containers"), .userData),
            (home.appendingPathComponent("Library/HTTPStorages"), .userData),
            (home.appendingPathComponent("Library/WebKit"), .userData),
            (home.appendingPathComponent("Library/Cookies"), .userData),
            (home.appendingPathComponent("Library/Logs"), .userData),
            (home.appendingPathComponent("Library/Application Scripts"), .userData),
            (home.appendingPathComponent("Library/Preferences"), .preferences),
            (home.appendingPathComponent("Library/Preferences/ByHost"), .preferences),
            (home.appendingPathComponent("Library/Saved Application State"), .preferences),
            (home.appendingPathComponent("Library/LaunchAgents"), .launchHelpers),
            (home.appendingPathComponent("Library/Contextual Menu Items"), .launchHelpers),
            (home.appendingPathComponent("Library/QuickLook"), .launchHelpers),
            (home.appendingPathComponent("Library/Internet Plug-Ins"), .launchHelpers),
            (home.appendingPathComponent("Library/PreferencePanes"), .launchHelpers),
            (home.appendingPathComponent("Library/Services"), .launchHelpers),
            (home.appendingPathComponent("Library/Audio/Plug-Ins"), .launchHelpers),
            // System Library (often missed by AppCleaner or fails silently!)
            (URL(fileURLWithPath: "/Library/Application Support"), .systemAdmin),
            (URL(fileURLWithPath: "/Library/Caches"), .systemAdmin),
            (URL(fileURLWithPath: "/Library/Preferences"), .systemAdmin),
            (URL(fileURLWithPath: "/Library/Logs"), .systemAdmin),
            (URL(fileURLWithPath: "/Library/LaunchAgents"), .launchHelpers),
            (URL(fileURLWithPath: "/Library/LaunchDaemons"), .launchHelpers),
            (URL(fileURLWithPath: "/Library/PrivilegedHelperTools"), .launchHelpers),
            (URL(fileURLWithPath: "/Library/Internet Plug-Ins"), .systemAdmin),
            (URL(fileURLWithPath: "/Library/Audio/Plug-Ins"), .systemAdmin)
        ]

        // Include Darwin user cache directory (/var/folders/...)
        var allSearchDirs = searchDirs
        var buf = [CChar](repeating: 0, count: Int(PATH_MAX))
        if confstr(_CS_DARWIN_USER_CACHE_DIR, &buf, buf.count) > 0 {
            let darwinCache = URL(fileURLWithPath: String(cString: buf))
            allSearchDirs.append((darwinCache, .userData))
        }

        for (dir, category) in allSearchDirs {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: dir.path, isDirectory: &isDir), isDir.boolValue else { continue }
            do {
                let entries = try fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil, options: [.skipsSubdirectoryDescendants])
                for entry in entries {
                    if entryMatches(entry.lastPathComponent, profile: profile) {
                        addArtifact(entry, category: category)
                    }
                }
            } catch {
                // Usually TCC / Full Disk Access restriction on protected Library folders
                blockedCount += 1
            }
        }

        // Sort: App bundle first, then Launch Helpers, User Data, Preferences, System Admin (largest first within category)
        let catOrder: [AppArtifactCategory: Int] = [
            .appBundle: 0, .launchHelpers: 1, .userData: 2, .preferences: 3, .systemAdmin: 4
        ]
        found.sort { a, b in
            let ca = catOrder[a.category] ?? 9
            let cb = catOrder[b.category] ?? 9
            if ca != cb { return ca < cb }
            return a.sizeBytes > b.sizeBytes
        }

        return AppScanResult(
            appURL: stdApp,
            appName: appName,
            bundleID: bundleID,
            isRunning: running,
            artifacts: found,
            blockedDirectoryCount: blockedCount,
            isSystemProtected: false
        )
    }

    /// Removes selected artifacts: quits running app, unloads LaunchAgents/Daemons, trashes user items,
    /// and batches all root-protected items into ONE single Touch ID / Admin prompt.
    public static func remove(items: [AppArtifact], bundleID: String) async -> CleanseReport {
        let selected = items.filter(\.selected)
        guard !selected.isEmpty else {
            return CleanseReport(removedCount: 0, freedBytes: 0, failedItems: [], needsAppManagementPermission: false)
        }

        // 1. Gracefully quit running target app
        if !bundleID.isEmpty {
            await MainActor.run {
                for app in NSRunningApplication.runningApplications(withBundleIdentifier: bundleID) {
                    app.terminate()
                }
            }
            try? await Task.sleep(nanoseconds: 500_000_000)
            await MainActor.run {
                for app in NSRunningApplication.runningApplications(withBundleIdentifier: bundleID) where !app.isTerminated {
                    app.forceTerminate()
                }
            }
        }

        let fm = FileManager.default
        let uid = getuid()
        var removedCount = 0
        var freedBytes: Int64 = 0
        var failed: [(URL, String)] = []
        var needsAdminBatch: [AppArtifact] = []

        // 2. User-writable items → unload user LaunchAgents + move to Trash (reversible!)
        for item in selected {
            if item.requiresAdmin {
                needsAdminBatch.append(item)
                continue
            }
            if item.url.path.contains("/Library/LaunchAgents/") && item.url.pathExtension == "plist" {
                _ = try? await ProcessRunner.run(
                    URL(fileURLWithPath: "/bin/launchctl"),
                    ["bootout", "gui/\(uid)", item.url.path],
                    logCategory: "AppCleanse"
                )
            }
            do {
                try fm.trashItem(at: item.url, resultingItemURL: nil)
                removedCount += 1
                freedBytes += item.sizeBytes
            } catch {
                // Retry in the admin batch if a permission error occurred
                needsAdminBatch.append(item)
            }
        }

        // 3. Batch all privileged/root items into ONE native macOS admin authentication prompt
        var needsAppMgmt = false
        if !needsAdminBatch.isEmpty {
            let shellQuote: (String) -> String = { "'" + $0.replacingOccurrences(of: "'", with: "'\\''") + "'" }
            var commands: [String] = []
            for item in needsAdminBatch {
                let p = item.url.path
                if p.hasPrefix("/Library/LaunchDaemons/") && item.url.pathExtension == "plist" {
                    commands.append("/bin/launchctl bootout system \(shellQuote(p)) 2>/dev/null || true")
                } else if p.hasPrefix("/Library/LaunchAgents/") && item.url.pathExtension == "plist" {
                    commands.append("/bin/launchctl bootout gui/\(uid) \(shellQuote(p)) 2>/dev/null || true")
                }
                commands.append("/bin/rm -rf \(shellQuote(p))")
            }
            let joined = commands.joined(separator: "; ")
            let appleScriptSafe = joined
                .replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"")
            let osa = "do shell script \"\(appleScriptSafe)\" with administrator privileges"

            do {
                _ = try await ProcessRunner.run(URL(fileURLWithPath: "/usr/bin/osascript"), ["-e", osa], logCategory: "AppCleanse")
            } catch {
                shelfLog("Admin cleanse step returned: \(error.localizedDescription)", category: "AppCleanse")
            }

            // Verify which privileged items were actually removed vs still blocked by SIP/TCC
            for item in needsAdminBatch {
                if !fm.fileExists(atPath: item.url.path) {
                    removedCount += 1
                    freedBytes += item.sizeBytes
                } else {
                    if item.category == .appBundle { needsAppMgmt = true }
                    failed.append((item.url, "Protected by macOS permissions or SIP"))
                }
            }
        }

        shelfLog("AppCleanse finished: removed \(removedCount) items (\(ByteCountFormatter.string(fromByteCount: freedBytes, countStyle: .file))), \(failed.count) blocked", category: "AppCleanse")
        return CleanseReport(
            removedCount: removedCount,
            freedBytes: freedBytes,
            failedItems: failed,
            needsAppManagementPermission: needsAppMgmt
        )
    }

    private static func directorySize(_ url: URL) -> Int64 {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { return 0 }
        if !isDir.boolValue {
            let vals = try? url.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .fileSizeKey])
            return Int64(vals?.totalFileAllocatedSize ?? vals?.fileSize ?? 0)
        }
        var total: Int64 = 0
        if let enumerator = fm.enumerator(at: url, includingPropertiesForKeys: [.totalFileAllocatedSizeKey, .fileSizeKey], options: [.skipsHiddenFiles]) {
            var count = 0
            for case let fileURL as URL in enumerator {
                count += 1
                if count > 4000 { break }   // cap scan time on huge bundles
                let vals = try? fileURL.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .fileSizeKey])
                total += Int64(vals?.totalFileAllocatedSize ?? vals?.fileSize ?? 0)
            }
        }
        return total
    }
}
