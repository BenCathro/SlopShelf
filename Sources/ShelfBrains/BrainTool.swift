import AppKit
import Combine
import ShelfCore
import ShelfUI
import SlopWire
import SwiftUI
import UniformTypeIdentifiers

/// A tool whose brain runs as a separate program. The shelf draws its screen, so if the brain crashes or freezes,
/// the shelf, its music and every other tool carry on.
@MainActor
public final class BrainTool: ShelfTool {
    public enum Source: Equatable {
        /// Swift files compiled on this Mac.
        case folder(URL)
        case program(URL, args: [String])
    }

    enum Status: Equatable {
        case idle, preparing, running
        case notResponding
        /// Couldn't be built, or keeps crashing.
        case failed(String)
    }

    @Published private(set) var status: Status = .idle
    /// The last screen the brain sent. It stays up while the brain sleeps or restarts, so switching tools is instant.
    @Published private(set) var main: SlopNode?
    @Published private(set) var settings: SlopNode?
    /// The id of the text box that should have the cursor
    let cursorMoves = PassthroughSubject<String, Never>()
    @Published private(set) var restarted = false
    /// Why the newest code couldn't be used. The previous version keeps running meanwhile.
    @Published public private(set) var buildProblem: String?

    /// Only for Sloppr, which shows other tools inside its own screen.
    public var managesTools = false

    public let source: Source
    private let dataFolder: URL
    private let idleSeconds: Double
    private var accepts: Set<String> = []
    private var links: [String] = []
    private var menuNodes: [SlopNode] = []
    private var askToQuit = false
    private var staysOpen = false
    private var holding = false
    /// Shown in Finder when the user clicks the tool's notification.
    private var revealOnClick: [String] = []
    private let permissions: [ShelfPermissionRequirement]
    private let match: ((ShelfInput) -> ShelfInputMatch)?
    /// Questions the user hasn't answered yet. The brain must stay awake to hear the answer.
    private var openQuestions = 0
    private var newBuild: URL?
    private let icon: ((CGFloat) -> AnyView)?
    private var buildTask: Task<Void, Never>?
    private var rev = 0

    private var process: LineProcess?
    private var inbox: Inbox?
    private var session = 0
    private var hasScreen = false
    private var busy = false
    private var queued: [SlopToBrain] = []
    private var isShowing = false
    private var startTask: Task<Void, Never>?
    private var startCount = 0
    private var idleTask: Task<Void, Never>?
    private var pingTask: Task<Void, Never>?
    private var pingSeq = 0
    private var stopping = false
    private var crashes: [Date] = []
    private var picker: NSOpenPanel?
    private var sharing: ShareSession?
    private var watcher: ShelfDirectoryWatcher?
    private var enabled = false
    private var runningProgram: URL?
    /// Personal tools only. New at each launch.
    private var toolGuard: ToolGuard?
    /// What tool.json says it may ask for.
    @Published private(set) var declared: [ShelfPermissionRequirement] = []
    @Published private(set) var choices = ToolChoices()
    private var choicesFile: URL { ToolGuard.permissionFile(for: dataFolder) }

    /// For tests: extra environment, such as a throwaway home folder.
    var environment: [String: String] = [:]
    /// For tests and measurements.
    var brainPID: Int32? { process?.pid }
    private(set) var onScreen: () -> Void = {}
    func whenScreenArrives(_ f: @escaping () -> Void) { onScreen = f }

    public init(manifest: ShelfToolManifest, source: Source, dataFolder: URL, idleSeconds: Double = 60, icon: ((CGFloat) -> AnyView)? = nil,
                permissions: [ShelfPermissionRequirement] = [], match: ((ShelfInput) -> ShelfInputMatch)? = nil) {
        self.permissions = permissions
        self.match = match
        self.icon = icon
        self.source = source
        self.dataFolder = dataFolder
        self.idleSeconds = idleSeconds
        super.init(manifest: manifest)
    }

    // MARK: - Shelf lifecycle

    public override func didEnable() {
        guard !enabled else { return }
        enabled = true
        if case .folder(let url) = source {
            choices = ToolChoices.load(choicesFile)
            readDeclared(url)
            let w = ShelfDirectoryWatcher(rootURL: url) { [weak self] in MainActor.assumeIsolated { self?.codeChanged() } }
            w.start()
            watcher = w
        }
        // Start once so its screen is ready before the user first looks, then let it sleep
        start()
    }

