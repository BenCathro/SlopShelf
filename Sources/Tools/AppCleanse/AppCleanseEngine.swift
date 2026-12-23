import AppKit
import Darwin
import Foundation
import ShelfCore

// MARK: - Models -----------------------------------------------------------------

public enum AppArtifactCategory: String, CaseIterable, Codable, Sendable {
    case appBundle = "Application"
    case launchHelpers = "Launch Agents & Helpers"
    case userData = "Data & Caches"
    case preferences = "Preferences & State"
    case systemAdmin = "System / Admin Files"
}

public enum AppArtifactConfidence: String, Codable, Equatable, Sendable {
    /// Directly tied to the target app bundle, bundle ID, or app name.
    case direct
    /// Possibly related: older version, edition sibling, or shared vendor file. Unchecked by default.
    case related
}

public struct AppArtifact: Identifiable, Equatable, Sendable {
    public let id: String          // standardized path
    public let url: URL
    public let category: AppArtifactCategory
    public let sizeBytes: Int64
    public let requiresAdmin: Bool
    public let confidence: AppArtifactConfidence
    public let matchReason: String?
    /// Why losing this would hurt (e.g. it holds code projects). Such items are only ever ticked one by one.
    public let warning: String?
    public var selected: Bool

    public init(
        url: URL,
        category: AppArtifactCategory,
        sizeBytes: Int64,
        requiresAdmin: Bool,
        confidence: AppArtifactConfidence = .direct,
        matchReason: String? = nil,
        warning: String? = nil,
        selected: Bool? = nil
    ) {
        let std = url.standardizedFileURL
        self.id = std.path
        self.url = std
        self.category = category
        self.sizeBytes = sizeBytes
        self.requiresAdmin = requiresAdmin
        self.confidence = confidence
        self.matchReason = matchReason
        self.warning = warning
        self.selected = selected ?? (confidence == .direct)
    }

    /// Admin-owned items can't go through the user's Bin, so removing them is irreversible.
    public var deletesPermanently: Bool { requiresAdmin }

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
    /// Programs running from inside any found item, including daemons with no window.
    public var processes: [AppProcess] = []

    public var totalBytes: Int64 {
        artifacts.reduce(0) { $0 + $1.sizeBytes }
    }

    public var directArtifacts: [AppArtifact] {
        artifacts.filter { $0.confidence == .direct }
    }

    public var relatedArtifacts: [AppArtifact] {
        artifacts.filter { $0.confidence == .related }
    }
}

public struct TrashedArtifactRecord: Codable, Equatable, Sendable {
    public let originalPath: String
    public let trashedPath: String
    public let sizeBytes: Int64
    public let categoryRaw: String

    public init(originalPath: String, trashedPath: String, sizeBytes: Int64, categoryRaw: String) {
        self.originalPath = originalPath
        self.trashedPath = trashedPath
        self.sizeBytes = sizeBytes
        self.categoryRaw = categoryRaw
    }
}

public struct RecentlyDeletedApp: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let appName: String
    public let bundleID: String
    public let deletedAt: Date
    public let iconFileName: String?
    public var trashedItems: [TrashedArtifactRecord]
    public let permanentlyRemovedCount: Int
    /// True if the app's `.app` bundle itself was moved to the Bin (as opposed to permanently removed via Admin).
    /// When true and the `.app` bundle is later confirmed emptied from the Bin, the whole entry is pruned
    /// so orphaned cache/container leftovers don't linger as unrecoverable ghost entries.
    public let hadTrashedAppBundle: Bool

    public init(
        id: UUID = UUID(),
        appName: String,
        bundleID: String,
        deletedAt: Date = Date(),
        iconFileName: String? = nil,
        trashedItems: [TrashedArtifactRecord],
        permanentlyRemovedCount: Int = 0,
        hadTrashedAppBundle: Bool? = nil
    ) {
        self.id = id
        self.appName = appName
        self.bundleID = bundleID
        self.deletedAt = deletedAt
        self.iconFileName = iconFileName
        self.trashedItems = trashedItems
        self.permanentlyRemovedCount = permanentlyRemovedCount
        self.hadTrashedAppBundle = hadTrashedAppBundle ?? trashedItems.contains { $0.categoryRaw == AppArtifactCategory.appBundle.rawValue }
    }

    private enum CodingKeys: String, CodingKey {
        case id, appName, bundleID, deletedAt, iconFileName, trashedItems, permanentlyRemovedCount, hadTrashedAppBundle
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(UUID.self, forKey: .id)
        self.appName = try c.decode(String.self, forKey: .appName)
        self.bundleID = try c.decode(String.self, forKey: .bundleID)
        self.deletedAt = try c.decode(Date.self, forKey: .deletedAt)
        self.iconFileName = try c.decodeIfPresent(String.self, forKey: .iconFileName)
        let items = try c.decode([TrashedArtifactRecord].self, forKey: .trashedItems)
        self.trashedItems = items
        self.permanentlyRemovedCount = try c.decodeIfPresent(Int.self, forKey: .permanentlyRemovedCount) ?? 0
        self.hadTrashedAppBundle = try c.decodeIfPresent(Bool.self, forKey: .hadTrashedAppBundle)
            ?? items.contains { $0.categoryRaw == AppArtifactCategory.appBundle.rawValue }
    }

    public var totalBytes: Int64 {
        trashedItems.reduce(0) { $0 + $1.sizeBytes }
    }

    public var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file)
    }
}

public struct DeletionLogItem: Identifiable, Codable, Equatable, Sendable {
    public var id: String { originalPath }
    public let originalPath: String
    public let categoryRaw: String
    public let sizeBytes: Int64
    public let permanentlyRemoved: Bool

    public init(originalPath: String, categoryRaw: String, sizeBytes: Int64, permanentlyRemoved: Bool) {
        self.originalPath = originalPath
        self.categoryRaw = categoryRaw
        self.sizeBytes = sizeBytes
        self.permanentlyRemoved = permanentlyRemoved
    }

    public var displayName: String {
        URL(fileURLWithPath: originalPath).lastPathComponent
    }

    public var displayPath: String {
        ShelfLogger.redact(originalPath)
    }

    public var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: sizeBytes, countStyle: .file)
    }
}

public struct DeletionLogEntry: Identifiable, Codable, Equatable, Sendable {
    public enum Status: String, Codable, Equatable, Sendable {
        case inBin
        case emptied
        case recovered
        case permanentlyDeleted
    }

    public let id: UUID
    public let recentlyDeletedID: UUID?
    public let appName: String
    public let bundleID: String
    public let deletedAt: Date
    public var statusUpdatedAt: Date?
    public let removedCount: Int
    public let freedBytes: Int64
    public let trashedCount: Int
    public let permanentlyRemovedCount: Int
    public var status: Status
    public let items: [DeletionLogItem]

    public init(
        id: UUID = UUID(),
        recentlyDeletedID: UUID? = nil,
        appName: String,
        bundleID: String,
        deletedAt: Date = Date(),
        statusUpdatedAt: Date? = nil,
        removedCount: Int,
        freedBytes: Int64,
        trashedCount: Int,
        permanentlyRemovedCount: Int,
        status: Status,
        items: [DeletionLogItem] = []
    ) {
        self.id = id
        self.recentlyDeletedID = recentlyDeletedID
        self.appName = appName
        self.bundleID = bundleID
        self.deletedAt = deletedAt
        self.statusUpdatedAt = statusUpdatedAt
        self.removedCount = removedCount
        self.freedBytes = freedBytes
        self.trashedCount = trashedCount
        self.permanentlyRemovedCount = permanentlyRemovedCount
        self.status = status
        self.items = items
    }

    public var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: freedBytes, countStyle: .file)
    }
}

public struct CleanseReport: Sendable {
    public let removedCount: Int
    public let freedBytes: Int64
    public let failedItems: [(url: URL, reason: String)]
    public let needsAppManagementPermission: Bool
    public let trashedRecords: [TrashedArtifactRecord]
    public let permanentlyRemovedCount: Int
    public let removedItems: [DeletionLogItem]
    /// Subset of `failedItems` that couldn't be moved to the Bin and were left untouched.
    public let binFailureCount: Int
    /// Subset of `failedItems` kept because the user cancelled the admin prompt.
    public let cancelledCount: Int
    /// Programs from the removed items that wouldn't stop.
    public let stillRunning: [AppProcess]

    /// True when nothing went wrong: the user simply changed their mind at the admin prompt.
    public var onlyCancelled: Bool { cancelledCount > 0 && cancelledCount == failedItems.count }

    public init(
        removedCount: Int,
        freedBytes: Int64,
        failedItems: [(url: URL, reason: String)],
        needsAppManagementPermission: Bool,
        trashedRecords: [TrashedArtifactRecord],
        permanentlyRemovedCount: Int,
        removedItems: [DeletionLogItem] = [],
        binFailureCount: Int = 0,
        cancelledCount: Int = 0,
        stillRunning: [AppProcess] = []
    ) {
        self.removedCount = removedCount
        self.freedBytes = freedBytes
        self.failedItems = failedItems
        self.needsAppManagementPermission = needsAppManagementPermission
        self.trashedRecords = trashedRecords
        self.permanentlyRemovedCount = permanentlyRemovedCount
        self.removedItems = removedItems
        self.binFailureCount = binFailureCount
        self.cancelledCount = cancelledCount
        self.stillRunning = stillRunning
    }

    public func failureReason(for item: AppArtifact) -> String? {
        failedItems.first { $0.url.standardizedFileURL.path == item.id }?.reason
    }

    /// Shown whenever a program outlived the clean-up.
    public var stillRunningText: String? {
        guard !stillRunning.isEmpty else { return nil }
        let names = Set(stillRunning.map(\.name)).sorted().joined(separator: ", ")
        return "Couldn't stop \(names). Restart your Mac to finish."
    }

    /// Plain-English outcome shown once everything selected has been dealt with.
    public var summaryText: String {
        guard removedCount > 0 else { return "The selected items were already gone, so nothing was removed." }
        let freed = ByteCountFormatter.string(fromByteCount: freedBytes, countStyle: .file)
        let binned = removedCount - permanentlyRemovedCount
        if permanentlyRemovedCount == 0 {
            return "Freed \(freed). Everything was moved to the Bin — you can restore it from Recently Deleted until you empty the Bin."
        }
        if binned == 0 {
            return "Freed \(freed). \(removedCount == 1 ? "This item was" : "All \(removedCount) items were") permanently deleted and can't be restored."
        }
        return "Freed \(freed). \(binned) \(binned == 1 ? "item was" : "items were") moved to the Bin (restore from Recently Deleted); \(permanentlyRemovedCount) \(permanentlyRemovedCount == 1 ? "was" : "were") permanently deleted and can't be restored."
    }

    /// Explains what is still on disk after a partial cleanse.
    public var failureText: String {
        if onlyCancelled && removedCount == 0 {
            return "You cancelled the admin prompt, so nothing was deleted."
        }
        var parts = ["\(removedCount) removed."]
        if cancelledCount > 0 {
            parts.append("You cancelled the admin prompt, so \(cancelledCount) \(cancelledCount == 1 ? "item wasn't deleted and is" : "items weren't deleted and are") still in place.")
        }
        if binFailureCount > 0 {
            parts.append("\(binFailureCount) couldn't be moved to the Bin, so \(binFailureCount == 1 ? "it was" : "they were") left in place.")
        }
        let other = failedItems.count - binFailureCount - cancelledCount
        if other > 0 {
            parts.append("\(other) couldn't be permanently deleted.")
        }
        return parts.joined(separator: " ")
    }
}

public struct RecoverReport: Sendable {
    public let appName: String
    public let restoredCount: Int
    public let failedItems: [(url: URL, reason: String)]
    public let needsFullDiskAccess: Bool
    public let needsAppManagementPermission: Bool
    public let remainingRecord: RecentlyDeletedApp?
}

public struct TrashReconcileResult: Sendable {
    public let records: [RecentlyDeletedApp]
    public let trashAccessBlocked: Bool
    public let prunedIDs: [UUID]

    public init(records: [RecentlyDeletedApp], trashAccessBlocked: Bool, prunedIDs: [UUID] = []) {
        self.records = records
        self.trashAccessBlocked = trashAccessBlocked
        self.prunedIDs = prunedIDs
    }
}

// MARK: - Recently Deleted Persistence & Bin Reconciliation ----------------------

