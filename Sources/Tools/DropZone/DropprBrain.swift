import Foundation
import ShelfCore
import SlopKit

/// Droppr running outside the shelf. It keeps the same saved list and setting as before.
public final class DropprBrain: SlopTool {
    private struct Item: Equatable {
        let path: String, size: String, bytes: Int64
        var name: String { (path as NSString).lastPathComponent }
    }
    private static let pathsKey = "tool.dropzone.stagedPaths"
    private let store = ShelfStore(toolID: "dropzone")

    @Live private var items: [Item] = []
    @Live private var keep = false
    @Live private var copied = false
    private var copies = 0

    public init() {}

    // MARK: Screen

    public var accepts: Set<SlopInput> { [.files] }

    public var body: [UI] {
        if items.isEmpty {
            DropArea("Drop files or folders here", detail: "Drag them back out anywhere, or AirDrop in one click. Originals are never moved or deleted.") {
                Button("Add Files…", symbol: "plus") { self.browse() }
            }
        } else {
            let all = items.map(\.path)
            Row(spacing: 6) {
                Button(items.count == 1 ? "Drag 1 item" : "Drag All (\(items.count))", symbol: "hand.draw.fill") {}
                    .tint(.blue).help("Drag everything out to Finder, Resolve, Slack or any app")
                    .dragsOut(all) { self.draggedOut(all) }
                Button("Share", symbol: "square.and.arrow.up") { self.share(all) }.help("AirDrop or share everything")
                Spacer()
                IconButton(keep ? "pin.fill" : "pin", keep ? "Keeping items after dragging (click to clear them instead)" : "Items clear after dragging (click to keep them)") {
                    self.setKeep(!self.keep)
                }.size(26).tint(keep ? .blue : nil)
                IconButton("plus", "Add more files…") { self.browse() }.size(26)
                IconButton("trash", "Clear Droppr (originals untouched)") { self.set([]) }.size(26)
            }
            Card {
                Grid {
                    ForEach(items, key: \.path) { item in
                        Tile {
                            FileIcon(item.path)
                            Text(item.name).size(11).lines(1).cutMiddle()
                            Text(item.size).style(.caption).size(9.5).lines(1)
                        }
                        .help(item.path)
                        .dragsOut([item.path]) { self.draggedOut([item.path]) }
                        .onRemove("Remove from Droppr (file stays on disk)") { self.remove([item.path]) }
                        .menu {
                            Button("Reveal in Finder") { self.reveal([item.path]) }
                            Button("Open") { self.open(item.path) }
                            Button("Share / AirDrop…") { self.share([item.path]) }
                            Button("Copy File Path") { self.copyPath(item.path) }
                            Divider()
                            Button("Remove from Droppr") { self.remove([item.path]) }
                        }
                    }
                }
            }.compact().highlightsDrops()
            Row {
                Text(footer).style(.caption).tint(copied ? .green : nil)
                Spacer()
                Text(keep ? "Keep mode on" : "Clears after drag").style(.caption).size(10.5)
            }
        }
    }

    private var footer: String {
        if copied { return "Copied path to clipboard" }
        let total = items.reduce(0) { $0 + $1.bytes }
        return total > 0 ? "\(items.count) items · \(Self.format(total))" : "Drag any card out or drop more files"
    }

    public var settings: [UI] {
        SettingRow("Keep items after dragging out") { Toggle("", keep) { self.setKeep($0) } }
        if !items.isEmpty {
            SettingRow("Clear \(items.count) staged item\(items.count == 1 ? "" : "s")") {
                IconButton("trash", "Clear staged items") { self.set([]) }
            }
        }
    }

    public var menuBar: [UI] {
        if !items.isEmpty {
            Button("Droppr: \(items.count) \(items.count == 1 ? "item" : "items") staged") { self.showTool() }
            Button("Clear Droppr") { self.set([]) }
        }
    }

    // MARK: Files

    public func started() {
        keep = store.bool("keepAfterDrag", default: false)
        let saved = UserDefaults.standard.stringArray(forKey: Self.pathsKey) ?? []
        let still = present(saved)
        if still.count == saved.count { items = still } else { set(still) }
    }
    /// Forgets files that were moved or deleted in Finder.
    public func opened() {
        let still = items.filter { FileManager.default.fileExists(atPath: $0.path) }
        if still.count != items.count { set(still) }
    }

    /// The newest go first.
    public func dropped(files: [String]) {
        var seen = Set(items.map(\.path))
        let new = present(files.map { URL(fileURLWithPath: $0).standardizedFileURL.path }).filter { seen.insert($0.path).inserted }
        if !new.isEmpty { set(new.reversed() + items) }
    }

    private func present(_ paths: [String]) -> [Item] {
        paths.compactMap { path in
            guard FileManager.default.fileExists(atPath: path) else { return nil }
            let url = URL(fileURLWithPath: path)
            let info = try? url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey])
            let bytes = Int64(info?.fileSize ?? 0)
            let size = info?.isDirectory == true ? "Folder" : bytes > 0 ? Self.format(bytes) : url.pathExtension.uppercased()
            return Item(path: path, size: size, bytes: info?.isDirectory == true ? 0 : bytes)
        }
    }
    private static func format(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }

    private func set(_ new: [Item]) {
        items = new
        UserDefaults.standard.set(new.map(\.path), forKey: Self.pathsKey)
        // Handed over now, so a crash can't lose the list
        UserDefaults.standard.synchronize()
    }
    private func setKeep(_ on: Bool) {
        keep = on
        store.set(on, for: "keepAfterDrag")
        UserDefaults.standard.synchronize()
    }
    private func remove(_ paths: [String]) { set(items.filter { !paths.contains($0.path) }) }
    private func draggedOut(_ paths: [String]) { if !keep { remove(paths) } }
    private func browse() { Task { self.dropped(files: await self.choose("files", button: "Add to Droppr")) } }

    private func copyPath(_ path: String) {
        copy(path)
        copied = true
        copies += 1
        let mine = copies
        Task {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            if copies == mine { copied = false }
        }
    }
}
