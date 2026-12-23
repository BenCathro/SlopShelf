import AppKit
import Foundation

// MARK: - Creator Ownership Registry ---------------------------------------------

/// Remembers drop-in tool IDs created or edited by this user in Sloppr so graduated Slop Store tools stay visible in Shipped Slop.
@MainActor
public enum DropInToolCreatorRegistry {
    private static let key = "slopper.authoredToolIDs"

    public static var authoredIDs: [String] {
        UserDefaults.standard.stringArray(forKey: key) ?? []
    }

    public static func isAuthored(_ id: String) -> Bool {
        authoredIDs.contains(id)
    }

    public static func recordAuthored(_ id: String) {
        var list = authoredIDs
        if let idx = list.firstIndex(of: id) {
            list.remove(at: idx)
        }
        list.insert(id, at: 0)
        UserDefaults.standard.set(list, forKey: key)
    }

    public static func removeAuthored(_ id: String) {
        var list = authoredIDs
        list.removeAll { $0 == id }
        UserDefaults.standard.set(list, forKey: key)
    }
}

// MARK: - Dev Shelf Testing Registry ---------------------------------------------

/// Tracks draft folder IDs currently toggled ON for "Test in shelf" in Sloppr.
/// Mounted dev drafts stay pinned at the far right / bottom of the shelf and never pollute `pinnedTools`.
@MainActor
public enum DropInDevShelfRegistry {
    private static let key = "slopper.testingInShelfDraftIDs"

    public static var testingDraftIDs: [String] {
        UserDefaults.standard.stringArray(forKey: key) ?? []
    }

    public static func isTesting(_ draftID: String) -> Bool {
        testingDraftIDs.contains(draftID)
    }

    public static func setTesting(_ draftID: String, enabled: Bool) {
        var list = testingDraftIDs
        if enabled {
            if !list.contains(draftID) {
                list.append(draftID)
            }
        } else {
            list.removeAll { $0 == draftID }
        }
        UserDefaults.standard.set(list, forKey: key)
    }

    /// Removes draft IDs whose staging folder no longer exists on disk.
    @discardableResult
    public static func prune(existingDraftFolderIDs: Set<String>) -> [String] {
        let current = testingDraftIDs
        let kept = current.filter { existingDraftFolderIDs.contains($0) }
        if kept != current {
            UserDefaults.standard.set(kept, forKey: key)
        }
        return kept
    }
}

/// Per-item testing verdict for a Sloppr draft checklist check.
public enum DraftTestItemStatus: String, Codable, Equatable, Sendable {
    case untested
    case passed
    case failed
}

/// Stored pass/fail state and optional failure explanation for a single checklist item.
public struct DraftTestItemResult: Codable, Equatable, Sendable {
    public var status: DraftTestItemStatus
    public var note: String

    public init(status: DraftTestItemStatus = .untested, note: String = "") {
        self.status = status
        self.note = note
    }
}

/// Persists per-draft guided testing progress (pass/fail verdicts and failure explanations).
@MainActor
public enum DropInDevTestChecklistRegistry {
    private static let resultsKey = "slopper.draftTestResultsV2"
    private static let startedKey = "slopper.draftTestStartedIDs"
    private static let generalNotesKey = "slopper.draftTestGeneralNotes"

    private static func loadAll() -> [String: [String: DraftTestItemResult]] {
        guard let data = UserDefaults.standard.data(forKey: resultsKey),
              let decoded = try? JSONDecoder().decode([String: [String: DraftTestItemResult]].self, from: data) else {
            return [:]
        }
        return decoded
    }

    private static func saveAll(_ map: [String: [String: DraftTestItemResult]]) {
        if let data = try? JSONEncoder().encode(map) {
            UserDefaults.standard.set(data, forKey: resultsKey)
        }
    }

    private static func loadGeneralNotes() -> [String: String] {
        UserDefaults.standard.dictionary(forKey: generalNotesKey) as? [String: String] ?? [:]
    }

    public static func generalNote(forDraftID draftID: String) -> String {
        loadGeneralNotes()[draftID] ?? ""
    }

    public static func allGeneralNotesMap() -> [String: String] {
        loadGeneralNotes()
    }

