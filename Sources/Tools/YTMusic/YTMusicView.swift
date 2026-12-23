import AppKit
import ShelfCore
import ShelfUI
import SwiftUI

struct YTMusicView: View {
    @ObservedObject var model: YTMusicModel
    var onCommand: (YTMusicBackend.Command) -> Void
    var onSeek: (Double) -> Void
    var onVolumeChange: (Double, Bool) -> Void
    var onOpenPopout: () -> Void
    var onSelectSection: (YTMusicSection) -> Void
    var onPlayItem: (YTMusicShelfItem) -> Void
    var onRefresh: () -> Void

    private let ytRed = Color(red: 1, green: 0.14, blue: 0.25)

    var body: some View {
        VStack(spacing: 11) {
            if model.track.hasTrack {
                nowPlayingCard
                if let problem = model.track.playbackProblem {
                    ShelfBanner("YouTube won't play this: \(problem)", style: .warning)
                    if !model.isSignedIn {
                        ShelfCapsuleButton("Sign In", symbol: "arrow.up.forward.app", tint: ytRed, action: onOpenPopout)
                    }
                }
                if model.track.duration > 0 {
                    scrubberBar
                }
                transportRow
                volumeRow
            } else {
                readyHeaderCard
                volumeRow
            }

            // Swipeable Albums / Playlists / Quick Picks carousel
            libraryCarouselSection
        }
        .padding(ShelfTheme.bodyInsets)
        .frame(width: ShelfSizeClass.standard.width)
    }

    // MARK: Now Playing Header

