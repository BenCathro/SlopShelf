import Foundation

// The messages between the shelf (which draws every tool) and a tool's brain (a separate program).
// One JSON object per line over the brain's standard input and output.
// Only ever add optional fields or new kinds: older tools must keep working with newer shelves.

public enum SlopWire {
    public static let version = 1
    /// A brain sending more than this in one message is treated as faulty.
    public static let maxMessageBytes = 8 * 1024 * 1024
}

/// One thing for the shelf to draw. Fields a kind doesn't use are left out of the JSON.
public struct SlopNode: Codable, Equatable, Identifiable, Sendable {
    public var kind: String
    /// Unique in the tree. Filled in from the node's position, or from its `key`.
    public var id = ""
    public var key: String?
    public var text: String?
    public var detail: String?
    public var symbol: String?
    public var tint: String?
    public var style: String?
    public var value: Double?
    public var min: Double?
    public var max: Double?
    public var step: Double?
    public var on: Bool?
    public var disabled: Bool?
    public var size: Double?
    public var spacing: Double?
    public var align: String?
    public var url: String?
    public var files: [String]?
    /// Start and end of a countdown or stopwatch, in seconds since 1970. The shelf animates it without messages.
    public var from: Double?
    public var until: Double?
    /// True when the brain wants to hear about clicks or changes.
    public var live: Bool?
    public var help: String?
    public var width: Double?
    /// Longest a text may run before it is shortened with "…".
    public var lines: Int?
    public var bold: Bool?
    public var mono: Bool?
    /// Take up all the free width, lined up by `align`.
    public var fill: Bool?
    /// Where shortened text loses its letters: "middle", or the end when missing.
    public var cut: String?
    /// Columns for a list that lines up its options.
    public var cells: [String]?
    /// Set when the item can be removed: what the button that appears on hovering is called.
    public var remove: String?
    /// The button that Return presses.
    public var main: Bool?
    /// For a text box: how many digits of a clock it holds, 4 for 00:00 or 6 for 00:00:00.
    public var clock: Int?
    /// Offers to report an error.
    public var report: Bool?
    /// What a drop area says while files are held over it.
    public var release: String?
    /// Letter for a menu bar item's keyboard shortcut.
    public var shortcut: String?
    public var children: [SlopNode]?
    public var menu: [SlopNode]?

    public init(_ kind: String) { self.kind = kind }

    /// Gives every node a stable id: its key when it has one, otherwise its position.
    public mutating func assignIDs(path: String = "r") {
        id = path
        func number(_ list: inout [SlopNode], _ prefix: String) {
            for i in list.indices { list[i].assignIDs(path: "\(path)\(prefix)\(list[i].key.map { "#" + $0 } ?? String(i))") }
        }
        if children != nil { number(&children!, "/") }
        if menu != nil { number(&menu!, "~") }
    }
}

public struct SlopBadge: Codable, Equatable, Sendable {
    public var kind: String
    public var text: String?
    public var value: Double?
    public init(kind: String, text: String? = nil, value: Double? = nil) {
        self.kind = kind; self.text = text; self.value = value
    }
}

/// Updates waiting for something the tool uses. The shelf shows the notice, dot and Settings row.
public struct SlopUpdate: Codable, Equatable, Sendable {
    public struct Item: Codable, Equatable, Sendable {
        public var name: String, current: String, latest: String, page: String?
        public init(name: String, current: String, latest: String, page: String? = nil) {
            self.name = name; self.current = current; self.latest = latest; self.page = page
        }
    }
    public var items: [Item]
    public var installing = false
    public var status = ""
    public var failed = false
    public init(items: [Item]) { self.items = items }
}

/// Shelf → brain.
public struct SlopToBrain: Codable, Sendable {
    public var type: String              // hello, event, opened, closed, drop, reply, ping, clicked, checkUpdate, installUpdate, request, permissions
    public var version: Int?
    public var folder: String?           // hello: where the tool keeps its own data
    public var rev: Int?                 // event: the screen the user was looking at
    public var id: String?
    public var name: String?             // event: tap, change, dragged, drop
    public var text: String?
    public var value: Double?
    public var on: Bool?
    public var files: [String]?
    public var seq: Int?                 // ping / reply
    public var tokens: [String]?         // any: lifts blocks on things the user has allowed or given
    public var allowed: [String]?        // hello, permissions, reply: what the user has allowed. Missing for built-in tools, which aren't blocked
    public init(_ type: String) { self.type = type }
}

/// Brain → shelf.
public struct SlopToShelf: Codable, Sendable {
    public var type: String              // screen, badge, notify, log, busy, hold, ask, act, pong
    public var rev: Int?
    public var main: SlopNode?
    public var settings: SlopNode?
    public var accepts: [String]?        // screen: files, text, urls
    public var links: [String]?          // screen: websites whose links always belong to this tool
    public var menuBar: [SlopNode]?      // screen: extra items in Slop Shelf's menu bar menu
    public var title: String?            // screen: short text beside the menu bar icon
    public var askToQuit: Bool?          // screen: quitting now would lose work
    public var stay: Bool?               // screen: don't close just because the pointer moved away
    public var update: SlopUpdate?       // screen
    public var badge: SlopBadge?
    public var text: String?
    public var detail: String?
    public var on: Bool?
    public var files: [String]?
    public var seq: Int?
    public var name: String?             // ask: files, file, folder, app, confirm, permission, closeDraft. act: open, reveal, share, copy, close, show, settings, feedback, alert, toolsChanged, testDraft
    public var prompt: String?           // ask: the button in a file window
    public init(_ type: String) { self.type = type }
}
