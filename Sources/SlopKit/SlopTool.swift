import Foundation
#if canImport(SlopWire)
@_exported import SlopWire
#endif

/// A tool's brain. Write one `@main final class` that adopts this, and describe the screen in `body`.
/// Mark values with `@Live` to redraw when they change, or `@Saved("name")` to also remember them.
@MainActor
public protocol SlopTool: AnyObject {
    init()
    @UIBuilder var body: [UI] { get }
    /// Shown in Slop Shelf's Settings when this tool is selected.
    @UIBuilder var settings: [UI] { get }
    /// What can be dropped on the shelf for this tool.
    var accepts: Set<SlopInput> { get }
    /// Websites whose links always belong to this tool, such as "music.youtube.com".
    var links: [String] { get }
    /// Extra buttons for Slop Shelf's menu bar menu.
    @UIBuilder var menuBar: [UI] { get }
    /// Short text beside the menu bar icon, such as "42%".
    var menuBarTitle: String? { get }
    /// True while quitting would lose work, so the shelf asks first.
    var askBeforeQuitting: Bool { get }

    /// True while the shelf shouldn't close just because the pointer moved away, such as when something is half filled in.
    var staysOpen: Bool { get }
    /// Updates waiting for something this tool uses.
    var update: SlopUpdate? { get }

    func started()
    func opened()
    func closed()
    func dropped(files: [String])
    func dropped(text: String)
    /// The user clicked this tool's notification. Any files it was set to reveal have been shown.
    func badgeClicked()
    /// Look for updates quietly, then set `update`.
    func checkForUpdate()
    func installUpdate()
    /// For built-in tools: something asked for elsewhere in the shelf.
    func requested(_ what: String)
    /// The user is quitting or switching the tool off: stop work and tidy up.
    func stopping()
}

public enum SlopInput: String { case files, text, urls }

/// Things a tool can't use until the user allows them for that tool. List the ones you need in tool.json.
public enum SlopPermission: String, Sendable { case microphone, screenRecording, automation, filesAndFolders }

@MainActor
public extension SlopTool {
    var settings: [UI] { [] }
    var accepts: Set<SlopInput> { [] }
    var links: [String] { [] }
    var menuBar: [UI] { [] }
    var menuBarTitle: String? { nil }
    var askBeforeQuitting: Bool { false }
    var staysOpen: Bool { false }
    var update: SlopUpdate? { nil }
    func badgeClicked() {}
    func checkForUpdate() {}
    func installUpdate() {}
    func requested(_ what: String) {}
    func started() {}
    func opened() {}
    func closed() {}
    func dropped(files: [String]) {}
    func dropped(text: String) {}
    func stopping() {}

    /// Redraws soon. `@Live` and `@Saved` values do this for you.
    func redraw() { SlopRuntime.shared.setNeedsRender() }

    // MARK: Things the shelf can do

