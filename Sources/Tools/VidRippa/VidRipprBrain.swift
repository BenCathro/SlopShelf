import BrainBridge
import Combine
import Foundation
import ShelfCore
import SlopKit

/// VidRippr running outside the shelf.
public final class VidRipprBrain: ToolBrain {
    /// Kept between sleeps. Without it every wake would offer the same copied link and look for updates again.
    private struct Remembered: Codable, Equatable {
        struct Update: Codable, Equatable { var name, current, latest: String }
        var clipSeen = -1, lastUpdateCheck = Date.distantPast
        var updates: [Update] = []
        /// Newest first. Optional so notes saved before this existed can still be read.
        var past: [PastDownload]?
    }

    public let tool = VidRippaTool()
    public let host = BrainHost()
    @Saved("notes") private var remembered = Remembered()
    private var records: DownloadRecords?
    private var showsPast = false
    private var m: VidRippaModel { tool.form }

    public init() {}

    public var model: AnyPublisher<Void, Never> {
        Publishers.Merge(tool.form.objectWillChange, tool.setupProgress.objectWillChange).eraseToAnyPublisher()
    }
    public var hasSomethingToKeep: Bool {
        !m.jobs.isEmpty || !m.url.isEmpty || m.loadingInfo || m.refining || tool.toolTask != nil
    }
    public var filesToReveal: [String] { tool.unseenFile.map { [$0.path] } ?? [] }
    public func badgeClicked() { tool.sawNews() }

    public func started() {
        tool.showsSetupWindow = false
        tool.clipSeen = remembered.clipSeen
        tool.lastUpdateCheck = remembered.lastUpdateCheck
        tool.setPendingUpdates(remembered.updates.compactMap { u in
            VidRippaDependencies.all.first { $0.name == u.name }.map { .init(spec: $0, current: u.current, latest: u.latest) }
        })
        startTool()

        let records = DownloadRecords(folder.appendingPathComponent("Downloads", isDirectory: true))
        self.records = records
        // Anything still recorded was cut short by a crash
        for job in records.takeInterrupted() {
            job.state = .failed("VidRippr stopped before this finished, so nothing was saved. Try again to restart it.")
            m.jobs.append(job)
            m.current = job
        }
    }
    public func opened() {
        host.opened(self)
        changed()
    }
    /// A finished download has been seen by now, so next time starts afresh.
    public func closed() {
        showsPast = false
        if case .done? = m.current?.state { m.current = nil }
        host.closed(self)
        changed()
        redraw()
    }
    public func changed() {
        var past = self.past
        for job in m.jobs {
            guard case .done(let file) = job.state, !past.contains(where: { $0.id == job.id }) else { continue }
            past.insert(PastDownload(job, file: file), at: 0)
        }
        // Once it's off the main card, a finished download lives only in the list
        if m.jobs.contains(where: { isDone($0) && $0 !== m.current }) { m.jobs.removeAll { isDone($0) && $0 !== m.current } }
        let now = Remembered(clipSeen: tool.clipSeen, lastUpdateCheck: tool.lastUpdateCheck,
                             updates: tool.pendingUpdates.map { .init(name: $0.spec.name, current: $0.current, latest: $0.latest) },
                             past: Array(past.prefix(PastDownload.most)))
        if now != remembered { remembered = now }
        records?.keep(m.jobs.filter(\.isRunning))
    }
    public func stopping() {
        stopTool()
        records?.keep([])
    }

    private var past: [PastDownload] { remembered.past ?? [] }
    private func isDone(_ job: DownloadJob) -> Bool { if case .done = job.state { return true } else { return false } }

    // MARK: Screen

    public var accepts: Set<SlopInput> { [.urls] }

    public var body: [UI] {
        if m.askEditor {
            editorQuestion
        } else {
            if tool.setupProgress.active { setup }
            if let job = m.current {
                card(job)
            } else if let info = m.info, let plan = m.cachedPlan {
                details(info, plan)
            } else {
                linkBar
            }
            ForEach(m.backgroundJobs, key: \.id.uuidString) { row($0) }
            pastDownloads
        }
    }