    public static func setGeneralNote(_ note: String, forDraftID draftID: String) {
        var map = loadGeneralNotes()
        if note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            map.removeValue(forKey: draftID)
        } else {
            map[draftID] = note
        }
        UserDefaults.standard.set(map, forKey: generalNotesKey)
    }

    public static var startedDraftIDs: Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: startedKey) ?? [])
    }

    public static func hasStartedTesting(_ draftID: String) -> Bool {
        startedDraftIDs.contains(draftID)
    }

    public static func markStartedTesting(_ draftID: String) {
        var set = startedDraftIDs
        if set.insert(draftID).inserted {
            UserDefaults.standard.set(Array(set), forKey: startedKey)
        }
    }

    public static func results(forDraftID draftID: String) -> [String: DraftTestItemResult] {
        loadAll()[draftID] ?? [:]
    }

    public static func allResultsMap() -> [String: [String: DraftTestItemResult]] {
        loadAll()
    }

    @discardableResult
    public static func setStatus(
        _ status: DraftTestItemStatus,
        for item: String,
        draftID: String
    ) -> [String: DraftTestItemResult] {
        var map = loadAll()
        var draftMap = map[draftID] ?? [:]
        var entry = draftMap[item] ?? DraftTestItemResult()
        entry.status = status
        if status == .untested && entry.note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            draftMap.removeValue(forKey: item)
        } else {
            draftMap[item] = entry
        }
        map[draftID] = draftMap
        saveAll(map)
        return draftMap
    }

    @discardableResult
    public static func setNote(
        _ note: String,
        for item: String,
        draftID: String
    ) -> [String: DraftTestItemResult] {
        var map = loadAll()
        var draftMap = map[draftID] ?? [:]
        var entry = draftMap[item] ?? DraftTestItemResult(status: .failed, note: "")
        entry.note = note
        draftMap[item] = entry
        map[draftID] = draftMap
        saveAll(map)
        return draftMap
    }

    public static func clear(draftID: String) {
        var map = loadAll()
        if map.removeValue(forKey: draftID) != nil {
            saveAll(map)
        }
        var notes = loadGeneralNotes()
        if notes.removeValue(forKey: draftID) != nil {
            UserDefaults.standard.set(notes, forKey: generalNotesKey)
        }
        var started = startedDraftIDs
        if started.remove(draftID) != nil {
            UserDefaults.standard.set(Array(started), forKey: startedKey)
        }
    }

    public static func prune(existingDraftFolderIDs: Set<String>) {
        let map = loadAll()
        let keptMap = map.filter { existingDraftFolderIDs.contains($0.key) }
        if keptMap.count != map.count {
            saveAll(keptMap)
        }
        let notes = loadGeneralNotes()
        let keptNotes = notes.filter { existingDraftFolderIDs.contains($0.key) }
        if keptNotes.count != notes.count {
            UserDefaults.standard.set(keptNotes, forKey: generalNotesKey)
        }
        let started = startedDraftIDs
        let keptStarted = started.intersection(existingDraftFolderIDs)
        if keptStarted.count != started.count {
            UserDefaults.standard.set(Array(keptStarted), forKey: startedKey)
        }
    }
}

// MARK: - Safe File Handling for Tool Folders ------------------------------------

/// The only place that replaces or removes tool and draft folders. Nothing here deletes a user's work outright:
/// whatever is replaced or removed goes to the Bin.
public enum DropInToolFiles {
    /// IDs of the built-in tools, which drop-in tools can't reuse.
    private static let builtInIDs: Set<String> = ["vidrippa", "dropzone", "appcleanse", "slopper", "shortcuts", "ytmusic"]
    /// Files that don't affect how a tool runs, so changing them never needs a reload.
    private static let ignoredForReload: Set<String> = [
        ".DS_Store", ".git", "__pycache__", "node_modules", "build-status.json", "SLOP_BRIEF.md"
    ]

    /// Tool IDs become folder names, so a blank ID or one containing `/` could otherwise point at the whole Tools folder or outside it.
    @discardableResult
    public static func validateToolID(_ id: String) throws -> String {
        let forbidden = CharacterSet(charactersIn: "/\\:").union(.controlCharacters)
        guard !id.isEmpty, id.count <= 100, !id.hasPrefix("."),
              id == id.trimmingCharacters(in: .whitespacesAndNewlines),
              id.rangeOfCharacter(from: forbidden) == nil else {
            throw ShelfError("This tool's ID (“\(id)”) isn't valid. Use a short name such as “my-tool” for \"id\" in tool.json.")
        }
        guard !builtInIDs.contains(id.lowercased()), !id.hasPrefix(DropInTool.devIDPrefix) else {
            throw ShelfError("The ID “\(id)” is reserved by Slop Shelf. Choose a different \"id\" in tool.json.")
        }
        return id
    }

