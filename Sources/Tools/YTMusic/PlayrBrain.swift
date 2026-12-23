import AppKit
import ShelfCore
import SlopKit

/// Playr running outside the shelf, so the music carries on whatever happens to other tools.
public final class PlayrBrain: SlopTool {
    private let engine = YTMusicWebEngine()
    private static let volumeKey = "tool.ytmusic.volume", mutedKey = "tool.ytmusic.muted"

    @Live private var track = YTMusicTrack()
    @Live private var positionAt = Date()
    @Live private var items: [YTMusicShelfItem] = []
    @Live private var section = YTMusicSection.home
    @Live private var signedIn = false
    @Live private var volume = min(max(UserDefaults.standard.object(forKey: volumeKey) as? Double ?? 0.8, 0), 1)
    @Live private var muted = UserDefaults.standard.bool(forKey: mutedKey)
    @Live private var cleared = false
    private var visible = false
    private var lastPlayed = Date.distantPast
    private var polling: Task<Void, Never>?

    public init() {}

    // MARK: Screen

    public var links: [String] { ["music.youtube.com"] }

    public var body: [UI] {
        if track.hasTrack {
            Row(spacing: 12) {
                Picture(track.artworkURL?.absoluteString ?? "").size(64).onTap { self.showWindow() }.help("Open full YouTube Music window")
                Column(spacing: 3, align: .leading) {
                    Row {
                        Text(track.title).style(.title).size(13.5).lines(1)
                        Spacer()
                        Equaliser(playing: track.isPlaying).tint(.red)
                    }
                    if !track.artist.isEmpty { Text(track.artist).size(12).tint(.grey).lines(1) }
                    if !track.album.isEmpty { Text(track.album).style(.caption).lines(1) }
                }
            }
            if let problem = track.playbackProblem {
                Banner("YouTube won't play this: \(problem)", tone: .warning)
                if !signedIn { Button("Sign In", symbol: "arrow.up.forward.app") { self.showWindow() }.tint(.red) }
            }
            if track.duration > 0 {
                PlaybackBar(position: track.elapsed, at: positionAt, duration: track.duration, playing: track.isPlaying) { self.seek($0) }
            }
            Row(spacing: 14) {
                IconButton(track.isLiked ? "hand.thumbsup.fill" : "hand.thumbsup", track.isLiked ? "Liked" : "Like track") {
                    self.track.isLiked.toggle()
                    self.engine.toggleLike()
                }.size(30).tint(track.isLiked ? .red : nil)
                Spacer()
                IconButton("backward.fill", "Previous track") { self.engine.previousTrack(); self.pollSoon() }.size(32)
                IconButton(track.isPlaying ? "pause.fill" : "play.fill", track.isPlaying ? "Pause" : "Play") { self.togglePlay() }.size(40)
                IconButton("forward.fill", "Next track") { self.engine.nextTrack(); self.pollSoon() }.size(32)
                Spacer()
                IconButton("arrow.up.forward.app", "Open YouTube Music window") { self.showWindow() }.size(30)
            }
        } else {
            Card {
                Row(spacing: 10) {
                    Symbol("music.note").size(20).tint(.red)
                    Column(spacing: 2, align: .leading) {
                        Text(signedIn ? "Pick something to play" : "Sign in to YouTube Music").style(.title).size(13)
                        Text(signedIn ? "Your media keys and the volume below are linked." : "Sign in once to load your playlists.").style(.caption)
                    }
                    Button(signedIn ? "Browse" : "Sign In", symbol: "arrow.up.forward.app") { self.showWindow() }.tint(.red)
                }
            }
        }
        Row {
            IconButton(muted ? "speaker.slash.fill" : "speaker.wave.2.fill", muted ? "Unmute" : "Mute") { self.setVolume(self.volume, muted: !self.muted) }
            Slider(muted ? 0 : volume, in: 0...1) { self.setVolume($0, muted: $0 <= 0.005) }
            Text("\(Int(((muted ? 0 : volume) * 100).rounded()))%").style(.number).size(10.5)
        }
        Row(spacing: 5) {
            Pills(YTMusicSection.allCases.map(\.rawValue), selected: section.rawValue) { name in
                self.section = YTMusicSection(rawValue: name) ?? .home
                self.items = []
                self.engine.navigate(to: self.section)
            }
            Spacer()
            IconButton("arrow.clockwise", "Reload albums and playlists") { self.engine.navigate(to: self.section) }
        }
        if items.isEmpty {
            Row { Progress(nil); Text("Loading \(section.rawValue.lowercased())…").style(.caption) }
        } else {
            Strip(spacing: 8) {
                ForEach(items, key: \.id) { item in
                    Column(spacing: 4, align: .leading) {
                        Picture(item.artworkURL?.absoluteString ?? "").size(60)
                        Text(item.title).size(10.5).lines(1)
                    }
                    .width(60)
                    .help(item.subtitle.isEmpty ? "Play \(item.title)" : "Play \(item.title) — \(item.subtitle)")
                    .onTap { self.engine.playShelfItem(item) }
                }
            }
        }
    }

