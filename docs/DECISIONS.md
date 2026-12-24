# Slop Shelf — Architectural Decisions & Dead Ends

> Records **why** core architecture choices were made and what approaches were rejected, so future sessions never re-try failed ideas or accidentally undo load-bearing invariants.
> Tag entries `[Shipped]`, `[Rejected]`, `[Open]` or `[In-Test]` (built, and perhaps released, but not signed off by hand yet). Use the `log-decision` skill when recording new entries.

---

## Core Windowing & Display Behaviour

- **[Shipped] Non-notch floating mini-pill and open island both sit `12pt` below `visibleFrame.maxY`:**
  - *Why:* External monitors / Studio Display / Mac Studio have no hardware notch; painting into the menu bar overlaps app menus in menu-heavy apps (DaVinci Resolve, Logic Pro). Idle non-notch state must remain completely invisible (`4pt` top-edge hot zone only).
- **[Shipped] Ephemeral Peekaboo inspection via `DistributedNotificationCenter` (`local.slopshelf.agentInspection`):**
  - *Why:* Island normally sits at overlay window levels that screen capture tools ignore.
  - **[Rejected] Persisting an "Agent Inspection" toggle in `UserDefaults` or Release Settings:** Leaves regular users stuck in debug window levels across relaunches. Strictly `#if DEBUG` / launch flag / live notification only.

## Processes, Lifecycle & Menus

- **[Shipped] All subprocesses go through `ProcessRunner.run(...)` + `ProcessRegistry`:**
  - *Why:* Raw `Process()` leaks orphaned `yt-dlp`/`ffmpeg` child processes and temp dirs on Swift `Task` cancellation or app quit. `ProcessRunner` guarantees `SIGTERM` → `SIGKILL` cleanup.
- **[Shipped] Lazy `NSMenu` via `menuNeedsUpdate(_:)`:**
  - **[Rejected] Rebuilding `NSMenu` on CLI progress ticks:** Causes AppKit main-thread jitter and drops open menu interactions during downloads.

- **[In-Test] Each brain leads its own Unix session, and the shelf stops everything in it however the brain ends:**
  - *Why:* macOS gives a crashed program's helpers a new parent, so they could no longer be traced and kept running. The session label survives the crash. The brain's exit is only collected after the sweep, so its number can't be reused.
  - **[Rejected] Following parents, process groups or a marker in the environment:** parents change on a crash, `Process` gives every child its own group, and macOS hides the environment of its own programs such as `/usr/bin/shortcuts`.
  - If the shelf is force-stopped, the brain does the sweep itself, even when frozen.

- **[Shipped] How VidRippr picks the best version and when it re-encodes** (agreed 14–15 December 2026 in the original Youtube Downloader project):
  - *Best version, in this order:* resolution, frame rate, HDR over SDR, then bitrate × codec efficiency (H.264 1, H.265 and VP9 1.5, AV1 2), with 1.25× for files that need no re-encode.
  - *Why:* AV1 used to beat VP9 whatever its bitrate, so a 3.1 Mb/s file won over an 18.7 Mb/s one. The efficiency figures are rules of thumb.
  - *Avoid re-encoding wherever possible:* H.264 and H.265 are only repackaged. VP9 and AV1 are kept for Resolve if this Mac decodes them in hardware, and converted for Final Cut Pro and Premiere Pro.
  - *Conversions:* one pass to 10-bit H.265 at a set quality, keeping HDR. 10-bit adds no colour detail, but scored higher than 8-bit at the same size.
  - *Sound:* AAC first, as it can be copied untouched.
- **[In-Test] ProRes and DNxHD always win and are saved exactly as they arrive:**
  - They beat even higher resolutions, and the file isn't repackaged or tagged. The only exception is a site that serves picture and sound separately, which have to be joined (nothing is re-encoded).
- **[Shipped] The same order copes with sites that leave details out:**
  - A version with no codec listed still counts, so a higher resolution isn't missed. One with no resolution either can't be compared.
  - A missing frame rate is unknown, not 0. If only some of the largest versions list one, `ffprobe` reads the rest first.
  - A missing bitrate is worked out from file size and length. A dead heat goes to the version yt-dlp lists last, which is its best.
