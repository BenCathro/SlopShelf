import Foundation
#if canImport(SlopWire)
import SlopWire
#endif

// What a tool can put on screen. The shelf draws these in its own style.

public struct UI {
    public var node: SlopNode
    var handlers: [(SlopToBrain) -> Void] = []
    var children: [UI] = []
    var menuItems: [UI] = []

    init(_ kind: String, _ set: (inout SlopNode) -> Void = { _ in }) {
        node = SlopNode(kind)
        set(&node)
    }

    func with(_ set: (inout SlopNode) -> Void) -> UI { var c = self; set(&c.node); return c }
    func handling(_ h: @escaping (SlopToBrain) -> Void) -> UI {
        var c = self; c.node.live = true; c.handlers.append(h); return c
    }

    // MARK: Modifiers

    /// Identifies an item in a changing list, so the shelf can follow it as it moves.
    public func key(_ k: String) -> UI { with { $0.key = k } }
    public func tint(_ colour: Tint?) -> UI { with { $0.tint = colour?.rawValue } }
    public func disabled(_ d: Bool = true) -> UI { with { $0.disabled = d ? true : nil } }
    public func help(_ t: String) -> UI { with { $0.help = t } }
    public func size(_ s: Double) -> UI { with { $0.size = s } }
    public func style(_ s: TextStyle) -> UI { with { $0.style = s.rawValue } }
    public func width(_ w: Double) -> UI { with { $0.width = w } }
    /// Shortens long text with "…" after this many lines.
    public func lines(_ n: Int) -> UI { with { $0.lines = n } }
    /// Makes a tile, card, row or picture clickable.
    public func onTap(_ action: @escaping () -> Void) -> UI { handling { if $0.name == "tap" { action() } } }
    /// Right-click menu.
    public func menu(@UIBuilder _ items: () -> [UI]) -> UI { var c = self; c.menuItems = items(); return c }
    /// Lets the user drag these files out of the shelf. `done` runs when another app has accepted them.
    public func dragsOut(_ files: [String], done: @escaping () -> Void = {}) -> UI {
        with { $0.files = files }.handling { if $0.name == "dragged" { done() } }
    }

    public enum Tint: String { case blue, red, green, orange, purple, pink, teal, indigo, yellow, white, grey }
    public enum TextStyle: String { case title, body, caption, number, mono }

