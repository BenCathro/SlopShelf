import ShelfCore
import ShelfUI
import XCTest
@testable import VidRippaTool

/// Stream lists copied from what yt-dlp reports for real posts, December 2026.
final class VidRipprSitesTests: XCTestCase {
    private func stream(_ id: String, v: String?, a: String?, _ w: Int = 0, _ h: Int = 0, _ kbps: Double = 0, proto: String = "https") -> MediaJSON {
        var f: MediaJSON = ["format_id": id, "protocol": proto, "ext": "mp4"]
        f["vcodec"] = v ?? NSNull()
        f["acodec"] = a ?? NSNull()
        if w > 0 { f["width"] = w; f["height"] = h }
        if kbps > 0 { f["tbr"] = kbps }
        return f
    }
    private func plan(_ site: String, _ formats: [MediaJSON], extra: MediaJSON = [:]) -> DownloadPlan {
        VidRippaFormat.makePlan(["title": "T", "extractor_key": site, "formats": formats].merging(extra) { $1 }, editor: .finalcut, start: nil, end: nil)
    }
    private func options(_ formats: [MediaJSON]) -> [String] {
        VidRippaFormat.qualityOptions(["formats": formats], editor: .finalcut).map(\.id)
    }

    func testInstagramWithSound() {
        let f = [stream("audio", v: "none", a: "mp4a.40.2", 0, 0, 131), stream("1", v: nil, a: nil),
                 stream("small", v: "avc1.4d401f", a: "none", 504, 896, 953), stream("big", v: "avc1.4d401f", a: "none", 720, 1280, 1795)]
        XCTAssertEqual(VidRippaFormat.pickFormats(f, editor: .finalcut)?.spec, "big+audio")
        XCTAssertEqual(options(f), ["big", "small"])
        let p = plan("Instagram", f)
        XCTAssertFalse(p.silent)
        XCTAssertEqual(p.summary, "720p · H.264")
        XCTAssertTrue(p.action.hasPrefix("Saved exactly as Instagram has it"))
        XCTAssertEqual(p.source.size, "—")
    }

    func testInstagramWithoutSound() {
        let f = [stream("0", v: nil, a: "none"), stream("dash", v: "avc1.42c01f", a: "none", 640, 640, 1088)]
        XCTAssertEqual(VidRippaFormat.pickFormats(f, editor: .finalcut)?.spec, "dash")
        XCTAssertTrue(plan("Instagram", f).silent)
    }

    /// Instagram, TikTok, X and Facebook often list no frame rate.
    func testFrameRateReadFromTheVideo() {
        var video = stream("v", v: "avc1", a: "mp4a.40.2", 720, 1280, 900)
        video["url"] = "https://example.com/v.mp4"
        var info: MediaJSON = ["formats": [video]]
        func missing() -> Bool { VidRippaFormat.missingFrameRate(info, editor: .finalcut, choice: nil) != nil }
        func shown() -> String { VidRippaFormat.makePlan(info, editor: .finalcut, start: nil, end: nil).source.frameRate }
        XCTAssertTrue(missing())
        info[VidRippaFormat.measuredRates] = ["v": 25.0]
        XCTAssertFalse(missing())
        XCTAssertEqual(shown(), "25 fps")
        info[VidRippaFormat.measuredRates] = ["v": 0.0]
        XCTAssertFalse(missing(), "One failed try is enough")
        XCTAssertEqual(shown(), "—")
        video["fps"] = 30
        info = ["formats": [video]]
        XCTAssertFalse(missing())
        XCTAssertEqual(shown(), "30 fps")

        XCTAssertEqual(VidRippaFormat.parseFrameRate("30000/1001\n").map(VidRippaFormat.fpsLabel), "29.97 fps")
        XCTAssertEqual(VidRippaFormat.fpsLabel(29.9999), "30 fps")
        for bad in ["0/0", "", "30", "90000/1"] { XCTAssertNil(VidRippaFormat.parseFrameRate(bad), bad) }
    }

    /// A silent stream must not win over one that may have sound.
    func testPossibleSoundIsLeftToYtDlp() {
        XCTAssertNil(VidRippaFormat.pickFormats([stream("0", v: nil, a: nil), stream("dash", v: "avc1", a: "none", 640, 640, 1088)], editor: .finalcut))
    }

