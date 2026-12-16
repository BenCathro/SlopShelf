# Authoring Tools for Slop Shelf

Slop Shelf supports **two** ways to add tools (Hybrid Architecture):

1. **Native Swift Tools** (`Sources/Tools/<Name>/`) — compiled into the app for full 60fps SwiftUI/AppKit power, VideoToolbox, MediaRemote, drag-out sessions, and zero Gatekeeper friction.
2. **Drop-In GitHub Tools** (`tool.json` + script or WebView) — installed in 1 click from GitHub via the Shelf's **`+`** button with zero recompilation.

---

## Path A: Native Swift Tool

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
            accentColor: .blue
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

3. Register it in `Sources/SlopShelfApp/SlopShelfApp.swift` inside `builtInTools`.
4. Read [AGENTS.md](../AGENTS.md) and [DESIGN_SYSTEM.md](DESIGN_SYSTEM.md) to ensure consistent controls, sizing, cancellation, and logging.

---

## Path B: Drop-In GitHub Tool (No Recompile Needed)

Drop-in tools live in `~/Library/Application Support/SlopShelf/Tools/<tool-id>/` and can be installed directly from a GitHub repo or registry via the **`+`** button in Slop Shelf.

### Folder Layout
```text
my-quick-tool/
├── tool.json        # Required manifest
├── run.py           # Optional script (kind: "script")
└── index.html       # Optional mini UI (kind: "web")
```

### `tool.json` Schema (Script Tool)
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
  "fields": [
    {
      "id": "preset",
      "label": "Quality",
      "type": "picker",
      "options": ["screen", "ebook", "printer"],
      "defaultValue": "ebook"
    }
  ],
  "actionTitle": "Compress"
}
```

### How Script Tools Receive Input & Report Progress
- Slop Shelf passes field values as environment variables `SLOP_FIELD_<UPPER_ID>` and dropped file paths / URLs as `SLOP_INPUT_JSON` (and positional arguments).
- Printing `SLOP_PROGRESS <0.0-1.0> <optional message>` to stdout updates the Shelf's native progress bar and closed-notch pill automatically!
- Printing `SLOP_RESULT_FILE <path>` shows a **"Show in Finder"** button on completion.

### `tool.json` Schema (WebView Tool)
```json
{
  "id": "json-pretty",
  "name": "JSON Formatter",
  "version": "1.0.0",
  "tagline": "Format and inspect JSON",
  "symbol": "curlybraces",
  "kind": "web",
  "entrypoint": "index.html",
  "preferredHeight": 260
}
```
WebView tools automatically receive Slop Shelf's dark/glass CSS variables (`--shelf-bg`, `--shelf-surface`, `--shelf-accent`, `--shelf-text`, `--shelf-radius`) and a `window.slopShelf` JS bridge (`copy(text)`, `notify(text)`, `openURL(url)`).
