<!--
SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat

SPDX-License-Identifier: AGPL-3.0-or-later
-->

# Release notes

What changed in each version of Seam, newest first, written for the people who use it. The app shows
these notes after an update and in Settings > About, and `scripts/release-notes build` writes every
store's and update feed's notes from them, so this is the only place release notes are written.

How to write an entry, and the exact Markdown this file may use, is `docs/release-notes-style.md`.
`scripts/release-notes check` (run in CI) refuses anything else. Grayson approves every entry.

Developer history is the git log. FluffyChat's own changelog, up to the 2.11.6 Seam was built from, is
`docs/fluffychat-changelog.md`.

## [Unreleased]

## [2.12.0] - 2026-12-04

All your chats in one place, with one conversation for each person.

### Added

- **One thread per person.** Chats with the same person on different networks become one conversation,
  and your replies go where they last wrote to you.
- **Read voice messages.** Show a transcript under any voice message, made on your device.
- **Every photo in one place.** Media in chat details gathers every photo, video and file a chat has
  shared.
- **See who's around.** Online status shows in chats and groups, and you can hide yours in Settings.

### Improved

- **Sending that keeps going.** Photos and videos finish sending after you leave Seam, and long videos
  are made smaller first.
- **Replies that land right.** Seam asks before a message would go out somewhere the conversation
  didn't come from, and offers another network when a send fails.

### Fixed

- Group chats from your bridges show as groups, and notifications say what kind of media arrived.