    func testCombinedStreams() {
        let dailymotion = [stream("hls-380", v: "avc1.42001e", a: "mp4a.40.2", 512, 288, 380, proto: "m3u8_native"),
                           stream("hls-1080", v: "avc1.640028", a: "mp4a.40.2", 1920, 1080, 4000, proto: "m3u8_native")]
        XCTAssertEqual(VidRippaFormat.pickFormats(dailymotion, editor: .finalcut)?.spec, "hls-1080")
        XCTAssertEqual(options(dailymotion), ["hls-1080", "hls-380"])

        let tiktok = [stream("h264-0", v: "h264", a: "aac", 576, 1024, 1895), stream("h264-1", v: "h264", a: "aac", 576, 1024, 1895),
                      stream("h265-0", v: "h265", a: "aac", 576, 1024, 668)]
        XCTAssertEqual(options(tiktok).count, 2, "The same video on two servers is listed once")
        XCTAssertFalse(plan("TikTok", [tiktok[2]]).encode, "TikTok's h265 is H.265, which every editor opens")
    }

    func testYouTubeStillPrefersSeparateStreams() {
        let f = [stream("18", v: "avc1", a: "mp4a", 640, 360, 500), stream("96", v: "avc1", a: "mp4a", 1920, 1080, 4100, proto: "m3u8_native"),
                 stream("137", v: "avc1", a: "none", 1920, 1080, 4000), stream("140", v: "none", a: "mp4a", 0, 0, 128), stream("sb0", v: "none", a: "none", proto: "mhtml"),
                 stream("234", v: "none", a: nil, proto: "m3u8_native")]
        XCTAssertEqual(VidRippaFormat.pickFormats(f, editor: .finalcut)?.spec, "137+140")
        // YouTube marks its normal sound below the unnamed kind
        let marked = f.map { mediaStr($0, "format_id") == "140" ? $0.merging(["language_preference": -1]) { $1 } : $0 }
        XCTAssertEqual(VidRippaFormat.pickFormats(marked, editor: .finalcut)?.spec, "137+140")
    }

    func testSoundWithoutACodecName() {
        let ted = [stream("audio-medium", v: "none", a: nil, proto: "m3u8_native"), stream("h264-1200k", v: nil, a: nil),
                   stream("hls-1017", v: "avc1.64001f", a: "none", 854, 480, 1017, proto: "m3u8_native")]
        XCTAssertEqual(VidRippaFormat.pickFormats(ted, editor: .finalcut)?.spec, "hls-1017+audio-medium")
        XCTAssertFalse(plan("TedTalk", ted).silent)
    }

    func testUnknownFormatMakesNoPromises() {
        let p = plan("Generic", [stream("mp4", v: nil, a: nil)], extra: ["webpage_url_domain": "example.com"])
        XCTAssertFalse(p.encode || p.silent)
        XCTAssertTrue(p.unsure)
        XCTAssertEqual(p.headline(.finalcut), "Re-encoded only if Final Cut Pro needs it")
        XCTAssertEqual(p.summary, "Quality not listed by example.com")
        XCTAssertEqual(p.sizeAndLength, "")
    }

    private func pick(_ f: [MediaJSON], _ editor: VideoEditor = .finalcut) -> String? { VidRippaFormat.pickFormats(f, editor: editor)?.spec }
    private func with(_ f: MediaJSON, _ extra: MediaJSON) -> MediaJSON { f.merging(extra) { $1 } }

    /// The order agreed for YouTube: resolution, frame rate, HDR, then bitrate allowing for the codec.
    func testAgreedOrder() {
        let sound = stream("s", v: "none", a: "mp4a.40.2", 0, 0, 128)
        let hd = stream("hd", v: "avc1", a: "none", 1920, 1080, 9000), uhd = stream("uhd", v: "vp9", a: "none", 3840, 2160, 3000)
        XCTAssertEqual(pick([sound, hd, uhd]), "uhd+s")
        XCTAssertEqual(pick([sound, with(hd, ["fps": 25]), with(hd, ["format_id": "smooth", "fps": 50, "tbr": 4000])]), "smooth+s")
        XCTAssertEqual(pick([sound, hd, with(hd, ["format_id": "hdr", "dynamic_range": "HDR10", "tbr": 4000])]), "hdr+s")
        // The low-bitrate AV1 that used to win
        XCTAssertEqual(pick([sound, stream("vp9", v: "vp9", a: "none", 3840, 2160, 18700), stream("av1", v: "av01", a: "none", 3840, 2160, 3100)], .resolve), "vp9+s")
    }