public enum AppCleanseTrashStore {
    public static var defaultDirectory: URL {
        let dir = ShelfPaths.support.appendingPathComponent("Deletr", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private static func manifestURL(in dir: URL) -> URL {
        dir.appendingPathComponent("recently_deleted.json")
    }

    private static func iconsDir(in dir: URL) -> URL {
        dir.appendingPathComponent("icons", isDirectory: true)
    }

    /// Captures a crisp 64×64 PNG snapshot of an app's icon *before* it is moved to the Bin.
    @MainActor
    public static func captureAppIconPNG(for appURL: URL) -> Data? {
        let img = NSWorkspace.shared.icon(forFile: appURL.path)
        let targetSize = NSSize(width: 64, height: 64)
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(targetSize.width),
            pixelsHigh: Int(targetSize.height),
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else { return nil }
        rep.size = targetSize

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        img.draw(in: NSRect(origin: .zero, size: targetSize), from: .zero, operation: .copy, fraction: 1.0)
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])
    }

    static func iconURL(for record: RecentlyDeletedApp, in dir: URL = defaultDirectory) -> URL? {
        record.iconFileName.map { iconsDir(in: dir).appendingPathComponent($0) }
    }
    public static func iconImage(for record: RecentlyDeletedApp, in dir: URL = defaultDirectory) -> NSImage? {
        iconURL(for: record, in: dir).flatMap { NSImage(contentsOf: $0) }
    }

    public static func load(in dir: URL = defaultDirectory) -> [RecentlyDeletedApp] {
        let url = manifestURL(in: dir)
        guard let data = try? Data(contentsOf: url) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([RecentlyDeletedApp].self, from: data)) ?? []
    }

    public static func save(_ records: [RecentlyDeletedApp], in dir: URL = defaultDirectory) {
        let fm = FileManager.default
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(records) {
            try? data.write(to: manifestURL(in: dir), options: .atomic)
        }
    }

    @discardableResult
    public static func addRecord(
        id: UUID = UUID(),
        appName: String,
        bundleID: String,
        iconPNG: Data?,
        trashedItems: [TrashedArtifactRecord],
        permanentlyRemovedCount: Int,
        in dir: URL = defaultDirectory
    ) -> RecentlyDeletedApp? {
        guard !trashedItems.isEmpty else { return nil }
        var iconFileName: String? = nil
        if let iconPNG {
            let iDir = iconsDir(in: dir)
            try? FileManager.default.createDirectory(at: iDir, withIntermediateDirectories: true)
            let name = "\(id.uuidString).png"
            if (try? iconPNG.write(to: iDir.appendingPathComponent(name), options: .atomic)) != nil {
                iconFileName = name
            }
        }
        let rec = RecentlyDeletedApp(
            id: id,
            appName: appName,
            bundleID: bundleID,
            deletedAt: Date(),
            iconFileName: iconFileName,
            trashedItems: trashedItems,
            permanentlyRemovedCount: permanentlyRemovedCount
        )
        var current = load(in: dir)
        current.insert(rec, at: 0)
        save(current, in: dir)
        return rec
    }

    public static func removeRecord(id: UUID, in dir: URL = defaultDirectory) {
        var current = load(in: dir)
        if let idx = current.firstIndex(where: { $0.id == id }) {
            let removed = current.remove(at: idx)
            deleteIcon(for: removed, in: dir)
            save(current, in: dir)
        }
    }

    public static func updateRecord(_ updated: RecentlyDeletedApp, in dir: URL = defaultDirectory) {
        var current = load(in: dir)
        if let idx = current.firstIndex(where: { $0.id == updated.id }) {
            if updated.trashedItems.isEmpty {
                let removed = current.remove(at: idx)
                deleteIcon(for: removed, in: dir)
            } else {
                current[idx] = updated
            }
            save(current, in: dir)
        }
    }

    /// Checks every stored item against the Bin (`lstat`).
    /// - Removes items that are confirmed gone (`ENOENT`, e.g., Bin emptied or manually removed).
    /// - If the app's `.app` bundle was trashed and is now confirmed gone, prunes the entire record so
    ///   unrecoverable leftover caches/containers don't linger in Recently Deleted.
    /// - Updates matching `DeletionLogEntry` statuses to `.emptied` when records are pruned.
    /// - Preserves items if TCC blocks inspecting `~/.Trash` (`EPERM` / `EACCES`) and reports `trashAccessBlocked = true`.
    public static func reconcileWithTrash(in dir: URL = defaultDirectory) -> TrashReconcileResult {
        let original = load(in: dir)
        guard !original.isEmpty else {
            return TrashReconcileResult(records: [], trashAccessBlocked: false, prunedIDs: [])
        }

        var kept: [RecentlyDeletedApp] = []
        var prunedIDs: [UUID] = []
        var recoveredIDs: [UUID] = []
        var changed = false
        var trashBlocked = false

        for var rec in original {
            var remainingItems: [TrashedArtifactRecord] = []
            var appBundleConfirmedGone = false
            var putBack = false

            for item in rec.trashedItems {
                var st = stat()
                if lstat(item.trashedPath, &st) == 0 {
                    remainingItems.append(item)
                } else {
                    let err = errno
                    if err == ENOENT || err == ENOTDIR {
                        // Confirmed removed from the Bin
                        changed = true
                        if lstat(item.originalPath, &st) == 0 {
                            // Put back by a Recover that was cut short: the rest can still be recovered
                            putBack = true
                        } else if item.categoryRaw == AppArtifactCategory.appBundle.rawValue {
                            appBundleConfirmedGone = true
                        }
                    } else if err == EPERM || err == EACCES {
                        // TCC blocked reading ~/.Trash — keep record so we don't falsely wipe it
                        trashBlocked = true
                        remainingItems.append(item)
                    } else {
                        remainingItems.append(item)
                    }
                }
            }

            let shouldPrune = remainingItems.isEmpty || (rec.hadTrashedAppBundle && appBundleConfirmedGone)
            if shouldPrune {
                deleteIcon(for: rec, in: dir)
                prunedIDs.append(rec.id)
                if putBack && !appBundleConfirmedGone { recoveredIDs.append(rec.id) }
                changed = true
            } else {
                if remainingItems.count != rec.trashedItems.count {
                    rec.trashedItems = remainingItems
                    changed = true
                }
                kept.append(rec)
            }
        }

        if changed {
            save(kept, in: dir)
        }
        if !prunedIDs.isEmpty {
            AppCleanseHistoryStore.markStatus(forRecentlyDeletedIDs: recoveredIDs, status: .recovered, in: dir)
            AppCleanseHistoryStore.markStatus(forRecentlyDeletedIDs: prunedIDs.filter { !recoveredIDs.contains($0) }, status: .emptied, in: dir)
        }
        return TrashReconcileResult(records: kept, trashAccessBlocked: trashBlocked, prunedIDs: prunedIDs)
    }

    private static func deleteIcon(for record: RecentlyDeletedApp, in dir: URL) {
        guard let name = record.iconFileName else { return }
        try? FileManager.default.removeItem(at: iconsDir(in: dir).appendingPathComponent(name))
    }
}

// MARK: - Deletion History Log Store ---------------------------------------------

public enum AppCleanseHistoryStore {
    public static let defaultMaxEntries = 100

    private static func logURL(in dir: URL) -> URL {
        dir.appendingPathComponent("deletion_log.json")
    }

    public static func load(in dir: URL = AppCleanseTrashStore.defaultDirectory) -> [DeletionLogEntry] {
        let url = logURL(in: dir)
        guard let data = try? Data(contentsOf: url) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([DeletionLogEntry].self, from: data)) ?? []
    }

    public static func save(_ entries: [DeletionLogEntry], in dir: URL = AppCleanseTrashStore.defaultDirectory) {
        let fm = FileManager.default
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(entries) {
            try? data.write(to: logURL(in: dir), options: .atomic)
        }
    }

    @discardableResult
    public static func append(
        _ entry: DeletionLogEntry,
        maxEntries: Int = defaultMaxEntries,
        in dir: URL = AppCleanseTrashStore.defaultDirectory
    ) -> [DeletionLogEntry] {
        var current = load(in: dir)
        current.insert(entry, at: 0)
        if current.count > maxEntries {
            current = Array(current.prefix(maxEntries))
        }
        save(current, in: dir)
        return current
    }

    public static func markStatus(
        forRecentlyDeletedIDs ids: [UUID],
        status: DeletionLogEntry.Status,
        at date: Date = Date(),
        in dir: URL = AppCleanseTrashStore.defaultDirectory
    ) {
        guard !ids.isEmpty else { return }
        let targetSet = Set(ids)
        var current = load(in: dir)
        var changed = false
        for i in current.indices {
            if let linkedID = current[i].recentlyDeletedID, targetSet.contains(linkedID), current[i].status != status {
                current[i].status = status
                current[i].statusUpdatedAt = date
                changed = true
            }
        }
        if changed {
            save(current, in: dir)
        }
    }

    public static func clear(in dir: URL = AppCleanseTrashStore.defaultDirectory) {
        save([], in: dir)
    }
}

// MARK: - Deep Scanner & Permission-Smart Remover --------------------------------

public enum AppCleanseEngine {

    /// Strict + related matching tokens extracted from an app bundle's Info.plist, helper binaries, and entitlements.
    public struct MatchProfile: Sendable {
        public let bundleID: String
        public let exactIdentifiers: Set<String>     // bundleID, helper IDs, app group IDs
        public let exactNames: Set<String>           // app name / display name / executable
        public let relatedIdentifiers: Set<String>   // stripped version/edition bundle IDs
        public let relatedBaseNames: Set<String>     // stripped version/edition app names (e.g. "4k video downloader", "4k")
        public let bundleVendorTokens: Set<String>   // non-generic org segment from bundle ID (e.g. "openmedia", "autodesk")
        public let bundleVendorPrefixes: Set<String> // reverse-DNS org prefix from bundle ID (e.g. "com.autodesk")
        public let productTokens: Set<String>        // specific alphanumeric product stems from bundle ID (e.g. "fusion360", "fusion 360")
        public let resolvedTargetApps: [URL]         // real .app bundles launched by shell-script/symlink wrapper apps

        public init(
            bundleID: String,
            exactIdentifiers: Set<String>,
            exactNames: Set<String>,
            relatedIdentifiers: Set<String> = [],
            relatedBaseNames: Set<String> = [],
            bundleVendorTokens: Set<String> = [],
            bundleVendorPrefixes: Set<String> = [],
            productTokens: Set<String> = [],
            resolvedTargetApps: [URL] = []
        ) {
            self.bundleID = bundleID
            self.exactIdentifiers = exactIdentifiers
            self.exactNames = exactNames
            self.relatedIdentifiers = relatedIdentifiers
            self.relatedBaseNames = relatedBaseNames
            self.bundleVendorTokens = bundleVendorTokens
            self.bundleVendorPrefixes = bundleVendorPrefixes
            self.productTokens = productTokens
            self.resolvedTargetApps = resolvedTargetApps
        }
    }

    /// Injectable directory roots so unit tests can run full end-to-end filesystem scans safely in `/tmp`.
    public struct ScanRoots: Sendable {
        public let homeDirectory: URL
        public let systemLibrary: URL
        public let applicationsDirs: [URL]
        public let darwinUserCacheDir: URL?
        /// Shared command folders outside the home folder, checked for Terminal shortcuts into the app.
        public let commandDirs: [URL]

        public init(
            homeDirectory: URL,
            systemLibrary: URL,
            applicationsDirs: [URL],
            darwinUserCacheDir: URL?,
            commandDirs: [URL] = []
        ) {
            self.homeDirectory = homeDirectory
            self.systemLibrary = systemLibrary
            self.applicationsDirs = applicationsDirs
            self.darwinUserCacheDir = darwinUserCacheDir
            self.commandDirs = commandDirs
        }

        public static var live: ScanRoots {
            let home = FileManager.default.homeDirectoryForCurrentUser
            var darwinCache: URL? = nil
            var buf = [CChar](repeating: 0, count: Int(PATH_MAX))
            if confstr(_CS_DARWIN_USER_CACHE_DIR, &buf, buf.count) > 0 {
                darwinCache = URL(fileURLWithPath: String(cString: buf))
            }
            return ScanRoots(
                homeDirectory: home,
                systemLibrary: URL(fileURLWithPath: "/Library"),
                applicationsDirs: [
                    URL(fileURLWithPath: "/Applications"),
                    home.appendingPathComponent("Applications")
                ],
                darwinUserCacheDir: darwinCache,
                commandDirs: ["/usr/local/bin", "/opt/homebrew/bin"].map { URL(fileURLWithPath: $0) }
            )
        }
    }