    var badge: SlopBadge? {
        get { SlopRuntime.shared.badge }
        set { SlopRuntime.shared.badge = newValue }
    }
    /// While true the shelf keeps this brain running after it closes. Otherwise it is stopped when idle to save memory.
    var busy: Bool {
        get { SlopRuntime.shared.busy }
        set { SlopRuntime.shared.busy = newValue }
    }
    func notify(_ message: String, failed: Bool = false) {
        notify(message, badge: SlopBadge(kind: failed ? "failed" : "done"))
    }
    /// Shown only while the shelf is closed. Clicking it shows `reveal` in Finder, or opens this tool if there is nothing to reveal.
    func notify(_ message: String, badge: SlopBadge, reveal: [String] = []) {
        send("notify") { $0.text = message; $0.badge = badge; $0.files = reveal.isEmpty ? nil : reveal }
    }
    /// While true the shelf can't close by itself. Let go as soon as you can.
    func holdOpen(_ held: Bool) { send("hold") { $0.on = held } }
    /// Opens the shelf at this tool, or at its settings.
    func showTool() { act("show") }
    func showSettings() { act("settings") }
    /// Opens Slop Shelf's report form with these details filled in.
    func feedback(_ title: String, _ detail: String) {
        send("act") { $0.name = "feedback"; $0.text = title; $0.detail = detail }
    }
    func alert(_ title: String, _ detail: String) {
        send("act") { $0.name = "alert"; $0.text = title; $0.detail = detail }
    }
    func log(_ message: String) { send("log") { $0.text = message } }
    func open(_ pathOrLink: String) { act("open", text: pathOrLink) }
    func reveal(_ files: [String]) { act("reveal", files: files) }
    /// AirDrop, Messages, Mail and so on.
    func share(_ files: [String]) { act("share", files: files) }
    func copy(_ text: String) { act("copy", text: text) }
    func closeShelf() { act("close") }
    /// For Sloppr: look for installed tools again, then open one.
    func toolsChanged(open id: String?) { act("toolsChanged", text: id) }
    /// Writes `@Saved` values to disk now, for something that must be on record before the next step starts.
    func saveNow() { SlopRuntime.shared.flushSaved() }
    /// For Sloppr: gives a draft its own dot beside Sloppr and opens it, or takes it away.
    func testDraft(_ id: String, _ on: Bool) { send("act") { $0.name = "testDraft"; $0.text = id; $0.on = on } }
    /// For Sloppr: returns once the draft has been told to stop, so its files can be moved.
    func closeDraft(_ id: String) async { _ = await SlopRuntime.shared.ask("closeDraft") { $0.text = id } }

    func chooseFiles() async -> [String] { await SlopRuntime.shared.ask("files").files ?? [] }
    func chooseFolder() async -> String? { await choose("folder").first }
    /// `kind` is "files", "file", "folder" or "app". `button` and `message` label the window, which starts in `startIn`.
    func choose(_ kind: String, button: String? = nil, message: String? = nil, startIn: String? = nil) async -> [String] {
        await SlopRuntime.shared.ask(kind) { $0.prompt = button; $0.detail = message; $0.text = startIn }.files ?? []
    }
    func confirm(_ title: String, _ detail: String, button: String) async -> Bool {
        await SlopRuntime.shared.ask("confirm") { $0.text = title; $0.detail = detail; $0.files = [button] }.on ?? false
    }

    /// Asks the user the first time. Call it from the button that needs it, just before using it, and carry on without if it's false.
    /// macOS may then ask as well, the first time any tool uses it.
    func allow(_ permission: SlopPermission) async -> Bool {
        if isAllowed(permission) { return true }
        return await SlopRuntime.shared.ask("permission") { $0.text = permission.rawValue }.on ?? false
    }
    func isAllowed(_ permission: SlopPermission) -> Bool { SlopRuntime.shared.allowed?.contains(permission.rawValue) ?? true }

    /// Folder for this tool's own files.
    var folder: URL { SlopRuntime.shared.folder }

    private func act(_ name: String, text: String? = nil, files: [String]? = nil) {
        send("act") { $0.name = name; $0.text = text; $0.files = files }
    }
    private func send(_ type: String, _ set: (inout SlopToShelf) -> Void) {
        var m = SlopToShelf(type)
        set(&m)
        SlopRuntime.shared.send(m)
    }

    static func main() {
        SlopRuntime.shared.start(self)
        RunLoop.main.run()
    }
    /// For brains built into Slop Shelf, which run the app's own event loop afterwards.
    static func startBrain() { SlopRuntime.shared.start(self) }
}

// MARK: - Remembered and redrawn values

@MainActor @propertyWrapper
public struct Live<Value> {
    private var stored: Value
    public init(wrappedValue: Value) { stored = wrappedValue }
    @available(*, unavailable, message: "Use @Live inside a SlopTool")
    public var wrappedValue: Value { get { fatalError() } set { fatalError() } }
    public static subscript<T: SlopTool>(
        _enclosingInstance tool: T, wrapped _: ReferenceWritableKeyPath<T, Value>, storage key: ReferenceWritableKeyPath<T, Live>
    ) -> Value {
        get { tool[keyPath: key].stored }
        set { tool[keyPath: key].stored = newValue; tool.redraw() }
    }
}