    func testMissingDetails() {
        let sound = stream("s", v: "none", a: "mp4a.40.2", 0, 0, 128)
        let small = stream("small", v: "avc1", a: "none", 1280, 720, 2000), big = stream("big", v: nil, a: "none", 1920, 1080, 5000)
        XCTAssertEqual(pick([sound, small, big]), "big+s", "A version with no codec listed still counts")
        XCTAssertEqual(options([sound, small, big]), ["big", "small"])
        XCTAssertTrue(plan("Generic", [sound, small, big]).unsure)
        XCTAssertEqual(pick([stream("small", v: "avc1", a: "mp4a", 1280, 720, 2000), stream("big", v: nil, a: nil, 1920, 1080, 5000)]), "big")

        let poor = with(stream("poor", v: "avc1", a: "none", 1920, 1080, 1000), ["fps": 30]), rich = stream("rich", v: "avc1", a: "none", 1920, 1080, 6000)
        XCTAssertEqual(pick([sound, poor, rich]), "rich+s", "An unlisted frame rate isn't 0")
        XCTAssertEqual(VidRippaFormat.unlistedRates(["formats": [sound, poor, rich, small]]).map { mediaStr($0, "format_id") }, ["rich"])
        XCTAssertEqual(VidRippaFormat.unlistedRates(["formats": [sound, rich, small]]).count, 0)
        XCTAssertEqual(pick([sound, poor, with(rich, ["fps": 24])]), "poor+s", "A known lower rate still loses")

        let sizes = [with(stream("large", v: "avc1", a: "mp4a", 1920, 1080), ["filesize": 90_000_000]), with(stream("little", v: "avc1", a: "mp4a", 1920, 1080), ["filesize": 10_000_000])]
        let filled = VidRippaFormat.fillBitrates(["duration": 60, "formats": sizes])["formats"] as? [MediaJSON] ?? []
        XCTAssertEqual(mediaNum(filled[0], "tbr"), 12000)
        XCTAssertEqual(pick(filled), "large")
        XCTAssertEqual(pick([stream("first", v: "avc1", a: "mp4a", 1920, 1080), stream("last", v: "avc1", a: "mp4a", 1920, 1080)]), "last", "yt-dlp lists its best last")
    }

    func testCombinedAndSeparateScoredAlike() {
        let sound = stream("s", v: "none", a: "mp4a.40.2", 0, 0, 128), separate = stream("separate", v: "avc1", a: "none", 1920, 1080, 4000)
        func both(_ kbps: Double) -> String? { pick([sound, separate, stream("both", v: "avc1", a: "mp4a.40.2", 1920, 1080, kbps)]) }
        XCTAssertEqual(both(9000), "both")
        XCTAssertEqual(both(4100), "separate+s", "Its extra 100 kb/s is only the sound")
    }

    func testEditingFormatsWinAndStayUntouched() {
        let uhd = stream("uhd", v: "avc1", a: "mp4a.40.2", 3840, 2160, 40000)
        for (codec, name) in [("apch", "ProRes"), ("prores", "ProRes"), ("dnxhd", "DNxHD"), ("AVdh", "DNxHD")] {
            let f = [with(stream("edit", v: codec, a: "pcm_s16le", 1920, 1080, 30000), ["ext": "mxf"]), uhd]
            for editor in VideoEditor.allCases {
                XCTAssertEqual(pick(f, editor), "edit", codec)
                let p = VidRippaFormat.makePlan(["title": "T", "formats": f, "webpage_url_domain": "example.com"], editor: editor, start: nil, end: nil)
                XCTAssertFalse(p.encode)
                XCTAssertEqual(p.source.codec, name)
                XCTAssertEqual(p.output, p.source, "Nothing about the file changes")
            }
        }
    }