    @UIBuilder private var editorQuestion: [UI] {
        Text("Where do you edit?").style(.title).size(15)
        Row {
            ForEach(VideoEditor.allCases, key: \.rawValue) { editor in
                Button(editor.name) {
                    self.m.editor = editor
                    self.m.askEditor = false
                }
            }
        }
        Text("You can change this for any video.").style(.caption)
    }

    @UIBuilder private var setup: [UI] {
        let p = tool.setupProgress
        Card(spacing: 6) {
            Text(p.heading).bold()
            ProgressBar(p.fraction)
            Text(p.detail).style(.caption)
        }
    }

    @UIBuilder private var linkBar: [UI] {
        TextBox("Paste Vid Link Here", m.url) { self.m.url = $0 }.size(36).aligned(.centre)
        if m.loadingInfo {
            Progress(nil).help("Checking the link")
        } else if !m.infoError.isEmpty {
            Banner(m.infoError, tone: .error, onDismiss: { self.m.infoError = "" }).onReport { self.report(self.m.infoError) }
            if m.url.trimmingCharacters(in: .whitespaces).hasPrefix("http") {
                Row(spacing: 14) {
                    IconButton("xmark", "Clear") { self.tool.clearForm() }.size(36)
                    IconButton("arrow.clockwise", "Try again") { self.tool.lookUp(self.m.url, force: true) }.size(36)
                }
            }
        }
    }

    private func video(_ info: MediaJSON?, _ plan: DownloadPlan, @UIBuilder details: () -> [UI], @UIBuilder buttons: () -> [UI]) -> UI {
        Row(spacing: 12) {
            Picture(info.flatMap(thumbnailURL)?.absoluteString ?? "").size(63).width(112)
            Column(spacing: 2, align: .leading) {
                Text(plan.title).style(.title).size(13).lines(2).help(plan.title)
                Text(plan.channel).size(11.5).tint(.grey).lines(1)
                details()
            }
            buttons()
        }
    }

    @UIBuilder private func details(_ info: MediaJSON, _ p: DownloadPlan) -> [UI] {
        video(info, p) {
            Text(p.summary).size(11.5).lines(1)
            if !p.sizeAndLength.isEmpty { Text(p.sizeAndLength).size(11.5).lines(1) }
        } buttons: {
            Column(spacing: 8) {
                Row(spacing: 0) {
                    IconButton("xmark", "Clear this video") { self.tool.clearForm() }.size(36)
                    Spacer()
                    IconButton("arrow.down", "Download") { self.tool.submit() }.size(36).tint(.blue).returnKey()
                }
                Button(m.folder.isEmpty ? "Save to…" : m.folder, symbol: "folder") { self.tool.chooseFolder {} }.width(96)
                    .help(m.folder.isEmpty ? "Choose where to save" : "Saves to \(m.folder). Click to change.")
            }.width(96)
        }
        Column(spacing: 3) {
            Text(p.headline(m.editor)).size(12).bold().tint(p.encode || p.unsure ? .orange : .green).help(p.action)
            if p.silent { Text("This video has no sound on \(p.site)").size(12).bold().tint(.orange) }
            if m.hints < HINT_DOWNLOADS && !m.more { Text("Hit the arrow below for more options").style(.caption) }
        }
        if !m.error.isEmpty { Banner(m.error, tone: .error, onDismiss: { self.m.error = "" }) }
        if m.more { options(p) } else { clipWords }
        Row { Spacer(); Symbol(m.more ? "chevron.up" : "chevron.down").size(12).tint(.grey); Spacer() }
            .onTap { self.m.more.toggle() }.help(m.more ? "Fewer options" : "More options")
    }

