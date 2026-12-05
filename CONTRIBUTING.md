<!--
SPDX-FileCopyrightText: 2019-Present Christian Kußowski
SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
SPDX-FileCopyrightText: 2026 312.dev LLC

SPDX-License-Identifier: AGPL-3.0-or-later
-->

# Contributing to Seam

Thanks for taking the time. This page covers what to send where, how to get a build running, what
a pull request should look like, and the terms contributions are accepted under.

## Where things go

- **A bug in Seam:** [open an issue](https://github.com/312-dev/seam/issues/new/choose). Say which
  platform and version, and for anything in a bridged chat, which bridge.
- **A security problem:** not an issue. See [SECURITY.md](SECURITY.md).
- **A bug that FluffyChat has too:** it is still welcome here, and worth reporting
  [upstream](https://github.com/krille-chan/fluffychat/issues) as well, since a fix there reaches
  more people.
- **A problem with a bridge or a homeserver:** that project's own tracker. Seam shows what the
  bridge sends it.
- **A feature idea:** open an issue before writing code. A short conversation first saves a pull
  request that cannot be merged.

## Getting a build running

You need Flutter at the version in `.fvmrc` and a Rust toolchain.

```sh
flutter pub get
flutter gen-l10n
flutter run
```

The generated localization classes are not checked in, so run `flutter gen-l10n` again after
editing anything in `lib/l10n/` or switching branches. Stale ones show up as "isn't defined for the
type 'L10n'".

Before you push:

```sh
dart format lib/ test/
flutter analyze
flutter test
```

CI runs the same three, plus a [REUSE](https://reuse.software) check: every new file needs an SPDX
header or an entry in `REUSE.toml`.

## Pull requests

- One change per pull request, branched from `main`. Large changes go down easier in pieces.
- Commit messages follow [Conventional Commits](https://www.conventionalcommits.org):
  `fix(chat): keep the draft when a send is cancelled`. Imperative, lowercase, no full stop. CI
  rejects anything else.
- A bug fix comes with a test that fails without it. If the bug cannot be reproduced, say what you
  tried rather than guessing at a fix.
- Seam ships on Android, iOS, macOS and Windows. A user-facing feature should work on all four, or
  come with a row in [docs/platform-parity.md](docs/platform-parity.md) saying what is missing
  and why.
- If you change behaviour that a comment or a page in `docs/` describes, change the words too.
- New user-facing text goes in `lib/l10n/intl_en.arb` with a description. Do not leave empty
  strings in the other `.arb` files.
- Understand what you send. You should be able to explain every line of your change in review,
  whatever tools helped you write it.
- Keep dependencies few. A new package needs a reason, a compatible licence and a maintainer.

### Code style

Most of this is inherited from FluffyChat and still holds.

- The app lives in `lib/`, entry point `lib/main.dart`. Screens are in `lib/pages/`, shared widgets
  in `lib/widgets/`, logic in `lib/utils/`, theme and settings keys in `lib/config/`.
- Each screen is split in two files: a `StatefulWidget` whose `State` is the controller
  (`chat.dart`, class `ChatController`) and a stateless view that takes the controller as its only
  argument (`chat_view.dart`, class `ChatView`). Views describe layout; anything that computes
  belongs in the controller or in `lib/utils/`.
- File names are `lower_snake_case`.
- Import `package:material_ui/material_ui.dart`, not `package:flutter/material.dart`. Seam carries
  its own copy of Flutter's Material library in `third_party/material_ui`, and the two `ThemeData`
  types do not mix.
- Prefer early returns and `switch` to `else` chains.
- Comments explain why, not what. A workaround links to the upstream issue it works around.
- Avoid code in the platform directories (`android/`, `ios/`, `macos/`, `windows/`, `linux/`)
  unless the feature needs the platform. It is the code that costs most to carry across Flutter
  upgrades.

### Working with bridges

Seam talks to mautrix bridges through the homeserver, and a few mistakes here reach a person's
real accounts on other networks:

- Never send `com.beeper.delete_chat`. Bridges delete the chat on the real network.
- Do not keep Seam's own state in `m.lowpriority` or `m.favourite`. Bridges copy those tags to the
  network. Use room account data under `dev.seam.*`.
- Test against a bridge you run yourself, with accounts you can afford to lose.

## Licence of contributions

Seam is licensed under the GNU AGPL, version 3 or later. Contributions are accepted on the same
terms: by submitting a pull request you agree that your contribution is licensed under
AGPL-3.0-or-later, and you confirm that you have the right to submit it. This is the "inbound
equals outbound" rule that
[GitHub's Terms of Service](https://docs.github.com/en/site-policy/github-terms/github-terms-of-service#6-contributions-under-repository-license)
already apply to public repositories. There is no contributor licence agreement to sign and no
sign-off line to add.

You keep the copyright in what you write. If you add a file, give it an SPDX header with your name
or "Seam contributors".

Please do not use the Seam name or logo for a fork you distribute. [NOTICE.md](NOTICE.md) explains.

## Conduct

Everyone taking part is expected to follow the [Code of Conduct](CODE_OF_CONDUCT.md).
