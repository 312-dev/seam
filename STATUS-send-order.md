# fix/send-order: status

Kept here, not in `STATUS.md`: main tracks a `STATUS.md` from feat/in-app-changelog.

Branch `fix/send-order` off `fork/main` e47e1f5c3, worktree `C:\src\fluffychat-sendorder`.
Target: the next build, not the release in progress.

## Report (2026-12-04 12:57)
Four photos shared from Google Photos into Parla, then texts typed in the chat. On the phone and the
server, the texts arrived ahead of most of the photos.

## Cause (phase 1, confirmed in code, timed in the system log)
- `sendAttachments` (`lib/utils/send_attachments.dart`) sends files one after another, but each file
  is read, prepared and uploaded *outside* the SDK's room `sendingQueue`. The SDK enqueues a file
  event only at the end of `Room.sendFileEvent`, after the upload.
- Composer text goes through `Room.sendEvent` at once (`ChatController.send`,
  `lib/pages/chat/chat.dart`), so it joins `sendingQueue` while the photos are still uploading and
  its `PUT /send` goes first. The server orders events by when each `PUT` lands, so the texts sit
  before photos 2..4 on the server, for the bridge and for Parla.
- Phone system log, 12-04: share sheet with 4 JPEGs 12:42:17.5; send tapped and `SendingService`
  (the `SendKeepAlive` hold, which stops when the last file is done) started 12:42:23.6; chat opened
  12:42:24.8; keyboard up 12:42:37.2 to 12:42:47.8 (the texts); `SendingService` stopped 12:42:58.8.
  So every text was sent while the photo uploads were still running.
- Not confirmed: the server's `origin_server_ts`/stream order and the bridge's delivery order. The
  app's own log lines from 12:42 rotated out of logcat's main buffer (it starts 12:56:54), and no
  Matrix token for Grayson's account is in sandbroker. Settles it: the room's `/messages` read with
  his token, or an `[send-order]` info log per txid (queued, upload done, PUT sent, event id).

## Proposal (phase 2, awaiting approval)
See the report relayed to Grayson. Mockups: `build/send_order/{dark,light}_{queue,menu}.png`, from
`test/mockups/send_order_test.dart`.

## Prototype in the tree (UI only, for the mockup)
- `lib/utils/send_queue.dart`: `SendQueue.isQueued` / `canCancel`; only a test marks anything queued.
- Status line "Queued" with the clock `StatusMark` (`message.dart`, `read_status_mark.dart`).
- Message menu for an unsent own message: Copy, Cancel sending (handler is a no-op).
- l10n: `queued`, `cancelSending`.

## Next (after approval)
Per-room ordered send queue, failure policy, real cancel, tests, docs.