    public static func manifest(in folder: URL) -> DropInManifest? {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent("tool.json")) else { return nil }
        return try? JSONDecoder().decode(DropInManifest.self, from: data)
    }

    /// Finds the folder a tool with this ID already occupies, even if the folder has a different name.
    public static func installedFolder(id: String, root: URL = ShelfPaths.dropInTools) -> URL? {
        guard (try? validateToolID(id)) != nil else { return nil }
        let entries = (try? FileManager.default.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )) ?? []
        if let match = entries.first(where: { manifest(in: $0)?.id == id }) { return match }
        let direct = root.appendingPathComponent(id, isDirectory: true)
        return FileManager.default.fileExists(atPath: direct.path) ? direct : nil
    }

    public static func moveToBin(_ url: URL) throws { _ = try binned(url) }
    /// Moves it to the Bin and returns where it ended up, which may have a different name.
    public static func binned(_ url: URL) throws -> URL {
        var place: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &place)
        guard let place else { throw ShelfError("macOS moved it to the Bin but didn't say where.") }
        return place as URL
    }

    /// Installs `source` as tool `id`. A build already there is saved as a rollback snapshot, then its whole folder goes to the Bin.
    public static func install(
        id: String,
        from source: URL,
        root: URL = ShelfPaths.dropInTools,
        historyRoot: URL? = nil,
        moveToBin: (URL) throws -> Void = DropInToolFiles.moveToBin
    ) throws {
        try validateToolID(id)
        let fm = FileManager.default
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        guard let destination = installedFolder(id: id, root: root) else {
            try fm.moveItem(at: source, to: root.appendingPathComponent(id, isDirectory: true))
            return
        }

        let previousID = manifest(in: destination)?.id ?? id
        try DropInToolHistory.snapshot(
            toolID: previousID,
            sourceFolder: destination,
            label: "Before it was replaced",
            baseRoot: historyRoot
        )
        // Hidden, so a half-finished swap is never loaded as a second copy of the tool.
        let backupName = ".replaced-\(UUID().uuidString)"
        _ = try fm.replaceItemAt(
            destination,
            withItemAt: source,
            backupItemName: backupName,
            options: [.withoutDeletingBackupItem]
        )
        let backup = destination.deletingLastPathComponent().appendingPathComponent(backupName, isDirectory: true)
        guard fm.fileExists(atPath: backup.path) else { return }

        // Give it a readable name in the Bin.
        let holder = fm.temporaryDirectory.appendingPathComponent("slopshelf-replaced-\(UUID().uuidString)", isDirectory: true)
        let named = holder.appendingPathComponent("\(destination.lastPathComponent) (previous build)", isDirectory: true)
        do {
            try fm.createDirectory(at: holder, withIntermediateDirectories: true)
            try fm.moveItem(at: backup, to: named)
            try moveToBin(named)
            try? fm.removeItem(at: holder)
        } catch {
            if fm.fileExists(atPath: named.path) { try? fm.moveItem(at: named, to: backup) }
            shelfLog("Kept the previous build of '\(id)' at \(backup.path): \(error.localizedDescription)", category: "DropIn")
        }
    }

    /// Changes whenever a file that affects the running tool is added, removed or edited.
    public static func fingerprint(of folder: URL) -> Int {
        let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey, .isDirectoryKey]
        guard let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: Array(keys)) else { return 0 }
        var entries: [String] = []
        for case let url as URL in walker {
            if ignoredForReload.contains(url.lastPathComponent) {
                walker.skipDescendants()
                continue
            }
            guard let values = try? url.resourceValues(forKeys: keys), values.isDirectory != true else { continue }
            let modified = values.contentModificationDate?.timeIntervalSinceReferenceDate ?? 0
            entries.append("\(url.path)|\(values.fileSize ?? 0)|\(modified)")
        }
        return entries.sorted().hashValue
    }
}