    private var nowPlayingCard: some View {
        HStack(spacing: 12) {
            Button(action: onOpenPopout) {
                ZStack {
                    if let art = model.track.artworkURL {
                        AsyncImage(url: art) { img in
                            img.resizable().aspectRatio(contentMode: .fill)
                        } placeholder: {
                            artworkPlaceholder
                        }
                    } else {
                        artworkPlaceholder
                    }
                }
                .frame(width: 64, height: 64)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .shadow(color: ytRed.opacity(model.track.isPlaying ? 0.35 : 0.08), radius: 10, x: 0, y: 4)
            }
            .buttonStyle(ShelfPressStyle())
            .help("Open full YouTube Music window")

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(model.track.title)
                        .font(.system(size: 13.5, weight: .semibold))
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    EqualizerBars(isPlaying: model.track.isPlaying, color: ytRed)
                }

                if !model.track.artist.isEmpty {
                    Text(model.track.artist)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }

                if !model.track.album.isEmpty {
                    Text(model.track.album)
                        .font(.system(size: 10.5))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var readyHeaderCard: some View {
        HStack(spacing: 10) {
            ZStack {
                Circle().fill(ytRed.opacity(0.22)).frame(width: 38, height: 38)
                Image(systemName: "music.note").font(.system(size: 17, weight: .semibold)).foregroundColor(ytRed)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(model.isSignedIn ? "Pick something to play" : "Sign in to YouTube Music")
                    .font(.system(size: 13, weight: .semibold))
                Text(model.isSignedIn
                     ? "Click any album or playlist below — keyboard media keys & volume are linked."
                     : "Sign in once in the pop-out window to load your playlists & enable media keys.")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            ShelfCapsuleButton(model.isSignedIn ? "Browse" : "Sign In", symbol: "arrow.up.forward.app", tint: ytRed, action: onOpenPopout)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: ShelfTheme.cardRadius, style: .continuous).fill(ShelfTheme.cardFill))
    }

    private var artworkPlaceholder: some View {
        ZStack {
            LinearGradient(
                colors: [ytRed.opacity(0.45), Color.white.opacity(0.1)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            Image(systemName: "music.note")
                .font(.system(size: 22, weight: .semibold))
                .foregroundColor(.white.opacity(0.85))
        }
    }

    // MARK: Interactive Scrubber

    private var scrubberBar: some View {
        let dur = max(model.track.duration, 1)
        let cur = min(max(model.displayedElapsed, 0), dur)
        let frac = cur / dur

        return VStack(spacing: 3) {
            GeometryReader { geo in
                let w = max(geo.size.width, 1)
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.white.opacity(0.16))
                        .frame(height: 5)
                    Capsule()
                        .fill(Color.white)
                        .frame(width: max(5, w * CGFloat(frac)), height: 5)
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { val in
                            let ratio = min(max(val.location.x / w, 0), 1)
                            model.isScrubbing = true
                            model.scrubSeconds = Double(ratio) * dur
                        }
                        .onEnded { val in
                            let ratio = min(max(val.location.x / w, 0), 1)
                            let target = Double(ratio) * dur
                            model.isScrubbing = false
                            onSeek(target)
                        }
                )
            }
            .frame(height: 15)

            HStack {
                Text(YTMusicModel.formatClock(cur))
                Spacer()
                Text(YTMusicModel.formatClock(dur))
            }
            .font(.system(size: 10.5, weight: .medium))
            .monospacedDigit()
            .foregroundColor(.secondary)
        }
    }

    // MARK: Transport Controls

    private var transportRow: some View {
        HStack(spacing: 14) {
            ShelfRoundButton(
                symbol: model.track.isLiked ? "hand.thumbsup.fill" : "hand.thumbsup",
                name: model.track.isLiked ? "Liked" : "Like track",
                tint: model.track.isLiked ? ytRed : nil,
                size: 30
            ) { onCommand(.toggleLike) }

            Spacer(minLength: 0)

            ShelfRoundButton(symbol: "backward.fill", name: "Previous track", size: 32) {
                onCommand(.previous)
            }

            ShelfRoundButton(
                symbol: model.track.isPlaying ? "pause.fill" : "play.fill",
                name: model.track.isPlaying ? "Pause" : "Play",
                tint: .white.opacity(0.22),
                size: 40
            ) { onCommand(.togglePlay) }

            ShelfRoundButton(symbol: "forward.fill", name: "Next track", size: 32) {
                onCommand(.next)
            }

            Spacer(minLength: 0)

            ShelfRoundButton(symbol: "arrow.up.forward.app", name: "Open YouTube Music window", size: 30, action: onOpenPopout)
        }
    }

    // MARK: Dedicated YT Music Volume Control (Independent of System Volume)

    private var volumeRow: some View {
        let volSymbol: String = model.isMuted || model.volume <= 0.01
            ? "speaker.slash.fill"
            : model.volume < 0.35 ? "speaker.wave.1.fill"
            : model.volume < 0.7 ? "speaker.wave.2.fill" : "speaker.wave.3.fill"

        return HStack(spacing: 8) {
            Button {
                onVolumeChange(model.volume, !model.isMuted)
            } label: {
                Image(systemName: volSymbol)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundColor(model.isMuted ? .secondary : .white)
                    .frame(width: 20)
            }
            .buttonStyle(.plain)
            .help(model.isMuted ? "Unmute Playr (YT)" : "Mute Playr (YT)")

            Slider(
                value: Binding(
                    get: { model.isMuted ? 0 : model.volume },
                    set: { onVolumeChange($0, $0 <= 0.005) }
                ),
                in: 0...1
            )
            .controlSize(.mini)
            .tint(.white)

            Text("\(Int(((model.isMuted ? 0 : model.volume) * 100).rounded()))%")
                .font(.system(size: 10.5, weight: .medium))
                .monospacedDigit()
                .foregroundColor(.secondary)
                .frame(width: 30, alignment: .trailing)
        }
        .padding(.horizontal, 10)
        .frame(height: 26)
        .background(Capsule().fill(Color.white.opacity(0.06)))
    }

    // MARK: Swipeable Albums / Playlists / Quick Picks Carousel

    private var libraryCarouselSection: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 5) {
                ForEach(YTMusicSection.allCases) { sec in
                    let active = model.selectedSection == sec
                    Button { onSelectSection(sec) } label: {
                        Text(sec.rawValue)
                            .font(.system(size: 10.5, weight: active ? .semibold : .medium))
                            .foregroundColor(active ? .white : .secondary)
                            .padding(.horizontal, 8)
                            .frame(height: 20)
                            .background(Capsule().fill(Color.white.opacity(active ? 0.16 : 0.05)))
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
                Button(action: onRefresh) {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundColor(.secondary)
                        .frame(width: 20, height: 20)
                }
                .buttonStyle(.plain)
                .help("Reload albums & playlists")
            }

            if model.shelfItems.isEmpty {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini)
                    Text("Loading \(model.selectedSection.rawValue.lowercased())…")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 74)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(model.shelfItems) { item in
                            ShelfMediaCard(item: item, accent: ytRed) {
                                onPlayItem(item)
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }
                .frame(height: 86)
            }
        }
    }
}