    public override func didDisable() {
        enabled = false
        watcher?.stop()
        watcher = nil
        stop()
    }

    public override func opened(byHand: Bool) {
        isShowing = true
        idleTask?.cancel()
        revealOnClick = []
        if case .failed = status { return }
        deliver(SlopToBrain("opened"))
    }

    public override func hidden() { closed() }
    public override func closed() {
        guard isShowing else { return }
        isShowing = false
        guard process != nil else { return }
        deliver(SlopToBrain("closed"))
        sleepWhenIdle()
    }

    public override var hasActiveWork: Bool { askToQuit && process != nil }
    public override var keepsOpen: Bool { staysOpen && process != nil }
    public override var permissionRequirements: [ShelfPermissionRequirement] { permissions + declared }
    var takesFiles: Bool { accepts.contains("files") }

    public override func badgeClicked() -> Bool {
        guard !revealOnClick.isEmpty else { return false }
        NSWorkspace.shared.activateFileViewerSelecting(revealOnClick.map { URL(fileURLWithPath: $0) })
        revealOnClick = []
        deliver(SlopToBrain("clicked"))
        return true
    }
    public override func checkForUpdate() async { if enabled { deliver(SlopToBrain("checkUpdate")) } }
    public override func installUpdate() async { deliver(SlopToBrain("installUpdate")) }
    public override func makeIconView(size: CGFloat) -> AnyView { icon?(size) ?? super.makeIconView(size: size) }
    public override func menuBarItems() -> [NSMenuItem] {
        menuNodes.map { node in
            if node.kind == "divider" { return .separator() }
            let item = NSMenuItem(title: node.text ?? "", action: #selector(menuChosen(_:)), keyEquivalent: node.shortcut ?? "")
            item.toolTip = node.help
            item.target = self
            item.representedObject = node.id
            item.isEnabled = node.disabled != true
            return item
        }
    }
    @objc private func menuChosen(_ item: NSMenuItem) {
        if let id = item.representedObject as? String { event(id, "tap") }
    }
    public override func cancelAllWork() { stop() }
    /// Asks a built-in tool to do something, such as change another tool.
    public func request(_ what: String) {
        var m = SlopToBrain("request")
        m.text = what
        deliver(m)
    }
    public override var installedFolder: URL? {
        if case .folder(let url) = source, manifest.isDropIn { return url }
        return nil
    }
    public override func makeView() -> AnyView { AnyView(BrainToolView(tool: self)) }
    public override func makeSettingsView() -> AnyView? { settings == nil && declared.isEmpty ? nil : AnyView(BrainSettingsView(tool: self)) }

    public override func canHandle(_ input: ShelfInput) -> ShelfInputMatch {
        if let match { return match(input) }
        switch input {
        case .webURL(let url) where links.contains(url.host?.lowercased() ?? ""): return .exact(label: "Open in \(manifest.name)")
        case .files(let f) where accepts.contains("files"): return .preferred(label: "Drop \(f.count == 1 ? "file" : "\(f.count) files") in \(manifest.name)")
        case .webURL where accepts.contains("urls"): return .preferred(label: "Send link to \(manifest.name)")
        case .text where accepts.contains("text"), .webURL where accepts.contains("text"): return .fallback(label: "Send text to \(manifest.name)")
        default: return .none
        }
    }

    public override func handle(_ input: ShelfInput) -> Bool {
        var m = SlopToBrain("drop")
        switch input {
        case .files(let urls): m.files = urls.map(\.path)
        case .webURL(let url): m.text = url.absoluteString
        case .text(let text): m.text = text
        }
        deliver(m)
        return true
    }

    // MARK: - Starting and stopping the brain

    private func start() {
        guard enabled, process == nil, startTask == nil else { return }
        if main == nil { status = .preparing }
        stopping = false
        startCount += 1
        let mine = startCount
        startTask = Task { [weak self] in
            guard let self else { return }
            // A cancelled start finishing late must not clear the one that replaced it
            defer { if self.startCount == mine { self.startTask = nil } }
            do {
                let program: URL, args: [String]
                switch self.source {
                case .folder(let folder):
                    (program, args) = (try await BrainBuilder.build(id: self.id, name: self.manifest.name, folder: folder), [])
                    self.runningProgram = program
                case .program(let url, let a): (program, args) = (url, a)
                }
                guard !Task.isCancelled, self.enabled else { return }
                try self.launch(program, args)
            } catch is CancellationError {
            } catch {
                shelfLog("\(self.id): \(error.localizedDescription)", category: "Brains")
                self.status = .idle
                self.buildProblem = error.localizedDescription
            }
        }
    }

    private func launch(_ program: URL, _ args: [String]) throws {
        session += 1
        hasScreen = false
        busy = false
        let current = session, id = self.id
        let box = Inbox { [weak self] in
            MainActor.assumeIsolated { if let self, self.session == current { self.drainInbox() } }
        }
        inbox = box
        var (program, args) = (program, args)
        if case .folder(let code) = source {
            let g = ToolGuard(dataFolder: dataFolder, codeFolder: code, home: environment["CFFIXED_USER_HOME"].map { URL(fileURLWithPath: $0) } ?? FileManager.default.homeDirectoryForCurrentUser)
            toolGuard = g
            try? FileManager.default.createDirectory(at: dataFolder, withIntermediateDirectories: true)
            (program, args) = (ToolGuard.program, ["-p", g.rules, program.path] + args)
        }
        let p = try LineProcess(
            program, args, env: environment, maxLine: SlopWire.maxMessageBytes,
            onLine: { box.add($0) },
            onError: { shelfLog("\(id): \($0)", category: "Brains") },
            onExit: { [weak self] failed in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated { if let self, self.session == current { self.exited(failed: failed) } }
                }
            }
        )
        process = p
        var hello = SlopToBrain("hello")
        hello.version = SlopWire.version
        hello.folder = dataFolder.path
        if let toolGuard {
            hello.allowed = choices.allowed.map(\.rawValue)
            hello.tokens = choices.allowed.flatMap(toolGuard.tokens) + choices.given.compactMap(toolGuard.token(forFile:))
        }
        write(hello)
        if isShowing { write(SlopToBrain("opened")) }
        expectReply()
        sleepWhenIdle()
    }

