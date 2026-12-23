import AppKit
import Foundation
import MediaPlayer
import ShelfCore
import WebKit

// MARK: - Album / Playlist Shelf Item --------------------------------------------

public struct YTMusicShelfItem: Identifiable, Equatable, Sendable {
    public let id: String        // URL path or browse href
    public let title: String
    public let subtitle: String
    public let artworkURL: URL?
    public let href: String      // relative or absolute music.youtube.com link

    public init(id: String, title: String, subtitle: String, artworkURL: URL?, href: String) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.artworkURL = artworkURL
        self.href = href
    }
}

public enum YTMusicSection: String, CaseIterable, Identifiable, Sendable {
    case home = "Quick Picks"
    case playlists = "Playlists"
    case albums = "Albums"

    public var id: String { rawValue }
    public var url: URL {
        switch self {
        case .home: return URL(string: "https://music.youtube.com/")!
        case .playlists: return URL(string: "https://music.youtube.com/library/playlists")!
        case .albums: return URL(string: "https://music.youtube.com/library/albums")!
        }
    }
}

// MARK: - Embedded Native WKWebView YouTube Music Engine -------------------------

/// Persistent native WebKit YouTube Music engine:
/// - Works regardless of the user's browser (Zen, Firefox, Arc, Safari, Chrome)
/// - Hooks directly into macOS `MPRemoteCommandCenter` & `MPNowPlayingInfoCenter` (keyboard F7/F8/F9 media keys + AirPods + Control Center!)
/// - Provides independent per-player volume control (`<video>.volume`)
/// - Extracts real swipeable Albums / Playlists / Quick Picks from the logged-in YouTube Music DOM with 1-click playback!
@MainActor
public final class YTMusicWebEngine: NSObject, WKNavigationDelegate, NSWindowDelegate {
    private static let safariUA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.15.15 (KHTML, like Gecko) Version/18.3 Safari/605.15.15"

    private(set) var webView: WKWebView?
    private var hiddenHostWindow: NSWindow?
    /// Silent second page that reads library sections, so browsing never navigates away from the playing track.
    /// It only exists while a section loads.
    private var browseView: WKWebView?
    private var browseHostWindow: NSWindow?
    private var browseTimeout: Task<Void, Never>?
    /// The section whose items are on the shelf; nil while they come from the player's own page.
    private var browsedSection: YTMusicSection?
    private var popoutWindow: NSWindow?
    private var activityToken: NSObjectProtocol?
    private var commandsInstalled = false
    private var cachedArtworkURL: URL?
    private var cachedArtworkImage: NSImage?
    private var pendingAutoPlay = false

    public var onTrackUpdate: (YTMusicTrack) -> Void = { _ in }
    public var onShelfItemsUpdate: ([YTMusicShelfItem]) -> Void = { _ in }
    public var onAuthStateChange: (Bool) -> Void = { _ in }

    public private(set) var isStarted = false
    public private(set) var isSignedIn = false
    public var isWindowOpen: Bool { popoutWindow?.isVisible ?? false }
    public var targetVolume: Double = 0.8
    public var isMuted: Bool = false

    public override init() {
        super.init()
    }

    // MARK: Lifecycle

    public func ensureStarted() {
        guard webView == nil else { return }
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.mediaTypesRequiringUserActionForPlayback = []
        config.preferences.javaScriptCanOpenWindowsAutomatically = true
        config.userContentController.addUserScript(volumeLock)

        let wv = WKWebView(frame: NSRect(x: 0, y: 0, width: 1020, height: 680), configuration: config)
        wv.customUserAgent = Self.safariUA
        wv.navigationDelegate = self
        if #available(macOS 13.3, *) {
            wv.isInspectable = true
        }
        webView = wv

        // Keep an offscreen container window alive so WebKit never suspends media playback when the pop-out is closed.
        hiddenHostWindow = Self.makeHiddenWindow(hosting: wv)

