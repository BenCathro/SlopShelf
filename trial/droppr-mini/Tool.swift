import Foundation

@main
final class DropprMini: SlopTool {
    @Saved("files") var files: [String] = []
    @Saved("keep") var keep = false

    var accepts: Set<SlopInput> { [.files] }

    var body: [UI] {
        if files.isEmpty {
            DropArea("Drop files or folders here", detail: "Drag them back out anywhere, or AirDrop in one click. Originals are never moved.") {
                Button("Add Files…", symbol: "plus") { self.browse() }
            }
        } else {
            Row {
                Button(files.count == 1 ? "Drag 1 item" : "Drag All (\(files.count))", symbol: "hand.draw.fill") {}
                    .tint(.blue).dragsOut(files) { self.draggedOut(self.files) }
                Button("Share", symbol: "square.and.arrow.up") { self.share(self.files) }
                Spacer()
                IconButton(keep ? "pin.fill" : "pin", keep ? "Keeping items after dragging" : "Items clear after dragging") { self.keep.toggle() }
                IconButton("plus", "Add more files") { self.browse() }
                IconButton("trash", "Clear all (originals untouched)") { self.files = [] }
            }
            Grid {
                ForEach(files, key: { $0 }) { file in
                    Tile {
                        FileIcon(file)
                        Text((file as NSString).lastPathComponent).style(.caption)
                    }
                    .help(file)
                    .dragsOut([file]) { self.draggedOut([file]) }
                    .menu {
                        Button("Reveal in Finder") { self.reveal([file]) }
                        Button("Open") { self.open(file) }
                        Button("Share…") { self.share([file]) }
                        Button("Copy File Path") { self.copy(file) }
                        Divider()
                        Button("Remove") { self.files.removeAll { $0 == file } }
                    }
                }
            }
            Text(keep ? "Items stay after dragging" : "Items clear after dragging").style(.caption)
        }
    }

    func opened() { files.removeAll { !FileManager.default.fileExists(atPath: $0) } }
    func dropped(files new: [String]) { files += new.filter { !files.contains($0) } }

    private func browse() { Task { self.dropped(files: await self.chooseFiles()) } }
    private func draggedOut(_ gone: [String]) { if !keep { files.removeAll(where: gone.contains) } }
}
