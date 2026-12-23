# Slop Shelf — Architectural Decisions & Dead Ends

> Records **why** core architecture choices were made and what approaches were rejected, so future sessions never re-try failed ideas or accidentally undo load-bearing invariants.
> Tag entries `[Shipped]`, `[Rejected]`, or `[In-Test]`. Use the `log-decision` skill when recording new entries.

---

## Core Windowing & Display Behaviour

- **[Shipped] Non-notch floating mini-pill sits `6pt` below `visibleFrame.maxY` (open island `8pt` below):**
  - *Why:* External monitors / Studio Display / Mac Studio have no hardware notch; painting into the menu bar overlaps app menus in menu-heavy apps (DaVinci Resolve, Logic Pro). Idle non-notch state must remain completely invisible (`4pt` top-edge hot zone only).
- **[Shipped] Ephemeral Peekaboo inspection via `DistributedNotificationCenter` (`local.slopshelf.agentInspection`):**
  - *Why:* Island normally sits at overlay window levels that screen capture tools ignore.
  - **[Rejected] Persisting an "Agent Inspection" toggle in `UserDefaults` or Release Settings:** Leaves regular users stuck in debug window levels across relaunches. Strictly `#if DEBUG` / launch flag / live notification only.

## Processes, Lifecycle & Menus

- **[Shipped] All subprocesses go through `ProcessRunner.run(...)` + `ProcessRegistry`:**
  - *Why:* Raw `Process()` leaks orphaned `yt-dlp`/`ffmpeg` child processes and temp dirs on Swift `Task` cancellation or app quit. `ProcessRunner` guarantees `SIGTERM` → `SIGKILL` cleanup.
- **[Shipped] Lazy `NSMenu` via `menuNeedsUpdate(_:)`:**
  - **[Rejected] Rebuilding `NSMenu` on CLI progress ticks:** Causes AppKit main-thread jitter and drops open menu interactions during downloads.

## Deletr (File Safety)

- **[Shipped] Permanent deletion needs explicit, per-item consent (`permanentDeletionConsent` in `AppCleanseEngine.remove`):**
  - *Why:* Admin-owned items can't use the user's Bin, so they are labelled **Permanent** before the click, and only those exact items may reach the admin `rm -rf` step.
  - **[Rejected] Retrying a failed `trashItem` in the admin batch:** Silently turned "moved to the Bin" into an irreversible delete. Failed Bin moves are now reported and left in place.
- **[Shipped] Cancelled admin prompts are detected by AppleScript error `-128`, not by message text:**
  - *Why:* The wording is localised but the code is not. Treating a cancel as a permission failure wrongly told users to grant App Management.

- **[Shipped] Neighbours in a shared folder need their own evidence before being listed as Possibly Related:**
  - *Why:* SDK folders such as `~/Library/Caches/SentryCrash` hold one subfolder per unrelated app. A folder counts as shared if it is in `sharedSDKFolders` or also holds data for an installed app from another maker.
  - **[Rejected] Treating any folder containing the target app's data as its vendor's folder:** Offered TeamViewer and Raycast data when removing The Unarchiver.

## Signing & Releases

- **[Shipped] Sign with one pinned, self-signed "Slop Shelf" certificate:**
  - *Why:* Free, keeps macOS permissions across updates, and shows no personal details.
  - **[Rejected] "Apple Development" signing:** Embeds the developer's email address in every download.
  - The build also strips debug info, which records the developer's home folder path, and fails if that path or an email address is still present.
  - **[Rejected] Ad-hoc signing for releases:** Its identity changes with every build, so permissions reset on each update.

## Tooling & Drop-In Architecture

- **[Shipped] Island-only `460pt` UI for drop-in tools (`kind: "web"` + `window.slopShelf` bridge v2 + native `tool.json` settings):**
  - **[Rejected] Letting drop-in tools spawn standalone desktop `.app` windows or committing compiled binaries:** Breaks shelf ergonomics and blows past Slop Store size limits (`500 KB/file`, `1.5 MB` total). Compile Swift CLI helpers lazily into `~/Library/Caches/SlopShelf/<tool-id>/`.
- **[In-Test] Every tool's work runs in its own program (a "brain") and the shelf draws its screen:**
  - *Why:* A crash or freeze in one tool must not stop the shelf, the music or any other tool. Messages take under 1 ms, a simple brain uses about 2 MB, and idle brains stop.
  - Personal tools are Swift, compiled on the user's Mac with Apple's free tools. Built-in brains are the same app started with `--brain`, so permissions and sign-ins carry over.
  - A brain isn't stopped while it has an unanswered question or work that would be lost.
  - **[Rejected] Loading personal tools into the shelf as plugins:** worked, but a faulty tool closed the whole shelf.
- **[In-Test] Sloppr only hands over a brief and shows the tool being built:**
  - *Why:* The user found it was doing too much. The trial version drops the built-in chat, checklists, setup guides and Slop Store submission.
- **[Shipped] UI display names intentionally differ from Swift targets/IDs (`VidRippr`→`VidRippaTool`, `Droppr`→`DropZoneTool`, `Deletr`→`AppCleanseTool`, `Sloppr`→`SlopperTool`, `Shortcuttr`→`ShortcutsPickerTool`, `Playr (YT)`→`YTMusicTool`):**
  - *Why:* Keeps `UserDefaults` namespaces (`tool.<id>.*`) and Drop-In/SwiftPM module names backwards-compatible across rebrands. Do not rename targets without a migration plan.
