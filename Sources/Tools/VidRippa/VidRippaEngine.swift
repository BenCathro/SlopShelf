import Foundation
import ShelfCore
import VideoToolbox

// MARK: - Tuning Constants -------------------------------------------------------

public enum VidRippaSettings {
    public static let encodeQuality = 60          // VideoToolbox quality (1–100, Apple Silicon)
    public static let encodeQualityHDR = 65
    public static let chunksAtOnce = 4            // Concurrent HLS fragments
    public static let sizeLow = 0.5
    public static let sizeHigh = 1.6
    public static let codecEfficiency: [String: Double] = ["h264": 1.0, "hevc": 1.5, "vp9": 1.5, "av1": 2.0]
    public static let remuxBonus = 1.25
    public static let preferHDR = true
    public static let nameSeparator = " - "
    public static let quickClient = "visionos"
    public static let infoCacheMinutes = 240.0
    public static let updateCheckHours = 12.0
    public static let reuseLookupHours = 4.0
}

// MARK: - Dependencies (yt-dlp, deno, ffmpeg/ffprobe) ----------------------------

public enum VidRippaDependencies {
    public static let all: [DependencySpec] = [
        DependencySpec(
            name: "yt-dlp",
            files: ["yt-dlp", "yt-dlp-app/yt-dlp_macos"],
            source: "github.com/yt-dlp/yt-dlp",
            approxMB: 56,
            versionArgs: ["--version"],
            parseVersion: { $0.trimmingCharacters(in: .whitespacesAndNewlines) },
            latestVersion: { try await DependencyManager.githubLatestTag("yt-dlp/yt-dlp") },
            releasePage: { URL(string: "https://github.com/yt-dlp/yt-dlp/releases/tag/\($0)") },
            install: { version, onProgress in
                let zip = try await DependencyManager.download(
                    "https://github.com/yt-dlp/yt-dlp/releases/download/\(version)/yt-dlp_macos.zip",
                    label: "yt-dlp",
                    onProgress: onProgress
                )
                try await installYtdlp(zip: zip, onProgress: onProgress)
            }
        ),
        DependencySpec(
            name: "deno",
            files: ["deno"],
            source: "github.com/denoland/deno",
            approxMB: 40,
            versionArgs: ["--version"],
            parseVersion: { $0.split(separator: " ").dropFirst().first.map(String.init) ?? "" },
            latestVersion: {
                String(try await DependencyManager.githubLatestTag("denoland/deno").drop(while: { $0 == "v" }))
            },
            releasePage: { URL(string: "https://github.com/denoland/deno/releases/tag/v\($0)") },
            install: { version, onProgress in
                let zip = try await DependencyManager.download(
                    "https://github.com/denoland/deno/releases/download/v\(version)/deno-aarch64-apple-darwin.zip",
                    label: "deno",
                    onProgress: onProgress
                )
                try await DependencyManager.installBinaries(from: zip, zipped: true, names: ["deno"])
            }
        ),
        DependencySpec(
            name: "ffmpeg",
            files: ["ffmpeg", "ffprobe"],
            source: "ffmpeg.martin-riedl.de",
            approxMB: 60,
            versionArgs: ["-version"],
            parseVersion: { $0.split(separator: " ").dropFirst(2).first.map { String($0.split(separator: "-")[0]) } ?? "" },
            latestVersion: {
                var req = URLRequest(url: URL(string: "https://ffmpeg.martin-riedl.de/redirect/latest/macos/arm64/release/ffmpeg.zip")!)
                req.setValue("bytes=0-0", forHTTPHeaderField: "Range")
                let (_, resp) = try await DependencyManager.quickSession.data(for: req)
                guard let comp = resp.url?.deletingLastPathComponent().lastPathComponent,
                      let v = comp.split(separator: "_").last else {
                    throw ShelfError("Couldn't read latest ffmpeg version")
                }
                return String(v)
            },
            releasePage: { _ in URL(string: "https://ffmpeg.martin-riedl.de/") },
            install: { _, onProgress in
                for tool in ["ffmpeg", "ffprobe"] {
                    let zip = try await DependencyManager.download(
                        "https://ffmpeg.martin-riedl.de/redirect/latest/macos/arm64/release/\(tool).zip",
                        label: tool,
                        onProgress: onProgress
                    )
                    try await DependencyManager.installBinaries(from: zip, zipped: true, names: [tool])
                }
            }
        )
    ]

    /// Atomically unpacks yt-dlp's onedir build and removes the temporary zip archive.
    private static func installYtdlp(zip: URL, onProgress: @escaping DownloadProgressHandler) async throws {
        let fm = FileManager.default
        defer { try? fm.removeItem(at: zip) }

        try fm.createDirectory(at: ShelfPaths.bin, withIntermediateDirectories: true)
        let staging = ShelfPaths.bin.appendingPathComponent(".yt-dlp-new-\(UUID().uuidString.prefix(6))", isDirectory: true)
        defer { try? fm.removeItem(at: staging) }

        try await ProcessRunner.run(URL(fileURLWithPath: "/usr/bin/ditto"), ["-x", "-k", zip.path, staging.path], logCategory: "VidRippa")
        guard fm.isExecutableFile(atPath: staging.appendingPathComponent("yt-dlp_macos").path) else {
            throw ShelfError("yt-dlp_macos wasn't found in the download")
        }
        _ = try? await ProcessRunner.run(URL(fileURLWithPath: "/usr/bin/xattr"), ["-dr", "com.apple.quarantine", staging.path], logCategory: "VidRippa")

        let target = ShelfPaths.installBinary("yt-dlp-app")
        try DependencyManager.replaceAtomically(destination: target, with: staging)

        let launcher = ShelfPaths.installBinary("yt-dlp")
        let launcherTmp = ShelfPaths.bin.appendingPathComponent(".yt-dlp-launcher-\(UUID().uuidString.prefix(6))")
        try "#!/bin/sh\nexec \"$(dirname \"$0\")/yt-dlp-app/yt-dlp_macos\" \"$@\"\n"
            .write(to: launcherTmp, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: launcherTmp.path)
        try DependencyManager.replaceAtomically(destination: launcher, with: launcherTmp)

        onProgress("yt-dlp (first-run check)", 0, -1)
        _ = try? await ProcessRunner.run(launcher, ["--version"], logCategory: "VidRippa")
    }
}

// MARK: - Hardware Decoders & Editors --------------------------------------------

public enum HardwareDecoders {
    public static let vp9: Bool = check(0x76703039) // 'vp09'
    public static let av1: Bool = check(0x61763031) // 'av01'

    private static func check(_ codec: CMVideoCodecType) -> Bool {
        VTRegisterSupplementalVideoDecoderIfAvailable(codec)
        return VTIsHardwareDecodeSupported(codec)
    }
}

public enum VideoEditor: String, CaseIterable, Identifiable, Sendable {
    case resolve, finalcut, premiere

