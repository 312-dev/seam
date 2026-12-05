# Send order

Messages a person sends close together reach the chat in the order they were sent, photos
included. Code: `lib/utils/send_queue.dart` (the rules), `lib/utils/ordered_send.dart` (sending,
cancelling and retrying through them), `lib/utils/send_attachments.dart` (files).

## Why

Matrix orders a room's events by when each `PUT /send` reaches the server. The SDK queues only
that last request (`Room.sendingQueue`); a file is uploaded before it joins it. So a text typed
while photos uploaded went out first and landed above them, for the bridge and the other person
too (Grayson, 2026-12-04: four photos shared to Parla, then texts, which arrived first).

## The rule

Each room has a `SendQueue`. A message takes its place in it when the user sends it:

- **Clusters.** A message joins the room's current cluster when that cluster still has an
  unfinished message (queued, preparing, uploading or sending) and its first message was sent no
  more than **2 minutes** ago (`SendQueue.clusterWindow`). Otherwise it starts a new cluster.
  Clusters do not wait for each other: a message sent after a cluster drained or failed, or more
  than 2 minutes after it began, goes on its own, never held behind a stuck upload.
- **In order within a cluster.** Each message goes once the one before it is accepted by the
  server, has failed, or was cancelled. Only the send waits: files are read, compressed and
  uploaded two at a time ahead of their turn (`sendAttachments`), and a file uploaded early holds
  its event until its turn (`SeamClient.uploadContent` calls `awaitSendTurn`; the SDK sends the
  event straight after the upload). A video's conversion still runs one at a time. A text waiting
  its turn shows **Queued** with the clock mark; a photo or video keeps its ring.
- **A failure for good** (the server refuses it, a file too big or of a kind the chat does not
  take, a file that cannot be read): that message stays failed in place and the rest of the
  cluster goes on.
- **A failure that may pass** (no connection, a timeout, the server rate limiting or failing with
  a 5xx): the SDK retries it until its send timeout (15 seconds, `AppSettings.sendTimelineEventTimeout`)
  while the rest of the cluster waits. If it still fails, the rest of the cluster fails with it,
  unsent, so that nothing sent after it goes ahead of it; each is then tried again in the order
  the user taps them (see Trying again).
  `isTemporarySendFailure` sorts errors; a send the SDK ended with no event ID and no error
  counts as temporary when it took the whole timeout (`outcomeOfUnsent`).
- **The 2 minute window** comes from the report: the four photos and the texts were sent over
  about 25 seconds and uploaded over 35. Two minutes covers a slow upload of a few photos, and
  bounds how long a stuck cluster can hold anything sent after it.

## The menu of an unsent message

The user's own message that the server has not accepted (it has no server event ID: queued,
sending or failed) has a short menu, with no reaction pill and nothing that needs the server's
event (no Reply, Reply in thread, Forward, Info or Select):

- Queued or sending: **Cancel sending** (where the queue runs it) and **Copy**.
- Failed: **Try again**, **Copy** and **Delete**, which discards it from this device and sends
  nothing.

The full menu returns once the server accepts it. The failed marker's sheet is unchanged.

## Cancel sending

**Cancel sending** works on the user's own message that the server has not accepted and that the
queue runs:

| Where it is | What Cancel does |
|---|---|
| Queued, behind an earlier message | Removed; never sent. A cancelled photo takes the caption its bubble showed with it. |
| Preparing (reading, compressing) | Dropped before it uploads. |
| Uploading, or uploaded and waiting its turn | The upload cannot be stopped; its event is never sent and the message is removed. |
| Its event sent | Cannot be stopped. Once it is accepted it is taken back as Undo send does (a redaction, which bridges pass on as their network allows); if it fails it is removed. |
| Failed | The failed-message sheet's Cancel message, as before. |

What the bridge did with a message (delivered to the network or not) is not known to the client:
Seam does not read bridges' `com.beeper.message_send_status` events, so Cancel is tied to the
server accepting the message.

## Trying again

Each failed message is tried again on its own (**Try again**, in its menu or its failed marker's
sheet). It takes a new place at the end of the room's send queue when it is tapped
(`retryInQueue`), so messages tried again reach the server in the order they were tapped, each
once the one before it is accepted: tapping the third, then the first, then the second sends them
in that order. The usual rules apply: retries tapped while an earlier one is still under way form
a cluster, and the 2 minute window keeps a stuck one from holding what is sent later. A failed
file whose cached copy is gone cannot be sent again: the SDK removes it and the next retry goes on.

At the tap a retried message leaves its place and shows as sending (Queued for a text while it
waits its turn) at the newest end of the timeline, below the messages already there, which is
where the server and the other person will have it (`showRetriedAtNewestEnd`). The SDK updates a
message in the place it already has, in the open timeline and in its stored order of unsent
messages, so the message is stored again as a new one, at the front, with the time of the retry
(which a merged contact's timeline sorts by), and moved to the front of the open room timeline. If
it fails again it stays failed there, also when the chat is opened again. Several retries line up
there in the order they were tapped.

## What does not go through the queue

Edits, slash commands, voice messages, stickers, forwards, replies from a notification or the car,
and a new group's first message send as before, straight to the SDK.

## Tests

`test/utils/send_order_test.dart` (the report's case and each rule above),
`test/utils/retry_moves_down_test.dart` (where a retried message shows),
`test/utils/send_queue_test.dart` (the queue's rules alone) and
`test/utils/seam_client_upload_test.dart` (the client holding an early upload for its turn). Renders:
`test/mockups/send_order_test.dart`.