    func stop() {
        stopping = true
        startTask?.cancel()
        startTask = nil
        startCount += 1
        buildTask?.cancel()
        newBuild = nil
        idleTask?.cancel()
        pingTask?.cancel()
        process?.stop()
        process = nil
        inbox = nil
        session += 1
        queued = []
        busy = false
        status = .idle
        badge = nil
        menuBarTitle = nil
        askToQuit = false
        letGo()
    }

    /// A brain that stops while holding the shelf open must not leave it stuck.
    private func letGo() {
        openQuestions = 0
        guard holding else { return }
        holding = false
        host?.releaseHold(for: 2)
    }

    public func restart() {
        process?.killNow()
        stop()
        crashes = []
        restarted = false
        start()
    }

    private func codeChanged() {
        guard enabled, case .folder(let folder) = source else { return }
        readDeclared(folder)
        // Build first, so the old version stays usable until the new one is ready
        buildTask?.cancel()
        buildTask = Task { [weak self] in
            guard let self else { return }
            do {
                let built = try await BrainBuilder.build(id: self.id, name: self.manifest.name, folder: folder)
                guard self.enabled, !Task.isCancelled else { return }
                self.buildProblem = nil
                guard built != self.runningProgram else { return }
                self.newBuild = built
                self.useNewBuildWhenFree()
            } catch is CancellationError {
            } catch {
                if !Task.isCancelled { self.buildProblem = error.localizedDescription }
            }
        }
    }
    /// Swapping builds stops the brain, so wait until it has nothing to lose.
    private func useNewBuildWhenFree() {
        guard let built = newBuild, enabled, !(process != nil && (askToQuit || openQuestions > 0)) else { return }
        newBuild = nil
        startTask?.cancel()
        startTask = nil
        startCount += 1
        shelfLog("\(id): using new build", category: "Brains")
        process?.stop()
        process = nil
        crashes = []
        runningProgram = built
        do { try launch(built, []) } catch { buildProblem = error.localizedDescription }
    }

