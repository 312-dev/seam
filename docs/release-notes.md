# Release notes

Seam's release notes are written once, in `CHANGELOG.md` at the root of the repository, and everything
else is made from that file: what the app shows after an update and in Settings, and the notes of every
store and update feed. This page is how the app shows them; how they are written, and the tooling, is
[release-notes-style.md](release-notes-style.md).

## In the app

| Where | What | Code |
|---|---|---|
| The chat list, on the first start of a newer version | A banner: "Seam was updated to x.y.z", the summary, Close and See what's new | `WhatsNew.checkAtStart`, `lib/utils/release_notes/whats_new.dart` |
| See what's new | Every version since the one the user had, in a bottom sheet (phone) or a dialog (columns), with Earlier versions | `showReleaseNotes`, `lib/widgets/release_notes_view.dart` |
| Settings > About > What's new | Every version up to the running one | `WhatsNewSettingsTile` |
| A direct download's update prompt (Windows installer, AppImage, tarball), from the update banner's install button and Settings > Updates | The notes of every version the update brings, before it is installed, with Skip this version, Later and the update button | `askToUpdateWithNotes`, `lib/widgets/update_notes_prompt.dart`; called by `UpdatePrompt` and `SelfUpdateSettings` |

`CHANGELOG.md` is bundled as an asset (`pubspec.yaml`) and parsed by
`lib/utils/release_notes/release_notes.dart`, which is plain Dart so the release script shares it.

The banner shows once per version, and only when all of these hold:

- a version was stored before (`last_known_version`), so never on a first install;
- the running version is newer than it, so never on the same version or a downgrade;
- some version after the stored one, up to the running one, has notes; a release with no entry says
  nothing;
- the update prompt did not already show that version's notes (`release_notes_shown_before_update`),
  and the build's updater does not show notes of its own (Sparkle, `MacosUpdater`);
- the first sync is done and the start was the user's own: the location is `/rooms` and no share
  sheet is up. A start from a notification, a link or a share records nothing, and the next plain start
  shows the banner.

The update prompt reads `CHANGELOG.md` at the incoming version's tag
(`AppConfig.changelogAtTag`, `https://raw.githubusercontent.com/312-dev/seam/v<version>/CHANGELOG.md`),
so a release is tagged `v<version>` with its entry already in the file.

## For the stores and feeds

How to write an entry, the grammar the parser accepts, what each store and feed gets, and the
`scripts/release-notes check` and `build` commands the release workflow runs are all in
[release-notes-style.md](release-notes-style.md).
