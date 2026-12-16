# Slop Shelf Design System

Slop Shelf builds on **Apple Human Interface Guidelines (macOS)** adapted for an always-on-top, dark, Dynamic Island–style utility surface.

---

## 1. Display Modes

### Notched MacBooks (`safeAreaInsets.top > 0`)
- **Closed / Idle:** Blends seamlessly behind the physical camera notch.
- **Closed / Active:** Extends `6pt` below the physical notch to show a thin progress/status bar (`3pt` tall capsule) without ever widening into app menus.
- **Open:** Expands seamlessly from the notch with `10pt` concave top flares and `26pt` continuous bottom corners.

### Non-Notch Displays (External Monitors, Studio Display, Mac Studio, iMac)
- **Closed / Idle:** **Completely invisible.** Zero black tabs or smudges in the menu bar. A `4pt` invisible top-edge hot zone at top-center opens the shelf on hover delay (or when dragging files/URLs to the top edge), alongside the menu bar icon and global hotkey.
- **Closed / Active:** A compact floating **Mini Pill** sits **`6pt` below the menu bar** (`visibleFrame.maxY`), showing the active tool's icon + progress/status bar. It **never** overlaps app menus (even in menu-heavy apps like DaVinci Resolve or Logic Pro). Clicking or hovering it smoothly expands into the open island.
- **Open:** Floats **`8pt` below the menu bar** with `24pt` continuous corners on all four sides, a hairline `1pt` inner highlight (`white 12%`), and a soft native shadow — matching macOS Control Center / iPhone Dynamic Island aesthetics.

---

## 2. Sizing Standards

Consistency across tools is a core principle of Slop Shelf:

| Size Class | Width | Use For |
|---|---|---|
| `.standard` *(default)* | **`460pt`** | Almost all tools (VidRippa, File Drop Zone, Shortcuts Picker, YT Music, VidSend, drop-in tools). |
| `.compact` | `380pt` | Single-purpose micro tools (e.g., tiny timer or colour picker) only if `.standard` leaves excessive empty space. |
| `.wide` | `560pt` | Multi-column tools only when `.standard` genuinely cannot fit the workflow. |

- **Height** is content-driven up to `80%` of the host screen height, then scrolls vertically inside the shelf.
- **Standard body padding:** `top: 8, leading: 18, bottom: 16, trailing: 18`.
- **Standard vertical rhythm:** `10pt` between major sections, `8pt` between controls in a row, `4pt` between tightly related labels.

---

## 3. Surfaces & Materials

- **Shell background:** Deep pure black (`#000000`) on notched displays (matches hardware bezel seamlessly); deep elevated charcoal-black (`#0B0B0D` at 94% opacity + subtle vibrancy) on floating non-notch islands.
- **Interactive controls (`.shelfGlass(_:tint:)`):**
  - **macOS 26+ (Tahoe):** Native `.glassEffect(.regular.interactive(), in: shape)` over `white 10%` fill (solid colour without glass when tinted, so accent colours stay crisp).
  - **macOS 13–15:** Crisp `white 14%` translucent surface with subtle `white 10%` hairline stroke.
- **Cards / Rows (`ShelfCard`):** `white 7%` fill, `14pt` continuous corner radius (`Capsule` for single-line background rows).

---

## 4. Typography & Colour Tokens

All typography uses SF Pro (`system`) with `.monospacedDigit()` on any numeric readout (percentages, timers, bitrates, file sizes):

| Role | Font | Colour |
|---|---|---|
| Tool Title / Card Headline | `13pt` Semibold | `.white` |
| Section Heading | `14–15pt` Semibold | `.white` |
| Body / Control Label | `12–12.5pt` Medium | `.white` |
| Secondary Metadata | `11.5pt` Medium | `.secondary` |
| Caption / Hint | `11pt` Regular/Medium | `.secondary` |

### Semantic Accents
- **Primary Action / Active:** System Blue (`Color.blue`)
- **Success / Ready / No Re-encode:** System Green (`Color.green`)
- **Warning / Re-encode / Caution:** System Orange (`Color.orange`)
- **Error / Destructive:** Soft Coral Red (`#FF736B` text, `Color.red` badges)

---

## 5. Navigation & Input Conventions

- **Header Bar:**
  - Left: Pinned favorite tool icon pills (instant click switch) + two-finger horizontal trackpad swipe between pinned tools.
  - Right: **`+` Tool Library** (enable/disable built-in tools, pin favorites, install GitHub drop-in tools), **Pin** (keep open), and **Settings** (gear).
- **Smart Auto-Switch:**
  - Dropping files, images, or URLs onto the notch / top edge queries all enabled tools via `canHandle(_:)`.
  - Highest-confidence match activates automatically (if multiple tools tie, a quick pill chooser lets the user pick).
- **Keyboard:**
  - `Esc` closes the shelf.
  - `⌘C / ⌘V / ⌘X / ⌘A / ⌘Z / ⌘⇧Z` always work inside shelf text fields even while another app is active.
  - Primary confirmation buttons use `.keyboardShortcut(.defaultAction)`.
