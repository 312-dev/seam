<!--
SPDX-FileCopyrightText: 2026 312.dev LLC

SPDX-License-Identifier: AGPL-3.0-or-later
-->

# Releasing Seam

A release is started by hand from a chat session, never by a push, a tag or a schedule. The
`Release` workflow (`.github/workflows/release.yml`) builds the direct downloads, signs what can be
signed, and leaves a **draft** GitHub release. Nothing is public until Grayson publishes the draft.
The store builds (Google Play, App Store and TestFlight, Microsoft Store) are not part of it: they
are built and uploaded by hand from Grayson's machines (`tools/release/README.md`,
`android/store/STORE-LAUNCH.md`, `docs/windows-store.md`).

## What the workflow makes

| Asset | Platform | Signed | Read by |
|---|---|---|---|
| `Seam-<version>-x86_64.AppImage` and its `.zsync` | Linux | no | AppImageUpdate, through the update information `gh-releases-zsync\|312-dev\|seam\|latest\|Seam-*x86_64.AppImage.zsync` |
| `seam-<version>-linux-x86_64.tar.gz` | Linux | no | the tarball build's update check |
| `Seam-<version>-windows-x64-setup.exe` | Windows (Inno Setup) | **no** | the Windows direct build's update check |
| `Seam-<version>-windows-x64.zip` | Windows, portable | no | |
| `Seam-<version>.dmg` | macOS | Developer ID, hardened runtime, notarized and stapled | Sparkle, through the appcast |
| `appcast.xml` | macOS | EdDSA (Sparkle), the whole file | served by seam.312.dev |
| `SHA256SUMS` | all | | every other asset in `sha256sum` format; seam.312.dev's download page checks it against GitHub's digest of each asset |

The Linux and Windows direct builds look for updates in GitHub's latest release
(`AppConfig.latestReleaseApiUrl`), and seam.312.dev's download page is built from it, so every
published release must carry every platform's files under the names above. The page matches
`Seam-*.dmg`, `*windows-x64-setup.exe`, `*windows-x64.zip`, `*-x86_64.AppImage` with its `.zsync`,
and `*linux-x86_64.tar.gz`, and fails its build on a mismatch: keep those suffixes. Each asset gets a build provenance attestation; check one with
`gh attestation verify <file> --repo 312-dev/seam`.

The macOS build also checks the appcast at `https://seam.312.dev/updates/macos/appcast.xml`. The
app requires a signed feed (`SURequireSignedFeed`) and the signature covers every byte, so the
`appcast.xml` from the release is published there unchanged.

## Release notes

Release notes are written once, in `CHANGELOG.md` (`docs/release-notes.md`, and
`docs/release-notes-style.md` for how). The workflow runs `scripts/release-notes check` and stops
when the file breaks a rule or has no entry for the version. It then takes the release body
(`github-release.md`) and the appcast's notes (`sparkle-notes.html`) from
`scripts/release-notes build --version <version>`; it writes no notes of its own. When
`docs/releases/<version>.md` exists, the release body is that post with the notes filled in.

## Steps

1. **Version.** Pick the version and the next build number. The build number is the one counter
   shared with the Android builds (`tools/release/README.md`, "versionCode"): take the next one,
   never reuse one. Set `version: <version>+<build>` in `pubspec.yaml`. Sparkle offers a Mac
   update only when its build number (`sparkle:version`) is higher than the installed one, so each
   published disk image's build number must exceed the last published one's.
2. **Changelog.** Move the `## [Unreleased]` items into `## [<version>] - <date>` with a summary
   line, and run `scripts/release-notes check`. Grayson approves the entry's wording
   before anything is built.
3. **Merge.** Both changes reach `main` through a pull request. The workflow runs from `main`, and
   only `main` can use the `release` environment that holds the macOS secrets.
4. **Dispatch.**

       gh workflow run release.yml --repo 312-dev/seam -f version=<version>

   `linux`, `macos` and `windows` (all `true` by default) leave a platform out with
   `-f macos=false`. Watch it with `gh run watch --repo 312-dev/seam`. A run takes about an hour,
   most of it the macOS notarization.
5. **Check the draft.** `gh release view v<version> --repo 312-dev/seam` lists the assets. Download
   them and check: the DMG with `spctl -a -t open --context context:primary-signature -vv` on a Mac
   ("Notarized Developer ID"); the AppImage with `--appimage-updateinformation`; any asset with
   `gh attestation verify`.
6. **Publish.** Grayson publishes the draft on GitHub. Only then does GitHub create the tag
   `v<version>` on the commit the workflow built, and only then do the download links work.
7. **Appcast.** Only after the release is published, hand its `appcast.xml` to the seam-web
   session, which publishes it byte for byte at `https://seam.312.dev/updates/macos/appcast.xml`.
   Mac users are offered the update from that moment. The appcast's download link points into the
   release, so published any earlier it sends Sparkle to a 404.
8. **Stores.** Build and upload the store versions by hand, with the notes
   `scripts/release-notes build` writes for each store.

The workflow refuses a version whose tag or release (draft included) exists already. To redo a
failed release, delete its draft first: `gh release delete v<version> --repo 312-dev/seam`.

## Secrets

All in the `release` environment of 312-dev/seam, which only `main` may deploy to, and used only
by the macOS job:

| Name | Kind | What |
|---|---|---|
| `MACOS_DEVELOPER_ID_P12_B64`, `MACOS_DEVELOPER_ID_P12_PASSWORD` | secret | The Developer ID Application certificate and key, imported into a keychain that lives for one job |
| `ASC_API_KEY_P8` | secret | The App Store Connect API key: the job installs the Developer ID provisioning profiles ("Seam Developer ID", "Seam Share Developer ID") through the App Store Connect API with it, and `scripts/package-macos-dmg.sh` notarizes with it |
| `SPARKLE_ED25519_SEED_B64` | secret | Sparkle's EdDSA private key, which signs the disk image and the appcast |
| `ASC_KEY_ID`, `ASC_ISSUER_ID` | variable | Which App Store Connect key that is |

## Not covered yet

- The Windows installer is not code-signed, so SmartScreen warns on first run.
- The AppImage is not GPG-signed (`docs/linux.md`).
- No direct Android APK: there is no direct-download build of the app with its own updater.
