import AppKit
import QuickLookThumbnailing
import SwiftUI

/// Lets the user drag one or many real files out of the shelf into Finder, Resolve, Slack, Mail and so on.
public struct ShelfFileDragSource: NSViewRepresentable {
    let urls: [URL]
    let onBegan: () -> Void
    let onFinished: (Bool) -> Void

    public init(urls: [URL], onBegan: @escaping () -> Void, onFinished: @escaping (Bool) -> Void) {
        self.urls = urls
        self.onBegan = onBegan
        self.onFinished = onFinished
    }

    public func makeNSView(context: Context) -> NSView {
        let v = DragView()
        updateNSView(v, context: context)
        return v
    }

    public func updateNSView(_ view: NSView, context: Context) {
        guard let v = view as? DragView else { return }
        v.urls = urls
        v.onBegan = onBegan
        v.onFinished = onFinished
    }

    private final class DragView: NSView, NSDraggingSource {
        var urls: [URL] = []
        var onBegan: () -> Void = {}
        var onFinished: (Bool) -> Void = { _ in }
        private var down: NSEvent?

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) { down = event }

        override func mouseDragged(with event: NSEvent) {
            guard let start = down, !urls.isEmpty,
                  hypot(event.locationInWindow.x - start.locationInWindow.x, event.locationInWindow.y - start.locationInWindow.y) > 3 else { return }
            down = nil
            let origin = convert(start.locationInWindow, from: nil)
            let items = urls.enumerated().map { i, url -> NSDraggingItem in
                let item = NSDraggingItem(pasteboardWriter: url as NSURL)
                let nudge = CGFloat(min(i, 6)) * 4
                item.setDraggingFrame(
                    NSRect(x: origin.x - 22 + nudge, y: origin.y - 22 + nudge, width: 44, height: 44),
                    contents: ShelfFileThumbnail.cached(url) ?? NSWorkspace.shared.icon(forFile: url.path)
                )
                return item
            }
            onBegan()
            beginDraggingSession(with: items, event: start, source: self)
        }

        func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
            context == .outsideApplication ? [.copy, .link, .move] : .copy
        }

        func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
            onFinished(operation != [])
        }
    }
}

/// A file's icon at once, then its thumbnail when ready.
public struct ShelfFileThumbnail: View {
    let url: URL
    let size: CGFloat
    @State private var image: NSImage?

    public init(path: String, size: CGFloat) {
        url = URL(fileURLWithPath: path)
        self.size = size
    }

    private static let cache: NSCache<NSString, NSImage> = { let c = NSCache<NSString, NSImage>(); c.countLimit = 200; return c }()
    static func cached(_ url: URL) -> NSImage? { cache.object(forKey: url.path as NSString) }

    public var body: some View {
        Image(nsImage: image ?? Self.cached(url) ?? NSWorkspace.shared.icon(forFile: url.path))
            .resizable()
            .aspectRatio(contentMode: .fit)
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            .task(id: url) {
                image = Self.cached(url)
                guard image == nil else { return }
                let request = QLThumbnailGenerator.Request(
                    fileAt: url, size: CGSize(width: size * 2, height: size * 2),
                    scale: NSScreen.main?.backingScaleFactor ?? 2, representationTypes: .thumbnail
                )
                guard let made = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).nsImage else { return }
                Self.cache.setObject(made, forKey: url.path as NSString)
                image = made
            }
    }
}