// MARK: - Automatic Pre-Edit Rollback Snapshots ----------------------------------

public struct ToolSnapshot: Identifiable, Equatable, Sendable {
    public let id: String          // folder timestamp name
    public let toolID: String
    public let folderURL: URL
    public let createdAt: Date
    public let version: String
    public let label: String

    public var displayDate: String {
        Self.formatter.string(from: createdAt)
    }

    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .short
        f.timeStyle = .short
        return f
    }()
}

/// Manages timestamped local rollback snapshots (`History/<tool-id>/<timestamp>/`) so editing in place is always reversible.
public enum DropInToolHistory {
    private static let maxSnapshotsPerTool = 5
    private static let timestampFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd-HHmmss-SSS"
        return f
    }()

    public static func historyDirectory(for toolID: String, baseRoot: URL? = nil) -> URL {
        (baseRoot ?? ShelfPaths.toolHistory).appendingPathComponent(toolID, isDirectory: true)
    }

    /// Saves a clean copy of `sourceFolder` before an edit session begins and prunes older snapshots beyond 5.
    @discardableResult
    public static func snapshot(
        toolID: String,
        sourceFolder: URL,
        label: String = "Before edit",
        baseRoot: URL? = nil
    ) throws -> ToolSnapshot {
        let fm = FileManager.default
        try DropInToolFiles.validateToolID(toolID)
        let histRoot = historyDirectory(for: toolID, baseRoot: baseRoot)
        try fm.createDirectory(at: histRoot, withIntermediateDirectories: true)

        let now = Date()
        let stamp = timestampFormatter.string(from: now)
        let dst = histRoot.appendingPathComponent(stamp, isDirectory: true)
        try copyToolContents(from: sourceFolder, to: dst)

        let version = readVersion(in: dst) ?? "1.0.0"
        let meta: [String: String] = ["label": label, "version": version]
        if let data = try? JSONEncoder().encode(meta) {
            try? data.write(to: dst.appendingPathComponent(".slop-snapshot.json"))
        }

        pruneSnapshots(for: toolID, baseRoot: baseRoot)
        shelfLog("Saved rollback snapshot '\(stamp)' for tool '\(toolID)'", category: "History")
        return ToolSnapshot(id: stamp, toolID: toolID, folderURL: dst, createdAt: now, version: version, label: label)
    }

    /// Returns available rollback snapshots for `toolID`, newest first.
    public static func listSnapshots(toolID: String, baseRoot: URL? = nil) -> [ToolSnapshot] {
        let fm = FileManager.default
        let histRoot = historyDirectory(for: toolID, baseRoot: baseRoot)
        guard let entries = try? fm.contentsOfDirectory(
            at: histRoot,
            includingPropertiesForKeys: [.isDirectoryKey, .creationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }

        let snaps: [ToolSnapshot] = entries.compactMap { dir in
            guard (try? dir.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { return nil }
            let name = dir.lastPathComponent
            let date = timestampFormatter.date(from: name)
                ?? (try? dir.resourceValues(forKeys: [.creationDateKey]).creationDate)
                ?? Date.distantPast
            var label = "Previous build"
            var version = readVersion(in: dir) ?? "1.0.0"
            if let metaData = try? Data(contentsOf: dir.appendingPathComponent(".slop-snapshot.json")),
               let meta = try? JSONDecoder().decode([String: String].self, from: metaData) {
                if let l = meta["label"], !l.isEmpty { label = l }
                if let v = meta["version"], !v.isEmpty { version = v }
            }
            return ToolSnapshot(id: name, toolID: toolID, folderURL: dir, createdAt: date, version: version, label: label)
        }
        return snaps.sorted { $0.createdAt > $1.createdAt }
    }

    /// Atomically restores a previous snapshot into `destination`, saving the current build as a new snapshot first
    /// and keeping the folder's `.git` history and `node_modules`, which snapshots leave out.
    public static func restore(snapshot: ToolSnapshot, to destination: URL) throws {
        let fm = FileManager.default
        let staging = fm.temporaryDirectory.appendingPathComponent("slopshelf-restore-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: staging) }
        try copyToolContents(from: snapshot.folderURL, to: staging)
        try? fm.removeItem(at: staging.appendingPathComponent(".slop-snapshot.json"))
        if fm.fileExists(atPath: destination.path) {
            for name in [".git", "node_modules"] {
                let kept = destination.appendingPathComponent(name)
                guard fm.fileExists(atPath: kept.path) else { continue }
                try fm.copyItem(at: kept, to: staging.appendingPathComponent(name))
            }
            // Staged first, because saving this may prune the snapshot being restored.
            try Self.snapshot(
                toolID: snapshot.toolID,
                sourceFolder: destination,
                label: "Before restore",
                baseRoot: snapshot.folderURL.deletingLastPathComponent().deletingLastPathComponent()
            )
        }
        try DependencyManager.replaceAtomically(destination: destination, with: staging)
        shelfLog("Restored snapshot '\(snapshot.id)' for tool '\(snapshot.toolID)'", category: "History")
    }

    private static func pruneSnapshots(for toolID: String, baseRoot: URL? = nil) {
        let snaps = listSnapshots(toolID: toolID, baseRoot: baseRoot)
        guard snaps.count > maxSnapshotsPerTool else { return }
        for old in snaps.dropFirst(maxSnapshotsPerTool) {
            try? FileManager.default.removeItem(at: old.folderURL)
        }
    }

    private static func readVersion(in folder: URL) -> String? {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent("tool.json")),
              let manifest = try? JSONDecoder().decode(DropInManifest.self, from: data) else { return nil }
        return manifest.version
    }

    public static func copyToolContents(from src: URL, to dst: URL, skipping: Set<String> = [".DS_Store", ".git", "__pycache__", "node_modules"]) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: dst, withIntermediateDirectories: true)
        let items = try fm.contentsOfDirectory(at: src, includingPropertiesForKeys: [.isDirectoryKey])
        for item in items {
            let name = item.lastPathComponent
            if skipping.contains(name) { continue }
            let target = dst.appendingPathComponent(name)
            let isDir = (try? item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            if isDir {
                try copyToolContents(from: item, to: target, skipping: skipping)
            } else {
                if fm.fileExists(atPath: target.path) { try fm.removeItem(at: target) }
                try fm.copyItem(at: item, to: target)
            }
        }
    }
}

