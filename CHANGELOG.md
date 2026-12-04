<!--
SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat

SPDX-License-Identifier: AGPL-3.0-or-later
-->

# Release notes

What changed in each version of Seam, newest first, written for the people
who use it. The app shows these notes after an update and in Settings > About,
and `scripts/release_notes.dart` writes every store's and update feed's notes
from them, so this file is the only place release notes are written.

The format is [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), held
to a subset the app parses:

- `## [x.y.z] - YYYY-MM-DD`, then one summary paragraph: what the release is
  about, in one sentence. It is the banner's text and opens every store's
  notes.
- `### Added`, `### Improved` or `### Fixed`, each a list of `- ` items, one
  sentence each, in the order they matter.
- `## [Unreleased]` collects what has merged for the next version and is not
  shown anywhere.

Every word here reaches the stores, so the store rules apply to all of it (the
script checks them): no price or ranking words (free, best, top, new, #1), no
other company's product or network by name, no em or en dashes or smart
quotes. Developer history is the git log; FluffyChat's own changelog, up to the
2.11.6 Seam was built from, is `docs/fluffychat-changelog.md`.

## [Unreleased]

## [2.12.0] - 2026-12-04

One thread per person across your bridges, voice messages you can read, and attachments that keep sending in the background.

### Added

- Merged contacts: a person's chats on every network you bridge become one thread, and replies go where they last wrote from.
- A warning before a message would leave from somewhere the conversation did not come from.
- Retry a message that failed to send, send it through another network, or cancel it.
- Transcripts of voice messages, made on your device.
- Media in chat details: every photo, video and file a chat has shared.
- Online status in chats and groups, with a switch in Settings to hide yours.
- Tap a reaction to see who reacted.
- Sounds and haptics for sending, receiving and reacting.
- Press firmly on a chat to peek at it without opening it.
- Share from other apps straight into a chat, on every platform.

### Improved

- Attachments keep sending with Seam in the background, and long videos are compressed before they send.
- Tap Edited under a message to see its earlier versions in place.
- A message's menu lifts it out of the chat and leaves out what its network cannot do.
- On desktops, drag the chat list wider or narrower, zoom the whole app, and open a message's menu from the keyboard.

### Fixed

- Group chats bridged from other networks show as groups.
- An upload the server refuses as too large is shrunk and sent again.
- Notifications say what kind of media arrived, and keep every sender's picture.