    private static let genericVendorTokens: Set<String> = [
        "com", "org", "net", "io", "app", "mac", "apple", "local", "dev", "me", "co",
        "software", "apps", "tools", "studio", "labs", "inc", "llc", "ltd", "gmbh",
        "github", "gitlab", "electron", "tauri", "flutter", "sourceforge", "vercel", "netlify"
    ]

    /// Third-party embedded helper prefixes inside `Contents/Helpers` that should never be added as direct app IDs.
    private static let genericEmbeddedHelperPrefixes: [String] = [
        "org.sparkle-project.", "org.qt-project.", "org.chromium.", "com.google.chromium",
        "com.github.electron", "io.sentry.", "com.microsoft.crashpad", "com.apple."
    ]

    private static let companionUninstallerPrefixes: [String] = [
        "uninstall", "remove", "delete"
    ]

    private static let companionUninstallerSuffixes: [String] = [
        "uninstaller", "uninstall", "remover"
    ]

    private static let companionUtilitySuffixes: [String] = [
        "service utility", "utility", "helper", "updater", "update",
        "installer", "setup", "repair", "maintenance", "diagnostics",
        "launcher", "agent", "monitor"
    ]

    private static let editionWordSuffixes: [String] = [
        "plus", "pro", "lite", "free", "beta", "alpha", "next",
        "classic", "legacy", "enterprise", "express", "edition", "hd", "ce", "se"
    ]

    /// System/large subdirectories in Application Support / Caches that should never be traversed at depth 2.
    private static let skippedVendorSubdirs: Set<String> = [
        "apple", "clouddocs", "crashreporter", "mobilesync", "fileprovider",
        "addressbook", "knowledge", "callhistorydb", "dock", "syncservices",
        "caches", "metadata", "icloud", "cef", "diagnosticpipeline", "coreduet",
        "homekit", "spotlight", "siri", "tips", "weather", "safari", "mail"
    ]

    /// Folders that crash-reporting/analytics SDKs share between unrelated apps (one subfolder per app).
    /// Being inside one says nothing about who made the neighbouring items.
    private static let sharedSDKFolders: Set<String> = [
        "sentrycrash", "io.sentry", "kscrash", "com.crashlytics.data",
        "com.plausiblelabs.crashreporter.data", "com.microsoft.appcenter", "com.bugsnag.bugsnag"
    ]

    /// Safety guard: never allow cleansing macOS system apps in `/System/Applications`.
    public static func isSystemApp(_ url: URL) -> Bool {
        let path = url.standardizedFileURL.path
        return path.hasPrefix("/System/") || path.hasPrefix("/usr/")
    }

