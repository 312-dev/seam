<!--
SPDX-FileCopyrightText: 2019-Present Christian Kußowski
SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
SPDX-FileCopyrightText: 2026 312.dev LLC

SPDX-License-Identifier: AGPL-3.0-or-later
-->

<p align="center">
  <img src="brand/png/seam-app-icon-round-256.png" width="96" height="96" alt="Seam logo: a speech bubble sewn across the middle">
</p>

<h1 align="center">Seam</h1>

<p align="center">
  A Matrix client for people whose conversations are spread across networks.<br>
  <a href="https://seam.312.dev">seam.312.dev</a>
</p>

<p align="center">
  <img src="docs/assets/seam-laptop-and-phone.png" width="820" alt="Seam on a laptop and a phone: the same chat list, with a conversation open on the laptop">
</p>

Seam is an open source [Matrix](https://matrix.org) client for Android, iOS, macOS, Windows
and Linux. It is built for accounts that use bridges. If your homeserver bridges
iMessage, Google Messages, WhatsApp, Signal, Discord or another network into Matrix, those chats
sit in Seam next to your Matrix rooms, and the chats you have with one person on several networks
can be merged into a single thread. It is a unified messaging app in the plain sense: one list,
one search and one notification per person.

Seam is a modified version of [FluffyChat](https://github.com/krille-chan/fluffychat) and is
published by 312.dev LLC.

## Get Seam

| Platform | Where | Status |
|---|---|---|
| Android | <a href="https://play.google.com/store/apps/details?id=dev.threeonetwo.seam"><img src="https://play.google.com/intl/en_us/badges/static/images/badges/en_badge_web_generic.png" height="60" alt="Get it on Google Play"></a> | Open testing |
| iPhone, iPad and Mac | [Join the beta on TestFlight](https://testflight.apple.com/join/wcnKmm5D), or download the Mac disk image from the [latest release](https://github.com/312-dev/seam/releases/latest) | Public beta. iOS and iPadOS 17.0 or later, macOS 12.2 or later (Apple silicon and Intel) |
| Windows | <a href="https://apps.microsoft.com/detail/9NQ35GKZK2BJ"><img src="https://get.microsoft.com/images/en-us%20dark.svg" height="48" alt="Get it from Microsoft"></a><br>or download the installer from the [latest release](https://github.com/312-dev/seam/releases/latest) | Windows 10 version 2004 or later, x64 |
| Linux | <a href="https://snapcraft.io/seam"><img src="https://snapcraft.io/en/dark/install.svg" height="48" alt="Get it from the Snap Store"></a><br>or download the AppImage or tarball from the [latest release](https://github.com/312-dev/seam/releases/latest) | x86_64. Run `sudo snap install seam`, or install it from your software centre |

There is nothing to sign up for. Seam has no accounts of its own: you sign in with a Matrix
account on a homeserver you choose.

## What it does

<p align="center">
  <img src="docs/assets/phone-one-thread.png" width="24%" alt="A conversation with one person, with messages from two networks in one timeline">
  <img src="docs/assets/phone-switch-network.png" width="24%" alt="The network switcher in a chat's top bar">
  <img src="docs/assets/phone-new-chat.png" width="24%" alt="New chat: one search across contacts, showing the networks each person is on">
  <img src="docs/assets/phone-transcript.png" width="24%" alt="A voice message with its transcript shown underneath">
</p>

<p align="center"><sub>Screens are recreations of the app with sample conversations.</sub></p>

- **Merged contacts.** When someone reaches you on more than one network, link their chats into
  one conversation. Messages appear in the order they were sent, each bubble takes the colour of
  its network, and you pick which network your next message goes out on. Seam suggests a link when
  two chats share a phone number or email address, and only links them when you say so.
- **One chat list.** Matrix rooms and bridged chats together, with a badge on each avatar for its
  network. Pin people to the top and drag them into your own order.
- **New chat from one search.** Search your chats, your bridges' contacts and, if you allow it,
  your phone's address book. The address book is matched on the device and is never uploaded.
- **A warning before a message goes somewhere you did not expect:** when the other person last
  wrote on a different network, or when your reply would come from a different number or address
  than the one they wrote to.
- **Voice messages you can read.** Transcripts are made on the device; the audio is not uploaded.
- **Search that covers encrypted chats**, from an index kept on the device.
- **Scheduled messages**, reactions, replies, threads, polls, stickers and GIFs.
- **A Windows build that behaves like a Windows app:** a window per chat, search in the title
  bar, a tray icon and an unread count on the taskbar.

Everything FluffyChat does well is still here: end-to-end encryption, encrypted key backup, device
verification, spaces, and a Material 3 interface that follows your system colours or an accent you
choose. Seam contains no analytics, no advertising and no automatic crash reporting.

Not every feature works the same way on every platform yet. [docs/platform-parity.md](docs/platform-parity.md)
keeps the honest list.

## Matrix and bridges

Seam talks to one thing: your Matrix homeserver. It does not connect to iMessage, WhatsApp,
Discord or any other network directly, and it is not a client for them.

A [bridge](https://matrix.org/ecosystem/bridges/) is a program that runs beside a homeserver and
relays a network's chats into Matrix rooms. Seam is written against the
[mautrix](https://docs.mau.fi/bridges/) family of bridges, and reads what each bridge reports about
itself to decide which actions a chat offers. If you run a bridge for a network, its chats show up
in Seam on every platform Seam runs on. That is the sense in which you can read and answer
iMessage chats on Android or Windows: through an iMessage bridge on your own server, which needs
a Mac to run.

What that means in practice:

- You, or whoever runs your homeserver, set up and operate the bridges. Seam includes none, hosts
  none and recommends none.
- A bridged chat is decrypted by its bridge so it can reach the other network. End-to-end
  encryption in Seam covers Matrix chats.
- Using a bridge may be against the terms of the network it connects to. That is between you and
  that network.
- Without any bridges, Seam is still a complete Matrix client.

## Build from source

You need [Flutter](https://docs.flutter.dev/get-started/install) at the version in
[`.fvmrc`](.fvmrc) and a [Rust toolchain](https://rustup.rs) (the encryption library, vodozemac,
is built from source).

```sh
git clone https://github.com/312-dev/seam.git
cd seam
flutter pub get
flutter gen-l10n
flutter run
```

`flutter gen-l10n` writes the localization classes, which are not checked in. Run it again after
changing a file in `lib/l10n/` or switching branches.

Platform notes:

- **Windows:** the Microsoft Store package is described in [docs/windows-store.md](docs/windows-store.md).
- **iOS and macOS:** Xcode with CocoaPods. One build at a time: the two share build state.
- **Tests:** `flutter analyze` and `flutter test`.

## Contributing

Bug reports and pull requests are welcome. [CONTRIBUTING.md](CONTRIBUTING.md) covers how to set up,
what a pull request should look like, and the terms contributions are accepted under. The design
notes for each feature are indexed in [docs/](docs/README.md).

- Questions and problems: [SUPPORT.md](SUPPORT.md)
- Security reports: [SECURITY.md](SECURITY.md) (please do not open a public issue)
- Conduct: [CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md)

## License

Seam is free software under the [GNU Affero General Public License](LICENSE), version 3 or (at your
option) any later version. Files carry [REUSE](https://reuse.software) licence headers, and
`REUSE.toml` covers the rest.

The licence covers the code. It does not cover the Seam name or logo, which are trademarks of
312.dev LLC: a fork you distribute needs its own name and icon. [NOTICE.md](NOTICE.md) has the
details, the credits, and the attributions for the names and badges on this page.

The binaries 312.dev LLC publishes in app stores are built from this repository, which is their
corresponding source.

- [Privacy policy](https://seam.312.dev/privacy)
- [Terms of use](https://seam.312.dev/terms)

## Credits

Seam exists because of [FluffyChat](https://github.com/krille-chan/fluffychat), by Christian
Kußowski and its contributors, and most of the code in this repository is theirs. It also stands
on the [Matrix Dart SDK](https://github.com/famedly/matrix-dart-sdk), on
[vodozemac](https://github.com/matrix-org/vodozemac), and on the bridges written by Tulir Asokan
and the mautrix contributors.

Seam is an independent project. It is not affiliated with or endorsed by FluffyChat, The Matrix.org
Foundation, Apple, Google, Microsoft, Canonical or any messaging network named here. Google Play
and the Google Play logo are trademarks of Google LLC. Microsoft and the Microsoft Store badge are
trademarks of the Microsoft group of companies. Snapcraft and the Snap Store badge are trademarks of
Canonical Ltd.
