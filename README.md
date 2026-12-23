# Slop Shelf

![Status: Beta (should work)](https://img.shields.io/badge/Slop_Shelf-Beta_(should_work)-2F8BFF?style=flat-square)
![Platform: macOS 13+ Apple Silicon](https://img.shields.io/badge/macOS-13%2B_Apple_Silicon-black?style=flat-square)

A native macOS Dynamic Island–style utility shelf for vibe-coded tools, designed for Apple Silicon Macs (macOS 13+).

- **Notched MacBooks:** Blends seamlessly behind the physical camera notch.
- **Non-Notch Displays (Studio Display, external monitors, Mac Studio):** Zero clutter when idle (invisible top-edge trigger), floating rounded island sliding smoothly underneath the menu bar when open, and an optional floating mini-pill below the menu bar while tasks are active — never covers app menus.
- **One Program per Tool:** Every built-in tool, and each Swift tool you make, runs on its own behind the shelf, so a crash or freeze in one doesn't stop the others.
- **Hybrid Tool Architecture:**
  - **Built-in Native Swift Tools** (installed individually via **Slop Manager (`+`)**, two-finger horizontal swipe between tools, drag-handle reordering, and smart clipboard/drag auto-switching).
  - **Drop-In GitHub & Personal Tools** (`tool.json` + script or themed WebView) installable in 1 click or vibe-coded directly via **Sloppr** into **DIY Slop**.
- **Built for Sharing:** In-app GitHub Releases updater (no re-quarantine on updates!) and 1-click **Report Issue → GitHub Issues** with redacted diagnostics.

## Included Tools (via Slop Store)

| Tool | Status | What it does |
|---|---|---|
| **VidRippr** | **Beta (should work)** | Downloads best-quality video ready for DaVinci Resolve, Final Cut Pro, or Premiere Pro, avoiding re-encoding whenever your Mac decodes in hardware. |
| **Droppr** | **Alpha (might work)** | Reference-only file & folder staging tray with real AppKit multi-file drag-out ("Drag All"), QuickLook thumbnails, AirDrop/Share picker, and optional keep-after-drag mode. |
| **Deletr** | **Alpha (might work)** | Deep macOS app uninstaller scanning 28+ user & system Library paths (Containers, Group Containers, LaunchDaemons, PrivilegedHelperTools, caches) with reversible Trash + batched Touch ID / Admin removal. |
| **Sloppr** | **Alpha (might work)** | Takes your idea for a tool, hands it to a coding agent on your Mac, and shows the tool beside it as it's built. Your own tools live in **DIY Slop**, and deleted ones can be restored until you empty the Bin. |
| **Shortcuttr** | **Alpha (might work)** | Searchable, pinnable Apple Shortcuts picker with folder filters, drag-and-drop file/text inputs (`-i`), live cancel, interactive fallback, and copyable text output. |
| **Playr (YT)** | **Alpha (might work)** | Built-in WebKit YouTube Music player with native MacBook media keys (`MPRemoteCommandCenter`), independent volume control, swipeable Quick Picks / Playlists / Albums carousel, and 1-click Clear Cookies & Sign Out. |

*(Planned next: VidSend.)*

## Building & Testing

```zsh
swift test
./scripts/build.sh
```

Outputs `dist/SlopShelf.app` and `dist/SlopShelf.zip`.

## Documentation
- [AGENTS.md](AGENTS.md) — Static rules, package map & fast verification commands for AI agents
- [docs/CODEBASE_MAP.md](docs/CODEBASE_MAP.md) — On-demand file, symbol & test-filter lookup map
- [docs/DECISIONS.md](docs/DECISIONS.md) — Architectural decisions & rejected dead-ends log
- [NEXT-UP.md](NEXT-UP.md) — Active work queue & recently shipped items
- [docs/DESIGN_SYSTEM.md](docs/DESIGN_SYSTEM.md) — Layout, sizing, surface & interaction standards
- [docs/TOOL_AUTHORING.md](docs/TOOL_AUTHORING.md) — Building Native Swift tools & Drop-In GitHub tools
- [docs/GITHUB_SETUP.md](docs/GITHUB_SETUP.md) — Publishing releases, `registry.json`, and 1-click Feedback Worker
