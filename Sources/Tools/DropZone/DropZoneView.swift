import AppKit
import ShelfCore
import ShelfUI
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Native AppKit Multi-File Drag Source -----------------------------------

/// Real AppKit `NSDraggingSource` supporting dragging 1 OR MANY files simultaneously out of the shelf
/// into Finder, DaVinci Resolve, Slack, Mail, or browser upload inputs.
private final class MultiFileDragNSView: NSView, NSDraggingSource {
    var urls: [URL] = []
    var dragPreviewImage: NSImage?
    var onDragBegan: () -> Void = {}
    var onDragFinished: (Bool) -> Void = { _ in }

    private var mouseDownEvent: NSEvent?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        mouseDownEvent = event
    }

    override func mouseDragged(with event: NSEvent) {
        guard let down = mouseDownEvent, !urls.isEmpty else { return }
        let dist = hypot(event.locationInWindow.x - down.locationInWindow.x,
                         event.locationInWindow.y - down.locationInWindow.y)
        guard dist > 3 else { return }
        mouseDownEvent = nil

        let items: [NSDraggingItem] = urls.enumerated().map { idx, url in
            let item = NSDraggingItem(pasteboardWriter: url as NSURL)
            let icon = (idx == 0 ? dragPreviewImage : nil) ?? NSWorkspace.shared.icon(forFile: url.path)
            let frame = NSRect(x: CGFloat(idx) * 4, y: CGFloat(idx) * 4, width: 44, height: 44)
            item.setDraggingFrame(frame, contents: icon)
            return item
        }

        onDragBegan()
        beginDraggingSession(with: items, event: down, source: self)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? [.copy, .link, .move] : .copy
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        onDragFinished(operation != [])
    }
}

private struct MultiFileDragOverlay: NSViewRepresentable {
    let urls: [URL]
    let preview: NSImage?
    let onDragBegan: () -> Void
    let onDragFinished: (Bool) -> Void

    func makeNSView(context: Context) -> MultiFileDragNSView {
        let v = MultiFileDragNSView()
        v.urls = urls
        v.dragPreviewImage = preview
        v.onDragBegan = onDragBegan
        v.onDragFinished = onDragFinished
        return v
    }

    func updateNSView(_ v: MultiFileDragNSView, context: Context) {
        v.urls = urls
        v.dragPreviewImage = preview
        v.onDragBegan = onDragBegan
        v.onDragFinished = onDragFinished
    }
}

// MARK: - Native Share / AirDrop Picker Controller -------------------------------

@MainActor
private final class SharePickerController: NSObject, ObservableObject, NSSharingServicePickerDelegate {
    let anchor = NSView()
    var onHoldChange: (Bool) -> Void = { _ in }

    func share(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        onHoldChange(true)
        let picker = NSSharingServicePicker(items: urls)
        picker.delegate = self
        picker.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .minY)
    }

    nonisolated func sharingServicePicker(_ sharingServicePicker: NSSharingServicePicker, didChoose service: NSSharingService?) {
        Task { @MainActor in
            self.onHoldChange(false)
        }
    }
}

private struct ShareAnchor: NSViewRepresentable {
    let view: NSView
    func makeNSView(context: Context) -> NSView { view }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

// MARK: - DropZone SwiftUI View --------------------------------------------------

struct DropZoneView: View {
    @ObservedObject var model: DropZoneModel
    var onBrowse: () -> Void
    var onRemove: (Set<String>) -> Void
    var onClearAll: () -> Void
    var onDropURLs: ([URL]) -> Void
    var onDragCompleted: (Set<String>) -> Void
    var onHoldChange: (Bool) -> Void

    @StateObject private var sharePicker = SharePickerController()
    @State private var copiedNote = false

    private let columns = [GridItem(.adaptive(minimum: 94, maximum: 106), spacing: 8)]

    var body: some View {
        VStack(spacing: 10) {
            if model.items.isEmpty {
                emptyDropTarget
            } else {
                toolbar
                stagedGrid
                footerHint
            }
        }
        .padding(ShelfTheme.bodyInsets)
        .frame(width: ShelfSizeClass.standard.width)
        .background(ShareAnchor(view: sharePicker.anchor))
        .onAppear {
            sharePicker.onHoldChange = onHoldChange
        }
        .onDrop(of: [.fileURL], isTargeted: $model.isDropTargeted) { providers in
            handleProviders(providers)
        }
    }

