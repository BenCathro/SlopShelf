# Slop Shelf — Next Up Queue

> Volatile work queue kept separate from `AGENTS.md` so the static KV-cache prefix stays warm across sessions.
> Keep this file under ~50 lines (rolling last 5 completed items).

- **Baseline:** `main` (`v1.3.5`)

## Needs Review / Sign-Off
- [ ] **Bug-hunt fixes** (`feature/bug-hunt-fixes`): 13 fixes for lost tools and drafts, stranded processes, web bridge access, updater rollback, Playr and display switching.

## In Progress
- *(none)*

## Ready Next (Priority Order)
- [ ] Split `Tests/SlopShelfTests/SlopShelfTests.swift` (~1,710 lines) into per-subsystem test files (`AppCleanseTests.swift`, `DropInTests.swift`, `NotchTests.swift`, `SlopperTests.swift`, `VidRippaTests.swift`, `YTMusicTests.swift`) for sub-second targeted test loops.
- [ ] Build **VidSend** native tool (planned next in `README.md`).

## Recently Done (Rolling — keep last 5)
- [x] **v1.3.5:** Releases signed with a private "Slop Shelf" certificate; no email address or home folder path in downloads.
- [x] **v1.3.4 Deletr shared folders:** Stopped listing unrelated apps' files from shared folders like SentryCrash; main Select All ticks only the app's own files.
- [x] **v1.3.4 Deletr safe delete:** Failed Bin moves never become permanent deletes; permanent items labelled before the click; cancelling the admin prompt is explained properly for delete and restore.
- [x] **v1.3.3:** Upgraded Deletr deep scanner for launcher/wrapper apps, companion utilities & uninstallers, sole-vendor leftovers, large-bundle sizing, and keeping island open during scans.
- [x] **v1.3.2:** Live Bin auto-refresh and collapsible Deletion Log for Deletr; Drop-in Tool Bridge v2 with recording badge & Sloppr testing checklist.
