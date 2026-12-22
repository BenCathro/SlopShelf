# Slop Shelf — Next Up Queue

> Volatile work queue kept separate from `AGENTS.md` so the static KV-cache prefix stays warm across sessions.
> Keep this file under ~50 lines (rolling last 5 completed items).

- **Baseline:** `main` (`v1.3.3`)

## Needs Review / Sign-Off
- *(none)*

## In Progress
- [ ] Deletr shared folders (`feature/deletr-safe-delete`): stop listing unrelated apps' files; main Select All ticks only the app's own files. Awaiting user test.

## Ready Next (Priority Order)
- [ ] Split `Tests/SlopShelfTests/SlopShelfTests.swift` (~1,710 lines) into per-subsystem test files (`AppCleanseTests.swift`, `DropInTests.swift`, `NotchTests.swift`, `SlopperTests.swift`, `VidRippaTests.swift`, `YTMusicTests.swift`) for sub-second targeted test loops.
- [ ] Build **VidSend** native tool (planned next in `README.md`).

## Recently Done (Rolling — keep last 5)
- [x] **Deletr safe delete (unreleased):** Failed Bin moves never become permanent deletes; permanent items labelled before the click; cancelling the admin prompt is explained properly for delete and restore.
- [x] **v1.3.3:** Upgraded Deletr deep scanner for launcher/wrapper apps, companion utilities & uninstallers, sole-vendor leftovers, large-bundle sizing, and keeping island open during scans.
- [x] **v1.3.2:** Live Bin auto-refresh and collapsible Deletion Log for Deletr; Drop-in Tool Bridge v2 with recording badge & Sloppr testing checklist.
- [x] **v1.3.1:** Renamed Shelf Slop tab to Your Slop Shelf; limited Edit/Fix to user-made tools; live Test in shelf toggle with hot-reload in Sloppr.
- [x] **v1.3.0:** Centralized macOS Permissions UX with Move to Applications; deep Deletr scanner with Recently Deleted Bin recovery; persistent shelf screen/tool memory.
