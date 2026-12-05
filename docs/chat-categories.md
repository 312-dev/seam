# Chat categories

Texts from businesses fold into one row per category in the chat list, so
people stay in view. Categories: **Personal** (listed one by one), **Updates**
(orders, bills, appointments, trips), **Codes** (one-time codes), **Offers**
(marketing) and **Junk** (likely scams, silent). Everything is decided on the
device; nothing about a message leaves it.

## Where a chat goes

`ChatCategorizer.categoryOf` (`lib/utils/chat_categories/category_list.dart`),
in this order:

1. The master switch off: Personal.
2. The user's correction for the chat, if any (Move to, below).
3. Otherwise the rules, `categorizeChat`
   (`lib/utils/chat_categories/category_rules.dart`). Only SMS and RCS chats
   (the `gmessages` and `imessage` bridges) are sorted; groups, merged
   contacts and chats on other networks are Personal. A chat whose sent
   messages are not counted yet is Personal until they are.
4. A category switched off: Personal.

The rules read the sender (short code, toll-free, sender ID, ten-digit
number, or a name, taken for a person's), the text of the newest message and
how many messages the user has sent in the chat (`SentCounts`, read from the
stored history and kept up to date from syncs). Three sent messages make any
SMS sender Personal, as in Apple Messages.

`tool/chat_categories/classify.py` is the same rules in Python with the sets
they are measured on (`dev.jsonl`, `heldout.jsonl`); `evaluate.py` scores them,
and `test/utils/chat_categories/category_rules_test.dart` checks the Dart
rules sort both sets exactly as the prototype does. Change the two together.

## The list

`groupByCategory` puts each category's row where its newest chat would be, so
category rows and people interleave by newest message. Only all chats outside
search and spaces are grouped. A row shows the newest chat's name and message
and how many of its chats are unread; tapping it opens the category's chats
under a header with back and Mark all as read. Pinned chats stay in the
pinned row and out of category rows; an opened category lists its pinned
chats with the rest.

The Codes row shows a code that can still be copied as "Code 482913" with the
Copy button under it. A code is offered for copying for
`oneTimeCodeLifetime` (10 minutes) after it was sent, in the chat list and on
a notification posted in that time (`oneTimeCodeOf`, and the iOS
notification service extension's `oneTimeCode(of:ownUserId:now:)`).
`findOneTimeCode` also finds codes of capital letters and digits ("A7K-39Q")
near a passcode keyword, and "Enter 604117 to sign in".

## Move to

A chat's menu offers Move to (one chat, joined, categories on): Personal,
Updates, Codes or Offers. Junk is left to the rules. The pick is the chat's
correction and wins over the rules from then on.

## Settings and sync

Settings > Chat > Categories: a master switch and one per category, all on by
default. Both the switches and the corrections are account data, so every
Seam signed in to the account follows them:

- `dev.threeonetwo.seam.chat_categories` (global):
  `{"version": 1, "enabled": true, "categories": {"offers": false}, "updated_at": ms}`.
  Absent or non-boolean means on. A write changes one key of the stored
  event and keeps every other key, and never lowers `version`.
- `dev.threeonetwo.seam.chat_category` (per room):
  `{"version": 1, "category": "updates", "set_at": ms}`, `{}` once cleared.
  Per room, so moving one chat rewrites one small event.

The homeserver sees the switches and which chats were moved, not why.

## Notifications

A chat listed in Junk never notifies (`pushHelper`); its unread count still
shows on the Junk row.

On iOS the notification service extension shows a push itself while the app
is not running, and iOS lets an extension withhold a notification only with
the `com.apple.developer.usernotifications.filtering` entitlement, which the
app does not have. So there a Junk text is delivered quietly: it joins
Notification Center with no banner, no sound and no lit screen, and the app
removes it the next time it comes to the front (see
`docs/platform-parity.md`).

The extension decides Junk with a Swift port of the Junk rule
(`ios/Notification Service Extension/ChatJunk.swift`), reading the switches,
the chat's correction, `m.direct`, the bridge state, the merged contacts and
the stored events of the account's database. Change it together with the
Dart rules; `scripts/check_chat_junk_swift.py` runs the labelled sets and the
cases of the Dart test through it. Where the extension cannot tell what the
app knows it shows the push as any other: a chat only its bridge calls
one-to-one, which `m.direct` does not list, is not treated as Junk there.