    public var id: String { rawValue }
    public var name: String {
        switch self {
        case .resolve: return "DaVinci Resolve"
        case .finalcut: return "Final Cut Pro"
        case .premiere: return "Premiere Pro"
        }
    }

    public func reasonToConvert(_ fam: String, vp9HW: Bool = HardwareDecoders.vp9, av1HW: Bool = HardwareDecoders.av1) -> String? {
        if fam == "h264" || fam == "hevc" || VidRippaFormat.isEditingCodec(fam) { return nil }
        let codec = VidRippaFormat.codecLabel(fam)
        guard self == .resolve, fam == "vp9" || fam == "av1" else {
            return "\(name) doesn't support \(codec)"
        }
        if fam == "vp9" ? vp9HW : av1HW { return nil }
        return "this Mac has no hardware decoding for \(codec), so it could play back badly in \(name)"
    }

    public func needsConvert(_ fam: String, vp9HW: Bool = HardwareDecoders.vp9, av1HW: Bool = HardwareDecoders.av1) -> Bool {
        reasonToConvert(fam, vp9HW: vp9HW, av1HW: av1HW) != nil
    }
}

// MARK: - JSON Helpers & Format Selection ----------------------------------------

public typealias MediaJSON = [String: Any]

public func mediaStr(_ d: MediaJSON, _ k: String) -> String { d[k] as? String ?? "" }
public func mediaNum(_ d: MediaJSON, _ k: String) -> Double { (d[k] as? NSNumber)?.doubleValue ?? 0 }

public struct PickedStreams {
    public let video: MediaJSON
    public let audio: MediaJSON?
    public var spec: String { mediaStr(video, "format_id") + (audio.map { "+" + mediaStr($0, "format_id") } ?? "") }
}

public struct MediaSpec: Equatable, Sendable {
    public var resolution = "—", frameRate = "—", codec = "—", colour = "—"
    public var bitrate = "—", audio = "—", container = "—", size = "—"
}

public struct DownloadPlan: Equatable, Sendable {
    public let title: String
    public let channel: String
    public let duration: Double
    public let source: MediaSpec
    public let output: MediaSpec
    public let encode: Bool
    /// The site doesn't say which codec it is, so whether to re-encode is only decided after the download.
    public let unsure: Bool
    public let silent: Bool
    public let site: String
    public let action: String

    public func headline(_ editor: VideoEditor) -> String {
        encode ? "Will be re-encoded once for \(editor.name)"
            : unsure ? "Re-encoded only if \(editor.name) needs it" : "Original quality, no re-encode"
    }
    /// One line for the video's card, leaving out anything the site doesn't tell us.
    public var summary: String {
        let known = [shortResolution(source.resolution), source.frameRate, withoutNote(source.codec)].filter { $0 != "—" }
        return known.isEmpty ? "Quality not listed by \(site)" : known.joined(separator: " · ")
    }
    public var sizeAndLength: String {
        [source.size, duration > 0 ? VidRippaFormat.fmtClock(duration) : "—"].filter { $0 != "—" }.joined(separator: " · ")
    }
}

public struct QualityOption: Identifiable, Equatable, Sendable {
    public let id: String
    public let cells: [String]
    public let isBest: Bool
    public var label: String { cells.filter { !$0.isEmpty }.joined(separator: " · ") }
}

public enum VidRippaFormat {
    public static func codecFamily(_ vcodec: String) -> String {
        let v = vcodec.lowercased()
        if v.hasPrefix("avc") || v == "h264" { return "h264" }
        if v.hasPrefix("hev") || v.hasPrefix("hvc") || v == "hevc" || v == "h265" { return "hevc" }
        if v.hasPrefix("av01") || v == "av1" { return "av1" }
        if v.hasPrefix("vp9") || v.hasPrefix("vp09") { return "vp9" }
        if v.hasPrefix("prores") || v.hasPrefix("apc") || v.hasPrefix("ap4") { return "prores" }
        if v.hasPrefix("dnx") || v.hasPrefix("avd") { return "dnxhd" }
        return v.components(separatedBy: ".").first ?? v
    }

    public static func codecLabel(_ fam: String) -> String {
        ["h264": "H.264 (AVC)", "hevc": "H.265 (HEVC)", "av1": "AV1", "vp9": "VP9", "prores": "ProRes", "dnxhd": "DNxHD"][fam] ?? fam.uppercased()
    }

    public static func fileExt(_ fam: String, convert: Bool) -> String {
        (convert || fam == "h264" || fam == "hevc" || isEditingCodec(fam)) ? "mov" : "mp4"
    }

    /// Made for editing, so always the version to get, and saved exactly as it arrives.
    public static func isEditingCodec(_ fam: String) -> Bool { fam == "prores" || fam == "dnxhd" }

    public static func hasCodec(_ f: MediaJSON, _ key: String) -> Bool {
        !["", "none"].contains(mediaStr(f, key))
    }

    public static func lexLess(_ a: [Double], _ b: [Double]) -> Bool {
        for (x, y) in zip(a, b) where x != y { return x < y }
        return false
    }

    /// The bitrate of the picture alone. A combined stream's total includes its sound, taken to match the separate sound if it isn't listed.
    static func pictureKbps(_ f: MediaJSON, soundKbps: Double) -> Double {
        guard mediaStr(f, "acodec") != "none" else { return videoKbps(f) }
        if mediaNum(f, "vbr") > 0 { return mediaNum(f, "vbr") }
        let sound = mediaNum(f, "abr") > 0 ? mediaNum(f, "abr") : soundKbps
        return max(mediaNum(f, "tbr") - sound, 0)
    }

    /// Resolution, then frame rate, then HDR, then bitrate allowing for the codec. Editing formats beat everything. See docs/DECISIONS.md.
    static func videoRank(_ f: MediaJSON, editor: VideoEditor, unlistedRate: Double, soundKbps: Double) -> [Double] {
        let hdr = !["", "SDR"].contains(mediaStr(f, "dynamic_range"))
        let fam = codecFamily(mediaStr(f, "vcodec"))
        let fps = mediaNum(f, "fps")
        return [
            isEditingCodec(fam) ? 1 : 0,
            mediaNum(f, "height"),
            (fps > 0 ? fps : unlistedRate).rounded(),
            (hdr == VidRippaSettings.preferHDR) ? 1 : 0,
            pictureKbps(f, soundKbps: soundKbps)
                * (VidRippaSettings.codecEfficiency[fam] ?? 1)
                * (editor.needsConvert(fam) ? 1 : VidRippaSettings.remuxBonus)
        ]
    }

    static func isVideo(_ f: MediaJSON) -> Bool {
        // Without a codec or a size there's nothing to compare it by
        (hasCodec(f, "vcodec") || (mediaStr(f, "vcodec").isEmpty && mediaNum(f, "height") > 0))
            && ["https", "http", "m3u8"].contains { mediaStr(f, "protocol").hasPrefix($0) }
    }

