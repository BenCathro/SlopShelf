import AppKit
import Foundation
import ShelfCore

// MARK: - Playback State Model ---------------------------------------------------

public enum YTMusicSource: Equatable, Sendable {
    case none
    case desktopApp(port: Int)
    case browser(name: String, bundleID: String, jsEnabled: Bool)

    public var displayName: String {
        switch self {
        case .none: return "Not Connected"
        case .desktopApp: return "YT Music App"
        case .browser(let name, _, _): return name
        }
    }
}

public struct YTMusicTrack: Equatable, Sendable {
    public var title: String
    public var artist: String
    public var album: String
    public var artworkURL: URL?
    public var isPlaying: Bool
    public var elapsed: Double
    public var duration: Double
    public var isLiked: Bool
    public var source: YTMusicSource
    public var jsPermissionHint: String?
    /// What YouTube says when it refuses to play the song, such as asking you to sign in.
    public var playbackProblem: String?

    public init(
        title: String = "",
        artist: String = "",
        album: String = "",
        artworkURL: URL? = nil,
        isPlaying: Bool = false,
        elapsed: Double = 0,
        duration: Double = 0,
        isLiked: Bool = false,
        source: YTMusicSource = .none,
        jsPermissionHint: String? = nil,
        playbackProblem: String? = nil
    ) {
        self.title = title
        self.artist = artist
        self.album = album
        self.artworkURL = artworkURL
        self.isPlaying = isPlaying
        self.elapsed = elapsed
        self.duration = duration
        self.isLiked = isLiked
        self.source = source
        self.jsPermissionHint = jsPermissionHint
        self.playbackProblem = playbackProblem
    }

    public var hasTrack: Bool { !title.isEmpty }
}

// MARK: - YT Music Multi-Backend Controller --------------------------------------

