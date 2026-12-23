import AppKit
import Foundation
import ShelfCore
import ShelfUI
import SwiftUI

@MainActor
public final class YTMusicModel: ObservableObject {
    private let store = ShelfStore(toolID: "ytmusic")
    private let volKey = "tool.ytmusic.volume"

    @Published public var track = YTMusicTrack()
    @Published public var shelfItems: [YTMusicShelfItem] = []
    @Published public var selectedSection: YTMusicSection = .home
    @Published public var isSignedIn = false
    @Published public var isEngineRunning = false
    @Published public var isScrubbing = false
    @Published public var scrubSeconds: Double = 0

    @Published public var volume: Double {
        didSet { UserDefaults.standard.set(volume, forKey: volKey) }
    }
    @Published public var isMuted: Bool {
        didSet { store.set(isMuted, for: "muted") }
    }

    public init() {
        let savedVol = UserDefaults.standard.object(forKey: volKey) as? Double ?? 0.8
        volume = min(max(savedVol, 0), 1)
        isMuted = store.bool("muted", default: false)
    }

    public var displayedElapsed: Double {
        isScrubbing ? scrubSeconds : track.elapsed
    }

    public static func formatClock(_ secs: Double) -> String {
        guard secs.isFinite && secs >= 0 else { return "0:00" }
        let total = Int(secs.rounded(.down))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }
}

/// Embedded native YouTube Music player:
/// - Works regardless of browser (Zen, Firefox, Safari, Chrome, Arc)
/// - Native macOS keyboard media keys (`MPRemoteCommandCenter` + `MPNowPlayingInfoCenter`)
/// - Dedicated YT Music volume slider independent from system volume
/// - Swipeable Quick Picks / Playlists / Albums carousel with 1-click playback
@MainActor
public final class YTMusicTool: ShelfTool {
    public static let toolManifest = ShelfToolManifest(
        id: "ytmusic",
        name: "Playr (YT)",
        tagline: "Built-in YouTube Music player with media keys, volume & playlists",
        details: "Runs YouTube Music directly inside Slop Shelf so it works regardless of your browser (including Zen/Firefox). Supports MacBook keyboard media keys, independent music volume, and 1-click Quick Picks / Playlists / Albums.",
        symbol: "music.note",
        category: .media,
        accent: .red,
        preferredSize: .standard,
        inPicker: true,
        defaultEnabled: false,
        defaultPinned: true
    )

    public let model = YTMusicModel()
    private let engine = YTMusicWebEngine()

    private var pollTask: Task<Void, Never>?
    private var shelfIsVisible = false

    public init() {
        super.init(manifest: Self.toolManifest)

        engine.targetVolume = model.volume
        engine.isMuted = model.isMuted

        engine.onTrackUpdate = { [weak self] track in
            guard let self else { return }
            if !self.model.isScrubbing {
                self.model.track = track
            }
            self.updateBadge()
        }
        engine.onShelfItemsUpdate = { [weak self] items in
            self?.model.shelfItems = items
        }
        engine.onAuthStateChange = { [weak self] signedIn in
            self?.model.isSignedIn = signedIn
        }
    }

    public override func didEnable() {
        startEngineIfNeeded()
        startAdaptivePolling()
    }

    public override func didDisable() {
        pollTask?.cancel()
        pollTask = nil
        engine.stop()
        model.isEngineRunning = false
        model.track = YTMusicTrack()
        badge = nil
    }

    public override func makeView() -> AnyView {
        AnyView(YTMusicView(
            model: model,
            onCommand: { [weak self] cmd in self?.send(cmd) },
            onSeek: { [weak self] secs in self?.seek(to: secs) },
            onVolumeChange: { [weak self] vol, muted in self?.setVolume(vol, muted: muted) },
            onOpenPopout: { [weak self] in self?.openPopout() },
            onSelectSection: { [weak self] sec in self?.selectSection(sec) },
            onPlayItem: { [weak self] item in self?.playShelfItem(item) },
            onRefresh: { [weak self] in
                guard let self else { return }
                self.selectSection(self.model.selectedSection)
                Task { await self.engine.pollTrackState() }
            }
        ))
    }

    public override func makeSettingsView() -> AnyView? {
        AnyView(YTMusicSettingsView(
            onClearCookies: { [weak self] in
                await self?.clearCookiesAndSignOut()
            },
            onOpenPopout: { [weak self] in self?.openPopout() },
            onReload: { [weak self] in
                guard let self else { return }
                self.startEngineIfNeeded()
                self.engine.reload(section: self.model.selectedSection)
            }
        ))
    }