    public var settings: [UI] {
        SettingRow("Open YouTube Music Window") { IconButton("arrow.up.forward.app", "Open YouTube Music window") { self.showWindow() } }
        SettingRow("Reload Player") { IconButton("arrow.clockwise", "Reload YouTube Music") { self.engine.reload(section: self.section) } }
        SettingRow("Clear Cookies & Sign Out") {
            IconButton("person.crop.circle.badge.xmark", "Clear cookies and sign out") {
                Task { await self.engine.clearCookiesAndReset(); self.section = .home; self.cleared = true }
            }
        }
        if cleared {
            Banner("Signed out and cookies cleared.", tone: .success) { self.cleared = false }
        }
    }

    public var menuBar: [UI] {
        if track.hasTrack {
            Button("\(track.isPlaying ? "Pause" : "Play"): \(String(track.title.prefix(42)))") { self.togglePlay() }
            Button("Next Track") { self.engine.nextTrack(); self.pollSoon() }
        }
    }

    // MARK: Lifecycle

    public func started() {
        engine.targetVolume = volume
        engine.isMuted = muted
        engine.onTrackUpdate = { [weak self] in self?.update($0) }
        engine.onShelfItemsUpdate = { [weak self] new in if let self, new != self.items { self.items = new } }
        engine.onAuthStateChange = { [weak self] in self?.signedIn = $0 }
        engine.ensureStarted()
        polling = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.engine.pollTrackState()
                if self.visible && self.items.isEmpty { await self.engine.refreshShelfItems() }
                // Stay awake for media keys for a while after pausing, then let the shelf free the memory
                self.busy = self.track.isPlaying || self.lastPlayed.timeIntervalSinceNow > -1800 || self.engine.isWindowOpen
                let wait = self.visible && self.track.isPlaying ? 1 : self.visible || self.track.isPlaying ? 2.5 : 8
                try? await Task.sleep(nanoseconds: UInt64(wait * 1e9))
            }
        }
    }

    public func opened() {
        visible = true
        pollSoon()
    }
    public func closed() { visible = false }
    public func stopping() { engine.stop() }

    public func dropped(text: String) {
        if let url = URL(string: text), url.host?.lowercased() == "music.youtube.com" { engine.loadURL(url) }
    }

    // MARK: Actions

    private func update(_ new: YTMusicTrack) {
        if new.isPlaying { lastPlayed = Date() }
        // The shelf moves the bar itself, so only a real jump needs a new screen
        let expected = track.elapsed + (track.isPlaying ? Date().timeIntervalSince(positionAt) : 0)
        var same = new
        same.elapsed = track.elapsed
        guard same != track || abs(new.elapsed - expected) > 1.5 else { return }
        track = new
        positionAt = Date()
        updateBadge()
    }

    private func updateBadge() {
        badge = track.isPlaying && track.hasTrack
            ? SlopBadge(kind: "live", text: track.title.count > 22 ? track.title.prefix(21) + "…" : track.title) : nil
    }

    private func togglePlay() {
        if track.hasTrack {
            track.elapsed += track.isPlaying ? Date().timeIntervalSince(positionAt) : 0
            positionAt = Date()
            track.isPlaying.toggle()
            updateBadge()
        }
        engine.togglePlay()
        pollSoon()
    }

    private func seek(_ seconds: Double) {
        track.elapsed = seconds
        positionAt = Date()
        engine.seek(to: seconds)
    }

    private func setVolume(_ v: Double, muted m: Bool) {
        volume = v
        muted = m
        UserDefaults.standard.set(v, forKey: Self.volumeKey)
        UserDefaults.standard.set(m, forKey: Self.mutedKey)
        engine.setVolume(v, muted: m)
    }

    private func showWindow() {
        closeShelf()
        engine.showBrowserWindow()
    }

    private func pollSoon() {
        Task {
            try? await Task.sleep(nanoseconds: 300_000_000)
            await engine.pollTrackState()
            if items.isEmpty { await engine.refreshShelfItems() }
        }
    }
}