    private func options(_ p: DownloadPlan) -> UI {
        Column(spacing: 12) {
            Column(spacing: 4) {
                compare(p.site == "the site" ? "Original" : p.site, "", "Your file", heading: true)
                compare(p.source.resolution, "Resolution", p.output.resolution)
                compare(p.source.frameRate, "Frame rate", p.output.frameRate)
                compare(withoutNote(p.source.codec), "Codec", withoutNote(p.output.codec))
                compare(p.source.colour, "Colour", withoutNote(p.output.colour))
                compare(p.source.bitrate, "Bitrate", p.output.bitrate)
                compare(shortAudio(p.source.audio), "Audio", shortAudio(p.output.audio))
                compare(p.source.container, "File type", p.output.container)
                compare(p.source.size, m.partial ? "Size (part)" : "Size", p.output.size)
            }
            Row {
                editorMenu("Editing in")
                ColumnChoice("Quality", title: m.choice == nil ? "Best quality" : pickedName(p),
                             m.cachedQualityOptions.map { ($0.id, $0.label, $0.cells) },
                             selected: m.choice ?? m.cachedQualityOptions.first(where: \.isBest)?.id) { id in
                    self.m.choice = self.m.cachedQualityOptions.contains { $0.id == id && $0.isBest } ? nil : id
                }
            }
            if m.refining {
                Row(spacing: 6) { Progress(nil); Text("Checking for more versions").style(.caption) }
            }
            Toggle("Only part of the video", m.partial) { self.m.partial = $0 }
            if m.partial {
                Row(spacing: 8) {
                    Text("From").size(12).bold()
                    timeBox("From", m.start, blank: "0000") { self.m.start = $0 }
                    Text("To").size(12).bold()
                    timeBox("To", m.end, blank: m.videoLength > 0 ? ClipTime(seconds: m.videoLength).digits : "0000") { self.m.end = $0 }
                }
                Column(spacing: 3) {
                    clipWords
                    Text("Cuts land on keyframes, so it may start a few seconds early.").style(.caption)
                }
            }
        }
    }
    /// Says back what the times mean, so minutes typed as seconds stand out.
    @UIBuilder private var clipWords: [UI] {
        switch m.clip {
        case .part(_, _, let words)?: Text(words).size(12).bold()
        case .wrong(let why)?: Text(why).size(12).bold().tint(.orange)
        case .nothing?, .unfinished?: Text("Numbers fill in from the right: 0130 is 1 minute 30").size(12).tint(.grey)
        case nil: [UI]()
        }
    }
    private func timeBox(_ name: String, _ time: ClipTime, blank: String, set: @escaping (ClipTime) -> Void) -> UI {
        TextBox(ClipTime(blank).clock(m.clockPlaces), time.digits) { set(ClipTime($0)) }.clock(digits: m.clockPlaces).size(26).width(92)
            .help("\(name) time")
    }
    private func compare(_ a: String, _ label: String, _ b: String, heading: Bool = false) -> UI {
        Row {
            Text(a).size(11.5).bold(heading).fill(.trailing)
            Text(label).size(11.5).tint(.grey).width(66)
            Text(b).size(11.5).bold(heading).tint(heading || a == b ? nil : .blue).fill()
        }
    }
    private func pickedName(_ p: DownloadPlan) -> String {
        [shortResolution(p.source.resolution), withoutNote(p.source.codec), p.source.bitrate].filter { $0 != "—" }.joined(separator: " · ")
    }
    private func editorMenu(_ name: String) -> UI {
        Choice(name, VideoEditor.allCases.map(\.name), selected: m.editor.name) { chosen in
            if let editor = VideoEditor.allCases.first(where: { $0.name == chosen }) { self.m.editor = editor }
        }
    }

    // MARK: Downloads

    @UIBuilder private func card(_ job: DownloadJob) -> [UI] {
        video(job.req.info, job.plan) {
            switch job.state {
            case .running:
                Text(job.statusLine).size(11.5).lines(1).help(job.stepDetail.isEmpty ? job.dlDetail : job.stepDetail)
                ProgressBar(job.overall)
            case .done(let file):
                Row(spacing: 4) {
                    Symbol("checkmark.circle.fill").size(11.5).tint(.green)
                    Text("Saved to \(file.deletingLastPathComponent().lastPathComponent)").size(11.5).bold().tint(.green).lines(1)
                }
            case .failed:
                Row(spacing: 4) {
                    Symbol("exclamationmark.circle.fill").size(11.5).tint(.red)
                    Text("Download failed").size(11.5).bold().tint(.red)
                }
            }
        } buttons: {
            switch job.state {
            case .running:
                IconButton("xmark", "Cancel download") { self.tool.cancelJob(job) }.size(36)
                IconButton("plus", "Download another (this one carries on)") { self.tool.nextDownload() }.size(36)
            case .done(let file):
                IconButton("folder", "Show in Finder") { self.reveal([file.path]) }.size(36)
                IconButton("plus", "Download another") { self.tool.nextDownload() }.size(36).tint(.blue).returnKey()
            case .failed:
                IconButton("xmark", "Dismiss") { self.tool.dismiss(job) }.size(36)
                IconButton("arrow.clockwise", "Try another quality") { self.tool.retry(job) }.size(36).tint(.blue).returnKey()
            }
        }
        if case .failed(let why) = job.state {
            Banner(why, tone: .error, onDismiss: { self.tool.dismiss(job) }).onReport { self.report(why) }
        }
    }

