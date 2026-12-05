# Merged contacts

One person reached over several networks (iMessage, SMS/RCS, Telegram) shows
as one chat, with one timeline and a chosen network to send from. Matrix has
no such concept, so this is a client feature whose state syncs between this
fork's installs through account data. Other clients keep seeing the separate
rooms, and nothing is written into the rooms themselves.

## Scope

- A merged contact is a set of 1:1 rooms with the same person, or of group
  chats: groups with the same name on different networks, merged by the
  user, and groups on one bridge with exactly the same people, which the
  app merges by itself (see "Same-people groups").
- Rooms stay separate on the server. Unmerging loses nothing.
- Every message is sent into exactly one room. Nothing is cross-posted.

## Data model

One account data event, `im.fluffychat.merged_contacts`:

```json
{
  "version": 1,
  "contacts": {
    "c_7f3a": {
      "name": "Harrison Young",
      "rooms": ["!imsg:example.org", "!gmsg:example.org"],
      "send_via": "!imsg:example.org",
      "send_mode": "preferred",
      "updated": 1795449600000
    }
  },
  "dismissed_suggestions": [["!a:example.org", "!b:example.org"]]
}
```

- `rooms`: ordered, most preferred first. A room belongs to at most one
  contact. The first entry is the fallback order after `send_via`.
- `send_mode`: `preferred` (always `send_via` unless the user picks another
  for one message) or `last_received` (reply on the network they last wrote
  from).
- `name` is optional, set by renaming the contact, which also writes
  `"name_set": true`. Without it a one-to-one contact shows the display
  name of the `send_via` room, and a contact of group chats the name its
  rooms give it now (see "Same-people groups"). A group contact's `name`
  without `name_set` that is one of its rooms' own names, as an earlier
  version stored the name a conversation showed when a chat was added to
  it, is not used, so the name follows the rooms.
- `fallback` (optional, default false) turns on the offer to resend a failed
  message through the next network (see SendRouter).
- `online_status` (optional) is where the person's online status comes
  from: a room ID for always that room, or `hidden`. Absent, unknown or
  naming a room not in the contact, it is whichever network provides one. A
  build that does not know the field drops it on its next write.
- Conflicts between devices: last write wins per contact, by `updated`. The
  whole event is small, so it is rewritten on every change. Since account
  data is replaced whole, a device that sees its own edit (made within the
  last five minutes) overwritten by another device's copy reconciles the two
  per contact and writes the result back.
- Unmerging leaves a tombstone, `{"removed": true, "rooms": [], "updated":
  ...}`, so an older copy of the contact on another device cannot bring it
  back. Tombstones older than 30 days are dropped on the next write.
- Rooms that are left are dropped from a contact
  when the event is read. A contact with fewer than two rooms dissolves. This
  happens in the in-memory view only: the stored contact keeps the room, so a
  room that is briefly missing (rooms not loaded yet, a stale `m.direct`)
  comes back on its own. When two contacts claim one room, the more recently
  updated one keeps it.

## Layers

```
MergedContactsStore        account data <-> in-memory index (roomId -> contact)
MergedContact              rooms, send_via, derived name/avatar/unread/last event
MergedTimeline             k-way merge of the rooms' Timelines
SendRouter                 which room a new message, reply, reaction goes to
MergeSuggester             finds rooms that look like the same person
UI                         chat list tile, merged chat screen, app bar network button, manage sheet
```

### MergedContactsStore (`lib/utils/merged_contacts/store.dart`)

- Loads from `client.accountData`, listens to `onSync` for changes to the
  event type, exposes `contactForRoom(roomId)` in O(1) and a change
  notifier (`revision`).
- All writes go through it: `merge(rooms)`, `unmerge(contactId)`,
  `removeRoom`, `setSendVia`, `setSendMode`, `setOnlineStatus`, `rename`,
  `reorderRoom`, `dismissSuggestion`. A write shows at once and is undone if the server
  rejects it.
- One store per client, reached through `MergedContactsStore.forClient`
  rather than the `Matrix` widget, so the push handler, which runs without
  the widget tree, sees the same contacts. Account data and room access go
  through a small backend interface so the store is unit tested without a
  server.

### MergedContact

Derived, never stored:

- last event: newest `lastEvent` across rooms
- unread and highlight counts: sums; `isUnread` if any room is
- avatar: the picture of the network last talked on that has one: the
  rooms newest activity first, either direction, the first with a picture
  (`networkPictureOf` in `lib/utils/merged_contacts/person_photo.dart`)
- name: `name` when the user set it, else the `send_via` room's name, or
  for group chats the live name (`liveGroupName`)
- networks: the bridge each room belongs to, for badges (from the room's
  parent space, the same source as the chat list's corner badge)
- muted: only if every room is muted

### Whose picture shows for a person (`lib/utils/merged_contacts/person_photo.dart`)

One rule wherever a person's picture shows: New Chat's rows, the chat
list, a chat's header and details, Android notifications (the
MessagingStyle people, the conversation shortcut, so the bubble and
Android Auto too), the iOS notifications the app shows itself, and Windows
toasts.

