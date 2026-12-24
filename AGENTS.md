# Slop Shelf — Agent & Contributor Guidelines

> Keep this file **100% static and model-agnostic** (no timestamps, git hashes, build numbers, or task queues).
> **Read on demand:** Symbol/test/Peekaboo lookup → [docs/CODEBASE_MAP.md](docs/CODEBASE_MAP.md) · Decisions/dead ends → [docs/DECISIONS.md](docs/DECISIONS.md) · Active queue → [NEXT-UP.md](NEXT-UP.md) · UI/styling → [docs/DESIGN_SYSTEM.md](docs/DESIGN_SYSTEM.md) · New/drop-in tools → [docs/TOOL_AUTHORING.md](docs/TOOL_AUTHORING.md) · Releases/Worker → [docs/GITHUB_SETUP.md](docs/GITHUB_SETUP.md).

## 1. Swift Package Map & UI↔Code Names

Swift 5.9, macOS 13.0+, `arm64`, 4-space indentation (see `.editorconfig`). User-facing names differ from Swift targets/folders:

| UI Name | Tool ID | Swift Target | Folder | Role |
|---|---|---|---|---|
| *(Core)* | — | `ShelfCore` | `Sources/ShelfCore/` | `ShelfTool`, `ShelfModel`, `NotchController`, `ProcessRunner`, `DependencyManager`, `DropInToolRuntime`, `ShelfPermissions`, `AppUpdater`, `FeedbackReporter`, `ShelfLogger` |
| *(UI)* | — | `ShelfUI` | `Sources/ShelfUI/` | `ShelfTheme`, Liquid Glass controls, `ShelfLogos`, `ShelfChromeViews`, `ShelfPermissionViews` |
| *(App)* | — | `SlopShelfApp` | `Sources/SlopShelfApp/` | The app itself, started by `Sources/Launcher/` or `scripts/Launcher.c` (`AppDelegate`, `BuiltInBrain`, `ShelfHostContext`, lazy menu bar, tool registration, `--cli`) |
| *(Brains)* | — | `SlopWire`, `SlopKit`, `ShelfBrains`, `BrainBridge` | `Sources/<target>/` | Tools that run as their own program: messages, what a tool is written with, the shelf's side, and the bridge for built-in tools |
| **VidRippr** | `vidrippa` | `VidRippaTool` | `Sources/Tools/VidRippa/` | Hardware-aware video downloader (`yt-dlp` / `ffmpeg`) |
| **Droppr** | `dropzone` | `DropZoneTool` | `Sources/Tools/DropZone/` | Reference-only file staging tray & multi-file drag-out |
| **Deletr** | `appcleanse` | `AppCleanseTool` | `Sources/Tools/AppCleanse/` | Deep app uninstaller, Bin reconciliation, Deletion Log |
| **Sloppr** | `slopper` | `SlopperTool` | `Sources/Tools/Slopper/` | Hands tool ideas to a coding agent and keeps your own tools (**DIY Slop**) |
| **Shortcuttr** | `shortcuts` | `ShortcutsPickerTool` | `Sources/Tools/ShortcutsPicker/` | Searchable/pinnable Apple Shortcuts runner |
| **Playr (YT)** | `ytmusic` | `YTMusicTool` | `Sources/Tools/YTMusic/` | WebKit YouTube Music player + media keys |
| *(Tests)* | — | `SlopShelfTests` | `Tests/SlopShelfTests/` | All XCTests: `SlopShelfTests.swift`, plus one file per brain or subsystem |

Personal and drop-in tools live outside the repo at `~/Library/Application Support/SlopShelf/Tools/`.

## 2. Large Files (Search & Read Bounded Ranges, Not Whole)

- `Sources/Tools/AppCleanse/AppCleanseEngine.swift` (~2,450) · `Sources/ShelfUI/ShelfChromeViews.swift` (~2,000)
- `Sources/ShelfCore/DropInToolRuntime.swift` (~2,050) · `Tests/SlopShelfTests/SlopShelfTests.swift` (~2,450)
- `Sources/ShelfCore/NotchEngine.swift` (~1,300) · `Sources/Tools/Slopper/SlopperView.swift` & `SlopperEngine.swift` (~1,200 each)
- `Sources/ShelfUI/ShelfPermissionViews.swift` (~1,100) · `Sources/Tools/VidRippa/VidRippaEngine.swift` (~1,050) · `VidRippaTool.swift` (~1,000) · `Sources/Tools/Slopper/SlopperTool.swift` (~950)

## 3. Fast Inner-Loop Verification

```zsh
./scripts/verify.sh fast AppCleanse                                                # Hygiene checks + targeted test
./scripts/verify.sh full                                                           # Hygiene checks + full swift test
swift build --target ShelfCore                                                     # Fast targeted compile
./scripts/trial.sh                                                                 # Separate "Slop Shelf Trial" app to try by hand
./scripts/build.sh                                                                 # arm64 release -> dist/SlopShelf.app + .zip
```

> `./scripts/build.sh` bumps `scripts/.build_number` — revert it (`git checkout -- scripts/.build_number`) before committing non-release work.

## 4. Hard Rules for Every Tool

- **Concurrency & Processes:** Mark all `ObservableObject` view models and `ShelfTool` subclasses `@MainActor`; never mutate `@Published` off-main. Never spawn raw `Process()` — always use `ProcessRunner.run(...)` so Cancel/Quit terminates children (`SIGTERM`→`SIGKILL`) and cleans temp dirs. No mutable global state. Throttle CLI progress updates (≤10 Hz or ≥0.5% delta). Never rebuild `NSMenu` on progress ticks (`menuNeedsUpdate(_:)` is lazy).
- **UI & Dynamic Island:** Use `ShelfUI` components, `ShelfTheme` tokens, `.shelfGlass(...)` (macOS 26+ Liquid Glass with 13–15 fallback), and `.standard` (`460pt`) width by default. No window chrome/title bars; keep content within ~80% screen height. Use `@StateObject` (never `@State`) for `NSObject`/reference helpers; cache derived collections in `@MainActor` state instead of sorting in `body`; add `.help(...)` and `.accessibilityLabel(...)` on icon-only buttons.
- **Storage, Deps & Safety:** Namespace `UserDefaults` via `tool.<id>.<key>` / `ShelfStore(toolID:)`. Download external CLI binaries on-demand via `DependencyManager` (atomic `replaceItemAt`, clean temp archives in `defer`, never bundle in repo). Log via `ShelfLogger.shared.log(...)` (never `print()` in GUI paths, no per-call `DateFormatter`, no secrets). Implement `canHandle(_:)` for smart auto-switch routing.
- **Visual Inspection (Peekaboo):** `ShelfModel.agentInspection` is strictly ephemeral (`#if DEBUG` only, never persisted in `UserDefaults`) and toggled live via `local.slopshelf.agentInspection` — see [docs/CODEBASE_MAP.md](docs/CODEBASE_MAP.md#6-agent-visual-inspection-peekaboo).

## 5. Verification & Shipping

- `swift test` passes with zero failures; `./scripts/build.sh` produces a clean `arm64` bundle.
- Verify **notched** and **non-notch** display paths (zero menu-bar overlap idle or active) and confirm **Cancel** / **Quit while active** leave zero orphaned processes (`ps aux`).
- Update [docs/CODEBASE_MAP.md](docs/CODEBASE_MAP.md) (and this file only if targets/tools/commands change) in the same commit when adding or renaming major files/targets.
- **Always prompt the user to run `./scripts/release.sh <version> "<notes>"`** after completing a release-ready build.
