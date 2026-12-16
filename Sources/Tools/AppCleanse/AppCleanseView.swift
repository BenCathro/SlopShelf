import AppKit
import ShelfCore
import ShelfUI
import SwiftUI
import UniformTypeIdentifiers

struct AppCleanseView: View {
    @ObservedObject var model: AppCleanseModel
    var onPickApp: () -> Void
    var onInspectURL: (URL) -> Void
    var onCleanse: () -> Void
    var onClear: () -> Void
    var onOpenFullDiskAccess: () -> Void
    var onOpenAppManagement: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if model.scanning {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text("Deep-scanning Library, Containers, LaunchDaemons & Helpers…")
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
                dropPromptView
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
            Text("Finds hidden helpers, plists, containers, caches & LaunchDaemons. Batches admin prompts into one clean Touch ID approval.")
                .font(.system(size: 11))
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            ShelfCapsuleButton("Choose App…", symbol: "plus", tint: .orange, action: onPickApp)
                .padding(.top, 2)
        }
        .padding(.vertical, 16)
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

    // MARK: Scan Results List

    private func scanResultsView(_ scan: AppScanResult) -> some View {
        VStack(alignment: .leading, spacing: 9) {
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

            // Guided Full Disk Access notice if macOS TCC hid any folders
            if scan.blockedDirectoryCount > 0 {
                HStack(spacing: 8) {
                    Image(systemName: "lock.shield").foregroundColor(.orange)
                    Text("\(scan.blockedDirectoryCount) protected Library folders skipped — grant Full Disk Access for a deeper scan.")
                        .font(.system(size: 10.5))
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    ShelfCapsuleButton("Grant Access", action: onOpenFullDiskAccess)
                }
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.orange.opacity(0.14)))
            }

            // Guided partial-failure notice if some items remained blocked
            if let rep = model.report, !rep.failedItems.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundColor(ShelfTheme.errorCoral)
                    Text("\(rep.removedCount) removed, \(rep.failedItems.count) blocked by macOS permissions.")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(ShelfTheme.errorCoral)
                    Spacer()
                    if rep.needsAppManagementPermission {
                        ShelfCapsuleButton("App Management", action: onOpenAppManagement)
                    }
                }
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.red.opacity(0.14)))
            }

            // Artifact list
            ScrollView(.vertical) {
                VStack(spacing: 5) {
                    ForEach(model.artifacts) { item in
                        HStack(spacing: 8) {
                            Button { model.toggle(item.id) } label: {
                                Image(systemName: item.selected ? "checkmark.circle.fill" : "circle")
                                    .font(.system(size: 14))
                                    .foregroundColor(item.selected ? .orange : .secondary)
                            }
                            .buttonStyle(.plain)

                            VStack(alignment: .leading, spacing: 1) {
                                HStack(spacing: 5) {
                                    Text(item.url.lastPathComponent)
                                        .font(.system(size: 11.5, weight: .medium))
                                        .lineLimit(1)
                                    if item.requiresAdmin {
                                        Image(systemName: "lock.fill")
                                            .font(.system(size: 9))
                                            .foregroundColor(.orange)
                                            .help("Requires Touch ID / Admin approval")
                                    }
                                }
                                Text("\(item.category.rawValue) · \(item.displayPath)")
                                    .font(.system(size: 10))
                                    .foregroundColor(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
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
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(ShelfTheme.cardFill))
                    }
                }
            }
            .frame(maxHeight: 200)

            // Action footer
            HStack(spacing: 8) {
                Button(model.selectedCount == model.artifacts.count ? "Deselect All" : "Select All") {
                    model.setAllSelected(model.selectedCount != model.artifacts.count)
                }
                .buttonStyle(.plain)
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(.secondary)

                Spacer()

                if model.cleansing {
                    ProgressView().controlSize(.small)
                    Text("Cleansing…").font(.system(size: 11.5)).foregroundColor(.secondary)
                } else {
                    ShelfCapsuleButton(
                        model.selectedNeedsAdmin ? "Cleanse (\(model.selectedCount)) · Admin" : "Cleanse (\(model.selectedCount))",
                        symbol: "trash.fill",
                        tint: model.selectedCount > 0 ? .red : Color.white.opacity(0.15),
                        action: onCleanse
                    )
                }
            }
        }
    }

    private func doneSummaryView(_ rep: CleanseReport) -> some View {
        VStack(spacing: 10) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 26))
                .foregroundColor(.green)
            Text("Cleansed \(rep.removedCount) items")
                .font(.system(size: 14, weight: .semibold))
            Text("Freed \(ByteCountFormatter.string(fromByteCount: rep.freedBytes, countStyle: .file)). User files were moved to Trash so you can recover them if needed.")
                .font(.system(size: 11.5))
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
            ShelfCapsuleButton("Cleanse Another App", tint: .orange, action: onClear)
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
