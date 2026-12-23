# Slop Shelf — Next Up Queue

> Volatile work queue kept separate from `AGENTS.md` so the static KV-cache prefix stays warm across sessions.
> Keep this file under ~50 lines (rolling last 5 completed items).

- **Baseline:** `main` (`v1.4.0`)

## Needs Review / Sign-Off
- [ ] **Playr volume jump** (not released): YouTube turned itself up to full on a track change until Playr's next check. Let several tracks change while using another tool.
- [ ] **Try by hand in v1.4.0:** Playr with media keys, Albums and Playlists; dragging files out of Droppr; two displays; Deletr with the real Bin; a real coding agent from Sloppr; the rest of Cookr.
- [ ] **Deletr deep clean** (not released): remove a real app while it is running, check Activity Monitor, then Recover it.
- [ ] **VidRippr on more sites** (not released): tested on YouTube and Instagram. Still to try by hand: TikTok, Facebook and X.
- [ ] **Then tidy the shelf:** remove the old in-shelf tools (`ShelfConfig.usesOldTools`) once each replacement is agreed, and measure speed and memory against v1.3.6.

## In Progress
- *(none)*

## Ready Next (Priority Order)
- [ ] Split `Tests/SlopShelfTests/SlopShelfTests.swift` (~1,710 lines) into per-subsystem test files (`AppCleanseTests.swift`, `DropInTests.swift`, `NotchTests.swift`, `SlopperTests.swift`, `VidRippaTests.swift`, `YTMusicTests.swift`) for sub-second targeted test loops.
- [ ] Plan Slop Store submission for Swift tools: who may submit, reviewing, checking downloads, version needed (see `docs/DECISIONS.md`). Sloppr can't submit tools until then.
- [ ] **Deletr ideas:** (1) check again after removal and after a restart; (2) find leftovers from apps already deleted; (3) offer the maker's own uninstaller or `brew uninstall --cask`; (4) reset an app without deleting it; (5) installer receipts, plug-ins and drivers as suggestions; (6) block work-managed and security apps; (7) treat `~/.config/<app>` like hidden home folders.
- [ ] **VidRippr logins:** optional, off by default, using Zen's sign-ins only when a site asks (see `docs/DECISIONS.md` about cookies). Then posts with several videos.
- [ ] Build **VidSend** native tool (planned next in `README.md`).

## Recently Done (Rolling — keep last 5)
- [x] **VidRippr on more sites** (not released): Instagram and others, YouTube over IPv4, times that fill in from the right, sound from the start of a clip, and a Past Downloads list. Also a notch bar that clears and problem reports without your internet address.
- [x] **Deletr deep clean** (not released): stops background programs; finds Terminal shortcuts, hidden home folders and startup files by what they launch.
- [x] **One Screen Recording prompt** (not released): Grant opens only System Settings, with no macOS pop-up. Cookr too.
- [x] **v1.4.0:** Every tool runs as its own program, Sloppr hands ideas to your coding agent and keeps drafts beside the shelf, and 13 bug fixes.
- [x] **Update notices & links:** One gold update notice and dot for Slop Shelf and every tool, update buttons only in Settings, release page links, and a link to each sent GitHub issue.
