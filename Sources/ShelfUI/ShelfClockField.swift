import AppKit
import SwiftUI

/// Digits that fill a clock from the right, like setting a microwave: 0, 1, 0, 5 makes 01:05.
public struct ClockEntry: Equatable {
    /// Only what was typed, such as "0105". Empty means nothing has been.
    public private(set) var digits: String
    /// 4 for 00:00, 6 for 00:00:00
    public let places: Int

    public init(_ digits: String, places: Int) {
        self.places = places
        self.digits = String(digits.filter { "0123456789".contains($0) }.suffix(places))
    }
    public var isFull: Bool { digits.count == places }
    public var shown: String { digits.isEmpty ? "" : Self.clock(digits, places: places) }

    public static func clock(_ digits: String, places: Int) -> String {
        let all = Array(String(repeating: "0", count: max(places - digits.count, 0)) + digits)
        return stride(from: 0, to: all.count, by: 2).map { String(all[$0..<min($0 + 2, all.count)]) }.joined(separator: ":")
    }

    /// Works out what was meant from the text after a key press. `fresh` when the box has just been entered, so typing starts again.
    public mutating func edit(to new: String, fresh: Bool) {
        var old = Array(shown)
        let now = Array(new)
        if now.isEmpty { digits = ""; return }
        // Typed or pasted over the whole time, even if it happens to start or end the same
        if now.count < old.count - 1 || (fresh && now.count < old.count && now != old.dropLast()) { old = []; digits = "" }
        var start = 0
        while start < old.count, start < now.count, old[start] == now[start] { start += 1 }
        var end = 0
        while end < old.count - start, end < now.count - start, old[old.count - 1 - end] == now[now.count - 1 - end] { end += 1 }
        let added = String(now[start..<(now.count - end)])
        if added.isEmpty { digits = String(digits.dropLast()); return }
        if added.count == 1 {
            guard "0123456789".contains(added) else { return }
            digits = fresh || isFull || old.count - start - end > 0 ? added : digits + added
            return
        }
        // Pasted, perhaps as 1:30
        let parts = added.trimmingCharacters(in: .whitespacesAndNewlines).split(whereSeparator: { ":.,".contains($0) }).map(String.init)
        guard !parts.isEmpty, parts.allSatisfy({ $0.allSatisfy { "0123456789".contains($0) } }) else { return }
        let joined = parts.count == 1 ? parts[0] : parts.map { $0.count < 2 ? "0" + $0 : $0 }.joined()
        if joined.count <= places { digits = joined }
    }
}

/// A box for a time, with the colon already in place.
public struct ShelfClockField: NSViewRepresentable {
    @Binding var digits: String
    let places: Int, blank: String, name: String
    /// Change this to put the cursor in the box
    let cursorMoves: Int
    /// The last digit is in, or Return or Tab was pressed. False if there's nowhere to go.
    let onNext: () -> Bool

    public init(_ name: String, digits: Binding<String>, places: Int, blank: String, cursorMoves: Int = 0, onNext: @escaping () -> Bool = { false }) {
        _digits = digits
        (self.name, self.places, self.blank, self.cursorMoves, self.onNext) = (name, places, blank, cursorMoves, onNext)
    }

    public func makeCoordinator() -> Coordinator { Coordinator(self) }

    public func makeNSView(context: Context) -> NSTextField {
        let f = NSTextField()
        f.isBordered = false
        f.drawsBackground = false
        f.focusRingType = .none
        f.alignment = .center
        f.font = .monospacedDigitSystemFont(ofSize: 13, weight: .medium)
        f.textColor = .labelColor
        f.delegate = context.coordinator
        f.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return f
    }

    public func updateNSView(_ f: NSTextField, context: Context) {
        let c = context.coordinator
        c.parent = self
        let entry = ClockEntry(digits, places: places)
        if f.stringValue != entry.shown { f.stringValue = entry.shown }
        let centred = NSMutableParagraphStyle()
        centred.alignment = .center
        f.placeholderAttributedString = NSAttributedString(string: blank, attributes: [
            .foregroundColor: NSColor.gray, .font: f.font as Any, .paragraphStyle: centred
        ])
        f.setAccessibilityLabel(name)
        f.toolTip = name
        if c.moves == nil { c.moves = cursorMoves }
        if c.moves != cursorMoves {
            c.moves = cursorMoves
            DispatchQueue.main.async { f.window?.makeFirstResponder(f) }
        }
    }

    public final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: ShelfClockField
        var moves: Int?
        private var fresh = true
        init(_ parent: ShelfClockField) { self.parent = parent }

        public func controlTextDidEndEditing(_ note: Notification) { fresh = true }

        public func controlTextDidChange(_ note: Notification) {
            guard let f = note.object as? NSTextField else { return }
            let before = ClockEntry(parent.digits, places: parent.places)
            var entry = before
            entry.edit(to: f.stringValue, fresh: fresh)
            let typed = !entry.digits.isEmpty && entry.digits.count >= (fresh ? 1 : before.digits.count)
            fresh = false
            f.stringValue = entry.shown
            f.currentEditor()?.selectedRange = NSRange(location: (entry.shown as NSString).length, length: 0)
            if entry != before { parent.digits = entry.digits }
            if entry.isFull, typed, entry != before || before.isFull { _ = parent.onNext() }
        }

        public func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
            guard command == #selector(NSResponder.insertNewline(_:)) || command == #selector(NSResponder.insertTab(_:)) else { return false }
            return parent.onNext()
        }
    }
}