    /// Every video on offer, best first.
    public static func videoFormats(_ fmts: [MediaJSON], editor: VideoEditor) -> [MediaJSON] { ranked(fmts, editor: editor).map(\.video) }

    private static func ranked(_ fmts: [MediaJSON], editor: VideoEditor) -> [(video: MediaJSON, rank: [Double])] {
        let videos = fmts.filter(isVideo)
        let soundKbps = bestAudio(fmts).map(audioKbps) ?? 0
        // An unlisted frame rate is unknown, not 0, so it isn't held against a version
        let rates = Dictionary(videos.map { (mediaNum($0, "height"), mediaNum($0, "fps")) }, uniquingKeysWith: max)
        return videos.enumerated().map { i, f in
            (i, f, videoRank(f, editor: editor, unlistedRate: rates[mediaNum(f, "height")] ?? 0, soundKbps: soundKbps))
        }
        // yt-dlp lists the best last, which settles a tie
        .sorted { lexLess($1.2, $0.2) || ($1.2 == $0.2 && $0.0 > $1.0) }
        .map { ($0.1, $0.2) }
    }

    private static func bestAudio(_ fmts: [MediaJSON]) -> MediaJSON? {
        let named = fmts.filter { f in
            hasCodec(f, "acodec") && !hasCodec(f, "vcodec") && !isVideo(f) && !mediaStr(f, "format_id").contains("drc")
        }
        // Some sites only list sound without naming its codec. YouTube lists both kinds, and there the unnamed ones must never win.
        let audios = !named.isEmpty ? named : fmts.filter { mediaStr($0, "vcodec") == "none" && mediaStr($0, "acodec").isEmpty }
        func akey(_ f: MediaJSON) -> [Double] {
            [
                mediaNum(f, "language_preference"),
                mediaStr(f, "acodec").hasPrefix("mp4a") ? 1 : 0,
                max(mediaNum(f, "abr"), mediaNum(f, "tbr"))
            ]
        }
        return audios.max { lexLess(akey($0), akey($1)) }
    }

    public static func pickFormats(_ fmts: [MediaJSON], editor: VideoEditor, choice: String? = nil) -> PickedStreams? {
        let videos = ranked(fmts, editor: editor), sound = bestAudio(fmts)
        // Like yt-dlp, take a stream to have sound unless the site says it doesn't
        func silent(_ f: MediaJSON) -> Bool { mediaStr(f, "acodec") == "none" }
        if let choice, let v = videos.first(where: { mediaStr($0.video, "format_id") == choice })?.video {
            return PickedStreams(video: v, audio: silent(v) ? sound : nil)
        }
        let separate = sound == nil ? nil : videos.first { silent($0.video) }
        let combined = videos.first { !silent($0.video) }
        // Both are scored the same way, and a dead heat goes to the separate streams
        if let combined, separate.map({ lexLess($0.rank, combined.rank) }) ?? true { return PickedStreams(video: combined.video, audio: nil) }
        if let separate { return PickedStreams(video: separate.video, audio: sound) }
        // Nothing listed has sound. If a stream might, leave the choice to yt-dlp instead of saving a silent video.
        let mightHaveSound = fmts.contains { mediaStr($0, "vcodec") != "none" && mediaStr($0, "acodec").isEmpty }
        return mightHaveSound ? nil : videos.first.map { PickedStreams(video: $0.video, audio: nil) }
    }

    /// Works out bitrates the site left out from the file size and length, so versions can be compared.
    static func fillBitrates(_ info: MediaJSON) -> MediaJSON {
        let dur = mediaNum(info, "duration")
        guard dur > 0, let fmts = info["formats"] as? [MediaJSON] else { return info }
        var info = info
        info["formats"] = fmts.map { f -> MediaJSON in
            let size = max(mediaNum(f, "filesize"), mediaNum(f, "filesize_approx"))
            guard size > 0, isVideo(f), videoKbps(f) <= 0 else { return f }
            return f.merging(["tbr": size * 8 / 1000 / dur]) { $1 }
        }
        return info
    }

    /// Versions at the highest resolution with no frame rate, when others there list one. Only then can it change which is best.
    static func unlistedRates(_ info: MediaJSON) -> [MediaJSON] {
        let videos = (info["formats"] as? [MediaJSON] ?? []).filter(isVideo)
        let top = videos.map { mediaNum($0, "height") }.max() ?? 0
        let best = videos.filter { mediaNum($0, "height") == top }
        let missing = best.filter { mediaNum($0, "fps") <= 0 }
        return missing.count == best.count ? [] : Array(missing.prefix(4))
    }

    // MARK: Time Parsing & Formatting

    public static func parseTime(_ s: String) -> Double? {
        let t = s.trimmingCharacters(in: .whitespaces).lowercased()
        if t.isEmpty { return nil }
        if t.contains("h") || t.contains("m") || t.contains("s") {
            var total = 0.0, cur = ""
            for c in t {
                if c.isNumber || c == "." { cur.append(c); continue }
                guard let n = Double(cur) else { return nil }
                switch c {
                case "h": total += n * 3600
                case "m": total += n * 60
                case "s": total += n
                default: return nil
                }
                cur = ""
            }
            if !cur.isEmpty {
                guard let n = Double(cur) else { return nil }
                total += n
            }
            return total
        }
        let parts = t.split(separator: ":").map { Double($0) }
        if parts.isEmpty || parts.count > 3 || parts.contains(where: { $0 == nil }) { return nil }
        return parts.reduce(0) { $0 * 60 + $1! }
    }

    public static func fmtTime(_ s: Double) -> String {
        let i = Int(s.rounded()), h = i / 3600, m = (i % 3600) / 60, sec = i % 60
        return h > 0 ? String(format: "%dh%02dm%02ds", h, m, sec) : String(format: "%dm%02ds", m, sec)
    }

    public static func fmtClock(_ s: Double) -> String {
        let i = Int(s.rounded())
        return i >= 3600
            ? String(format: "%d:%02d:%02d", i / 3600, (i % 3600) / 60, i % 60)
            : String(format: "%d:%02d", i / 60, i % 60)
    }

    public static func startTimeFromURL(_ s: String) -> Double? {
        guard let c = URLComponents(string: s),
              let t = c.queryItems?.first(where: { $0.name == "t" || $0.name == "start" })?.value,
              let secs = parseTime(t) else { return nil }
        return secs
    }

    public static func isYouTube(_ url: String) -> Bool {
        let h = URLComponents(string: url)?.host?.lowercased() ?? ""
        return h == "youtu.be" || h == "youtube.com" || h.hasSuffix(".youtube.com")
    }

    // MARK: Describing Streams

