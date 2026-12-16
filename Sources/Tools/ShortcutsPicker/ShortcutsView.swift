import AppKit
import ShelfCore
import ShelfUI
import SwiftUI

struct ShortcutsView: View {
    @ObservedObject var model: ShortcutsModel
    var onRefresh: () -> Void
    var onSelectFolder: (String?) -> Void
    var onRun: (String) -> Void
    var onRunInteractive: (String) -> Void
    var onCancel: () -> Void
    var onEdit: (String) -> Void
    var onReportError: (String) -> Void

    @State private var copiedOutput = false

    private let columns = [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            searchBar
            folderStrip

            if model.hasStagedInput {
                stagedInputBanner
            }

            if let running = model.runningName {
                runningBanner(running)
            }

            if !model.lastOutput.isEmpty {
                outputBanner
            }

            if !model.lastError.isEmpty {
                ShelfErrorBanner(model.lastError) { onReportError(model.lastError) }
            }

            if model.loadingList && model.allShortcuts.isEmpty {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Loading Apple Shortcuts…").font(.system(size: 12)).foregroundColor(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 60)
            } else if model.visibleShortcuts.isEmpty {
                Text(model.searchText.isEmpty ? "No shortcuts in this view." : "No shortcuts match “\(model.searchText)”.")
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 54)
            } else {
                LazyVGrid(columns: columns, spacing: 7) {
                    ForEach(model.visibleShortcuts.prefix(24)) { shortcut in
                        shortcutTile(shortcut)
                    }
                }
                if model.visibleShortcuts.count > 24 {
                    Text("Showing 24 of \(model.visibleShortcuts.count) — type to filter or pin favorites")
                        .font(.system(size: 10.5))
                        .foregroundColor(.secondary)
                        .frame(maxWidth: .infinity, alignment: .center)
                }
            }
        }
        .padding(ShelfTheme.bodyInsets)
        .frame(width: ShelfSizeClass.standard.width)
        .onChange(of: model.searchText) { _ in model.recomputeVisible() }
    }

    // MARK: Search & Refresh

    private var searchBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundColor(.secondary)
                TextField("", text: $model.searchText, prompt: Text("Search Apple Shortcuts…").foregroundColor(.gray))
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5, weight: .medium))
                if !model.searchText.isEmpty {
                    Button { model.searchText = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11.5))
                            .foregroundColor(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 30)
            .shelfGlass(Capsule())

            Button(action: onRefresh) {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundColor(.secondary)
                    .frame(width: 28, height: 28)
                    .shelfGlass(Circle())
            }
            .buttonStyle(ShelfPressStyle())
            .help("Refresh shortcuts list")
            .accessibilityLabel("Refresh shortcuts")
        }
    }

    // MARK: Folder Filter Pills

    private var folderStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 5) {
                folderPill("All", tag: nil)
                if !model.pinnedNames.isEmpty {
                    folderPill("Pinned", symbol: "star.fill", tag: "__pinned__")
                }
                ForEach(model.folders, id: \.self) { folder in
                    folderPill(folder, tag: folder)
                }
            }
        }
    }

    private func folderPill(_ title: String, symbol: String? = nil, tag: String?) -> some View {
        let active = model.selectedFolder == tag
        return Button { onSelectFolder(tag) } label: {
            HStack(spacing: 4) {
                if let symbol {
                    Image(systemName: symbol).font(.system(size: 9.5)).foregroundColor(.yellow)
                }
                Text(title).lineLimit(1)
            }
            .font(.system(size: 11, weight: active ? .semibold : .medium))
            .foregroundColor(active ? .white : .secondary)
            .padding(.horizontal, 9)
            .frame(height: 22)
            .background(Capsule().fill(Color.white.opacity(active ? 0.18 : 0.06)))
        }
        .buttonStyle(.plain)
    }

    // MARK: Staged Input / Running / Output Banners

    private var stagedInputBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: model.stagedFiles.isEmpty ? "text.quote" : "doc.on.doc")
                .font(.system(size: 11.5))
                .foregroundColor(.blue)
            Text(model.stagedFiles.isEmpty
                 ? "Input text: \(model.stagedText)"
                 : (model.stagedFiles.count == 1 ? "Input: \(model.stagedFiles[0].lastPathComponent)" : "Input: \(model.stagedFiles.count) files"))
                .font(.system(size: 11.5, weight: .medium))
                .lineLimit(1)
            Spacer()
            Button { model.clearInput() } label: {
                Image(systemName: "xmark.circle.fill").foregroundColor(.secondary)
            }
            .buttonStyle(.plain)
            .help("Clear staged input")
        }
        .padding(.horizontal, 11)
        .frame(height: 28)
        .background(Capsule().fill(Color.blue.opacity(0.18)))
    }

    private func runningBanner(_ name: String) -> some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text("Running “\(name)”…")
                .font(.system(size: 12, weight: .medium))
                .lineLimit(1)
            Spacer()
            Button("Run Interactive") {
                onCancel()
                onRunInteractive(name)
            }
            .buttonStyle(.plain)
            .font(.system(size: 10.5, weight: .medium))
            .foregroundColor(.secondary)
            .help("Open in Shortcuts app if this shortcut waits for a dialog prompt")

            Button(action: onCancel) {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 14))
                    .foregroundColor(ShelfTheme.errorCoral)
            }
            .buttonStyle(.plain)
            .help("Cancel running shortcut")
        }
        .padding(.horizontal, 12)
        .frame(height: 32)
        .background(Capsule().fill(ShelfTheme.rowFill))
    }

    private var outputBanner: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 12))
                .foregroundColor(.green)
                .padding(.top, 2)
            Text(model.lastOutput)
                .font(.system(size: 11.5, design: .monospaced))
                .lineLimit(3)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(model.lastOutput, forType: .string)
                copiedOutput = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copiedOutput = false }
            } label: {
                Image(systemName: copiedOutput ? "checkmark" : "doc.on.doc")
                    .font(.system(size: 11.5))
                    .foregroundColor(copiedOutput ? .green : .secondary)
            }
            .buttonStyle(.plain)
            .help("Copy output")
            Button { model.lastOutput = "" } label: {
                Image(systemName: "xmark").font(.system(size: 10)).foregroundColor(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(9)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.green.opacity(0.12)))
    }

    // MARK: Shortcut Tile

    private func shortcutTile(_ s: ShortcutEntry) -> some View {
        let pinned = model.isPinned(s.name)
        let isRunning = model.runningName == s.name

        return HStack(spacing: 7) {
            Button { onRun(s.name) } label: {
                HStack(spacing: 7) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color.indigo.opacity(0.32))
                            .frame(width: 24, height: 24)
                        if isRunning {
                            ProgressView().controlSize(.mini)
                        } else {
                            Image(systemName: "play.fill")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundColor(.white)
                        }
                    }
                    Text(s.name)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(.white)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button { model.togglePinned(s.name) } label: {
                Image(systemName: pinned ? "star.fill" : "star")
                    .font(.system(size: 10.5))
                    .foregroundColor(pinned ? .yellow : .white.opacity(0.28))
                    .frame(width: 20, height: 20)
            }
            .buttonStyle(.plain)
            .help(pinned ? "Unpin shortcut" : "Pin to top")
        }
        .padding(.horizontal, 8)
        .frame(height: 36)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isRunning ? Color.indigo.opacity(0.28) : ShelfTheme.cardFill)
        )
        .contextMenu {
            Button("Run (Headless CLI)") { onRun(s.name) }
            Button("Run in Shortcuts App (Interactive)") { onRunInteractive(s.name) }
            Divider()
            Button(pinned ? "Unpin" : "Pin to Top") { model.togglePinned(s.name) }
            Button("Edit in Shortcuts") { onEdit(s.name) }
        }
    }
}