- **[Shipped] VidRippr's stream choice works for any site, not only YouTube:**
  - Combined streams and separate video and sound are scored the same way, leaving the sound out of the bitrate. Sound without a codec name is used only when no named sound exists.
  - *Why:* YouTube lists both kinds and ranks its normal sound lower, so treating them alike picked the wrong one.
  - If nothing listed has sound but a stream might, yt-dlp chooses, so a video is never silently saved without its sound. Videos the site marks as silent say so.
  - Copied Instagram, TikTok, Facebook, Vimeo and Dailymotion video links bring VidRippr forward. X, Reddit and Instagram `/p/` posts are often not videos, so those only fill in when VidRippr is opened.
  - When a site lists no frame rate, `ffprobe` reads it from the start of the chosen video once the details are showing. TikTok refused this, so it still shows "—".
  - YouTube is looked up and downloaded over IPv4 only. *Why:* on 23 December 2026 it refused every IPv6 download (403) and allowed the same ones over IPv4, with the same yt-dlp and either deno version. yt-dlp's maintainers suggest the same.
  - ffmpeg fetches "Only part of the video" itself, so for YouTube it goes through `IPv4Relay`, a small proxy inside VidRippr that connects over IPv4 only. It runs for that download, on this Mac only, and only passes traffic to `*.googlevideo.com`.
    - **[Rejected] ffmpeg's `-local_addr 0.0.0.0`:** it isn't passed on to the chunks of streamed (m3u8) versions, which are often the best 4K. ffmpeg does pass on `-http_proxy`.
    - **[Rejected] Fetching the chunks ourselves for ffmpeg to cut:** it works, but VidRippr would have to match up the sound itself.
  - ffmpeg starts a cut at the picture's last keyframe but the sound exactly on time, which left up to a few seconds of silence. VidRippr now fetches the sound again from where the picture starts. It measured 23 ms out, under a frame.
  - Times are typed like setting a microwave: the colon is already there and digits fill from the right, so `0`, `1`, `0`, `5` is `01:05`. The cursor then moves from From to To (`ShelfClockField`). Videos of an hour or more get `00:00:00`, and the times are read back in words. *Why:* "1" used to mean one second. Separate minutes and seconds boxes were too slow, and a typed full stop was replaced before release. Only digits go in, and times past the end of the video, over 59 seconds or in the wrong order are refused. If a site does not list the length, ffprobe measures it.
  - Copying the same link again offers it again. *Why:* skipping the last link downloaded looked like the clipboard had stopped working.
  - A finished download moves to **Past Downloads** once the shelf closes after showing it. The last ten are remembered between launches, and removing one never touches the file.
  - Logging in is not supported yet. yt-dlp's lookup can then contain login cookies, and `DownloadRecords` and `info.json` write that lookup to disk, so remove them first.

- **[Shipped] Problem reports hide internet addresses:**
  - *Why:* ffmpeg logs YouTube's download links, which contain the user's own address, and reports go to public GitHub issues. `ShelfLogger.redactForSharing` covers the message and the attached log. The log on this Mac is unchanged.

- **[Shipped] The shelf reads a tool's badge on the next turn of the main queue:**
  - *Why:* `$badge` fires just before the value changes, so the notch showed the previous badge. Tools in their own program send each badge once, so a finished download's bar never cleared. The menu bar title had the same fault.

- **[Shipped] Asking for Screen Recording opens only its System Settings panel:**
  - *Why:* The macOS pop-up can't grant it, only offer to open the same panel, so users got both. `verify.sh` fails if the call that shows it returns.
  - That call also added Slop Shelf to the panel's list, so the guidance now says to use **+** if it isn't there.

## Deletr (File Safety)

- **[Shipped] Permanent deletion needs explicit, per-item consent (`permanentDeletionConsent` in `AppCleanseEngine.remove`):**
  - *Why:* Admin-owned items can't use the user's Bin, so they are labelled **Permanent** before the click, and only those exact items may reach the admin `rm -rf` step.
  - **[Rejected] Retrying a failed `trashItem` in the admin batch:** Silently turned "moved to the Bin" into an irreversible delete. Failed Bin moves are now reported and left in place.
- **[Shipped] Cancelled admin prompts are detected by AppleScript error `-128`, not by message text:**
  - *Why:* The wording is localised but the code is not. Treating a cancel as a permission failure wrongly told users to grant App Management.

- **[Shipped] Neighbours in a shared folder need their own evidence before being listed as Possibly Related:**
  - *Why:* SDK folders such as `~/Library/Caches/SentryCrash` hold one subfolder per unrelated app. A folder counts as shared if it is in `sharedSDKFolders` or also holds data for an installed app from another maker.
  - **[Rejected] Treating any folder containing the target app's data as its vendor's folder:** Offered TeamViewer and Raycast data when removing The Unarchiver.
- **[In-Test] Background programs are found by executable path (`proc_pidpath`), then stopped before anything moves to the Bin:**
  - *Why:* Paseo's daemon outlived its app for weeks. It had its own process title, no startup file, and wasn't covered by quitting the app's bundle ID. Startup files are unloaded first so macOS can't restart what was just stopped.
  - **[Rejected] Matching process names:** Daemons rename themselves, and names clash between apps.
  - Nothing inside the running copy of Slop Shelf is ever stopped: the shelf and each tool are separate programs. If Deletr is itself stopped part-way, it forces nothing else to quit.
