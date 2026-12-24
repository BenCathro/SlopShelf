# Authoring Tools for Slop Shelf

There are three kinds of tool:

1. **Built-in tools** (`Sources/Tools/<Name>/`): part of the app, each running as its own program (a "brain").
2. **Personal Swift tools**: made through **Sloppr** and compiled on the user's Mac. Start here for a new tool of your own. Coding agents follow [GUIDE.md](../Resources/SlopKit/GUIDE.md), with Cookr as the worked example.
3. **Drop-in tools** (`tool.json` + script or web page): the only kind the Slop Store can install for now.

---

## Path A: Built-In Tool

1. Create `Sources/Tools/MyTool/MyTool.swift` and add a `.target` in `Package.swift`.
2. Subclass `ShelfTool`:

```swift
import ShelfCore
import ShelfUI
import SwiftUI

@MainActor
public final class MyTool: ShelfTool {
    public init() {
        super.init(manifest: ShelfToolManifest(
            id: "my-tool",
            name: "My Tool",
            tagline: "Does something handy",
            symbol: "sparkles",
            category: .utilities,
            accent: .blue
        ))
    }

    public override func makeView() -> AnyView {
        AnyView(MyToolView(tool: self))
    }

    public override func canHandle(_ input: ShelfInput) -> ShelfInputMatch {
        if case .files(let urls) = input, !urls.isEmpty {
            return .fallback(label: "Drop into My Tool")
        }
        return .none
    }

    public override func handle(_ input: ShelfInput) -> Bool {
        // Process dropped files/URLs/text
        return true
    }
}
```

