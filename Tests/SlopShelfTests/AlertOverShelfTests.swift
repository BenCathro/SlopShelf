import AppKit
import ShelfCore
import XCTest

/// Uses a real alert, on screen for a moment. A question behind the shelf looks as if the button did nothing.
final class AlertOverShelfTests: XCTestCase {
    @MainActor func testQuestionsAppearInFrontOfTheShelf() throws {
        // As the real app is: otherwise macOS leaves the level alone and this proves nothing
        NSApplication.shared.setActivationPolicy(.accessory)
        NSApp.finishLaunching()
        let shelf = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 10, height: 10), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        shelf.isReleasedWhenClosed = false
        shelf.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 2)
        shelf.orderFrontRegardless()
        defer { shelf.close() }
        let alert = NSAlert()
        alert.messageText = "Slop Shelf test"
        var layer: Int?
        let look = Timer(timeInterval: 0.4, repeats: false) { _ in
            MainActor.assumeIsolated {
                // What macOS is really showing, not what the window was asked for
                let windows = CGWindowListCopyWindowInfo([.optionIncludingWindow], CGWindowID(alert.window.windowNumber)) as? [[String: Any]]
                layer = windows?.first?[kCGWindowLayer as String] as? Int
                NSApp.abortModal()
            }
        }
        RunLoop.main.add(look, forMode: .modalPanel)
        _ = alert.runModal(above: shelf)
        NSLog("MEASURED alert layer \(layer ?? -1)")
        XCTAssertGreaterThan(try XCTUnwrap(layer), shelf.level.rawValue)
    }
}
