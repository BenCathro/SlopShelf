# Slop Shelf — Next Up Queue

> Volatile work queue kept separate from `AGENTS.md` so the static KV-cache prefix stays warm across sessions.
> Keep this file under ~50 lines (rolling last 5 completed items).

- **Baseline:** `main` (`v1.3.6` + bug-hunt fixes)

## Needs Review / Sign-Off
- [ ] **Bug-hunt fixes** (merged, not released): still try by hand Playr Albums/Playlists with real music, Sloppr Cancel, Remove, and two displays.
- [ ] **Tools outside the shelf** (`feature/native-plugin-trial`): every tool now runs outside the shelf in the trial app. Try each with `./scripts/trial.sh` and agree it's as good as the current one. Playr needs its own YouTube sign-in there.
- [ ] Then: remove replaced code and measure against the current app. **Merging this branch makes the separate tools, and a Sloppr without Slop Store submission, part of the next release**, so agree both first.

## In Progress
- *(none)*

## Ready Next (Priority Order)
- [ ] Split `Tests/SlopShelfTests/SlopShelfTests.swift` (~1,710 lines) into per-subsystem test files (`AppCleanseTests.swift`, `DropInTests.swift`, `NotchTests.swift`, `SlopperTests.swift`, `VidRippaTests.swift`, `YTMusicTests.swift`) for sub-second targeted test loops.
- [ ] Plan Slop Store submission for Swift tools: who may submit, reviewing, checking downloads, version needed (see `docs/DECISIONS.md`). The everyday Sloppr keeps its current submission until then.
- [ ] Build **VidSend** native tool (planned next in `README.md`).

## Recently Done (Rolling — keep last 5)
- [x] **Update notices & links:** One gold update notice and dot for Slop Shelf and every tool, update buttons only in Settings, release page links, and a link to each sent GitHub issue.
- [x] **v1.3.5:** Releases signed with a private "Slop Shelf" certificate; no email address or home folder path in downloads.
- [x] **v1.3.4 Deletr shared folders:** Stopped listing unrelated apps' files from shared folders like SentryCrash; main Select All ticks only the app's own files.
- [x] **v1.3.4 Deletr safe delete:** Failed Bin moves never become permanent deletes; permanent items labelled before the click; cancelling the admin prompt is explained properly for delete and restore.
- [x] **v1.3.3:** Upgraded Deletr deep scanner for launcher/wrapper apps, companion utilities & uninstallers, sole-vendor leftovers, large-bundle sizing, and keeping island open during scans.
