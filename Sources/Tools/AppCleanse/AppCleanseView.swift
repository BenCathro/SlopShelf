import AppKit
import ShelfCore
import ShelfUI
import SwiftUI
import UniformTypeIdentifiers

struct AppCleanseView: View {
    @ObservedObject var model: AppCleanseModel
    var onPickApp: () -> Void
    var onInspectURL: (URL) -> Void
    var onRescan: () -> Void
    var onCleanse: () -> Void
    var onRecover: (RecentlyDeletedApp) -> Void
    var onRefreshTrash: () -> Void
    var onClearHistory: () -> Void
    var onClear: () -> Void
    var onDismissReport: () -> Void
    var onDismissRecoverReport: () -> Void

    @State private var expandedHistoryIDs: Set<UUID> = []

    private static let relativeDateFormatter: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .abbreviated
        return f
    }()

    private static let logDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "d MMM, HH:mm"
        return f
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if model.scanning {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text("Deep-scanning Library, vendor folders, Containers, Helpers & CrashReporter…")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 74)
            } else if let report = model.report, model.scanResult == nil {
                doneSummaryView(report)
            } else if let scan = model.scanResult {
                if scan.isSystemProtected {
                    systemProtectedBanner(scan)
                } else {
                    scanResultsView(scan)
                }
            } else {
                if let notice = model.interruptedNotice {
                    ShelfBanner(notice, style: .warning, dismissLabel: "Dismiss notice", onDismiss: { model.interruptedNotice = nil })
                }
                dropPromptView
                recoverStatusBanners
                if !model.recentlyDeleted.isEmpty {
                    recentlyDeletedSection
                }
                if !model.deletionHistory.isEmpty {
                    deletionHistorySection
                }
            }
        }
        .padding(ShelfTheme.bodyInsets)
        .frame(width: ShelfSizeClass.standard.width)
        .onDrop(of: [.fileURL], isTargeted: $model.isDropTargeted) { providers in
            handleDrop(providers)
        }
    }

    // MARK: Empty Drop Prompt

    private var dropPromptView: some View {
        VStack(spacing: 8) {
            DeletrIconView(size: 28)
            Text(model.isDropTargeted ? "Release to deep-scan app" : "Drop an App here to delete cleanly")
                .font(.system(size: 13, weight: .semibold))
            Text("Finds hidden helpers, vendor folders, plists, containers, caches & older versions. Your files go to the Bin so you can recover them; system files that can only be deleted permanently are labelled first.")
                .font(.system(size: 11))
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            ShelfCapsuleButton("Choose App…", symbol: "plus", tint: .orange, action: onPickApp)
                .padding(.top, 2)
        }
        .padding(.vertical, 14)
        .padding(.horizontal, 18)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: ShelfTheme.cardRadius, style: .continuous)
                .fill(model.isDropTargeted ? Color.orange.opacity(0.16) : ShelfTheme.cardFill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: ShelfTheme.cardRadius, style: .continuous)
                .strokeBorder(
                    model.isDropTargeted ? Color.orange.opacity(0.85) : Color.white.opacity(0.14),
                    style: StrokeStyle(lineWidth: 1.2, dash: [5, 4])
                )
        )
    }

    // MARK: Recently Deleted (Bin-tracked with 1-Click Recover)

    @ViewBuilder
    private var recoverStatusBanners: some View {
        if let recRep = model.recoverReport {
            if recRep.failedItems.isEmpty {
                ShelfBanner(
                    "Restored \(recRep.appName) (\(recRep.restoredCount) \(recRep.restoredCount == 1 ? "item" : "items") put back).",
                    style: .success,
                    dismissLabel: "Dismiss notice",
                    onDismiss: onDismissRecoverReport
                )
            } else {
                let permKind: ShelfPermissionKind? = recRep.needsFullDiskAccess
                    ? .fullDiskAccess
                    : (recRep.needsAppManagementPermission ? .appManagement : nil)
                if let permKind {
                    let why = permKind == .fullDiskAccess
                        ? "Deletr needs Full Disk Access to read and move \(recRep.appName)'s files back out of your Bin."
                        : "macOS blocked restoring \(recRep.appName) back into /Applications without App Management permission."
                    ShelfPermissionCallout(
                        kind: permKind,
                        toolName: "Deletr",
                        why: why,
                        optional: false,
                        style: .error,
                        retryTitle: "Check Bin",
                        onRetry: onRefreshTrash,
                        onDismiss: onDismissRecoverReport
                    )
                } else {
                    let firstReason = recRep.failedItems.first?.reason ?? "Some items could not be restored."
                    ShelfBanner(
                        "Restored \(recRep.restoredCount), \(recRep.failedItems.count) skipped: \(firstReason)",
                        style: .warning,
                        dismissLabel: "Dismiss notice",
                        onDismiss: onDismissRecoverReport
                    )
                }
            }
        }
    }

    private var recentlyDeletedSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(.secondary)
                Text("Recently Deleted")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundColor(.white.opacity(0.9))
                Text("(\(model.recentlyDeleted.count))")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundColor(.secondary)
                Spacer()
                Text("Until removed from Bin")
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)
                Button(action: onRefreshTrash) {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(.secondary)
                        .frame(width: 20, height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Re-check Bin for deleted items")
                .accessibilityLabel("Re-check Bin")
            }

            if model.trashAccessBlocked && !model.dismissedTrashNotice && ShelfPermissions.status(for: .fullDiskAccess) != .userRefused {
                ShelfPermissionCallout(
                    kind: .fullDiskAccess,
                    toolName: "Deletr",
                    why: "Deletr couldn't check your Bin to see if these files were emptied, and needs Full Disk Access to move them back when you click Recover.",
                    optional: true,
                    style: .info,
                    retryTitle: "Check Bin",
                    onRetry: onRefreshTrash,
                    onDismiss: { model.dismissedTrashNotice = true }
                )
            }

            ScrollView(.vertical) {
                VStack(spacing: 5) {
                    ForEach(model.recentlyDeleted) { record in
                        let isRecovering = model.recoveringID == record.id
                        HStack(spacing: 9) {
                            Group {
                                if let icon = model.cachedIcons[record.id] {
                                    Image(nsImage: icon)
                                        .resizable()
                                        .interpolation(.high)
                                } else {
                                    Image(systemName: "app.dashed")
                                        .font(.system(size: 16))
                                        .foregroundColor(.secondary)
                                }
                            }
                            .frame(width: 28, height: 28)

                            VStack(alignment: .leading, spacing: 1.5) {
                                Text(record.appName)
                                    .font(.system(size: 12, weight: .semibold))
                                    .lineLimit(1)
                                HStack(spacing: 4) {
                                    let countText = "\(record.trashedItems.count) \(record.trashedItems.count == 1 ? "item" : "items")"
                                    let ago = Self.relativeDateFormatter.localizedString(for: record.deletedAt, relativeTo: Date())
                                    Text("\(countText) · \(record.formattedSize) · \(ago)")
                                        .font(.system(size: 10))
                                        .foregroundColor(.secondary)
                                        .lineLimit(1)
                                }
                            }

                            Spacer(minLength: 4)

                            if isRecovering {
                                ProgressView().controlSize(.small)
                                    .frame(width: 72, height: 26)
                            } else {
                                ShelfCapsuleButton("Recover", symbol: "arrow.uturn.backward") {
                                    onRecover(record)
                                }
                                .help("Put all \(record.trashedItems.count) items from Bin back to their original folders")
                            }
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(ShelfTheme.cardFill))
                    }
                }
            }
            .frame(maxHeight: 150)
        }
    }

    // MARK: Deletion Log (Persistent History of What Was Deleted & When)

    private var deletionHistorySection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Button {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        model.historyExpanded.toggle()
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "list.bullet.rectangle")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(.secondary)
                        Text("Deletion Log")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundColor(.white.opacity(0.9))
                        Text("(\(model.deletionHistory.count))")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundColor(.secondary)
                            .monospacedDigit()
                        Image(systemName: model.historyExpanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundColor(.secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(model.historyExpanded ? "Collapse deletion log" : "Show log of deleted apps and timestamps")
                .accessibilityLabel(model.historyExpanded ? "Collapse deletion log" : "Expand deletion log")

                Spacer()

                if model.historyExpanded {
                    Button("Clear") {
                        expandedHistoryIDs.removeAll()
                        onClearHistory()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundColor(.secondary)
                    .help("Clear deletion log")
                }
            }

            if model.historyExpanded {
                ScrollView(.vertical) {
                    VStack(spacing: 5) {
                        ForEach(model.deletionHistory) { entry in
                            deletionHistoryRow(entry)
                        }
                    }
                }
                .frame(maxHeight: 165)
            }
        }
    }

    private func deletionHistoryRow(_ entry: DeletionLogEntry) -> some View {
        let isExpanded = expandedHistoryIDs.contains(entry.id)
        let canExpand = !entry.items.isEmpty
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1.5) {
                    HStack(spacing: 6) {
                        Text(entry.appName)
                            .font(.system(size: 11.5, weight: .semibold))
                            .lineLimit(1)
                        historyStatusPill(entry.status)
                    }
                    let countText = "\(entry.removedCount) \(entry.removedCount == 1 ? "item" : "items")"
                    let dateText = Self.logDateFormatter.string(from: entry.deletedAt)
                    Text("\(dateText) · \(countText) · \(entry.formattedSize)")
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)
                        .monospacedDigit()
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                if canExpand {
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundColor(.secondary)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture {
                guard canExpand else { return }
                withAnimation(.easeInOut(duration: 0.14)) {
                    if isExpanded {
                        expandedHistoryIDs.remove(entry.id)
                    } else {
                        expandedHistoryIDs.insert(entry.id)
                    }
                }
            }

            if isExpanded && canExpand {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(entry.items) { item in
                        HStack(spacing: 6) {
                            Image(systemName: item.permanentlyRemoved ? "flame.fill" : "trash")
                                .font(.system(size: 8.5))
                                .foregroundColor(item.permanentlyRemoved ? .red.opacity(0.85) : .secondary)
                                .frame(width: 11)
                            VStack(alignment: .leading, spacing: 0.5) {
                                Text(item.displayName)
                                    .font(.system(size: 10.5, weight: .medium))
                                    .lineLimit(1)
                                Text(item.displayPath)
                                    .font(.system(size: 9.5))
                                    .foregroundColor(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                            Spacer(minLength: 4)
                            Text(item.formattedSize)
                                .font(.system(size: 9.5))
                                .foregroundColor(.secondary)
                                .monospacedDigit()
                        }
                    }
                }
                .padding(.top, 3)
                .padding(.leading, 2)
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(ShelfTheme.cardFill))
    }

    private func historyStatusPill(_ status: DeletionLogEntry.Status) -> some View {
        let (label, color): (String, Color) = {
            switch status {
            case .inBin: return ("In Bin", .orange)
            case .emptied: return ("Emptied", .secondary)
            case .recovered: return ("Restored", .green)
            case .permanentlyDeleted: return ("Deleted", .red)
            }
        }()
        return Text(label)
            .font(.system(size: 9, weight: .semibold))
            .foregroundColor(status == .emptied ? .secondary : color)
            .padding(.horizontal, 5.5)
            .padding(.vertical, 1.5)
            .background(Capsule().fill(color.opacity(status == .emptied ? 0.16 : 0.22)))
    }

    private func systemProtectedBanner(_ scan: AppScanResult) -> some View {
        VStack(spacing: 8) {
            Image(systemName: "lock.shield.fill").font(.system(size: 22)).foregroundColor(.orange)
            Text("\(scan.appName) is protected by macOS").font(.system(size: 13, weight: .semibold))
            Text("Built-in system apps in /System/Applications cannot be removed.")
                .font(.system(size: 11.5)).foregroundColor(.secondary).multilineTextAlignment(.center)
            ShelfCapsuleButton("Scan Another App", action: onClear)
        }
        .frame(maxWidth: .infinity)
        .padding(14)
        .background(RoundedRectangle(cornerRadius: ShelfTheme.cardRadius, style: .continuous).fill(ShelfTheme.cardFill))
    }

    // MARK: Scan Results List (Direct + Possibly Related / Older Versions)

    private func scanResultsView(_ scan: AppScanResult) -> some View {
        let direct = model.directArtifacts
        let related = model.relatedArtifacts

        return VStack(alignment: .leading, spacing: 9) {
            // App header
            HStack(spacing: 10) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: scan.appURL.path))
                    .resizable()
                    .frame(width: 40, height: 40)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(scan.appName).font(.system(size: 13.5, weight: .semibold)).lineLimit(1)
                        if scan.isRunning {
                            Text("Running")
                                .font(.system(size: 9.5, weight: .semibold))
                                .padding(.horizontal, 6).padding(.vertical, 1)
                                .background(Capsule().fill(Color.orange.opacity(0.3)))
                        }
                    }
                    Text(scan.bundleID.isEmpty ? scan.appURL.path : scan.bundleID)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                    Text("\(model.selectedCount) of \(model.artifacts.count) items · \(ByteCountFormatter.string(fromByteCount: model.selectedBytes, countStyle: .file))")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(.orange)
                        .monospacedDigit()
                }
                Spacer(minLength: 4)
                ShelfRoundButton(symbol: "xmark", name: "Clear", size: 30, action: onClear)
            }

            // Guided centralized Full Disk Access callout if macOS TCC hid any Library folders
            if scan.blockedDirectoryCount > 0 && !model.dismissedBlockedNotice {
                ShelfPermissionCallout(
                    kind: .fullDiskAccess,
                    toolName: "Deletr",
                    why: "macOS skipped \(scan.blockedDirectoryCount) protected Library \(scan.blockedDirectoryCount == 1 ? "folder" : "folders") during the scan. Granting Full Disk Access lets Deletr inspect those folders for leftover app files.",
                    optional: true,
                    style: .warning,
                    retryTitle: "Re-scan",
                    onRetry: onRescan,
                    onDismiss: { model.dismissedBlockedNotice = true }
                )
            }

            // Guided centralized App Management callout if macOS blocked removing the .app bundle
            if let rep = model.report, !rep.failedItems.isEmpty {
                if rep.needsAppManagementPermission {
                    ShelfPermissionCallout(
                        kind: .appManagement,
                        toolName: "Deletr",
                        why: "\(rep.removedCount) \(rep.removedCount == 1 ? "item was" : "items were") removed, but macOS blocked deleting the app bundle in /Applications without App Management permission.",
                        optional: false,
                        style: .error,
                        retryTitle: model.selectedPermanentItems.isEmpty ? "Retry" : "Retry Permanent Delete",
                        onRetry: onCleanse,
                        onDismiss: onDismissReport
                    )
                } else {
                    ShelfBanner(
                        rep.failureText,
                        style: rep.onlyCancelled ? .info : .error,
                        symbol: rep.onlyCancelled ? nil : "exclamationmark.triangle.fill",
                        dismissLabel: rep.onlyCancelled ? "Dismiss notice" : "Dismiss error",
                        onDismiss: onDismissReport
                    )
                }
            }

            if let stillRunning = model.report?.stillRunningText {
                ShelfBanner(stillRunning, style: .warning)
            }

            // Artifact list (Direct matches first, then Possibly Related / Older Versions)
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 6) {
                    if !direct.isEmpty {
                        ForEach(direct) { item in
                            artifactRow(item)
                        }
                    }

                    if !related.isEmpty {
                        VStack(alignment: .leading, spacing: 5) {
                            HStack(spacing: 6) {
                                Image(systemName: "questionmark.folder.fill")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundColor(.yellow)
                                Text("Possibly Related or Older Versions (\(related.count))")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundColor(.white.opacity(0.92))
                                Spacer()
                                Button(model.allRelatedSelected ? "Deselect" : "Select All") {
                                    model.setRelatedSelected(!model.allRelatedSelected)
                                }
                                .help("Items with a warning are only ticked one by one")
                                .buttonStyle(.plain)
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundColor(.orange)
                            }
                            Text("These files aren't directly tied to \(scan.appName), but look like an older version, shared vendor data or a hidden folder with the same name. Check any you also want to remove.")
                                .font(.system(size: 10))
                                .foregroundColor(.secondary)
                                .fixedSize(horizontal: false, vertical: true)

                            ForEach(related) { item in
                                artifactRow(item)
                            }
                        }
                        .padding(8)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(Color.yellow.opacity(0.07))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .stroke(Color.yellow.opacity(0.22), lineWidth: 0.75)
                        )
                        .padding(.top, 2)
                    }
                }
            }
            .frame(maxHeight: 230)

            if let notice = model.processesNotice {
                ShelfBanner(notice, style: .info, symbol: "bolt.slash.fill")
            }

            if let warning = model.permanentDeletionWarning {
                ShelfBanner(warning, style: .error, symbol: "flame.fill")
            }

            // Action footer
            HStack(spacing: 8) {
                Button(model.mainItemsSelected ? "Deselect All" : "Select All") {
                    model.toggleMainSelection()
                }
                .help(model.mainItemsSelected ? "Untick everything" : "Tick \(scan.appName)'s own files. Possibly Related items are chosen separately.")
                .buttonStyle(.plain)
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(.secondary)

                Spacer()

                if model.cleansing {
                    ProgressView().controlSize(.small)
                    Text("Cleansing…").font(.system(size: 11.5)).foregroundColor(.secondary)
                } else {
                    ShelfCapsuleButton(
                        model.cleanseButtonTitle,
                        symbol: "trash.fill",
                        tint: model.selectedCount > 0 ? .red : Color.white.opacity(0.15),
                        action: onCleanse
                    )
                }
            }
        }
    }

    private func artifactRow(_ item: AppArtifact) -> some View {
        HStack(spacing: 8) {
            Button { model.toggle(item.id) } label: {
                Image(systemName: item.selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 14))
                    .foregroundColor(item.selected ? .orange : .secondary)
            }
            .buttonStyle(.plain)
            .help(item.selected ? "Exclude from deletion" : "Include in deletion")
            .accessibilityLabel(item.selected ? "Deselect \(item.url.lastPathComponent)" : "Select \(item.url.lastPathComponent)")

            VStack(alignment: .leading, spacing: 1.5) {
                HStack(spacing: 5) {
                    Text(item.url.lastPathComponent)
                        .font(.system(size: 11.5, weight: .medium))
                        .lineLimit(1)
                    if item.deletesPermanently {
                        Label("Permanent", systemImage: "flame.fill")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundColor(ShelfTheme.errorCoral)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(Color.red.opacity(0.18)))
                            .fixedSize()
                            .help("Deleted permanently, not moved to the Bin. Requires Touch ID / Admin approval.")
                            .accessibilityLabel("Will be permanently deleted. Requires admin approval.")
                    }
                }
                Text("\(item.category.rawValue) · \(item.displayPath)")
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if let reason = item.matchReason {
                    Text(reason)
                        .font(.system(size: 9.5))
                        .foregroundColor(.yellow.opacity(0.85))
                        .lineLimit(1)
                        .help(reason)
                }
                if let warning = item.warning {
                    Label(warning, systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundColor(ShelfTheme.errorCoral)
                        .lineLimit(2)
                }
                // A cancel is fully explained by the banner, so don't repeat it on every row
                if let report = model.report, !report.onlyCancelled, let failure = report.failureReason(for: item) {
                    Text(failure)
                        .font(.system(size: 9.5))
                        .foregroundColor(ShelfTheme.errorCoral)
                        .lineLimit(2)
                        .help(failure)
                }
            }
            Spacer(minLength: 4)
            Text(item.formattedSize)
                .font(.system(size: 10.5))
                .foregroundColor(.secondary)
                .monospacedDigit()
            Button { NSWorkspace.shared.activateFileViewerSelecting([item.url]) } label: {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 10.5))
                    .foregroundColor(.secondary)
            }
            .buttonStyle(.plain)
            .help("Reveal in Finder")
            .accessibilityLabel("Reveal \(item.url.lastPathComponent) in Finder")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(ShelfTheme.cardFill))
    }

    private func doneSummaryView(_ rep: CleanseReport) -> some View {
        VStack(spacing: 10) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 26))
                .foregroundColor(.green)
            Text("Cleansed \(rep.removedCount) \(rep.removedCount == 1 ? "item" : "items")")
                .font(.system(size: 14, weight: .semibold))
            Text(rep.summaryText)
                .font(.system(size: 11.5))
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if let stillRunning = rep.stillRunningText {
                ShelfBanner(stillRunning, style: .warning)
            }
            ShelfCapsuleButton("Done", tint: .orange, action: onClear)
        }
        .frame(maxWidth: .infinity)
        .padding(14)
        .background(RoundedRectangle(cornerRadius: ShelfTheme.cardRadius, style: .continuous).fill(ShelfTheme.cardFill))
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        for p in providers where p.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            p.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { data, _ in
                let url: URL?
                if let d = data as? Data { url = URL(dataRepresentation: d, relativeTo: nil) }
                else if let u = data as? URL { url = u }
                else { url = nil }
                guard let url, url.pathExtension.lowercased() == "app" else { return }
                Task { @MainActor in onInspectURL(url) }
            }
            return true
        }
        return false
    }
}
