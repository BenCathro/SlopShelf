# Slop Shelf — Next Up Queue

> Volatile work queue kept separate from `AGENTS.md` so the static KV-cache prefix stays warm across sessions.
> Keep this file under ~50 lines (rolling last 5 completed items).

- **Baseline:** `main` (`v1.4.0`)

## Needs Review / Sign-Off
- [ ] **Playr volume jump** (not released): YouTube turned itself up to full on a track change until Playr's next check. Let several tracks change while using another tool.
- [ ] **Try by hand in v1.4.0:** Playr with media keys, Albums and Playlists; dragging files out of Droppr; two displays; Deletr with the real Bin; a real coding agent from Sloppr; the rest of Cookr.
- [ ] **Then tidy the shelf:** remove the old in-shelf tools (`ShelfConfig.usesOldTools`) once each replacement is agreed, and measure speed and memory against v1.3.6.

## In Progress
- [ ] **Deletr deep clean** (`feature/deletr-deep-clean`): stops background programs; finds Terminal shortcuts, hidden home folders and startup files by what they launch. Needs a hands-on test.

## Ready Next (Priority Order)
- [ ] Split `Tests/SlopShelfTests/SlopShelfTests.swift` (~1,710 lines) into per-subsystem test files (`AppCleanseTests.swift`, `DropInTests.swift`, `NotchTests.swift`, `SlopperTests.swift`, `VidRippaTests.swift`, `YTMusicTests.swift`) for sub-second targeted test loops.
- [ ] Plan Slop Store submission for Swift tools: who may submit, reviewing, checking downloads, version needed (see `docs/DECISIONS.md`). Sloppr can't submit tools until then.
- [ ] **Deletr ideas:** (1) check again after removal and after a restart; (2) find leftovers from apps already deleted; (3) offer the maker's own uninstaller or `brew uninstall --cask`; (4) reset an app without deleting it; (5) installer receipts, plug-ins and drivers as suggestions; (6) block work-managed and security apps; (7) treat `~/.config/<app>` like hidden home folders.
- [ ] Build **VidSend** native tool (planned next in `README.md`).

## Recently Done (Rolling — keep last 5)
- [x] **v1.4.0:** Every tool runs as its own program, Sloppr hands ideas to your coding agent and keeps drafts beside the shelf, and 13 bug fixes.
- [x] **Update notices & links:** One gold update notice and dot for Slop Shelf and every tool, update buttons only in Settings, release page links, and a link to each sent GitHub issue.
- [x] **v1.3.5:** Releases signed with a private "Slop Shelf" certificate; no email address or home folder path in downloads.
- [x] **v1.3.4 Deletr shared folders:** Stopped listing unrelated apps' files from shared folders like SentryCrash; main Select All ticks only the app's own files.
- [x] **v1.3.4 Deletr safe delete:** Failed Bin moves never become permanent deletes; permanent items labelled before the click; cancelling the admin prompt is explained properly for delete and restore.
