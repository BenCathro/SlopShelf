# Slop Shelf — Next Up Queue

> Volatile work queue kept separate from `AGENTS.md` so the static KV-cache prefix stays warm across sessions.
> Keep this file under ~50 lines (rolling last 5 completed items).

- **Baseline:** `main` (`v1.6.0`)

## Needs Review / Sign-Off
- [ ] **Playr volume jump** (v1.4.1): let several tracks change while using another tool, and check the volume stays put.
- [ ] **Try by hand** (tools as separate programs, v1.4.0): Playr with media keys, Albums and Playlists; dragging files out of Droppr; two displays; Deletr with the real Bin; a real coding agent from Sloppr; the rest of Cookr.
- [ ] **Deletr deep clean** (v1.5.0): remove a real app while it is running, check Activity Monitor, then Recover it.
- [ ] **VidRippr on more sites** (v1.6.0): tested on YouTube and Instagram. Still to try by hand: TikTok, Facebook and X, and an M1 MacBook Air, which re-encodes AV1 for Resolve and has no notch.
- [ ] **Then tidy the shelf:** remove the old in-shelf tools (`ShelfConfig.usesOldTools`) once each replacement is agreed, and measure speed and memory against v1.3.6.

## In Progress
- *(none)*

## Ready Next (Priority Order)
- [ ] Split `Tests/SlopShelfTests/SlopShelfTests.swift` (~2,440 lines) into per-subsystem test files (`AppCleanseTests.swift`, `DropInTests.swift`, `NotchTests.swift`, `SlopperTests.swift`, `VidRippaTests.swift`, `YTMusicTests.swift`) for sub-second targeted test loops.
- [ ] Plan Slop Store submission for Swift tools: who may submit, reviewing, checking downloads, version needed (see `docs/DECISIONS.md`). Sloppr can't submit tools until then.
- [ ] **Deletr ideas:** (1) check again after removal and after a restart; (2) find leftovers from apps already deleted; (3) offer the maker's own uninstaller or `brew uninstall --cask`; (4) reset an app without deleting it; (5) installer receipts, plug-ins and drivers as suggestions; (6) block work-managed and security apps; (7) treat `~/.config/<app>` like hidden home folders.
- [ ] **Report Issue when the Worker is down:** the error says it is falling back to GitHub in the browser, but nothing opens. Open the pre-filled page (`FeedbackReporter.submit`).
- [ ] **Small wording:** some VidRippr menus and messages still say "VidRippa".
- [ ] **VidRippr logins:** optional, off by default, using Zen's sign-ins only when a site asks (see `docs/DECISIONS.md` about cookies). Then posts with several videos.
- [ ] Build **VidSend** native tool (planned next in `README.md`).

## Recently Done (Rolling — keep last 5)
- [x] **v1.6.0:** VidRippr saves from Instagram and many other sites, uses IPv4 for YouTube, has times that fill in from the right, clips with sound from the start, and a Past Downloads list. The notch bar clears, and problem reports hide your internet address.
- [x] **v1.5.0:** Deletr stops background programs and finds Terminal shortcuts, hidden home folders and startup files. Asking for Screen Recording opens only System Settings.
- [x] **v1.4.1:** Playr's volume no longer jumps when the track changes.
- [x] **v1.4.0:** Every tool runs as its own program, Sloppr hands ideas to your coding agent and keeps drafts beside the shelf, and 13 bug fixes.
- [x] **v1.3.6 and earlier:** see the [releases page](https://github.com/BenCathro/SlopShelf/releases).
