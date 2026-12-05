# Media browser: data layer

The media browser lists the images, videos, links, files, audio and
locations of a chat. For a linked chat it lists those of every channel as one
list. This page describes where the lists come from and what they cost. The
screens are built on the contract in
`lib/utils/media_browser/media_browser_source.dart` and are not described
here.

## The contract

`MediaBrowserSource` has two factories: `MediaBrowserSource.room(room)` for
one chat or one channel, and `MediaBrowserSource.conversation(contact)` for a
linked chat (`MergedContact`). Both give the same thing:

| Member | What it does |
|---|---|
| `items(kind)` | A `ValueListenable<List<MediaItem>>`, newest first. The list object is replaced on every change and never modified. |
| `loadMore(kind, pageSize: 60)` | Loads about a page of older items. Completes when the list grew or `hasMore` turned false. Throws when nothing could be loaded; calling again retries. Calls for a kind that is already loading share that run. |
| `hasMore(kind)` | Whether older items may exist. |
| `knownCount(kind)` | The exact count once `hasMore` is false, before that the count found so far (the real one is at least that), null before the first load. A badge shows `99+` from 100 up either way. |
| `search(query)` | Items of every kind whose file name, link title, address or caption contains every word. |
| `eventFor(item)` | The `Event` of an item, for the existing code that draws, opens, downloads or jumps to a message. |
| `dispose()` | Stops loading and frees the notifiers. |

Nothing is loaded until `loadMore` is called. `MediaKind` is also the name of
a type the Matrix SDK exports, so a file that uses this one imports the SDK
with `hide MediaKind`.

`FakeMediaBrowserSource` (same directory) pages over lists in memory for
widget tests and mockups. `FakeMediaBrowserSource.sample()` fills one with
generated items over three rooms.

## Where the items come from

A room's events are read in **streams**, newest first, and each stream is
read from two places in turn: the device, then the homeserver.

```
RoomMediaIndex, one per room

  stream "attachments"                       images
    1. SDK database             classify     videos
    2. /messages, contains_url  ---------->  audio
                                             files

  stream "text"                              links
    1. SDK database             ---------->  locations
    2. /messages, no url

  (an encrypted room has one stream, "all", that feeds every kind)

        |  shared through MediaIndexCache
        v
IndexedMediaBrowserSource
  one room: the index's lists as they are
  several:  the k-way merge of the rooms' lists, cut at the horizon
        |
        v
ValueListenable<List<MediaItem>> per kind
```

### The device first

The SDK stores every timeline event it received in the SQLite table
`box_events` (key `roomId|eventId`, value the event's JSON, decrypted where
the room is encrypted). `LocalMediaStore` queries that table directly:

- The key range `k >= 'roomId|' AND k < 'roomId}'` confines the query to the
  room's rows through the primary key index.
- `json_extract` picks the message type, timestamp and body inside SQLite, so
  rows that hold no media never leave the database. Text counts only when its
  body contains `://`.
- The query runs on sqflite's background isolate. Only the content of the
  matching rows is decoded on the UI isolate.
- Pages are cut by keyset (`origin_server_ts`, then event ID, of the last row
  of the page before), 200 rows a page.

This is why the first page appears without a request. It works because the
stored events of a room are one unbroken run from its newest event back: when
a sync leaves events out (`limited`), the SDK deletes the room's stored
timeline and starts over from the new events. `room.prev_batch` is the
server's token for the point just before that run.

### Then the homeserver

When the stored events run out, the index continues on the server from
`prev_batch` with `GET /rooms/{roomId}/messages?dir=b` and a filter
(`mediaEventFilter`):

| Stream | Filter | Events per request |
|---|---|---|
| attachments | `{"types":["m.room.message"],"contains_url":true}` | 100 |
| text | `{"types":["m.room.message"],"contains_url":false}` | 250 |
| all (encrypted room) | `{"types":["m.room.message","m.room.encrypted"]}` | 250 |

`contains_url` is part of the `RoomEventFilter` of the client-server
specification, and Synapse keeps the flag as a column of its events table, so
the server sends attachments and nothing else. A chat with 20,000 messages
and 300 photos costs three or four requests for the photos, not eighty.

The server cannot read encrypted events, so an encrypted room has one stream
of all messages. Each event is decrypted with the keys the device has and
then sorted into kinds; one that cannot be decrypted is skipped. Paging such
a room costs as much as scrolling its timeline back, with the difference that
nothing but the media is kept.

