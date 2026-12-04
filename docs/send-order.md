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
  server, has failed, or was cancelled. A file is read and fitted to the room before its turn and
  uploaded in it. A message waiting its turn shows **Queued** with the clock mark; a photo or video
  keeps its ring.
- **A failure for good** (the server refuses it, a file too big or of a kind the chat does not
  take, a file that cannot be read): that message stays failed in place and the rest of the
  cluster goes on.
- **A failure that may pass** (no connection, a timeout, the server rate limiting or failing with
  a 5xx): the SDK retries it until its send timeout (15 seconds, `AppSettings.sendTimelineEventTimeout`)
  while the rest of the cluster waits. If it still fails, the rest of the cluster fails with it,
  unsent, so that nothing after it overtakes it once the connection is back.
  `isTemporarySendFailure` sorts errors; a send the SDK ended with no event ID and no error
  counts as temporary when it took the whole timeout (`outcomeOfUnsent`).
- **The 2 minute window** comes from the report: the four photos and the texts were sent over
  about 25 seconds and uploaded over 35. Two minutes covers a slow upload of a few photos, and
  bounds how long a stuck cluster can hold anything sent after it.

## Cancel sending

The message menu offers **Cancel sending** for the user's own message that the server has not
accepted and that the queue runs:

| Where it is | What Cancel does |
|---|---|
| Queued, behind an earlier message | Removed; never sent. A cancelled photo takes the caption its bubble showed with it. |
| Preparing (reading, compressing) | Dropped before it uploads. |
| Uploading, or its request sent | Cannot be stopped. Once it is accepted it is taken back as Undo send does (a redaction, which bridges pass on as their network allows); if it fails it is removed. |
| Failed | The failed-message sheet's Cancel message, as before. |

What the bridge did with a message (delivered to the network or not) is not known to the client:
Seam does not read bridges' `com.beeper.message_send_status` events, so Cancel is tied to the
server accepting the message.

## Retry as a clump

When messages of one cluster failed, the failed-message sheet and the message menu of any of them
offer **Retry all N** beside Try again. It sends them again as a new cluster in their original
order (`retryInOrder`). Try again on one message also goes through the queue. Which messages
failed together is kept in memory; after the app restarts each failed message is retried alone.
A failed file whose cached copy is gone cannot be sent again: the SDK removes it and the rest of
the clump goes on.

## What does not go through the queue

Edits, slash commands, voice messages, stickers, forwards, replies from a notification or the car,
and a new group's first message send as before, straight to the SDK.

## Tests

`test/utils/send_order_test.dart` (the report's case and each rule above) and
`test/utils/send_queue_test.dart` (the queue's rules alone). Renders:
`test/mockups/send_order_test.dart`.