    private func exited(failed: Bool) {
        process = nil
        pingTask?.cancel()
        badge = nil
        menuBarTitle = nil
        askToQuit = false
        installingUpdate = false
        letGo()
        guard !stopping, enabled else { return }
        status = .idle
        guard failed else { return }
        shelfLog("\(id): brain stopped unexpectedly", category: "Brains")
        queued = []
        crashes = crashes.filter { $0.timeIntervalSinceNow > -60 } + [Date()]
        if crashes.count >= 3 {
            status = .failed("\(manifest.name) keeps stopping. The rest of your shelf isn't affected.")
            return
        }
        restarted = true
        start()
    }

    /// Stops the brain once it has had nothing to do for a while. Its last screen stays ready.
    private func sleepWhenIdle() {
        idleTask?.cancel()
        guard !isShowing else { return }
        let wait = idleSeconds
        idleTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(wait * 1e9))
            // Never before its first screen: that is what stays ready while it sleeps
            guard !Task.isCancelled, let self, !self.isShowing, !self.busy, self.hasScreen, self.openQuestions == 0, let p = self.process else { return }
            self.session += 1
            self.process = nil
            self.status = .idle
            self.pingTask?.cancel()
            p.stop()
        }
    }

    // MARK: - Shelf → brain

    private func write(_ m: SlopToBrain) {
        var m = m
        // Dropping or choosing a file is what lets a personal tool use it
        if let toolGuard, let files = m.files, !files.isEmpty {
            m.tokens = (m.tokens ?? []) + files.compactMap(toolGuard.token(forFile:))
            choices.give(files)
            choices.save(choicesFile)
        }
        if let data = try? JSONEncoder().encode(m) { process?.write(data) }
    }

    private func deliver(_ m: SlopToBrain) {
        if process != nil, hasScreen {
            write(m)
            expectReply()
        } else if m.type == "opened", process == nil {
            start()     // launch() says "opened" itself
        } else if m.type != "opened" || process == nil {
            queued.append(m)
            start()
        }
        if !isShowing { sleepWhenIdle() }
    }

    /// False when there is no text box after this one.
    func moveCursor(after id: String) -> Bool {
        func boxes(_ n: SlopNode) -> [String] { (n.kind == "textbox" ? [n.id] : []) + (n.children ?? []).flatMap(boxes) }
        for tree in [main, settings].compactMap({ $0 }) {
            let all = boxes(tree)
            guard let i = all.firstIndex(of: id), i + 1 < all.count else { continue }
            let next = all[i + 1]
            // Once this key press has finished
            DispatchQueue.main.async { [cursorMoves] in cursorMoves.send(next) }
            return true
        }
        return false
    }

    func event(_ id: String, _ name: String, _ set: (inout SlopToBrain) -> Void = { _ in }) {
        if restarted { restarted = false }
        var m = SlopToBrain("event")
        m.id = id
        m.name = name
        m.rev = rev
        set(&m)
        deliver(m)
    }

    /// A healthy brain answers within milliseconds. One that doesn't is stuck.
    private func expectReply() {
        pingSeq += 1
        var ping = SlopToBrain("ping")
        ping.seq = pingSeq
        write(ping)
        guard pingTask == nil || pingTask!.isCancelled else { return }
        pingTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard !Task.isCancelled, let self, self.process != nil else { return }
            shelfLog("\(self.id): brain isn't responding", category: "Brains")
            self.status = .notResponding
        }
    }

    // MARK: - Brain → shelf

    private func drainInbox() {
        guard let inbox else { return }
        let (screen, others, flooded) = inbox.take()
        if flooded {
            shelfLog("\(id): sent too much at once", category: "Brains")
            process?.killNow()
            return
        }
        if let screen {
            if !hasScreen, toolGuard != nil, let pid = process?.pid, !ToolGuard.isGuarded(pid) {
                shelfLog("\(id): macOS isn't applying the tool's limits, so it was stopped", category: "Brains")
                process?.killNow()
                stop()
                status = .failed("This version of macOS can't limit what \(manifest.name) can use, so it wasn't started.")
                return
            }
            show(screen)
        }
        for m in others { receive(m) }
    }

    private func show(_ m: SlopToShelf) {
        let sameAsBefore = m.main == main
        rev = m.rev ?? 0
        if m.main != main { main = m.main }
        if m.settings != settings { settings = m.settings }
        accepts = Set(m.accepts ?? [])
        links = m.links ?? []
        menuNodes = m.menuBar ?? []
        askToQuit = m.askToQuit ?? false
        staysOpen = m.stay ?? false
        if menuBarTitle != m.title { menuBarTitle = m.title }
        let update = m.update.flatMap { u in
            ShelfUpdate(u.items.map { .init(name: $0.name, current: $0.current, latest: $0.latest, page: $0.page.flatMap(URL.init)) })
        }
        if availableUpdate != update { availableUpdate = update }
        if installingUpdate != (m.update?.installing ?? false) { installingUpdate = m.update?.installing ?? false }
        if updateStatus != (m.update?.status ?? "") { updateStatus = m.update?.status ?? "" }
        if updateFailed != (m.update?.failed ?? false) { updateFailed = m.update?.failed ?? false }
        defer { useNewBuildWhenFree() }
        if status != .running { status = .running }
        if !hasScreen {
            hasScreen = true
            // Clicks made while it was waking are only safe to pass on if the screen came back exactly the same
            for var q in queued where q.type != "event" || sameAsBefore {
                if q.type == "event" { q.rev = rev }
                write(q)
            }
            queued = []
            sleepWhenIdle()
        }
        onScreen()
    }

    private func receive(_ m: SlopToShelf) {
        switch m.type {
        case "pong":
            if m.seq == pingSeq {
                pingTask?.cancel()
                pingTask = nil
                if status == .notResponding { status = .running }
            }
        case "badge": badge = Self.badge(m.badge)
        case "busy":
            busy = m.on ?? false
            if !busy { sleepWhenIdle() }
        case "notify":
            revealOnClick = host?.isShelfOpen == false ? m.files ?? [] : []
            if let text = m.text { host?.notifyClosedShelf(toolID: id, badge: Self.badge(m.badge) ?? .done, message: text) }
        case "hold":
            holding = m.on ?? false
            if holding { host?.setHold(true) } else { host?.releaseHold(for: 4) }
        case "log": shelfLog("\(id): \((m.text ?? "").prefix(500))", category: "Brains")
        case "act": act(m)
        case "ask": ask(m)
        default: break      // From a newer kit than this shelf knows about
        }
    }

    static func badge(_ b: SlopBadge?) -> ShelfBadge? {
        switch b?.kind {
        case "live": return .live(b?.text ?? "")
        case "recording": return .recording(b?.text ?? "")
        case "progress": return .progress(b?.value)
        case "ready": return .ready
        case "done": return .done
        case "failed": return .failed
        default: return nil
        }
    }

    private func act(_ m: SlopToShelf) {
        let urls = (m.files ?? []).map { URL(fileURLWithPath: $0) }
        switch m.name {
        case "open":
            guard let text = m.text else { return }
            if text.hasPrefix("/") { NSWorkspace.shared.open(URL(fileURLWithPath: text)) }
            else if let url = URL(string: text), ["https", "http", "mailto"].contains(url.scheme?.lowercased() ?? "") { NSWorkspace.shared.open(url) }
        case "reveal": NSWorkspace.shared.activateFileViewerSelecting(urls)
        case "copy":
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(m.text ?? "", forType: .string)
        case "share":
            guard !urls.isEmpty, let window = host?.activePanelWindow, let view = window.contentView else { return }
            host?.setHold(true)
            sharing = ShareSession(urls, in: view) { [weak self] in
                self?.host?.releaseHold(for: 3)
                self?.sharing = nil
            }
        case "close": host?.closeShelfNow()
        case "show": host?.openTool(id: id, byHand: true)
        case "settings": host?.openToolSettings(id: id)
        case "toolsChanged" where managesTools:
            host?.reloadDropInTools()
            if let id = m.text { host?.openTool(id: id, byHand: true) }
        case "testDraft" where managesTools:
            guard let id = m.text else { return }
            host?.setDraftTestingInShelf(draftID: id, enabled: m.on ?? false)
            if m.on == true { host?.openTool(id: DropInTool.devToolID(forDraftID: id), byHand: true) }
        case "feedback": host?.showFeedback(prefillTitle: m.text, prefillDetails: m.detail, toolID: id)
        case "alert": host?.alertModalKeepingShelfOpen(title: m.text ?? "", message: m.detail ?? "")
        default: break
        }
    }

    private func ask(_ m: SlopToShelf) {
        let current = session
        openQuestions += 1
        let answer: (@escaping (inout SlopToBrain) -> Void) -> Void = { [weak self] set in
            // A question from a brain that has gone was already forgotten
            guard let self, self.session == current, self.process != nil else { return }
            self.openQuestions -= 1
            defer { self.sleepWhenIdle(); self.useNewBuildWhenFree() }
            var r = SlopToBrain("reply")
            r.seq = m.seq
            set(&r)
            self.write(r)
        }
        switch m.name {
        case "closeDraft":
            if managesTools, let id = m.text { host?.setDraftTestingInShelf(draftID: id, enabled: false) }
            answer { _ in }
        case "permission":
            whileShelfCarriesOn { [weak self] in
                let yes = self?.askPermission(m.text.flatMap(ShelfPermissionKind.init(rawValue:)))
                answer { r in
                    r.on = yes != nil
                    if let yes { (r.tokens, r.allowed) = yes }
                }
            }
        case "confirm":
            whileShelfCarriesOn { [weak self] in
                let yes = self?.host?.confirmModalKeepingShelfOpen(title: m.text ?? "", message: m.detail ?? "", confirmTitle: m.files?.first ?? "OK", cancelTitle: "Cancel") ?? false
                answer { $0.on = yes }
            }
        case "files", "file", "folder", "app":
            guard picker == nil else { answer { _ in }; return }
            let panel = NSOpenPanel()
            panel.canChooseFiles = m.name != "folder"
            panel.canChooseDirectories = m.name == "files" || m.name == "folder"
            panel.canCreateDirectories = m.name == "folder"
            panel.allowsMultipleSelection = m.name == "files"
            if m.name == "app" { panel.allowedContentTypes = [.applicationBundle] }
            if let prompt = m.prompt { panel.prompt = prompt }
            if let message = m.detail { panel.message = message }
            if let start = m.text, FileManager.default.fileExists(atPath: start) { panel.directoryURL = URL(fileURLWithPath: start) }
            let front = NSWorkspace.shared.frontmostApplication
            picker = panel
            host?.setHold(true)
            if let window = host?.activePanelWindow, let screen = host?.activeHostScreen {
                panel.level = NSWindow.Level(rawValue: window.level.rawValue + 1)
                panel.setFrameOrigin(NSPoint(x: screen.visibleFrame.midX - panel.frame.width / 2, y: screen.visibleFrame.midY - panel.frame.height / 2))
            }
            NSApp.activate(ignoringOtherApps: true)
            panel.begin { [weak self] response in
                let chosen = response == .OK ? panel.urls.map(\.path) : []
                self?.picker = nil
                self?.host?.releaseHold(for: 4)
                if let front, front != .current {
                    if #available(macOS 14, *) { NSApp.yieldActivation(to: front) }
                    front.activate(options: [])
                }
                answer { $0.files = chosen }
            }
        default: answer { _ in }
        }
    }

    /// Asking from inside a message would hold up messages from every tool until the question was answered.
    private func whileShelfCarriesOn(_ question: @escaping @MainActor () -> Void) {
        RunLoop.main.perform { MainActor.assumeIsolated(question) }
    }

    // MARK: - Permissions

    /// For Sloppr, which moves a tool's folders when you keep or discard it.
    public nonisolated static func permissionFile(for dataFolder: URL) -> URL { ToolGuard.permissionFile(for: dataFolder) }
    public nonisolated static let askable = ToolGuard.askable

    private func readDeclared(_ folder: URL) {
        var seen: Set<ShelfPermissionKind> = []
        let new = (DropInToolFiles.manifest(in: folder)?.permissions ?? []).filter { ToolGuard.askable.contains($0.kind) && seen.insert($0.kind).inserted }
            .map { ShelfPermissionRequirement(kind: $0.kind, reason: String($0.reason.prefix(200)), withoutPermission: $0.withoutPermission ?? "", optional: $0.optional ?? true) }
        if new != declared { declared = new }
    }

    /// `nil` means no.
    private func askPermission(_ kind: ShelfPermissionKind?) -> (tokens: [String], allowed: [String])? {
        guard let toolGuard else { return ([], []) }
        guard let kind, let need = declared.first(where: { $0.kind == kind }) else {
            shelfLog("\(id): asked for \(kind?.rawValue ?? "something unknown"), which isn't listed in its tool.json", category: "Brains")
            return nil
        }
        if !choices.allowed.contains(kind) {
            // Like macOS, ask once. Afterwards it's changed in the tool's settings.
            guard !choices.refused.contains(kind), isShowing, let host else { return nil }
            let yes = host.confirmModalKeepingShelfOpen(
                title: "Allow “\(manifest.name)” to \(kind.use)?",
                message: "It says: “\(need.reason)”\n\nThis is only for \(manifest.name). You can change it in its settings. macOS may ask about Slop Shelf as well.",
                confirmTitle: "Allow", cancelTitle: "Don't Allow"
            )
            if yes { choices.allowed.insert(kind) } else { choices.refused.insert(kind) }
            choices.save(choicesFile)
            guard yes else { return nil }
        }
        return (toolGuard.tokens(for: kind), choices.allowed.map(\.rawValue))
    }

    func setAllowed(_ kind: ShelfPermissionKind, _ on: Bool) {
        guard choices.allowed.contains(kind) != on else { return }
        if on { choices.allowed.insert(kind); choices.refused.remove(kind) } else { choices.allowed.remove(kind); choices.refused.insert(kind) }
        choices.save(choicesFile)
        if on {
            guard process != nil, let toolGuard else { return }
            var m = SlopToBrain("permissions")
            m.allowed = choices.allowed.map(\.rawValue)
            m.tokens = toolGuard.tokens(for: kind)
            deliver(m)
        } else if process != nil {
            // A block can't be put back while it runs
            process?.killNow()
            stop()
            start()
        }
    }

    // Dragging out keeps the shelf open until the drop lands
    func dragBegan() { host?.setHold(true) }
    func dragEnded(_ id: String, accepted: Bool) {
        host?.releaseHold(for: 2)
        if accepted { event(id, "dragged") }
    }
}