    func testLinks() {
        let sure = ["https://youtu.be/abc": "YouTube", "https://www.instagram.com/reel/Chunk8-jurw/?igsh=x": "Instagram", "https://www.instagram.com/someone/reel/abc/": "Instagram",
                    "https://www.tiktok.com/@a/video/123": "TikTok", "https://vm.tiktok.com/ZM123/": "TikTok", "https://www.facebook.com/watch/?v=123": "Facebook",
                    "https://www.facebook.com/share/r/abc/": "Facebook", "https://fb.watch/abc/": "Facebook", "https://vimeo.com/76979871": "Vimeo",
                    "https://www.dailymotion.com/video/x5kesuj": "Dailymotion", "https://v.redd.it/abc": "Reddit"]
        for (link, site) in sure { XCTAssertEqual(VideoSite.link(link), .init(site: site, surelyVideo: true), link) }
        let maybe = ["https://x.com/a/status/1": "X", "https://twitter.com/a/status/1": "X", "https://www.reddit.com/r/a/comments/1/b/": "Reddit", "https://www.instagram.com/p/abc/": "Instagram"]
        for (link, site) in maybe { XCTAssertEqual(VideoSite.link(link), .init(site: site, surelyVideo: false), link) }
        for link in ["https://www.instagram.com/someone/", "https://x.com/someone", "https://www.facebook.com/someone", "https://vimeo.com/features", "https://www.tiktok.com/@a",
                     "https://notvimeo.com/76979871", "https://netflix.com/watch/1", "ftp://vimeo.com/76979871", "vimeo.com/76979871", "hello", ""] {
            XCTAssertNil(VideoSite.link(link), link)
        }
    }

    func testPostsWithSeveralVideos() throws {
        let one: MediaJSON = ["id": "a", "title": "A"]
        XCTAssertEqual(mediaStr(try singleVideo(["_type": "playlist", "epoch": 5, "entries": [one, NSNull()]]), "id"), "a")
        XCTAssertEqual(mediaNum(try singleVideo(["_type": "playlist", "epoch": 5, "entries": [one]]), "epoch"), 5)
        XCTAssertThrowsError(try singleVideo(["_type": "playlist", "entries": [one, one]])) { XCTAssertTrue($0.localizedDescription.contains("2 videos")) }
        XCTAssertThrowsError(try singleVideo(["_type": "playlist", "entries": [Any]()]))
    }
    private func singleVideo(_ info: MediaJSON) throws -> MediaJSON { try VidRippaPipeline.singleVideo(info) }

    /// Two small servers share a port, one on each kind of address, and say which one answered.
    func testRelayUsesOnlyIPv4() async throws {
        let port = Int.random(in: 20_000...60_000), folder = FileManager.default.temporaryDirectory.appendingPathComponent("relay-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let big = String(repeating: "four", count: 1_000_000)
        var servers: [Process] = []
        defer { servers.forEach { $0.terminate() } }
        for (address, text) in ["127.0.0.1": big, "::1": "six"] {
            let site = folder.appendingPathComponent(text.prefix(4) + "")
            try FileManager.default.createDirectory(at: site, withIntermediateDirectories: true)
            try text.write(to: site.appendingPathComponent("a"), atomically: true, encoding: .utf8)
            let server = Process()
            server.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
            server.arguments = ["-m", "http.server", "\(port)", "--bind", address, "-d", site.path]
            server.standardError = FileHandle.nullDevice
            server.standardOutput = FileHandle.nullDevice
            try server.run()
            servers.append(server)
        }
        func fetch(_ host: String, _ extra: [String]) async -> String? {
            try? await ProcessRunner.run(URL(fileURLWithPath: "/usr/bin/curl"), ["-sfg", "--max-time", "10"] + extra + ["http://\(host):\(port)/a"])
        }
        for (host, text) in ["127.0.0.1": big, "[::1]": "six"] {
            for _ in 0..<50 where await fetch(host, []) != text { try await Task.sleep(nanoseconds: 100_000_000) }
        }
        let relay = try await IPv4Relay.start { host, _ in host == "localhost" }
        let through = ["-p", "--proxy", "http://127.0.0.1:\(relay.port)"]
        let direct = await fetch("localhost", ["-6"]), relayed = await fetch("localhost", through), refused = await fetch("127.0.0.1", through)
        XCTAssertEqual(direct, "six")
        XCTAssertTrue(relayed == big, "All 4 MB arrives, from the IPv4 server")
        XCTAssertNil(refused, "Other servers aren't allowed")
        relay.stop()
        try await Task.sleep(nanoseconds: 200_000_000)
        let after = await fetch("localhost", through)
        XCTAssertNil(after, "Nothing is left listening")

        XCTAssertTrue(IPv4Relay.isYouTubeVideoServer("rr5---sn-a.googlevideo.com", 443))
        for (host, port) in [("www.youtube.com", 443), ("evilgooglevideo.com", 443), ("rr5.googlevideo.com", 80), ("googlevideo.com.example.test", 443)] as [(String, UInt16)] {
            XCTAssertFalse(IPv4Relay.isYouTubeVideoServer(host, port), host)
        }
    }

    /// Set VIDRIPPR_BIN to the real tools' folder and VIDRIPPR_PART to a YouTube link. Saves ten seconds of it, then cancels another part.
    func testRealPart() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let bin = env["VIDRIPPR_BIN"], let link = env["VIDRIPPR_PART"] else { throw XCTSkip("Set VIDRIPPR_BIN and VIDRIPPR_PART to run") }
        setenv("SLOPSHELF_BIN", bin, 1)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("part-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let info = try await VidRippaPipeline.fetchInfo(link)
        @Sendable func save(_ start: Double, _ end: Double) async throws -> URL {
            try await VidRippaPipeline.process(DownloadRequest(url: link, start: start, end: end, dest: folder, info: info),
                                               onTitle: { _ in }, progress: { _, _, _ in })
        }
        let file = try await save(60, 70)
        let probe = try await ProcessRunner.run(URL(fileURLWithPath: "\(bin)/ffprobe"), [
            "-v", "error", "-show_entries", "stream=codec_name,height:format=duration", "-of", "csv=p=0", file.path
        ])
        NSLog("REAL PART %@ %@", file.lastPathComponent, probe.replacingOccurrences(of: "\n", with: " "))
        XCTAssertTrue(probe.contains("aac"), probe)
        if let keep = env["VIDRIPPR_KEEP"] { try FileManager.default.copyItem(at: file, to: URL(fileURLWithPath: keep)) }
        let starts = try await ProcessRunner.run(URL(fileURLWithPath: "\(bin)/ffprobe"), ["-v", "error", "-show_entries", "stream=start_time", "-of", "csv=p=0", file.path])
            .split(separator: "\n").compactMap { Double($0) }
        XCTAssertEqual(starts.count, 2)
        XCTAssertLessThan(abs(starts[0] - starts[1]), 0.1, "Picture and sound start together")

        let long = Task { try await save(60, 600) }
        try await Task.sleep(nanoseconds: 3_000_000_000)
        long.cancel()
        let result = await long.result
        XCTAssertThrowsError(try result.get())
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [file.lastPathComponent])
    }