    private func row(_ job: DownloadJob) -> UI {
        Card {
            Row {
                switch job.state {
                case .running: Status(BrainHost.badge(.progress(job.overall)))
                case .done: Status(BrainHost.badge(.done))
                case .failed: Status(BrainHost.badge(.failed))
                }
                Text(job.plan.title).size(12).lines(1)
                Spacer()
                switch job.state {
                case .running:
                    Text(job.statusLine).style(.number).size(11).tint(.grey)
                    IconButton("xmark", "Cancel download") { self.tool.cancelJob(job) }.plain().tint(.white)
                case .done(let file):
                    IconButton("folder", "Show in Finder") { self.reveal([file.path]) }.plain().tint(.white)
                    IconButton("xmark", "Dismiss finished download") { self.tool.dismiss(job) }.plain().tint(.white)
                case .failed(let why):
                    IconButton("arrow.clockwise", "Try another quality. \(why)") { self.tool.retry(job) }.plain().tint(.white)
                    IconButton("xmark", "Dismiss failed download") { self.tool.dismiss(job) }.plain().tint(.white)
                }
            }
            if case .failed(let why) = job.state { Text(why).size(11).tint(.red).lines(3).help(why) }
        }.compact()
    }

    @UIBuilder private var pastDownloads: [UI] {
        // The one on the main card isn't past yet
        let shown = past.filter { $0.id != m.current?.id }
        if !shown.isEmpty {
            Column(spacing: 6, align: .leading) {
                Row(spacing: 6) {
                    Symbol("clock.arrow.circlepath").size(11).tint(.grey)
                    Text("Past Downloads").size(11.5).bold()
                    Text("(\(shown.count))").style(.caption).size(10.5)
                    Symbol(showsPast ? "chevron.down" : "chevron.right").size(9.5).tint(.grey)
                    Spacer()
                }.onTap { self.showsPast.toggle(); self.redraw() }.help(showsPast ? "Hide past downloads" : "Show past downloads")
                if showsPast {
                    ScrollList(height: min(Double(shown.count) * 39, 212)) { ForEach(shown, key: \.id.uuidString) { pastRow($0) } }
                }
            }
        }
    }
    private func pastRow(_ p: PastDownload) -> UI {
        let exists = p.exists
        return Card {
            Row {
                Text(p.title).size(12).lines(1).tint(exists ? nil : .grey).help(exists ? p.title : "\(p.title)\nThis file has been moved or deleted.")
                if let part = p.part { Text(part).style(.number).size(11).tint(.grey) }
                Spacer()
                IconButton("folder", exists ? "Show in Finder" : "This file has been moved or deleted") { self.reveal([p.path]) }.plain().tint(.white).disabled(!exists)
                IconButton("xmark", "Remove from this list (keeps the file)") { self.forget { $0.id == p.id } }.plain().tint(.white)
            }
        }.compact()
    }
    private func forget(_ which: (PastDownload) -> Bool) {
        remembered.past = past.filter { !which($0) }
        redraw()
    }

    private func report(_ error: String) { feedback("VidRippa error", "Error encountered:\n```\n\(error)\n```") }

    // MARK: Settings and menu bar

    public var settings: [UI] {
        SettingRow("Default Editor") { editorMenu("Default Editor") }
        SettingRow("Download Location") {
            Button(m.folder.isEmpty ? "Choose…" : m.folder, symbol: "folder") { self.tool.chooseFolder {} }.help("Choose download folder")
        }
        SettingRow("Check for Updates", detail: m.updateCheck) {
            IconButton("arrow.triangle.2.circlepath", "Check for yt-dlp, deno & ffmpeg updates") { self.tool.checkToolUpdates() }
        }
    }