    public static func bitDepth(_ f: MediaJSON) -> Int {
        let vc = mediaStr(f, "vcodec").lowercased()
        let p = vc.split(separator: ".")
        if vc.hasPrefix("av01") || vc.hasPrefix("vp09"), p.count >= 4, let d = Int(p[3]) { return d }
        if vc == "vp9.2" { return 10 }
        if vc.hasPrefix("hvc1") || vc.hasPrefix("hev1"), p.count >= 2, p[1] == "2" { return 10 }
        let dr = mediaStr(f, "dynamic_range")
        return (dr.isEmpty || dr == "SDR") ? 8 : 10
    }

    public static func rangeLabel(_ f: MediaJSON) -> String {
        switch mediaStr(f, "dynamic_range") {
        case "", "SDR": return "SDR · Rec.709"
        case "HDR10": return "HDR10 · PQ · Rec.2020"
        case "HLG": return "HLG · Rec.2020"
        case let other: return other
        }
    }

    public static func resLabel(_ w: Double, _ h: Double) -> String {
        guard w > 0, h > 0 else { return "—" }
        // Upright videos are named by their width, as 1080×1920 is still 1080p
        let long = max(w, h), short = min(w, h)
        let tag = long >= 7600 ? "8K" : long >= 3800 ? "4K" : long >= 2500 ? "2K" : long >= 1900 ? "1080p" : long >= 1270 ? "720p" : "\(Int(short))p"
        return "\(Int(w))×\(Int(h))  (\(tag))"
    }

    public static func fpsLabel(_ f: Double) -> String {
        f <= 0 ? "—" : (abs(f.rounded() - f) < 0.005 ? "\(Int(f.rounded())) fps" : String(format: "%.2f fps", f))
    }

    public static func rateLabel(_ kbps: Double) -> String {
        kbps <= 0 ? "—" : kbps >= 1000 ? String(format: "%.1f Mb/s", kbps / 1000) : "\(Int(kbps)) kb/s"
    }

    public static func sizeLabel(_ bytes: Double) -> String {
        bytes <= 0 ? "—" : bytes >= 1e9 ? String(format: "%.2f GB", bytes / 1e9) : String(format: bytes < 1e7 ? "%.1f MB" : "%.0f MB", bytes / 1e6)
    }

    public static func videoKbps(_ f: MediaJSON) -> Double { max(mediaNum(f, "vbr"), mediaNum(f, "tbr")) }
    public static func audioKbps(_ f: MediaJSON) -> Double { max(mediaNum(f, "abr"), mediaNum(f, "tbr")) }

    public static func streamBytes(_ f: MediaJSON, _ dur: Double, _ kbps: Double) -> Double {
        let s = max(mediaNum(f, "filesize"), mediaNum(f, "filesize_approx"))
        return s > 0 ? s : kbps * 1000 / 8 * dur
    }

    public static func audioName(_ a: MediaJSON) -> String {
        let c = mediaStr(a, "acodec").lowercased()
        return c.hasPrefix("mp4a") ? "AAC" : c.hasPrefix("opus") ? "Opus" : c.uppercased()
    }

    public static func audioLabel(_ a: MediaJSON) -> String {
        var parts = [audioName(a)]
        let abr = audioKbps(a); if abr > 0 { parts.append("\(Int(abr.rounded())) kb/s") }
        let asr = mediaNum(a, "asr"); if asr > 0 { parts.append(String(format: "%g kHz", asr / 1000)) }
        let ch = Int(mediaNum(a, "audio_channels"))
        if ch > 0 { parts.append(ch == 1 ? "mono" : ch == 2 ? "stereo" : "\(ch) ch") }
        return parts.joined(separator: " · ")
    }

    public static func containerLabel(_ f: MediaJSON) -> String {
        let e = mediaStr(f, "ext").uppercased()
        return mediaStr(f, "protocol").hasPrefix("m3u8") ? "\(e) (HLS stream)" : e
    }

    public static func qualityCells(_ f: MediaJSON, dur: Double) -> [String] {
        let hdr = !["", "SDR"].contains(mediaStr(f, "dynamic_range"))
        let k = videoKbps(f), b = streamBytes(f, dur, k), fam = codecFamily(mediaStr(f, "vcodec"))
        let notes = [mediaStr(f, "protocol").hasPrefix("m3u8") ? "HLS" : "", hasCodec(f, "acodec") ? "with audio" : ""]
        return [
            "\(Int(mediaNum(f, "width")))×\(Int(mediaNum(f, "height")))",
            mediaNum(f, "fps") > 0 ? fpsLabel(mediaNum(f, "fps")) : "",
            ["h264": "H.264", "hevc": "H.265", "": "Not listed"][fam] ?? codecLabel(fam),
            (fam.isEmpty || isEditingCodec(fam) ? "" : "\(bitDepth(f))-bit ") + (hdr ? mediaStr(f, "dynamic_range") : "SDR"),
            k > 0 ? rateLabel(k) : "",
            b > 0 ? "≈ " + sizeLabel(b) : "",
            notes.filter { !$0.isEmpty }.joined(separator: ", ")
        ]
    }

    public static func qualityOptions(_ info: MediaJSON, editor: VideoEditor) -> [QualityOption] {
        let fmts = info["formats"] as? [MediaJSON] ?? []
        let dur = mediaNum(info, "duration")
        guard let auto = pickFormats(fmts, editor: editor)?.video else { return [] }
        let best = mediaStr(auto, "format_id")
        // Some sites list the same video several times, once for each server
        var seen: Set<[String]> = []
        return ([auto] + videoFormats(fmts, editor: editor).filter { mediaStr($0, "format_id") != best })
            .filter { seen.insert(qualityCells($0, dur: dur)).inserted }
            .map { QualityOption(id: mediaStr($0, "format_id"), cells: qualityCells($0, dur: dur), isBest: mediaStr($0, "format_id") == best) }
    }

    /// Where frame rates read from the video itself are kept in the details, by format. 0 means it couldn't be read.
    static let measuredRates = "slopshelf_frame_rates"

    /// The picked video, if the site doesn't list its frame rate and nobody has tried reading it yet.
    static func missingFrameRate(_ info: MediaJSON, editor: VideoEditor, choice: String?) -> MediaJSON? {
        let v = pickFormats(info["formats"] as? [MediaJSON] ?? [], editor: editor, choice: choice)?.video ?? info
        guard mediaNum(v, "fps") <= 0, mediaStr(v, "url").hasPrefix("http"),
              (info[measuredRates] as? MediaJSON)?[mediaStr(v, "format_id")] == nil else { return nil }
        return v
    }

