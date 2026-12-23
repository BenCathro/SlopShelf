import Foundation
import ShelfCore

/// Notes a removal on disk while it runs. If Deletr is stopped part-way, by a crash or by quitting, whatever reached the Bin
/// can still be recovered and the Deletion Log stays right.
public final class CleanseJournal: @unchecked Sendable {
    struct Entry: Codable, Equatable {
        struct Item: Codable, Equatable {
            let path: String, categoryRaw: String, sizeBytes: Int64, permanent: Bool
            /// The file's own number, which it keeps when it moves to the Bin.
            let fileNumber: UInt64
        }
        let id: UUID, appName: String, bundleID: String, startedAt: Date
        let iconPNG: Data?
        let items: [Item]
        var trashed: [TrashedArtifactRecord] = []
        /// True once macOS has been asked to delete the permanent items.
        var askedAdmin = false
    }

    private let lock = NSLock()
    private let file: URL
    private var entry: Entry

    /// `nil` if the note can't be saved. Nothing should be deleted then.
    init?(appName: String, bundleID: String, iconPNG: Data?, items: [AppArtifact], consent: Set<String>, in dir: URL = AppCleanseTrashStore.defaultDirectory) {
        file = Self.file(in: dir)
        entry = Entry(
            id: UUID(), appName: appName, bundleID: bundleID, startedAt: Date(), iconPNG: iconPNG,
            items: items.filter { $0.selected && (!$0.deletesPermanently || consent.contains($0.id)) }.map {
                .init(path: $0.url.path, categoryRaw: $0.category.rawValue, sizeBytes: $0.sizeBytes, permanent: $0.deletesPermanently, fileNumber: Self.fileNumber($0.url.path) ?? 0)
            }
        )
        guard save() else { return nil }
    }

    /// The Recently Deleted record made from this removal uses the same id, so it can never be added twice.
    var id: UUID { entry.id }

    func movedToBin(_ record: TrashedArtifactRecord) {
        lock.lock(); defer { lock.unlock() }
        entry.trashed.append(record)
        save()
    }
    func askingAdmin() {
        lock.lock(); defer { lock.unlock() }
        entry.askedAdmin = true
        save()
    }
    /// Everything has been recorded where it belongs.
    func finish() { try? FileManager.default.removeItem(at: file) }

    @discardableResult private func save() -> Bool {
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(entry).write(to: file, options: .atomic)
            return true
        } catch {
            shelfLog("Couldn't save the removal note: \(error.localizedDescription)", category: "AppCleanse")
            return false
        }
    }

    private static func file(in dir: URL) -> URL { dir.appendingPathComponent("removal_in_progress.json") }
    private static func fileNumber(_ path: String) -> UInt64? {
        var st = stat()
        return lstat(path, &st) == 0 ? UInt64(st.st_ino) : nil
    }
    private static func isGone(_ path: String) -> Bool {
        var st = stat()
        return lstat(path, &st) != 0 && (errno == ENOENT || errno == ENOTDIR)
    }

    /// Finishes the records of a removal that was cut short, and says what happened. It never deletes anything.
    static func finishInterrupted(in dir: URL = AppCleanseTrashStore.defaultDirectory, bin: URL? = nil) -> String? {
        let file = file(in: dir)
        guard let data = try? Data(contentsOf: file) else { return nil }
        defer { try? FileManager.default.removeItem(at: file) }
        guard var entry = try? JSONDecoder().decode(Entry.self, from: data) else { return nil }
        let done = AppCleanseTrashStore.load(in: dir).contains { $0.id == entry.id }
            || AppCleanseHistoryStore.load(in: dir).contains { $0.recentlyDeletedID == entry.id || $0.id == entry.id }
        guard !done else { return nil }

        let noted = Set(entry.trashed.map(\.originalPath))
        let gone = entry.items.filter { noted.contains($0.path) || isGone($0.path) }
        // The last move may have finished without being noted
        let bins = Set([bin ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash")]
            + entry.trashed.map { URL(fileURLWithPath: $0.trashedPath).deletingLastPathComponent() })
        for item in gone where !item.permanent && !noted.contains(item.path) && item.fileNumber != 0 {
            for folder in bins {
                let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
                if let name = names.first(where: { fileNumber(folder.appendingPathComponent($0).path) == item.fileNumber }) {
                    entry.trashed.append(TrashedArtifactRecord(
                        originalPath: item.path, trashedPath: folder.appendingPathComponent(name).path, sizeBytes: item.sizeBytes, categoryRaw: item.categoryRaw
                    ))
                    break
                }
            }
        }
        let permanent = gone.filter(\.permanent).count, left = entry.items.count - gone.count
        let record = AppCleanseTrashStore.addRecord(
            id: entry.id, appName: entry.appName, bundleID: entry.bundleID, iconPNG: entry.iconPNG,
            trashedItems: entry.trashed, permanentlyRemovedCount: permanent, in: dir
        )
        if !gone.isEmpty {
            AppCleanseHistoryStore.append(DeletionLogEntry(
                id: record == nil ? entry.id : UUID(), recentlyDeletedID: record?.id, appName: entry.appName, bundleID: entry.bundleID, deletedAt: entry.startedAt,
                removedCount: gone.count, freedBytes: gone.reduce(0) { $0 + $1.sizeBytes }, trashedCount: entry.trashed.count,
                permanentlyRemovedCount: permanent, status: record == nil ? .permanentlyDeleted : .inBin,
                items: gone.map { .init(originalPath: $0.path, categoryRaw: $0.categoryRaw, sizeBytes: $0.sizeBytes, permanentlyRemoved: $0.permanent) }
            ), in: dir)
        }

        func count(_ n: Int, _ one: String, _ many: String) -> String { "\(n) \(n == 1 ? one : many)" }
        var parts = ["Deletr was stopped while removing \(entry.appName)."]
        if !entry.trashed.isEmpty { parts.append("\(count(entry.trashed.count, "item is", "items are")) in the Bin and can be recovered below.") }
        if permanent > 0 { parts.append("\(count(permanent, "item was", "items were")) permanently deleted.") }
        if left > 0 { parts.append("\(count(left, "item was", "items were")) left in place.") }
        if entry.askedAdmin, entry.items.contains(where: { $0.permanent && !isGone($0.path) }) {
            parts.append("macOS may still be finishing the permanent deletions, so check again in a moment.")
        }
        return parts.joined(separator: " ")
    }
}