- **[In-Test] Hidden home folders are only ever suggested, and "Select All" skips any item with a `warning`:**
  - *Why:* `~/.paseo` held nine code worktrees, and folders like `~/.claude` are shared with command-line tools. Code projects and keys must be ticked one by one.
- **[In-Test] A startup file counts as the app's own only if the program it launches is inside the app:**
  - *Why:* One that merely mentions the app as an argument may be the user's own backup script, so it's a suggestion.

- **[In-Test] A removal is noted on disk before it starts and after every item (`CleanseJournal`):**
  - *Why:* The Recently Deleted record was only saved at the end, so a crash or Quit part-way left files in the Bin with no Recover button. The next start finishes the records and says what happened. It never deletes anything.
  - If the note can't be saved, nothing is deleted. Quit stops between items.
  - An approved permanent deletion runs as an administrator, so Deletr can't stop it once macOS has started it.

## Data Safety (Tools & Drafts)

- **[In-Test] Tool and draft folders are only removed or replaced through `DropInToolFiles`, and always go to the Bin:**
  - *Why:* Remove, Publish, Restore and Sloppr's Cancel could each destroy a user's own work in one click. Removing asks first; replacing also saves a snapshot; a failed Bin move leaves the folder in place.
  - Tool IDs are checked before they become folder names, because a blank ID resolved to the whole `Tools` folder.
- **[In-Test] The updater's swap script only moves apps and rolls back on failure:**
  - **[Rejected] Deleting the old app before moving the new one in:** A failed move left no app at all. Leftovers are cleared at the next launch.

## Signing & Releases

- **[Shipped] Sign with one pinned, self-signed "Slop Shelf" certificate:**
  - *Why:* Free, keeps macOS permissions across updates, and shows no personal details.
  - **[Rejected] "Apple Development" signing:** Embeds the developer's email address in every download.
  - The build also strips debug info, which records the developer's home folder path, and fails if that path or an email address is still present.
  - **[Rejected] Ad-hoc signing for releases:** Its identity changes with every build, so permissions reset on each update.

## Tooling & Drop-In Architecture

- **[In-Test] A busy drop-in tool is never replaced or reloaded:**
  - *Why:* Refreshing used to swap in a new `DropInTool` (stranding the running process) or reload the page (killing it). Changes now load about 2 seconds after its work ends, and pages reload only when the tool's own files changed.
- **[In-Test] Only the tool's own `file://` page gets `window.slopShelf`:**
  - *Why:* The bridge runs helpers and reads the clipboard. Web links open in the browser; frames may load websites but get no bridge.
- **[In-Test] Dialogs raised by a tool page use `confirmModalKeepingShelfOpen`:**
  - *Why:* Closing the shelf destroys the page that is waiting for the answer.
- **[In-Test] Playr browses sections in a second, short-lived web view:**
  - *Why:* Loading Playlists or Albums in the player's own page stopped the music.

- **[Shipped] Island-only `460pt` UI for drop-in tools (`kind: "web"` + `window.slopShelf` bridge v2 + native `tool.json` settings):**
  - **[Rejected] Letting drop-in tools spawn standalone desktop `.app` windows or committing compiled binaries:** Breaks shelf ergonomics and blows past Slop Store size limits (`500 KB/file`, `1.5 MB` total). Compile Swift CLI helpers lazily into `~/Library/Caches/SlopShelf/<tool-id>/`.
- **[In-Test] Every tool's work runs in its own program (a "brain") and the shelf draws its screen:**
  - *Why:* A crash or freeze in one tool must not stop the shelf, the music or any other tool. Messages take under 1 ms, a simple brain uses about 2 MB, and idle brains stop.
  - Personal tools are Swift, compiled on the user's Mac with Apple's free tools. Built-in brains are the same app started with `--brain`, so permissions and sign-ins carry over.
  - A brain isn't stopped while it has an unanswered question or work that would be lost.
  - Droppr, Shortcuttr, VidRippr and Deletr keep their existing logic and only describe their screen afresh (`ToolBrain`), so the everyday and trial versions can't drift apart.
  - Each brain leads its own session. After any exit the shelf finds and stops every helper still in that session.
  - Playr's brain is a full app with the shelf's identity, so macOS can send it a quit or open request meant for the shelf. It passes these on.
  - **[Rejected] Loading personal tools into the shelf as plugins:** worked, but a faulty tool closed the whole shelf.
- **[In-Test] Sloppr takes the first request; the rest of the chat happens with the coding agent:**
  - *Why:* The user found Sloppr was doing too much. The agent asks the questions, takes feedback and keeps the testing checklist. The brief tells it to.
  - Setup guides stay in Sloppr. An agent it can't open, such as a local one in Terminal, gets the request by copy and paste.
  - Sloppr is a brain like the others. The shelf runs the tool being built as a separate preview, so a fault in either leaves the other alone. Only Sloppr may ask for one, because it runs code from any folder.