There is no server-side filter for "text with a link", so links are found by
reading the text stream and looking for `http(s)://` in each body
(`extractLinks`). A link's title and picture come from the
`com.beeper.linkpreviews` list bridges attach to a message. A link without
one has no title, and the row can ask for a preview the way the timeline
does (`lib/utils/link_preview.dart`).

When `prev_batch` is not known, or on a platform without the SQLite database
(web), the server is read from the newest event. Events that are also stored
then arrive twice and are listed once.

### What is kept

Per item: one `MediaItem`, and the content map of its event, which
`eventFor` turns back into an `Event` for the image viewer, the video player
and downloads. Messages that hold no media are dropped as soon as their page
was looked through. An edit lists nothing; the message it replaces stays
listed as it was sent.

## Linked chats: the merge

`MediaBrowserSource.conversation` holds one index per channel and merges
their lists per kind with `mergeNewestFirst`, a k-way merge that compares the
heads of the k lists: O(n * k) comparisons for n items, one allocation.
Channels of a linked chat number two to five, and for that few a comparison
of the heads beats a heap.

Each channel is read to a different depth. If the merged list showed
everything loaded, a channel read later would insert its items in the middle
and the grid would jump. So the merged list is cut at the **horizon**: among
the channels that still have more, the newest of their watermarks, where a
channel's watermark is the timestamp of the oldest event it has read. Every
channel has been read down to the horizon, so nothing can still arrive above
it. Items below it are held, not shown.

`loadMore` then works like the refill step of an external merge sort:

1. Channels nothing was read of are read first, all at once.
2. After that, the channel whose watermark is the horizon is read, because it
   is the one holding the list back.
3. Stop when the list grew by `pageSize`. After four reads, stop as soon as
   it grew at all, so a rare kind shows what it has.

A channel whose request fails is detached: it no longer holds the horizon
back, the other channels' media shows, and every later `loadMore` tries it
again. `loadMore` only throws when nothing at all could be loaded.

The list only grows at its end while paging. Two things insert above the end:
a new message, which goes to the front, and a detached channel that comes
back.

## Caching

`MediaIndexCache` (one per client) keeps a room's index after the screen that
used it is gone:

