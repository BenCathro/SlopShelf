import AppKit
import Combine
import Foundation
import ShelfCore
import ShelfUI
import SwiftUI

// MARK: - @MainActor Models ------------------------------------------------------

@MainActor
public final class DownloadJob: ObservableObject, Identifiable {
    public enum State { case running, done(URL), failed(String) }

    public let id = UUID()
    public let req: DownloadRequest
    public let plan: DownloadPlan

    @Published public var state = State.running
    @Published public var status = "Starting…"
    @Published public var dlFraction: Double?
    @Published public var dlDetail = "Starting…"
    @Published public var willEncode: Bool
    @Published public var stepFraction: Double?
    @Published public var stepDetail = ""

    var task: Task<Void, Never>?

    public init(_ req: DownloadRequest, _ plan: DownloadPlan) {
        self.req = req
        self.plan = plan
        self.willEncode = plan.encode
        self.dlFraction = req.start == nil ? 0 : nil
    }

    public var isRunning: Bool {
        if case .running = state { return true }
        return false
    }

    public var stepPercent: Double? { stepFraction ?? dlFraction }

    /// Continuous overall progress across download + repackage/re-encode (never jumps backwards!).
    public var overall: Double? {
        guard let d = dlFraction else { return nil }
        let share = willEncode ? 0.5 : 0.9
        return min(max(d * share + (stepFraction ?? 0) * (1 - share), 0), 1)
    }

    public var statusLine: String {
        status + (stepPercent.map { " \(Int($0 * 100))%" } ?? "")
    }
}

@MainActor
public final class VidRippaModel: ObservableObject {
    private let store = ShelfStore(toolID: "vidrippa")

    @Published public var url = ""
    @Published public var partial = false { didSet { recomputePlan() } }
    @Published public var start = ClipTime() { didSet { recomputePlan() } }
    @Published public var end = ClipTime() { didSet { recomputePlan() } }
    @Published public var error = ""
    /// Result of the last update check, shown under "Check for Updates" in Settings.
    @Published public var updateCheck = ""
    @Published public var more = false
    @Published public var folder = ""

    @Published public var askEditor: Bool {
        didSet { if !askEditor { store.set(true, for: "editorAsked") } }
    }
    @Published public var hints: Int {
        didSet { store.set(hints, for: "hintsShown") }
    }

    @Published public var loadingInfo = false
    @Published public var refining = false
    @Published public var infoError = ""
    @Published public var info: MediaJSON? {
        didSet { recomputeCachedMetadata() }
    }
    @Published public var choice: String? {
        didSet { recomputePlan() }
    }
    @Published public var editor: VideoEditor {
        didSet {
            store.set(editor.rawValue, for: "editor")
            recomputeCachedMetadata()
            if let c = choice, !cachedQualityOptions.contains(where: { $0.id == c && !$0.isBest }) {
                choice = nil
            }
        }
    }

    /// Cached derived metadata so SwiftUI doesn't re-sort 60+ formats on every render.
    @Published public private(set) var cachedPlan: DownloadPlan?
    @Published public private(set) var cachedQualityOptions: [QualityOption] = []

    @Published public var jobs: [DownloadJob] = []
    @Published public var current: DownloadJob?

    public var backgroundJobs: [DownloadJob] {
        let others = jobs.reversed().filter { $0 !== current }
        return others.filter(\.isRunning) + others.filter { !$0.isRunning }.prefix(3)
    }

    public init() {
        askEditor = !store.bool("editorAsked", default: false, legacyKey: "editorAsked")
        hints = store.integer("hintsShown", default: 0, legacyKey: "hintsShown")
        let savedEditor = store.string("editor", legacyKey: "editor").flatMap(VideoEditor.init) ?? .resolve
        editor = savedEditor
    }

    /// Nil when the whole video is wanted.
    public var clip: ClipChoice? {
        partial ? ClipChoice(from: start, to: end, length: videoLength, places: clockPlaces) : nil
    }
    /// Room for hours only when the video is long enough to need them
    public var clockPlaces: Int { videoLength >= 3600 || max(start.digits.count, end.digits.count) > 4 ? 6 : 4 }
    public var videoLength: Double { info.map { mediaNum($0, "duration") } ?? 0 }

    private func recomputeCachedMetadata() {
        if let info {
            cachedQualityOptions = VidRippaFormat.qualityOptions(info, editor: editor)
        } else {
            cachedQualityOptions = []
        }
        recomputePlan()
    }

