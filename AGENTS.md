# Slop Shelf — Agent & Contributor Guidelines

> Read this file completely before creating or modifying any tool in **Slop Shelf**.
> These rules keep vibe-coded tools visually consistent, fast, safe across macOS 13–26 on Apple Silicon, and easy to share with friends and colleagues.

---

## 1. Architecture Overview

Slop Shelf is a modular Swift Package (`arm64`, macOS 13.0+):

| Target | Responsibility |
|---|---|
| `Sources/ShelfCore` | Tool protocol (`ShelfTool`), smart input routing, window/notch/floating-island engine, cancellable `ProcessRunner`, atomic `DependencyManager`, rotating `ShelfLogger`, `DropInToolRuntime`, `AppUpdater`, `FeedbackReporter`. |
| `Sources/ShelfUI` | Shared Apple HIG + Liquid Glass component library (`ShelfTheme`, `ShelfGlass`, `ShelfCard`, `ShelfRoundButton`, `ShelfCapsuleButton`, `ShelfSwitch`, `ShelfProgressBar`, `ShelfBanner`, `ShelfDropTarget`, etc.) and the Shelf's chrome (pinned tabs, `+` Tool Library, Settings, Feedback sheet). |
| `Sources/Tools/<ToolName>` | Self-contained first-party native tools (e.g., `VidRippa`). Each tool lives in its own folder and imports only `ShelfCore` and `ShelfUI`. |
| `Sources/SlopShelfApp` | Thin app entry point (`AppDelegate`, menu bar status item, tool registration, CLI harness). |
| `~/Library/Application Support/SlopShelf/Tools/` | Drop-in GitHub-installable tools (`tool.json` + script or WebView). |

---

## 2. Hard Rules for Every Tool

### Concurrency & Lifecycle
1. **Mark all `ObservableObject` view models and `ShelfTool` subclasses `@MainActor`.** Never mutate `@Published` state off the main actor.
2. **Never spawn raw `Process()` directly.** Always use `ProcessRunner.run(...)` so:
   - Swift `Task` cancellation immediately terminates the child process (`SIGTERM` → `SIGKILL` fallback).
   - Quitting Slop Shelf cleanly terminates active child processes and deletes registered temporary directories.
3. **No mutable global state.** Avoid top-level `var` caches or callback closures. Use an `actor`, `@MainActor` model, or explicit closures.
4. **Throttle high-frequency progress updates.** Pipe output from CLI tools (`ffmpeg`, `yt-dlp`, `rclone`, etc.) must be throttled (at most ~10 Hz or ≥0.5% delta) before updating `@Published` properties.
5. **Never rebuild `NSMenu` on progress ticks.** AppKit invokes `menuNeedsUpdate(_:)` lazily when opened.

### UI & Design Consistency
6. **Use `ShelfUI` components and `ShelfTheme` tokens** — do not invent ad-hoc button styles, custom dark backgrounds, or mismatched fonts. See [docs/DESIGN_SYSTEM.md](docs/DESIGN_SYSTEM.md).
7. **Default to `.standard` width (`460pt`).** Only override `preferredSize` (`.compact` = `380pt`, `.wide` = `560pt`) if the tool genuinely requires it.
8. **Respect Dynamic Island ergonomics:**
   - Never rely on window chrome or title bars.
   - Use `@StateObject` (never `@State`) for `NSObject` / reference-type helpers inside SwiftUI views.
   - Cache derived models (format lists, filtered arrays) in `@MainActor` state instead of re-sorting inside `body`.
   - Always provide `.help(...)` tooltips and `.accessibilityLabel(...)` on icon-only buttons.
   - Always support Liquid Glass on macOS 26+ via `.shelfGlass(...)` with a clean translucent fallback on macOS 13–15.
   - Keep `body` content concise so it fits comfortably without excessive scrolling (max ~80% of screen height).

### Storage, Dependencies & Safety
9. **Namespace all `UserDefaults` keys** with `tool.<id>.<key>` (or use `ShelfStore(toolID:)`).
10. **Use `DependencyManager`** for any external CLI binary (`yt-dlp`, `ffmpeg`, `rclone`, etc.). Never bundle large third-party binaries inside the repo; download on-demand only when the user enables/uses the tool, clean up temp archives in `defer`, and install atomically with `replaceItemAt`.
11. **Use `ShelfLogger.shared.log(...)`** — never `print()` in GUI paths and never create per-call `DateFormatter`s. Avoid logging user secrets, auth tokens, or full private file paths unnecessarily (the feedback reporter also redacts home directory paths).
12. **Support `canHandle(_ input: ShelfInput)`** when your tool accepts dragged URLs, files, images, or clipboard content so smart auto-switching routes inputs cleanly.

---

## 3. Adding a New Native Tool (Checklist)

1. Create `Sources/Tools/<YourTool>/` and add a target to `Package.swift`.
2. Subclass `ShelfTool` (in `ShelfCore`), providing:
   - `manifest`: `id`, `name`, `tagline`, `symbol`, `category`, `accentColor`, `defaultEnabled`, `defaultPinned`, `preferredSize`.
   - `makeView() -> AnyView` using `ShelfUI` components.
   - `canHandle(_ input: ShelfInput) -> ShelfInputMatch` & `handle(_ input: ShelfInput) -> Bool`.
   - `opened(byHand: Bool)`, `keepsOpen`, `hasActiveWork`, `cancelAllWork()`.
   - Update `self.badge` (`ShelfBadge?`) directly — `NotchController` automatically observes all tools' badges.
3. Register the tool in `Sources/SlopShelfApp/SlopShelfApp.swift`.
4. Add unit tests in `Tests/SlopShelfTests/`.
5. Build and test with `./scripts/build.sh` and `swift test`.

---

## 4. Verification & Shipping Any Change

- `swift test` passes with zero failures.
- `./scripts/build.sh` produces a clean `arm64` `dist/SlopShelf.app` and `dist/SlopShelf.zip`.
- Test on both a **notched display** and a **non-notch display** (verify zero menu-bar overlap when idle and when an active pill is showing).
- Verify **Cancel** and **Quit while active** leave zero orphaned child processes (`ps aux`).
- **Always prompt the user to run `./scripts/release.sh <version> "<notes>"`** after completing a new tool build or release-ready update so friends and colleagues receive it automatically.

---

## 5. Agent Visual Inspection (Peekaboo)

Slop Shelf's island normally floats at macOS menu-bar/notch overlay window levels, which capture tools ignore by default. An **ephemeral** inspection mode (`ShelfModel.agentInspection`) is wired into `NotchController` and `AppDelegate`:

- **Never persisted to `UserDefaults`** and hidden from Release Settings (`#if DEBUG` only), so users never get stuck in test mode across launches.
- **Live toggle (no relaunch needed):** Post `DistributedNotificationCenter` notification `local.slopshelf.agentInspection` with object `"on"` or `"off"` (handled automatically by `peekaboo_open_app(app="SlopShelf")` and `peekaboo_end_inspection(app="SlopShelf")`).
- **Launch flag / env var (for fresh test builds):** Launch with `--agent-inspect` or `SLOPSHELF_AGENT_INSPECT=1`.
- **Workflow:** Call `peekaboo_open_app` → `peekaboo_see` (inspect screenshot) → always call `peekaboo_end_inspection` when done so normal menu-bar levels and auto-close behavior are restored.
- **Note:** Only `SlopShelf` builds containing this refactor respond to `local.slopshelf.agentInspection`—rebuild/relaunch Slop Shelf once after pulling or modifying `ShelfCore` / `SlopShelfApp`.