    /// Reads ffprobe's "30000/1001".
    static func parseFrameRate(_ text: String) -> Double? {
        let p = text.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "/").compactMap { Double($0) }
        guard p.count == 2, p[1] > 0, (1...480).contains(p[0] / p[1]) else { return nil }
        return p[0] / p[1]
    }

    public static func makePlan(_ info: MediaJSON, editor: VideoEditor, start: Double?, end: Double?, choice: String? = nil) -> DownloadPlan {
        let dur = mediaNum(info, "duration")
        var clip = dur
        if let s = start { clip = max(0, min(end ?? dur, dur > 0 ? dur : .infinity) - s) }
        let frac = dur > 0 ? min(clip / dur, 1) : 1

        let picked = pickFormats(info["formats"] as? [MediaJSON] ?? [], editor: editor, choice: choice)
        let v = picked?.video ?? info
        let a = picked?.audio ?? v
        let separate = picked?.audio != nil
        let fam = codecFamily(mediaStr(v, "vcodec"))
        let unsure = !hasCodec(v, "vcodec")
        let why = unsure ? nil : editor.reasonToConvert(fam), encode = why != nil
        let silent = !separate && mediaStr(v, "acodec") == "none"
        let site = VideoSite.name(info)
        let untouched = isEditingCodec(fam) && !separate
        let ext = untouched ? mediaStr(v, "ext") : fileExt(fam, convert: encode)
        let vk = videoKbps(v)
        let ak = separate ? audioKbps(a) : mediaNum(a, "abr")
        let hasAudio = !["", "none"].contains(mediaStr(a, "acodec"))
        let aac = mediaStr(a, "acodec").hasPrefix("mp4a")
        let depth = bitDepth(v)

        var src = MediaSpec()
        src.resolution = resLabel(mediaNum(v, "width"), mediaNum(v, "height"))
        let measured = mediaNum(info[measuredRates] as? MediaJSON ?? [:], mediaStr(v, "format_id"))
        src.frameRate = fpsLabel(mediaNum(v, "fps") > 0 ? mediaNum(v, "fps") : measured)
        src.codec = unsure ? "—" : codecLabel(fam)
        src.colour = unsure ? "—" : isEditingCodec(fam) ? rangeLabel(v) : "\(depth)-bit · \(rangeLabel(v))"
        src.bitrate = rateLabel(vk)
        src.audio = silent ? "none" : !hasAudio ? "—" : separate ? audioLabel(a) : "\(audioName(a))  (combined with the video)"
        src.container = containerLabel(v) + (separate ? " + \(mediaStr(a, "ext").uppercased())" : "")
        let srcBytes = (streamBytes(v, dur, vk) + (separate ? streamBytes(a, dur, ak) : 0)) * frac
        func about(_ bytes: Double) -> String { bytes > 0 ? "≈ " + sizeLabel(bytes) : "—" }
        src.size = about(srcBytes)

        var out = src
        out.container = unsure ? "—" : ext.uppercased()
        let pcmKbps = (mediaNum(a, "asr") > 0 ? mediaNum(a, "asr") : 48000) * 24 * max(mediaNum(a, "audio_channels"), 2) / 1000
        let outAudioKbps = !hasAudio ? 0 : (aac || ext == "mp4" ? ak : pcmKbps)
        if hasAudio && !unsure && !untouched {
            out.audio = (aac || ext == "mp4") ? "\(src.audio)  (copied)" : "PCM 24-bit  (decoded from \(audioName(a)), no loss)"
        }
        let action: String
        if encode {
            out.codec = "H.265 (HEVC) Main 10"
            out.colour = "10-bit · \(rangeLabel(v))" + (depth < 10 ? "  (from 8-bit)" : "")
            out.bitrate = "varies with the footage"
            out.size = srcBytes <= 0 ? "—" : "roughly \(sizeLabel(srcBytes * VidRippaSettings.sizeLow)) to \(sizeLabel(srcBytes * VidRippaSettings.sizeHigh))"
            action = "Convert once to 10-bit H.265, because \(why!)."
        } else if unsure {
            action = "The site doesn't say which format this is, so VidRippr checks after downloading and only re-encodes if \(editor.name) needs it."
        } else if untouched {
            action = "Saved exactly as \(site) has it. \(codecLabel(fam)) is made for editing, so VidRippr doesn't touch the file."
        } else {
            out.size = srcBytes <= 0 ? "—" : about(srcBytes + (aac || !hasAudio || ext == "mp4" ? 0 : (outAudioKbps - ak) * 1000 / 8 * clip))
            action = "Saved exactly as \(site) has it: no re-encode, no quality loss. \(editor.name) opens \(codecLabel(fam)) directly"
                + (fam == "vp9" || fam == "av1" ? ", and this Mac decodes it in hardware." : ".")
        }

        return DownloadPlan(
            title: info["title"] as? String ?? "Untitled",
            channel: (info["channel"] as? String) ?? (info["uploader"] as? String) ?? "Unknown",
            duration: dur,
            source: src,
            output: out,
            encode: encode,
            unsure: unsure,
            silent: silent,
            site: site,
            action: action
        )
    }

    public static func safeName(_ s: String, limit: Int = 120) -> String {
        var t = s.replacingOccurrences(of: ": ", with: " - ").replacingOccurrences(of: ":", with: "-")
        t = t.replacingOccurrences(of: #"[\\/*?"<>|\n\r\t]+"#, with: " ", options: .regularExpression)
        t = t.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: " ."))
        if t.count > limit { t = String(t.prefix(limit)) }
        while t.utf8.count > limit * 3 / 2 { t.removeLast() }
        t = t.trimmingCharacters(in: CharacterSet(charactersIn: " ."))
        return t.isEmpty ? "video" : t
    }

    /// Distinguishes yt-dlp intermediate stream files (`src.f137.mp4`) from final files like `src.flv`.
    public static func isIntermediateStreamFile(_ filename: String) -> Bool {
        filename.range(of: #"\.f\d+\."#, options: .regularExpression) != nil
    }
}

// MARK: - Download Pipeline ------------------------------------------------------

public struct DownloadRequest {
    public let url: String
    public let start: Double?
    public let end: Double?
    public let dest: URL
    public var info: MediaJSON?
    public var choice: String?
    public var editor: VideoEditor
    /// Names this download's hidden working folder, so it can be found again after a crash.
    let workID = String(UUID().uuidString.prefix(6))

    static func workFolder(in dest: URL, videoID: String, workID: String) -> URL {
        dest.appendingPathComponent(".vidrippa-\(videoID)-\(workID)", isDirectory: true)
    }

    public init(url: String, start: Double?, end: Double?, dest: URL, info: MediaJSON? = nil, choice: String? = nil, editor: VideoEditor = .resolve) {
        self.url = url
        self.start = start
        self.end = end
        self.dest = dest
        self.info = info
        self.choice = choice
        self.editor = editor
    }
}

public enum DownloadStage: Sendable { case info, download, encode, remux }
public typealias PipelineProgress = @Sendable (_ stage: DownloadStage, _ fraction: Double?, _ detail: String) -> Void

