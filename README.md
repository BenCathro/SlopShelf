# Slop Shelf

A native macOS Dynamic Island–style utility shelf for vibe-coded tools, designed for Apple Silicon Macs (macOS 13+).

- **Notched MacBooks:** Blends seamlessly behind the physical camera notch.
- **Non-Notch Displays (Studio Display, external monitors, Mac Studio):** Zero clutter when idle (invisible top-edge trigger), floating rounded island cleanly **below** the menu bar when open, and an optional floating mini-pill below the menu bar while tasks are active — never covers app menus.
- **Hybrid Tool Architecture:**
  - **Built-in Native Swift Tools** (toggled individually via **`+`**, pinned favorites + two-finger horizontal swipe + smart clipboard/drag auto-switching).
  - **Drop-In GitHub Tools** (`tool.json` + script or themed WebView) installable in 1 click from a GitHub registry with zero rebuilds.
- **Built for Sharing:** In-app GitHub Releases updater (no re-quarantine on updates!) and 1-click **Report Issue → GitHub Issues** with redacted diagnostics.

## Included Tools
1. **VidRippa** — Downloads best-quality video ready for DaVinci Resolve, Final Cut Pro, or Premiere Pro, avoiding re-encoding whenever your Mac decodes in hardware.

*(Planned next: File Drop Zone, Apple Shortcuts Picker, YT Music Media Player, VidSend.)*

## Building & Testing

```zsh
swift test
./scripts/build.sh
```

Outputs `dist/SlopShelf.app` and `dist/SlopShelf.zip`.

## Documentation
- [AGENTS.md](AGENTS.md) — Rules & checklist for AI agents adding tools to Slop Shelf
- [docs/DESIGN_SYSTEM.md](docs/DESIGN_SYSTEM.md) — Layout, sizing, surface & interaction standards
- [docs/TOOL_AUTHORING.md](docs/TOOL_AUTHORING.md) — Building Native Swift tools & Drop-In GitHub tools
- [docs/GITHUB_SETUP.md](docs/GITHUB_SETUP.md) — Publishing releases, `registry.json`, and 1-click Feedback Worker