    func testClockFillsFromTheRight() {
        var e = ClockEntry("", places: 4)
        for (key, shown) in [("0", "00:00"), ("1", "00:01"), ("0", "00:10"), ("5", "01:05")] {
            e.edit(to: e.shown + key, fresh: false)
            XCTAssertEqual(e.shown, shown)
        }
        XCTAssertTrue(e.isFull)
        e.edit(to: "01:0", fresh: false)
        XCTAssertEqual(e.shown, "00:10", "Delete goes back a step")
        e.edit(to: "00:10x", fresh: false)
        XCTAssertEqual(e.shown, "00:10", "Letters are ignored")
        for bad in ["-", ".", ":", " ", "🎬", "٣", "é", "abc", "1a2"] {
            e.edit(to: "00:10" + bad, fresh: false)
            XCTAssertEqual(e.shown, "00:10", "\(bad) is ignored")
        }
        e.edit(to: "00:1012345", fresh: false)
        XCTAssertEqual(e.shown, "00:10", "Too long to paste")
        e.edit(to: "00:107", fresh: true)
        XCTAssertEqual(e.shown, "00:07", "Coming back to the box starts again")
        for (paste, shown) in ["1:30": "01:30", "12:05": "12:05", "0130": "01:30", "1.30": "01:30"] {
            var p = ClockEntry("", places: 4)
            p.edit(to: paste, fresh: true)
            XCTAssertEqual(p.shown, shown, paste)
        }
        for (over, shown) in ["0": "00:00", "1:30": "01:30", "7": "00:07"] {
            var p = ClockEntry("0130", places: 4)
            p.edit(to: over, fresh: true)
            XCTAssertEqual(p.shown, shown, "\(over) over the whole time")
        }
        e.edit(to: "", fresh: false)
        XCTAssertEqual(e.shown, "")
        XCTAssertEqual(ClockEntry("10203", places: 6).shown, "01:02:03")
    }

