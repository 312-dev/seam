<!--
SPDX-FileCopyrightText: 2026 312.dev LLC

SPDX-License-Identifier: AGPL-3.0-or-later
-->

# Seam documentation

Documentation lives in this folder, next to the code it describes, and changes in the same pull
request as the code.

## Using Seam

There is no user manual yet. For now:

| Question | Where |
|---|---|
| What Seam is, and where to get it | [README](../README.md), [seam.312.dev](https://seam.312.dev) |
| What Seam does with data | [Privacy policy](https://seam.312.dev/privacy) |
| Something is not working | [SUPPORT.md](../SUPPORT.md) |
| Setting up a bridge | [mautrix bridge documentation](https://docs.mau.fi/bridges/), [Matrix.org bridge directory](https://matrix.org/ecosystem/bridges/) |

## Working on Seam

Start with [CONTRIBUTING.md](../CONTRIBUTING.md). Then read the page for the area you are touching:
each one records how the feature works and why it was built that way.

| Page | Covers |
|---|---|
| [chat-categories.md](chat-categories.md) | Texts from businesses folded into Updates, Codes, Offers and Junk rows: the rules, the list, Move to, the synced switches |
| [merged-contacts.md](merged-contacts.md) | One person on several networks shown as one chat: the data model, how links sync between devices, the timeline and the network switcher |
| [media-browser.md](media-browser.md) | Where a chat's lists of images, videos, links and files come from, and what they cost |
| [send-order.md](send-order.md) | Why messages sent close together arrive in order, the send queue's clusters, Cancel sending and Retry all |
| [haptics.md](haptics.md) | Which message events produce a haptic, on which platforms |
| [sounds.md](sounds.md) | The interface and notification sounds, when each plays, and their licence |
| [platform-parity.md](platform-parity.md) | What each platform has and lacks, feature by feature |
| [windows-store.md](windows-store.md) | Building the Microsoft Store package, and how the packaged build differs from a plain one |
| [releasing.md](releasing.md) | Making a release: the chat-driven steps, the draft release the workflow builds, its assets and secrets |
| [release-notes.md](release-notes.md) | How the app shows CHANGELOG.md: the banner after an update, What's new, the update prompt |
| [release-notes-style.md](release-notes-style.md) | How to write release notes, the grammar CHANGELOG.md keeps, and the `scripts/release-notes` tooling |
| [dev-control.md](dev-control.md) | A debug-only HTTP server for driving the app from a script, used for screenshots and timing |

Elsewhere in the repository:

| Path | Covers |
|---|---|
| [`brand/BRAND.md`](../brand/BRAND.md) | The logo, colours, icon files and how to regenerate them |
| [`android/store/README.md`](../android/store/README.md) | The Google Play listing text and graphics, and the checks they must pass |
| [`NOTICE.md`](../NOTICE.md) | Credits, licences and trademarks |
| [`CHANGELOG.md`](../CHANGELOG.md) | Seam's release notes, the one source of what the app and every store show |
| [`docs/fluffychat-changelog.md`](fluffychat-changelog.md) | FluffyChat's release history up to the fork |

Images used by the README are in [`assets/`](assets). They are recreations of the app with sample
conversations, not captures of anyone's chats.
