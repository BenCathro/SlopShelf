import AppKit
import ShelfCore
import ShelfUI
import SwiftUI

let VID_RED = Color(red: 1, green: 0, blue: 0.2)
let HINT_DOWNLOADS = 3

// MARK: - VidRippa Logo ----------------------------------------------------------

public struct VLogo: Shape {
    public init() {}
    public func path(in r: CGRect) -> Path {
        let w = min(r.width, r.height) * 0.17
        var p = Path()
        p.move(to: CGPoint(x: r.minX + w / 2, y: r.minY + w / 2))
        p.addLine(to: CGPoint(x: r.midX, y: r.minY + r.height * 0.70))
        p.addLine(to: CGPoint(x: r.maxX - w / 2, y: r.minY + w / 2))
        var q = p.strokedPath(StrokeStyle(lineWidth: w, lineCap: .round, lineJoin: .round))
        var b = Path()
        b.move(to: CGPoint(x: r.minX + r.width * 0.14, y: r.maxY - w / 2))
        b.addLine(to: CGPoint(x: r.maxX - r.width * 0.14, y: r.maxY - w / 2))
        q.addPath(b.strokedPath(StrokeStyle(lineWidth: w, lineCap: .round)))
        return q
    }
}

// MARK: - Quality Dropdown (AppKit columns, held with @StateObject) --------------

@MainActor
final class QualityMenuController: NSObject, ObservableObject {
    let anchor = NSView()
    private var pick: (QualityOption) -> Void = { _ in }
    private var options: [QualityOption] = []

    func show(_ all: [QualityOption], choice: String?, pick: @escaping (QualityOption) -> Void) {
        self.pick = pick
        build(all, choice: choice).popUp(
            positioning: nil,
            at: NSPoint(x: 0, y: anchor.isFlipped ? anchor.bounds.maxY + 4 : -4),
            in: anchor
        )
    }

    private func build(_ all: [QualityOption], choice: String?) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.appearance = NSAppearance(named: .darkAqua)
        guard let top = all.first(where: { $0.id == choice }) ?? all.first(where: \.isBest) else { return menu }
        options = [top] + all.filter { $0.id != top.id }
        let style = columns(options)
        for (i, o) in options.enumerated() {
            let item = NSMenuItem(title: o.label, action: #selector(chosen(_:)), keyEquivalent: "")
            item.target = self
            item.tag = i
            item.attributedTitle = NSAttributedString(
                string: o.cells.joined(separator: "\t"),
                attributes: [.font: font(selected: i == 0), .paragraphStyle: style]
            )
            item.image = mark(i == 0)
            item.setAccessibilityLabel(o.label + (i == 0 ? ", selected" : ""))
            menu.addItem(item)
            if i == 0 && options.count > 1 { menu.addItem(.separator()) }
        }
        return menu
    }

    @objc private func chosen(_ item: NSMenuItem) {
        guard options.indices.contains(item.tag) else { return }
        pick(options[item.tag])
    }

    private func font(selected: Bool) -> NSFont {
        .monospacedDigitSystemFont(ofSize: 13, weight: selected ? .bold : .regular)
    }

    private func columns(_ all: [QualityOption]) -> NSParagraphStyle {
        let widths = (0..<(all.first?.cells.count ?? 0)).map { c in
            all.map { ceil(($0.cells[c] as NSString).size(withAttributes: [.font: font(selected: true)]).width) }.max() ?? 0
        }
        let rightAligned: Set = [1, 4, 5], gap: CGFloat = 16
        var x: CGFloat = 0, stops: [NSTextTab] = []
        for (c, w) in widths.enumerated() {
            if c > 0 {
                stops.append(NSTextTab(
                    textAlignment: rightAligned.contains(c) ? .right : .left,
                    location: rightAligned.contains(c) ? x + w : x
                ))
            }
            x += w + (w > 0 ? gap : 1)
        }
        let p = NSMutableParagraphStyle()
        p.tabStops = stops
        return p
    }

