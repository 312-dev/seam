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

## [2.13.2] - 2026-12-05

A photo grid that follows your finger, and smarter chat merging.

### Improved

- **A photo grid that follows your finger.** Drag the photo grid up or down and it moves with you,
  then settles where you let go.
- **Smarter merge suggestions.** Seam suggests merging two chats with the same person when they
  share any phone number or email address.

### Fixed

- Notifications for chats you read on another device clear again.

## [2.13.1] - 2026-12-05

Smoother photo picking, and a clearer way to confirm another device.

### Improved

- **See where a confirmation went.** When you confirm this device from another one, Seam lists the
  devices it asked, and offers your recovery key if none of them is yours.

### Fixed

- The photo grid in a chat scrolls once you drag it up, and swiping down or pressing back closes it.
- Closing a photo with a quick swipe down no longer leaves a black screen.
- The chat list no longer leaves an empty band under the update banner.
- Confirming a device from another one closes the waiting screen on this one.

## [2.13.0] - 2026-12-04

Pick photos right in the chat, choose which address you send from, and see sharper profile pictures.

### Added

- **Photos right in the chat.** Pick photos from a grid under your message, without giving Seam access
  to your whole library.
- **Choose who it's from.** Pick which of your numbers or addresses a chat's replies come from.

### Improved

- **One Camera button.** Take a photo or record a video from the same button.
- **Quick actions that keep up.** Pin, mute, archive and mark as read take effect the moment you tap.
- **Sharper profile pictures.** Round pictures have smooth edges at every size.

### Fixed

- Tapping Retry on a message that failed to send moves it to the bottom of the chat. The unread line
  stays in place when you swipe to reply.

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
