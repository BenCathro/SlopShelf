# Slop Shelf — Codebase Map (On-Demand Lookup)

> Use this file to jump straight to the right file, symbol, or test filter without scanning the repo.
> **Maintenance rule:** Update this map in the same commit whenever you add, rename, or remove targets, tools, major source files, or test suites.

---

## 1. `Sources/ShelfCore/` — Core Engine & Runtime

| File | Approx. Size | Key Types & Responsibilities |
|---|---:|---|
| `ShelfTool.swift` | ~420 | `ShelfTool` base class, `ShelfToolManifest`, `ShelfBadge`, `ShelfSizeClass`, `ShelfCategory`, `ShelfAccent`, `ShelfMaturity`, `ShelfInput`, `ShelfInputMatch`, `ShelfToolSummary`, `ShelfHostContext` protocol |
| `ShelfModel.swift` | ~425 | `ShelfModel` (`@MainActor` central state: enabled/pinned/ordered tools, selected tool, `ShelfSystemPane`, smart input routing `bestTool(for:)`, ephemeral `agentInspection`) |
| `NotchEngine.swift` | ~1,320 | **Large file — use outline/symbol lookup.** `ShelfMetrics`, `PanelState`, `NotchShape`, `NotchPanel`, `FirstClickHost`, `NotchRootView`, `NudgeState`, `NudgePanel`, `NotchController` (notched vs. non-notch floating island & mini-pill, hover/drag triggers, animations, multi-display persistence) |
| `ShelfConfig.swift` | ~210 | `ShelfConfig` (app constants, GitHub/worker URLs), `ShelfPaths` (App Support/Caches/logs), `ShelfStore` (namespaced `UserDefaults`), `ShelfVersion`, `ShelfError` |
| `ShelfPermissions.swift` | ~485 | `ShelfPermissionKind`, `ShelfPermissionRequirement`, `ShelfPermissionStatus`, `ShelfPermissions` (centralized macOS TCC checks, Move to Applications migration) |
| `ProcessRunner.swift` | ~455 | `ProcessRegistry` (`actor` tracking active child PIDs & temp dirs), `ProcessRunner` (cancellable process execution), `LineProcess` (a brain: own session, two-way lines), `LoginShellEnvironment` |
| `DependencyManager.swift` | ~225 | `ShelfLink` (https-only link for update prompts), `DependencySpec` (incl. `releasePage`), `DependencyManager` (atomic on-demand CLI binary downloads + version checks) |
| `DropInToolRuntime.swift` | ~2,040 | **Large file — use outline/symbol lookup.** `DropInManifest`, `DropInField`, `DropInPermission`, `RemoteToolCatalog`, `RemoteToolEntry`, `DropInToolManager`, `DropInTool` (WebView JS bridge v2 `window.slopShelf`, script execution, settings/env injection, path-traversal guard) |
| `DropInToolLifecycle.swift` | ~805 | `DropInToolCreatorRegistry`, `DropInDevShelfRegistry`, `DropInDevTestChecklistRegistry`, `DropInToolFiles` (tool ID checks, safe install/replace, Bin moves, change fingerprint), `DropInToolHistory` (snapshots/restore), `DropInToolStoreService` (preflight secret scan & submission), `ShelfDirectoryWatcher` (live hot-reload) |
| `Sources/SlopWire/` | Messages between the shelf and a tool's brain (`SlopNode`, `SlopToBrain`, `SlopToShelf`), and `SlopSession` (finds and stops everything a brain started) |
| `Sources/SlopKit/` | What a brain is written with (`SlopTool`, `@Live`, `@Saved`, `Row`, `Button`…). Copied into the app and compiled into personal tools |
| `Sources/ShelfBrains/` | Shelf side: `BrainBuilder` (compiles and caches), `BrainTool` (start, sleep, crash, freeze, live reload), `BrainNodeView` (drawing), `BrainToolManager` (finished tools and Sloppr's drafts), `DraftBar` (**Put on My Shelf** and **Options** under a draft). Tests for Sloppr's place right of the line: `WorkshopTests` |
| `Sources/ShelfCore/AlertOverShelf.swift` | Keeps questions in front of the open shelf. Tests: `AlertOverShelfTests` |
| `Sources/ShelfBrains/ToolGuard.swift` | What a personal Swift tool is blocked from until the user allows it, and where those choices are kept. Tests: `ToolPermissionTests` |
| `Sources/SlopShelfApp/BuiltInBrains.swift` | Built-in tools, each its own program (`Droppr (Slop Shelf)`…) running the app's code with `--brain <id>`. Playr is `Sources/Tools/YTMusic/PlayrBrain.swift` |
| `Sources/Tools/Slopper/SlopprBrain.swift` | The simpler Sloppr: first request, handover, setup guides, keep and undo. |
| `Sources/BrainBridge/ToolBrain.swift` | Runs a built-in tool's existing logic inside a brain: `ToolBrain` describes its screen (`DropprBrain.swift` is a short example), `BrainHost` stands in for the shelf |
| `Sources/Tools/DropZone/DropprBrain.swift` | Droppr as a brain. `DropZoneTool.swift` is the earlier version, used only with `shelf.useOldTools` |
| `Sources/Tools/ShortcutsPicker/ShortcuttrBrain.swift` | Shortcuttr as a brain: `ShortcutsPickerTool`'s logic with a new screen |
| `Sources/Tools/VidRippa/VidRipprBrain.swift` | VidRippr as a brain: `VidRippaTool`'s logic with a new screen. `DownloadRecords` notes running downloads so a crash can be reported and tidied up |
| `Sources/Tools/AppCleanse/DeletrBrain.swift` | Deletr as a brain: `AppCleanseTool`'s logic with a new screen |
| `Sources/Tools/AppCleanse/CleanseJournal.swift` | Notes a removal while it runs, so one that is cut short can still be recovered. Used by both versions of Deletr |
| `Resources/SlopKit/GUIDE.md` | The guide given to coding agents |
| `Resources/SlopKit/Cookr/` | The example tool: a small game with labelled code, copied beside the guide in every new project. Sloppr's **Try the Example** opens it. Tests: `CookrTests` |
| `AppUpdater.swift` | ~185 | `AppReleaseInfo`, `AppUpdater` (GitHub Releases checker + self-updater) |
| `FeedbackReporter.swift` | ~150 | `FeedbackCategory`, `FeedbackSubmissionResult`, `FeedbackReporter` (submits redacted diagnostics to Cloudflare feedback worker) |
| `ShelfLogger.swift` | ~100 | `ShelfLogger` (rotating file logger, `redact` for the home folder, `redactForSharing` also hides internet addresses) |

---

## 2. `Sources/ShelfUI/` — Design System & Shelf Chrome

| File | Approx. Size | Key Types & Responsibilities |
|---|---:|---|
| `ShelfClockField.swift` | ~125 | `ShelfClockField` (time box that fills from the right), `ClockEntry` |
| `ShelfTheme.swift` | ~855 | `ShelfTheme`, `.shelfGlass(...)`, `ShelfSwitchStyle`, `ShelfPressStyle`, `ShelfRoundButton`, `ShelfCapsuleLabel`, `ShelfCapsuleButton`, `ShelfSymbolButton`, `ShelfRemoveButton`, `ShelfMaturityBadge`, `ShelfDevBadge`, `ShelfSettingsRow`, `ShelfCapsuleMenu`, `ShelfBanner`, `ShelfErrorBanner`, `ShelfLinkRow` (banner links), `ShelfUpdateNotice`, `ShelfUpdateRow` (shared update message + Settings row), `ShelfBadgeView`, `ShelfTabProgressBar` |
| `ShelfChromeViews.swift` | ~2,010 | **Large file — use outline/symbol lookup.** `ShelfShellView` (header tabs, swipe navigation, active tool/pane switching), `ShelfNudgeView` (closed-shelf notification pill), `ToolLibraryView` (`+` Slop Store & Your Slop Shelf manager), `ShelfSettingsView`, `ShelfFeedbackView` |
| `ShelfPermissionViews.swift` | ~1,090 | **Large file — use outline/symbol lookup.** `ShelfPermissionsUIState`, `ShelfPermissionSymbolButton`, `ShelfPermissionsSettingsSection`, `ShelfPermissionCallout` |
| `ShelfLogos.swift` | ~455 | `ShelfBrand`, `ShelfIconPaths` (`100×100` optical keyline paths), `VidRipprIconView`, `DropprIconView`, `DeletrIconView`, `SlopprIconView`, `ShelfLogoView`, `ShelfAppIconView` |

---

## 3. `Sources/Tools/` — Native Built-In Tools

Each tool runs as its own program, with its screen in `*Brain.swift` (listed in section 1). `*View.swift` is the earlier screen, used only with `shelf.useOldTools`. The files: `*Tool.swift` (`ShelfTool` subclass + `@MainActor` model), `*Engine.swift` (headless logic/IO), and `*View.swift` (SwiftUI UI + tool settings section).

| UI Name / Folder | Files & Key Symbols |
|---|---|
| **VidRippr** (`Sources/Tools/VidRippa/`) | `VidRippaTool.swift` (~985: `DownloadJob`, `VidRippaModel`, `VidRippaTool`) · `VidRippaEngine.swift` (~1,050: `VidRippaDependencies`, `HardwareDecoders`, `VideoEditor`, `VidRippaFormat`, `EncodeQueue`, `VidRippaPipeline`) · `VideoSite.swift` (recognised sites' links and names) · `IPv4Relay.swift` (keeps ffmpeg on IPv4 for part of a YouTube video) · `ClipTime.swift` (From and To boxes, `ClipChoice`) · `PastDownloads.swift` · `VidRippaView.swift` (~640: `VidRippaView`, `QualityMenuController`, `VidRippaSettingsSection`, `SetupProgressView`) |
| **Droppr** (`Sources/Tools/DropZone/`) | `DropZoneTool.swift` (~270: `StagedFile`, `DropZoneModel`, `DropZoneTool`) · `DropZoneView.swift` (~405: `DropZoneView`, `DropZoneSettingsSection`, AppKit multi-file drag-out & QuickLook) |
| **Deletr** (`Sources/Tools/AppCleanse/`) | `AppCleanseEngine.swift` (~2,439, **large file**: `AppArtifact`, `AppScanResult`, `RecentlyDeletedApp`, `DeletionLogEntry`, `AppCleanseTrashStore`, `AppCleanseHistoryStore`, `AppCleanseEngine`) · `AppCleanseProcesses.swift` (~75: `AppProcess`, `AppProcessFinder` — finds/stops background programs) · `AppCleanseLeftovers.swift` (~155: startup files by what they launch, Terminal shortcuts, hidden home folders + content warnings) · `AppCleanseTool.swift` (~641: `TrashChangeMonitor`, `AppCleanseModel`, `AppCleanseTool`) · `AppCleanseView.swift` (~680: `AppCleanseView`) |
| **Sloppr** (`Sources/Tools/Slopper/`) | `SlopperEngine.swift` (~1,230, **large file**: `DesktopAgentKind`, `CodingAgentKind`, `SlopDraftItem`, `ShippedSlopItem`, `HandoffSession`, `MacHardwareProfile`, `SlopperEngine`) · `SlopperTool.swift` (~915, **large file**: `SlopperModel`, `SlopperTool`) · `SlopperView.swift` (~1,215, **large file**: `SlopperView`, `SlopperSettingsView`) |
| **Shortcuttr** (`Sources/Tools/ShortcutsPicker/`) | `ShortcutsTool.swift` (~410: `ShortcutEntry`, `ShortcutsModel`, `ShortcutsCLI`, `ShortcutsPickerTool`) · `ShortcutsView.swift` (~280: `ShortcutsView`) |
| **Playr (YT)** (`Sources/Tools/YTMusic/`) | `YTMusicTool.swift` (~295: `YTMusicModel`, `YTMusicTool`) · `YTMusicBackend.swift` (~475: `YTMusicSource`, `YTMusicTrack`, `YTMusicBackend`) · `YTMusicWebEngine.swift` (~700: `YTMusicShelfItem`, `YTMusicSection`, `YTMusicWebEngine`) · `YTMusicView.swift` (~425: `YTMusicView`, `YTMusicSettingsView`) |

---

## 4. App Entry Point, Scripts & Supporting Infra

| Path | Responsibility |
|---|---|
| `Sources/SlopShelfApp/SlopShelfApp.swift` (~560) | `SlopShelfEntry`, `AppDelegate` (`ShelfHostContext`, menu bar lazy `menuNeedsUpdate`, `builtInTools`, `DistributedNotificationCenter` agent inspection), and headless `--cli` / `--plan` / `--formats` / `--check-tools` harness |
| `scripts/build.sh` | Builds `arm64` release binary, assembles `dist/SlopShelf.app` + `dist/SlopShelf.zip` (bumps `scripts/.build_number`) |
| `scripts/programs.sh`, `scripts/Launcher.c` | Puts the shared code (`libSlopShelfMain.dylib`) into the app, with a tiny named launcher for the shelf and each built-in tool. `Sources/Launcher/` does the same job for `swift build` and the tests |
| `scripts/trial.sh` + `trial/` | Builds the separate "Slop Shelf Trial" test app and its sample tools |
| `scripts/verify.sh` | `hygiene`, `fast [filter]` or `full`: checks for banned calls, then runs tests |
| `scripts/release.sh` | Tests, builds, tags and publishes GitHub Release + zip artifact for in-app auto-updater |
| `scripts/generate_app_icon.swift` | Generates `Resources/AppIcon.icns` with optical drip borders |
| `infra/feedback-worker/` | Cloudflare Worker (`wrangler.toml`, `src/index.js`, `deploy.sh`) powering 1-click Feedback → GitHub Issues and Slop Store submissions |
| `registry.json` | Remote Slop Store drop-in tool catalog |
| `docs/example-dropin-tool/` | Reference `tool.json` + `run.py` drop-in example |

---

## 5. Fast Test Filters (`Tests/SlopShelfTests/SlopShelfTests.swift`)

Most unit tests live in one file, inside `SlopShelfTests` and `ShelfSafetyTests`; Deletr's process and leftover tests are in `AppCleanseLeftoversTests.swift`. Run a single subsystem fast with `swift test --filter <pattern>`:

| Subsystem | Filter Pattern (`swift test --filter ...`) | What It Covers |
|---|---|---|
| Core / Utils | `VersionComparison` · `LogRedaction` · `ReportsHideInternet` · `SmartInputRouting` · `AppUpdater` | Version semver, log redaction, tool routing priorities, update dismissal |
| Notch / Pill / Badges | `NonNotchFloatingPill` · `Badge` · `AgentInspection` | Non-notch alignment & morphing, badge auto-switch/clear, ephemeral Peekaboo inspection |
| Permissions | `Permissions` | Centralized permission states, guidance, declarations |
| Data safety, reloads, bridge access, updater swap | `ShelfSafetyTests` | Bin/snapshot on remove, publish & restore; running tools survive refreshes; bridge limited to the tool page; Cancel then Run; update rollback; display switching |
| Drop-In Runtime | `DropIn` · `BridgeV2` · `DevDraft` · `DevShelf` · `DevTestChecklist` · `GraduatedStoreTool` · `EditButtonVisibility` | Manifest decoding, JS bridge v2, settings/env, path traversal, snapshots, secret scan, hot-reload |
| Droppr brain | `DropprBrainTests` | Real brain, own settings. `BrainTestCase` is the shared base |
| Shortcuttr brain | `ShortcuttrBrainTests` | Uses a stand-in for `/usr/bin/shortcuts` (`SLOPSHELF_SHORTCUTS_CLI`, debug builds only) |
| VidRippr brain | `VidRipprBrainTests` | Stand-in download tools. `VIDRIPPR_BIN=<folder>` also downloads a local clip with the real ones; adding `VIDRIPPR_LINKS="<link> <link>"` saves real videos |
| VidRippr sites | `VidRipprSitesTests` | Stream choice, silent videos, frame rates, links, posts with several videos and login messages, times typed as digits, using stream lists from real posts. Also the IPv4 relay; `VIDRIPPR_BIN=<folder> VIDRIPPR_PART=<YouTube link>` saves a real part |
| Deletr brain | `DeletrBrainTests` | Throwaway home folder and app, with a folder in place of the Bin and a script in place of the admin prompt (`SLOPSHELF_TEST_BIN`, `SLOPSHELF_TEST_ADMIN`, debug builds only) |
| Brains | `BrainTool` | Crash, freeze, sleep, live reload, speed; `BRAIN_SNAPSHOTS=<folder>` saves pictures |
| Simpler Sloppr | `SlopprBrain` | Handover, preview, keep, change, undo, crash, freeze, Quit, setup guides |
| VidRippr | `IntermediateStream` · `TimeParsing` · `SafeName` · `EditorConversion` | Stream detection, time parsing, filename sanitization, editor rules |
| Deletr | `AppCleanse` · `TrashChangeMonitor` | Strict matching, deep scan, companion apps, Bin reconciliation, deletion log, trash monitor, permanent-delete consent, cancelled admin prompts, background programs, startup files, Terminal shortcuts, hidden folders |
| Sloppr | `Slopper` | Hardware summary, draft brief, ready-to-test detection, error/badge clearing |
| Sloppr's place beside the shelf | `WorkshopTests` | Drafts, dots and what removing a tool does |
| Personal tool permissions | `ToolPermissionTests` | What `ToolGuard` blocks until allowed |
| Example tool | `CookrTests` | Cookr compiles and works |
| Shortcuttr | `Shortcuts` | CLI parsing, notification badge clearing |
| Playr (YT) | `YTMusic\|Playr` | Payload parsing, volume held against YouTube's page, clock formatting, shelf item parsing; `PLAYR_LIVE=1` asks YouTube for a real song |

---

## 6. Agent Visual Inspection (Peekaboo)

Slop Shelf's island normally floats at macOS menu-bar/notch overlay window levels, which capture tools ignore by default. An **ephemeral** inspection mode (`ShelfModel.agentInspection`) is wired into `NotchController` and `AppDelegate`:

- **Never persisted to `UserDefaults`** and hidden from Release Settings (`#if DEBUG` only), so users never get stuck in test mode across launches.
- **Live toggle (no relaunch needed):** Post `DistributedNotificationCenter` notification `local.slopshelf.agentInspection` with object `"on"` or `"off"` (handled automatically by `peekaboo_open_app(app="SlopShelf")` and `peekaboo_end_inspection(app="SlopShelf")`).
- **Launch flag / env var (for fresh test builds):** Launch with `--agent-inspect` or `SLOPSHELF_AGENT_INSPECT=1`.
- **Workflow:** Call `peekaboo_open_app` → `peekaboo_see` (inspect screenshot) → always call `peekaboo_end_inspection` when done so normal menu-bar levels and auto-close behavior are restored.
- **Note:** Rebuild/relaunch Slop Shelf once after modifying `ShelfCore` or `SlopShelfApp` so the live binary reflects changes.