    private func mark(_ selected: Bool) -> NSImage {
        let size = NSSize(width: 16, height: 16)
        let tick = selected ? NSImage(systemSymbolName: "checkmark.circle.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 14, weight: .bold).applying(.init(paletteColors: [.white, .systemBlue]))) : nil
        let i = NSImage(size: size, flipped: false) { r in
            if let t = tick {
                t.draw(in: NSRect(x: r.midX - t.size.width / 2, y: r.midY - t.size.height / 2, width: t.size.width, height: t.size.height))
            }
            return true
        }
        i.isTemplate = false
        return i
    }
}

private struct MenuAnchor: NSViewRepresentable {
    let view: NSView
    func makeNSView(context: Context) -> NSView { view }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

private struct QualityButton: View {
    let title: String
    let options: [QualityOption]
    @Binding var choice: String?
    @StateObject private var menu = QualityMenuController()

    var body: some View {
        Button {
            menu.show(options, choice: choice) { choice = $0.isBest ? nil : $0.id }
        } label: {
            ShelfCapsuleLabel(title: title)
        }
        .buttonStyle(.plain)
        .background(MenuAnchor(view: menu.anchor))
        .fixedSize()
        .help("Quality")
        .accessibilityLabel("Quality: \(title)")
    }
}

// MARK: - Thumbnail & Card Helpers -----------------------------------------------

func thumbnailURL(_ info: MediaJSON) -> URL? {
    if mediaStr(info, "extractor_key").lowercased() == "youtube", !mediaStr(info, "id").isEmpty {
        return URL(string: "https://i.ytimg.com/vi/\(mediaStr(info, "id"))/mqdefault.jpg")
    }
    return URL(string: mediaStr(info, "thumbnail")).flatMap { $0.scheme == "https" ? $0 : nil }
}

private struct VideoThumbnail: View {
    let info: MediaJSON?
    var body: some View {
        AsyncImage(url: info.flatMap(thumbnailURL)) { img in
            img.resizable().aspectRatio(contentMode: .fill)
        } placeholder: {
            ZStack { Color.white.opacity(0.1); Image(systemName: "film").foregroundColor(.secondary) }
        }
        .frame(width: 112, height: 63)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .accessibilityHidden(true)
    }
}

func shortResolution(_ s: String) -> String {
    guard let a = s.lastIndex(of: "("), let b = s.lastIndex(of: ")"), a < b else { return s }
    return String(s[s.index(after: a)..<b])
}

func withoutNote(_ s: String) -> String {
    s.range(of: " (").map { String(s[..<$0.lowerBound]).trimmingCharacters(in: .whitespaces) } ?? s
}

func shortAudio(_ s: String) -> String {
    withoutNote(s).components(separatedBy: " · ").filter { !$0.hasSuffix("kHz") }.joined(separator: " · ")
}

private struct VideoCard<Details: View, Buttons: View>: View {
    let info: MediaJSON?
    let plan: DownloadPlan
    @ViewBuilder var details: () -> Details
    @ViewBuilder var buttons: () -> Buttons

    var body: some View {
        HStack(spacing: 12) {
            VideoThumbnail(info: info)
            VStack(alignment: .leading, spacing: 2) {
                Text(plan.title)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(2)
                    .help(plan.title)
                    .fixedSize(horizontal: false, vertical: true)
                Text(plan.channel)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                details()
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            buttons()
        }
    }
}

private struct DownloadControls: View {
    let folder: String
    var onClear: () -> Void
    var onDownload: () -> Void
    var onFolder: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 0) {
                ShelfRoundButton(symbol: "xmark", name: "Clear this video", action: onClear)
                Spacer(minLength: 8)
                ShelfRoundButton(symbol: "arrow.down", name: "Download", tint: .blue, action: onDownload)
                    .keyboardShortcut(.defaultAction)
            }
            Button(action: onFolder) {
                HStack(spacing: 4) {
                    Image(systemName: "folder").font(.system(size: 10, weight: .semibold)).foregroundColor(.secondary)
                    Text(folder.isEmpty ? "Save to…" : folder).lineLimit(1).allowsTightening(true).truncationMode(.tail)
                }
                .font(.system(size: 11, weight: .medium)).foregroundColor(.white)
                .padding(.horizontal, 6).frame(maxWidth: .infinity).frame(height: 24)
                .shelfGlass(Capsule()).contentShape(Capsule())
            }
            .buttonStyle(ShelfPressStyle())
            .help(folder.isEmpty ? "Choose where to save" : "Saves to \(folder). Click to change.")
            .accessibilityLabel(folder.isEmpty ? "Choose where to save" : "Saves to \(folder). Change folder")
        }
        .frame(width: 96)
    }
}

// MARK: - Main VidRippa Form View ------------------------------------------------