    // MARK: Empty State

    private var emptyDropTarget: some View {
        VStack(spacing: 8) {
            DropprIconView(size: 28)
            Text(model.isDropTargeted ? "Release to park files" : "Drop files or folders here")
                .font(.system(size: 13, weight: .semibold))
            Text("Drag them back out anywhere, or AirDrop in one click. Originals are never moved or deleted.")
                .font(.system(size: 11))
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            ShelfCapsuleButton("Add Files…", symbol: "plus", action: onBrowse)
                .padding(.top, 2)
        }
        .padding(.vertical, 16)
        .padding(.horizontal, 18)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: ShelfTheme.cardRadius, style: .continuous)
                .fill(model.isDropTargeted ? Color.blue.opacity(0.16) : ShelfTheme.cardFill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: ShelfTheme.cardRadius, style: .continuous)
                .strokeBorder(
                    model.isDropTargeted ? Color.blue.opacity(0.8) : Color.white.opacity(0.14),
                    style: StrokeStyle(lineWidth: 1.2, dash: [5, 4])
                )
        )
    }

    // MARK: Staged Items Toolbar (with Native Drag-All + AirDrop/Share)

    private var toolbar: some View {
        let allURLs = model.items.map(\.url)
        let allIDs = Set(model.items.map(\.id))

        return HStack(spacing: 6) {
            // Native multi-file "Drag All" handle!
            HStack(spacing: 5) {
                Image(systemName: "hand.draw.fill")
                    .font(.system(size: 11, weight: .semibold))
                Text(model.items.count == 1 ? "Drag 1 item" : "Drag All (\(model.items.count))")
                    .font(.system(size: 11.5, weight: .semibold))
            }
            .foregroundColor(.white)
            .padding(.horizontal, 11)
            .frame(height: 26)
            .shelfGlass(Capsule(), tint: .blue)
            .overlay(
                MultiFileDragOverlay(
                    urls: allURLs,
                    preview: model.items.first?.thumbnail,
                    onDragBegan: { onHoldChange(true) },
                    onDragFinished: { succeeded in
                        onHoldChange(false)
                        if succeeded { onDragCompleted(allIDs) }
                    }
                )
            )
            .help("Drag all staged items out to Finder, Resolve, Slack, or any app")

            ShelfCapsuleButton("Share", symbol: "square.and.arrow.up") {
                sharePicker.share(allURLs)
            }
            .help("AirDrop or Share all staged files")

            Spacer(minLength: 4)

            iconBtn(
                model.keepAfterDrag ? "pin.fill" : "pin",
                help: model.keepAfterDrag ? "Keeping items after drag (click to auto-clear)" : "Auto-clears after drag (click to keep)",
                active: model.keepAfterDrag
            ) {
                model.keepAfterDrag.toggle()
            }

            iconBtn("plus", help: "Add more files…", active: false, action: onBrowse)
            iconBtn("trash", help: "Clear Drop Zone (originals untouched)", active: false, action: onClearAll)
        }
    }

    // MARK: Staged File Grid

    private var stagedGrid: some View {
        LazyVGrid(columns: columns, spacing: 8) {
            ForEach(model.items) { item in
                StagedFileTile(
                    item: item,
                    onRemove: { onRemove([item.id]) },
                    onShare: { sharePicker.share([item.url]) },
                    onCopyPath: {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(item.url.path, forType: .string)
                        withAnimation { copiedNote = true }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                            withAnimation { copiedNote = false }
                        }
                    },
                    onDragBegan: { onHoldChange(true) },
                    onDragFinished: { succeeded in
                        onHoldChange(false)
                        if succeeded { onDragCompleted([item.id]) }
                    }
                )
            }
        }
        .padding(8)
        .background(
            RoundedRectangle(cornerRadius: ShelfTheme.cardRadius, style: .continuous)
                .fill(model.isDropTargeted ? Color.blue.opacity(0.14) : ShelfTheme.cardFill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: ShelfTheme.cardRadius, style: .continuous)
                .stroke(model.isDropTargeted ? Color.blue.opacity(0.7) : Color.clear, lineWidth: 1.2)
        )
    }

    private var footerHint: some View {
        HStack {
            Text(copiedNote ? "Copied path to clipboard" : (model.totalSizeFormatted.isEmpty ? "Drag any card out or drop more files" : "\(model.items.count) items · \(model.totalSizeFormatted)"))
                .font(.system(size: 11))
                .foregroundColor(copiedNote ? .green : .secondary)
            Spacer()
            Text(model.keepAfterDrag ? "Keep mode on" : "Clears after drag")
                .font(.system(size: 10.5))
                .foregroundColor(.secondary)
        }
        .padding(.horizontal, 2)
    }

    private func iconBtn(_ symbol: String, help: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundColor(active ? .blue : .secondary)
                .frame(width: 26, height: 26)
                .shelfGlass(Circle())
                .contentShape(Circle())
        }
        .buttonStyle(ShelfPressStyle())
        .help(help)
        .accessibilityLabel(help)
    }

    private func handleProviders(_ providers: [NSItemProvider]) -> Bool {
        var matched = false
        for p in providers where p.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            matched = true
            p.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { data, _ in
                let url: URL?
                if let d = data as? Data {
                    url = URL(dataRepresentation: d, relativeTo: nil)
                } else if let u = data as? URL {
                    url = u
                } else if let s = data as? String {
                    url = URL(string: s)
                } else {
                    url = nil
                }
                guard let url else { return }
                Task { @MainActor in onDropURLs([url]) }
            }
        }
        return matched
    }
}

