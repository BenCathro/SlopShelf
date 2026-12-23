import BrainBridge
import Combine
import Foundation
import ShelfCore
import SlopKit

/// Deletr running outside the shelf.
public final class DeletrBrain: ToolBrain {
    public let tool = AppCleanseTool()
    public let host = BrainHost()
    @Live private var openEntries: Set<UUID> = []
    private var m: AppCleanseModel { tool.model }

    private static let ago: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .abbreviated
        return f
    }()
    private static let logDate: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "d MMM, HH:mm"
        return f
    }()

    public init() {}

    public var model: AnyPublisher<Void, Never> { m.objectWillChange.eraseToAnyPublisher() }
    public var hasSomethingToKeep: Bool { m.scanResult != nil || m.report != nil || m.recoverReport != nil || m.interruptedNotice != nil }

    // MARK: Screen

    public var accepts: Set<SlopInput> { [.files] }

    public var body: [UI] {
        if m.scanning {
            Row(spacing: 10) {
                Progress(nil)
                Text("Deep-scanning Library, vendor folders, Containers, Helpers & CrashReporter…").size(12).tint(.grey)
            }
        } else if let report = m.report, m.scanResult == nil {
            done(report)
        } else if let scan = m.scanResult {
            if scan.isSystemProtected { protected(scan) } else { results(scan) }
        } else {
            if let notice = m.interruptedNotice { Banner(notice, tone: .warning, onDismiss: { self.m.interruptedNotice = nil }) }
            DropArea("Drop an App here to delete cleanly",
                     detail: "Finds hidden helpers, vendor folders, plists, containers, caches & older versions. Your files go to the Bin so you can recover them; system files that can only be deleted permanently are labelled first.",
                     release: "Release to deep-scan app") {
                Button("Choose App…", symbol: "plus") { self.tool.chooseApp() }.tint(.orange)
            }.tint(.orange)
            recoverResult
            if !m.recentlyDeleted.isEmpty { recentlyDeleted }
            if !m.deletionHistory.isEmpty { log }
        }
    }

    // MARK: Recently Deleted

    @UIBuilder private var recoverResult: [UI] {
        if let r = m.recoverReport {
            let dismiss = { self.m.recoverReport = nil }
            if r.failedItems.isEmpty {
                Banner("Restored \(r.appName) (\(r.restoredCount) \(r.restoredCount == 1 ? "item" : "items") put back).", tone: .success, onDismiss: dismiss)
            } else if r.needsFullDiskAccess {
                Permission(ShelfPermissionKind.fullDiskAccess.rawValue, why: "Deletr needs Full Disk Access to read and move \(r.appName)'s files back out of your Bin.",
                           optional: false, tone: .error, retry: "Check Bin", onRetry: { self.tool.refreshRecentlyDeleted() }, onDismiss: dismiss)
            } else if r.needsAppManagementPermission {
                Permission(ShelfPermissionKind.appManagement.rawValue, why: "macOS blocked restoring \(r.appName) back into /Applications without App Management permission.",
                           optional: false, tone: .error, retry: "Check Bin", onRetry: { self.tool.refreshRecentlyDeleted() }, onDismiss: dismiss)
            } else {
                Banner("Restored \(r.restoredCount), \(r.failedItems.count) skipped: \(r.failedItems.first?.reason ?? "Some items could not be restored.")", tone: .warning, onDismiss: dismiss)
            }
        }
    }

    private var recentlyDeleted: UI {
        Column(spacing: 6, align: .leading) {
            Row(spacing: 6) {
                Symbol("clock.arrow.circlepath").size(11).tint(.grey)
                Text("Recently Deleted").size(11.5).bold()
                Text("(\(m.recentlyDeleted.count))").style(.caption).size(10.5)
                Spacer()
                Text("Until removed from Bin").style(.caption).size(10)
                IconButton("arrow.clockwise", "Re-check Bin for deleted items") { self.tool.refreshRecentlyDeleted() }.plain().size(10)
            }
            if m.trashAccessBlocked && !m.dismissedTrashNotice && ShelfPermissions.status(for: .fullDiskAccess) != .userRefused {
                Permission(ShelfPermissionKind.fullDiskAccess.rawValue,
                           why: "Deletr couldn't check your Bin to see if these files were emptied, and needs Full Disk Access to move them back when you click Recover.",
                           optional: true, tone: .info, retry: "Check Bin", onRetry: { self.tool.refreshRecentlyDeleted() }, onDismiss: { self.m.dismissedTrashNotice = true })
            }
            ScrollList(height: 150) {
                ForEach(m.recentlyDeleted, key: \.id.uuidString) { record in
                    Card {
                        Row(spacing: 9) {
                            if let icon = AppCleanseTrashStore.iconURL(for: record) { Picture(icon.path).size(28) } else { Symbol("app.dashed").size(16).tint(.grey).width(28) }
                            Column(spacing: 1.5, align: .leading) {
                                Text(record.appName).size(12).bold().lines(1)
                                Text("\(items(record.trashedItems.count)) · \(record.formattedSize) · \(Self.ago.localizedString(for: min(record.deletedAt, Date() - 1), relativeTo: Date()))").style(.caption).size(10).lines(1)
                            }
                            if m.recoveringID == record.id {
                                Progress(nil).width(72)
                            } else {
                                Button("Recover", symbol: "arrow.uturn.backward") { self.tool.recoverDeleted(record) }
                                    .help("Put all \(record.trashedItems.count) items from Bin back to their original folders").disabled(m.recoveringID != nil)
                            }
                        }
                    }.compact()
                }
            }
        }
    }

    // MARK: Deletion Log

    private var log: UI {
        Column(spacing: 6, align: .leading) {
            Row(spacing: 6) {
                Row(spacing: 6) {
                    Symbol("list.bullet.rectangle").size(11).tint(.grey)
                    Text("Deletion Log").size(11.5).bold()
                    Text("(\(m.deletionHistory.count))").style(.caption).size(10.5)
                    Symbol(m.historyExpanded ? "chevron.down" : "chevron.right").size(9.5).tint(.grey)
                }.onTap { self.m.historyExpanded.toggle() }.help(m.historyExpanded ? "Collapse deletion log" : "Show log of deleted apps and timestamps")
                Spacer()
                if m.historyExpanded {
                    Button("Clear") {
                        self.openEntries = []
                        self.tool.clearHistory()
                    }.plain().size(10.5).help("Clear deletion log")
                }
            }
            if m.historyExpanded {
                ScrollList(height: 165) { ForEach(m.deletionHistory, key: \.id.uuidString) { entry($0) } }
            }
        }
    }

    private func entry(_ e: DeletionLogEntry) -> UI {
        let open = openEntries.contains(e.id)
        let card = Card(spacing: 5) {
            Row {
                Column(spacing: 1.5, align: .leading) {
                    Row(spacing: 6) {
                        Text(e.appName).size(11.5).bold().lines(1)
                        switch e.status {
                        case .inBin: Tag("In Bin").tint(.orange)
                        case .emptied: Tag("Emptied").tint(.grey)
                        case .recovered: Tag("Restored").tint(.green)
                        case .permanentlyDeleted: Tag("Deleted").tint(.red)
                        }
                    }
                    Text("\(Self.logDate.string(from: e.deletedAt)) · \(items(e.removedCount)) · \(e.formattedSize)").style(.caption).size(10).lines(1)
                }
                if !e.items.isEmpty { Symbol(open ? "chevron.down" : "chevron.right").size(9.5).tint(.grey) }
            }
            if open {
                ForEach(e.items, key: \.id) { item in
                    Row(spacing: 6) {
                        Symbol(item.permanentlyRemoved ? "flame.fill" : "trash").size(8.5).tint(item.permanentlyRemoved ? .red : .grey).width(11)
                        Column(spacing: 0.5, align: .leading) {
                            Text(item.displayName).size(10.5).lines(1)
                            Text(item.displayPath).style(.caption).size(9.5).lines(1).cutMiddle()
                        }
                        Text(item.formattedSize).style(.number).size(9.5).tint(.grey)
                    }
                }
            }
        }.compact()
        return e.items.isEmpty ? card : card.onTap { if open { self.openEntries.remove(e.id) } else { self.openEntries.insert(e.id) } }
    }

    // MARK: Scan results

    private func protected(_ scan: AppScanResult) -> UI {
        Card(align: .centre) {
            Symbol("lock.shield.fill").size(22).tint(.orange)
            Text("\(scan.appName) is protected by macOS").size(13).bold()
            Text("Built-in system apps in /System/Applications cannot be removed.").size(11.5).tint(.grey)
            Button("Scan Another App") { self.tool.clearAll() }
        }
    }

    @UIBuilder private func results(_ scan: AppScanResult) -> [UI] {
        Row(spacing: 10) {
            FileIcon(scan.appURL.path).size(40)
            Column(spacing: 2, align: .leading) {
                Row(spacing: 6) {
                    Text(scan.appName).style(.title).size(13.5).lines(1)
                    if scan.isRunning { Tag("Running").tint(.orange) }
                }
                Text(scan.bundleID.isEmpty ? scan.appURL.path : scan.bundleID).style(.mono).size(10.5).tint(.grey).lines(1)
                Text("\(m.selectedCount) of \(m.artifacts.count) items · \(ByteCountFormatter.string(fromByteCount: m.selectedBytes, countStyle: .file))").size(11).tint(.orange)
            }
            IconButton("xmark", "Clear") { if !self.m.cleansing { self.tool.clearAll() } }.size(30).disabled(m.cleansing)
        }
        if scan.blockedDirectoryCount > 0 && !m.dismissedBlockedNotice {
            Permission(ShelfPermissionKind.fullDiskAccess.rawValue,
                       why: "macOS skipped \(scan.blockedDirectoryCount) protected Library \(scan.blockedDirectoryCount == 1 ? "folder" : "folders") during the scan. Granting Full Disk Access lets Deletr inspect those folders for leftover app files.",
                       optional: true, tone: .warning, retry: "Re-scan", onRetry: { self.tool.inspectApp(scan.appURL) }, onDismiss: { self.m.dismissedBlockedNotice = true })
        }
        if let r = m.report, !r.failedItems.isEmpty {
            if r.needsAppManagementPermission {
                Permission(ShelfPermissionKind.appManagement.rawValue,
                           why: "\(r.removedCount) \(r.removedCount == 1 ? "item was" : "items were") removed, but macOS blocked deleting the app bundle in /Applications without App Management permission.",
                           optional: false, tone: .error, retry: m.selectedPermanentItems.isEmpty ? "Retry" : "Retry Permanent Delete",
                           onRetry: cleanse(), onDismiss: { self.tool.clearReport() })
            } else {
                Banner(r.failureText, tone: r.onlyCancelled ? .info : .error, symbol: r.onlyCancelled ? nil : "exclamationmark.triangle.fill", onDismiss: { self.tool.clearReport() })
            }
        }
        if let left = m.report?.stillRunningText { Banner(left, tone: .warning) }
        ScrollList(height: 230, spacing: 6) {
            ForEach(m.directArtifacts, key: \.id) { row($0) }
            if !m.relatedArtifacts.isEmpty {
                Card(spacing: 5) {
                    Row(spacing: 6) {
                        Symbol("questionmark.folder.fill").size(11).tint(.yellow)
                        Text("Possibly Related or Older Versions (\(m.relatedArtifacts.count))").size(11).bold()
                        Spacer()
                        Button(m.allRelatedSelected ? "Deselect" : "Select All") { self.edit { $0.setRelatedSelected(!$0.allRelatedSelected) } }.plain().size(10.5).tint(.orange)
                            .help("Items with a warning are only ticked one by one")
                    }
                    Text("These files aren't directly tied to \(scan.appName), but look like an older version, shared vendor data or a hidden folder with the same name. Check any you also want to remove.").style(.caption).size(10)
                    ForEach(m.relatedArtifacts, key: \.id) { row($0) }
                }.compact().tint(.yellow)
            }
        }
        if let notice = m.processesNotice { Banner(notice, tone: .info, symbol: "bolt.slash.fill") }
        if let warning = m.permanentDeletionWarning { Banner(warning, tone: .error, symbol: "flame.fill") }
        Row {
            Button(m.mainItemsSelected ? "Deselect All" : "Select All") { self.edit { $0.toggleMainSelection() } }.plain()
                .help(m.mainItemsSelected ? "Untick everything" : "Tick \(scan.appName)'s own files. Possibly Related items are chosen separately.")
            Spacer()
            if m.cleansing {
                Progress(nil)
                Text("Cleansing…").size(11.5).tint(.grey)
            } else {
                Button(m.cleanseButtonTitle, symbol: "trash.fill", cleanse()).tint(m.selectedCount > 0 ? .red : nil).disabled(m.selectedCount == 0)
            }
        }
    }

    /// Clicks take a moment to arrive, so this deletes only if what's ticked is still exactly what the button showed.
    private func cleanse() -> () -> Void {
        let app = m.scanResult?.appURL, shown = m.artifacts.filter(\.selected)
        return {
            guard self.m.scanResult?.appURL == app, self.m.artifacts.filter(\.selected) == shown else { return }
            self.tool.runCleanse()
        }
    }
    private func edit(_ change: (AppCleanseModel) -> Void) { if !m.cleansing { change(m) } }

    private func row(_ item: AppArtifact) -> UI {
        let name = item.url.lastPathComponent
        return Card {
            Row {
                IconButton(item.selected ? "checkmark.circle.fill" : "circle", "\(item.selected ? "Deselect" : "Select") \(name)") { self.edit { $0.toggle(item.id) } }
                    .plain().size(14).tint(item.selected ? .orange : .grey)
                Column(spacing: 1.5, align: .leading) {
                    Row(spacing: 5) {
                        Text(name).size(11.5).lines(1)
                        if item.deletesPermanently {
                            Tag("Permanent", symbol: "flame.fill").tint(.red).help("Deleted permanently, not moved to the Bin. Requires Touch ID / Admin approval.")
                        }
                    }
                    Text("\(item.category.rawValue) · \(item.displayPath)").style(.caption).size(10).lines(1).cutMiddle()
                    if let reason = item.matchReason { Text(reason).size(9.5).tint(.yellow).lines(1).help(reason) }
                    if let warning = item.warning {
                        Row(spacing: 4) {
                            Symbol("exclamationmark.triangle.fill").size(9).tint(.red)
                            Text(warning).size(9.5).tint(.red).lines(2)
                        }
                    }
                    // A cancel is fully explained by the banner, so don't repeat it on every row
                    if let r = m.report, !r.onlyCancelled, let why = r.failureReason(for: item) { Text(why).size(9.5).tint(.red).lines(2).help(why) }
                }
                Text(item.formattedSize).style(.number).size(10.5).tint(.grey)
                IconButton("magnifyingglass", "Reveal \(name) in Finder") { self.reveal([item.url.path]) }.plain().size(10.5)
            }
        }.compact()
    }

    private func done(_ r: CleanseReport) -> UI {
        Card(spacing: 10, align: .centre) {
            Symbol("checkmark.circle.fill").size(26).tint(.green)
            Text("Cleansed \(items(r.removedCount))").style(.title)
            Text(r.summaryText).size(11.5).tint(.grey)
            if let left = r.stillRunningText { Banner(left, tone: .warning) }
            Button("Done") { self.tool.clearAll() }.tint(.orange)
        }
    }

    private func items(_ n: Int) -> String { "\(n) \(n == 1 ? "item" : "items")" }
}