    /// Asked to read a frame rate the site didn't list.
    var needsFrameRate: ((MediaJSON) -> Void)?

    private func recomputePlan() {
        guard let info else { cachedPlan = nil; return }
        var s: Double?, e: Double?
        if case .part(let from, let to, _)? = clip { s = from; e = to }
        cachedPlan = VidRippaFormat.makePlan(info, editor: editor, start: s, end: e, choice: choice)
        if let needsFrameRate, let video = VidRippaFormat.missingFrameRate(info, editor: editor, choice: choice) { needsFrameRate(video) }
    }
}

// MARK: - VidRippa ShelfTool -----------------------------------------------------

@MainActor
public final class VidRippaTool: ShelfTool {
    public let form = VidRippaModel()
    private let store = ShelfStore(toolID: "vidrippa")

    private(set) var unseenFile: URL?
    private var newsBadge: ShelfBadge?
    var clipSeen = -1
    var pasteboard = NSPasteboard.general      // tests use their own
    private var folderPicker: NSOpenPanel?
    private var choosingFolder = false
    var lastUpdateCheck = Date.distantPast
    private(set) var toolTask: Task<Bool, Never>?
    struct PendingUpdate {
        let spec: DependencySpec
        let current: String
        let latest: String
    }
    private(set) var pendingUpdates: [PendingUpdate] = []
    private var infoTask: Task<Void, Never>?
    private var rateTask: Task<Void, Never>?
    private var readingRate: [String] = []
    private var urlSub: AnyCancellable?
    private var lookedUp = ""
    private var infoCache: [String: (info: MediaJSON, at: Date)] = [:]
    private var installing = false

    let setupProgress = SetupProgressModel()
    /// A brain can't open windows, so it shows the progress on its own screen instead.
    var showsSetupWindow = true
    private var setupShownAt = Date.distantPast
    private var setupWindow: NSWindow?

    public static let toolManifest = ShelfToolManifest(
        id: "vidrippa",
        name: "VidRippr",
        tagline: "Download best-quality videos ready for Resolve, FCP & Premiere",
        details: "Downloads the highest-quality video & audio streams and remuxes or hardware-encodes to 10-bit H.265 only when needed by your chosen editor and Apple Silicon decoders. Downloads yt-dlp, deno, and ffmpeg (~150 MB) on first use.",
        symbol: "arrow.down.circle",
        category: .media,
        accent: .red,
        maturity: .beta,
        preferredSize: .standard,
        inPicker: true,
        defaultEnabled: false,
        defaultPinned: true
    )

    public init() {
        super.init(manifest: Self.toolManifest)

        urlSub = form.$url
            .debounce(for: .milliseconds(200), scheduler: RunLoop.main)
            .sink { [weak self] raw in
                self?.lookUp(raw, force: false)
            }
        form.needsFrameRate = { [weak self] in self?.readFrameRate($0) }
        showFolder()
    }

    // MARK: ShelfTool Overrides

    public override var permissionRequirements: [ShelfPermissionRequirement] { Self.permissions }
    public static let permissions: [ShelfPermissionRequirement] = [
        ShelfPermissionRequirement(
            kind: .filesAndFolders,
            reason: "Saves downloaded and converted videos directly into protected folders like Downloads, Desktop, or Documents.",
            withoutPermission: "Can still inspect links and save videos to unprotected locations like ~/Movies or external drives.",
            optional: true
        )
    ]

    public override func makeIconView(size: CGFloat) -> AnyView {
        AnyView(VidRipprIconView(size: size))
    }

    public override func makeView() -> AnyView {
        AnyView(VidRippaView(
            m: form,
            onClear: { [weak self] in self?.clearForm() },
            onDownload: { [weak self] in self?.submit() },
            onFolder: { [weak self] in self?.chooseFolder {} },
            onLookUp: { [weak self] in if let self { self.lookUp(self.form.url, force: true) } },
            onNext: { [weak self] in self?.nextDownload() },
            onCancel: { [weak self] in self?.cancelJob($0) },
            onRetry: { [weak self] in self?.retry($0) },
            onDismiss: { [weak self] in self?.dismiss($0) },
            onShowFile: { NSWorkspace.shared.activateFileViewerSelecting([$0]) },
            onReportError: { [weak self] err in
                self?.host?.showFeedback(prefillTitle: "VidRippa error", prefillDetails: "Error encountered:\n```\n\(err)\n```")
            }
        ))
    }