    /// Strips trailing edition/version markers (e.g. `+`, `Plus`, `Pro`, `2`, `2025`, `v2`) to derive a base stem.
    public static func stripEditionAndVersion(_ raw: String) -> [String] {
        let original = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !original.isEmpty else { return [] }
        var stems: Set<String> = []

        func peel(_ input: String) -> String {
            var s = input.trimmingCharacters(in: .whitespacesAndNewlines)
            while s.hasSuffix("+") {
                s.removeLast()
                s = s.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            // Strip trailing whitespace-delimited version numbers (" 2", " 3.0", " v2", " 2025") or edition words (" pro", " plus")
            var changed = true
            while changed {
                changed = false
                for suffix in editionWordSuffixes {
                    for sep in [" ", "-", "_", "."] {
                        if s.hasSuffix(sep + suffix), s.count > suffix.count + sep.count + 1 {
                            s = String(s.dropLast(suffix.count + sep.count)).trimmingCharacters(in: .whitespacesAndNewlines)
                            changed = true
                        }
                    }
                    // Also handle concatenated suffix like "4kvideodownloaderplus" -> "4kvideodownloader"
                    if s.hasSuffix(suffix), s.count >= suffix.count + 4 {
                        s = String(s.dropLast(suffix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
                        changed = true
                    }
                }
                // Trailing space/dash/v + digits (e.g. "app 2", "app v3", "app-2025")
                if let range = s.range(of: #"[\s\-_]+v?\d+(\.\d+)*$"#, options: .regularExpression) {
                    let candidate = String(s[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
                    if candidate.count >= 2 {
                        s = candidate
                        changed = true
                    }
                }
                // Trailing digits directly attached to a letter (e.g. "4k2" -> "4k", "coolapp2" -> "coolapp")
                if let range = s.range(of: #"(?<=[a-z])\d+$"#, options: .regularExpression) {
                    let candidate = String(s[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
                    if candidate.count >= 2 {
                        s = candidate
                        changed = true
                    }
                }
                while s.hasSuffix("+") {
                    s.removeLast()
                    s = s.trimmingCharacters(in: .whitespacesAndNewlines)
                    changed = true
                }
            }
            return s
        }

        let peeled = peel(original)
        if peeled != original && peeled.count >= 2 {
            stems.insert(peeled)
            let noSpaces = peeled.replacingOccurrences(of: " ", with: "")
            if noSpaces.count >= 2 && noSpaces != original {
                stems.insert(noSpaces)
            }
        }
        return Array(stems)
    }

    /// Inspects a `.app` bundle to see if it is a symlink or thin shell-script launcher/wrapper
    /// (e.g. Autodesk Fusion's `webdeploy` stub) that invokes a real `.app` bundle elsewhere on disk.
    public static func resolveLauncherTargets(for appURL: URL, homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser) -> [URL] {
        let fm = FileManager.default
        let stdApp = appURL.standardizedFileURL
        var results: [URL] = []
        var seen: Set<String> = [stdApp.path]

        func considerAppBundle(_ candidate: URL) {
            let std = candidate.standardizedFileURL
            guard std.pathExtension.lowercased() == "app",
                  !seen.contains(std.path),
                  !isSystemApp(std) else { return }
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: std.path, isDirectory: &isDir), isDir.boolValue else { return }
            seen.insert(std.path)
            results.append(std)
        }

        // 1. If the .app bundle itself is a symlink
        let resolvedSelf = stdApp.resolvingSymlinksInPath().standardizedFileURL
        if resolvedSelf.path != stdApp.path {
            considerAppBundle(resolvedSelf)
        }

        // 2. Locate the bundle's main executable
        let plistURL = stdApp.appendingPathComponent("Contents/Info.plist")
        let plist = (NSDictionary(contentsOf: plistURL) as? [String: Any]) ?? [:]
        let macOSDir = stdApp.appendingPathComponent("Contents/MacOS")
        var execURL: URL? = nil
        if let execName = plist["CFBundleExecutable"] as? String, !execName.isEmpty {
            let u = macOSDir.appendingPathComponent(execName)
            if fm.fileExists(atPath: u.path) { execURL = u }
        }
        if execURL == nil,
           let items = try? fm.contentsOfDirectory(at: macOSDir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]),
           items.count == 1 {
            execURL = items[0]
        }
        guard let execURL else { return results }

        // 3. If the executable itself is a symlink into another .app bundle
        let resolvedExec = execURL.resolvingSymlinksInPath().standardizedFileURL
        if resolvedExec.path != execURL.standardizedFileURL.path {
            if let enclosing = enclosingAppBundle(inPath: resolvedExec.path) {
                considerAppBundle(enclosing)
            }
        }

        // 4. Static parse of small shell-script launchers (<= 64 KB)
        for path in extractReferencedPathsFromLauncherScript(execURL, homeDirectory: homeDirectory) {
            if let enclosing = enclosingAppBundle(inPath: path) {
                considerAppBundle(enclosing)
            }
        }

        return results
    }

    /// Reads a small (`<= 64 KB`) text/shell launcher executable, expands simple `VAR=...` assignments
    /// and `$HOME`/`~`, and returns any absolute paths referenced in the script.
    private static func extractReferencedPathsFromLauncherScript(_ execURL: URL, homeDirectory: URL) -> [String] {
        guard let vals = try? execURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              vals.isRegularFile == true,
              let fileSize = vals.fileSize, fileSize > 0, fileSize <= 65_536,
              let data = try? Data(contentsOf: execURL),
              !data.contains(0),
              let text = String(data: data, encoding: .utf8) else {
            return []
        }
        let trimmedStart = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedStart.hasPrefix("#!") else { return [] }

        let homePath = homeDirectory.standardizedFileURL.path
        var vars: [String: String] = ["HOME": homePath]
        let lines = text.components(separatedBy: .newlines)

        let assignRegex = try? NSRegularExpression(pattern: #"^(?:export\s+)?([A-Za-z_][A-Za-z0-9_]*)=(.*)$"#)
        for rawLine in lines {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            let ns = line as NSString
            if let m = assignRegex?.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)),
               m.numberOfRanges == 3 {
                let key = ns.substring(with: m.range(at: 1))
                var val = ns.substring(with: m.range(at: 2)).trimmingCharacters(in: .whitespaces)
                // Strip trailing inline comment when unquoted
                if !val.hasPrefix("\"") && !val.hasPrefix("'"), let hashIdx = val.firstIndex(of: "#") {
                    val = String(val[..<hashIdx]).trimmingCharacters(in: .whitespaces)
                }
                if (val.hasPrefix("\"") && val.hasSuffix("\"")) || (val.hasPrefix("'") && val.hasSuffix("'")), val.count >= 2 {
                    val = String(val.dropFirst().dropLast())
                }
                if !val.isEmpty {
                    vars[key] = val
                }
            }
        }

        func expand(_ input: String) -> String {
            var s = input
            let sortedKeys = vars.keys.sorted { $0.count > $1.count }
            for _ in 0..<4 {
                var changed = false
                if s.hasPrefix("~/") {
                    s = homePath + String(s.dropFirst())
                    changed = true
                }
                for key in sortedKeys {
                    guard let val = vars[key] else { continue }
                    let braced = "${\(key)}"
                    if s.contains(braced) {
                        s = s.replacingOccurrences(of: braced, with: val)
                        changed = true
                    }
                    let bare = "$\(key)"
                    if s.contains(bare) {
                        // Replace `$KEY` only when not followed by an identifier character
                        if let re = try? NSRegularExpression(pattern: #"\$"# + NSRegularExpression.escapedPattern(for: key) + #"(?![A-Za-z0-9_])"#) {
                            let ns = s as NSString
                            let replaced = re.stringByReplacingMatches(
                                in: s,
                                range: NSRange(location: 0, length: ns.length),
                                withTemplate: NSRegularExpression.escapedTemplate(for: val)
                            )
                            if replaced != s {
                                s = replaced
                                changed = true
                            }
                        }
                    }
                }
                if !changed { break }
            }
            return s
        }

        // Expand variable table itself first
        for key in Array(vars.keys) {
            if let v = vars[key] { vars[key] = expand(v) }
        }

        var candidates: [String] = []
        var seen: Set<String> = []
        func addCandidate(_ raw: String) {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.hasPrefix("/"), trimmed.count > 2, !seen.contains(trimmed) else { return }
            seen.insert(trimmed)
            candidates.append(trimmed)
        }

        for val in vars.values {
            addCandidate(val)
        }

        let quotedRegex = try? NSRegularExpression(pattern: #""([^"]+)"|'([^']+)'"#)
        let bareAppRegex = try? NSRegularExpression(pattern: #"(/[^\s"'`;|&<>]+\.app(?:/[^\s"'`;|&<>]*)?)"#)
        for rawLine in lines {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            let expanded = expand(line)
            let ns = expanded as NSString
            let fullRange = NSRange(location: 0, length: ns.length)
            if let quotedRegex {
                for m in quotedRegex.matches(in: expanded, range: fullRange) {
                    let r1 = m.range(at: 1)
                    let r2 = m.range(at: 2)
                    if r1.location != NSNotFound { addCandidate(ns.substring(with: r1)) }
                    if r2.location != NSNotFound { addCandidate(ns.substring(with: r2)) }
                }
            }
            if let bareAppRegex {
                for m in bareAppRegex.matches(in: expanded, range: fullRange) {
                    addCandidate(ns.substring(with: m.range(at: 1)))
                }
            }
        }
        return candidates
    }

    /// Extracts the enclosing `*.app` bundle URL from a path like `/path/Foo.app` or `/path/Foo.app/Contents/MacOS/Foo`.
    private static func enclosingAppBundle(inPath path: String) -> URL? {
        guard let range = path.range(of: ".app", options: .caseInsensitive) else { return nil }
        let after = range.upperBound
        if after != path.endIndex && path[after] != "/" { return nil }
        let bundlePath = String(path[..<after])
        return URL(fileURLWithPath: bundlePath).standardizedFileURL
    }

    public static func buildMatchProfile(
        for appURL: URL,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) async -> (name: String, bundleID: String, profile: MatchProfile) {
        let stdApp = appURL.standardizedFileURL
        let primaryPlist = (NSDictionary(contentsOf: stdApp.appendingPathComponent("Contents/Info.plist")) as? [String: Any]) ?? [:]
        let primaryBundleID = (primaryPlist["CFBundleIdentifier"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let primaryBundleName = (primaryPlist["CFBundleName"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let primaryDisplayName = (primaryPlist["CFBundleDisplayName"] as? String)
            ?? (primaryBundleName.isEmpty ? nil : primaryBundleName)
            ?? stdApp.deletingPathExtension().lastPathComponent

        let resolvedTargets = resolveLauncherTargets(for: stdApp, homeDirectory: homeDirectory)
        let bundlesToInspect = [stdApp] + resolvedTargets

        var ids: Set<String> = []
        var names: Set<String> = []
        var relatedNames: Set<String> = []
        var relatedIDs: Set<String> = []
        var vendorTokens: Set<String> = []
        var vendorPrefixes: Set<String> = []
        var productTokens: Set<String> = []

        let fm = FileManager.default

        for bundleURL in bundlesToInspect {
            let plistURL = bundleURL.appendingPathComponent("Contents/Info.plist")
            let plist = (NSDictionary(contentsOf: plistURL) as? [String: Any]) ?? [:]
            let bid = (plist["CFBundleIdentifier"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let bName = (plist["CFBundleName"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let dName = (plist["CFBundleDisplayName"] as? String)
                ?? (bName.isEmpty ? nil : bName)
                ?? bundleURL.deletingPathExtension().lastPathComponent
            let executable = plist["CFBundleExecutable"] as? String ?? ""

            if !bid.isEmpty { ids.insert(bid.lowercased()) }

            // Privileged helper tool identifiers declared in Info.plist
            if let helpers = plist["SMPrivilegedExecutables"] as? [String: Any] {
                for k in helpers.keys where !k.isEmpty { ids.insert(k.lowercased()) }
            }

            // Embedded LoginItems, XPCServices, SystemExtensions & Helpers bundle IDs
            for sub in ["Contents/Library/LoginItems", "Contents/XPCServices", "Contents/Library/SystemExtensions", "Contents/Helpers"] {
                let dir = bundleURL.appendingPathComponent(sub)
                if let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
                    for item in items {
                        let subPlist = (NSDictionary(contentsOf: item.appendingPathComponent("Contents/Info.plist")) as? [String: Any]) ?? [:]
                        if let subID = subPlist["CFBundleIdentifier"] as? String, !subID.isEmpty {
                            let lowerSub = subID.lowercased()
                            if !genericEmbeddedHelperPrefixes.contains(where: { lowerSub.hasPrefix($0) }) {
                                ids.insert(lowerSub)
                            }
                        }
                    }
                }
            }

            // Best-effort extraction of App Groups from code signature entitlements
            if let entXML = try? await ProcessRunner.run(
                URL(fileURLWithPath: "/usr/bin/codesign"),
                ["-d", "--entitlements", ":-", bundleURL.path],
                logCategory: "AppCleanse"
            ), let data = entXML.data(using: .utf8),
               let ent = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
               let groups = ent["com.apple.security.application-groups"] as? [String] {
                for g in groups where !g.isEmpty { ids.insert(g.lowercased()) }
            }

            let rawNameCandidates = [dName, bName, bundleURL.deletingPathExtension().lastPathComponent, executable]
            for raw in rawNameCandidates {
                let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.count >= 2 {
                    names.insert(trimmed.lowercased())
                    let noSpaces = trimmed.replacingOccurrences(of: " ", with: "").lowercased()
                    if noSpaces.count >= 2 { names.insert(noSpaces) }
                }
            }

            // Related stripped base names (for catching older versions & edition siblings like 4K vs 4K2 or 4K Video Downloader+ vs 4K Video Downloader)
            for raw in rawNameCandidates where !raw.isEmpty {
                for stem in stripEditionAndVersion(raw) where !names.contains(stem) {
                    relatedNames.insert(stem)
                }
            }

            // Related stripped bundle IDs, vendor tokens/prefixes, and alphanumeric product stems (e.g. "fusion360" -> "fusion 360")
            if !bid.isEmpty {
                let parts = bid.lowercased().split(separator: ".").map(String.init)
                if parts.count >= 3 {
                    let org = parts[1]
                    if org.count >= 4 && !genericVendorTokens.contains(org) {
                        vendorTokens.insert(org)
                        vendorPrefixes.insert("\(parts[0]).\(org)")
                    }
                    if let last = parts.last {
                        let prefix = parts.dropLast().joined(separator: ".")
                        for stem in stripEditionAndVersion(last) {
                            let candidate = "\(prefix).\(stem)"
                            if !ids.contains(candidate) && candidate.count >= 5 {
                                relatedIDs.insert(candidate)
                            }
                        }
                        // Capture specific letters+digits product tokens like "fusion360" -> "fusion360", "fusion 360"
                        if last.count >= 6,
                           let m = last.range(of: #"^([a-z]{4,})(\d{2,4})$"#, options: .regularExpression) {
                            let matched = String(last[m])
                            productTokens.insert(matched)
                            let spaced = matched.replacingOccurrences(
                                of: #"([a-z]+)(\d+)"#,
                                with: "$1 $2",
                                options: .regularExpression
                            )
                            if spaced != matched { productTokens.insert(spaced) }
                        }
                    }
                }
            }
        }

        // Remove exactNames from relatedNames in case a merged target bundle promoted one
        relatedNames.subtract(names)

        return (
            primaryDisplayName,
            primaryBundleID,
            MatchProfile(
                bundleID: primaryBundleID,
                exactIdentifiers: ids,
                exactNames: names,
                relatedIdentifiers: relatedIDs,
                relatedBaseNames: relatedNames,
                bundleVendorTokens: vendorTokens,
                bundleVendorPrefixes: vendorPrefixes,
                productTokens: productTokens,
                resolvedTargetApps: resolvedTargets
            )
        )
    }

    /// Strict direct matcher avoiding false positives on unrelated apps/system files.
    public static func entryMatches(_ entryName: String, profile: MatchProfile, isCrashReportDir: Bool = false) -> Bool {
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
        //    plus vendor-prefixed plists (e.g. `com.4kdownload.4K Video Downloader+.plist`)
        for name in profile.exactNames {
            if lower == name || stem == name { return true }
            if name.count >= 5 && stem.hasSuffix("." + name) { return true }
            if isCrashReportDir && name.count >= 4 {
                if lower.hasPrefix(name + "_") || lower.hasPrefix(name + "-") || lower.hasPrefix(name + ".") {
                    return true
                }
            }
        }

        return false
    }

    /// Evaluates whether a filesystem entry is a plausible older version, edition sibling, or shared vendor file.
    /// Returns a plain-English reason if matched, or `nil`.
    public static func relatedMatchReason(
        for entryName: String,
        profile: MatchProfile,
        discoveredVendorPrefixes: Set<String>,
        soleVendorTokens: Set<String> = []
    ) -> String? {
        let lower = entryName.lowercased()
        let stem = (entryName as NSString).deletingPathExtension.lowercased()

        // 1. Related / stripped bundle ID (e.g. `com.openmedia.4kvideodownloader` when uninstalling `...plus`)
        for rid in profile.relatedIdentifiers where rid.count >= 5 {
            if lower == rid || stem == rid
                || lower.hasPrefix(rid + ".") || lower.hasPrefix(rid + "-") || lower.hasPrefix(rid + "_")
                || lower.hasSuffix("." + rid) {
                return "Matches an older or related version's bundle ID"
            }
        }

        // 2. Bundle ID prefix sibling (e.g. `com.vendor.4k` vs `com.vendor.4k2` or `com.vendor.app` vs `com.vendor.app2`)
        if !profile.bundleID.isEmpty {
            let lowerBID = profile.bundleID.lowercased()
            if lowerBID.count >= 5, isVersionOrEditionVariant(candidate: stem, of: lowerBID) || isVersionOrEditionVariant(candidate: lower, of: lowerBID) {
                return "Matches a differently versioned bundle ID"
            }
        }

        // 3. Stripped base name match (e.g. `4K Video Downloader` when uninstalling `4K Video Downloader+`)
        for base in profile.relatedBaseNames {
            if base.count >= 4 {
                if lower == base || stem == base || stem.hasSuffix("." + base) {
                    return "Similarly named — likely an older or related version"
                }
                if isVersionOrEditionVariant(candidate: stem, of: base) || isVersionOrEditionVariant(candidate: lower, of: base) {
                    return "Similarly named — likely an older or related version"
                }
            } else if base.count >= 2 {
                // Short names like "4k" -> only match exact equality or `com.<vendor>.4k` to avoid false positives
                if lower == base || stem == base || stem.hasSuffix("." + base) {
                    return "Similarly named — may belong to an older or related version"
                }
            }
        }

        // 4. Forward version/edition variant of an exact name (e.g. uninstalling "4K" when "4K2" or "4K+" exists,
        //    or uninstalling "App" when "App 2" / "App Pro" exists)
        for exact in profile.exactNames {
            if exact.count >= 4 {
                if isVersionOrEditionVariant(candidate: stem, of: exact) || isVersionOrEditionVariant(candidate: lower, of: exact) {
                    return "Similarly named — may belong to another version"
                }
                if let dotRange = stem.range(of: ".", options: .backwards) {
                    let afterDot = String(stem[dotRange.upperBound...])
                    if isVersionOrEditionVariant(candidate: afterDot, of: exact) {
                        return "Similarly named preference — may belong to another version"
                    }
                }
            } else if exact.count >= 2 {
                // Short exact name like "4k": match strict digit/`+` suffix like "4k2", "4k+", "4k 2" (not arbitrary words)
                if isStrictShortVersionVariant(candidate: stem, of: exact) || isStrictShortVersionVariant(candidate: lower, of: exact) {
                    return "Similarly named — may belong to another version"
                }
            }
        }

        // 5. Discovered or sole-vendor reverse-DNS prefix (e.g. `com.4kdownload.Applications.plist`, `com.Autodesk.streamer`)
        for vp in discoveredVendorPrefixes where vp.count >= 5 {
            if lower.hasPrefix(vp + ".") || stem == vp || lower == vp {
                return "Shared \(vp) vendor file"
            }
        }

        // 6. Specific product token from bundle ID (e.g. `fusion360` / `fusion 360` -> `Fusion 360 CAM`)
        for pt in profile.productTokens where pt.count >= 6 {
            if lower == pt || stem == pt
                || lower.hasPrefix(pt + " ") || lower.hasPrefix(pt + "-") || lower.hasPrefix(pt + "_")
                || lower.hasSuffix(" " + pt) || stem.hasSuffix("." + pt) {
                return "Matches \(pt) product data"
            }
        }

        // 7. Sole-vendor org prefix/folder (e.g. `autodesk.webdeploy.streamer.log`, `~/.config/Autodesk`)
        //    Only active when NO other installed app belongs to this vendor.
        for org in soleVendorTokens where org.count >= 4 {
            if lower.hasPrefix(org + ".") {
                return "Shared \(org) vendor file"
            }
            if lower == org {
                return "Shared \(entryName) vendor folder (no other \(entryName) apps installed)"
            }
        }

        return nil
    }

    /// True if `candidate` equals `base` plus ONLY a version number or edition suffix (e.g. `"coolapp 2"`, `"coolapp+"`, `"coolapp pro"`).
    /// Rejects unrelated suffixes like `"coolappotherthing"`.
    private static func isVersionOrEditionVariant(candidate: String, of base: String) -> Bool {
        guard candidate != base, candidate.hasPrefix(base) else { return false }
        let tail = String(candidate.dropFirst(base.count))
        if tail.isEmpty { return false }
        // Pure `+` or digits ("4k video downloader+", "coolapp2")
        if tail.range(of: #"^(\++|[\s\-_]*v?\d+(\.\d+)*)$"#, options: .regularExpression) != nil {
            return true
        }
        // Known edition suffix (" pro", " plus", " lite", "plus", etc.)
        let trimmedTail = tail.trimmingCharacters(in: CharacterSet(charactersIn: " -_."))
        if editionWordSuffixes.contains(trimmedTail) {
            return true
        }
        return false
    }

    /// Stricter variant check for short names (2–3 chars like `"4k"`): allows `"4k2"`, `"4k 2"`, `"4k+"`, `"4k pro"`.
    private static func isStrictShortVersionVariant(candidate: String, of base: String) -> Bool {
        guard candidate != base, candidate.hasPrefix(base) else { return false }
        let tail = String(candidate.dropFirst(base.count))
        if tail.range(of: #"^(\++|[\s\-_]?\d+(\.\d+)*)$"#, options: .regularExpression) != nil {
            return true
        }
        for suffix in ["plus", "pro", "lite", "beta"] {
            if tail == " " + suffix || tail == "-" + suffix {
                return true
            }
        }
        return false
    }

    /// Extracts reverse-DNS / vendor prefix from a vendor-prefixed plist stem like `com.4kdownload.4K Video Downloader+`.
    private static func extractVendorPrefix(fromMatchedPlist entryName: String, profile: MatchProfile) -> String? {
        let stem = (entryName as NSString).deletingPathExtension.lowercased()
        for name in profile.exactNames where name.count >= 5 && stem.hasSuffix("." + name) {
            let prefix = String(stem.dropLast(name.count + 1))
            let parts = prefix.split(separator: ".").map(String.init)
            if parts.count >= 2, let org = parts.last, org.count >= 4, !genericVendorTokens.contains(org) {
                return prefix
            }
        }
        return nil
    }

    /// Extracts vendor reverse-DNS prefix from a vendor folder name like `4kdownload.com` -> `com.4kdownload`.
    private static func vendorPrefixFromFolderName(_ folderName: String) -> String? {
        let lower = folderName.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = lower.split(separator: ".").map(String.init)
        if parts.count == 2 {
            // e.g. "4kdownload.com" -> "com.4kdownload"
            let first = parts[0], second = parts[1]
            if ["com", "org", "net", "io", "app", "co", "dev"].contains(second),
               first.count >= 4, !genericVendorTokens.contains(first) {
                return "\(second).\(first)"
            }
            if ["com", "org", "net", "io", "app", "co", "dev"].contains(first),
               second.count >= 4, !genericVendorTokens.contains(second) {
                return lower
            }
        }
        return nil
    }

    /// Discovers companion utility and uninstaller `.app` bundles installed alongside `targetApp`
    /// (e.g. `Remove Autodesk Fusion.app`, `Autodesk Fusion Service Utility.app`, `Uninstall Foo.app`).
    /// Deliberately excludes distinct sibling versions/editions (e.g. `4K2.app`, `Slack Beta.app`) or separate suite apps.
    private static func findCompanionApps(
        for targetApp: URL,
        appName: String,
        profile: MatchProfile,
        in appDirs: [URL],
        homeDirectory: URL
    ) -> [(url: URL, reason: String)] {
        let fm = FileManager.default
        let targetPath = targetApp.standardizedFileURL.path
        let targetResolvedPaths = Set(profile.resolvedTargetApps.map { $0.standardizedFileURL.path })
        // Ancestor deployment directories (up to 3 levels above resolved target app, stopping before Application Support / home)
        let stopDirs: Set<String> = [
            homeDirectory.standardizedFileURL.path,
            homeDirectory.appendingPathComponent("Library").standardizedFileURL.path,
            homeDirectory.appendingPathComponent("Library/Application Support").standardizedFileURL.path,
            "/Applications", "/Library", "/Library/Application Support", "/"
        ]
        var targetDeploymentAncestors: Set<String> = []
        for t in profile.resolvedTargetApps {
            var cur = t.standardizedFileURL.deletingLastPathComponent()
            for _ in 0..<3 {
                if stopDirs.contains(cur.path) { break }
                targetDeploymentAncestors.insert(cur.path)
                cur = cur.deletingLastPathComponent()
            }
        }

        // Candidate directories: all Applications dirs + any vendor-named subfolder inside them (e.g. /Applications/Autodesk)
        var candidateApps: [URL] = []
        var seenApps: Set<String> = [targetPath]
        for dir in appDirs {
            guard let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else { continue }
            for item in items {
                let std = item.standardizedFileURL
                if std.pathExtension.lowercased() == "app" {
                    if !seenApps.contains(std.path) {
                        seenApps.insert(std.path)
                        candidateApps.append(std)
                    }
                } else {
                    let isDir = (try? item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
                    if isDir && profile.bundleVendorTokens.contains(item.lastPathComponent.lowercased()),
                       let subItems = try? fm.contentsOfDirectory(at: item, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
                        for sub in subItems where sub.pathExtension.lowercased() == "app" {
                            let subStd = sub.standardizedFileURL
                            if !seenApps.contains(subStd.path) {
                                seenApps.insert(subStd.path)
                                candidateApps.append(subStd)
                            }
                        }
                    }
                }
            }
        }

        // Exact app names eligible for companion name patterns (ignore short names & bare vendor names)
        let matchableNames = profile.exactNames.filter {
            $0.count >= 4 && !profile.bundleVendorTokens.contains($0)
        }

        var companions: [(url: URL, reason: String)] = []
        for cand in candidateApps {
            if isSystemApp(cand) { continue }
            let plist = (NSDictionary(contentsOf: cand.appendingPathComponent("Contents/Info.plist")) as? [String: Any]) ?? [:]
            let candBID = (plist["CFBundleIdentifier"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let candStem = cand.deletingPathExtension().lastPathComponent.lowercased()
            let candDisplay = ((plist["CFBundleDisplayName"] as? String) ?? (plist["CFBundleName"] as? String) ?? candStem)
                .trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let candNames = Set([candStem, candDisplay])

            // Check 1: Launcher script points to the EXACT same target .app or deployment tree
            if !targetResolvedPaths.isEmpty {
                let candTargets = resolveLauncherTargets(for: cand, homeDirectory: homeDirectory)
                if candTargets.contains(where: { targetResolvedPaths.contains($0.standardizedFileURL.path) }) {
                    companions.append((cand, "Companion utility launching the same app"))
                    continue
                }
                if !targetDeploymentAncestors.isEmpty,
                   let execName = plist["CFBundleExecutable"] as? String, !execName.isEmpty {
                    let execURL = cand.appendingPathComponent("Contents/MacOS").appendingPathComponent(execName)
                    let refPaths = extractReferencedPathsFromLauncherScript(execURL, homeDirectory: homeDirectory)
                    if refPaths.contains(where: { ref in
                        targetDeploymentAncestors.contains(where: { anc in ref == anc || ref.hasPrefix(anc + "/") })
                    }) {
                        let isUninstaller = candNames.contains(where: { n in
                            companionUninstallerPrefixes.contains(where: { n.hasPrefix($0 + " ") })
                                || companionUninstallerSuffixes.contains(where: { n.contains($0) })
                        })
                        companions.append((cand, isUninstaller ? "Companion uninstaller for \(appName)" : "Companion utility for \(appName)"))
                        continue
                    }
                }
            }

            // Check 2: Explicit companion/uninstaller naming pattern (guard against conflicting vendor org)
            if !candBID.isEmpty && !profile.bundleVendorTokens.isEmpty {
                let parts = candBID.split(separator: ".").map(String.init)
                if parts.count >= 3 {
                    let candOrg = parts[1]
                    if candOrg.count >= 4 && !genericVendorTokens.contains(candOrg) && !profile.bundleVendorTokens.contains(candOrg) {
                        continue
                    }
                }
            }

            var matchedReason: String? = nil
            outer: for cn in candNames {
                for exact in matchableNames {
                    for pref in companionUninstallerPrefixes {
                        for sep in [" ", "-", "_"] {
                            if cn == "\(pref)\(sep)\(exact)" {
                                matchedReason = "Companion uninstaller for \(appName)"
                                break outer
                            }
                        }
                    }
                    for suf in companionUninstallerSuffixes {
                        for sep in [" ", "-", "_"] {
                            if cn == "\(exact)\(sep)\(suf)" {
                                matchedReason = "Companion uninstaller for \(appName)"
                                break outer
                            }
                        }
                    }
                    for suf in companionUtilitySuffixes {
                        for sep in [" ", "-", "_"] {
                            if cn == "\(exact)\(sep)\(suf)" {
                                matchedReason = "Companion utility for \(appName)"
                                break outer
                            }
                        }
                    }
                }
            }
            if let reason = matchedReason {
                companions.append((cand, reason))
            }
        }
        return companions
    }

    /// Collects names and bundle IDs of other currently installed `.app` bundles so related suggestions
    /// never accidentally propose removing another installed application's files.
    private struct InstalledApp {
        var names: Set<String> = []
        var bundleIDs: Set<String> = []
    }

    private static func installedOtherApps(excluding excludedPaths: Set<String>, in appDirs: [URL]) -> (names: Set<String>, bundleIDs: Set<String>, apps: [InstalledApp]) {
        let fm = FileManager.default
        var names: Set<String> = []
        var bundleIDs: Set<String> = []
        var apps: [InstalledApp] = []

        func recordApp(_ item: URL) {
            let stdPath = item.standardizedFileURL.path
            if excludedPaths.contains(stdPath) { return }
            var app = InstalledApp()
            defer {
                names.formUnion(app.names)
                bundleIDs.formUnion(app.bundleIDs)
                apps.append(app)
            }
            let stem = item.deletingPathExtension().lastPathComponent.lowercased()
            if !stem.isEmpty { app.names.insert(stem) }
            let plistURL = item.appendingPathComponent("Contents/Info.plist")
            if let plist = NSDictionary(contentsOf: plistURL) as? [String: Any] {
                if let bid = (plist["CFBundleIdentifier"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !bid.isEmpty {
                    app.bundleIDs.insert(bid)
                }
                if let dn = (plist["CFBundleDisplayName"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !dn.isEmpty {
                    app.names.insert(dn)
                }
                if let bn = (plist["CFBundleName"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !bn.isEmpty {
                    app.names.insert(bn)
                }
            }
        }

        for dir in appDirs {
            guard let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else { continue }
            for item in items {
                if item.pathExtension.lowercased() == "app" {
                    recordApp(item)
                } else if (try? item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true,
                          let subItems = try? fm.contentsOfDirectory(at: item, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
                    for sub in subItems where sub.pathExtension.lowercased() == "app" {
                        recordApp(sub)
                    }
                }
            }
        }
        return (names, bundleIDs, apps)
    }

    /// Org segment of a reverse-DNS bundle ID (e.g. `com.macpaw.site.theunarchiver` -> `macpaw`).
    private static func org(ofBundleID bid: String) -> String? {
        let parts = bid.lowercased().split(separator: ".")
        return parts.count >= 2 ? String(parts[1]) : nil
    }

    /// True if a folder is shared by unrelated apps rather than belonging to the target app's vendor:
    /// either a known SDK folder, or one that also holds data for an installed app from a different maker.
    private static func isSharedFolder(
        named folderName: String,
        children: [URL],
        profile: MatchProfile,
        otherApps: [InstalledApp]
    ) -> Bool {
        let lower = folderName.lowercased()
        if sharedSDKFolders.contains(lower) { return true }
        var targetOrgs = profile.bundleVendorTokens
        if let own = org(ofBundleID: profile.bundleID) { targetOrgs.insert(own) }
        // Without a known maker we can't call anyone else "different"; a folder named after the maker is theirs
        guard !targetOrgs.isEmpty, !targetOrgs.contains(lower) else { return false }
        let otherMakers = otherApps.filter { app in
            let orgs = app.bundleIDs.compactMap { org(ofBundleID: $0) }
            return !orgs.isEmpty && targetOrgs.isDisjoint(with: orgs)
        }
        return children.contains { child in
            let name = child.lastPathComponent
            guard !entryMatches(name, profile: profile) else { return false }
            return otherMakers.contains { matchesInstalledOtherApp(name, otherNames: $0.names, otherBundleIDs: $0.bundleIDs) }
        }
    }

    /// True if any other installed app appears to belong to `org` (by bundle ID org segment or app name word).
    private static func hasOtherInstalledAppForVendor(
        org: String,
        otherNames: Set<String>,
        otherBundleIDs: Set<String>
    ) -> Bool {
        for bid in otherBundleIDs {
            let parts = bid.split(separator: ".").map(String.init)
            if parts.count >= 2 && parts[1] == org { return true }
        }
        for name in otherNames {
            let words = name.components(separatedBy: CharacterSet.alphanumerics.inverted)
            if words.contains(org) { return true }
        }
        return false
    }

    private static func matchesInstalledOtherApp(_ entryName: String, otherNames: Set<String>, otherBundleIDs: Set<String>) -> Bool {
        let lower = entryName.lowercased()
        let stem = (entryName as NSString).deletingPathExtension.lowercased()
        if otherNames.contains(lower) || otherNames.contains(stem) { return true }
        for bid in otherBundleIDs where bid.count >= 5 {
            if lower == bid || stem == bid || lower.hasPrefix(bid + ".") || lower.hasSuffix("." + bid) {
                return true
            }
        }
        for name in otherNames where name.count >= 5 {
            if stem.hasSuffix("." + name) { return true }
        }
        return false
    }

    /// Deeply scans all user & system Library locations (including launcher targets, companion apps,
    /// 2-level vendor subfolders, ~/.config, and CrashReporter), returning Direct matches (checked by default)
    /// and Possibly Related / Old Version / Sole-Vendor matches (unchecked by default).
    public static func scan(appURL: URL, roots: ScanRoots = .live) async -> AppScanResult {
        let stdApp = appURL.standardizedFileURL
        let home = roots.homeDirectory
        let sysLib = roots.systemLibrary
        let (appName, bundleID, profile) = await buildMatchProfile(for: stdApp, homeDirectory: home)
        let running = await MainActor.run {
            let checkIDs = profile.exactIdentifiers.union(bundleID.isEmpty ? [] : [bundleID.lowercased()])
            return checkIDs.contains { bid in
                !NSRunningApplication.runningApplications(withBundleIdentifier: bid).isEmpty
            }
        }

        if isSystemApp(stdApp) {
            return AppScanResult(
                appURL: stdApp, appName: appName, bundleID: bundleID,
                isRunning: running, artifacts: [], blockedDirectoryCount: 0, isSystemProtected: true
            )
        }

        let fm = FileManager.default
        let companionApps = findCompanionApps(
            for: stdApp,
            appName: appName,
            profile: profile,
            in: roots.applicationsDirs,
            homeDirectory: home
        )
        var excludedFromOther: Set<String> = [stdApp.path]
        for t in profile.resolvedTargetApps { excludedFromOther.insert(t.standardizedFileURL.path) }
        for c in companionApps { excludedFromOther.insert(c.url.standardizedFileURL.path) }
        let otherInstalled = installedOtherApps(excluding: excludedFromOther, in: roots.applicationsDirs)

        // Vendors that have NO other installed apps on this Mac
        let soleVendorTokens = Set(profile.bundleVendorTokens.filter { org in
            !hasOtherInstalledAppForVendor(org: org, otherNames: otherInstalled.names, otherBundleIDs: otherInstalled.bundleIDs)
        })
        let soleVendorPrefixes = Set(profile.bundleVendorPrefixes.filter { vp in
            let parts = vp.split(separator: ".").map(String.init)
            let org = parts.count >= 2 ? parts[1] : ""
            return soleVendorTokens.contains(org)
                && !otherInstalled.bundleIDs.contains(where: { $0.hasPrefix(vp + ".") })
        })

        var seenPaths: Set<String> = []
        var found: [AppArtifact] = []
        var blockedCount = 0

        func addArtifact(
            _ url: URL,
            category: AppArtifactCategory,
            confidence: AppArtifactConfidence = .direct,
            reason: String? = nil,
            warning: String? = nil
        ) {
            let std = url.standardizedFileURL
            let path = std.path
            guard !seenPaths.contains(path) else { return }
            // Enforce non-overlapping invariant: never add both a directory and a file/folder inside it
            if seenPaths.contains(where: { existing in
                path.hasPrefix(existing + "/") || existing.hasPrefix(path + "/")
            }) {
                return
            }
            seenPaths.insert(path)
            let parentWritable = fm.isWritableFile(atPath: std.deletingLastPathComponent().path)
            // Moving a link only touches its folder; the writable check would follow it to the target
            let selfWritable = AppCleanseLeftovers.isLink(std) || fm.isWritableFile(atPath: path)
            let needsAdmin = path.hasPrefix("/Library") || !parentWritable || !selfWritable
            let size = directorySize(std)
            found.append(AppArtifact(
                url: std,
                category: category,
                sizeBytes: size,
                requiresAdmin: needsAdmin,
                confidence: confidence,
                matchReason: reason,
                warning: warning
            ))
        }

        // Always include the dropped .app bundle first, plus any dereferenced real target app & companion apps
        addArtifact(stdApp, category: .appBundle, confidence: .direct)
        for targetApp in profile.resolvedTargetApps {
            addArtifact(
                targetApp,
                category: .appBundle,
                confidence: .direct,
                reason: "Actual app bundle launched by \(stdApp.lastPathComponent)"
            )
        }
        for companion in companionApps {
            addArtifact(
                companion.url,
                category: .appBundle,
                confidence: .direct,
                reason: companion.reason
            )
        }

        struct SearchDir {
            let url: URL
            let category: AppArtifactCategory
            let scanVendorSubdirs: Bool
            let isCrashReportDir: Bool
        }

        var allSearchDirs: [SearchDir] = [
            // User Library
            SearchDir(url: home.appendingPathComponent("Library/Application Support"), category: .userData, scanVendorSubdirs: true, isCrashReportDir: false),
            SearchDir(url: home.appendingPathComponent("Library/Application Support/CrashReporter"), category: .userData, scanVendorSubdirs: false, isCrashReportDir: true),
            SearchDir(url: home.appendingPathComponent("Library/Caches"), category: .userData, scanVendorSubdirs: true, isCrashReportDir: false),
            SearchDir(url: home.appendingPathComponent("Library/Containers"), category: .userData, scanVendorSubdirs: false, isCrashReportDir: false),
            SearchDir(url: home.appendingPathComponent("Library/Group Containers"), category: .userData, scanVendorSubdirs: false, isCrashReportDir: false),
            SearchDir(url: home.appendingPathComponent("Library/HTTPStorages"), category: .userData, scanVendorSubdirs: false, isCrashReportDir: false),
            SearchDir(url: home.appendingPathComponent("Library/WebKit"), category: .userData, scanVendorSubdirs: false, isCrashReportDir: false),
            SearchDir(url: home.appendingPathComponent("Library/Cookies"), category: .userData, scanVendorSubdirs: false, isCrashReportDir: false),
            SearchDir(url: home.appendingPathComponent("Library/Logs"), category: .userData, scanVendorSubdirs: true, isCrashReportDir: false),
            SearchDir(url: home.appendingPathComponent("Library/Logs/DiagnosticReports"), category: .userData, scanVendorSubdirs: false, isCrashReportDir: true),
            SearchDir(url: home.appendingPathComponent("Library/Application Scripts"), category: .userData, scanVendorSubdirs: false, isCrashReportDir: false),
            SearchDir(url: home.appendingPathComponent("Library/Preferences"), category: .preferences, scanVendorSubdirs: false, isCrashReportDir: false),
            SearchDir(url: home.appendingPathComponent("Library/Preferences/ByHost"), category: .preferences, scanVendorSubdirs: false, isCrashReportDir: false),
            SearchDir(url: home.appendingPathComponent("Library/Saved Application State"), category: .preferences, scanVendorSubdirs: false, isCrashReportDir: false),
            SearchDir(url: home.appendingPathComponent(".config"), category: .preferences, scanVendorSubdirs: true, isCrashReportDir: false),
            SearchDir(url: home.appendingPathComponent("Library/LaunchAgents"), category: .launchHelpers, scanVendorSubdirs: false, isCrashReportDir: false),
            SearchDir(url: home.appendingPathComponent("Library/Contextual Menu Items"), category: .launchHelpers, scanVendorSubdirs: false, isCrashReportDir: false),
            SearchDir(url: home.appendingPathComponent("Library/QuickLook"), category: .launchHelpers, scanVendorSubdirs: false, isCrashReportDir: false),
            SearchDir(url: home.appendingPathComponent("Library/Internet Plug-Ins"), category: .launchHelpers, scanVendorSubdirs: false, isCrashReportDir: false),
            SearchDir(url: home.appendingPathComponent("Library/PreferencePanes"), category: .launchHelpers, scanVendorSubdirs: false, isCrashReportDir: false),
            SearchDir(url: home.appendingPathComponent("Library/Services"), category: .launchHelpers, scanVendorSubdirs: false, isCrashReportDir: false),
            SearchDir(url: home.appendingPathComponent("Library/Audio/Plug-Ins"), category: .launchHelpers, scanVendorSubdirs: false, isCrashReportDir: false),
            // System Library
            SearchDir(url: sysLib.appendingPathComponent("Application Support"), category: .systemAdmin, scanVendorSubdirs: true, isCrashReportDir: false),
            SearchDir(url: sysLib.appendingPathComponent("Caches"), category: .systemAdmin, scanVendorSubdirs: true, isCrashReportDir: false),
            SearchDir(url: sysLib.appendingPathComponent("Preferences"), category: .systemAdmin, scanVendorSubdirs: false, isCrashReportDir: false),
            SearchDir(url: sysLib.appendingPathComponent("Logs"), category: .systemAdmin, scanVendorSubdirs: false, isCrashReportDir: false),
            SearchDir(url: sysLib.appendingPathComponent("Logs/DiagnosticReports"), category: .systemAdmin, scanVendorSubdirs: false, isCrashReportDir: true),
            SearchDir(url: sysLib.appendingPathComponent("LaunchAgents"), category: .launchHelpers, scanVendorSubdirs: false, isCrashReportDir: false),
            SearchDir(url: sysLib.appendingPathComponent("LaunchDaemons"), category: .launchHelpers, scanVendorSubdirs: false, isCrashReportDir: false),
            SearchDir(url: sysLib.appendingPathComponent("PrivilegedHelperTools"), category: .launchHelpers, scanVendorSubdirs: false, isCrashReportDir: false),
            SearchDir(url: sysLib.appendingPathComponent("Internet Plug-Ins"), category: .systemAdmin, scanVendorSubdirs: false, isCrashReportDir: false),
            SearchDir(url: sysLib.appendingPathComponent("Audio/Plug-Ins"), category: .systemAdmin, scanVendorSubdirs: false, isCrashReportDir: false)
        ]

        if let darwinCache = roots.darwinUserCacheDir {
            allSearchDirs.append(SearchDir(url: darwinCache, category: .userData, scanVendorSubdirs: false, isCrashReportDir: false))
        }

        // Cache depth-1 listings so Pass 2 doesn't re-read directories from disk
        var cachedEntries: [(dir: SearchDir, entries: [URL])] = []
        var discoveredVendorDirs: [(url: URL, category: AppArtifactCategory, vendorName: String, isSoleVendor: Bool, isShared: Bool)] = []
        var discoveredVendorDirPaths: Set<String> = []
        var discoveredVendorPrefixes: Set<String> = []

        // PASS 1: Direct matches (depth 1 + depth 2 vendor folders)
        for sdir in allSearchDirs {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: sdir.url.path, isDirectory: &isDir), isDir.boolValue else { continue }
            do {
                let entries = try fm.contentsOfDirectory(
                    at: sdir.url,
                    includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                    options: [.skipsHiddenFiles]
                )
                cachedEntries.append((sdir, entries))

                for entry in entries {
                    let name = entry.lastPathComponent
                    if entryMatches(name, profile: profile, isCrashReportDir: sdir.isCrashReportDir) {
                        addArtifact(entry, category: sdir.category, confidence: .direct)
                        if let vp = extractVendorPrefix(fromMatchedPlist: name, profile: profile) {
                            discoveredVendorPrefixes.insert(vp)
                        }
                        continue
                    }

                    // Depth-2 vendor folder scan (e.g. `Application Support/4kdownload.com/4K Video Downloader+` or `Application Support/Autodesk/...`)
                    if sdir.scanVendorSubdirs {
                        let vals = try? entry.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                        guard vals?.isDirectory == true, vals?.isSymbolicLink != true else { continue }
                        let lowerName = name.lowercased()
                        if lowerName.hasPrefix("com.apple.") || skippedVendorSubdirs.contains(lowerName) || lowerName.hasSuffix(".app") {
                            continue
                        }
                        guard let children = try? fm.contentsOfDirectory(at: entry, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else {
                            continue
                        }
                        var matchedInside = false
                        for child in children {
                            if entryMatches(child.lastPathComponent, profile: profile, isCrashReportDir: false) {
                                addArtifact(child, category: sdir.category, confidence: .direct)
                                matchedInside = true
                            }
                        }
                        let entryStdPath = entry.standardizedFileURL.path
                        let containsTargetApp = seenPaths.contains(where: { $0.hasPrefix(entryStdPath + "/") })
                        let isSoleVendorDir = soleVendorTokens.contains(lowerName)
                            || (vendorPrefixFromFolderName(name).map { soleVendorPrefixes.contains($0) } ?? false)

                        if matchedInside || containsTargetApp || (isSoleVendorDir && !children.isEmpty) {
                            let isShared = isSharedFolder(named: name, children: children, profile: profile, otherApps: otherInstalled.apps)
                            if !discoveredVendorDirPaths.contains(entryStdPath) {
                                discoveredVendorDirPaths.insert(entryStdPath)
                                discoveredVendorDirs.append((entry, sdir.category, name, isSoleVendorDir, isShared))
                            }
                            if !isShared, let vp = vendorPrefixFromFolderName(name) {
                                discoveredVendorPrefixes.insert(vp)
                            }
                        }
                    }
                }
            } catch {
                // Usually TCC / Full Disk Access restriction on protected Library folders
                blockedCount += 1
            }
        }

        // Things name-matching can't see: startup files by what they launch, Terminal shortcuts, hidden home folders
        let ownApps = found.filter { $0.category == .appBundle }.map(\.url)
        let startupDirs = [home.appendingPathComponent("Library/LaunchAgents"), sysLib.appendingPathComponent("LaunchAgents"), sysLib.appendingPathComponent("LaunchDaemons")]
        let commandDirs = [home.appendingPathComponent(".local/bin"), home.appendingPathComponent("bin")] + roots.commandDirs
        for m in AppCleanseLeftovers.startupFiles(in: startupDirs, launching: found.filter { $0.confidence == .direct }.map(\.url)) {
            addArtifact(m.url, category: .launchHelpers, confidence: m.confidence, reason: m.reason)
        }
        for m in AppCleanseLeftovers.terminalShortcuts(in: commandDirs, into: ownApps) {
            addArtifact(m.url, category: .launchHelpers, confidence: m.confidence, reason: m.reason)
        }
        for m in AppCleanseLeftovers.hiddenFolders(home: home, profile: profile, belongsToOtherApp: {
            matchesInstalledOtherApp($0, otherNames: otherInstalled.names, otherBundleIDs: otherInstalled.bundleIDs)
        }) {
            addArtifact(m.url, category: .userData, confidence: m.confidence, reason: m.reason, warning: m.warning)
        }

        // Check if another installed app shares any discovered vendor prefix so we don't suggest shared vendor prefs while another sibling app is installed
        let safeVendorPrefixes = discoveredVendorPrefixes
            .filter { vp in !otherInstalled.bundleIDs.contains(where: { $0.hasPrefix(vp + ".") }) }
            .union(soleVendorPrefixes)

        /// Walks down a directory that contains an already-added artifact (like `Autodesk/webdeploy` containing the launched `.app`)
        /// and surfaces non-overlapping sibling folders/files along that chain (e.g. `webdeploy/meta`, symlinks) without double-counting.
        func addNonOverlappingSiblings(
            alongAncestor dir: URL,
            category: AppArtifactCategory,
            label: String,
            depth: Int = 0
        ) {
            guard depth < 6 else { return }
            guard let children = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey], options: [.skipsHiddenFiles]) else {
                return
            }
            for child in children {
                let cStd = child.standardizedFileURL
                let cPath = cStd.path
                if seenPaths.contains(cPath) { continue }
                if seenPaths.contains(where: { $0.hasPrefix(cPath + "/") }) {
                    addNonOverlappingSiblings(alongAncestor: child, category: category, label: label, depth: depth + 1)
                } else {
                    if matchesInstalledOtherApp(child.lastPathComponent, otherNames: otherInstalled.names, otherBundleIDs: otherInstalled.bundleIDs) {
                        continue
                    }
                    addArtifact(
                        child,
                        category: category,
                        confidence: .related,
                        reason: "Inside \(label) alongside launched app"
                    )
                }
            }
        }

        // PASS 2: Possibly related / older version / shared vendor matches (unchecked by default)
        // 2a. Sibling folders inside discovered vendor directories (e.g. `4kdownload.com/4K Video Downloader`, `Autodesk/*`)
        for vdir in discoveredVendorDirs {
            guard let children = try? fm.contentsOfDirectory(at: vdir.url, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else {
                continue
            }
            for child in children {
                let std = child.standardizedFileURL
                if seenPaths.contains(std.path) { continue }
                // If this child is an ancestor of an already-added direct artifact (e.g. `webdeploy` containing the launched `.app`),
                // walk down and add only its non-overlapping siblings so we never double-count or break Trash/Recover.
                if seenPaths.contains(where: { $0.hasPrefix(std.path + "/") }) {
                    addNonOverlappingSiblings(
                        alongAncestor: child,
                        category: vdir.category,
                        label: "\(vdir.vendorName)/\(child.lastPathComponent)"
                    )
                    continue
                }
                let childName = child.lastPathComponent
                if matchesInstalledOtherApp(childName, otherNames: otherInstalled.names, otherBundleIDs: otherInstalled.bundleIDs) {
                    continue
                }
                let matchReason = relatedMatchReason(
                    for: childName,
                    profile: profile,
                    discoveredVendorPrefixes: safeVendorPrefixes,
                    soleVendorTokens: soleVendorTokens
                )
                // Neighbours in a shared folder need their own evidence; location alone isn't enough
                if vdir.isShared && matchReason == nil { continue }
                let defaultReason = vdir.isSoleVendor
                    ? "Inside shared \(vdir.vendorName) folder (no other \(vdir.vendorName) apps installed)"
                    : "Inside shared \(vdir.vendorName) folder — may be an older or related version"
                addArtifact(child, category: vdir.category, confidence: .related, reason: matchReason ?? defaultReason)
            }
        }

        // 2b. Depth-1 & depth-2 related matches across all Library directories
        for (sdir, entries) in cachedEntries {
            for entry in entries {
                let std = entry.standardizedFileURL
                if seenPaths.contains(std.path) { continue }
                let name = entry.lastPathComponent

                if matchesInstalledOtherApp(name, otherNames: otherInstalled.names, otherBundleIDs: otherInstalled.bundleIDs) {
                    continue
                }

                // Skip entries already expanded as vendor directories so we don't also propose the whole parent folder
                if !discoveredVendorDirPaths.contains(std.path),
                   let reason = relatedMatchReason(
                    for: name,
                    profile: profile,
                    discoveredVendorPrefixes: safeVendorPrefixes,
                    soleVendorTokens: soleVendorTokens
                   ) {
                    addArtifact(entry, category: sdir.category, confidence: .related, reason: reason)
                    continue
                }

                // Also check depth-2 inside vendor folders for related base names (e.g. uninstalling `4K2` while `vendor/4K` exists)
                if sdir.scanVendorSubdirs && !discoveredVendorDirPaths.contains(std.path) {
                    let vals = try? entry.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                    guard vals?.isDirectory == true, vals?.isSymbolicLink != true else { continue }
                    let lowerName = name.lowercased()
                    if lowerName.hasPrefix("com.apple.") || skippedVendorSubdirs.contains(lowerName) || lowerName.hasSuffix(".app") {
                        continue
                    }
                    guard let children = try? fm.contentsOfDirectory(at: entry, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else {
                        continue
                    }
                    for child in children {
                        let cStd = child.standardizedFileURL
                        if seenPaths.contains(cStd.path) { continue }
                        let cName = child.lastPathComponent
                        if matchesInstalledOtherApp(cName, otherNames: otherInstalled.names, otherBundleIDs: otherInstalled.bundleIDs) {
                            continue
                        }
                        if let reason = relatedMatchReason(
                            for: cName,
                            profile: profile,
                            discoveredVendorPrefixes: [],
                            soleVendorTokens: []
                        ) {
                            addArtifact(child, category: sdir.category, confidence: .related, reason: reason)
                        }
                    }
                }
            }
        }

        // Sort: Direct matches first (App bundle -> Launch Helpers -> User Data -> Preferences -> System Admin),
        // then Related matches (largest first).
        let catOrder: [AppArtifactCategory: Int] = [
            .appBundle: 0, .launchHelpers: 1, .userData: 2, .preferences: 3, .systemAdmin: 4
        ]
        found.sort { a, b in
            if a.confidence != b.confidence {
                return a.confidence == .direct
            }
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
            isSystemProtected: false,
            processes: AppProcessFinder.running(inside: found.map(\.url))
        )
    }

    typealias BinMover = @Sendable (URL) throws -> URL?
    typealias AdminScriptRunner = @Sendable (String) async throws -> Void

    /// Removes selected artifacts: quits running app, unloads LaunchAgents/Daemons, trashes user items
    /// (recording exact Bin destinations for Recover), and batches root-protected items into ONE Admin prompt.
    ///
    /// Only `deletesPermanently` items whose `id` is in `permanentDeletionConsent` are ever deleted irreversibly.
    /// An item that fails to move to the Bin is reported in `failedItems` and left in place.
    public static func remove(
        items: [AppArtifact],
        bundleID: String,
        permanentDeletionConsent: Set<String> = [],
        journal: CleanseJournal? = nil
    ) async -> CleanseReport {
        await remove(
            items: items,
            bundleID: bundleID,
            permanentDeletionConsent: permanentDeletionConsent,
            journal: journal,
            moveToBin: { try moveToRealBin($0) },
            runAdminScript: { try await runRealAdminScript($0) }
        )
    }

    private static func moveToRealBin(_ url: URL) throws -> URL? {
        #if DEBUG
        // Tests use a folder of their own in place of the Bin
        if let bin = testBin {
            var destination = bin.appendingPathComponent(url.lastPathComponent)
            if FileManager.default.fileExists(atPath: destination.path) { destination = bin.appendingPathComponent("\(url.lastPathComponent) \(UUID().uuidString.prefix(6))") }
            try FileManager.default.moveItem(at: url, to: destination)
            // Leaves time to stop between a move and the note of it
            if let wait = ProcessInfo.processInfo.environment["SLOPSHELF_TEST_BIN_WAIT"].flatMap(Double.init) { Thread.sleep(forTimeInterval: wait) }
            return destination
        }
        #endif
        var resultingURL: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &resultingURL)
        return resultingURL as URL?
    }
    private static func runRealAdminScript(_ script: String) async throws {
        #if DEBUG
        // Tests never show the admin prompt
        if testBin != nil {
            let stand = ProcessInfo.processInfo.environment["SLOPSHELF_TEST_ADMIN"] ?? "/usr/bin/false"
            _ = try await ProcessRunner.run(URL(fileURLWithPath: stand), [script], logCategory: "AppCleanse")
            return
        }
        #endif
        _ = try await ProcessRunner.run(URL(fileURLWithPath: "/usr/bin/osascript"), ["-e", script], logCategory: "AppCleanse")
    }
    /// Only ever set by tests, and ignored in release builds.
    static var testBin: URL? {
        #if DEBUG
        return ProcessInfo.processInfo.environment["SLOPSHELF_TEST_BIN"].map { URL(fileURLWithPath: $0, isDirectory: true) }
        #else
        return nil
        #endif
    }

    /// True only when nothing (not even a dangling symlink) exists at `url`.
    private static func isGone(_ url: URL) -> Bool {
        var st = stat()
        return lstat(url.path, &st) != 0 && (errno == ENOENT || errno == ENOTDIR)
    }

    private static func isPermissionError(_ error: Error) -> Bool {
        let err = error as NSError
        if err.domain == NSCocoaErrorDomain {
            if err.code == NSFileWriteNoPermissionError || err.code == NSFileReadNoPermissionError { return true }
        } else if err.domain == NSPOSIXErrorDomain {
            return err.code == Int(EPERM) || err.code == Int(EACCES)
        }
        guard let underlying = err.userInfo[NSUnderlyingErrorKey] as? NSError else { return false }
        return isPermissionError(underlying)
    }

    /// AppleScript reports a dismissed admin prompt as error -128, whatever the system language.
    static func isUserCancelled(_ error: Error) -> Bool {
        error.localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix("(-128)")
    }

    /// Side effects are injectable so tests never touch the real Bin or show an admin prompt.
    static func remove(
        items: [AppArtifact],
        bundleID: String,
        permanentDeletionConsent: Set<String>,
        journal: CleanseJournal? = nil,
        moveToBin: BinMover,
        runAdminScript: AdminScriptRunner
    ) async -> CleanseReport {
        let selected = items.filter(\.selected)
        guard !selected.isEmpty else {
            return CleanseReport(
                removedCount: 0,
                freedBytes: 0,
                failedItems: [],
                needsAppManagementPermission: false,
                trashedRecords: [],
                permanentlyRemovedCount: 0
            )
        }

        // 1. Gracefully quit running target app (including any dereferenced/companion app bundles selected)
        var bundleIDsToQuit: Set<String> = []
        if !bundleID.isEmpty { bundleIDsToQuit.insert(bundleID) }
        for item in selected where item.category == .appBundle {
            if let plist = NSDictionary(contentsOf: item.url.appendingPathComponent("Contents/Info.plist")) as? [String: Any],
               let bid = plist["CFBundleIdentifier"] as? String, !bid.isEmpty {
                bundleIDsToQuit.insert(bid)
            }
        }
        let idsToQuit = bundleIDsToQuit
        if !idsToQuit.isEmpty {
            await MainActor.run {
                for bid in idsToQuit {
                    for app in NSRunningApplication.runningApplications(withBundleIdentifier: bid) {
                        app.terminate()
                    }
                }
            }
            try? await Task.sleep(nanoseconds: 500_000_000)
            await MainActor.run {
                for bid in idsToQuit {
                    for app in NSRunningApplication.runningApplications(withBundleIdentifier: bid) where !app.isTerminated {
                        app.forceTerminate()
                    }
                }
            }
        }

        let uid = getuid()
        // Unload startup files first, or macOS may restart a program as soon as it's stopped
        for item in selected where !Task.isCancelled && !item.deletesPermanently && item.url.path.contains("/Library/LaunchAgents/") && item.url.pathExtension == "plist" {
            _ = try? await ProcessRunner.run(
                URL(fileURLWithPath: "/bin/launchctl"),
                ["bootout", "gui/\(uid)", item.url.path],
                logCategory: "AppCleanse"
            )
        }
        // Daemons and helpers aren't covered by the quit above. Skip items that won't be removed
        let removable = selected.filter { !$0.deletesPermanently || permanentDeletionConsent.contains($0.id) }.map(\.url)
        let stubborn = await AppProcessFinder.stop(inside: removable)

        var removedCount = 0
        var freedBytes: Int64 = 0
        var failed: [(URL, String)] = []
        var needsAdminBatch: [AppArtifact] = []
        var trashedRecords: [TrashedArtifactRecord] = []
        var removedItems: [DeletionLogItem] = []
        var permanentlyRemovedCount = 0
        var binFailureCount = 0
        var cancelledCount = 0
        var needsAppMgmt = false

        // 2. User-writable items → move to Bin (reversible!)
        for item in selected {
            if item.deletesPermanently {
                if permanentDeletionConsent.contains(item.id) {
                    needsAdminBatch.append(item)
                } else {
                    failed.append((item.url, "Can only be deleted permanently, which wasn't approved"))
                }
                continue
            }
            if Task.isCancelled {
                failed.append((item.url, "Not removed: Deletr was stopped"))
                continue
            }
            do {
                let binURL = try moveToBin(item.url)
                removedCount += 1
                freedBytes += item.sizeBytes
                removedItems.append(DeletionLogItem(
                    originalPath: item.url.path,
                    categoryRaw: item.category.rawValue,
                    sizeBytes: item.sizeBytes,
                    permanentlyRemoved: false
                ))
                if let dest = binURL {
                    let record = TrashedArtifactRecord(
                        originalPath: item.url.path,
                        trashedPath: dest.standardizedFileURL.path,
                        sizeBytes: item.sizeBytes,
                        categoryRaw: item.category.rawValue
                    )
                    trashedRecords.append(record)
                    journal?.movedToBin(record)
                }
            } catch {
                // e.g. a helper that cleaned up after itself when the app quit
                if isGone(item.url) { continue }
                // Never escalate to a permanent delete: the user was told this item goes to the Bin.
                shelfLog("Couldn't move \(item.displayPath) to the Bin: \(error.localizedDescription)", category: "AppCleanse")
                binFailureCount += 1
                if item.category == .appBundle && isPermissionError(error) { needsAppMgmt = true }
                failed.append((item.url, "Couldn't move to the Bin: \(error.localizedDescription)"))
            }
        }

        // 3. Batch the approved permanent deletions into ONE native macOS admin authentication prompt
        if Task.isCancelled {
            failed += needsAdminBatch.map { ($0.url, "Not removed: Deletr was stopped") }
            needsAdminBatch = []
        }
        if !needsAdminBatch.isEmpty {
            journal?.askingAdmin()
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

            var userCancelled = false
            do {
                try await runAdminScript(osa)
            } catch {
                userCancelled = isUserCancelled(error)
                shelfLog("Admin cleanse step returned: \(error.localizedDescription)", category: "AppCleanse")
            }

            // Verify which privileged items were actually removed vs still blocked by SIP/TCC
            for item in needsAdminBatch {
                if isGone(item.url) {
                    removedCount += 1
                    freedBytes += item.sizeBytes
                    permanentlyRemovedCount += 1
                    removedItems.append(DeletionLogItem(
                        originalPath: item.url.path,
                        categoryRaw: item.category.rawValue,
                        sizeBytes: item.sizeBytes,
                        permanentlyRemoved: true
                    ))
                } else if userCancelled {
                    cancelledCount += 1
                    failed.append((item.url, "Not deleted: you cancelled the admin prompt"))
                } else {
                    if item.category == .appBundle { needsAppMgmt = true }
                    failed.append((item.url, "Protected by macOS permissions or SIP"))
                }
            }
        }

        shelfLog("AppCleanse finished: removed \(removedCount) items (\(ByteCountFormatter.string(fromByteCount: freedBytes, countStyle: .file))), \(trashedRecords.count) in Bin, \(failed.count) blocked", category: "AppCleanse")
        return CleanseReport(
            removedCount: removedCount,
            freedBytes: freedBytes,
            failedItems: failed,
            needsAppManagementPermission: needsAppMgmt,
            trashedRecords: trashedRecords,
            permanentlyRemovedCount: permanentlyRemovedCount,
            removedItems: removedItems,
            binFailureCount: binFailureCount,
            cancelledCount: cancelledCount,
            // The admin step may have stopped system-owned ones since
            stillRunning: stubborn.filter { kill($0.pid, 0) == 0 || errno == EPERM }
        )
    }

    /// Restores every Bin item in a `RecentlyDeletedApp` back to its original path.
    public static func recover(
        _ record: RecentlyDeletedApp,
        storeDir: URL = AppCleanseTrashStore.defaultDirectory
    ) async -> RecoverReport {
        await recover(record, storeDir: storeDir, runAdminScript: { try await runRealAdminScript($0) })
    }

    static func recover(
        _ record: RecentlyDeletedApp,
        storeDir: URL,
        runAdminScript: AdminScriptRunner
    ) async -> RecoverReport {
        let fm = FileManager.default
        var restoredCount = 0
        var failed: [(URL, String)] = []
        var remainingItems: [TrashedArtifactRecord] = []
        var needsFDA = false
        var needsAppMgmt = false
        var adminRetryBatch: [TrashedArtifactRecord] = []

        for (index, item) in record.trashedItems.enumerated() {
            if Task.isCancelled {
                remainingItems.append(item)
                failed.append((URL(fileURLWithPath: item.originalPath), "Not restored: Deletr was stopped"))
                continue
            }
            let trashedURL = URL(fileURLWithPath: item.trashedPath)
            let originalURL = URL(fileURLWithPath: item.originalPath)

            var st = stat()
            if lstat(trashedURL.path, &st) != 0 {
                let err = errno
                if err == ENOENT || err == ENOTDIR {
                    // Already emptied from Bin; drop from record
                    continue
                } else if err == EPERM || err == EACCES {
                    needsFDA = true
                    remainingItems.append(item)
                    failed.append((originalURL, "Full Disk Access needed to read items from your Bin"))
                    continue
                }
            }

            if fm.fileExists(atPath: originalURL.path) {
                remainingItems.append(item)
                failed.append((originalURL, "Already exists at destination"))
                continue
            }

            let parent = originalURL.deletingLastPathComponent()
            if !fm.fileExists(atPath: parent.path) {
                try? fm.createDirectory(at: parent, withIntermediateDirectories: true)
            }

            do {
                try fm.moveItem(at: trashedURL, to: originalURL)
                restoredCount += 1
                // Saved as it goes, so stopping part-way leaves the rest recoverable
                var soFar = record
                soFar.trashedItems = remainingItems + adminRetryBatch + record.trashedItems.dropFirst(index + 1)
                if !soFar.trashedItems.isEmpty { AppCleanseTrashStore.updateRecord(soFar, in: storeDir) }
            } catch let err as NSError {
                if originalURL.pathExtension.lowercased() == "app" || originalURL.path.hasPrefix("/Applications/") {
                    adminRetryBatch.append(item)
                } else {
                    if err.code == NSFileReadNoPermissionError || err.code == EPERM || err.code == EACCES {
                        needsFDA = true
                    }
                    remainingItems.append(item)
                    failed.append((originalURL, err.localizedDescription))
                }
            }
        }

        // Retry moving back into `/Applications` with a single admin prompt if needed
        if !adminRetryBatch.isEmpty {
            let shellQuote: (String) -> String = { "'" + $0.replacingOccurrences(of: "'", with: "'\\''") + "'" }
            let cmds = adminRetryBatch.map { item in
                let parent = URL(fileURLWithPath: item.originalPath).deletingLastPathComponent().path
                return "/bin/mkdir -p \(shellQuote(parent)) && /bin/mv \(shellQuote(item.trashedPath)) \(shellQuote(item.originalPath))"
            }
            let joined = cmds.joined(separator: "; ")
            let appleScriptSafe = joined
                .replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"")
            let osa = "do shell script \"\(appleScriptSafe)\" with administrator privileges"
            var userCancelled = false
            do {
                try await runAdminScript(osa)
            } catch {
                userCancelled = isUserCancelled(error)
                shelfLog("Admin restore step returned: \(error.localizedDescription)", category: "AppCleanse")
            }

            for item in adminRetryBatch {
                let originalURL = URL(fileURLWithPath: item.originalPath)
                if fm.fileExists(atPath: originalURL.path) {
                    restoredCount += 1
                } else if userCancelled {
                    remainingItems.append(item)
                    failed.append((originalURL, "You cancelled the admin prompt, so \(originalURL.lastPathComponent) is still in the Bin."))
                } else {
                    needsAppMgmt = true
                    remainingItems.append(item)
                    failed.append((originalURL, "macOS blocked restoring into \(originalURL.deletingLastPathComponent().path)"))
                }
            }
        }

        var updatedRecord: RecentlyDeletedApp? = nil
        if remainingItems.isEmpty {
            AppCleanseTrashStore.removeRecord(id: record.id, in: storeDir)
            AppCleanseHistoryStore.markStatus(
                forRecentlyDeletedIDs: [record.id],
                status: restoredCount > 0 ? .recovered : .emptied,
                in: storeDir
            )
        } else {
            var next = record
            next.trashedItems = remainingItems
            AppCleanseTrashStore.updateRecord(next, in: storeDir)
            updatedRecord = next
        }

        shelfLog("AppCleanse recover '\(record.appName)': restored \(restoredCount), failed \(failed.count)", category: "AppCleanse")
        return RecoverReport(
            appName: record.appName,
            restoredCount: restoredCount,
            failedItems: failed,
            needsFullDiskAccess: needsFDA,
            needsAppManagementPermission: needsAppMgmt,
            remainingRecord: updatedRecord
        )
    }

    /// Fast POSIX `fts` directory sizer (never follows symlinks, handles huge 90k+ file bundles accurately).
    private static func directorySize(_ url: URL) -> Int64 {
        var st = stat()
        guard lstat(url.path, &st) == 0 else { return 0 }
        let mode = st.st_mode & S_IFMT
        if mode != S_IFDIR {
            let allocated = Int64(st.st_blocks) * 512
            return allocated > 0 ? allocated : Int64(st.st_size)
        }

        let pathCStr = strdup(url.path)
        guard let pathCStr else { return 0 }
        defer { free(pathCStr) }

        var paths: [UnsafeMutablePointer<CChar>?] = [pathCStr, nil]
        guard let fts = fts_open(&paths, FTS_PHYSICAL | FTS_NOCHDIR, nil) else { return 0 }
        defer { fts_close(fts) }

        var total: Int64 = 0
        var count = 0
        while let ent = fts_read(fts) {
            let info = Int32(ent.pointee.fts_info)
            if info == FTS_F || info == FTS_SL || info == FTS_SLNONE {
                count += 1
                if let statp = ent.pointee.fts_statp {
                    let allocated = Int64(statp.pointee.st_blocks) * 512
                    total += allocated > 0 ? allocated : Int64(statp.pointee.st_size)
                }
                if count >= 250_000 { break }
            }
        }
        return total
    }
}