private struct ShelfMediaCard: View {
    let item: YTMusicShelfItem
    let accent: Color
    let onPlay: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: onPlay) {
            VStack(alignment: .leading, spacing: 4) {
                ZStack {
                    if let url = item.artworkURL {
                        AsyncImage(url: url) { img in
                            img.resizable().aspectRatio(contentMode: .fill)
                        } placeholder: {
                            Color.white.opacity(0.08)
                        }
                    } else {
                        Color.white.opacity(0.08)
                        Image(systemName: "music.note.list").foregroundColor(.secondary)
                    }
                    if hovering {
                        Color.black.opacity(0.45)
                        Image(systemName: "play.fill")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundColor(.white)
                    }
                }
                .frame(width: 60, height: 60)
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .stroke(Color.white.opacity(hovering ? 0.35 : 0.08), lineWidth: 0.75)
                )

                Text(item.title)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundColor(.white)
                    .lineLimit(1)
                    .frame(width: 60, alignment: .leading)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(ShelfPressStyle())
        .onHover { hovering = $0 }
        .help(item.subtitle.isEmpty ? "Play \(item.title)" : "Play \(item.title) — \(item.subtitle)")
    }
}

// MARK: - YT Music Tool-Specific Settings ----------------------------------------

struct YTMusicSettingsView: View {
    var onClearCookies: () async -> Void
    var onOpenPopout: () -> Void
    var onReload: () -> Void

    @State private var clearing = false
    @State private var clearedNote = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ShelfSettingsRow("Open YouTube Music Window") {
                ShelfSymbolButton(
                    symbol: "arrow.up.forward.app",
                    tooltip: "Open YouTube Music window",
                    action: onOpenPopout
                )
            }
            ShelfSettingsRow("Reload Player") {
                ShelfSymbolButton(
                    symbol: "arrow.clockwise",
                    tooltip: "Reload YouTube Music",
                    action: onReload
                )
            }
            ShelfSettingsRow("Clear Cookies & Sign Out") {
                ShelfSymbolButton(
                    symbol: "person.crop.circle.badge.xmark",
                    tooltip: "Clear cookies & sign out",
                    busy: clearing
                ) {
                    guard !clearing else { return }
                    clearing = true
                    clearedNote = false
                    Task {
                        await onClearCookies()
                        clearing = false
                        clearedNote = true
                    }
                }
            }
            if clearedNote {
                ShelfBanner(
                    "Cookies & session cleared. Open the window to sign in fresh.",
                    style: .success,
                    dismissLabel: "Dismiss notice",
                    onDismiss: { clearedNote = false }
                )
                .padding(.top, 2)
            }
        }
    }
}

// MARK: - Subtle Animated Equalizer (Respects Reduce Motion) ---------------------

private struct EqualizerBars: View {
    let isPlaying: Bool
    let color: Color

    var body: some View {
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        TimelineView(.animation(minimumInterval: 1 / 20, paused: !isPlaying || reduced)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            HStack(alignment: .bottom, spacing: 2) {
                ForEach(0..<4, id: \.self) { i in
                    let phase = sin(t * (4.5 + Double(i) * 1.1) + Double(i) * 1.3)
                    let height: CGFloat = !isPlaying ? 3 : (reduced ? 8 : CGFloat(4 + (phase + 1) * 5.5))
                    Capsule()
                        .fill(isPlaying ? color : Color.white.opacity(0.25))
                        .frame(width: 2.5, height: height)
                }
            }
            .frame(height: 15, alignment: .bottom)
        }
        .accessibilityHidden(true)
    }
}