/// Serializes hardware VideoToolbox encodes and safely caches available ffmpeg encoders (Swift 6 safe).
public actor EncodeQueue {
    public static let shared = EncodeQueue()
    private var busy = false
    private var waiting: [CheckedContinuation<Void, Never>] = []
    private var encoderOutputCache: String?

    public var isBusy: Bool { busy }

    public func enter() async {
        if !busy { busy = true; return }
        await withCheckedContinuation { waiting.append($0) }
    }

    public func leave() {
        if waiting.isEmpty { busy = false } else { waiting.removeFirst().resume() }
    }

    public func hasEncoder(_ name: String) async -> Bool {
        if encoderOutputCache == nil {
            encoderOutputCache = (try? await ProcessRunner.run(ShelfPaths.binary("ffmpeg"), ["-hide_banner", "-encoders"], logCategory: "VidRippa")) ?? ""
        }
        return encoderOutputCache!.contains(" \(name) ")
    }
}

public enum VidRippaPipeline {
    public static func ytBaseArgs() -> [String] {
        [
            "--no-playlist", "--no-warnings", "--color", "never",
            "--js-runtimes", "deno:" + ShelfPaths.binary("deno").path,
            "--ffmpeg-location", ShelfPaths.binary("ffmpeg").deletingLastPathComponent().path
        ]
    }

    /// YouTube often refuses downloads (403) to IPv6 addresses while allowing the same video over IPv4.
    /// ffmpeg fetches "Only part of the video" itself and has no such switch, so it goes through an `IPv4Relay`.
    static func connectionArgs(_ url: String, relayPort: UInt16? = nil) -> [String] {
        guard VidRippaFormat.isYouTube(url) else { return [] }
        return ["--force-ipv4"] + (relayPort.map { ["--downloader-args", "ffmpeg_i:-http_proxy http://127.0.0.1:\($0)"] } ?? [])
    }
    /// Marks YouTube details looked up over IPv4: their video links only work from the address that asked for them.
    static let lookedUpOverIPv4 = "slopshelf_ipv4"

    public static func readableError(_ msg: String) -> String {
        guard msg.contains("not a bot") else {
            let m = msg.lowercased()
            if ["--cookies", "logged-in", "logged in", "login required", "log in", "authentication is required"].contains(where: m.contains) {
                return "This site only shows this video to people who are logged in, and VidRippr can't log in to sites yet."
            }
            if m.contains("ip address is blocked") {
                return "This site won't show this video to your internet connection. Other videos from the same site may still work."
            }
            if m.contains("http error 403") {
                return "The site refused to send this video (error 403). Try again in a few minutes, or try another quality."
            }
            return msg
        }
        return "YouTube is temporarily refusing requests from your internet connection because there have been too many. "
            + "It isn't a problem with this video. Leave it a few hours before trying again: repeated attempts can make it last longer."
    }