// MARK: - Tool Issues & Slop Store PR Submission Service -------------------------

public struct ToolIssue: Identifiable, Codable, Equatable, Sendable {
    public var id: Int { number }
    public let number: Int
    public let title: String
    public let body: String
    public let url: String
    public let createdAt: String
    public let labels: [String]
}

public struct ToolSubmissionCheck: Equatable, Sendable {
    public let manifest: DropInManifest?
    public let fileCount: Int
    public let totalBytes: Int
    public let errors: [String]
    public let warnings: [String]

    public var canSubmit: Bool { errors.isEmpty && manifest != nil }
}

public struct ToolSubmissionResult: Equatable, Sendable {
    public let prNumber: Int?
    public let prURL: URL?
    public let branch: String?
}

public enum DropInToolStoreService {
    private static let ignoredSubmissionNames: Set<String> = [
        ".DS_Store", ".git", "__pycache__", "node_modules",
        "build-status.json", "SLOP_BRIEF.md", ".slop-snapshot.json"
    ]
    private static let maxTotalBytes = 1_500_000
    private static let maxSingleFileBytes = 500_000

    /// Fetches open GitHub issues labeled `tool:<toolID>` through the Worker (works while repo is private!) with public GitHub fallback.
    public static func fetchOpenIssues(toolID: String) async throws -> [ToolIssue] {
        guard let cleanID = FeedbackReporter.sanitizedToolID(toolID) else { return [] }

        if let base = ShelfConfig.workerBaseURL,
           var comps = URLComponents(url: base.appendingPathComponent("tool-issues"), resolvingAgainstBaseURL: false) {
            comps.queryItems = [URLQueryItem(name: "tool", value: cleanID)]
            if let url = comps.url {
                var req = URLRequest(url: url)
                req.cachePolicy = .reloadIgnoringLocalCacheData
                req.setValue("SlopShelf/\(ShelfConfig.appVersion)", forHTTPHeaderField: "User-Agent")
                let (data, resp) = try await DependencyManager.quickSession.data(for: req)
                if let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) {
                    struct Wrapper: Decodable { let issues: [ToolIssue] }
                    if let decoded = try? JSONDecoder().decode(Wrapper.self, from: data) {
                        return decoded.issues
                    }
                }
            }
        }