/// Collects messages on the reading thread and hands them over in one go, keeping only the newest screen.
/// However fast a brain talks, the shelf draws at most once per turn.
private final class Inbox: @unchecked Sendable {
    private let lock = NSLock()
    private var screen: SlopToShelf?
    private var others: [SlopToShelf] = []
    private var scheduled = false
    private let deliver: () -> Void
    private let decoder = JSONDecoder()

    init(deliver: @escaping () -> Void) { self.deliver = deliver }

    func add(_ line: Data) {
        guard let m = try? decoder.decode(SlopToShelf.self, from: line) else { return }
        lock.lock()
        if m.type == "screen" { screen = m } else if others.count <= 2000 { others.append(m) }
        let schedule = !scheduled
        scheduled = true
        lock.unlock()
        if schedule { DispatchQueue.main.async(execute: deliver) }
    }

    func take() -> (SlopToShelf?, [SlopToShelf], flooded: Bool) {
        lock.lock()
        defer { screen = nil; others = []; scheduled = false; lock.unlock() }
        return (screen, others, others.count > 2000)
    }
}

@MainActor
private final class ShareSession: NSObject, NSSharingServicePickerDelegate {
    private let done: () -> Void
    init(_ urls: [URL], in view: NSView, done: @escaping () -> Void) {
        self.done = done
        super.init()
        let picker = NSSharingServicePicker(items: urls)
        picker.delegate = self
        let mouse = view.convert(view.window?.mouseLocationOutsideOfEventStream ?? .zero, from: nil)
        picker.show(relativeTo: NSRect(x: mouse.x, y: mouse.y, width: 1, height: 1), of: view, preferredEdge: .minY)
    }
    nonisolated func sharingServicePicker(_ p: NSSharingServicePicker, didChoose service: NSSharingService?) {
        Task { @MainActor in self.done() }
    }
}