3. Implement lifecycle hooks as needed: `opened(byHand:)`, `keepsOpen`, `hasActiveWork`, `cancelAllWork()`, and update `self.badge` directly (`NotchController` observes all tools' badges automatically).
4. Describe its screen in `MyToolBrain.swift` with a `ToolBrain` (`Sources/BrainBridge/ToolBrain.swift`), using `Row`, `Button` and the rest of SlopKit. `DropprBrain.swift` is a short one to copy. `makeView()` is only drawn when `shelf.useOldTools` is on.
5. Register it in `Sources/SlopShelfApp/BuiltInBrains.swift` (its entry, `all` and `run`), and add it to `separateTools` in `SlopShelfApp.swift`.
6. Add unit tests in `Tests/SlopShelfTests/`, update the package map in [AGENTS.md](../AGENTS.md) and [CODEBASE_MAP.md](CODEBASE_MAP.md), and verify with `swift test` and `./scripts/build.sh`.
7. Read [AGENTS.md](../AGENTS.md) and [DESIGN_SYSTEM.md](DESIGN_SYSTEM.md) to ensure consistent controls, sizing, cancellation, and logging.

---

## Path B: Drop-In Tool (No Recompile Needed)

Drop-in tools live in `~/Library/Application Support/SlopShelf/Tools/<tool-id>/` and can be installed directly from a GitHub repo or registry via the **`+`** button in Slop Shelf.

### Island-Only Architecture Rules
- **Self-contained inside the 460pt island:** Never spawn a separate standalone desktop window or `.app` GUI as your tool's interface.
- **Main island face vs. Settings page:** Keep the main island UI lean and action-first; put persistent defaults and preferences into `"settings": [...]` in `tool.json` so Slop Shelf renders them natively in its swipeable **`<Tool> Settings`** card and persists them automatically.
- **Prefer `"kind": "web"`** (`index.html` + optional headless local helper scripts via `window.slopShelf.run(...)` / `spawn(...)`) for interactive or native-powered tools. Use `"kind": "script"` only for simple one-shot drop-and-run utilities.
- **Keep folders lightweight:** Max `500 KB` per file and `1.5 MB` total for Slop Store submission — compile any Swift CLI helpers lazily into `~/Library/Caches/SlopShelf/<tool-id>/` instead of committing compiled binaries or `.app` bundles.

### Folder Layout
```text
my-quick-tool/
├── tool.json        # Required manifest
├── index.html       # Island UI (kind: "web")
├── helper.py        # Optional headless helper script called via window.slopShelf.run/spawn
├── run.py           # Optional one-shot script (kind: "script")
└── icon.svg         # Optional 100×100 transparent SVG icon
```

### `tool.json` Schema (Web / Hybrid Tool — Preferred)
```json
{
  "id": "screen-recorder",
  "name": "Screenr",
  "version": "1.0.0",
  "tagline": "Compact island screen recorder with PAL framerates",
  "symbol": "record.circle",
  "category": "Media",
  "accent": "purple",
  "preferredSize": "standard",
  "kind": "web",
  "entrypoint": "index.html",
  "preferredHeight": 240,
  "settings": [
    { "id": "save_folder", "label": "Save Folder", "type": "folder", "defaultValue": "~/Movies" },
    { "id": "fps", "label": "Frame Rate", "type": "picker", "options": ["25 fps (PAL)", "50 fps (PAL)", "60 fps", "100 fps"], "defaultValue": "50 fps (PAL)" },
    { "id": "match_display_hz", "label": "Match Display Hz", "type": "toggle", "defaultValue": "true" }
  ],
  "permissions": [
    { "kind": "screenRecording", "reason": "Captures your display, window, or crop region and system audio." },
    { "kind": "microphone", "reason": "Records microphone audio and shows live input levels.", "optional": true }
  ]
}
```
WebView tools automatically receive Slop Shelf's dark/glass CSS variables (`--shelf-bg`, `--shelf-card`, `--shelf-surface`, `--shelf-surface-hover`, `--shelf-border`, `--shelf-accent`, `--shelf-blue`, `--shelf-green`, `--shelf-orange`, `--shelf-red`, `--shelf-text`, `--shelf-muted`, `--shelf-radius`, `--shelf-radius-card`) and the `window.slopShelf` JS bridge:
- **Settings:** `settings`, `getSettings()`, `setSetting(id, value)`, and `slopshelf:settings` event.
- **Local Headless Scripts:** `run(script, args?, env?)`, `spawn(script, args?, env?)`, `kill(runId)`, and `slopshelf:proc` event (strictly scoped to the tool folder and cleanly terminated on Cancel/Quit).
- **Page & reload rules:** `window.slopShelf` only works on pages in the tool's own folder, never in embedded frames, and web links open in the browser. File changes reload the page once nothing is running.
- **Island Chrome & macOS Integration:** `setBadge(badge)`, `notify(message, badge?)`, `setKeepsOpen(bool)`, `setHeight(px)`, `revealInFinder(path)`, `pickFolder(opts?)`, `getInput()`, `clearInput()`, `slopshelf:input` event, `copy(text)`, and `openURL(url)`.

### `tool.json` Schema (Simple One-Shot Script Tool)
```json
{
  "id": "pdf-shrink",
  "name": "PDF Shrink",
  "version": "1.0.0",
  "tagline": "Compress PDFs with Ghostscript",
  "symbol": "doc.zipper",
  "kind": "script",
  "entrypoint": "run.py",
  "interpreter": "/usr/bin/env",
  "interpreterArgs": ["python3"],
  "accepts": ["files"],
  "fileExtensions": ["pdf"],
  "settings": [
    {
      "id": "preset",
      "label": "Default Quality",
      "type": "picker",
      "options": ["screen", "ebook", "printer"],
      "defaultValue": "ebook"
    }
  ],
  "actionTitle": "Compress"
}
```

### How Script Tools Receive Input, Settings & Report Progress
- Slop Shelf passes per-run field values as `SLOP_FIELD_<UPPER_ID>`, persisted Settings-page preferences as `SLOP_SETTING_<UPPER_ID>` + `SLOP_SETTINGS_JSON`, and dropped file paths / URLs / text as `SLOP_INPUT_JSON` (plus positional file arguments).
- Printing `SLOP_PROGRESS <0.0-1.0> <optional message>` to stdout updates the Shelf's native progress bar and closed-notch pill automatically!
- Printing `SLOP_RESULT_FILE <path>` shows a **"Show in Finder"** button on completion.
