import AppKit

public extension NSAlert {
    /// Shows it in front of the shelf. macOS resets the window's level at some point while the alert opens, which left questions
    /// hidden behind the shelf, so this keeps putting it back for as long as the alert is up.
    func runModal(above panel: NSWindow?) -> NSApplication.ModalResponse {
        guard let panel else { return runModal() }
        let window = self.window, level = NSWindow.Level(rawValue: panel.level.rawValue + 1)
        let keep = Timer(timeInterval: 0.03, repeats: true) { _ in
            MainActor.assumeIsolated {
                guard window.level != level, window.isVisible else { return }
                window.level = level
                window.orderFrontRegardless()
            }
        }
        RunLoop.main.add(keep, forMode: .modalPanel)
        defer { keep.invalidate() }
        return runModal()
    }
}