    public override func makeSettingsView() -> AnyView? {
        AnyView(VidRippaSettingsSection(
            model: form,
            onChooseFolder: { [weak self] in self?.chooseFolder {} },
            onCheckTools: { [weak self] in self?.checkToolUpdates() }
        ))
    }

    public override var keepsOpen: Bool {
        form.current == nil && !form.url.trimmingCharacters(in: .whitespaces).isEmpty
    }

    public override var hasActiveWork: Bool {
        form.jobs.contains(where: \.isRunning)
    }

    public override func cancelAllWork() {
        rateTask?.cancel()
        readingRate = []
        infoTask?.cancel()
        infoTask = nil
        for j in form.jobs where j.isRunning {
            j.task?.cancel()
            j.state = .failed("Cancelled")
        }
        refreshBadges()
    }

    public override func canHandle(_ input: ShelfInput) -> ShelfInputMatch { Self.match(input) }
    public static func match(_ input: ShelfInput) -> ShelfInputMatch {
        switch input {
        case .webURL(let url):
            let host = url.host?.lowercased() ?? ""
            if host == "music.youtube.com" {
                return .fallback(label: "Download audio/video with VidRippr")
            }
            if let link = VideoSite.link(url.absoluteString), link.surelyVideo {
                return .exact(label: "Drop \(link.site) link for VidRippr")
            }
            return .fallback(label: "Drop video link for VidRippr")
        default:
            return .none
        }
    }

    public override func handle(_ input: ShelfInput) -> Bool {
        guard case .webURL(let url) = input else { return false }
        useLink(url.absoluteString)
        return true
    }

    public override func opened(byHand: Bool) {
        unseenFile = nil
        newsBadge = nil
        showFolder()
        refreshBadges()

        if let clip = newVideoLinkOnClipboard() {
            useLink(clip)
        } else if form.current == nil {
            lookUp(form.url, force: false)
        }

        guard Date().timeIntervalSince(lastUpdateCheck) > VidRippaSettings.updateCheckHours * 3600 else { return }
        Task {
            guard await self.ensureTools(checkUpdates: true) else { return }
            self.lookUp(self.form.url, force: false)
        }
    }

    public override func closed() {
        refreshBadges()
    }

    public override func badgeClicked() -> Bool {
        guard badge == .done, let u = unseenFile else { return false }
        unseenFile = nil
        newsBadge = nil
        refreshBadges()
        NSWorkspace.shared.activateFileViewerSelecting([u])
        return true
    }

    /// The saved file has been shown to the user, or doesn't need to be.
    func sawNews() {
        unseenFile = nil
        newsBadge = nil
        refreshBadges()
    }