    func testClipTimes() {
        for (typed, seconds) in ["0130": 90.0, "130": 90, "5": 5, "0005": 5, "1000": 600, "6203": 3723, "010203": 3723] {
            XCTAssertEqual(ClipTime(typed).total, seconds, typed)
        }
        XCTAssertNil(ClipTime("").total)
        for s in [0.0, 5, 65, 3600, 7325] { XCTAssertEqual(ClipTime(seconds: s).total, s) }

        func clip(_ from: String, _ to: String, _ length: Double, _ places: Int = 4) -> ClipChoice { ClipChoice(from: ClipTime(from), to: ClipTime(to), length: length, places: places) }
        XCTAssertEqual(clip("", "", 60), .nothing)
        XCTAssertEqual(clip("0130", "0140", 1264), .part(start: 90, end: 100, words: "Saves 1:30 to 1:40, which is 10 seconds"))
        XCTAssertEqual(clip("130", "", 150), .part(start: 90, end: nil, words: "Saves 1:30 to the end, which is 1 minute"))
        XCTAssertEqual(clip("", "0100", 0), .part(start: 0, end: 60, words: "Saves 0:00 to 1:00, which is 1 minute"))
        XCTAssertEqual(clip("010000", "010010", 4000, 6), .part(start: 3600, end: 3610, words: "Saves 1:00:00 to 1:00:10, which is 10 seconds"))
        XCTAssertEqual(clip("0500", "", 245), .wrong("This video is only 4:05 long."))
        XCTAssertEqual(clip("0200", "0100", 245), .wrong("The end has to be after the start."))
        XCTAssertEqual(clip("0200", "01", 245), .unfinished("The end has to be after the start."), "No telling off halfway through typing")
        XCTAssertEqual(clip("0175", "", 245), .wrong("Seconds only go up to 59."))
        XCTAssertEqual(clip("019000", "", 9000, 6), .wrong("Minutes only go up to 59."))
    }

    @MainActor
    func testCopyingTheSameLinkAgainOffersItAgain() {
        let tool = VidRippaTool(), link = "https://www.youtube.com/watch?v=abc"
        let own = NSPasteboard(name: .init("SlopShelfTest-\(UUID().uuidString)"))
        defer { own.releaseGlobally() }
        tool.pasteboard = own
        tool.lastUpdateCheck = Date()
        func copy(_ text: String) { own.clearContents(); own.setString(text, forType: .string) }
        copy(link)
        tool.opened(byHand: false)
        XCTAssertEqual(tool.form.url, link)
        tool.clearForm()
        tool.opened(byHand: false)
        XCTAssertEqual(tool.form.url, "", "Not offered twice for one copy")
        copy(link)
        tool.opened(byHand: false)
        XCTAssertEqual(tool.form.url, link)
        tool.cancelAllWork()
    }

    @MainActor
    func testReportsHideInternetAddresses() {
        let log = """
        [2026-12-23 22:17:22] Opening 'https://rr5.googlevideo.com/videoplayback/id/1/ip/203.0.113.57/sig/abc' for reading
        https://cdn.example.com/v?ip=2001%3Adb8%3A%3A1&x=1 and 2001:db8::1 and 2001:db8:1:2:3:4:5:6 and 198.51.100.4
        proxy http://127.0.0.1:5000, yt-dlp 2026.12.12, ffmpeg 9.1
        """
        let body = FeedbackReporter.buildIssueBody(message: log, includeDiagnostics: false, enabledTools: [])
        for secret in ["203.0.113", "2001", "198.51", "sig/abc"] { XCTAssertFalse(body.contains(secret), body) }
        for kept in ["22:17:22", "googlevideo.com", "127.0.0.1:5000", "2026.12.12", "x=1"] { XCTAssertTrue(body.contains(kept), body) }
    }

    func testLoginMessages() {
        for raw in ["The web client only works when logged-in. Use --cookies", "Account authentication is required. Use --cookies-from-browser"] {
            XCTAssertTrue(VidRippaPipeline.readableError(raw).contains("logged in"), raw)
        }
        XCTAssertTrue(VidRippaPipeline.readableError("Sign in to confirm you’re not a bot. Use --cookies").hasPrefix("YouTube is temporarily"))
        XCTAssertEqual(VidRippaPipeline.readableError("Video unavailable"), "Video unavailable")
        XCTAssertTrue(VidRippaPipeline.readableError("unable to download video data: HTTP Error 403: Forbidden").hasPrefix("The site refused"))
    }

    func testYouTubeUsesIPv4() {
        XCTAssertEqual(VidRippaPipeline.connectionArgs("https://youtu.be/abc"), ["--force-ipv4"])
        XCTAssertEqual(VidRippaPipeline.connectionArgs("https://youtu.be/abc", relayPort: 5).last, "ffmpeg_i:-http_proxy http://127.0.0.1:5")
        XCTAssertEqual(VidRippaPipeline.connectionArgs("https://www.instagram.com/reel/abc/"), [])
    }
}