struct VidRippaView: View {
    @State private var toMoves = 0
    @ObservedObject var m: VidRippaModel
    var onClear: () -> Void
    var onDownload: () -> Void
    var onFolder: () -> Void
    var onLookUp: () -> Void
    var onNext: () -> Void
    var onCancel: (DownloadJob) -> Void
    var onRetry: (DownloadJob) -> Void
    var onDismiss: (DownloadJob) -> Void
    var onShowFile: (URL) -> Void
    var onReportError: (String) -> Void

    var body: some View {
        VStack(spacing: 10) {
            if m.askEditor {
                editorQuestion
            } else if let job = m.current {
                JobCardView(
                    job: job,
                    onNext: onNext,
                    onCancel: { onCancel(job) },
                    onRetry: { onRetry(job) },
                    onDismiss: { onDismiss(job) },
                    onShowFile: onShowFile,
                    onReportError: onReportError
                )
            } else if let info = m.info, let plan = m.cachedPlan {
                detailsView(info, plan)
            } else {
                linkBar
            }

            if !m.askEditor {
                ForEach(m.backgroundJobs) { job in
                    JobRowView(
                        job: job,
                        onCancel: { onCancel(job) },
                        onRetry: { onRetry(job) },
                        onDismiss: { onDismiss(job) },
                        onShowFile: onShowFile
                    )
                }
            }
        }
        .multilineTextAlignment(.center)
        .padding(ShelfTheme.bodyInsets)
        .frame(width: ShelfSizeClass.standard.width)
    }