    public override func menuBarItems() -> [NSMenuItem] {
        var items: [NSMenuItem] = []
        let dlItem = NSMenuItem(title: "VidRippa: Download Video…", action: #selector(menuNewDownload), keyEquivalent: "d")
        dlItem.target = self
        items.append(dlItem)

        for (i, j) in form.jobs.enumerated().reversed() {
            let title = j.plan.title
            let short = title.count > 42 ? String(title.prefix(41)) + "…" : title
            let text: String
            switch j.state {
            case .running:
                let pct = j.overall.map { " \(Int($0 * 100))%" } ?? ""
                text = "⏳ \(short) — \(j.status)\(pct)"
            case .done:
                text = "✅ \(short)"
            case .failed(let e):
                text = "❌ \(short) — \(e.prefix(60))"
            }
            let item = NSMenuItem(title: text, action: #selector(menuJobClicked(_:)), keyEquivalent: "")
            item.target = self
            item.tag = i
            if case .done = j.state { item.toolTip = "Show in Finder" }
            items.append(item)
        }

        if form.jobs.contains(where: { !$0.isRunning }) {
            let clear = NSMenuItem(title: "Clear Finished Downloads", action: #selector(menuClearFinished), keyEquivalent: "")
            clear.target = self
            items.append(clear)
        }
        if lastFolder != nil {
            let folderItem = NSMenuItem(title: "Open VidRippa Folder", action: #selector(menuOpenLastFolder), keyEquivalent: "")
            folderItem.target = self
            items.append(folderItem)
        }
        let upd = NSMenuItem(title: "Check for VidRippr Updates…", action: #selector(menuCheckToolUpdates), keyEquivalent: "")
        upd.target = self
        items.append(upd)
        return items
    }

    @objc private func menuNewDownload() {
        form.current = nil
        host?.openTool(id: id, byHand: true)
    }

    @objc private func menuJobClicked(_ sender: NSMenuItem) {
        guard form.jobs.indices.contains(sender.tag) else { return }
        switch form.jobs[sender.tag].state {
        case .done(let u): NSWorkspace.shared.activateFileViewerSelecting([u])
        case .failed(let e): host?.showFeedback(prefillTitle: "VidRippa download failed", prefillDetails: e)
        case .running:
            form.current = form.jobs[sender.tag]
            host?.openTool(id: id, byHand: true)
        }
    }

    @objc private func menuClearFinished() {
        form.jobs.removeAll { !$0.isRunning }
        refreshBadges()
    }

    @objc private func menuOpenLastFolder() {
        if let f = lastFolder { NSWorkspace.shared.open(f) }
    }

    @objc private func menuCheckToolUpdates() {
        host?.openTool(id: id, byHand: true)
        host?.openToolSettings(id: id)
        checkToolUpdates()
    }

    /// Checks on request. The result appears in Settings: either the update row or a line under the button.
    public func checkToolUpdates() {
        Task { _ = await ensureTools(checkUpdates: true) }
    }

    public override func checkForUpdate() async {
        // Never prompt for the first-time download from a background check
        guard DependencyManager.allInstalled(VidRippaDependencies.all) else { return }
        _ = await ensureTools(checkUpdates: true)
    }

    public override func installUpdate() async {
        guard !installingUpdate, !pendingUpdates.isEmpty else { return }
        await infoTask?.value
        guard !hasActiveWork, toolTask == nil, !installingUpdate else {
            updateFailed = true
            updateStatus = "Finish your downloads first, then update."
            return
        }
        // Holding `toolTask` makes new downloads wait until the tools are swapped
        let t = Task { await self.installPendingUpdates() }
        toolTask = t
        _ = await t.value
        toolTask = nil
        lookUp(form.url, force: false)
    }

    private func installPendingUpdates() async -> Bool {
        installing = true
        installingUpdate = true
        updateFailed = false
        defer {
            installing = false
            installingUpdate = false
            refreshBadges()
        }

        var failed: [(update: PendingUpdate, reason: String)] = []
        for u in pendingUpdates {
            let name = u.spec.name
            menuBarTitle = "Updating \(name)…"
            updateStatus = "Updating \(name)…"
            do {
                try await u.spec.install(u.latest) { [weak self] label, got, total in
                    guard total > 0 else { return }
                    let text = "Updating \(label)… \(Int(Double(got) / Double(total) * 100))%"
                    Task { @MainActor in
                        guard let self, self.installingUpdate, self.updateStatus != text else { return }
                        self.updateStatus = text
                    }
                }
                shelfLog("Updated \(name) → \(u.latest)", category: "VidRippa")
            } catch {
                shelfLog("Couldn't update \(name): \(error.localizedDescription)", category: "VidRippa")
                failed.append((u, error.localizedDescription))
            }
        }
        setPendingUpdates(failed.map(\.update))
        updateFailed = !failed.isEmpty
        updateStatus = failed.map { "Couldn't update \($0.update.spec.name): \($0.reason)" }.joined(separator: "\n")
        form.updateCheck = failed.isEmpty ? "Up to date" : "The current version will still be used"
        return true
    }

    func setPendingUpdates(_ updates: [PendingUpdate]) {
        pendingUpdates = updates
        availableUpdate = ShelfUpdate(updates.map {
            .init(name: $0.spec.name, current: $0.current, latest: $0.latest, page: $0.spec.releasePage($0.latest))
        })
    }

    public func prepareOnLaunch() async -> Bool {
        await ensureTools(checkUpdates: false)
    }

    // MARK: Folder & Clipboard Helpers

    var lastFolder: URL? {
        get { store.string("lastFolder", legacyKey: "lastFolder").map { URL(fileURLWithPath: $0) } }
        set { store.set(newValue?.path, for: "lastFolder"); showFolder() }
    }

    private var readyFolder: URL? {
        lastFolder.flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
    }

    private func showFolder() {
        form.folder = readyFolder?.lastPathComponent ?? ""
    }

    private func newVideoLinkOnClipboard() -> String? {
        let pb = pasteboard
        guard pb.changeCount != clipSeen else { return nil }
        clipSeen = pb.changeCount
        guard let clip = pb.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
              VideoSite.link(clip) != nil,
              !clip.contains(where: \.isWhitespace),
              clip != form.url else { return nil }
        return clip
    }

    // MARK: Form Actions

    public func useLink(_ link: String) {
        form.current = nil
        form.error = ""
        form.url = link
        if let t = VidRippaFormat.startTimeFromURL(link) {
            form.partial = true; form.start = ClipTime(seconds: t); form.end = ClipTime()
        } else {
            form.partial = false; form.start = ClipTime(); form.end = ClipTime()
        }
        lookUp(link, force: false)
    }

    func nextDownload() {
        form.current = nil
        opened(byHand: false)
    }

    func clearForm() {
        infoTask?.cancel()
        infoTask = nil
        form.url = ""
        form.info = nil
        form.infoError = ""
        form.loadingInfo = false
        form.refining = false
        form.choice = nil
        form.partial = false
        form.start = ClipTime()
        form.end = ClipTime()
        form.error = ""
        form.more = false
        lookedUp = ""
        refreshBadges()
    }

    func dismiss(_ job: DownloadJob) {
        form.jobs.removeAll { $0 === job }
        if form.current === job { form.current = nil }
        refreshBadges()
    }

    func cancelJob(_ job: DownloadJob) {
        job.task?.cancel()
        job.task = nil
        form.jobs.removeAll { $0 === job }
        if form.current === job { form.current = nil }
        shelfLog("Cancelled download: \(job.plan.title)", category: "VidRippa")
        refreshBadges()
    }

    func retry(_ job: DownloadJob) {
        infoTask?.cancel()
        lookedUp = job.req.url
        form.url = job.req.url
        form.info = job.req.info
        form.infoError = ""
        form.loadingInfo = false
        form.refining = false
        form.editor = job.req.editor
        form.choice = job.req.choice
        form.partial = job.req.start != nil
        form.start = ClipTime(seconds: job.req.start)
        form.end = ClipTime(seconds: job.req.end)
        form.error = ""
        form.more = true
        form.jobs.removeAll { $0 === job }
        form.current = nil
        refreshBadges()
        host?.openTool(id: id, byHand: true)
    }

    // MARK: Cancellable Metadata Lookup (with cache eviction & quick-task cleanup)

    private func pruneInfoCache() {
        let cutoff = Date().addingTimeInterval(-VidRippaSettings.infoCacheMinutes * 60)
        infoCache = infoCache.filter { $0.value.at > cutoff }
    }

    func lookUp(_ raw: String, force: Bool) {
        let url = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard force || url != lookedUp else { return }
        guard url.hasPrefix("http") else {
            infoTask?.cancel()
            infoTask = nil
            form.info = nil
            form.loadingInfo = false
            form.refining = false
            form.infoError = url.isEmpty ? "" : "That doesn't look like a link."
            lookedUp = ""
            refreshBadges()
            return
        }
        guard !installing, DependencyManager.allInstalled(VidRippaDependencies.all) else { return }
        if !force, url == lookedUp, (form.info != nil || form.loadingInfo) { return }

        lookedUp = url
        infoTask?.cancel()
        form.choice = nil
        form.infoError = ""

        pruneInfoCache()
        if !force, let cached = infoCache[url] {
            form.info = cached.info
            form.loadingInfo = false
            form.refining = false
            refreshBadges()
            return
        }

        form.info = nil
        form.loadingInfo = true
        refreshBadges()

        infoTask = Task { [weak self] in
            guard let self else { return }
            // Structured cleanup: always cancel the quick lookup when the full lookup finishes or this task is cancelled!
            let quickTask: Task<Void, Never>? = VidRippaFormat.isYouTube(url) ? Task { [weak self] in
                guard let self else { return }
                guard let info = try? await VidRippaPipeline.fetchInfo(url, quick: true),
                      !Task.isCancelled, self.lookedUp == url, self.form.loadingInfo else { return }
                self.form.info = info
                self.form.loadingInfo = false
                self.form.refining = true
                self.tell(.ready, "Ready: \(mediaStr(info, "title"))")
            } : nil
            defer { quickTask?.cancel() }

            do {
                let info = try await VidRippaPipeline.fetchInfo(url, quick: false)
                quickTask?.cancel()
                self.infoCache[url] = (info, Date())
                guard !Task.isCancelled, self.lookedUp == url else { return }
                let firstResult = self.form.info == nil
                self.form.loadingInfo = false
                self.form.refining = false
                self.form.info = info
                if firstResult { self.tell(.ready, "Ready: \(mediaStr(info, "title"))") }
                if let c = self.form.choice,
                   !self.form.cachedQualityOptions.contains(where: { $0.id == c && !$0.isBest }) {
                    self.form.choice = nil
                }
                self.refreshBadges()
            } catch is CancellationError {
                quickTask?.cancel()
            } catch {
                await quickTask?.value
                guard !Task.isCancelled, self.lookedUp == url else { return }
                self.form.loadingInfo = false
                self.form.refining = false
                if self.form.info == nil {
                    self.form.infoError = "Couldn't read that link: \(error.localizedDescription)"
                    self.tell(.failed, "Couldn't read that link")
                }
                self.refreshBadges()
            }
        }
    }

    /// The details are already on screen while this runs, and keep "—" if it can't be read.
    private func readFrameRate(_ video: MediaJSON) {
        let url = lookedUp, id = mediaStr(video, "format_id")
        guard readingRate != [url, id] else { return }
        readingRate = [url, id]
        rateTask?.cancel()
        rateTask = Task { [weak self] in
            let rate = await VidRippaPipeline.readFrameRate(video)
            guard let self, !Task.isCancelled else { return }
            self.readingRate = []
            guard self.lookedUp == url, var info = self.form.info else { return }
            var rates = info[VidRippaFormat.measuredRates] as? MediaJSON ?? [:]
            rates[id] = rate ?? 0
            info[VidRippaFormat.measuredRates] = rates
            self.infoCache[url]?.info = info
            self.form.info = info
        }
    }

    // MARK: Submission & Execution (with 10Hz progress throttling!)

    func submit() {
        let url = form.url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard url.hasPrefix("http"), form.cachedPlan != nil else {
            form.error = "Paste a video link first."
            return
        }
        var start: Double?, end: Double?
        switch form.clip {
        case nil: break
        case .nothing?:
            form.error = "Say which part to save, or turn off \u{201C}Only part of the video\u{201D}."
            return
        case .wrong(let why)?, .unfinished(let why)?:
            form.error = why
            return
        case .part(let from, let to, _)?: (start, end) = (from, to)
        }
        form.error = ""

        if let dest = readyFolder {
            enqueue(url: url, start: start, end: end, dest: dest)
        } else {
            chooseFolder { [weak self] in
                guard let self, let dest = self.readyFolder else { return }
                self.enqueue(url: url, start: start, end: end, dest: dest)
            }
        }
    }

    func chooseFolder(_ then: @escaping () -> Void) {
        if let folderPicker { folderPicker.makeKeyAndOrderFront(nil); return }
        guard !choosingFolder else { return }
        choosingFolder = true
        Task {
            let start = lastFolder.flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
            let chosen = await host?.choose(ShelfFileRequest(.folder, button: "Save Here", message: "Choose where downloads go", startIn: start))
            choosingFolder = false
            guard let chosen else { return showFolderPanel(then) }
            guard let dest = chosen.first else { return }
            lastFolder = dest
            then()
        }
    }

    private func showFolderPanel(_ then: @escaping () -> Void) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Save Here"
        panel.message = "Choose where downloads go"
        if let f = lastFolder, FileManager.default.fileExists(atPath: f.path) { panel.directoryURL = f }

        folderPicker = panel
        host?.setHold(true)
        let front = NSWorkspace.shared.frontmostApplication
        if let n = host?.activePanelWindow, let screen = host?.activeHostScreen {
            panel.level = NSWindow.Level(rawValue: n.level.rawValue + 1)
            let f = screen.visibleFrame
            panel.setFrameOrigin(NSPoint(x: f.midX - panel.frame.width / 2, y: f.midY - panel.frame.height / 2))
        }
        NSApp.activate(ignoringOtherApps: true)
        panel.begin { [weak self] resp in
            guard let self else { return }
            self.folderPicker = nil
            self.host?.releaseHold(for: resp == .OK ? 2 : 8)
            if resp == .OK, let dest = panel.url {
                self.lastFolder = dest
                then()
            }
            if let front, front != NSRunningApplication.current {
                if #available(macOS 14, *) { NSApp.yieldActivation(to: front) }
                front.activate(options: [])
            }
        }
    }

    private func enqueue(url: String, start: Double?, end: Double?, dest: URL) {
        guard let info = form.info, let plan = form.cachedPlan else {
            form.error = "The video details were lost while choosing a folder. Click Try Again or paste the link again."
            return
        }
        let req = DownloadRequest(url: url, start: start, end: end, dest: dest, info: info, choice: form.choice, editor: form.editor)
        let job = DownloadJob(req, plan)
        form.jobs.append(job)
        form.current = job
        form.hints += 1
        clearForm()
        refreshBadges()

        job.task = Task { [weak self] in
            await self?.runJob(job)
        }
    }

    private final class ProgressThrottle: @unchecked Sendable {
        private let lock = NSLock()
        private var lastEmit = Date.distantPast
        private var lastStage: DownloadStage?

        func shouldEmit(stage: DownloadStage, fraction: Double?) -> Bool {
            lock.lock()
            defer { lock.unlock() }
            let now = Date()
            let stageChanged = lastStage != stage
            let emit = stageChanged || now.timeIntervalSince(lastEmit) >= 0.1 || fraction == 1.0
            if emit {
                lastEmit = now
                lastStage = stage
            }
            return emit
        }
    }

    private func runJob(_ job: DownloadJob) async {
        // Throttle UI progress updates to ~10 Hz (while always flushing stage transitions immediately)
        let throttle = ProgressThrottle()

        do {
            guard await ensureTools(checkUpdates: false) else {
                throw ShelfError("The download tools aren't installed.")
            }
            let out = try await VidRippaPipeline.process(job.req, onTitle: { _ in }, progress: { [weak self] stage, frac, detail in
                guard throttle.shouldEmit(stage: stage, fraction: frac) else { return }

                Task { @MainActor in
                    guard let self, job.isRunning else { return }
                    switch stage {
                    case .info, .download:
                        job.dlFraction = frac
                        job.dlDetail = detail
                        job.status = "Downloading"
                    case .encode, .remux:
                        job.dlFraction = 1
                        job.dlDetail = "Done"
                        job.willEncode = stage == .encode
                        job.stepFraction = frac
                        job.stepDetail = detail
                        job.status = stage == .encode ? "Re-encoding" : "Repackaging"
                    }
                    self.refreshBadges()
                }
            })
            job.state = .done(out)
            if host?.isShelfOpen == false { unseenFile = out }
            tell(.done, "Saved: \(job.plan.title)")
        } catch is CancellationError {
            return
        } catch {
            shelfLog("FAILED: \(error.localizedDescription)", category: "VidRippa")
            job.state = .failed(error.localizedDescription)
            tell(.failed, "Failed: \(job.plan.title)")
        }
        job.task = nil
        form.objectWillChange.send()
        refreshBadges()
    }

    // MARK: Badges & Notifications (uses continuous `overall` progress!)

    private func tell(_ what: ShelfBadge, _ text: String) {
        guard host?.isToolVisible(id) != true else { return }
        newsBadge = what
        refreshBadges()
        host?.notifyClosedShelf(toolID: id, badge: what, message: text)
    }

    func refreshBadges() {
        let running = form.jobs.filter(\.isRunning)
        // Use continuous `overall` progress so the closed notch bar & menu bar never jump backwards to 0% on re-encode!
        let overalls = running.compactMap(\.overall)
        badge = !running.isEmpty
            ? .progress(overalls.isEmpty ? nil : overalls.reduce(0, +) / Double(overalls.count))
            : newsBadge ?? (form.loadingInfo && host?.isShelfOpen == false ? .progress(nil) : nil)

        if running.count > 1 {
            menuBarTitle = "\(running.count) active"
        } else if let p = running.first?.overall {
            menuBarTitle = "\(Int(p * 100))%"
        } else {
            menuBarTitle = running.isEmpty ? nil : "…"
        }
    }

    // MARK: On-Demand Binary Dependencies (yt-dlp, deno, ffmpeg/ffprobe)

    private func ensureTools(checkUpdates: Bool) async -> Bool {
        if let t = toolTask { return await t.value }
        let t = Task { await self.ensureToolsInner(checkUpdates: checkUpdates) }
        toolTask = t
        let ok = await t.value
        toolTask = nil
        return ok
    }

    private func ensureToolsInner(checkUpdates: Bool) async -> Bool {
        var installed: [String: String] = [:]
        var missing: [DependencySpec] = []
        for d in VidRippaDependencies.all {
            if let v = await DependencyManager.installedVersion(d) { installed[d.name] = v }
            else { missing.append(d) }
        }

        if !missing.isEmpty {
            let list = missing.map { "• \($0.name)  (~\($0.approxMB) MB, from \($0.source))" }.joined(separator: "\n")
            let ok = await host?.confirm(
                title: "VidRippa needs to download its media tools",
                message: "\(list)\n\nThey're saved in ~/Library/Application Support/SlopShelf/bin and only downloaded once.",
                confirmTitle: "Download",
                cancelTitle: "Not Now"
            ) ?? false
            guard ok else { return false }

            installing = true
            defer { installing = false }
            showSetupWindow("Downloading tools…")
            for (i, d) in missing.enumerated() {
                menuBarTitle = "Installing \(d.name)…"
                setupProgress.heading = "Downloading tools (\(i + 1) of \(missing.count)): \(d.name)"
                do {
                    let v = try await d.latestVersion()
                    try await d.install(v) { [weak self] label, got, total in
                        Task { @MainActor in self?.updateSetup(label, got, total) }
                    }
                    installed[d.name] = await DependencyManager.installedVersion(d)
                    guard installed[d.name] != nil else { throw ShelfError("\(d.name) installed but won't run") }
                    shelfLog("Installed \(d.name) \(installed[d.name]!)", category: "VidRippa")
                } catch {
                    hideSetupWindow()
                    refreshBadges()
                    host?.alertModal(title: "Couldn't install \(d.name)", message: error.localizedDescription + "\n\nCheck your internet connection and try again.")
                    return false
                }
            }
            hideSetupWindow()
            refreshBadges()
            return true
        }

        guard checkUpdates else { return true }
        lastUpdateCheck = Date()
        form.updateCheck = "Checking…"
        var updates: [PendingUpdate] = []
        var unchecked: [String] = []
        for d in VidRippaDependencies.all {
            guard let have = installed[d.name] else { continue }
            guard let latest = try? await d.latestVersion(), !latest.isEmpty else {
                unchecked.append(d.name)
                continue
            }
            if ShelfVersion.isNewer(latest, than: have) {
                updates.append(PendingUpdate(spec: d, current: have, latest: latest))
            }
        }
        setPendingUpdates(updates)
        updateStatus = ""
        updateFailed = false
        if !unchecked.isEmpty {
            form.updateCheck = "Couldn't check \(unchecked.joined(separator: ", "))"
        } else {
            form.updateCheck = updates.isEmpty ? "Up to date" : "Update found"
        }
        return true
    }

    private func showSetupWindow(_ heading: String) {
        setupProgress.active = true
        if showsSetupWindow { host?.closeShelfNow() }
        setupProgress.heading = heading
        setupProgress.detail = "Connecting…"
        setupProgress.fraction = nil
        guard showsSetupWindow else { return }
        if setupWindow == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: SetupProgressView(m: setupProgress)))
            w.title = "Slop Shelf — VidRippa"
            w.styleMask = [.titled]
            w.isReleasedWhenClosed = false
            w.collectionBehavior = [.moveToActiveSpace]
            setupWindow = w
        }
        setupWindow?.center()
        NSApp.activate(ignoringOtherApps: true)
        setupWindow?.makeKeyAndOrderFront(nil)
    }

    private func updateSetup(_ label: String, _ got: Int64, _ total: Int64) {
        // Reports arrive far faster than anyone can read them
        guard got <= 0 || got >= total || Date().timeIntervalSince(setupShownAt) > 0.1 else { return }
        setupShownAt = Date()
        let mb: (Int64) -> String = { String(format: "%.1f", Double($0) / 1_000_000) }
        if total > 0 {
            setupProgress.fraction = Double(got) / Double(total)
            setupProgress.detail = got >= total ? "Unpacking \(label)…" : "\(label): \(mb(got)) of \(mb(total)) MB"
        } else {
            setupProgress.fraction = nil
            setupProgress.detail = got > 0 ? "\(label): \(mb(got)) MB" : "\(label)…"
        }
    }

    private func hideSetupWindow() {
        setupProgress.active = false
        setupWindow?.orderOut(nil)
    }
}
