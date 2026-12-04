# Seam

Seam is a Matrix messaging app forked from FluffyChat (Flutter), built for chats bridged from
other networks. Targets: Android, iOS, macOS, Windows. Keep this file short and current: when a
rule or gotcha below changes, change it here in the same commit.

## Layout
- `lib/pages/`: screens (chat, chat list, New chat in `new_private_chat/`, image viewer, settings).
- `lib/widgets/`, `lib/utils/`: shared widgets and logic; `lib/config/` holds theme and settings keys.
- `third_party/material_ui`: Seam's fork of Flutter's Material library. Import
  `package:material_ui/material_ui.dart`, not `package:flutter/material.dart`; the two `ThemeData`s
  are different types.
- `android/app/src/main/kotlin/chat/fluffy/fluffychat/`: native Android (engine sharing, bubbles,
  share sheet, firm press, sending service).
- `brand/`: logo and icon sources; regenerate assets with `brand/source/build_brand.py`.
- `linux/packaging/`, `snap/`, `flatpak/`: the Linux tarball, AppImage, snap and Flatpak
  (`docs/linux.md`). `lib/utils/self_update/`: updates of the builds that no store updates.
- `docs/`: design notes per feature. Read the one for the area you touch.

## Commands
- `flutter pub get`, then `flutter gen-l10n`: generated localizations (`lib/l10n/*.dart`) are
  gitignored, so regenerate after any `.arb` change or branch switch. Stale ones show up as
  "isn't defined for the type 'L10n'".
- `flutter analyze lib test` must report no errors.
- `flutter test`: the whole suite. Known failure on Windows, and on a Mac without `yq` and
  `cargo`: `test/screenshots/chat_list_test.dart` runs `scripts/prepare_vodozemac.sh` in `setUpAll`.
- `test/mockups/`: widget tests that render PNG mockups from the real widgets and theme. New UI is
  shown this way before it is built.

## Rules
- Feature parity: every user-facing feature ships on Android, iOS, macOS and Windows. Where a
  platform cannot do it the same way, give it the closest native equivalent in the same release or
  add a row to `docs/platform-parity.md` (what is missing, why, owner). Never silently Android-only.
- No speculative fixes. Reproduce the bug (a failing test, or a log that shows the failing path)
  before changing code. If it cannot be reproduced, add logging that names the failing step and
  stop there.
- Tests go red first: show the new test failing on the old code, then passing. Break the fix once
  on purpose to prove the test can fail.
- Comments and docs must not drift. Every change owns the prose describing it: sweep comments
  around each hunk, doc comments, and `docs/` for anything naming a symbol, value or flag you
  changed. Comments describe the code as it is, never its history.
- UI follows Material 3 and the app's real tokens (`FluffyThemes.buildTheme`). Quote spec values
  from the spec, not from memory.
- No em dashes in code, comments, docs or commit messages.
- Release notes: follow `docs/release-notes-style.md`; Grayson approves every entry. They are
  written once, in `CHANGELOG.md`, and `scripts/release-notes check` must pass.

## Git
- Conventional Commits, imperative, lowercase, no period, subject under 72 characters. No trailers
  of any kind (no co-author or session lines).
- One branch per change, merged into the integration branch with `--no-ff`.
- Stage files by name. Never stage the generated plugin registrants under `linux/`, `macos/` and
  `windows/`. Never `git stash`.

## Gotchas
- Android runs one shared Flutter engine for `MainActivity`, `BubbleActivity` and
  `ShareSheetActivity` (`EngineOwnership.kt`). An intent that arrives while another activity holds
  the engine must survive the recreate that takes it back.
- Release builds print warnings and errors only; `LogcatMirror` also writes info and above to
  logcat under the tag `Seam`. Use `Logs().i`/`Logs().w` for anything a device log must show.
- Access tokens expire every few minutes. All Matrix media requests go through
  `MediaAuthHttpClient`, which refreshes before sending and retries once after a 401.
- `test/flutter_test_config.dart` installs the test binding and turns off the media load watchdog
  timer and sqflite's lock warning timer. A test that needs its own binding lives in a folder with
  its own `flutter_test_config.dart` (see `test/zoom_binding/`).
- Tests run on Windows and Mac hosts, and `PlatformInfos` answers for the host. A test of one
  platform's behaviour sets `PlatformInfos.debugOperatingSystem` (and clears it after), as
  `debugDefaultTargetPlatformOverride` does not reach `PlatformInfos`.
- Bridges (mautrix bridgev2 behind the provisioning proxy, `lib/utils/bridge_provisioning.dart`):
  - Never send `com.beeper.delete_chat`: bridges delete the chat on the real network.
  - Never store Seam-private state in `m.lowpriority` or `m.favourite`: bridges copy those tags to
    the network. Use room account data under `dev.seam.*`.
  - Call `/search_users` only for allowlisted bridges: some write search results onto the person's
    stored name.
  - Do not call `resolve_identifier` for a contact whose bridged DM the user has left: some bridges
    then detach the old room and start a new, empty one.
- Leaving a bridged room does nothing on the real network, and the bridge may add the user back on
  the next message.
