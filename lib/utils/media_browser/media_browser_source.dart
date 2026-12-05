// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/utils/merged_contacts/merged_contact.dart';
import 'package:flutter/foundation.dart';
import 'package:matrix/matrix.dart' hide MediaKind;

import 'media_browser_sources.dart';

/// What a [MediaItem] is, which is also the section of the media browser it
/// is listed in.
///
/// The Matrix SDK exports a `MediaKind` of its own (for calls), so a file
/// that needs this one imports the SDK with
/// `import 'package:matrix/matrix.dart' hide MediaKind;`.
enum MediaKind { image, video, link, file, audio, location }

/// One entry of the media browser: an attachment of a message, a link in a
/// message's text, or a shared location.
///
/// It holds what a grid tile or a list row draws and nothing of the event
/// beyond that, so thousands of them stay cheap to keep. The event itself
/// comes from [MediaBrowserSource.eventFor].
@immutable
class MediaItem {
  final String eventId;
  final String roomId;

  /// The bridge the room goes through (`imessage`, `whatsapp`), as
  /// `NetworkColors.bridgeIdOfRoom` names it, for a network badge. Null in a
  /// plain Matrix room.
  final String? networkId;
  final MediaKind kind;
  final DateTime sentAt;
  final String senderId;

  /// The attachment's `mxc://` address. Null for a link or a location.
  final Uri? mxc;

  /// The `mxc://` address of the thumbnail the sender uploaded, if any. For
  /// a link, the picture of its preview.
  final Uri? thumbnailMxc;

  /// Whether a link's preview picture ([thumbnailMxc]) is the site's icon
  /// rather than a picture of the page (`LinkPreviewData.imageIsIcon`).
  final bool thumbnailIsIcon;
  final int? width;
  final int? height;
  final Duration? duration;

  /// The address a link opens, or a location's `geo:` address.
  final Uri? url;

  /// A link's page title, when the message carries a preview of it, or the
  /// description of a location.
  final String? title;
  final String? fileName;
  final int? sizeBytes;
  final String? mimeType;

  /// The text sent along with an attachment, when it is more than the file
  /// name.
  final String? caption;

  /// Whether [mxc] and [thumbnailMxc] are encrypted files. Their bytes need
  /// the keys in the event, so such an item is drawn and downloaded through
  /// [MediaBrowserSource.eventFor] and not by its address alone.
  final bool encrypted;

  const MediaItem({
    required this.eventId,
    required this.roomId,
    required this.kind,
    required this.sentAt,
    required this.senderId,
    this.networkId,
    this.mxc,
    this.thumbnailMxc,
    this.thumbnailIsIcon = false,
    this.width,
    this.height,
    this.duration,
    this.url,
    this.title,
    this.fileName,
    this.sizeBytes,
    this.mimeType,
    this.caption,
    this.encrypted = false,
  });

  /// Identifies the item in a list: the event, and for a link also its
  /// address, since one message can hold several links.
  String get id => kind == MediaKind.link ? '$eventId|$url' : eventId;

  @override
  bool operator ==(Object other) =>
      other is MediaItem && other.id == id && other.roomId == roomId;

  @override
  int get hashCode => Object.hash(id, roomId);

  @override
  String toString() => 'MediaItem(${kind.name}, $id, $sentAt)';
}

/// The attachments, links and locations of one chat, or of every chat of a
/// linked conversation as one list.
///
/// Nothing is loaded until [loadMore] is called. Each kind pages on its own,
/// newest first, and a list only ever grows at its end or, when a new
/// message arrives, at its start, so a grid built on it never jumps.
abstract class MediaBrowserSource {
  /// The media of one chat, or of one channel of a linked chat.
  factory MediaBrowserSource.room(Room room) => roomMediaBrowserSource(room);

  /// The media of every channel of the linked chat [contact], joined and
  /// ordered by time.
  factory MediaBrowserSource.conversation(MergedContact contact) =>
      conversationMediaBrowserSource(contact);

  /// The items of [kind] loaded so far, newest first and without
  /// duplicates. The list object is replaced on every change and is never
  /// modified, so it can be handed to a builder as it is.
  ValueListenable<List<MediaItem>> items(MediaKind kind);

  /// Whether [loadMore] can still bring older items of [kind].
  bool hasMore(MediaKind kind);

  /// Loads about [pageSize] older items of [kind]. Calls made while one is
  /// running for the same kind share that run. It completes once the list
  /// has grown or [hasMore] has turned false, and throws when nothing could
  /// be loaded because the request failed; calling it again retries.
  Future<void> loadMore(MediaKind kind, {int pageSize = 60});

  /// How many items of [kind] are known to exist: the exact number once
  /// [hasMore] is false, before that the number found so far, which the
  /// real one is at least. Null before anything was loaded.
  int? knownCount(MediaKind kind);

  /// The loaded and the locally stored items, of every kind, whose file
  /// name, link title, address or caption contains every word of [query],
  /// newest first.
  Future<List<MediaItem>> search(String query);

  /// The message [item] is part of, for the code that draws, opens,
  /// downloads or jumps to an event. Null when the source does not know the
  /// item or its room is gone.
  Event? eventFor(MediaItem item);

  /// Stops loading and frees the notifiers. Requests still running are
  /// left to finish, and what they bring is dropped by this source.
  void dispose();
}
