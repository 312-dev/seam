# In-app changelog: status

Branch `feat/in-app-changelog` off `fork/main` (e002be29b). Worktree `C:/src/fluffychat-changelog`.
Flutter wrapper: `scratchpad/bin/wfl-changelog` (runs `C:\src\wfl-changelog.bat`).

Request (Grayson, 2026-12-04): "update changelog to render in-app for app-store updates across
platforms + manual installs with updates".

## Phase 1 (design only, no app code until approved)

- [x] Read existing plumbing: `CHANGELOG.md` (upstream history to 2.11.6),
  `lib/utils/show_update_snackbar.dart` (`showUpdateDialog` already detects a version change via
  `last_known_version` and links `AppConfig.changelogUrl`, a commits page),
  `feat/linux-desktop` `lib/utils/self_update/` (SelfUpdater, UpdatePrompt banner, Settings Updates
  section), `feat/macos-sparkle` (appcast at seam.312.dev/updates/macos/appcast.xml),
  `android/store/copy/release-notes.txt` + `check.js` (500 cap, bars "new", network names).
- [x] Research summary (reported to the orchestrator 2026-12-04).
- [x] Mockups: `test/mockups/whats_new_test.dart` renders 12 PNGs to `build/whats_new/` (all 12
  tests pass, 22 s), copied to `scratchpad/changelog/`.
- [x] Proposal and decisions reported to the orchestrator. WAITING for Grayson's approval; do not
  write app code until it is relayed.