@MainActor @propertyWrapper
public struct Saved<Value: Codable> {
    private let name: String
    private var stored: Value
    public init(wrappedValue: Value, _ name: String) {
        self.name = name
        stored = SlopRuntime.shared.saved(name) ?? wrappedValue
    }
    @available(*, unavailable, message: "Use @Saved inside a SlopTool")
    public var wrappedValue: Value { get { fatalError() } set { fatalError() } }
    public static subscript<T: SlopTool>(
        _enclosingInstance tool: T, wrapped _: ReferenceWritableKeyPath<T, Value>, storage key: ReferenceWritableKeyPath<T, Saved>
    ) -> Value {
        get { tool[keyPath: key].stored }
        set {
            tool[keyPath: key].stored = newValue
            SlopRuntime.shared.save(newValue, tool[keyPath: key].name)
            tool.redraw()
        }
    }
}

// MARK: - Runtime

@MainActor
final class SlopRuntime {
    static let shared = SlopRuntime()

    private(set) var folder = FileManager.default.temporaryDirectory
    /// `nil` for built-in tools, which aren't blocked.
    private(set) var allowed: Set<String>?
    private var tool: (any SlopTool)?
    var badge: SlopBadge? {
        didSet { if badge != oldValue { var m = SlopToShelf("badge"); m.badge = badge; send(m) } }
    }
    var busy = false {
        didSet { if busy != oldValue { var m = SlopToShelf("busy"); m.on = busy; send(m) } }
    }
    private var values: [String: Data] = [:]
    private var saveQueued = false
    private var renderQueued = false
    private var rev = 0
    private var lastScreen = Data()
    /// What to run for each id on recent screens, so a click always does what the user saw, even if the screen has since changed.
    private var tables: [(rev: Int, actions: [String: [(SlopToBrain) -> Void]])] = []
    private var asks: [Int: CheckedContinuation<SlopToBrain, Never>] = [:]
    private var askCount = 0
    private let encoder: JSONEncoder = { let e = JSONEncoder(); e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]; return e }()
    private let output = FileHandle(fileDescriptor: dup(STDOUT_FILENO))

    func start(_ type: any SlopTool.Type) {
        signal(SIGPIPE, SIG_IGN)
        // Stray print() calls go to the log, not into the message stream
        dup2(STDERR_FILENO, STDOUT_FILENO)
        guard let line = readLine(strippingNewline: true),
              let hello = try? JSONDecoder().decode(SlopToBrain.self, from: Data(line.utf8)), hello.type == "hello" else {
            FileHandle.standardError.write(Data("This is a Slop Shelf tool. Open it from Slop Shelf.\n".utf8))
            exit(2)
        }
        take(hello)
        if let path = hello.folder {
            folder = URL(fileURLWithPath: path, isDirectory: true)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            if let data = try? Data(contentsOf: stateFile) { values = (try? JSONDecoder().decode([String: Data].self, from: data)) ?? [:] }
        }
        let made = type.init()
        tool = made
        made.started()
        render()
        Thread.detachNewThread {
            let decoder = JSONDecoder()
            while let line = readLine(strippingNewline: true) {
                guard let m = try? decoder.decode(SlopToBrain.self, from: Data(line.utf8)) else { continue }
                DispatchQueue.main.async { MainActor.assumeIsolated { SlopRuntime.shared.receive(m) } }
            }
            // The shelf has gone, so there is nobody left to work for
            DispatchQueue.main.async { MainActor.assumeIsolated { SlopRuntime.shared.finish() } }
            // Reached only if the tool is stuck
            sleep(3)
            if getsid(0) == getpid() { SlopSession.stopMembers(of: getpid(), grace: 0) }
            _exit(1)
        }
    }

    /// Lifts blocks the shelf has cleared, before anything uses what they cover.
    private func take(_ m: SlopToBrain) {
        if let a = m.allowed { allowed = Set(a) }
        guard let tokens = m.tokens, let f = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "sandbox_extension_consume") else { return }
        let consume = unsafeBitCast(f, to: (@convention(c) (UnsafePointer<CChar>) -> Int64).self)
        for token in tokens { _ = consume(token) }
    }

    private func receive(_ m: SlopToBrain) {
        guard let tool else { return }
        take(m)
        switch m.type {
        case "event":
            if let table = tables.first(where: { $0.rev == m.rev }) { table.actions[m.id ?? ""]?.forEach { $0(m) } }
        case "opened": tool.opened()
        case "closed": tool.closed()
        case "clicked": tool.badgeClicked()
        case "checkUpdate": tool.checkForUpdate()
        case "installUpdate": tool.installUpdate()
        case "request": tool.requested(m.text ?? "")
        case "drop":
            if let files = m.files { tool.dropped(files: files) }
            if let text = m.text { tool.dropped(text: text) }
        case "reply": asks.removeValue(forKey: m.seq ?? -1)?.resume(returning: m)
        case "ping": var p = SlopToShelf("pong"); p.seq = m.seq; send(p)
        case "permissions": tool.redraw()
        case "stop": finish()
        default: break
        }
    }

    private func finish() {
        tool?.stopping()
        flushSaved()
        // The shelf does this too, unless it was the one that crashed
        if getsid(0) == getpid() { SlopSession.stopMembers(of: getpid(), grace: 0.5) }
        exit(0)
    }

    // MARK: Drawing

    func setNeedsRender() {
        guard tool != nil, !renderQueued else { return }
        renderQueued = true
        DispatchQueue.main.async { MainActor.assumeIsolated { self.render() } }
    }

    private func render() {
        renderQueued = false
        guard let tool else { return }
        var table: [String: [(SlopToBrain) -> Void]] = [:]
        func root(_ items: [UI], _ path: String) -> SlopNode? {
            guard !items.isEmpty else { return nil }
            var u = UI("column")
            u.children = items
            return u.resolve(path: path, into: &table)
        }
        var m = SlopToShelf("screen")
        m.main = root(tool.body, "r")
        m.settings = root(tool.settings, "s")
        m.menuBar = root(tool.menuBar, "m")?.children
        m.title = tool.menuBarTitle
        m.askToQuit = tool.askBeforeQuitting ? true : nil
        m.stay = tool.staysOpen ? true : nil
        m.update = tool.update
        m.links = tool.links.isEmpty ? nil : tool.links
        m.accepts = tool.accepts.map(\.rawValue).sorted()
        let bytes = (try? encoder.encode(m)) ?? Data()
        if bytes == lastScreen {
            // Same picture, but the actions may have captured newer values
            if !tables.isEmpty { tables[tables.count - 1].actions = table }
            return
        }
        lastScreen = bytes
        rev += 1
        tables.append((rev, table))
        if tables.count > 12 { tables.removeFirst() }
        m.rev = rev
        send(m)
    }

    // MARK: Messages

    func send(_ m: SlopToShelf) {
        // First, so the shelf never shows something a crash could then lose
        flushSaved()
        guard var data = try? encoder.encode(m) else { return }
        data.append(10)
        do { try output.write(contentsOf: data) } catch { exit(0) }
    }

    func ask(_ name: String, _ set: (inout SlopToShelf) -> Void = { _ in }) async -> SlopToBrain {
        askCount += 1
        var m = SlopToShelf("ask")
        m.name = name
        m.seq = askCount
        set(&m)
        let seq = askCount
        return await withCheckedContinuation { c in asks[seq] = c; send(m) }
    }

    // MARK: Saved values

    private var stateFile: URL { folder.appendingPathComponent("saved.json") }

    func saved<V: Decodable>(_ name: String) -> V? { values[name].flatMap { try? JSONDecoder().decode(V.self, from: $0) } }

    func save<V: Encodable>(_ value: V, _ name: String) {
        values[name] = try? JSONEncoder().encode(value)
        guard !saveQueued else { return }
        saveQueued = true
        // Written almost at once, so a crash loses next to nothing
        DispatchQueue.main.async { MainActor.assumeIsolated { self.flushSaved() } }
    }

    func flushSaved() {
        guard saveQueued else { return }
        saveQueued = false
        try? JSONEncoder().encode(values).write(to: stateFile, options: .atomic)
    }
}