    public func clearCookiesAndSignOut() async {
        await engine.clearCookiesAndReset()
        model.track = YTMusicTrack()
        model.shelfItems = []
        model.selectedSection = .home
        model.isSignedIn = false
        badge = nil
    }

    public override func opened(byHand: Bool) {
        shelfIsVisible = true
        startEngineIfNeeded()
        Task { await refreshAll() }
    }

    public override func closed() {
        shelfIsVisible = false
    }

    public override func cancelAllWork() {
        pollTask?.cancel()
        pollTask = nil
        engine.stop()
        badge = nil
    }

    public override func canHandle(_ input: ShelfInput) -> ShelfInputMatch {
        if case .webURL(let url) = input,
           let host = url.host?.lowercased(),
           host == "music.youtube.com" {
            return .exact(label: "Play in Playr (YT)")
        }
        return .none
    }

    public override func handle(_ input: ShelfInput) -> Bool {
        guard case .webURL(let url) = input else { return false }
        startEngineIfNeeded()
        engine.loadURL(url)
        return true
    }

    public override func menuBarItems() -> [NSMenuItem] {
        guard model.track.hasTrack else { return [] }
        let label = model.track.artist.isEmpty ? model.track.title : "\(model.track.title) — \(model.track.artist)"
        let short = label.count > 42 ? String(label.prefix(41)) + "…" : label
        let playTitle = model.track.isPlaying ? "⏸ Pause: \(short)" : "▶️ Play: \(short)"
        let playItem = NSMenuItem(title: playTitle, action: #selector(menuTogglePlay), keyEquivalent: "")
        playItem.target = self
        let nextItem = NSMenuItem(title: "⏭ Next Track", action: #selector(menuNext), keyEquivalent: "")
        nextItem.target = self
        return [playItem, nextItem]
    }

    @objc private func menuTogglePlay() { send(.togglePlay) }
    @objc private func menuNext() { send(.next) }

    // MARK: Actions

    private func startEngineIfNeeded() {
        if !engine.isStarted {
            engine.ensureStarted()
            model.isEngineRunning = true
        }
    }

    private func openPopout() {
        startEngineIfNeeded()
        host?.closeShelfNow()
        engine.showBrowserWindow()
    }

    private func selectSection(_ section: YTMusicSection) {
        model.selectedSection = section
        startEngineIfNeeded()
        engine.navigate(to: section)
    }

    private func playShelfItem(_ item: YTMusicShelfItem) {
        startEngineIfNeeded()
        engine.playShelfItem(item)
    }

    private func setVolume(_ value: Double, muted: Bool) {
        model.volume = value
        model.isMuted = muted
        engine.setVolume(value, muted: muted)
    }

    private func send(_ command: YTMusicBackend.Command) {
        startEngineIfNeeded()
        switch command {
        case .togglePlay:
            if model.track.hasTrack {
                model.track.isPlaying.toggle()
                updateBadge()
            }
            engine.togglePlay()
        case .next:
            engine.nextTrack()
        case .previous:
            engine.previousTrack()
        case .toggleLike:
            model.track.isLiked.toggle()
            engine.toggleLike()
        case .focus:
            openPopout()
            return
        }
        Task {
            try? await Task.sleep(nanoseconds: 250_000_000)
            await engine.pollTrackState()
        }
    }

    private func seek(to seconds: Double) {
        model.track.elapsed = seconds
        engine.seek(to: seconds)
    }

    private func refreshAll() async {
        await engine.pollTrackState()
        if model.shelfItems.isEmpty || shelfIsVisible {
            await engine.refreshShelfItems()
        }
    }

    private func startAdaptivePolling() {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                if self.engine.isStarted {
                    await self.engine.pollTrackState()
                    if self.shelfIsVisible && self.model.shelfItems.isEmpty {
                        await self.engine.refreshShelfItems()
                    }
                }
                let interval: UInt64
                if self.shelfIsVisible && self.model.track.isPlaying {
                    interval = 1_000_000_000
                } else if self.shelfIsVisible || self.model.track.isPlaying {
                    interval = 2_500_000_000
                } else {
                    interval = 8_000_000_000
                }
                try? await Task.sleep(nanoseconds: interval)
            }
        }
    }

    private func updateBadge() {
        if model.track.isPlaying && model.track.hasTrack {
            let shortTitle = model.track.title.count > 22
                ? String(model.track.title.prefix(21)) + "…"
                : model.track.title
            badge = .live(shortTitle)
        } else {
            badge = nil
        }
    }
}