        wv.load(URLRequest(url: YTMusicSection.home.url))
        isStarted = true
        installRemoteCommands()
        shelfLog("Started embedded YT Music WebKit engine", category: "YTMusic")
    }

    private static func makeHiddenWindow(hosting view: NSView) -> NSWindow {
        let hidden = NSWindow(
            contentRect: NSRect(x: -4000, y: -4000, width: 1020, height: 680),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        hidden.isReleasedWhenClosed = false
        hidden.alphaValue = 0
        hidden.ignoresMouseEvents = true
        hidden.contentView = view
        return hidden
    }

    public func stop() {
        closeBrowseView()
        browsedSection = nil
        webView?.evaluateJavaScript("document.querySelector('video')?.pause()", completionHandler: nil)
        endActivity()
        popoutWindow?.orderOut(nil)
        popoutWindow = nil
        hiddenHostWindow?.orderOut(nil)
        hiddenHostWindow = nil
        webView = nil
        isStarted = false
        clearNowPlaying()
    }

    /// Shows the live embedded YouTube Music WebView in a clean window (for Google Sign-In or full browsing).
    /// Closing this window moves the WebView silently back to the offscreen host without interrupting audio!
    public func showBrowserWindow() {
        ensureStarted()
        guard let wv = webView else { return }

        if popoutWindow == nil {
            let win = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 1040, height: 700),
                styleMask: [.titled, .closable, .miniaturizable, .resizable],
                backing: .buffered,
                defer: false
            )
            win.title = "Playr (YT) — Slop Shelf"
            win.isReleasedWhenClosed = false
            win.delegate = self
            win.collectionBehavior = [.moveToActiveSpace]
            win.center()
            popoutWindow = win
        }

        if let win = popoutWindow {
            if win.contentView !== wv {
                wv.removeFromSuperview()
                wv.frame = win.contentLayoutRect
                wv.autoresizingMask = [.width, .height]
                win.contentView = wv
            }
            NSApp.activate(ignoringOtherApps: true)
            win.makeKeyAndOrderFront(nil)
        }
    }

    public func windowWillClose(_ notification: Notification) {
        guard let win = notification.object as? NSWindow, win === popoutWindow, let wv = webView else { return }
        // Park the WebView back into the offscreen host so audio continues uninterrupted
        wv.removeFromSuperview()
        wv.frame = NSRect(x: 0, y: 0, width: 1020, height: 680)
        hiddenHostWindow?.contentView = wv
        // Refresh shelf items right after closing (e.g., user just signed in!)
        Task {
            try? await Task.sleep(nanoseconds: 400_000_000)
            if let section = self.browsedSection {
                self.navigate(to: section)
            } else {
                await self.refreshShelfItems()
            }
            await self.pollTrackState()
        }
    }

    public func loadURL(_ url: URL) {
        ensureStarted()
        webView?.load(URLRequest(url: url))
    }

    /// Sites YouTube Music and its Google sign-in store data under. Drop-in web tools share the same WebKit storage,
    /// so signing out must not touch anything else.
    nonisolated static func isYouTubeOrGoogleData(_ domain: String) -> Bool {
        let name = domain.lowercased()
        if name.split(separator: ".").contains("google") { return true }
        return ["youtube.com", "youtube-nocookie.com", "youtu.be", "ytimg.com", "googlevideo.com", "gstatic.com",
                "ggpht.com", "googleusercontent.com", "googleapis.com", "doubleclick.net"]
            .contains { name == $0 || name.hasSuffix("." + $0) }
    }

    /// Wipes WebKit cookies, storage, and caches for YouTube Music and Google (resets consent banners & signs out).
    public func clearCookiesAndReset() async {
        pause()
        endActivity()
        clearNowPlaying()
        closeBrowseView()
        browsedSection = nil
        let types = WKWebsiteDataStore.allWebsiteDataTypes()
        let store = WKWebsiteDataStore.default()
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            store.fetchDataRecords(ofTypes: types) { records in
                let ours = records.filter { Self.isYouTubeOrGoogleData($0.displayName) }
                store.removeData(ofTypes: types, for: ours) { cont.resume() }
            }
        }
        isSignedIn = false
        onAuthStateChange(false)
        onTrackUpdate(YTMusicTrack())
        onShelfItemsUpdate([])
        if let wv = webView {
            wv.load(URLRequest(url: YTMusicSection.home.url))
        }
        shelfLog("Cleared YT Music cookies and signed out", category: "YTMusic")
    }

    /// Loads a section's albums or playlists onto the shelf without touching the player.
    public func navigate(to section: YTMusicSection) {
        ensureStarted()
        closeBrowseView()
        browsedSection = section

        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.mediaTypesRequiringUserActionForPlayback = .all
        let wv = WKWebView(frame: NSRect(x: 0, y: 0, width: 1020, height: 680), configuration: config)
        wv.customUserAgent = Self.safariUA
        wv.navigationDelegate = self
        browseView = wv
        browseHostWindow = Self.makeHiddenWindow(hosting: wv)
        wv.load(URLRequest(url: section.url))

        // Don't keep a second YouTube page in memory if it never finishes loading.
        browseTimeout = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 30_000_000_000)
            guard !Task.isCancelled else { return }
            self?.closeBrowseView()
        }
    }

    /// Reloads the player's own page, then the section being browsed.
    public func reload(section: YTMusicSection) {
        ensureStarted()
        webView?.reload()
        navigate(to: section)
    }

    private func closeBrowseView() {
        browseTimeout?.cancel()
        browseTimeout = nil
        browseView?.navigationDelegate = nil
        browseView?.stopLoading()
        browseView = nil
        browseHostWindow?.contentView = nil
        browseHostWindow?.orderOut(nil)
        browseHostWindow = nil
    }

    /// The cards render a moment after the page loads, so look a few times before giving up.
    private func readBrowsedItems(from wv: WKWebView) async {
        for _ in 0..<5 {
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            guard wv === browseView else { return }
            let items = await extractShelfItems(from: wv)
            guard wv === browseView else { return }
            if !items.isEmpty {
                onShelfItemsUpdate(items)
                break
            }
        }
        closeBrowseView()
    }

    /// Opens an album, playlist, or song card in the background engine and auto-starts playback!
    public func playShelfItem(_ item: YTMusicShelfItem) {
        ensureStarted()
        guard let targetURL = URL(string: item.href, relativeTo: URL(string: "https://music.youtube.com"))?.absoluteURL else { return }
        pendingAutoPlay = true
        webView?.load(URLRequest(url: targetURL))
        shelfLog("Playing YT Music item: \(item.title)", category: "YTMusic")

        // Trigger play button once SPA route renders (YouTube Music is a Polymer SPA)
        Task {
            for delayNs in [900_000_000 as UInt64, 1_800_000_000, 3_000_000_000] {
                try? await Task.sleep(nanoseconds: delayNs)
                guard self.pendingAutoPlay else { break }
                let triggered = await self.tryAutoPlayCurrentPage()
                if triggered {
                    self.pendingAutoPlay = false
                    break
                }
            }
            await self.pollTrackState()
        }
    }

    private func tryAutoPlayCurrentPage() async -> Bool {
        guard let wv = webView else { return false }
        let js = """
        (() => {
          const v = document.querySelector('video');
          if (location.pathname.startsWith('/watch')) {
            if (v && v.paused) { v.play().catch(() => {}); }
            return !!(v && !v.paused && v.readyState > 0);
          }
          const playBtn =
            document.querySelector('ytmusic-responsive-header-renderer yt-button-renderer.play-button button') ||
            document.querySelector('ytmusic-detail-header-renderer #play-button button') ||
            document.querySelector('ytmusic-editable-playlist-detail-header-renderer #play-button button') ||
            document.querySelector('button[aria-label="Play"], button[aria-label="Shuffle"], button[aria-label="Play all"]');
          if (playBtn) {
            playBtn.click();
            return true;
          }
          const firstRowPlay = document.querySelector('ytmusic-responsive-list-item-renderer ytmusic-play-button-renderer');
          if (firstRowPlay) {
            firstRowPlay.click();
            return true;
          }
          return false;
        })()
        """
        if let res = try? await wv.evaluateJavaScript(js) as? Bool {
            return res
        }
        return false
    }

    public func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if webView === browseView {
            Task { await self.readBrowsedItems(from: webView) }
            return
        }
        Task {
            await self.applyVolume()
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            await self.refreshShelfItems()
            await self.pollTrackState()
        }
    }

    // MARK: Playback & Volume Controls

    public func togglePlay() {
        ensureStarted()
        let js = """
        (() => {
          const btn = document.querySelector('#play-pause-button');
          if (btn) { btn.click(); return; }
          const v = document.querySelector('video');
          if (v) { v.paused ? v.play() : v.pause(); }
        })()
        """
        webView?.evaluateJavaScript(js, completionHandler: nil)
    }

    public func play() {
        ensureStarted()
        let js = """
        (() => {
          const v = document.querySelector('video');
          if (v && v.paused) {
            const btn = document.querySelector('#play-pause-button');
            if (btn) btn.click(); else v.play();
          }
        })()
        """
        webView?.evaluateJavaScript(js, completionHandler: nil)
    }

    public func pause() {
        let js = """
        (() => {
          const v = document.querySelector('video');
          if (v && !v.paused) {
            const btn = document.querySelector('#play-pause-button');
            if (btn) btn.click(); else v.pause();
          }
        })()
        """
        webView?.evaluateJavaScript(js, completionHandler: nil)
    }

    public func nextTrack() {
        webView?.evaluateJavaScript("document.querySelector('.next-button')?.click()", completionHandler: nil)
    }

    public func previousTrack() {
        webView?.evaluateJavaScript("document.querySelector('.previous-button')?.click()", completionHandler: nil)
    }

    public func toggleLike() {
        let js = "document.querySelector('ytmusic-player-bar #like-button-renderer yt-button-shape button, ytmusic-player-bar .like button')?.click()"
        webView?.evaluateJavaScript(js, completionHandler: nil)
    }

    public func seek(to seconds: Double) {
        let s = max(0, seconds)
        webView?.evaluateJavaScript("(() => { const v = document.querySelector('video'); if (v) v.currentTime = \(s); })()", completionHandler: nil)
    }

    public func setVolume(_ value: Double, muted: Bool) {
        targetVolume = min(max(value, 0), 1)
        isMuted = muted
        Task { await applyVolume() }
    }

    /// YouTube puts its own volume back to full when the track changes. This makes Playr's volume the only one its page can set,
    /// so there's no loud moment before the next check.
    private var volumeLock: WKUserScript {
        WKUserScript(source: """
        (() => {
          window.playrVolume = \(isMuted ? 0.0 : targetVolume);
          const media = HTMLMediaElement.prototype, real = Object.getOwnPropertyDescriptor(media, 'volume'), play = media.play;
          Object.defineProperty(media, 'volume', {
            configurable: true, enumerable: true,
            get() { return real.get.call(this); },
            set(_) { real.set.call(this, window.playrVolume); }
          });
          media.play = function() { real.set.call(this, window.playrVolume); return play.apply(this, arguments); };
        })()
        """, injectionTime: .atDocumentStart, forMainFrameOnly: true)
    }

    private func applyVolume() async {
        guard let wv = webView else { return }
        // The next page loaded starts at this volume too
        wv.configuration.userContentController.removeAllUserScripts()
        wv.configuration.userContentController.addUserScript(volumeLock)
        let vol = isMuted ? 0.0 : targetVolume
        let js = """
        (() => {
          window.playrVolume = \(vol);
          const v = document.querySelector('video');
          if (v) {
            v.muted = \(isMuted ? "true" : "false");
            v.volume = \(vol);
          }
          const slider = document.querySelector('#volume-slider');
          if (slider) {
            slider.value = \(Int((vol * 100).rounded()));
          }
        })()
        """
        _ = try? await wv.evaluateJavaScript(js)
    }

    // MARK: State Polling & Shelf Extraction

    public func pollTrackState() async {
        guard let wv = webView else { return }
        let js = """
        (() => {
          const ms = navigator.mediaSession && navigator.mediaSession.metadata;
          const v = document.querySelector('video');
          const titleEl = document.querySelector('ytmusic-player-bar .title');
          const bylineEl = document.querySelector('ytmusic-player-bar .byline');
          const imgEl = document.querySelector('ytmusic-player-bar img.image');
          const likeEl = document.querySelector('ytmusic-player-bar ytmusic-like-button-renderer');
          const signInBtn = document.querySelector('a.sign-in-link, ytmusic-nav-bar a[href*="ServiceLogin"]');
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
          if (v && Math.abs(v.volume - \(isMuted ? 0.0 : targetVolume)) > 0.03) {
            v.muted = \(isMuted ? "true" : "false");
            v.volume = \(isMuted ? 0.0 : targetVolume);
          }
          // A player with nothing loaded still says it isn't paused, so check there is sound to play
          const loaded = !!v && v.readyState > 0;
          const errorEl = document.querySelector('ytmusic-player-error-message-renderer, .ytp-error');
          const problem = v && !loaded && errorEl ? errorEl.textContent.replace(/\\s+/g, ' ').trim().slice(0, 140) : '';
          return JSON.stringify({
            title, artist, album, art, problem,
            playing: loaded && !v.paused && !v.ended,
            elapsed: v && isFinite(v.currentTime) ? v.currentTime : 0,
            duration: v && isFinite(v.duration) ? v.duration : 0,
            liked,
            signedIn: !signInBtn
          });
        })()
        """

        guard let raw = try? await wv.evaluateJavaScript(js) as? String,
              let data = raw.data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return
        }

        let signedIn = dict["signedIn"] as? Bool ?? false
        if signedIn != isSignedIn {
            isSignedIn = signedIn
            onAuthStateChange(signedIn)
        }

        let title = (dict["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let playing = dict["playing"] as? Bool ?? false
        let track = YTMusicTrack(
            title: title,
            artist: dict["artist"] as? String ?? "",
            album: dict["album"] as? String ?? "",
            artworkURL: (dict["art"] as? String).flatMap { $0.hasPrefix("http") ? URL(string: $0) : nil },
            isPlaying: playing,
            elapsed: (dict["elapsed"] as? NSNumber)?.doubleValue ?? 0,
            duration: (dict["duration"] as? NSNumber)?.doubleValue ?? 0,
            isLiked: dict["liked"] as? Bool ?? false,
            source: .browser(name: "Built-in YT Music", bundleID: ShelfConfig.bundleIdentifier, jsEnabled: true),
            playbackProblem: (dict["problem"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        )

        if playing { beginActivity() } else { endActivity() }
        onTrackUpdate(track)
        updateNowPlayingInfo(track)
    }

    /// Updates the shelf from the player's page, unless the user is browsing a section.
    public func refreshShelfItems() async {
        guard browsedSection == nil, let wv = webView else { return }
        let items = await extractShelfItems(from: wv)
        if !items.isEmpty, browsedSection == nil { onShelfItemsUpdate(items) }
    }

    private func extractShelfItems(from wv: WKWebView) async -> [YTMusicShelfItem] {
        let js = """
        (() => {
          const seen = new Set();
          const out = [];
          const cards = document.querySelectorAll('ytmusic-two-row-item-renderer');
          for (const c of cards) {
            const link = c.querySelector('a.yt-simple-endpoint[href]');
            const titleEl = c.querySelector('.title a, .title');
            const subEl = c.querySelector('.subtitle');
            const img = c.querySelector('img');
            const href = link ? link.getAttribute('href') : '';
            const title = titleEl ? titleEl.textContent.trim() : '';
            if (!href || !title || seen.has(href)) continue;
            seen.add(href);
            out.push({
              id: href,
              title,
              subtitle: subEl ? subEl.textContent.trim() : '',
              art: (img && img.src && img.src.startsWith('http')) ? img.src : '',
              href
            });
            if (out.length >= 16) break;
          }
          if (out.length < 6) {
            const rows = document.querySelectorAll('ytmusic-responsive-list-item-renderer');
            for (const r of rows) {
              const link = r.querySelector('a.yt-simple-endpoint[href*="watch"], a.yt-simple-endpoint[href*="playlist"], a.yt-simple-endpoint[href*="browse"]');
              const titleEl = r.querySelector('.title');
              const subEl = r.querySelector('.secondary-flex-columns');
              const img = r.querySelector('img');
              const href = link ? link.getAttribute('href') : '';
              const title = titleEl ? titleEl.textContent.trim() : '';
              if (!href || !title || seen.has(href)) continue;
              seen.add(href);
              out.push({
                id: href,
                title,
                subtitle: subEl ? subEl.textContent.trim() : '',
                art: (img && img.src && img.src.startsWith('http')) ? img.src : '',
                href
              });
              if (out.length >= 16) break;
            }
          }
          return JSON.stringify(out);
        })()
        """

        guard let raw = try? await wv.evaluateJavaScript(js) as? String,
              let data = raw.data(using: .utf8),
              let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            return []
        }
        return Self.parseShelfItemsJSON(list)
    }

    public static func parseShelfItemsJSON(_ list: [[String: Any]]) -> [YTMusicShelfItem] {
        list.compactMap { dict in
            guard let id = dict["id"] as? String,
                  let title = dict["title"] as? String, !title.isEmpty,
                  let href = dict["href"] as? String, !href.isEmpty else { return nil }
            let sub = dict["subtitle"] as? String ?? ""
            let art = (dict["art"] as? String).flatMap { $0.hasPrefix("http") ? URL(string: $0) : nil }
            return YTMusicShelfItem(id: id, title: title, subtitle: sub, artworkURL: art, href: href)
        }
    }

    // MARK: Native macOS Keyboard Media Controls (`MPRemoteCommandCenter` + `MPNowPlayingInfoCenter`)

    private func installRemoteCommands() {
        guard !commandsInstalled else { return }
        commandsInstalled = true
        let cc = MPRemoteCommandCenter.shared()

        cc.playCommand.isEnabled = true
        cc.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.play() }
            return .success
        }

        cc.pauseCommand.isEnabled = true
        cc.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.pause() }
            return .success
        }

        cc.togglePlayPauseCommand.isEnabled = true
        cc.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.togglePlay() }
            return .success
        }

        cc.nextTrackCommand.isEnabled = true
        cc.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.nextTrack() }
            return .success
        }

        cc.previousTrackCommand.isEnabled = true
        cc.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.previousTrack() }
            return .success
        }

        cc.changePlaybackPositionCommand.isEnabled = true
        cc.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let pos = (event as? MPChangePlaybackPositionCommandEvent)?.positionTime else { return .commandFailed }
            Task { @MainActor in self?.seek(to: pos) }
            return .success
        }
    }

    private func updateNowPlayingInfo(_ track: YTMusicTrack) {
        guard track.hasTrack else {
            clearNowPlaying()
            return
        }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: track.title,
            MPMediaItemPropertyArtist: track.artist,
            MPMediaItemPropertyAlbumTitle: track.album,
            MPMediaItemPropertyPlaybackDuration: track.duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: track.elapsed,
            MPNowPlayingInfoPropertyPlaybackRate: track.isPlaying ? 1.0 : 0.0
        ]
        if let artURL = track.artworkURL {
            if cachedArtworkURL == artURL, let img = cachedArtworkImage {
                info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: img.size) { _ in img }
            } else {
                cachedArtworkURL = artURL
                Task { [weak self] in
                    guard let (data, _) = try? await DependencyManager.quickSession.data(from: artURL),
                          let img = NSImage(data: data) else { return }
                    await MainActor.run {
                        self?.cachedArtworkImage = img
                    }
                }
            }
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        MPNowPlayingInfoCenter.default().playbackState = track.isPlaying ? .playing : .paused
    }

    private func clearNowPlaying() {
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        MPNowPlayingInfoCenter.default().playbackState = .stopped
    }

    private func beginActivity() {
        guard activityToken == nil else { return }
        activityToken = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiatedAllowingIdleSystemSleep, .latencyCritical],
            reason: "Playing YouTube Music in Slop Shelf"
        )
    }

    private func endActivity() {
        if let token = activityToken {
            ProcessInfo.processInfo.endActivity(token)
            activityToken = nil
        }
    }
}
