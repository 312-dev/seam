# In-app release notes: status

Branch `feat/in-app-changelog`, rebased onto `fork/main` bb589c946. Worktree
`C:/src/fluffychat-changelog`. Flutter wrapper: `scratchpad/bin/wfl-changelog` (runs
`C:\src\wfl-changelog.bat`).

Request (Grayson, 2026-12-04): "update changelog to render in-app for app-store updates across
platforms + manual installs with updates". Design approved 2026-12-04 10:34 with all ten
recommendations (banner then sheet; root CHANGELOG.md as user notes, FluffyChat history in
docs/fluffychat-changelog.md; generated store text under the strictest rules; Added/Improved/Fixed;
direct updaters read CHANGELOG.md at the release tag; no banner when notes were shown before a direct
update; English only; What's new row in Settings > About; full 2.12.0 version; Seam starts at 2.12.0).

How it works: `docs/release-notes.md`.

## Done (phase 2)

- `CHANGELOG.md` (Seam, 2.12.0 entry is a DRAFT for Grayson's approval), `docs/fluffychat-changelog.md`.
- Parser and rules: `lib/utils/release_notes/` (`release_notes.dart`, `release_notes_outputs.dart`,
  `whats_new.dart`, `incoming_release_notes.dart`).
- UI: `lib/widgets/release_notes_view.dart` (list, sheet/dialog, Settings row),
  `lib/widgets/update_notes_prompt.dart` (direct-update prompt). Banner from the chat list after
  first sync; `UpdateNotifier.showUpdateDialog` removed with its strings.
- `scripts/release_notes.dart` and its wrapper `scripts/release-notes` (CI runs `check` next to
  `node android/store/check.js`).
- Tests: `test/utils/release_notes_test.dart`, `test/widgets/whats_new_test.dart`; renders
  `test/mockups/whats_new_built_test.dart` (compares to the approved mockups in `build/whats_new`).

## Done (style and one grammar, 2026-12-04 10:55 and 10:57 requests)

- `docs/release-notes-style.md`: Apple-like voice, never-list, structure, the one grammar (parser
  refuses anything else with line and reason), outputs, lengths, Tooling (CLI contract), checklist.
  `CLAUDE.md` points to it.
- Parser strict, item model `ReleaseNoteItem{lead, text}`; check covers words, lengths, lead-in shape
  and renders every output. CLI: `scripts/release-notes check|build` (exit 0/1/2); CI runs `check`.
- 2.12.0 entry rewritten to the standard (DRAFT). First release post `docs/releases/2.12.0.md`
  (DRAFT): hand-written intro, downloads, credits; notes filled from CHANGELOG.md by `build`.

## TODO

- Version bump rides the first release: `pubspec.yaml` stays `2.11.6+3581` until then. At release:
  set `version: 2.12.0+<build>`, date the 2.12.0 entry, tag `v2.12.0` (the update prompt reads
  CHANGELOG.md at that tag), run `scripts/release-notes build` and route the outputs.
- Wording of the 2.12.0 entry and the release post approved by Grayson (2026-12-04 11:42, "wording
  looks good"). Still open on the post: its download list must match the release workflow's real
  asset names (coordinator sends them after the pipeline test run). The Microsoft Store line is
  dropped until that listing is live.
- Next, on the coordinator's go after `feat/linux-desktop` (64b3f2a2e) merges into main: rebase onto
  main; resolve `intl_en.arb`, the self_update files, `chat_list.dart` (only UpdatePrompt and the
  What's new banner at start) and `show_update_snackbar.dart` (both branches dismantle it); do the
  two-line hook-up below with red-before/green-after tests; full suite on Windows; push; report.
- Wire the direct-update prompt once `feat/linux-desktop` merges (below).

## Hook-up for lib/utils/self_update/ (do after feat/linux-desktop merges)

`askToUpdateWithNotes` (in `lib/widgets/update_notes_prompt.dart`) fetches CHANGELOG.md at the
incoming tag, shows the prompt, records Skip in `dismissed_update_version` and returns whether to go
on. Two lines, one per place an update is taken:

1. `lib/utils/self_update/update_prompt.dart`, `checkAtStart`, the banner's install button, first
   statement of its `onPressed` (make it `async`), before `install(...)`:

       if (!await askToUpdateWithNotes(context, incoming: result.version, inPlace: updater.installsInPlace)) return;

2. `lib/pages/settings/self_update_settings.dart`, `_install`, first statement:

       if (!await askToUpdateWithNotes(context, incoming: update.version, inPlace: _updater!.installsInPlace)) return;

And for Sparkle, whose window shows the appcast notes itself, in
`lib/utils/self_update/macos_updater.dart` where the Sparkle updater is made:

       WhatsNew.updaterShowsNotes = true;

Expected merge conflicts with `feat/linux-desktop`: `lib/utils/show_update_snackbar.dart` (this branch
removes `showUpdateDialog` and `versionStoreKey`, that one removes the banner: keep neither, the file
may go), `lib/pages/chat_list/chat_list.dart` around the `showUpdateDialog` call (keep
`UpdatePrompt.checkAtStart(context);` only), and `lib/l10n/intl_en.arb` next to `"download"` (keep
both sides' keys).

## Store copy to route to seam-stores (not overwritten here)

Generated into `build/release-notes/<version>/` by the script; each would replace:

| Generated | Replaces |
|---|---|
| `play-release-notes.txt` | `android/store/copy/release-notes.txt` (this repo), `seam-store-launch/play/copy/release-notes.txt` |
| `fdroid/<versionCode>.txt` | nothing yet: `fastlane/metadata/android/en-US/changelogs/` |
| `app-store-whats-new.txt` | the per-version What's New typed in App Store Connect (iOS; macOS copies it, `seam-store-launch/macos/copy/listing-deltas.md`) |
| `testflight-what-to-test.txt` | the What to Test typed per TestFlight build |
| `microsoft-store-whats-new.txt` | `seam-store-launch/msstore/copy/whats-new.txt` |
| `github-release.md` | the GitHub release body |
| `sparkle-notes.html` | `--notes-html` of seam-apple's `scripts/sign-macos-update.sh` |
| `appstream-releases.xml` | `<releases>` in `linux/packaging/dev._312.seam.Seam.metainfo.xml` (feat/linux-desktop) |

`android/store/README.md` says `copy/` holds every sentence on the Play page; once routed, its
release-notes row should say the file is generated from CHANGELOG.md.