    /// Flattens to plain nodes and collects what to run for each id.
    func resolve(path: String, into table: inout [String: [(SlopToBrain) -> Void]]) -> SlopNode {
        var n = node
        n.id = path
        if !handlers.isEmpty { table[path] = handlers }
        func list(_ items: [UI], _ prefix: String) -> [SlopNode]? {
            items.isEmpty ? nil : items.enumerated().map { i, c in
                c.resolve(path: "\(path)\(prefix)\(c.node.key.map { "#" + $0 } ?? String(i))", into: &table)
            }
        }
        n.children = list(children, "/")
        n.menu = list(menuItems, "~")
        return n
    }
}

@resultBuilder public enum UIBuilder {
    public static func buildExpression(_ e: UI) -> [UI] { [e] }
    public static func buildExpression(_ e: [UI]) -> [UI] { e }
    public static func buildBlock(_ c: [UI]...) -> [UI] { c.flatMap { $0 } }
    public static func buildOptional(_ c: [UI]?) -> [UI] { c ?? [] }
    public static func buildEither(first c: [UI]) -> [UI] { c }
    public static func buildEither(second c: [UI]) -> [UI] { c }
    public static func buildArray(_ c: [[UI]]) -> [UI] { c.flatMap { $0 } }
}

// MARK: - Layout

private func box(_ kind: String, _ spacing: Double?, _ align: String?, _ kids: [UI]) -> UI {
    var u = UI(kind) { $0.spacing = spacing; $0.align = align }
    u.children = kids
    return u
}

public enum SideAlign: String { case leading, centre, trailing }

public func Column(spacing: Double? = nil, align: SideAlign = .centre, @UIBuilder _ c: () -> [UI]) -> UI { box("column", spacing, align.rawValue, c()) }
public func Row(spacing: Double? = nil, @UIBuilder _ c: () -> [UI]) -> UI { box("row", spacing, nil, c()) }
/// A rounded panel behind its contents.
public func Card(spacing: Double? = nil, align: SideAlign = .leading, @UIBuilder _ c: () -> [UI]) -> UI { box("card", spacing, align.rawValue, c()) }
/// Tiles that wrap to fill the width. `minWidth` is the smallest tile.
public func Grid(minWidth: Double = 94, spacing: Double = 8, @UIBuilder _ c: () -> [UI]) -> UI {
    box("grid", spacing, nil, c()).with { $0.min = minWidth }
}
public func Tile(spacing: Double = 4, @UIBuilder _ c: () -> [UI]) -> UI { box("tile", spacing, nil, c()) }
/// Scrolls when its contents are taller than `height`.
public func ScrollList(height: Double, spacing: Double = 5, @UIBuilder _ c: () -> [UI]) -> UI {
    box("scroll", spacing, nil, c()).with { $0.size = height }
}
public func Strip(spacing: Double = 6, @UIBuilder _ c: () -> [UI]) -> UI { box("strip", spacing, nil, c()) }
public func ForEach<T>(_ items: some Sequence<T>, key: (T) -> String, @UIBuilder _ c: (T) -> [UI]) -> [UI] {
    items.flatMap { item in
        c(item).enumerated().map { i, u in u.key(i == 0 ? key(item) : "\(key(item)).\(i)") }
    }
}
public func Spacer() -> UI { UI("spacer") }
public func Divider() -> UI { UI("divider") }

// MARK: - Showing things

public func Text(_ t: String) -> UI { UI("text") { $0.text = t } }
public func Symbol(_ name: String) -> UI { UI("symbol") { $0.symbol = name } }
public func Banner(_ t: String, tone: BannerTone = .info, onDismiss: (() -> Void)? = nil) -> UI {
    let u = UI("banner") { $0.text = t; $0.style = tone.rawValue }
    return onDismiss.map { f in u.handling { _ in f() } } ?? u
}
public enum BannerTone: String { case info, success, warning, error }
/// `nil` shows a spinner instead of a bar.
public func Progress(_ fraction: Double?) -> UI { UI("progress") { $0.value = fraction } }
/// A round dial, from 0 to 1, with text in the middle.
public func Dial(_ fraction: Double, _ text: String) -> UI { UI("dial") { $0.value = fraction; $0.text = text } }
/// A dial that counts down smoothly by itself.
public func CountdownDial(from: Date, until: Date) -> UI {
    UI("dial") { $0.from = from.timeIntervalSince1970; $0.until = until.timeIntervalSince1970 }
}
public func Countdown(until: Date) -> UI { UI("clock") { $0.until = until.timeIntervalSince1970 } }
public func Stopwatch(from: Date) -> UI { UI("clock") { $0.from = from.timeIntervalSince1970 } }
/// A picture from the web (https) or a file.
public func Picture(_ source: String) -> UI { UI("picture") { $0.url = source } }
/// The thumbnail or icon for a file.
public func FileIcon(_ path: String) -> UI { UI("fileicon") { $0.url = path } }

// MARK: - Controls

public func Button(_ title: String, symbol: String? = nil, _ action: @escaping () -> Void) -> UI {
    UI("button") { $0.text = title; $0.symbol = symbol }.handling { if $0.name == "tap" { action() } }
}
/// `name` is read out by VoiceOver and shown when hovering.
public func IconButton(_ symbol: String, _ name: String, _ action: @escaping () -> Void) -> UI {
    UI("iconbutton") { $0.symbol = symbol; $0.text = name }.handling { if $0.name == "tap" { action() } }
}
public func TextBox(_ prompt: String, _ text: String, onSubmit: (() -> Void)? = nil, onChange: @escaping (String) -> Void) -> UI {
    UI("textbox") { $0.detail = prompt; $0.text = text }.handling {
        if $0.name == "change" { onChange($0.text ?? "") }
        if $0.name == "submit" { onSubmit?() }
    }
}
public func Toggle(_ title: String, _ on: Bool, onChange: @escaping (Bool) -> Void) -> UI {
    UI("toggle") { $0.text = title; $0.on = on }.handling { onChange($0.on ?? false) }
}
public func Slider(_ value: Double, in range: ClosedRange<Double>, step: Double? = nil, onChange: @escaping (Double) -> Void) -> UI {
    UI("slider") { $0.value = value; $0.min = range.lowerBound; $0.max = range.upperBound; $0.step = step }
        .handling { if let v = $0.value { onChange(v) } }
}
/// A drop-down list.
public func Choice(_ name: String, _ options: [String], selected: String, onChange: @escaping (String) -> Void) -> UI {
    var u = UI("choice") { $0.text = selected; $0.detail = name }
    u.children = options.map { o in Button(o) { onChange(o) }.with { $0.on = o == selected } }
    return u
}
/// A row of small options, for switching between a few views.
public func Pills(_ options: [String], selected: String, onChange: @escaping (String) -> Void) -> UI {
    var u = UI("pills")
    u.children = options.map { o in Button(o) { onChange(o) }.with { $0.on = o == selected } }
    return u
}
/// A position bar for sound or video. While `playing` it moves by itself, so only send changes such as a new track.
public func PlaybackBar(position: Double, at: Date, duration: Double, playing: Bool, onSeek: @escaping (Double) -> Void) -> UI {
    UI("playbar") { $0.value = position; $0.max = duration; $0.from = at.timeIntervalSince1970; $0.on = playing }
        .handling { if let v = $0.value { onSeek(v) } }
}
/// Little moving bars that show sound is playing.
public func Equaliser(playing: Bool) -> UI { UI("equaliser") { $0.on = playing } }
/// An area that highlights when files are dragged over it.
public func DropArea(_ title: String, detail: String = "", symbol: String = "tray.and.arrow.down", @UIBuilder _ c: () -> [UI] = { [] }) -> UI {
    box("droparea", nil, nil, c()).with { $0.text = title; $0.detail = detail; $0.symbol = symbol }
}
/// A labelled row for the Settings screen.
public func SettingRow(_ title: String, detail: String? = nil, @UIBuilder _ c: () -> [UI]) -> UI {
    box("setting", nil, nil, c()).with { $0.text = title; $0.detail = detail }
}
