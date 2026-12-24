# Slop Shelf Design System

Slop Shelf builds on **Apple Human Interface Guidelines (macOS)** adapted for an always-on-top, dark, Dynamic Island–style utility surface.

---

## 1. Display Modes

### Notched MacBooks (`safeAreaInsets.top > 0`)
- **Closed / Idle:** Blends seamlessly behind the physical camera notch.
- **Closed / Active:** Extends `6pt` below the physical notch to show a thin progress/status bar (`3pt` tall capsule) without ever widening into app menus.
- **Open:** Expands seamlessly from the notch with `10pt` concave top flares and `26pt` continuous bottom corners.

### Non-Notch Displays (External Monitors, Studio Display, Mac Studio, iMac)
- **Closed / Idle:** **Completely invisible.** Zero black tabs or smudges in the menu bar. A `4pt` invisible top-edge hot zone at top-center opens the shelf on hover delay (or when dragging files/URLs to the top edge), alongside the menu bar icon.
- **Closed / Active:** A compact floating **Mini Pill** sits **`12pt` below the menu bar** (`visibleFrame.maxY`), showing the active tool's icon + progress/status bar. It **never** overlaps app menus (even in menu-heavy apps like DaVinci Resolve or Logic Pro). Clicking or hovering it smoothly expands into the open island.
- **Open:** Floats **`12pt` below the menu bar**, level with the pill, with `24pt` continuous corners on all four sides, a hairline `1pt` inner highlight (`white 12%`), and a soft native shadow — matching macOS Control Center / iPhone Dynamic Island aesthetics.

---

## 2. Sizing Standards

Consistency across tools is a core principle of Slop Shelf:

| Size Class | Width | Use For |
|---|---|---|
| `.standard` *(default)* | **`460pt`** | Almost all tools (VidRippr, Droppr, Shortcuttr, Playr, personal and drop-in tools). |
| `.compact` | `380pt` | Single-purpose micro tools (e.g., tiny timer or colour picker) only if `.standard` leaves excessive empty space. |
| `.wide` | `560pt` | Multi-column tools only when `.standard` genuinely cannot fit the workflow. |

- **Height** is content-driven up to `80%` of the host screen height, then scrolls vertically inside the shelf.
- **Standard body padding:** `top: 8, leading: 18, bottom: 16, trailing: 18`.
- **Standard vertical rhythm:** `10pt` between major sections, `8pt` between controls in a row, `4pt` between tightly related labels.

---

## 3. Surfaces & Materials

- **Shell background:** Deep pure black (`#000000`) on notched displays (matches hardware bezel seamlessly); deep elevated charcoal-black (`#0D0D0F` at 95% opacity + subtle vibrancy) on floating non-notch islands.
- **Interactive controls (`.shelfGlass(_:tint:)`):**
  - **macOS 26+ (Tahoe):** Native `.glassEffect(.regular.interactive(), in: shape)` over `white 10%` fill (solid colour without glass when tinted, so accent colours stay crisp).
  - **macOS 13–15:** Crisp `white 14%` translucent surface with subtle `white 10%` hairline stroke.
- **Cards / Rows:** `white 7%` fill (`ShelfTheme.cardFill`), `14pt` continuous corner radius (`Capsule` for single-line background rows).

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
- **Update available:** Gold (`ShelfTheme.updateGold`), reserved for updates only

### Updates
- A tool sets `availableUpdate` (`ShelfUpdate`) and overrides `installUpdate()`; optionally `checkForUpdate()`, which must never show a dialog. The shelf draws the rest: gold ring on the tool's dot, a one-line `ShelfUpdateNotice`, and a `ShelfUpdateRow` in Settings.
- The notice is information only and opens Settings. Update buttons live only in Settings; never add update banners or pop-ups inside a tool.

---

## 5. Navigation & Input Conventions

- **Header Bar:**
  - Left: the tool in use. With several pinned, click it or the dots below to open the tool picker, or swipe with two fingers to switch.
  - Dots: white is the tool in use and grey is every other. Colour only ever means news from another tool. A line separates your tools from Sloppr and its drafts.
  - Right: **`+` Slop Manager** (Your Slop Shelf, DIY Slop and the Slop Store), **Pin** (keep open), and **Settings** (gear).
- **Smart Auto-Switch:**
  - Dropping files, images, or URLs onto the notch / top edge queries all enabled tools via `canHandle(_:)`.
  - The highest-confidence match opens automatically. In a tie, the first tool on the shelf wins.
- **Keyboard:**
  - Times are typed into `ShelfClockField` (`TextBox(…).clock(digits:)` in a brain): the colon is already there and digits fill in from the right.
  - `Esc` closes the shelf.
  - `⌘C / ⌘V / ⌘X / ⌘A / ⌘Z / ⌘⇧Z` always work inside shelf text fields even while another app is active.
  - Primary confirmation buttons use `.keyboardShortcut(.defaultAction)`.

---

## 6. Iconography & Optical Keyline Grid

Every custom tool icon (and Sloppr-generated tools) should be authored on a shared **`100×100` optical keyline grid** so all tools carry equal perceived visual weight inside the `13pt` header ear, `15pt` tool picker circles, and `28pt` Slop Manager badges:

| Shape Class | Optical Keyline Bounds (`0..100`) | Examples |
|---|---|---|
| **Dense square / solid container** | `12..88` (`76×76`, corner radius `18–19`) | **Droppr**, **Deletr** |
| **Circular / wide glyph** | `8..92` (`84×84`) | Media badges, circular tools |
| **Pointed / tapered silhouette** | `8..92` vertical (tips may extend slightly past square keyline) | **VidRippr** (`r = 6`, `+6` bar kiss), **Sloppr** (rounded-tip teardrop `r = 3.0`, S-curve `28`) |

### Optical Mastering & Negative-Space Rules
- **Monochrome glyphs (`< 48pt` — Menu Bar `16pt`, Header Ear `13pt`, Finder/Spotlight `16–32pt`):** Always use **true transparent alpha cutouts** (`destinationOut` / `evenOdd` / `CGBlendMode.clear`) with zero painted black fills or outlines, so the real wallpaper, Liquid Glass menu bar, or squircle gradient shines straight through.
- **Full-colour App Icon (`≥ 48pt` — `Resources/AppIcon.icns` generated by `scripts/generate_app_icon.swift`):** Uses size-adaptive outer drip borders (`2.0pt` at `256–1024px`, `3.0pt` at `64–128px`, `3.4pt` at `48pt`) and zero outer glow spill for razor-sharp rendering at every Retina scale.
- **Settings Rows & Remove Buttons:** Use `ShelfSettingsRow` (left label, right control/uniform `ShelfSymbolButton`) and `ShelfRemoveButton` (red `nosign` circle-with-slash) across all tools for macOS System Settings parity.