- An index in use is never dropped, and two sources of one room (a channel's
  detail screen and the linked chat's browser) share one index.
- Of the indexes nobody uses, the most recently used are kept: at most 12
  rooms, holding at most 6,000 items between them. A room that is larger
  than that on its own is not kept once released.
- While any index is held, the cache listens to `client.onTimelineEvent` and
  adds new media to, and removes deleted messages from, the index of that
  room. A kept index is therefore current when it is opened again.
- A `limited` sync means the server left events out that the index never
  saw. The room's index is forgotten and the next open reads it again.

Opening a browser again within those limits lists its items in the same
frame, with no query and no request. After an app restart the first page
comes from the SDK database.

Thumbnail bytes are not cached here. They go through `MxcImage`, which keeps
downloaded bytes in its own byte cache (100 MB or 3,000 images) and in the
SDK's file store.

## Thumbnails

A grid must never download or decode a full-size image. `MediaItemTile`
(`media_tile_picture.dart`) says how each item gets its picture:

| `tilePicture` | How to draw it | What is downloaded |
|---|---|---|
| `byAddress` | `MxcImage(uri: item.tileAddress, width: tile, height: tile, isThumbnail: true, fit: BoxFit.cover)` | The server's thumbnail at the tile's size times the device pixel ratio |
| `byEvent` | `MxcImage(event: source.eventFor(item), width: tile, height: tile, fit: BoxFit.cover)` | The sender's encrypted thumbnail, decrypted on the device. For an encrypted image without one, the image |
| `icon` | `MxcImage(uri: item.tileAddress, width: tile, height: tile, isThumbnail: false, fit: BoxFit.contain)` | A link's preview picture that is the site's icon (`thumbnailIsIcon`), as it is: a server cannot thumbnail an ICO, and an icon is small |
| `none` | An icon | Nothing |

`MxcImage` multiplies the box by `devicePixelRatio` for the request and
decodes at the size of the box, so the decoded bitmap of a tile is a few
hundred kilobytes whatever was downloaded. A video without a thumbnail is
`none`: its file is never fetched for a tile. A link card draws a site icon
at 40 dp in place of the link glyph, and falls back to the glyph when its
picture or icon cannot be shown (`MediaThumbnail.onError`); it never fetches
the file of a picture whose thumbnail failed.

## Search

`search` matches every word of the query, in any order and case, against the
file name, link title, address and caption of:

- the items loaded so far, in memory, and
- the stored events of the room, with one `LIKE` query per room over the
  body, the file name and the bridge's link previews.

Media that is neither loaded nor stored on the device (older history of a
room that was never scrolled back) is not searched.

## Cancellation

`dispose` sets a flag every loop checks between reads, removes the source's
listeners from its indexes and releases them to the cache. The SDK offers no
way to abort an HTTP request, so a request that is running finishes; what it
brings goes into the index, where the cache can still use it, and the
disposed source neither starts another read nor notifies anyone.

## Bounds

n is the number of items of a kind that are loaded, k the number of channels,
p the page size.

| Operation | Time | Memory |
|---|---|---|
| Local page | One indexed range scan of the room's rows in SQLite, off the UI isolate; O(p) decoding on it | p events, transient |
| Server page | One request; O(p) classification | p events, transient |
| Append a page to a room's list | O(n) copy (the list is replaced, not changed) | one list of n references |
| Merge for a linked chat | O(n * k) per change of a kind | one list of n references |
| Reopen from the cache | O(1) for a room, one merge for a linked chat | none |
| Kept per item | | one `MediaItem` and its event's content map |
| Kept per client | | idle: at most 12 indexes and 6,000 items in total. In use: what was paged in |

## Measured

`test/perf/media_browser_bench_test.dart`, on GRAYTHINKPAD (Windows host,
`flutter test`, JIT), 2,000 synthetic events in three channels stored in a
real SQLite file: 600 images, 100 videos, 100 files, 200 links, 1,000 plain
text messages. Medians of 15 runs.

| What | Result |
|---|---|
| First page of a linked chat (60 images wanted; 3 queries, 3 x 200 rows decoded and sorted into kinds, merged) | 10.8 ms wall time, database included |
| Every item of every kind (1,000 items, 9 queries) | 20.8 ms |
| Open again from the cache (600 images listed) | 0.08 ms |
| Sort 2,000 events into kinds, UI isolate | 16.2 ms: 8 microseconds an event, or 16 if the half that hold media account for all of it |
| Merge 600 images of 3 channels | 0.04 ms |
| Merge 20,001 images of 3 channels | 5.6 ms |
| Find the links in 2,000 bodies (124,678 characters) | 1.1 ms |
| Memory per item, with its event content | about 1.6 KiB (154 MiB of resident set for 100,000) |

The Dart VM has no counter for allocations that a test can read, so memory
is the growth of the process's resident set while 100,000 items and their
event content are held. That figure is rough, and it is an upper bound for
an item: the event content (decoded JSON maps) is most of it.

What follows from the numbers:

- A page costs well under a frame on the UI isolate: a server page of 100
  attachments is at most 1.6 ms of sorting into kinds.
- The merge is recomputed on every change of a kind. At 600 items that is
  not measurable next to a frame. At 20,000 it is a third of a 60 Hz frame,
  once per page loaded, which is where an incremental merge would start to
  pay.
- The idle cache is bounded by items, not rooms alone: 6,000 items are
  about 10 MiB.

Link extraction stays on the UI isolate for ordinary pages because of the
last time in the table: 250 text messages of this length are about 0.14 ms
of regular expression, less than starting an isolate and copying the text to
it. `extractLinksOfAll` moves the work to a background isolate (`compute`)
only for a page with more than 400,000 characters of text, about 3.5 ms at
the measured rate, which a page of 250 messages reaches only when they
average 1,600 characters.

## Not measured, not verified

- Nothing here was run against a homeserver, and Synapse's handling of
  `contains_url` is stated from its documented behaviour, not re-read in its
  source for this work. The filter is what the specification defines, but
  the request path
  (`ServerMediaPager`) is tested against a stand-in for
  `Client.getRoomEvents`, and paging an encrypted room through real
  decryption was not exercised.
- The times are from a desktop JIT run. A phone in release mode was not
  measured.
- Which thumbnail sizes the homeserver has ready decides how many bytes a
  `byAddress` tile downloads. That depends on the server's configuration and
  was not checked.