        // Fallback to direct public GitHub API
        var ghComps = URLComponents(string: "https://api.github.com/repos/\(ShelfConfig.githubRepo)/issues")
        ghComps?.queryItems = [
            URLQueryItem(name: "labels", value: "tool:\(cleanID)"),
            URLQueryItem(name: "state", value: "open"),
            URLQueryItem(name: "per_page", value: "20")
        ]
        guard let ghURL = ghComps?.url else { return [] }
        var req = URLRequest(url: ghURL)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("SlopShelf/\(ShelfConfig.appVersion)", forHTTPHeaderField: "User-Agent")
        let (data, resp) = try await DependencyManager.quickSession.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let raw = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            return []
        }
        return raw.compactMap { item in
            // Skip pull requests returned by GitHub's /issues endpoint
            if item["pull_request"] != nil { return nil }
            guard let num = item["number"] as? Int,
                  let title = item["title"] as? String else { return nil }
            let labels = (item["labels"] as? [[String: Any]])?.compactMap { $0["name"] as? String } ?? []
            return ToolIssue(
                number: num,
                title: title,
                body: item["body"] as? String ?? "",
                url: item["html_url"] as? String ?? "",
                createdAt: item["created_at"] as? String ?? "",
                labels: labels
            )
        }
    }

    /// Validates a tool folder prior to Slop Store PR submission (manifest, entrypoint, size limits, personal paths & secret scan).
    public static func preflightCheck(folderURL: URL) -> ToolSubmissionCheck {
        let fm = FileManager.default
        var errors: [String] = []
        var warnings: [String] = []

        let manifestURL = folderURL.appendingPathComponent("tool.json")
        var manifest: DropInManifest?
        if let data = try? Data(contentsOf: manifestURL) {
            do {
                manifest = try JSONDecoder().decode(DropInManifest.self, from: data)
            } catch {
                errors.append("Invalid tool.json: \(error.localizedDescription)")
            }
        } else {
            errors.append("Missing tool.json manifest.")
        }

        if let m = manifest {
            let entry = folderURL.appendingPathComponent(m.entrypoint)
            if !fm.fileExists(atPath: entry.path) {
                errors.append("Entrypoint '\(m.entrypoint)' does not exist.")
            }
            if m.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                errors.append("tool.json 'id' cannot be empty.")
            }
        }

        let files = collectSubmittableFiles(in: folderURL)
        var totalBytes = 0
        let home = fm.homeDirectoryForCurrentUser.path
        let secretPatterns = ["sk-ant-", "sk-proj-", "ghp_", "github_pat_", "AIzaSy", "xoxb-"]

        for (relPath, fileURL) in files {
            guard let data = try? Data(contentsOf: fileURL) else { continue }
            totalBytes += data.count
            if data.count > maxSingleFileBytes {
                errors.append("File '\(relPath)' exceeds 500 KB limit (\(data.count / 1024) KB).")
            }
            if let text = String(data: data, encoding: .utf8) {
                if text.contains(home) {
                    warnings.append("'\(relPath)' contains your personal home folder path — consider using ~ or relative paths.")
                }
                for pat in secretPatterns where text.contains(pat) {
                    warnings.append("'\(relPath)' may contain a hardcoded API key or token (\(pat)…). Remove secrets before submitting!")
                    break
                }
            }
        }

        if files.isEmpty {
            errors.append("No files found to submit.")
        }
        if totalBytes > maxTotalBytes {
            errors.append("Total tool size (\(totalBytes / 1024) KB) exceeds the 1.5 MB submission limit.")
        }

        return ToolSubmissionCheck(
            manifest: manifest,
            fileCount: files.count,
            totalBytes: totalBytes,
            errors: errors,
            warnings: warnings
        )
    }

    /// Submits a tool folder to `POST <workerBaseURL>/submit-tool` so the Worker opens a GitHub Pull Request on `BenCathro/SlopShelf`.
    public static func submitToolPR(
        folderURL: URL,
        authorName: String,
        summary: String,
        closesIssue: Int? = nil
    ) async throws -> ToolSubmissionResult {
        let check = preflightCheck(folderURL: folderURL)
        guard check.canSubmit, let manifest = check.manifest else {
            throw ShelfError(check.errors.first ?? "Tool failed pre-flight validation.")
        }
        guard let base = ShelfConfig.workerBaseURL else {
            throw ShelfError("Slop Shelf submission Worker URL is not configured.")
        }

        let collected = collectSubmittableFiles(in: folderURL)
        var encodedFiles: [[String: String]] = []
        for (relPath, fileURL) in collected {
            let data = try Data(contentsOf: fileURL)
            // Always send base64 so binary icons/assets and UTF-8 source files survive JSON transport losslessly
            encodedFiles.append([
                "path": relPath,
                "content": data.base64EncodedString(),
                "encoding": "base64"
            ])
        }

        var payload: [String: Any] = [
            "toolID": manifest.id,
            "name": manifest.name,
            "version": manifest.version,
            "tagline": manifest.tagline,
            "symbol": manifest.symbol,
            "author": authorName.trimmingCharacters(in: .whitespacesAndNewlines),
            "summary": summary.trimmingCharacters(in: .whitespacesAndNewlines),
            "files": encodedFiles
        ]
        if let closesIssue {
            payload["closesIssue"] = closesIssue
        }

        var req = URLRequest(url: base.appendingPathComponent("submit-tool"))
        req.httpMethod = "POST"
        req.timeoutInterval = 30
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("SlopShelf/\(ShelfConfig.appVersion)", forHTTPHeaderField: "User-Agent")
        req.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, resp) = try await DependencyManager.quickSession.data(for: req)
        let json = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let msg = (json["error"] as? String) ?? "Submission server returned HTTP \((resp as? HTTPURLResponse)?.statusCode ?? 0)"
            throw ShelfError(msg)
        }

        let prNum = json["number"] as? Int
        let prURL = (json["url"] as? String).flatMap(URL.init(string:))
        let branch = json["branch"] as? String
        shelfLog("Submitted Slop Store PR #\(prNum.map(String.init) ?? "?") for '\(manifest.id)' v\(manifest.version)", category: "StoreSubmit")
        return ToolSubmissionResult(prNumber: prNum, prURL: prURL, branch: branch)
    }

    private static func collectSubmittableFiles(in root: URL, prefix: String = "") -> [(String, URL)] {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey]) else {
            return []
        }
        var results: [(String, URL)] = []
        for entry in entries.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            let name = entry.lastPathComponent
            if ignoredSubmissionNames.contains(name) || name.hasPrefix(".") { continue }
            let rel = prefix.isEmpty ? name : "\(prefix)/\(name)"
            let isDir = (try? entry.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            if isDir {
                results += collectSubmittableFiles(in: entry, prefix: rel)
            } else {
                results.append((rel, entry))
            }
        }
        return results
    }
}