// MARK: - DropZone Tool-Specific Settings ----------------------------------------

struct DropZoneSettingsSection: View {
    @ObservedObject var model: DropZoneModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ShelfSettingsRow("Keep items after dragging out") {
                Toggle("", isOn: $model.keepAfterDrag)
                    .toggleStyle(ShelfSwitchStyle())
                    .labelsHidden()
            }
            if !model.items.isEmpty {
                ShelfSettingsRow("Clear \(model.items.count) staged item\(model.items.count == 1 ? "" : "s")") {
                    ShelfSymbolButton(symbol: "trash", tooltip: "Clear staged items") {
                        model.clearAll()
                    }
                }
            }
        }
    }
}

// MARK: - Single File Tile -------------------------------------------------------

private struct StagedFileTile: View {
    @ObservedObject var item: StagedFile
    var onRemove: () -> Void
    var onShare: () -> Void
    var onCopyPath: () -> Void
    var onDragBegan: () -> Void
    var onDragFinished: (Bool) -> Void

    @State private var hovering = false

    var body: some View {
        VStack(spacing: 4) {
            ZStack {
                Image(nsImage: item.thumbnail)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 44, height: 44)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
            .frame(height: 46)

            Text(item.name)
                .font(.system(size: 11, weight: .medium))
                .lineLimit(1)
                .truncationMode(.middle)
                .help(item.url.path)

            Text(item.formattedSize)
                .font(.system(size: 9.5))
                .foregroundColor(.secondary)
                .monospacedDigit()
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.white.opacity(hovering ? 0.13 : 0.06))
        )
        // Native AppKit drag-out over the main tile body
        .overlay(
            MultiFileDragOverlay(
                urls: [item.url],
                preview: item.thumbnail,
                onDragBegan: onDragBegan,
                onDragFinished: onDragFinished
            )
        )
        // Quick dismiss button stays clickable above drag overlay
        .overlay(alignment: .topTrailing) {
            if hovering {
                Button(action: onRemove) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 13))
                        .foregroundColor(.white.opacity(0.85))
                        .background(Circle().fill(Color.black.opacity(0.6)))
                }
                .buttonStyle(.plain)
                .padding(3)
                .help("Remove from Drop Zone (file stays on disk)")
            }
        }
        .onHover { hovering = $0 }
        .contextMenu {
            Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
            Button("Open") { NSWorkspace.shared.open(item.url) }
            Button("Share / AirDrop…", action: onShare)
            Button("Copy File Path", action: onCopyPath)
            Divider()
            Button("Remove from Drop Zone", role: .destructive, action: onRemove)
        }
    }
}