// MARK: - Finding installed Swift tools

@MainActor
public final class BrainToolManager {
    public var onToolsChanged: () -> Void = {}
    private var tools: [String: BrainTool] = [:]
    private(set) var drafts: [String: BrainTool] = [:]
    private let dataRoot: URL

    public init(dataRoot: URL = ShelfPaths.support.appendingPathComponent("ToolData", isDirectory: true)) { self.dataRoot = dataRoot }

    /// Reuses tools that are already loaded, so refreshing the list never interrupts a running brain.
    /// `reserved` holds the built-in tools' ids, which a personal tool can't take over.
    public func loadInstalled(from root: URL = ShelfPaths.dropInTools, reserved: Set<String> = []) -> [BrainTool] {
        let folders = ((try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? [])
            .map(withItsOwnName).sorted { $0.lastPathComponent < $1.lastPathComponent }
        var found: [String: BrainTool] = [:]
        var order: [BrainTool] = []
        for folder in folders {
            guard let data = try? Data(contentsOf: folder.appendingPathComponent("tool.json")),
                  let d = try? JSONDecoder().decode(DropInManifest.self, from: data), d.kind == "swift" else { continue }
            // The id becomes part of file paths, so it has to be the plain folder name
            guard d.id == folder.lastPathComponent, !reserved.contains(d.id) else {
                shelfLog("Skipped \(folder.lastPathComponent): its id is “\(d.id)”, which must match the folder and not be a built-in tool's", category: "Brains")
                continue
            }
            let manifest = ShelfToolManifest(
                id: d.id, name: d.name, tagline: d.tagline, details: d.details ?? "", symbol: d.symbol,
                category: d.category ?? .utilities, accent: d.accent ?? .blue, preferredSize: d.preferredSize ?? .standard,
                isDropIn: true, isPersonal: d.personal ?? true, version: d.version
            )
            let tool: BrainTool
            if let old = tools[d.id], old.manifest == manifest, old.source == .folder(folder) { tool = old } else {
                tool = BrainTool(manifest: manifest, source: .folder(folder), dataFolder: dataRoot.appendingPathComponent(d.id, isDirectory: true))
            }
            found[d.id] = tool
            order.append(tool)
        }
        for (id, old) in tools where found[id] !== old { old.didDisable() }
        // A different tool given the same id later must ask for itself
        for file in (try? FileManager.default.contentsOfDirectory(at: dataRoot, includingPropertiesForKeys: nil)) ?? [] where file.lastPathComponent.hasSuffix(ToolGuard.permissionSuffix) {
            let id = String(file.lastPathComponent.dropLast(ToolGuard.permissionSuffix.count))
            if found[id] == nil, !id.hasPrefix("draft-") { try? FileManager.default.removeItem(at: file) }
        }
        tools = found
        return order
    }

    /// The Bin and Finder add to a name that's taken, as in "timr 11-31-43-072", and it keeps that when dragged back. This puts it right,
    /// unless the tool is already here. Any other mismatch is left alone, so a tool can't take over another's id.
    private func withItsOwnName(_ folder: URL) -> URL {
        guard let d = DropInToolFiles.manifest(in: folder), d.kind == "swift", folder.lastPathComponent.hasPrefix(d.id + " "),
              (try? DropInToolFiles.validateToolID(d.id)) != nil else { return folder }
        let proper = folder.deletingLastPathComponent().appendingPathComponent(d.id, isDirectory: true)
        guard !FileManager.default.fileExists(atPath: proper.path), (try? FileManager.default.moveItem(at: folder, to: proper)) != nil else { return folder }
        shelfLog("Renamed \(folder.lastPathComponent) back to \(d.id)", category: "Brains")
        return proper
    }

    /// Tools still being made in Sloppr, each shown beside it. Their ids and data stay apart from those of finished tools.
    public func loadDrafts(_ ids: [String], from root: URL = ShelfPaths.draftTools) -> [BrainTool] {
        var found: [String: BrainTool] = [:]
        let order = ids.compactMap { id -> BrainTool? in
            let folder = root.appendingPathComponent(id, isDirectory: true)
            guard (try? DropInToolFiles.validateToolID(id)) != nil, let d = DropInToolFiles.manifest(in: folder), d.kind == "swift" else { return nil }
            let manifest = ShelfToolManifest(
                id: DropInTool.devToolID(forDraftID: id), name: d.name, tagline: d.tagline, symbol: d.symbol,
                accent: d.accent ?? .purple, preferredSize: d.preferredSize ?? .standard, isDevelopment: true, version: d.version
            )
            let tool: BrainTool
            if let old = drafts[id], old.manifest == manifest { tool = old } else {
                tool = BrainTool(manifest: manifest, source: .folder(folder), dataFolder: dataRoot.appendingPathComponent("draft-\(id)", isDirectory: true))
            }
            found[id] = tool
            return tool
        }
        for (id, old) in drafts where found[id] !== old { old.didDisable() }
        drafts = found
        return order
    }

    public var installed: [BrainTool] { tools.values.sorted { $0.manifest.name.localizedCaseInsensitiveCompare($1.manifest.name) == .orderedAscending } }

    public func stopAll() { (Array(tools.values) + drafts.values).forEach { $0.didDisable() } }
}