// MARK: - Zero-Polling Directory Watcher -----------------------------------------

/// Watches a root folder and its immediate subdirectories using `DispatchSourceFileSystemObject` for instant live updates.
@MainActor
public final class ShelfDirectoryWatcher {
    private let rootURL: URL
    private let onChange: () -> Void
    private var sources: [DispatchSourceFileSystemObject] = []
    private var debounceTask: Task<Void, Never>?

    public init(rootURL: URL, onChange: @escaping () -> Void) {
        self.rootURL = rootURL
        self.onChange = onChange
    }

    public func start() {
        stop()
        try? FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true)
        watchDirectory(rootURL)
        if let subs = try? FileManager.default.contentsOfDirectory(
            at: rootURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) {
            for sub in subs where (try? sub.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                watchDirectory(sub)
            }
        }
    }

    public func stop() {
        debounceTask?.cancel()
        debounceTask = nil
        for s in sources { s.cancel() }
        sources.removeAll()
    }

    private func watchDirectory(_ url: URL) {
        let fd = open(url.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let src = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .rename, .delete, .extend, .attrib],
            queue: .main
        )
        src.setEventHandler { [weak self] in
            self?.scheduleNotify()
        }
        src.setCancelHandler {
            close(fd)
        }
        src.resume()
        sources.append(src)
    }

    private func scheduleNotify() {
        debounceTask?.cancel()
        debounceTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 220_000_000)
            guard !Task.isCancelled, let self else { return }
            // Re-attach watchers in case new draft folders were added
            self.start()
            self.onChange()
        }
    }
}