    private var editorQuestion: some View {
        VStack(spacing: 10) {
            Text("Where do you edit?").font(.system(size: 15, weight: .semibold))
            HStack(spacing: 8) {
                ForEach(VideoEditor.allCases) { ed in
                    Button {
                        m.editor = ed
                        m.askEditor = false
                    } label: {
                        Text(ed.name)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(.white)
                            .padding(.horizontal, 12).frame(height: 32)
                            .shelfGlass(Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(ShelfPressStyle())
                }
            }
            Text("You can change this for any video.")
                .font(.system(size: 11))
                .foregroundColor(.secondary)
        }
    }

    private var linkBar: some View {
        VStack(spacing: 12) {
            TextField("", text: $m.url, prompt: Text("Paste Vid Link Here").foregroundColor(.gray))
                .textFieldStyle(.plain)
                .font(.system(size: 13, weight: .medium))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 16).frame(height: 36)
                .shelfGlass(Capsule())
                .accessibilityLabel("Video link")

            if m.loadingInfo {
                ProgressView().controlSize(.small).accessibilityLabel("Checking the link")
            } else if !m.infoError.isEmpty {
                ShelfErrorBanner(
                    m.infoError,
                    onDismiss: { m.infoError = "" },
                    onReport: { onReportError(m.infoError) }
                )
                if m.url.trimmingCharacters(in: .whitespaces).hasPrefix("http") {
                    HStack(spacing: 14) {
                        ShelfRoundButton(symbol: "xmark", name: "Clear", action: onClear)
                        ShelfRoundButton(symbol: "arrow.clockwise", name: "Try again", action: onLookUp)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func detailsView(_ info: MediaJSON, _ p: DownloadPlan) -> some View {
        VideoCard(info: info, plan: p) {
            Text(p.summary)
                .font(.system(size: 11.5, weight: .medium)).lineLimit(1)
            Text(p.sizeAndLength)
                .font(.system(size: 11.5, weight: .medium)).lineLimit(1)
        } buttons: {
            DownloadControls(folder: m.folder, onClear: onClear, onDownload: onDownload, onFolder: onFolder)
        }

        VStack(spacing: 3) {
            Text(p.headline(m.editor))
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(p.encode || p.unsure ? .orange : .green)
                .help(p.action)
            if p.silent {
                Text("This video has no sound on \(p.site)")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.orange)
            }
            if m.hints < HINT_DOWNLOADS && !m.more {
                Text("Hit the arrow below for more options")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
            }
        }

        if !m.error.isEmpty {
            ShelfErrorBanner(m.error, onDismiss: { m.error = "" })
        }

        if m.more {
            optionsView(p).transition(.opacity)
        }

        Button { withAnimation(.easeInOut(duration: 0.2)) { m.more.toggle() } } label: {
            Image(systemName: "chevron.down")
                .font(.system(size: 12, weight: .bold))
                .foregroundColor(.secondary)
                .rotationEffect(.degrees(m.more ? 180 : 0))
                .frame(maxWidth: .infinity).frame(height: 18)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(m.more ? "Fewer options" : "More options")
        .accessibilityLabel(m.more ? "Fewer options" : "More options")
        .padding(.bottom, -6)
    }

    private func optionsView(_ p: DownloadPlan) -> some View {
        VStack(spacing: 12) {
            VStack(spacing: 4) {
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
            HStack(spacing: 8) {
                ShelfCapsuleMenu(title: m.editor.name, name: "Editing in") {
                    Picker("Editing in", selection: $m.editor) {
                        ForEach(VideoEditor.allCases) { Text($0.name).tag($0) }
                    }
                    .pickerStyle(.inline)
                }
                QualityButton(
                    title: m.choice == nil ? "Best quality" : pickedName(p),
                    options: m.cachedQualityOptions,
                    choice: $m.choice
                )
            }
            if m.refining {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini)
                    Text("Checking for more versions").font(.system(size: 11)).foregroundColor(.secondary)
                }
            }
            HStack(spacing: 8) {
                Toggle("Only part of the video", isOn: $m.partial)
                    .toggleStyle(ShelfSwitchStyle())
                    .font(.system(size: 12, weight: .medium))
            }
            if m.partial {
                HStack(spacing: 8) {
                    timeBox("From", "0000", $m.start.digits)
                    timeBox("To", ClipTime(seconds: m.videoLength).digits, $m.end.digits)
                }
                switch m.clip {
                case .part(_, _, let words)?: Text(words).font(.system(size: 12, weight: .semibold))
                case .wrong(let why)?: Text(why).font(.system(size: 12, weight: .semibold)).foregroundColor(.orange)
                default: Text("Numbers fill in from the right: 0130 is 1 minute 30").font(.system(size: 12)).foregroundColor(.secondary)
                }
                Text("Cuts land on keyframes, so it may start a few seconds early.")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
            }
        }
        .padding(.top, 4)
    }

    private func pickedName(_ p: DownloadPlan) -> String {
        [shortResolution(p.source.resolution), withoutNote(p.source.codec), p.source.bitrate].joined(separator: " · ")
    }

    private func timeBox(_ name: String, _ blank: String, _ digits: Binding<String>) -> some View {
        HStack(spacing: 6) {
            Text(name).font(.system(size: 12, weight: .medium))
            ShelfClockField("\(name) time", digits: digits, places: m.clockPlaces, blank: ClipTime(blank).clock(m.clockPlaces),
                            cursorMoves: name == "To" ? toMoves : 0) {
                if name == "From" { toMoves += 1 }
                return name == "From"
            }
                .frame(width: 70).padding(.horizontal, 11).frame(height: 26)
                .shelfGlass(Capsule())
        }
    }

    private func compare(_ a: String, _ label: String, _ b: String, heading: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(a).multilineTextAlignment(.trailing).frame(maxWidth: .infinity, alignment: .trailing)
            Text(label).foregroundColor(.secondary).frame(width: 66)
            Text(b).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                .foregroundColor(heading || a == b ? .white : ShelfTheme.highlightBlue)
        }
        .font(.system(size: 11.5, weight: heading ? .semibold : .medium))
        .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - Job Cards & Rows (with Cancel support!) --------------------------------

private struct JobCardView: View {
    @ObservedObject var job: DownloadJob
    var onNext: () -> Void
    var onCancel: () -> Void
    var onRetry: () -> Void
    var onDismiss: () -> Void
    var onShowFile: (URL) -> Void
    var onReportError: (String) -> Void

    var body: some View {
        VideoCard(info: job.req.info, plan: job.plan) {
            switch job.state {
            case .running:
                Text(job.statusLine)
                    .font(.system(size: 11.5, weight: .medium))
                    .monospacedDigit()
                    .lineLimit(1)
                    .help(job.stepDetail.isEmpty ? job.dlDetail : job.stepDetail)
                if let f = job.overall {
                    ProgressView(value: f).tint(.blue)
                } else {
                    ProgressView().progressViewStyle(.linear)
                }
            case .done(let u):
                Label("Saved to \(u.deletingLastPathComponent().lastPathComponent)", systemImage: "checkmark.circle.fill")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundColor(.green)
                    .lineLimit(1)
            case .failed:
                Label("Download failed", systemImage: "exclamationmark.circle.fill")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundColor(ShelfTheme.errorCoral)
            }
        } buttons: {
            HStack(spacing: 8) {
                switch job.state {
                case .running:
                    ShelfRoundButton(symbol: "xmark", name: "Cancel download", action: onCancel)
                    ShelfRoundButton(symbol: "plus", name: "Download another (this one carries on)", action: onNext)
                case .done(let u):
                    ShelfRoundButton(symbol: "folder", name: "Show in Finder") { onShowFile(u) }
                    ShelfRoundButton(symbol: "plus", name: "Download another", tint: .blue, action: onNext)
                        .keyboardShortcut(.defaultAction)
                case .failed:
                    ShelfRoundButton(symbol: "xmark", name: "Dismiss", action: onDismiss)
                    ShelfRoundButton(symbol: "arrow.clockwise", name: "Try another quality", tint: .blue, action: onRetry)
                        .keyboardShortcut(.defaultAction)
                }
            }
        }

        if case .failed(let e) = job.state {
            ShelfErrorBanner(e, onDismiss: onDismiss, onReport: { onReportError(e) })
        }
    }
}

private struct JobRowView: View {
    @ObservedObject var job: DownloadJob
    var onCancel: () -> Void
    var onRetry: () -> Void
    var onDismiss: () -> Void
    var onShowFile: (URL) -> Void

    var body: some View {
        HStack(spacing: 8) {
            switch job.state {
            case .running: ShelfBadgeView(badge: .progress(job.overall)).frame(width: 18)
            case .done: ShelfBadgeView(badge: .done).frame(width: 18)
            case .failed: ShelfBadgeView(badge: .failed).frame(width: 18)
            }
            Text(job.plan.title).font(.system(size: 12, weight: .medium)).lineLimit(1)
            Spacer(minLength: 8)
            switch job.state {
            case .running:
                Text(job.statusLine).font(.system(size: 11)).foregroundColor(.secondary).monospacedDigit()
                smallButton("xmark", "Cancel download", action: onCancel)
            case .done(let u):
                smallButton("folder", "Show in Finder") { onShowFile(u) }
                smallButton("xmark", "Dismiss finished download", action: onDismiss)
            case .failed(let e):
                smallButton("arrow.clockwise", "Try another quality. \(e)", action: onRetry)
                smallButton("xmark", "Dismiss failed download", action: onDismiss)
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 30)
        .background(Capsule().fill(ShelfTheme.rowFill))
    }

    private func smallButton(_ symbol: String, _ name: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11.5, weight: .semibold))
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(name)
        .accessibilityLabel(name)
    }
}

// MARK: - VidRippa Tool-Specific Settings ----------------------------------------

struct VidRippaSettingsSection: View {
    @ObservedObject var model: VidRippaModel
    var onChooseFolder: () -> Void
    var onCheckTools: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ShelfSettingsRow("Default Editor") {
                ShelfCapsuleMenu(title: model.editor.name, name: "Default Editor") {
                    Picker("Default Editor", selection: $model.editor) {
                        ForEach(VideoEditor.allCases) { Text($0.name).tag($0) }
                    }
                    .pickerStyle(.inline)
                }
            }
            ShelfSettingsRow("Download Location") {
                ShelfCapsuleButton(
                    model.folder.isEmpty ? "Choose…" : model.folder,
                    symbol: "folder",
                    action: onChooseFolder
                )
                .help("Choose download folder")
            }
            ShelfSettingsRow("Check for Updates", detail: model.updateCheck) {
                ShelfSymbolButton(
                    symbol: "arrow.triangle.2.circlepath",
                    tooltip: "Check for yt-dlp, deno & ffmpeg updates",
                    action: onCheckTools
                )
            }
        }
    }
}

// MARK: - Tool Setup Progress Window ---------------------------------------------

@MainActor
final class SetupProgressModel: ObservableObject {
    @Published var active = false
    @Published var heading = ""
    @Published var detail = ""
    @Published var fraction: Double?
}

struct SetupProgressView: View {
    @ObservedObject var m: SetupProgressModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(m.heading).font(.headline)
            if let f = m.fraction {
                ProgressView(value: f)
            } else {
                ProgressView().progressViewStyle(.linear)
            }
            Text(m.detail).font(.callout).foregroundColor(.secondary).monospacedDigit()
        }
        .padding(20)
        .frame(width: 400)
    }
}