    public var menuBar: [UI] {
        Button("VidRippa: Download Video…") {
            self.m.current = nil
            self.showTool()
        }.shortcut("d")
        ForEach(m.jobs.reversed(), key: \.id.uuidString) { job in
            let title = job.plan.title.count > 42 ? String(job.plan.title.prefix(41)) + "…" : job.plan.title
            switch job.state {
            case .running:
                Button("⏳ \(title) — \(job.status)\(job.overall.map { " \(Int($0 * 100))%" } ?? "")") {
                    self.m.current = job
                    self.showTool()
                }
            case .done(let file): Button("✅ \(title)") { self.reveal([file.path]) }.help("Show in Finder")
            case .failed(let why): Button("❌ \(title) — \(why.prefix(60))") { self.feedback("VidRippa download failed", why) }
            }
        }
        ForEach(past.filter { p in !m.jobs.contains { $0.id == p.id } }, key: \.id.uuidString) { p in
            Button("✅ \(p.title.count > 42 ? String(p.title.prefix(41)) + "…" : p.title)") { self.reveal([p.path]) }.help("Show in Finder")
        }
        if !past.isEmpty || m.jobs.contains(where: { !$0.isRunning }) {
            Button("Clear Finished Downloads") {
                self.m.jobs.removeAll { !$0.isRunning }
                if self.m.current?.isRunning == false { self.m.current = nil }
                self.forget { _ in true }
                self.tool.refreshBadges()
            }
        }
        if let last = tool.lastFolder { Button("Open VidRippa Folder") { self.open(last.path) } }
        Button("Check for VidRippr Updates…") {
            self.showSettings()
            self.tool.checkToolUpdates()
        }
    }
}

/// Notes each running download on disk, so one cut short by a crash can be reported, retried and tidied up.
@MainActor
final class DownloadRecords {
    private let folder: URL
    private var kept: Set<UUID> = []

    init(_ folder: URL) {
        self.folder = folder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    func keep(_ running: [DownloadJob]) {
        let now = Set(running.map(\.id))
        guard now != kept else { return }
        for job in running where !kept.contains(job.id) { write(job) }
        for id in kept.subtracting(now) { try? FileManager.default.removeItem(at: file(id)) }
        kept = now
    }

    private func file(_ id: UUID) -> URL { folder.appendingPathComponent("\(id.uuidString).json") }

    private func write(_ job: DownloadJob) {
        let r = job.req, info = r.info ?? [:]
        var note: [String: Any] = ["url": r.url, "dest": r.dest.path, "info": info, "editor": r.editor.rawValue, "workID": r.workID]
        note["start"] = r.start
        note["end"] = r.end
        note["choice"] = r.choice
        guard JSONSerialization.isValidJSONObject(note), let data = try? JSONSerialization.data(withJSONObject: note) else { return }
        try? data.write(to: file(job.id), options: .atomic)
    }

    /// Reads and forgets the downloads that never finished, and removes their hidden working folders.
    func takeInterrupted() -> [DownloadJob] {
        let fm = FileManager.default
        return ((try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == "json" }.compactMap { file in
            defer { try? fm.removeItem(at: file) }
            guard let data = try? Data(contentsOf: file), let note = try? JSONSerialization.jsonObject(with: data) as? MediaJSON,
                  let info = note["info"] as? MediaJSON, let editor = VideoEditor(rawValue: mediaStr(note, "editor")),
                  !mediaStr(note, "dest").isEmpty, !mediaStr(note, "workID").isEmpty else { return nil }
            let dest = URL(fileURLWithPath: mediaStr(note, "dest")), choice = note["choice"] as? String
            let start = note["start"] as? Double, end = note["end"] as? Double
            let work = DownloadRequest.workFolder(in: dest, videoID: info["id"] as? String ?? "x", workID: mediaStr(note, "workID"))
            try? fm.removeItem(at: work)
            // Something that was still being stopped may have written one last file
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { try? fm.removeItem(at: work) }
            return DownloadJob(
                DownloadRequest(url: mediaStr(note, "url"), start: start, end: end, dest: dest, info: info, choice: choice, editor: editor),
                VidRippaFormat.makePlan(info, editor: editor, start: start, end: end, choice: choice)
            )
        }
    }
}