    private final class AtomicStreamCounter: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        func increment() { lock.lock(); count += 1; lock.unlock() }
        var value: Int { lock.lock(); defer { lock.unlock() }; return count }
    }

    public static func fetchInfo(_ url: String, quick: Bool = false) async throws -> MediaJSON {
        let extra = quick ? ["--extractor-args", "youtube:player_client=\(VidRippaSettings.quickClient)"] : []
        let json = try await ProcessRunner.run(
            ShelfPaths.binary("yt-dlp"),
            ytBaseArgs() + connectionArgs(url) + extra + ["-J", url],
            logCategory: "VidRippa",
            errorFormatter: { readableError($0) }
        )
        guard var info = try JSONSerialization.jsonObject(with: Data(json.utf8)) as? MediaJSON else {
            throw ShelfError("Couldn't read video info")
        }
        info = try singleVideo(info)
        info["automatic_captions"] = nil
        if VidRippaFormat.isYouTube(url) { info[lookedUpOverIPv4] = true }
        // Without the length, a part past the end of the video couldn't be refused
        if mediaNum(info, "duration") <= 0, info["is_live"] as? Bool != true,
           let stream = (info["formats"] as? [MediaJSON])?.last(where: VidRippaFormat.isVideo),
           let length = await probe(stream, "format=duration").lazy.compactMap(Double.init).first(where: { $0.isFinite && $0 > 0 }) {
            info["duration"] = length
        }
        return await fillFrameRates(VidRippaFormat.fillBitrates(info))
    }

    private static func fillFrameRates(_ info: MediaJSON) async -> MediaJSON {
        var rates: [String: Double] = [:]
        for f in VidRippaFormat.unlistedRates(info) { rates[mediaStr(f, "format_id")] = await readFrameRate(f) }
        guard !rates.isEmpty else { return info }
        let fmts = (info["formats"] as? [MediaJSON] ?? []).map { f in
            rates[mediaStr(f, "format_id")].map { f.merging(["fps": $0]) { $1 } } ?? f
        }
        return info.merging(["formats": fmts]) { $1 }
    }

    /// Reads the frame rate from the start of the video, for sites that don't list it.
    static func readFrameRate(_ stream: MediaJSON) async -> Double? {
        await probe(stream, "stream=avg_frame_rate").lazy.compactMap(VidRippaFormat.parseFrameRate).first
    }

    /// Asks the video itself for something the site didn't say.
    private static func probe(_ stream: MediaJSON, _ entry: String) async -> [String] {
        let headers = (stream["http_headers"] as? [String: String] ?? [:]).map { "\($0.key): \($0.value)\r\n" }.joined()
        let out = try? await ProcessRunner.run(
            ShelfPaths.binary("ffprobe"),
            ["-v", "error", "-rw_timeout", "8000000"] + (headers.isEmpty ? [] : ["-headers", headers])
                + ["-select_streams", "v:0", "-show_entries", entry, "-of", "default=nw=1:nk=1", mediaStr(stream, "url")],
            logCategory: "VidRippa"
        )
        return out?.split(separator: "\n").map(String.init) ?? []
    }

    /// A post can hold several videos, which yt-dlp describes as a playlist. VidRippr saves one at a time.
    static func singleVideo(_ info: MediaJSON) throws -> MediaJSON {
        guard mediaStr(info, "_type") == "playlist" else { return info }
        let videos = (info["entries"] as? [Any] ?? []).compactMap { $0 as? MediaJSON }
        guard !videos.isEmpty else { throw ShelfError("There's no video at that link.") }
        guard videos.count == 1 else {
            throw ShelfError("That link has \(videos.count) videos, and VidRippr can only save one at a time.")
        }
        // The lookup time is only noted on the outside, and lets the download reuse this lookup
        return videos[0].merging(["epoch": info["epoch"] ?? 0]) { own, _ in own }
    }

    public static func ffmpegTime(_ line: String) -> Double? {
        guard let r = line.range(of: "time=") else { return nil }
        let t = line[r.upperBound...].prefix(while: { $0 != " " })
        return VidRippaFormat.parseTime(String(t))
    }

    public static func moveToFreeName(_ file: URL, in dir: URL, name: String, ext: String) throws -> URL {
        for n in 1...999 {
            let dst = dir.appendingPathComponent(name + (n == 1 ? "" : " \(n)") + "." + ext)
            if FileManager.default.fileExists(atPath: dst.path) { continue }
            do {
                try FileManager.default.moveItem(at: file, to: dst)
                return dst
            } catch CocoaError.fileWriteFileExists {
                continue
            }
        }
        throw ShelfError("Too many files called \(name)")
    }

    public static func process(
        _ req: DownloadRequest,
        onTitle: (String) -> Void,
        progress: @escaping PipelineProgress
    ) async throws -> URL {
        let ytdlp = ShelfPaths.binary("yt-dlp")
        let ffmpeg = ShelfPaths.binary("ffmpeg")
        let ffprobe = ShelfPaths.binary("ffprobe")

        progress(.info, nil, "Reading video info…")
        let info: MediaJSON
        if let cached = req.info { info = cached } else { info = try await fetchInfo(req.url) }

        let title = info["title"] as? String ?? "video"
        let vid = info["id"] as? String ?? "x"
        let channel = (info["channel"] as? String) ?? (info["uploader"] as? String) ?? "Unknown"
        let pageURL = info["webpage_url"] as? String ?? req.url
        let dur = mediaNum(info, "duration")
        onTitle(title)

        let picked = VidRippaFormat.pickFormats(info["formats"] as? [MediaJSON] ?? [], editor: req.editor, choice: req.choice)
        if let c = req.choice, picked.map({ mediaStr($0.video, "format_id") }) != c {
            throw ShelfError("Quality \(c) isn't available for this video")
        }
        let spec = picked?.spec ?? "bv*+ba/b"
        var videoShare = 0.95
        if let v = picked?.video {
            shelfLog("Video: \(mediaStr(v, "format_id")) \(Int(mediaNum(v, "width")))x\(Int(mediaNum(v, "height"))) \(mediaNum(v, "fps"))fps \(mediaStr(v, "dynamic_range")) \(mediaStr(v, "vcodec")) \(VidRippaFormat.videoKbps(v))kbps", category: "VidRippa")
            if let a = picked?.audio {
                shelfLog("Audio: \(mediaStr(a, "format_id")) \(mediaStr(a, "acodec")) \(mediaNum(a, "abr"))kbps", category: "VidRippa")
                let vb = VidRippaFormat.streamBytes(v, dur, VidRippaFormat.videoKbps(v))
                let ab = VidRippaFormat.streamBytes(a, dur, VidRippaFormat.audioKbps(a))
                if vb + ab > 0 { videoShare = vb / (vb + ab) }
            } else {
                videoShare = 1
            }
        }

        var suffix = ""
        if let s = req.start {
            suffix = " (\(VidRippaFormat.fmtTime(s))-\(req.end.map(VidRippaFormat.fmtTime) ?? "end"))"
        }
        let name = "\(VidRippaFormat.safeName(channel, limit: 40))\(VidRippaSettings.nameSeparator)\(VidRippaFormat.safeName(title))\(suffix)"

        let tmp = DownloadRequest.workFolder(in: req.dest, videoID: vid, workID: req.workID)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        let tmpID = await ProcessRegistry.shared.register(tempDir: tmp)
        defer {
            try? FileManager.default.removeItem(at: tmp)
            Task { await ProcessRegistry.shared.unregister(tempDirID: tmpID) }
        }

        // ---- download
        let relay = req.start != nil && VidRippaFormat.isYouTube(req.url) ? try await IPv4Relay.start() : nil
        defer { relay?.stop() }
        var dlArgs = ytBaseArgs() + connectionArgs(req.url, relayPort: relay?.port) + [
            "-f", spec, "--merge-output-format", "mkv", "--no-part", "--newline",
            "--concurrent-fragments", "\(VidRippaSettings.chunksAtOnce)",
            "--progress-template",
            "download:YTG %(progress.downloaded_bytes)s %(progress.total_bytes)s %(progress.total_bytes_estimate)s %(progress.fragment_index)s %(progress.fragment_count)s",
            "-o", tmp.appendingPathComponent("src.%(ext)s").path
        ]

        // Guard clipLen when site doesn't report duration (avoid dividing by 1 and jumping to 100%)
        let clipLen: Double?
        if let s = req.start {
            dlArgs += ["--download-sections", "*\(s)-\(req.end.map { String($0) } ?? "inf")"]
            if let e = req.end, e > s {
                clipLen = e - s
            } else if dur > s {
                clipLen = dur - s
            } else {
                clipLen = nil
            }
        } else {
            clipLen = dur > 0 ? dur : nil
        }

        var source = [req.url]
        if Date().timeIntervalSince1970 - mediaNum(info, "epoch") < VidRippaSettings.reuseLookupHours * 3600,
           !VidRippaFormat.isYouTube(req.url) || info[lookedUpOverIPv4] != nil,
           let data = try? JSONSerialization.data(withJSONObject: info) {
            let f = tmp.appendingPathComponent("info.json")
            try data.write(to: f)
            source = ["--load-info-json", f.path]
        }

        progress(.download, req.start == nil ? 0 : nil, "Starting download…")
        let streamCounter = AtomicStreamCounter()
        let finalVideoShare = videoShare
        let mb: @Sendable (Double) -> String = { String(format: "%.0f", $0 / 1e6) }

        try await ProcessRunner.run(
            ytdlp,
            dlArgs + source,
            logCategory: "VidRippa",
            errorFormatter: {
                req.start != nil && $0.contains("ffmpeg exited")
                    ? "The site refused to send only part of this version. Try another quality, or download the whole video." : readableError($0)
            },
            onErrLine: { line in
                guard req.start != nil, let t = ffmpegTime(line) else { return }
                if let len = clipLen, len > 0 {
                    let f = min(max(t / len, 0), 1)
                    progress(.download, f, "Downloading section: \(Int(f * 100))%")
                } else {
                    progress(.download, nil, "Downloading section: \(VidRippaFormat.fmtClock(t))")
                }
            },
            onLine: { line in
                if line.hasPrefix("[download] Destination:") {
                    streamCounter.increment()
                }
                guard req.start == nil, line.hasPrefix("YTG ") else { return }
                let p = line.split(separator: " ").map { Double($0) }
                guard p.count == 6, let got = p[1] else { return }
                let f: Double
                if let i = p[4], let n = p[5], n > 0 { f = min(i / n, 1) }
                else if let total = p[2] ?? p[3], total > 0 { f = min(got / total, 1) }
                else { return }

                let total: Double
                if let t = p[2], t > 0 { total = t }
                else if p[5] != nil, f > 0.05 { total = got / f }
                else { total = p[3] ?? 0 }

                let curStream = streamCounter.value
                let overall = curStream <= 1 ? f * finalVideoShare : finalVideoShare + f * (1 - finalVideoShare)
                let what = curStream <= 1 ? "Video" : "Audio"
                progress(.download, overall, total > 0 ? "\(what): \(mb(got)) of ~\(mb(total)) MB" : "\(what): \(mb(got)) MB")
            }
        )

        try Task.checkCancellation()

        let files = try FileManager.default.contentsOfDirectory(at: tmp, includingPropertiesForKeys: nil)
        guard let src = files.first(where: {
            $0.lastPathComponent.hasPrefix("src.") && !VidRippaFormat.isIntermediateStreamFile($0.lastPathComponent)
        }) ?? files.first(where: { $0.lastPathComponent != "info.json" }) else {
            throw ShelfError("Download produced no file")
        }

        // ---- probe downloaded streams
        let probeOut = try await ProcessRunner.run(
            ffprobe,
            [
                "-v", "error", "-show_entries",
                "stream=codec_type,codec_name,start_time,bit_rate,color_primaries,color_transfer,color_space,color_range:format=duration,bit_rate",
                "-of", "json", src.path
            ],
            logCategory: "VidRippa"
        )
        let probe = (try JSONSerialization.jsonObject(with: Data(probeOut.utf8)) as? MediaJSON) ?? [:]
        let streams = probe["streams"] as? [MediaJSON] ?? []
        guard let vs = streams.first(where: { mediaStr($0, "codec_type") == "video" }) else {
            throw ShelfError("Downloaded file has no video")
        }
        let audio = streams.first(where: { mediaStr($0, "codec_type") == "audio" })
        let fmt = probe["format"] as? MediaJSON ?? [:]
        let duration = Double(mediaStr(fmt, "duration")) ?? 0
        let fam = VidRippaFormat.codecFamily(mediaStr(vs, "codec_name"))

        // ---- a cut starts at the picture's last keyframe but exactly on time for the sound, so fetch the missing sound
        var sound: URL?
        if let start = req.start, let id = picked?.audio.map({ mediaStr($0, "format_id") }), let audio,
           let late = Double(mediaStr(audio, "start_time")).map({ $0 - (Double(mediaStr(vs, "start_time")) ?? 0) }), late > 0.1 {
            progress(.download, 1, "Matching the sound to the picture")
            do {
                try await ProcessRunner.run(
                    ytdlp,
                    ytBaseArgs() + connectionArgs(req.url, relayPort: relay?.port) + [
                        "-f", id, "--no-part", "--download-sections", "*\(max(start - late, 0))-\(req.end.map { String($0) } ?? "inf")",
                        "-o", tmp.appendingPathComponent("sound.%(ext)s").path
                    ] + source,
                    logCategory: "VidRippa"
                )
                sound = try FileManager.default.contentsOfDirectory(at: tmp, includingPropertiesForKeys: nil).first { $0.lastPathComponent.hasPrefix("sound.") }
            } catch {
                try Task.checkCancellation()
                shelfLog("Kept the sound that starts \(late)s late: \(error.localizedDescription)", category: "VidRippa")
            }
        }

        // ---- editing formats are kept byte for byte, unless picture and sound had to be joined
        let joined = src.pathExtension == "mkv" && (picked == nil || picked?.audio != nil)
        if VidRippaFormat.isEditingCodec(fam), !joined {
            shelfLog("\(fam): saved untouched", category: "VidRippa")
            return try moveToFreeName(src, in: req.dest, name: name, ext: src.pathExtension)
        }

        // ---- repackage or 10-bit H.265 re-encode
        var cmd = [
            "-hide_banner", "-y", "-nostats", "-progress", "pipe:1", "-i", src.path
        ] + (sound.map { ["-i", $0.path] } ?? []) + [
            "-map", "0:v:0", "-map", sound == nil ? "0:a:0?" : "1:a:0", "-map_metadata", "-1",
            "-metadata", "title=\(title)",
            "-metadata", "comment=Source: \(channel) — \(pageURL)"
        ]
        let stage: DownloadStage
        let convert = req.editor.needsConvert(fam)
        let ext = VidRippaFormat.fileExt(fam, convert: convert)
        let made = tmp.appendingPathComponent("out." + ext)
        shelfLog("Editor: \(req.editor.name), \(fam) → \(convert ? "convert" : "repackage") (.\(ext)); HW VP9=\(HardwareDecoders.vp9) AV1=\(HardwareDecoders.av1)", category: "VidRippa")

        if convert {
            if await EncodeQueue.shared.isBusy {
                progress(.encode, 0, "Waiting for another re-encode to finish…")
            }
            await EncodeQueue.shared.enter()
        }
        defer { if convert { Task { await EncodeQueue.shared.leave() } } }

        try Task.checkCancellation()

        if !convert {
            stage = .remux
            cmd += ["-c:v", "copy"]
            if fam == "hevc" { cmd += ["-tag:v", "hvc1"] }
        } else {
            stage = .encode
            if await EncodeQueue.shared.hasEncoder("hevc_videotoolbox") {
                cmd += ["-c:v", "hevc_videotoolbox", "-profile:v", "main10", "-pix_fmt", "p010le", "-allow_sw", "0"]
                let hdr = ["smpte2084", "arib-std-b67"].contains(mediaStr(vs, "color_transfer"))
                cmd += ["-q:v", "\(hdr ? VidRippaSettings.encodeQualityHDR : VidRippaSettings.encodeQuality)"]
            } else {
                cmd += ["-c:v", "libx265", "-preset", "medium", "-crf", "14", "-pix_fmt", "yuv420p10le", "-x265-params", "log-level=error"]
            }
            cmd += ["-tag:v", "hvc1"]
            for (k, flag) in [("color_primaries", "-color_primaries"), ("color_transfer", "-color_trc"),
                              ("color_space", "-colorspace"), ("color_range", "-color_range")] {
                let v = mediaStr(vs, k)
                if !v.isEmpty && v != "unknown" { cmd += [flag, v] }
            }
        }

        if let a = audio {
            let ac = mediaStr(a, "codec_name")
            cmd += ac == "aac" || (VidRippaFormat.isEditingCodec(fam) && ac.hasPrefix("pcm_")) ? ["-c:a", "copy"]
                : (ext == "mp4" && ac == "opus") ? ["-c:a", "copy"]
                : ["-c:a", "pcm_s24le"]
        }
        cmd += ["-movflags", "+faststart", made.path]

        let verb = stage == .encode ? "Re-encoding" : "Repackaging"
        progress(stage, 0, "\(verb)…")
        try await ProcessRunner.run(ffmpeg, cmd, logCategory: "VidRippa", onLine: { line in
            if line.hasPrefix("out_time_us="), duration > 0, let us = Double(line.dropFirst(12)) {
                let f = min(max(us, 0) / 1_000_000 / duration, 1)
                progress(stage, f, "\(verb): \(Int(f * 100))%")
            }
        })

        try Task.checkCancellation()

        let out = try moveToFreeName(made, in: req.dest, name: name, ext: ext)
        let sizeMB = ((try? FileManager.default.attributesOfItem(atPath: out.path)[.size] as? Int) ?? 0) / 1_000_000
        shelfLog("Done: \(out.lastPathComponent) (\(sizeMB) MB)", category: "VidRippa")
        return out
    }
}