- **[In-Test] The normal build uses the separate tools, with nothing to convert:**
  - *Why:* The app's identity and signing certificate stay the same, and the new tools read the same settings, files and web data. Going back to an earlier version works too, but earlier versions can't run Swift tools.
  - `defaults write local.slopshelf.app shelf.useOldTools -bool true` brings back the earlier built-in tools until the new ones are agreed.
  - Web and script tools keep working as they are. macOS already runs their pages and helpers outside the shelf; a page that crashes is now reloaded, up to twice a minute. The new Sloppr can still change them, but new tools are Swift.
  - The build stops if the files personal tools are compiled with are missing or don't compile.
- **[In-Test] A tool saves before it tells the shelf anything:** `SlopRuntime.send` writes waiting `@Saved` values first, and `saveNow()` covers work that must be on record before it starts. Without this, a crash in the gap lost typed text or the note that a shortcut was cut short.
- **[In-Test] Every tool has its own name in Activity Monitor, such as “Droppr (Slop Shelf)”:** ending a stuck one restarts only that tool.
  - *How:* Activity Monitor uses the program's file name, so each tool has a tiny launcher and all share one library. Links to one file don't work, and full copies would add about 14 MB each.
  - Playr registers with macOS as an app, so its name is set through a private LaunchServices call, as Chrome does. If that goes, only the name is lost.
- **[In-Test] Personal Swift tools each have their own permissions, all off to begin with:**
  - *Why:* macOS counts a tool as part of Slop Shelf, so Full Disk Access given for Deletr would also reach every personal tool.
  - *How:* `ToolGuard` starts each one through `/usr/bin/sandbox-exec`. The shelf lifts a block in the running tool with a one-off token whose name is secret and new at each launch. Dropping or choosing a file gives access to that file only. Choices sit beside the tool's data folder, where it can't reach them.
  - Full Disk Access, App Management and the camera are never available. Slop Shelf's own data and settings can't be changed by a tool.
  - Apple has deprecated `sandbox-exec`. If it goes or stops working, personal tools don't start, rather than run without limits.
  - *Limits:* This isn't protection against a hostile tool, which can still use the internet and most of the home folder, or start another program that asks macOS for itself. Web and script tools run through the shelf and aren't covered.
  - **[Rejected] Making macOS treat each tool as its own app:** Tools compiled on the user's Mac look like a new app after every save, so macOS would keep asking.
- **[In-Test] Cookr is the example tool, given to agents as code rather than put on anyone's shelf:** Sloppr copies it into each project's `Example` folder, which isn't compiled into the tool or kept with it. App builds compile it for real, because `-typecheck` and `-emit-sil` both missed an error the compiler rejects.
- **[In-Test] Sloppr is a workshop beside the shelf, not one of its tools:** A line separates your tools from Sloppr (its teardrop) and its open drafts (dashed rings). A draft is a tool of its own, `dev.<id>`, so it opens, crashes and has settings like any other. **Put on My Shelf** explains itself, then moves it across the line.
  - *Replaces:* A preview inside Sloppr's own screen, with a **Keep** button nobody could place.
  - *Dots:* White is always the tool in use and grey is every other. Shape says what it is; colour only ever means news from another tool.
  - *Removing:* Taking your own tool off the shelf only switches it off, so it stays in Sloppr, the one place that deletes it. Sloppr can restore it until the Bin is emptied, and keeps a log. Slop Store tools are still uninstalled. A message always says where a removed tool went.
  - Changing a tool you already have still happens on the shelf, with **Keep Changes** and **Undo Changes** in Sloppr.
- **[Open] Slop Store submission needs its own plan before Swift tools can use it:**
  - Nothing proves who is submitting, so anyone can propose files over someone else's tool.
  - A Swift tool can do anything the user can, and an installed download isn't checked against what was reviewed.
  - Released versions can't run Swift tools, and a listing can't say which version it needs.
  - A tool changed in Sloppr contains `BRIEF.md`, with the user's folder path, and submission doesn't leave it out.
- **[Shipped] UI display names intentionally differ from Swift targets/IDs (`VidRippr`→`VidRippaTool`, `Droppr`→`DropZoneTool`, `Deletr`→`AppCleanseTool`, `Sloppr`→`SlopperTool`, `Shortcuttr`→`ShortcutsPickerTool`, `Playr (YT)`→`YTMusicTool`):**
  - *Why:* Keeps `UserDefaults` namespaces (`tool.<id>.*`) and Drop-In/SwiftPM module names backwards-compatible across rebrands. Do not rename targets without a migration plan.