/// Queries & controls YouTube Music cleanly on macOS 13–26 without private MediaRemote APIs:
/// 1. YouTube Music Desktop App local API (th-ch/youtube-music / Pear Desktop on port 26538)
/// 2. Running Chromium/Safari browser tabs hosting `music.youtube.com` (never launches closed browsers!)
/// 3. Hardware media key fallback when JS Apple Events aren't enabled yet.
public enum YTMusicBackend {
    private static let localSession: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 0.8
        c.timeoutIntervalForResource = 1.2
        return URLSession(configuration: c)
    }()

    private struct BrowserSpec {
        let name: String
        let bundleID: String
        let appName: String
        let isSafari: Bool
    }

    private static let supportedBrowsers: [BrowserSpec] = [
        BrowserSpec(name: "Chrome", bundleID: "com.google.Chrome", appName: "Google Chrome", isSafari: false),
        BrowserSpec(name: "Arc", bundleID: "company.thebrowser.Browser", appName: "Arc", isSafari: false),
        BrowserSpec(name: "Brave", bundleID: "com.brave.Browser", appName: "Brave Browser", isSafari: false),
        BrowserSpec(name: "Edge", bundleID: "com.microsoft.edgemac", appName: "Microsoft Edge", isSafari: false),
        BrowserSpec(name: "Vivaldi", bundleID: "com.vivaldi.Vivaldi", appName: "Vivaldi", isSafari: false),
        BrowserSpec(name: "Safari", bundleID: "com.apple.Safari", appName: "Safari", isSafari: true)
    ]

    /// Polls active YT Music sources without ever launching closed apps.
    public static func fetchCurrentTrack() async -> YTMusicTrack {
        // 1. Check th-ch/youtube-music / Pear Desktop local API first (zero permissions needed!)
        if let desktopTrack = await fetchDesktopAPI(port: 26538) {
            return desktopTrack
        }

        // 2. Check only ALREADY-RUNNING browsers for a `music.youtube.com` tab
        let runningBundleIDs = await MainActor.run {
            Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        }

        for browser in supportedBrowsers where runningBundleIDs.contains(browser.bundleID) {
            if let track = await queryBrowser(browser) {
                return track
            }
        }

        return YTMusicTrack()
    }

    public enum Command: String, Sendable {
        case togglePlay, next, previous, toggleLike, focus
    }

    public static func send(_ command: Command, to source: YTMusicSource) async {
        switch source {
        case .desktopApp(let port):
            let path: String
            switch command {
            case .togglePlay: path = "toggle-play"
            case .next: path = "next"
            case .previous: path = "previous"
            case .toggleLike: path = "like"
            case .focus:
                await MainActor.run {
                    if let app = NSWorkspace.shared.runningApplications.first(where: {
                        ($0.bundleIdentifier ?? "").lowercased().contains("youtube")
                    }) {
                        app.activate(options: .activateIgnoringOtherApps)
                    }
                }
                return
            }
            await postDesktopAPI(port: port, path: path, body: nil)

        case .browser(_, let bundleID, let jsEnabled):
            guard let spec = supportedBrowsers.first(where: { $0.bundleID == bundleID }) else { return }
            if command == .focus {
                await focusBrowserTab(spec)
                return
            }
            if jsEnabled {
                let js: String
                switch command {
                case .togglePlay:
                    js = "(() => { const b = document.querySelector('#play-pause-button'); if (b) { b.click(); return; } const v = document.querySelector('video'); if (v) v.paused ? v.play() : v.pause(); })()"
                case .next:
                    js = "document.querySelector('.next-button')?.click()"
                case .previous:
                    js = "document.querySelector('.previous-button')?.click()"
                case .toggleLike:
                    js = "document.querySelector('ytmusic-player-bar #like-button-renderer yt-button-shape button, ytmusic-player-bar .like button')?.click()"
                case .focus:
                    js = ""
                }
                _ = await runBrowserJS(spec, js: js)
            } else {
                // Graceful fallback via macOS hardware media keys
                sendMediaKey(command)
            }

        case .none:
            sendMediaKey(command)
        }
    }

    public static func seek(to seconds: Double, on source: YTMusicSource) async {
        let clamped = max(0, seconds)
        switch source {
        case .desktopApp(let port):
            await postDesktopAPI(port: port, path: "seek-to", body: ["seconds": Int(clamped.rounded())])
        case .browser(_, let bundleID, true):
            guard let spec = supportedBrowsers.first(where: { $0.bundleID == bundleID }) else { return }
            let js = "(() => { const v = document.querySelector('video'); if (v) v.currentTime = \(clamped); })()"
            _ = await runBrowserJS(spec, js: js)
        default:
            break
        }
    }

    // MARK: - Desktop App API (`th-ch/youtube-music`)

    private static func fetchDesktopAPI(port: Int) async -> YTMusicTrack? {
        guard let url = URL(string: "http://127.0.0.1:\(port)/api/v1/song") else { return nil }
        do {
            let (data, resp) = try await localSession.data(from: url)
            guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                  let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                return nil
            }
            return parseDesktopJSON(json, port: port)
        } catch {
            return nil
        }
    }

    public static func parseDesktopJSON(_ json: [String: Any], port: Int) -> YTMusicTrack? {
        let title = (json["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }
        let artist = json["artist"] as? String ?? ""
        let album = json["album"] as? String ?? ""
        let artworkURL = (json["imageSrc"] as? String).flatMap(URL.init(string:))
        let isPaused = json["isPaused"] as? Bool ?? true
        let elapsed = (json["elapsedSeconds"] as? NSNumber)?.doubleValue ?? 0
        let duration = (json["songDuration"] as? NSNumber)?.doubleValue ?? 0
        let liked = (json["isLiked"] as? Bool) ?? false

        return YTMusicTrack(
            title: title,
            artist: artist,
            album: album,
            artworkURL: artworkURL,
            isPlaying: !isPaused,
            elapsed: elapsed,
            duration: duration,
            isLiked: liked,
            source: .desktopApp(port: port)
        )
    }

    private static func postDesktopAPI(port: Int, path: String, body: [String: Any]?) async {
        guard let url = URL(string: "http://127.0.0.1:\(port)/api/v1/\(path)") else { return }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        }
        _ = try? await localSession.data(for: req)
    }

    // MARK: - Browser Tab AppleScript + DOM MediaSession Bridge

    private static let domSnapshotJS = """
    (() => {
      const ms = navigator.mediaSession && navigator.mediaSession.metadata;
      const v = document.querySelector('video');
      const titleEl = document.querySelector('ytmusic-player-bar .title');
      const bylineEl = document.querySelector('ytmusic-player-bar .byline');
      const imgEl = document.querySelector('ytmusic-player-bar img.image');
      const likeEl = document.querySelector('ytmusic-player-bar ytmusic-like-button-renderer');
      const title = (ms && ms.title) || (titleEl ? titleEl.textContent.trim() : '');
      const artist = (ms && ms.artist) || (bylineEl ? bylineEl.textContent.split('•')[0].trim() : '');
      const album = (ms && ms.album) || '';
      let art = '';
      if (ms && ms.artwork && ms.artwork.length) {
        art = ms.artwork[ms.artwork.length - 1].src || '';
      } else if (imgEl && imgEl.src) {
        art = imgEl.src;
      }
      const liked = likeEl ? likeEl.getAttribute('like-status') === 'LIKE' : false;
      return JSON.stringify({
        title, artist, album, art,
        playing: v ? (!v.paused && !v.ended) : false,
        elapsed: v && isFinite(v.currentTime) ? v.currentTime : 0,
        duration: v && isFinite(v.duration) ? v.duration : 0,
        liked
      });
    })()
    """

    private static func queryBrowser(_ browser: BrowserSpec) async -> YTMusicTrack? {
        // First check if a music.youtube.com tab exists (fast, works even without JS permission)
        let findScript: String
        if browser.isSafari {
            findScript = """
            tell application "Safari"
              repeat with w in windows
                repeat with t in tabs of w
                  if (URL of t as text) contains "music.youtube.com" then
                    return name of t
                  end if
                end repeat
              end repeat
            end tell
            return ""
            """
        } else {
            findScript = """
            tell application "\(browser.appName)"
              repeat with w in windows
                repeat with t in tabs of w
                  if (URL of t as text) contains "music.youtube.com" then
                    return title of t
                  end if
                end repeat
              end repeat
            end tell
            return ""
            """
        }

        guard let tabTitle = try? await runAppleScript(findScript), !tabTitle.isEmpty else {
            return nil
        }

        // Now try rich DOM snapshot via JS Apple Event
        let jsResult = await runBrowserJS(browser, js: domSnapshotJS)
        switch jsResult {
        case .success(let jsonStr):
            if let data = jsonStr.data(using: .utf8),
               let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let track = parseBrowserJSON(dict, browser: browser) {
                return track
            }
            // Tab is open on home screen (no active song yet)
            return YTMusicTrack(
                title: "",
                source: .browser(name: browser.name, bundleID: browser.bundleID, jsEnabled: true)
            )
        case .jsDisabled:
            // Graceful fallback: parse tab title ("Song Name - YouTube Music") + show 1-line hint
            let cleaned = tabTitle
                .replacingOccurrences(of: " - YouTube Music", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let hint = browser.isSafari
                ? "Enable Develop → Allow JavaScript from Apple Events in Safari for artwork & scrubber."
                : "Enable View → Developer → Allow JavaScript from Apple Events in \(browser.name) for artwork & scrubber."
            return YTMusicTrack(
                title: cleaned == "YouTube Music" ? "" : cleaned,
                artist: browser.name,
                isPlaying: false,
                source: .browser(name: browser.name, bundleID: browser.bundleID, jsEnabled: false),
                jsPermissionHint: hint
            )
        case .failed:
            return nil
        }
    }

    public static func parseBrowserJSON(_ dict: [String: Any], browserName: String, bundleID: String) -> YTMusicTrack? {
        let title = (dict["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }
        return YTMusicTrack(
            title: title,
            artist: dict["artist"] as? String ?? "",
            album: dict["album"] as? String ?? "",
            artworkURL: (dict["art"] as? String).flatMap { $0.hasPrefix("http") ? URL(string: $0) : nil },
            isPlaying: dict["playing"] as? Bool ?? false,
            elapsed: (dict["elapsed"] as? NSNumber)?.doubleValue ?? 0,
            duration: (dict["duration"] as? NSNumber)?.doubleValue ?? 0,
            isLiked: dict["liked"] as? Bool ?? false,
            source: .browser(name: browserName, bundleID: bundleID, jsEnabled: true)
        )
    }

    private static func parseBrowserJSON(_ dict: [String: Any], browser: BrowserSpec) -> YTMusicTrack? {
        parseBrowserJSON(dict, browserName: browser.name, bundleID: browser.bundleID)
    }

    private enum JSResult { case success(String), jsDisabled, failed }

    private static func runBrowserJS(_ browser: BrowserSpec, js: String) async -> JSResult {
        let escaped = js
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: " ")

        let script: String
        if browser.isSafari {
            script = """
            tell application "Safari"
              repeat with w in windows
                repeat with t in tabs of w
                  if (URL of t as text) contains "music.youtube.com" then
                    return do JavaScript "\(escaped)" in t
                  end if
                end repeat
              end repeat
            end tell
            return ""
            """
        } else {
            script = """
            tell application "\(browser.appName)"
              repeat with w in windows
                repeat with t in tabs of w
                  if (URL of t as text) contains "music.youtube.com" then
                    return execute t javascript "\(escaped)"
                  end if
                end repeat
              end repeat
            end tell
            return ""
            """
        }

        do {
            let out = try await runAppleScript(script)
            return .success(out)
        } catch {
            let msg = error.localizedDescription.lowercased()
            if msg.contains("javascript through applescript") || msg.contains("allow javascript") || msg.contains("turned off") {
                return .jsDisabled
            }
            return .failed
        }
    }

    private static func focusBrowserTab(_ browser: BrowserSpec) async {
        let script: String
        if browser.isSafari {
            script = """
            tell application "Safari"
              repeat with w in windows
                repeat with t in tabs of w
                  if (URL of t as text) contains "music.youtube.com" then
                    set current tab of w to t
                    set index of w to 1
                    activate
                    return
                  end if
                end repeat
              end repeat
            end tell
            """
        } else {
            script = """
            tell application "\(browser.appName)"
              repeat with w in windows
                set idx to 0
                repeat with t in tabs of w
                  set idx to idx + 1
                  if (URL of t as text) contains "music.youtube.com" then
                    set active tab index of w to idx
                    set index of w to 1
                    activate
                    return
                  end if
                end repeat
              end repeat
            end tell
            """
        }
        _ = try? await runAppleScript(script)
    }

    private static func runAppleScript(_ source: String) async throws -> String {
        let out = try await ProcessRunner.run(
            URL(fileURLWithPath: "/usr/bin/osascript"),
            ["-e", source],
            logCategory: "YTMusic"
        )
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Universal Hardware Media Key Fallback

    private static func sendMediaKey(_ command: Command) {
        let keyCode: Int32
        switch command {
        case .togglePlay: keyCode = 16 // NX_KEYTYPE_PLAY
        case .next: keyCode = 17       // NX_KEYTYPE_NEXT
        case .previous: keyCode = 18   // NX_KEYTYPE_PREVIOUS
        default: return
        }
        for isDown in [true, false] {
            let flags = NSEvent.ModifierFlags(rawValue: isDown ? 0xa00 : 0xb00)
            let data1 = Int((keyCode << 16) | (isDown ? 0xa00 : 0xb00))
            if let ev = NSEvent.otherEvent(
                with: .systemDefined,
                location: .zero,
                modifierFlags: flags,
                timestamp: 0,
                windowNumber: 0,
                context: nil,
                subtype: 8,
                data1: data1,
                data2: -1
            )?.cgEvent {
                ev.post(tap: .cghidEventTap)
            }
        }
    }
}
