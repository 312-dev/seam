# Release notes

Seam's release notes are written once, in `CHANGELOG.md` at the root of the repository, and everything
else is made from that file: what the app shows after an update and in Settings, and the notes of every
store and update feed. The file's own header gives its format and the rules its words keep.

## In the app

| Where | What | Code |
|---|---|---|
| The chat list, on the first start of a newer version | A banner: "Seam was updated to x.y.z", the summary, Close and See what's new | `WhatsNew.checkAtStart`, `lib/utils/release_notes/whats_new.dart` |
| See what's new | Every version since the one the user had, in a bottom sheet (phone) or a dialog (columns), with Earlier versions | `showReleaseNotes`, `lib/widgets/release_notes_view.dart` |
| Settings > About > What's new | Every version up to the running one | `WhatsNewSettingsTile` |
| A direct download's update prompt | The notes of every version the update brings, before it is installed | `showUpdateNotesPrompt`, `lib/widgets/update_notes_prompt.dart` |

`CHANGELOG.md` is bundled as an asset (`pubspec.yaml`) and parsed by
`lib/utils/release_notes/release_notes.dart`, which is plain Dart so the release script shares it.

The banner shows once per version, and only when all of these hold:

- a version was stored before (`last_known_version`), so never on a first install;
- the running version is newer than it, so never on the same version or a downgrade;
- some version after the stored one, up to the running one, has notes; a release with no entry says
  nothing;
- the update prompt did not already show that version's notes (`release_notes_shown_before_update`),
  and the build's updater does not show notes of its own (`WhatsNew.updaterShowsNotes`, Sparkle);
- the first sync is done and the start was the user's own: the location is `/rooms` and no share
  sheet is up. A start from a notification, a link or a share records nothing, and the next plain start
  shows the banner.

The update prompt reads `CHANGELOG.md` at the incoming version's tag
(`AppConfig.changelogAtTag`, `https://raw.githubusercontent.com/312-dev/seam/v<version>/CHANGELOG.md`),
so a release is tagged `v<version>` with its entry already in the file.

## For the stores and feeds

    dart run scripts/release_notes.dart --check      # CI runs this
    dart run scripts/release_notes.dart              # the newest version
    dart run scripts/release_notes.dart --version 2.12.0 --out <dir>

The check exits 1 when any version breaks the rules: no em or en dash, smart quote or tab; none of the
price and ranking words Play bars; no other network or company product by name; versions newest first;
a summary that leaves room for an item in Play's 500 characters.

The script writes to `build/release-notes/<version>/`:

| File | Goes to | Cap |
|---|---|---|
| `play-release-notes.txt` | Google Play, Release notes | 500 |
| `fdroid/<versionCode>.txt` | `fastlane/metadata/android/en-US/changelogs/`, read by F-Droid and fastlane supply | 500 |
| `app-store-whats-new.txt` | App Store Connect, What's New in This Version (iOS and macOS) | 4000 |
| `testflight-what-to-test.txt` | TestFlight, What to Test | |
| `microsoft-store-whats-new.txt` | Partner Center, What's new in this version | 1500 |
| `github-release.md` | The GitHub release's body, with a compare link to the last tag | |
| `sparkle-notes.html` | The Mac appcast item's `<description>`: the fragment `sign-macos-update.sh --notes-html` takes before signing | |
| `appstream-releases.xml` | The `<releases>` of the Linux metainfo | |

Plain-text notes are the summary, then each section's heading and its items as "• " lines. When a cap
is reached, items are dropped from the end, whole.

The Sparkle fragment holds the newest version and the five before it, since the feed keeps one item.
Each version is a `<div data-sparkle-version="<build>">`; Sparkle 2.5 and later marks the installed
build's div `sparkle-installed-version`, which the fragment's style dims, and hides the older ones. A
version's build number comes from `pubspec.yaml` when it has that version, else from `pubspec.yaml` at
the tag `v<version>`; F-Droid's file name needs it too, and is `default.txt` without one.