1. Their photo in the phone's address book. `PhoneContacts.load` reads
   each entry's thumbnail with the same permission as its numbers, at the
   app's start and each time New Chat opens, and `AddressBookPhotos` keeps
   them in the app's own support directory under each of the entry's
   numbers (E.164) and emails (lower case), with those read into memory
   for the screens. A notification in a background isolate reads the file,
   never the address book. They are dropped when the permission is gone or
   the user declines it, and never leave the device. A person is matched
   by every number and email Seam knows them by (`personIdentifiersOf`:
   the bridges' profile identifiers, as the merge suggestions use, and a
   merged contact's stored identifier).
2. Else the picture of the network last talked on that has one, then the
   older networks: `networkPictureOf` over a merged contact's rooms, or the
   one chat. In New Chat, a row with no chat picture takes a bridge's
   picture of the person in the switcher's network order.
3. Else their initials.

Group chats have no address book photo; a merged group's picture follows
rule 2. On Windows there is no address book, so rule 2 decides. The iOS
notification service extension, which shows pushes while the app is not
running, does not read the address book or the app's photos yet.

### MergedTimeline (`lib/utils/merged_contacts/merged_timeline.dart`)

Wraps one SDK `Timeline` per room.

- `events`: merge of the rooms' event lists by `originServerTs`, newest
  first, ties broken by room order then event ID so the order is stable.
- Recomputed incrementally: each child timeline's `onInsert/onChange/
  onRemove` maps to an index in the merged list.
- `requestHistory()`: asks the room whose oldest loaded event is newest, so
  the merged list never has a gap: an event is only shown once every room
  has loaded back to its timestamp, or has no more history. That boundary
  ("safe horizon") is the max over rooms of their oldest loaded timestamp.
  Events older than the horizon stay hidden until the other rooms catch up.
  The bound is strict: events at exactly the horizon wait too, since a room
  can hold more events with that same timestamp. A room that keeps
  answering history requests with nothing new (three times in a row) while
  claiming to have more stops holding the horizon, so it cannot hide the
  others' history for good.
- `canRequestHistory`: true while any room can.
- Jump to an event: load context in its own room, and open each other room
  around its event nearest that time (`timestamp_to_event`), as fragments
  too. Fragments add an upper bound to the window, the min over rooms of
  their newest loaded timestamp, and loading newer events asks the room
  holding it. A room with nothing that old opens live.
- Read marker: per room. The merged "new messages" line sits above the
  oldest unread event across rooms.

The ordering, the window and the choice of room to load from live in
`MergedOrder` (`merged_order.dart`), generic over the event type and unit
tested with plain values, including a run that loads history step by step
and checks shown events never change. Changes in a room map to inserts,
removals and updates at merged indexes by diffing the merged list.

`ChatController` today owns a single `Room` and `Timeline`. Rather than a
new `ChatTimelineSource` interface, `MergedTimeline` implements the SDK's
`Timeline` (forwarding to the rooms' timelines), so the event list, message
widgets, reply and edit lookups and scroll code take it unchanged: the
change to the controller is choosing which timeline to open. Message
widgets already take an `Event` that carries its own `room`, so per-event
actions keep working. In a merged chat the controller's `room` is the
composer's target room, so everything that reads it (encryption,
permissions, the typing notification sent) follows the target network. The
typing bubble is the exception: it watches every one of the contact's rooms,
since the person may be typing on any network (`TypingIndicators`).

### SendRouter (`lib/utils/merged_contacts/send_router.dart`)

| Action | Goes to |
|---|---|
| New message, attachment, voice message, sticker, location, poll | the composer's current target room |
| Reply, thread reply, reaction, edit, redaction, pin | the room of the event acted on |
| Read receipt | each room, up to its own newest visible event |
| Typing notification | the composer's target room |
| Draft | stored per contact (`draft_contact_<id>`), not per room |

The preferred network only decides where a message that starts something
new goes. Anything that acts on an existing message (reply, reaction, edit,
redaction, thread reply) must go out on the network that message is on, from
the account the user has on that network, whatever `send_via` says: an
iMessage reaction cannot be delivered through SMS. While the user is
replying, editing or writing in a thread, the network button in the app bar
shows that message's network, and its menu shows the other networks faded
with a line saying why, so it is clear the answer will not use the default.

Every send in the chat screen asks `SendRouter` (`route(action,
eventRoomId:)` and `composerTarget(editRoomId:, replyRoomId:,
threadRoomId:)`); an action on a message without that message's room is an
error, not a default. Message widgets, which have no router, reach the room
through `event.roomFor(action)` (`routed_event.dart`), which states the same
rule. The router works on room IDs only and is unit tested per action.

Target room for a new message:

1. The network picked in the app bar (`ChatNetworkButton`). Picking also
   stores it as the contact's `send_via`, so the next visit starts on it.
2. `send_mode == last_received`: room of the newest incoming event.
3. `send_via`.

Fallback is opt-in per contact and only on a definite failure: if the send
ends in `EventStatus.error`, offer "Send via <next network> instead" on the
failed bubble. It does not resend by itself, since a silent SMS fallback can
leak a message meant for an encrypted network. The switch is in the manage
sheet (`fallback` in the data model). The offer appears in the failed
message's selection bar and context menu, for text, emote and notice
messages that start something new: a reply, thread reply or edit belongs to
its message's network and is never moved, and a failed attachment may not
have uploaded, so it is retried where it was. "Next" is the following room
in the contact's order, wrapping around (`SendRouter.fallbackRoomFor`). The
failed copy is removed once the new one is on its way.

Attachments are fitted to the room they actually go to, not the room on
screen. Each mautrix bridge publishes what its network accepts in a
`com.beeper.room_features` state event (state key is the bridge's own);
`RoomFeatures` (`lib/utils/room_features.dart`) reads the newest one, and
`adaptMediaForRoom` (`lib/utils/media_adaptation.dart`) applies it before
`sendFileEvent` in `sendAttachments`, `SendFileDialog`, voice messages and
keyboard-inserted media. An image type the room does not take is re-encoded
as PNG, a video as MP4 where the platform can transcode (Android, iOS,
macOS), else either goes as `m.file` if the room takes that type as a file;
otherwise, or over the room's `max_size`, nothing is sent and a snackbar names
what the chat accepts. A caption the room refuses is sent as its own text
message after the media. A room without the event behaves as before.

### Send warnings (`lib/utils/send_warning/`)

Before a message goes out, `confirmSendTarget` (`send_warnings.dart`) asks
when it would leave somewhere the other person did not last reach the
user: a Material dialog (`lib/widgets/send_warning_dialog.dart`) with three
buttons, the filled one sending where they reached the user, one sending
as it would have gone, and Cancel, and a "Don't ask again" checkbox. Side
by side they read Cancel, then the other two with the filled one at the
trailing edge; stacked, as on a phone, the filled one is on top and Cancel
last. Its text names networks and addresses in words, with no logos. Both
warnings are one switch, "Ask before switching" (Settings > Chat >
Sending, `AppSettings.warnBeforeSendingElsewhere`, on by default), which
either dialog's checkbox turns off whichever button is pressed. Cancel, or
the dialog dismissed (Escape, Back, a tap outside), sends nothing, and the
composer keeps the message.

- Network warning: a new message in a merged one-to-one contact, or to
  one person in New chat, going out on another network than that of the
  person's newest message across their chats (`lastInboundMessage` in
  `inbound.dart`: their messages, stickers and polls, not the user's own
  from any device nor the bridge bot's; a chat whose last event is the
  user's own is looked up in the timeline loaded, then in the events
  stored on the device). The dialog reads "Send with Google Messages?",
  "Sal's last message came from iMessage.", with "Send with iMessage",
  which switches to their network as the network button does (as the
  contact's default too) and sends there, "Send with Google Messages",
  which sends as it would have gone, and Cancel. A reply, thread reply or
  edit is not asked about, as it goes out on its message's network; nor is
  a group, a chat that is not merged, or a room shown on its own
  (`?single=1`), each of which has one network.
- On purpose: a network picked in the chat's network button (a tap in
  the menu or the long-press flip), in New chat's switcher or a row's
  network pill, or sent on with the warning's "Send with" it, is noted
  for the
  conversation (`SendChoices`, by merged contact, else by chat) with the
  person's newest message known then. It keeps the warning quiet about
  that network until they write again from any network: a message other
  than that one, and newer. A network that became the one used some other
  way is not on purpose and still asks: the default set in the manage
  sheet, New chat's latest-activity default after the user wrote from
  another app, `last_received` mode. The notes are kept on the device
  (`AppSettings.sendWarningChoices`), not synced.
- Address warning: an iMessage chat can send from any of the user's
  addresses, phone numbers and emails. The bridge says which in the
  `net.graysons.imessage.handles` room state (contract v1; every name it
  defines is in `imessage_handles_contract.dart`, sent by the bridge bot):
  `addressed`, the user's address the person last wrote to, `send_from`,
  the one the next message goes out from, `reason`, `chosen_by` and
  `changeable`. A message in a one-to-one chat, replies included, asks when
  both are known and differ and the chat can change its address, unless
  `chosen_by` is `client` or Seam noted that address for the chat since the
  person last wrote there ("Use" with that address notes it). In practice
  it asks after the user replied from another address on their iPhone or
  Mac (`chosen_by` `apple_device`), since the bridge clears a choice when
  the person writes to another address. SMS chats and groups never ask.
  The dialog reads "Different address", "Sal messaged you at (404)
  555-0112, but this reply would come from gray@example.com.", with "Use
  (404) 555-0112", "Use gray@example.com" and Cancel; phone numbers show as
  the app formats them everywhere (`formatPhoneForDisplay`, below). "Use"
  with the address they wrote to sends `PUT .../net.graysons.bridge/
  imessage/v3/send_handle/{roomId}` with `{"send_from": null}`, clearing
  the choice ("Automatic"), on the provisioning proxy with the user's own
  access token, and sends once the bridge answers 200 with that address:
  the bridge stores the choice before answering and reads it for each
  message, so the message goes out from it without waiting for the changed
  state event, and until that event syncs the answer stands in for it. A
  400 (an address the account cannot send from), 404 (a chat the bridge
  does not know), 409 (a chat that cannot change its address), 503 (the
  bridge is not connected), an answer that still sends from the other
  address, or no answer shows a snackbar and sends nothing.
- Send from (`lib/pages/chat/send_from_menu.dart`): in an iMessage direct
  chat (`isIMessageDirectChat`: one-to-one, its ghost an `@imessage_` one)
  the network menu has a From item (`SendFromMenuEntry`) of its own right
  under the checked iMessage row, nested under it: "From (404) 555-0112"
  lined up with the network's name, a "↳" (`subdirectory_arrow_right`) in
  the logo's place, and a chevron at its end. It is a normal menu row, 48
  dp on a phone and 44 dp with a mouse, and does one thing, opening the
  submenu of addresses, as Material 3 asks of a menu item; the iMessage row
  itself only picks the network. Why it sends from there is the item's
  tooltip and part of its semantics label, not shown: "The number Sal
  wrote to" (or "The address" for an email), "Chosen on your iPhone or
  Mac", "You chose this" or "Your default address". With no state event
  yet (a direct chat gets one on the first change or the first message
  sent from Matrix) it asks the bridge as the menu opens, `GET` on the
  same path, reading "From: checking…" until it answers and "From: not
  known yet" when it cannot tell (the reason in the tooltip), disabled in
  both; the answer stands until a state event comes. The submenu lists
  "Automatic" (the address the person writes to), then each of the user's
  addresses (`available`) with a phone or mail icon, the current choice
  checked. In a window 600 dp wide or more (Material 3's medium width)
  with room beside the menu it cascades there, its first row level with
  the item, to the menu's left when it fits and else its right; narrower,
  as on a phone, it takes the menu's place, opening where the menu did
  with a "‹ From" back row first. The right arrow opens it from the item
  (the left in a right-to-left language); the left arrow or Escape closes
  it. A pick sends the `PUT` with that address, or `null` for Automatic,
  and returns to the network menu, still open, the item showing a
  progress ring in the chevron's place until the bridge answers and then
  the new address (`SendFromController`, kept by the network button so a
  switch outlives the menu closing). A failure shows "Couldn't change the
  address: ...", and after a 409 the bridge is asked again, so the item
  turns disabled. An SMS chat shows its address disabled, with no chevron
  ("SMS chats can't change this" in the tooltip); a group has no item and
  asks nothing, since a group always sends from the account's address.
- Asked from the chat's send (text, attachments, keyboard-inserted GIFs,
  effects), voice messages, stickers, and New chat's send. Never asked,
  so never held up: a reply from a notification (Android, which Android
  Auto and Google Assistant reply through; iOS; macOS; a Windows toast),
  Mark as read, a reply from the car app, a failed message tried again,
  and a scheduled message (sent by the homeserver, or at once from its
  sheet). Locations and polls are not asked about either.

### Same-people groups (`lib/utils/merged_contacts/same_groups.dart`)

A network can keep several threads with the same people (iMessage does),
and its bridge makes a room for each. Joined group chats on one bridge
(the `m.bridge` bot, else the bridge space) whose people are the same,
joined or invited, besides the user and the bridge bot, are one
conversation without the user doing anything (`findSameGroups`):

- The store adds an automatic contact for each such set (ID prefix
  `auto_`, `MergedContactEntry.automatic`) next to the stored ones. It
  lives in memory only and is made again on every reindex, which also runs
  on new messages. A sync with nothing but messages only sorts the groups
  found last again; room state, members, joins, leaves, `m.direct` and
  what `MatrixFeatures` knows of bridges have them looked for again
  (`ClientMergedContactsBackend.sameGroups`). A room in a contact the user
  made is left out of it.
- Its rooms are ordered most recently active first, and new messages go to
  the first (`send_via`). Replies, edits and reactions go to their
  message's room, as for every merged contact.
- Its name, like that of any contact of group chats without a name the
  user set, follows the rooms as they are now (`liveGroupName`): the
  newest room's name that the bridge did not build from the members, else
  the newest built name that still matches its room's members, else the
  members' names built the same way. A name is built (`groupNameIsBuilt`)
  when the bridge's `dev.macoun.group_name` state says `"generated":
  true`; without that event, when the room has no name, is named "Group
  Chat", or is named as the iMessage bridge builds one: the other members'
  names joined with ", " for four or fewer, "A, B, C +N more" for five or
  more, in any order. A list of only some of the members (two or more, or
  the three before "+N more") counts as built too, since the bridge builds
  a name again only some time after someone joins.
- Rooms on different bridges, and rooms whose people differ at all, are
  never merged this way. A room whose member list is not all in memory is
  left out until it is loaded (its joined members, at most 50, once a
  session, shared with the chat list's group avatars).
- Unmerge and removing a room store the pairs of rooms as dismissed
  (`dismissed_suggestions`), so the contact is not made again. Renaming
  or picking another default network is not stored for an automatic
  contact.
- Adding a chat to it with the chat's "+" stores a contact made of its
  rooms and the added one, with no name of its own, and the conversation
  opens under the new contact's route. The automatic one is not made again,
  as its rooms now belong to a contact the user made. Added the other way,
  to another network's group, it joins whole, all its rooms together.
- The chat list badges it as its one network, and the chat's network
  switcher shows that network once, for the room the next message goes
  to. A group conversation without a picture shows its members, as a
  single group does.

### MergeSuggester (`lib/utils/merged_contacts/suggester.dart`)

Groups direct chats that share an identifier and never merges without the
user. A direct chat here is a one-to-one chat by `RoomKind.isOneToOne`
(`lib/utils/room_kind.dart`), the rule every screen uses: what the bridge
says in its `m.bridge` state when it names a type, else `m.direct`. A
bridgev2 bridge writes `com.beeper.room_type.v2` (`dm`, `group_dm`, ...)
and also the legacy `com.beeper.room_type: dm` for a group DM such as an
Xbox group, so v2 decides when it is there, and only its `dm` is
one-to-one; else the legacy key, `dm` or `group`
(`RoomBridge.oneToOne`). Suggestions take only `isMergeableOneToOne`
chats: the bridge says one-to-one, or `m.direct` lists the chat and
exactly one other person is in it, so a group that `m.direct` lists by
mistake is never suggested. Service members (`io.element.functional_members`, and the bridge
bot, which stays joined in every portal) are not people: they never count,
name a chat, type or read. Each chat is matched on two things: its display name, and a primary
identifier, the first one available in this order:

1. **Phone number**, normalised to E.164. Sources: the iMessage bridge's
   user IDs (`@imessage_tel=3a+1404...`), and the `com.beeper.bridge.
   identifiers` list in a contact's profile. The Google Messages bridge only
   publishes that list with `phone_numbers_in_profile: true` in its config,
   which this feature assumes is set.
2. **Email address**, lower-cased, from the same sources (`@imessage_
   mailto=3a...`).
3. **Display name**, normalised (case, whitespace, punctuation).

Two rules apply before any match. A chat titled with a bare phone number,
short code or email address is unnamed and is never suggested: those are
mostly automated senders, and a number alone does not say who would be
merged. A group with two chats on the same network is skipped whatever it
matched on, because that is a duplicate room from the bridge rather than one
person on two networks.

Two chats land in one group when they share the primary identifier, any
other phone number or email address the chat is known by (a bridge can
list several, such as every address on a contact card), or the name. The name is needed because bridges expose different things: one puts
the number in the user ID, another shows only the contact's name. A group
that shares a phone number or email is a strong suggestion; one that shares
only a name is weak, since two people can share a name. Both are offered in
the banner, strong ones first. The identifier a suggestion matched on is
shown with it ("Same number: (404) 555-..."). Dismissals are stored in
`dismissed_suggestions`; joining such a pair from the chat's "+" takes the dismissal back.

#### Phone number normalisation

Bridges format numbers differently (`+14045551234`, `tel:+1404...`,
`(404) 555-1234`, `404-555-1234`, `1 404 555 1234`, URL-encoded as
`3a+1404...` in user IDs), so every number passes through one function,
`normalizePhone(raw, defaultRegion)`, before it is compared or stored:

1. Decode the bridge's escaping (`=3a` is `:`), drop a `tel:` prefix and
   any extension (`;ext=`, `x123`).
2. Strip everything except digits and a leading `+`; turn a leading `00`
   into `+`.
3. No `+`: apply the default region. For `US`, 10 digits get `+1`, and 11
   digits starting with `1` get `+`.
4. Result must be `+` and 8 to 15 digits (E.164). Anything else, such as
   short codes (`83356`) and alphanumeric senders, is not a phone identifier
   and falls through to name matching.

The default region comes from the merged contacts settings ("United States
and Canada" or "Elsewhere"), else the device locale's country, else the US.
No bridge used here exposes the user's own number, so that source is not
read.
Comparison is exact on the normalised form. A full library (libphonenumber)
is not needed for this and would add size; the function is small and unit
tested with each bridge's real formats.

Numbers are shown to people through one function, `formatPhoneForDisplay`:
in the national format when the number is from the user's own region, in
the international format otherwise. The region is the one picked in the
merged contacts settings, else the device locale's country
(`phoneDisplayRegion`); with neither, every number is international. Only
+1 numbers have their layout here: "(404) 555-0122" at home, "+1
404-555-0122" from elsewhere. Other countries group their digits in ways
that would need per-country tables, so they show the international way
with the country code apart and the rest as is ("+44 2079460958"). A
number that is not E.164 is shown as given. Stored and sent numbers stay
E.164. It feeds every number shown: New chat's rows (the name of a number
typed or of an unnamed address book entry, the second line, the "Couldn't
check" lines) and Add people's, the chat's network menu and Chat
details' network rows, the "Same number" of a merge suggestion, the line
under a bridged person's name (member lists, the group's people), and the
address warning.

The matched identifier is also saved on the contact as `identifier`
(`{"type": "phone", "value": "+1404..."}`), so a new chat with the same
number on another network can be offered for the existing contact.

`MergeSuggestionService` (`suggestion_service.dart`, one per client) runs
the suggester off the chat list's build path: after the first sync, then
three seconds after the direct chats (joins, leaves, `m.direct`, member or
name changes) or the merged contacts change. Profile identifiers are only
fetched for bridge ghosts (a `<bridge>_` localpart) whose user ID carries
no number or email, one request at a time and at most 50 per pass, through
`GET /profile/{user}/com.beeper.bridge.identifiers`. Answers are cached on
the device for seven days, an empty answer for one day (the bridge may
start publishing numbers), and a failed request is retried on the next
pass.

## UI

### Chat list

- One tile per contact, sorted by the contact's newest event. Member rooms
  are hidden from the list (and from space views) while merged. The contact
  takes the place of the first of its rooms in the SDK's room order, which is
  pinned first, then newest first (`MergedChatList` in
  `lib/pages/chat_list/merged_contact_list.dart`).
- A contact passes a filter (Unread, a source space, the space being
  viewed) when any of its rooms does, and counts as unread for the
  unread-below chip and the pinned row when any room is unread. It sits in
  the pinned row when any of its rooms is pinned.
- The pinned row above the list keeps the order the user drags it into,
  whatever is unread (`_PinnedRow` in `lib/pages/chat_list/chat_list_body.dart`,
  ordering in `lib/pages/chat_list/pinned_order.dart`). The order is the
  `order` of each room's `m.favourite` tag, a number from 0 to 1, so it
  reaches the user's other devices and clients that read it. A drop gives
  the moved chat the midpoint of its new neighbours and numbers every pin
  evenly only when no room is left between them. A contact takes the lowest
  order of its pinned rooms, and a drop writes the same order to each of
  them. Pins without an order (from a client that sets none) follow the
  ordered ones in the SDK's room order, newest first, until moved. A
  count on the row's right edge tells how many unread pins lie past it, and
  a tap scrolls the next one into view.
- Avatar full size, with a round link badge in the corner whose ring is
  split between the contact's network colours (`MergedBadge`). A chat on one
  network shows that network's square badge instead. "Network badges in the
  chat list" in style settings (`AppSettings.chatListNetworkBadges`, on by
  default) hides both, in the main chat list and its pinned row only.
- Search matches the contact name and each member room's name, ignoring
  case and `#` (`nameContains`), so "runnerkid777" finds a chat named
  "runnerkid#777"; a chat that is not merged matches by its own name.
- A long press on a row selects chats, as in Google Messages
  (`lib/pages/chat_list/chat_list_selection.dart`), with Android's long press
  haptic. A tap on the avatar opens the chat. A firm press on a row, avatar
  or pinned chat peeks instead (`lib/pages/chat_list/chat_peek.dart`), with a
  heavy haptic:
  the list blurs and the chat's recent messages show in a card, read-only
  and without moving the read marker, over the chat's menu, the
  right-click menu's entries with icons. A tap on the card opens the chat,
  as does dragging it down by its handle or anywhere on it: it stretches
  with resistance, and let go past 35% of the way or flung, it fills the
  window and the chat opens under it without a transition
  (`lib/utils/handoff_page.dart`); short of that it springs back. The
  finger that opened the peek can slide onto an entry and lift to pick it. A right-click
  opens the menu itself. While chats are selected, a long press anywhere on
  a row picks it and a firm press is not told apart from it.
  A touch is armed for a firm press when its pressure reaches 170/255 of the
  screen's
  range within 400 ms of going down (read from
  Flutter's pointer events; the threshold and the Pixel 10 Pro measurements
  behind it are on `FirmPress.pressureThreshold`), or by Android's deep press
  (API 29 and later), which `android/.../FirmPressBridge.kt` reports over the
  `chat.fluffy.fluffychat/firm_press` channel; either one counts.
  `lib/utils/firm_press.dart` matches the deep press to the finger that is
  down. The finger may drift while the pressure builds: past the touch slop
  (8 dp on a Pixel) the list scrolls with it, and only once it is 36 dp from
  where it went down (`FirmPressGate.driftTolerance`) or off its row is the
  touch no longer a firm press. Once the touch is armed, the list, the row's
  swipe and a pin's drag hold still until the finger lifts or the press is
  let go, and a scroll this stopped stays stopped for that touch.
  Armed, it builds up progress towards the peek, faster the harder it
  is pressed: about 1.3 s just over 160/255, 0.45 s at 218/255 (the hardest
  press measured), rising with the square of the pressure between the two,
  so the measured firm press opens at about 0.79 s and a light firm one no
  sooner than about 1.3 s. Under 160/255 the progress drains (in 0.3 s from
  full), and pressing harder again rises on from what is left. Where the
  screen reports no usable pressure, a deep press opens 900 ms after the
  finger went down. A long press that falls due while the touch is armed
  waits: if the press is kept up the peek opens and the chat stays
  unselected and unopened (the row's tap and long press are dropped until
  the finger lifts); if its progress drains, or it is moved 36 dp away or
  off the row, lifted or joined by another finger first, the touch becomes
  that long press, from which the finger can drag. A long press of a touch that is
  not armed fires at the usual 500 ms and ignores a later firm press. On
  touch, rows and pins draw none of Material's ink; their only press effect
  is a hard-edged circle in the primary colour at 16%, clipped to the row or
  pin (`lib/widgets/firm_press_circle.dart`). It shows at 18 dp under the
  finger as it goes down. A tap spreads it to the far corner and fades it
  in about 300 ms. While the touch is armed it follows the progress,
  reaching the far corner as the peek opens and shrinking back while the
  progress drains, with a vibration whose strength follows it (Android);
  released, it shrinks back and fades in 150 ms. A scroll past 36 dp or an
  ordinary long press fades it at once, as does lifting after a shorter
  scroll. A mouse, a trackpad and the keyboard keep Material's ink.
  With animations off an armed touch only tints the row, and a tap flashes
  the tint. Until the
  screen has reported pressures that vary (an older Android, iOS, desktop),
  holding a long
  press on for another 600 ms peeks and puts the selection back. In the
  pinned row, a hold selects the chat,
  moving the finger after the hold lifts the chat to drag it and undoes the
  hold's selection; a mouse drags at once. The selection bar replaces the
  search header: close, count, then pin, mute, mark read or
  unread, and leave, each applied to every room of a selected contact. Its
  overflow menu holds the rest: for one contact Manage linked chats and
  Unmerge; for one chat Merge with..., Go to space, tags and Block (invites);
  for several, "Merge these chats" when they qualify. Add to space and low
  priority apply to any selection of joined chats.
- Entry points to merge: select a direct chat -> More -> "Merge with...",
  which opens a picker of direct chats where several can be ticked at once;
  select several chats -> More -> "Merge these chats"; and the suggestion
  banner.
- Which chats are suggested, and which selected chats may merge, is
  decided in one place
  (`lib/utils/merged_contacts/merge_rules.dart`): a one-to-one conversation
  takes one-to-one chats sharing any phone number or email address (from
  the user ID, the bridge's `com.beeper.bridge.identifiers` profile field or
  the chat's name), a group takes group chats with the same name, never both kinds, and either way only on a
  network the conversation does not span yet. `mergeCandidateTest` tells
  which chats qualify for one conversation; `canMergeTogether` checks a set
  of selected chats, treating a selected contact as its rooms and merging
  into the first selected contact.
- "Add network", the dashed "+" at the end of the app bar's network menu,
  opens the add-a-chat sheet (`lib/widgets/merged_contacts/add_chat_sheet.dart`,
  a dialog in a wide window). It always opens: a search field on top, not
  focused, and with an empty query the suggestions of
  `ChatJoinRules.suggestions`, or "No suggestions": first the chats
  `mergeCandidateTest` names, each saying why ("Google Messages, same
  number"), then, for a group, other networks' groups that share people
  with it (see "People in both groups" below), most people shared first,
  then most recently active, with no line under their name. Every row's
  avatar (`JoinAvatar`, also the question's below) is the chat list's: a
  group without a picture shows its members (`GroupAvatar`, for a merged
  contact its `sendViaRoom`). Its networks (`NetworkBadges`) are always in
  the avatar's bottom right corner, even with the chat list's network
  badges turned off. A
  query lists under "All chats" every joined chat of the same kind (one-to-one
  or group) whose name, merged contact name, other person's user ID, phone
  number (however it is typed) or email matches. Never listed: the
  conversation's own rooms, spaces, invites, chats in no network's space,
  the user's own chat, and chats with a bridge bot or with nobody but the
  bot (management rooms). The "+" and "Merge these chats" are the ways a
  group chat joins a contact; suggestions and the picker list one-to-one
  chats only.
- The rules for joining live in `ChatJoinRules`
  (`lib/utils/merged_contacts/join_rules.dart`), which the sheet and the
  write both use. One room per network stays the rule: a chat on a network
  the conversation has is greyed, "Nick already has an iMessage chat". A
  chat of another merged contact is listed once, under that contact's name,
  and brings all of that contact's rooms; it is greyed when any of them is
  on a network the conversation has, or when the contact has two rooms on
  one network that are not groups with the same people, "Has two Xbox
  chats". Groups on one bridge with the same people (`haveSamePeople`, the
  rule of "Same-people groups") count as that network's one room, so an
  automatic same-people contact joins whole and its rooms stay one
  conversation together. Such a greyed
  contact can still be tapped: it asks to unmerge it (the same question and
  `unmerge(contactId)` as everywhere, see below) and, once
  unmerged, the search lists its chats one by one, those the query matches,
  each joining or greyed by the rule above. Cancel leaves it merged. A single
  chat that is greyed does nothing when tapped. `joinChat` checks the plan
  again just before the store writes and merges nothing ("These chats have
  changed") when its rooms differ or a network was taken meanwhile.
- Every unmerge (the chat list's menu, the contact's sheet, a greyed contact
  in "Add a chat") asks the same question, `unmergeQuestion`
  (`lib/widgets/merged_contacts/unmerge_question.dart`): "Unmerge Jordan?",
  under the name the list shows (the name the user gave it, else its chat's),
  and which chats will show separately again, by their names: "A and B",
  "A, B and C", or with more "A, B and 3 more", then "will show as separate
  chats again. No messages are lost." Chats that share a name say their
  network too, "Nick Andrist (iMessage) and Nick Andrist (Google Messages)".
  Removing the second-last chat asks under the same title.
- A pair is unlikely when no phone number or email is shared (across every
  room of both sides, and the contact's stored identifier) and no name
  matches by the suggester's `normalizeName`. A name made only of a number,
  an address, punctuation or what an unnamed chat shows never matches.
  Groups go by name alone. An unlikely pair, a pair in
  `dismissed_suggestions`, and a chat that brings another contact along are
  asked about first: "Same person?" with both avatars (`JoinAvatar`, as in
  the sheet), names and networks, the reasons that hold ("Their names are
  different", "No name to compare", "No phone number or email in common"
  when both sides have some, "No phone number or email to compare" when a
  side has none, "You said they are not the same person"), every chat that
  comes along, and Cancel / Same person. "Same group?" is shorter: both
  avatars, both names with their networks, "Their messages will show
  together. You can separate them later." and Cancel / Same group, with no
  reasons, people or chats listed. Nothing is focused, so Enter does not
  confirm, and the confirming button ignores presses for 400 ms after the
  dialog opens, so the second press of a double press on Add confirms
  nothing. A likely pair joins at once. A join stores no `identifier`, and
  drops the dismissed pairs among the contact's rooms in the same write;
  `MergedContactsData.reconcile` keeps them dropped against an older copy.
- People in both groups (`lib/utils/merged_contacts/group_people.dart`):
  `PeopleIndex` decides who is the same person across networks: the same
  user ID, the other people of one-to-one chats merged into one contact,
  users who share a phone number or email (`identifiersOfUser`), and
  failing those one leftover on each side with the same normalized name,
  unique on both. `compare` gives a `GroupPeople` (`JoinPlan.people`):
  `both`, the people in both groups by display name, and `knownThere`, how
  many of the current group are in both or have a one-to-one chat on the
  other group's network. It decides suggestions only; nothing shows it. A group is suggested by people (`suggests`) when it
  shares two or more, or one or more when that is everyone of the current
  group known on its network: one shared friend is common to many groups,
  so one counts only when no one else could have been checked. Members
  not all in memory give no comparison.
- Joining keeps the network the next message goes out on for a contact in
  `preferred` mode and for a single chat (its room becomes `send_via`). In
  `last_received` mode the next message follows the newest incoming
  message, which may now be in the joined room.

### Online status

The header of a one-to-one chat shows the other person's presence as a dot
on the avatar and a line under the title ("Online", "Away", "Playing Halo").
`OnlineStatus` (`lib/utils/online_status.dart`) decides where it comes from.
Only the networks in `OnlineStatus.supportedNetworks` count, the bridges
whose ghosts' presence can be trusted: Xbox alone, whose bridge also sends
the game being played as the status message.

- A contact with an `online_status` choice has that room as the only
  source, and one set to `hidden` has none.
- Any other contact is automatic: of its rooms on supported networks, the
  one providing a status. Online goes before away, and of two alike the
  network being viewed, then the contact's order.
- A status from another network than the one viewed names it ("Online on
  Xbox"). A 1:1 header and the member menu, which have little room, shorten
  the game rather than the network ("Playing Halo Inf... on Xbox").
- A linked chat shown on its own keeps its network line and shows just the
  dot. Offline or unknown, the header shows neither.

Groups follow the same rule for each member who is a person
(`GroupOnlineStatusBuilder`): a member who is in a one-to-one contact, by a
direct chat with exactly that user (`ContactOfUser`), has the contact's
status, and anyone else that of their own ghost. A group's header starts
with how many people are online, each counted once ("2 online · You, ..."),
and that of linked groups shows only the count. The details and the member
list show a dot and the status line on each member who is online or away,
and so does the sender's avatar beside a group's messages, with the line as
a tooltip under a mouse. The chat's header and messages share one watch,
`GroupOnlineStatusScope`, and a change rebuilds only what shows that person.
Groups with more than `GroupAvatar.maxLoadedMembers` members show none, and
only members with a source are ever asked about.

"Online status" in the manage sheet sets the choice, as does the member
menu of a group, whose row says what the status is now ("Offline" for
neither online nor away, and just "Online status" while hidden). Both are
there only for a one-to-one contact with a supported network. Nothing of it
is in the chat list, nor on typing indicators, read receipts, replies and
reactions.

"Online status" in the privacy settings (`AppSettings.onlineStatus`, per
device) turns all of it off: `OnlineStatus.isEnabled` keeps every presence
from being asked for, followed or shown, and the user's own presence
offline on this device (`SeamClient.syncPresence`). The choices are kept.

### New chat

New chat and Create group open one compose screen
(`lib/pages/new_private_chat/`, route `/rooms/newprivatechat`), built like
iMessage's: a "To:" field of people as chips, the conversation with exactly
those people beneath it, and a composer at the bottom. Typing in the To
field searches three sources merged into one
row per person (`mergeNewChatPeople` in
`lib/utils/new_chat/new_chat_people.dart`), followed by the server's user
directory:

1. The user's chats whose name, or other person's Matrix ID, contains the
   typed text (`searchExistingChats`), a merged contact as one row, found
   by its own name or any of its chats'. Names ignore case and `#`, as
   below.
2. The people each bridge knows, through its provisioning API
   (`lib/utils/bridge_provisioning.dart`): its contact list (`contacts`),
   read when the screen opens and kept for ten minutes
   (`BridgeDirectory.lifetime`), and on Xbox what its `search_users`
   finds for the typed text. The homeserver's front end proxies
   `{homeserver}/_matrix/client/unstable/net.graysons.bridge/{name}/v3/...`
   to the bridge's `/_matrix/provision/v3/...`; the bridges tried are the
   `provisionedBridgeNames` list, and one whose `whoami` fails is skipped.
   A bridge that answers `contacts` with `M_UNRECOGNIZED` (iMessage) has
   no list. Requests carry the user's access token and `user_id`.
3. On Android and iPhone, the phone's address book (`flutter_contacts`),
   once the user allows it from a row in the list. Saying no is remembered
   (`phoneContactsDeclined`) and the row is not shown again. iOS 18 and
   later can share only the contacts the user picks; that counts as
   allowed, and only those are read. iOS asks once, so the row is not
   shown while the system has refused (`PhoneContacts.shouldOffer`): after
   a refusal at its prompt, or with access off in Settings. The address
   book is read afresh each time New Chat or Add people opens
   (`PhoneContacts.load`), so a contact added while Seam runs is listed
   the next time either opens.

Contact list and address book entries are matched here
(`matchesPersonQuery`): the name, an email, or a contact's handle (an
identifier other than `tel:` or `mailto:`, such as Xbox's
`xbox-gamertag:runnerkid#777`) contains the typed text, or, for three or
more digits, a number contains them. Names and handles ignore case and
`#` (`nameContains`), so a classic Xbox gamertag ("runnerkid777") finds
the modern one ("runnerkid#777"). The chat list's search matches chat
and contact names the same way.

A bridge contact's name counts only when it names someone
(`personName`): an empty or blank name, or one that is only a label in
brackets such as the " (LinkedIn)" the LinkedIn bridge makes of a
profile without a first or last name, is missing. The row then takes
what the user's chats call the contact's ghost (`nameInChats`: the
direct chat's name, else the ghost's display name in any room), else
its number or email; a contact nothing names is left out rather than
listed as a bare label.

The bridges' search (`NewChatSources.search`) asks only the bridges in
`BridgeDirectory.searchNetworks`, Xbox for now, whatever `search` their
`GET /v3/capabilities` declares, since a bridge may under-declare.
mautrix-go stores what `search_users` returns on each person's ghost,
and the LinkedIn bridge returns " (LinkedIn)" for profiles LinkedIn
gives no name, so searching it renamed ghosts the user already had; a
network joins the list only once its search is known to give real
names. The search starts once the text is three or more characters and
typing pauses for 500 ms. Each bridge answers on its own
within eight seconds (`BridgeDirectory.searchTimeout`), and one that
fails or times out finds no one without holding up the rest. A new query
aborts the searches for the one before, and an answer that comes in
anyway is dropped, so it never replaces a newer one. A bridge that
answers `M_UNRECOGNIZED` cannot search and is not asked again until the
bridges are read anew, once the ten minutes have passed. The people a
bridge found for the text are listed as they are; those it found for an earlier text stay
while they still match it. A person the bridge both lists and found (the
same `id`) is one entry, the record with more fields
(`BridgeUser.fullerWith`), since the contact list may leave out an
avatar the search has.

A merged contact is one row. Chats are never joined to each other:
chats with the same number on different networks are linked only by the
user, in the chat list, so each stays a row of its own. A bridge contact
joins the chat that is the same account on its network: the chat with
its own ghost (the same Matrix ID), else a chat on that bridge's network
with the same number or email, since a network may know one person by
more than one ID (Google Messages can give a person's contact list
entry and the chat with them different participants). An
address book entry joins the one row with its number or email, and is a
row of its own when several rows have it. Every person row shows the
person's number, else their email, under the name, a chat's included.
Each row ends with the logos of the networks that reach the person. A typed phone number nobody has gets a row of its own
(Add people also gives a typed email one).

While nobody is in the To field, the first three rows with a phone number
(`NewPrivateChatController.lookupRows`) are asked about on every network
that takes numbers once the results are made, that is once the text is
three or more characters and typing pauses for 500 ms; a number changed
before then is never asked about. A row only the address book knows is
left for the pick, so its number goes to the bridges only for a person
picked. A bridge that lists the person answers without being asked, and
one whose one-to-one chat with them the user left is not asked
(`LeftPortals`), since on some networks the question alone makes the
bridge drop that chat; it counts as one that failed to answer until Try
again. The answers are kept for ten minutes (`BridgeDirectory.resolve`, failures
excepted), so going back a character, reopening New Chat or picking the
person asks nothing again; a request already sent is not aborted, as the
bridge looks the number up whether or not its answer is read. The end of
the row then shows (`RowNetworks` in `lib/utils/new_chat/compose.dart`)
a network pill for anyone one or more networks reach, a chat or merged
contact as well as a contact or a typed number, in the same place on
every row so the logos line up: the logo of the network a tap starts on
and a chevron, with no name (`NewChatNetworkPill`, drawn like the chat's
network button). With nothing else to offer, one network reaching them
and none that failed to answer, the chevron is drawn disabled and the
pill does not open. While networks are still being asked, a spinner
takes the logo's place and the pill does not open yet. When none reaches the
person there is no pill, and the second line says "Not on your
networks", or "Couldn't check" with a Try again button when a network
failed to answer. Group chats keep the logos of their networks. The
pill's menu lists the networks that reach the person, most recent
activity with them first, then the others in the switcher's order, each
as its logo and name with the one a tap starts on checked; then, faded,
"Not on <network>" for each network that does not reach them, and
"Couldn't check" for each that failed to answer, which a tap asks again.
A tap on the row starts the conversation on the pill's network; a
network picked in the menu starts it on that network, and for a merged
contact makes it the contact's default, as the header's switcher does.
A network picked in the menu or the switcher is chosen on purpose for the
network warning (see "Send warnings"); the one a tap starts on is not.

While a name is typed, the suggestions cover the conversation. A tap on
a row, or Enter (the top row for the typed text, a typed number or email
included, else a typed Matrix ID), puts the person in the To field as a
chip and clears the search; the chip's remove button, a second tap on the
row, or backspace in the empty field takes them out. A group chat in the
results opens when nobody is in the To field yet, and is not listed once
someone is. Before anyone is picked, the area shows the phone contacts
offer, the invite link, the QR code and, for an account with no bridges,
the Matrix-only "Create group" page (`/rooms/newgroup`); Create group from
the account menu (`?group=1`) goes straight there on such an account.

#### Networks: the switcher in the header

Each person put in the To field is asked about on every network
(`PersonReach` in `lib/utils/new_chat/compose.dart`): a bridge that lists
them answers by itself, one with nothing it can look them up by does not
reach them, and the rest get `resolve_identifier` with the number, else
the email, else the ghost of their chat on that network. A number or
email goes only to a bridge that takes one (`BridgeLookups`): what
`resolve_identifier` in its `GET /v3/capabilities` declares
(`lookup_phone` or `any_phone`, `lookup_email`), else, for a bridge that
declares no lookups, the networks
known to take numbers (iMessage, Google Messages, Signal, WhatsApp,
Telegram) and email (iMessage). LinkedIn declares none and gets neither;
asked about a number, it answers 500 "Internal error resolving
identifier". Numbers from the address book are sent only to these
bridges, and only for the people picked. A network whose
`resolve_identifier` fails (an HTTP error other than `M_NOT_FOUND`, such
as iMessage's 500 when Apple refuses lookups, or a timeout) is never
treated as "not found": a line under the To field shows the network's
logo, "Couldn't check <name> on <network>:" with the bridge's message and
a retry button, one line per person and network, hidden while a name is
typed into the To field. An error that says the identifier itself is
invalid or unsupported (`bridgeRejectsIdentifier`) counts as "not found".
With no network reaching the first person the conversation says
"Couldn't check this person" and send stays off. When every network
answered and none reaches them, it says "None of your networks can reach
this person".

The first person's networks (`composeNetworksOf`) are each network with a
chat with them (every room of a merged contact, or the direct chat a
bridge names for them) or a bridge that reaches them, iMessage first, then
Google Messages, then the rest. With two or more, the header's top right
shows them as a row of network buttons (`NetworkSwitcherChips` in
`lib/pages/chat/network_switcher_chips.dart`). The selected network
starts as the one the user last talked with them on
(`defaultComposeNetwork`): the network of the chat tapped when it is a
chat on one network, else the one whose chat with them had the latest
activity in either direction (for a merged contact too, whatever its
default), else the first; picking another moves the conversation,
the composer's hint and the send button's network colour to it, and for a
merged contact makes it the contact's default as in the chat. With one
network there is no switcher and no line under the To field; the
composer's hint names the network. Send asks about the network only when
the person last wrote on another one (see "Send warnings").

#### One person

The conversation shows the direct chat the user already has with them on
the selected network: the chat `existingDirectChatOf` finds (the chat the
search found for them, else a direct room a bridge named for them, one
with their Matrix ID or ghost, or one whose number is theirs), the room of
a merged contact on that network, or the direct chat the bridge named.
Otherwise it is empty ("Your first message starts the chat"). History is
drawn read-only with the chat's bubbles, runs of system events folded
and date separators placed as in the chat (`ComposeConversation`,
`lib/widgets/read_only_conversation.dart`). Both lists build each event
with the chat's `TimelineEntry` (`lib/pages/chat/events/timeline_entry.dart`),
the chat passing its controller's actions and the read-only lists none,
so nothing in them selects, replies or marks the chat read. A tap unfolds
a run there; in the peek a tap opens the chat instead.

Sending the first message with a chat sends it there and opens the
person's conversation (the merged contact, for one). Without one, it goes
out on the selected network: the direct chat the bridge reports, else
`create_dm` with what that network was asked about. For a person the
bridge lists, that is their ghost's Matrix ID, or on Xbox their own `id`
(the xuid), which Xbox's `resolve_identifier` takes
(`BridgeLookups.userIdNetworks`). The screen waits for the room, sends
the message, and adds the room to the merged contact with the same
number when there is one (opening that contact), else opens the room. A Matrix user from the
directory gets a Matrix direct chat instead.

The search, the sources and starting a chat live in
`lib/utils/new_chat/new_chat_search.dart` (`searchExistingChats`,
`NewChatSources`, `startBridgeChat`, `addNewChatToMergedContact`), so Add
people uses the same code.

#### Two or more people: a group

- A second chip makes a group on the selected network, and the title reads
  "New group chat". A network that creates groups has a `group_creation`
  type in its `GET /v3/capabilities` (the type `group` when there is one,
  else the first); on one that has none, the second person is not added
  and a snackbar says the network can't start groups. In the switcher, a
  network that creates no groups, or that someone in the To field is not
  on, is faded and does not pick; its tooltip, and a snackbar on a tap,
  says who is not on it ("Harrison Young: Not on Google Messages"), with a
  retry where the network failed to answer. Picking another network makes
  the group there. Going back to one chip makes it a direct chat again.
- After that, a person the network cannot reach is greyed out with "Not on
  iMessage" (or the network's name): someone with no phone number, email
  or ghost on that network, a Matrix user, or someone `resolve_identifier`
  answered `M_NOT_FOUND` for when picked. People are asked about one at a
  time, on the pick, never for the whole list. When that ask fails, a
  dialog names the person, the network and the bridge's reason, with Try
  again and Cancel; the person is not added until it answers.
- The conversation shows the most recent group on that network whose
  people are exactly them (`existingGroupOf`): a portal of that bridge,
  not a direct chat, whose joined or invited members besides the user and
  the bridge bot are the people's ghosts. Sending goes there. A room whose
  summary counts more members than are loaded does not match.
- Otherwise the conversation is empty ("Your first message creates the
  group") and, when the group type allows a name (`name.allowed`), the
  title "New group chat" carries a pencil and opens a "Group name
  (optional)" dialog; the title then shows the name. Under
  `name.required` the dialog is "Group name", its Save stays off while the
  field is empty, and send stays off until there is a name. Google
  Messages allows a name, but only RCS groups keep it, which the dialog
  says. A type with no name keeps the plain title. Sending calls `POST /v3/create_group/{type}?login_id=...` with
  `{"participants": [...], "name": {"name": ...}}` (each participant is the
  `id` `resolve_identifier` returned, or the bridge contact's `id`), waits
  for the room (`awaitBridgedRoom`), sends the message and opens the room.
  The iMessage bridge tells Apple nothing until that first message. People
  the bridge reports in `failed_participants` are named in a snackbar. A
  group is not added to any merged contact.

The picking rules (`GroupDraft`), the bridge and room calls
(`NewChatDelivery`) and the add flow (`toggleGroupMember`) are in
`lib/utils/new_chat/new_group.dart`; the To field, group title and name dialog, history and
composer are in `lib/pages/new_private_chat/compose_widgets.dart`. Add
people's group chips are in
`lib/pages/new_private_chat/new_group_widgets.dart`.

#### Add people to a bridged group

A bridged group's details (beside the member count) and its member list
offer "Add people" instead of "Invite" (`addMembersEntryOf` in
`lib/utils/new_chat/add_people.dart`). It shows only when the user's power
level allows invites (`room.canInvite`) and the room's
`com.beeper.room_features` list `invite` in `member_actions` above 0; a
bridged room that lists no member actions (the iMessage bridge's DM rooms)
offers neither entry. A plain Matrix room keeps "Invite" and the user
directory page.

The page (`lib/pages/add_people/`, route `/rooms/:roomid/add-people`)
picks people the way a new group does, on the group's own bridge: the one
whose `bridge_bot` in `whoami` is the room's `m.bridge` `bridgebot`, else
the one whose login space holds the room (`bridgeOfRoom`). Its icon leads
the chips. Search covers the user's chats, bridge and phone contacts, and a
typed phone number or email; Enter adds a typed one. A person is resolved
on the pick, as in a new group, and greyed out with "Not on iMessage" when
the bridge does not know them. Members of the group (joined or invited)
are greyed out with "Already in this group", by their ghost ID; someone
known only by a number is found to be a member when the bridge answers
with a member's ghost.

"Add N people" invites each person's ghost (`mxid` from
`resolve_identifier` or the contact list) with a normal Matrix invite.
When everyone went through, the chat opens with "N people added";
otherwise a "Not added" dialog lists each person who failed with the
reason, the ones added leave the chips, and the page stays. A refusal the
bridge makes after the invite (a carrier group on the iMessage bridge) is
a notice in the chat, not seen by the page.

### What a bridged chat offers

A chat offers only the actions its bridge says the network supports, from
the room's `com.beeper.room_features` event (`RoomFeatures` in
`lib/utils/room_features.dart`, after mautrix-go's `RoomFeatures` struct);
one it does not support is left out, never shown disabled. A room without
the event (a plain Matrix room, or a bridge that publishes none, such as
the legacy Discord bridge) offers everything. In a room with the event, an
action shows at level 1 (partial) or 2 (full); a member the event leaves
out is mautrix-go's zero value, 0, and hides it, while a missing `max_*`
member means no limit. The features are read on every build and each time
a menu opens, so a new declaration shows in the open chat, and the time
limits count from the message's `origin_server_ts` when the menu opens. An
action on a message follows that message's own room, which in a merged
contact need not be the composer's; the add button's actions (the
attachment panel on phones, its menu on desktop and in wide windows) and
the formatting keys follow the composer's room.

| Action | Where | Member |
|---|---|---|
| Reply | message menu, selection bar, swipe, media viewer | `reply` |
| Reply in thread | message menu, selection app bar | `thread` |
| Edit | message menu, selection app bar, Up in an empty composer | `edit`, `edit_max_age`, `edit_max_count` |
| Undo send (the user's message), Remove (a moderator, someone else's) | message menu, selection app bar | `delete`, `delete_max_age` |
| Delete (for the user alone) | message menu, selection app bar | `delete_for_me` where `delete` is not offered |
| Reactions | menu pill, reaction row under a selected message, double tap | `reaction`; `allowed_reactions` (only those emoji, no any-emoji button); `custom_emoji_reactions` (the Stickers tab) |
| Location (phones only), Poll | add button's panel or menu | `location_message`, `poll` |
| Ctrl/Cmd+B, Ctrl/Cmd+I | composer | `formatting` `bold`, `italic` |

Delete redacts, as Undo send does: a redaction is all a bridge is sent,
and it does with one what its network does, which on Google Messages is to
remove the message from the user's phone while the other person keeps
theirs. So a room that deletes for everyone offers Undo send alone, even if
it also declares `delete_for_me`, and a plain Matrix room offers Undo send
(or Remove) and no Delete.

Seam-wide actions stay in every bridged chat, whatever the event says:
Pin (a message or a chat) and Mark as unread sync across the user's Seam
devices through the homeserver and are not network actions. Archive and
Delete conversation in the chat list are Seam's own account data markers
(`lib/utils/chat_visibility.dart`), which no bridge sees, so the event's
`archive` and `delete_chat` do not apply to them either. `mark_as_unread`,
`read_receipts`, `typing_notifications`, `max_text_length` and
`reaction_count` are read, and nothing in the app acts on them.

### Sharing and forwarding

Messages forwarded from a chat and an image forwarded from the image viewer
open the compose screen (`/rooms/newprivatechat`) with a `SharedDraft`
(`lib/utils/share_items.dart`) as the route's `extra`. Something another app
shares into Seam opens the share sheet instead: the same New chat, shown as a
sheet (`ShareSheetPage`, `NewPrivateChat` with `asSheet`). Which platforms
have it, how, and what is still missing on each is in
`docs/platform-parity.md`.

On both:

- The share is staged in the composer, never sent on arrival: files as
  attachment tiles (`ComposerAttachmentStrip`, as in the chat), forwarded
  messages as a "N messages" row with a remove button, and shared text or
  a link in the text field.
- The To field starts empty unless the system's share sheet picked a
  conversation (below). Until a name is typed, the eight most recent chats
  are offered (a merged contact once): a list on the compose screen, a row
  of avatars in the share sheet. A tap makes one the recipient. Typing
  searches as New Chat does. A group chat picked from the recent chats or
  the search is the recipient on its own; nobody else can join it.
- With a recipient, the conversation and the header's network switcher
  show as for New Chat; the network picked is where the share goes.
- Send works as New Chat's (an existing chat, a new direct chat on the
  picked network, or a new group), then sends the files through
  `sendAttachments`, the forwarded messages and the text, in that order
  (`NewChatDelivery.sendShare`). A failure is a snackbar and the screen
  stays.
- A long press on send offers iMessage's effects as in the chat when the
  message goes out on iMessage (the chat's network, else the new group's
  or the new direct chat's) and no forwarded messages are staged. Staged
  photos and videos are previewed with the text and go out with the
  effect too.

The share sheet:

- It has one height, so a chat's history coming in does not resize it, and
  no drag handle. Picking a chat that is already there shows that chat's
  own page inside it (history, network switcher, its composer holding the
  share); text typed carries over between New chat's composer and the chat
  page as recipients change. A chat's own draft is left as it was: the
  shared text is never stored as one.
- Sending folds it away as soon as the share starts going out; large files
  go on uploading behind it (`SendKeepAlive`). "Sent to <name>" then shows
  for a moment, with View, which opens the chat, where the main window shows
  the sheet; on Android it is a toast (below). Closing it unsent sends
  nothing.
- **Android:** `ShareSheetActivity`, a see-through window on the shared
  engine, shows the sheet over the app that shared, rising from the bottom
  to 48 under the status bar. Its close button, a swipe down or the scrim
  close it and return to that app. Sending closes it too, at once, with a
  system toast saying where the share went and no View: nothing of Seam's
  may stay open over that app (`ShareSheetActivity` says why). A
  conversation picked in Android's
  Direct Share starts in the To field (Android share sheet, below). A
  matrix.to link shared from another app goes out as a link.
- **iOS:** the share extension saves what was shared in the app group and
  opens Seam, whose main window shows the sheet over the page it is on
  (`ShareSheetPage.presentInApp`), so the app that shared is not visible
  above it. A conversation picked among the system share sheet's
  suggestions starts in the To field (its native side is on `feat/apple`;
  status in `docs/platform-parity.md`).
- **Desktops:** `ShareSheetPage.present` shows the sheet as a dialog in the
  middle of the main window, 560 wide and 56 from the window's edges; its
  close button, Escape or the scrim close it.
- **Windows:** only the MSIX package is a share target
  (`scripts/make_msix.dart` declares it, `windows/runner/share_target.cpp`
  reads the share); the runner hands the share to the running app
  (`WindowsActivation`), which shows the dialog. The direct download build
  has no package identity, so Windows does not list it.
- **macOS:** as on iOS, a share extension saves what was shared in the app
  group and opens Seam, which shows the dialog; Open With takes the same
  path (`ShareSheetPage.receivesFromExtension`; native side on
  `feat/apple`).
- Where the main window receives the share (iOS, macOS, Windows), it goes through
  `ChatListController._processIncomingSharedMedia`: a matrix.to link is
  opened rather than sent, and a file that could not be read is reported in
  a snackbar.
- Should a share reach Android's main window while the sheet's window is
  closed, it opens the compose screen; sending, or leaving with back, then
  returns to the app that shared (`returnToSourceApp`), with "Sent to <name>
  on <network>" as a system toast after a send (`shareSentToast`, "Sent to
  <name>" off the bridges).

### Merged chat screen

- Route `/rooms/contact/:id` (with `?event=` and `?room=` for a jump).
  Opening a member room's own route redirects here, so notifications and
  links land in the merged view. Only the room's own page redirects, not
  its details or settings; `?single=1` and shared items keep a room on its
  own.
- App bar: the contact's avatar and name, with no subtitle. Tapping them,
  or "Chat details" in the menu, opens the chat details sheet (below).
  Before the menu, `ChatNetworkButton`
  (`lib/pages/chat/chat_app_bar_title.dart`) shows the network the next
  message goes out on: its logo and a chevron on one small tonal button. A
  tap opens the network menu (`showMergedNetworkMenu` in
  `merged_network_menu.dart`): each network with its logo, name and who it
  reaches there (the phone number, email address or name Chat details
  shows, or a group's number of people), the current one checked and the
  contact's default marked "Default", the checked one, when it is an
  iMessage direct chat, with a From item nested under it saying the
  user's address it sends from, which opens a submenu to switch it (see
  "Send from" under "Send warnings"); then "Add network", which opens the sheet to join another chat. Picking a network switches to it, keeps it
  as the contact's network, and counts as chosen on purpose for the
  network warning (see "Send warnings"). With exactly two networks a long
  press flips straight to the other one, with a selection tick
  (`docs/haptics.md`); otherwise a long press opens the menu. A chat that is not merged shows
  its own network the same way, and a member room opened on its own
  (`?single=1`) has a network menu under its title that switches to the
  contact's other rooms.
- Composer: the hint text is the name of the network the message goes out
  on (`chat_input_row.dart`), and the send button inside the composer takes
  that network's bubble colour.
- Bubbles: with "One color per network" on (`networkBubbleColors`, the
  default),
  the user's own bubbles are one flat colour, that of the network each
  message went out on (`NetworkColors.bubbleColorOf`, passed to `Message`
  as `networkColor`), so the network of every message shows at a glance.
  A photo, video, sticker or message of one big emoji (other than a
  reply) has no bubble, so no colour. The chat list's peek and the compose screen's history colour
  them the same way. With
  it off, a message from a different network than the one before it (the
  older message above it) carries the network's name under the bubble
  instead.
- Encryption badge reflects the target room, and warns when the target is
  unencrypted while another room in the contact is encrypted.
- Chat details: a sheet titled "Chat details", "Choose a network", lists
  one row per network (its icon, its name, and the person's phone number
  there when known, else the chat's name); a row opens that room's own
  details page, as there is no merged details page. Several rooms on one
  network (threads with the same people) are one row, "N threads
  combined", opening the room messages go to: `send_via` when it is one of
  them, else the most recently active. A last "Linked chats"
  row opens the manage sheet. The details page is pushed over the merged
  chat, so going back returns to the merged view with the send-via pick
  unchanged. A chat on one network opens its details directly.
- Media: "Media, links & files" in the chat menu opens the media browser
  over every room of the contact (`/rooms/contact/<id>/media`), each
  picture, video, link and file marked with its network's badge. Each
  room's details page has a media card and browser of its own room only.

### Settings

"Merged contacts" under Chat (`/rooms/settings/chat/merged_contacts`): list
of contacts (each opens the manage sheet), pending suggestions strong and
weak, a switch to turn suggestions off, and the phone number region.

"Ask before switching", under Chat > Sending, turns both send warnings on
and off (see "Send warnings").

The chat list shows the first suggestion as a banner under the filter
chips, with a link to the rest.

## Notifications

- Android: the conversation shortcut, the conversation channel and the
  notification ID use `contact_<id>` for a merged room
  (`notificationConversation` in `conversation.dart`), so one conversation
  bubble covers all rooms. A read room only clears the contact's
  notification once every room of the contact is read. Inline reply goes
  through SendRouter (reply in the room the notification came from).
- Windows, Linux, macOS and web notifications share the same key and the
  contact's name. A toast tap opens the room's route with the event, which
  redirects to the merged route; inline reply the same.
- Push payloads still name a room; the handler maps room -> contact. A
  notification is skipped while its room is on screen, which includes the
  merged screen of its contact (`isChatActive`).

## Android share sheet

- `AndroidShareTargets` (`lib/utils/android_share_targets.dart`) publishes
  the eight most recent chats as conversation shortcuts in the Direct Share
  category, a few seconds after a sync and only when the list changed. A
  merged contact is one shortcut, `contact_<id>`, named and pictured like
  its notification. Message notifications publish the same shortcut IDs.
- The shortcuts' share target is `ShareSheetActivity`. Picking a chat hands
  its shortcut ID to Dart with the sheet's `open` (`ShareSheet.target`), and
  the sheet starts with that conversation in the To field: a room ID, or
  `contact_<id>` for a merged contact, or the contact a room has since been
  merged into. Nothing is sent until the user presses send (Sharing and
  forwarding, above).
- Sharing to Seam itself, without a chat shortcut, opens the same sheet with
  the To field empty.

## Phases

1. **Store and list.** Store, merge/unmerge actions, one tile per contact,
   member rooms hidden. Opening the tile opens the `send_via` room with a
   room switcher in the app bar. No timeline work.
2. **Network picker and routing** on the single-room screen: picking a
   network switches which member room is shown and sent to (picking a
   network opens that room, and is kept as the contact's default).
3. **Merged timeline.** `MergedTimeline` (a `Timeline`), the safe-horizon
   history loader, per-event routing, read markers.
4. **Suggestions and notification grouping.**
5. **Fallback offer on failed sends.**

Each phase ships alone. Phase 1 and 2 give most of the daily value; phase 3
is the largest and carries the risk.

## Risks

- **History gaps** if the horizon rule is wrong: covered by unit tests on
  MergedTimeline with fake timelines (interleaved, one empty, one exhausted,
  equal timestamps).
- **Clock skew** between bridges reorders near-simultaneous messages.
  Accepted; ordering is by server timestamp.
- **Account data races** between two devices editing at once: last write
  wins per contact; a lost edit is a lost merge or rename, never lost
  messages.
- **ChatController size.** It is already large. Merging lives in
  `lib/utils/merged_contacts/` and `MergedTimeline`; the controller only
  picks the timeline, asks `SendRouter` for rooms and keeps the one-off
  network pick.
- **Upstream.** Client-only and additive, but it touches the chat list and
  controller, which upstream changes often. Keep it behind `MergedTimeline`,
  `SendRouter` and a few call sites to keep merges cheap.

## Tests

- Store: parse, drop stale rooms, one-contact-per-room, last-write-wins.
- MergedTimeline: ordering, horizon, insert/remove mapping, history request
  choice.
- SendRouter: every row of the table above.
- Suggester: phone normalisation, dismissed pairs.
- Widget: tile shows summed unread and newest preview.
- New chat: the provisioning API wrapper against a fake HTTP client
  (`test/utils/bridge_provisioning_test.dart`), the bridges' search
  (`test/utils/new_chat/bridge_directory_test.dart`), the merge of the
  three sources, gamertags and typed numbers
  (`test/utils/new_chat_people_test.dart`), the result rows
  (`test/widgets/new_chat_people_test.dart`), and searching an Xbox
  friends list end to end through a fake bridge proxy
  (`test/widgets/new_chat_bridge_search_test.dart`).
- Compose screen: chips and their fit at phone width, the network switcher
  (its default, swapping the history and hint, faded networks in a
  group, a network that fails to answer), the group title and the
  `create_group` call through a fake `NewChatDelivery`, effects on send,
  and sharing (recent chats, staging, the network switcher, returning to
  the sharing app) in `test/widgets/compose_chat_test.dart`; a Direct
  Share staged in a chat in `test/widgets/chat_share_staging_test.dart`.
- Send warnings: the decisions, the choices kept, finding the other
  person's newest message and the bridge's handles against a fake HTTP
  client in `test/utils/send_warning/send_warning_logic_test.dart`; both
  dialogs on the chat page, from fake state events and a fake bridge, in
  `test/widgets/send_warning_test.dart`; New chat's latest-activity
  default and its pill in `test/widgets/new_chat_network_pill_test.dart`;
  the sends that never ask in
  `test/utils/send_warning/background_sends_test.dart`; renders in
  `test/mockups/send_warning_test.dart`.

They live in `test/utils/merged_contacts/` (store, chat list collapse,
`MergedOrder`, `MergedTimeline`, `SendRouter`, phone numbers, identifiers,
suggester, suggestion service, notification conversations) and
`test/widgets/merged_contact_tile_test.dart`; the app bar's network button
and its menu in `test/widgets/chat_network_button_test.dart`. Rooms in
those tests come from a client that is never logged in (`fake_rooms.dart`),
so they run without a server or the encryption library.
