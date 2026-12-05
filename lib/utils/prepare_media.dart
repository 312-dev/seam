// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/utils/local_media_preview.dart';
import 'package:fluffychat/utils/media_adaptation.dart';
import 'package:fluffychat/utils/media_compression.dart';
import 'package:fluffychat/utils/media_send_progress.dart';
import 'package:fluffychat/utils/merged_contacts/networks.dart';
import 'package:fluffychat/utils/platform_media_compressor.dart';
import 'package:fluffychat/utils/room_features.dart';
import 'package:fluffychat/widgets/mxc_image.dart';
import 'package:flutter/foundation.dart';
import 'package:matrix/matrix.dart';

/// The homeserver's upload limit (`m.upload.size`) in bytes, or null when it
/// does not say or cannot be asked. Asked once in a while per client; tests
/// replace it. A server can take less than it advertises; see
/// [refusedUploadTarget].
@visibleForTesting
Future<int?> Function(Client client) serverUploadLimit = _serverUploadLimit;

final _serverLimits = <Client, ({int? limit, DateTime at})>{};

Future<int?> _serverUploadLimit(Client client) async {
  final known = _serverLimits[client];
  if (known != null &&
      DateTime.now().difference(known.at) < const Duration(minutes: 10)) {
    return known.limit;
  }
  try {
    final limit = (await client.getConfig()).mUploadSize;
    _serverLimits[client] = (limit: limit, at: DateTime.now());
    return limit;
  } catch (e) {
    Logs().w(
      '[media] prepare: the server upload limit is unknown (${e.runtimeType})',
    );
    return null;
  }
}

/// The compressor every send path uses; tests replace it.
@visibleForTesting
MediaCompressor? mediaCompressorOverride;

/// Puts the message about to be sent as [txid] in the timeline, sending, so
/// its bubble can show the compression progress before the upload starts.
/// Tests replace it.
@visibleForTesting
Future<void> Function(
  Room room,
  String txid,
  MatrixFile file,
  MatrixImageFile? thumbnail,
)
showSendingPlaceholder = _showSendingPlaceholder;

/// Shows the message [txid], which failed to send, as [status] with all it
/// holds (its caption, its reply, what a retry needs): sending again while
/// it is made ready for another upload, failed again when it cannot be.
/// Tests replace it.
@visibleForTesting
Future<void> Function(Room room, String txid, EventStatus status)
showSendStatus = _showSendStatus;

/// Removes the placeholder of [txid] when the attachment is refused after
/// all. Tests replace it.
@visibleForTesting
Future<void> Function(Room room, String txid) removeSendingPlaceholder =
    _removeSendingPlaceholder;

/// Puts the message about to be sent as [txid] in the timeline, sending, the
/// moment it is picked to send, from what the composer already holds: its
/// [frame] (the staged picture or a video's first frame), shape and name.
/// The real message replaces it under the same transaction ID. Tests replace
/// it.
@visibleForTesting
Future<void> Function(Room room, String txid, InstantPlaceholder placeholder)
showInstantPlaceholder = _showInstantPlaceholder;

/// Shows [placeholder] in the timeline as the sending message [txid].
Future<void> showSendingBubble(
  Room room,
  String txid,
  InstantPlaceholder placeholder,
) => showInstantPlaceholder(room, txid, placeholder);

/// Takes the sending message [txid] out of the timeline again.
Future<void> removeSendingBubble(Room room, String txid) {
  releaseSendingPlaceholder(room, txid);
  return removeSendingPlaceholder(room, txid);
}

/// What the composer knows of a file it is about to send.
class InstantPlaceholder {
  /// `m.image` or `m.video`.
  final String msgType;
  final String mimeType;
  final String name;

  /// The picture shown from the first frame, when the composer has one.
  final Uint8List? frame;
  final int? width;
  final int? height;

  /// The caption's content (`body`, and `format` and `formatted_body` for a
  /// formatted one) when the message goes out with one on the file, so the
  /// row has its final shape from the first frame and nothing is added
  /// when the file event replaces it.
  final Map<String, Object?>? caption;

  const InstantPlaceholder({
    required this.msgType,
    required this.mimeType,
    required this.name,
    this.frame,
    this.width,
    this.height,
    this.caption,
  });

  Map<String, Object?> get content => {
    'msgtype': msgType,
    'body': name,
    if (caption != null)
      for (final MapEntry(:key, :value) in caption!.entries)
        if (key != 'msgtype') key: value,
    'filename': name,
    'info': {'mimetype': mimeType, 'w': ?width, 'h': ?height},
  };
}

Future<void> _showInstantPlaceholder(
  Room room,
  String txid,
  InstantPlaceholder placeholder,
) async {
  final frame = placeholder.frame;
  if (frame != null && frame.isNotEmpty) {
    MxcImage.prime(cacheName: room.id, cacheKey: txid, bytes: frame, pin: true);
  }
  await _insertSendingEvent(room, txid, placeholder.content);
}

Future<void> _showSendingPlaceholder(
  Room room,
  String txid,
  MatrixFile file,
  MatrixImageFile? thumbnail,
) async {
  primeLocalMediaPreview(
    room: room,
    txid: txid,
    file: file,
    thumbnail: thumbnail,
  );
  await _insertSendingEvent(room, txid, {
    'msgtype': file.msgType,
    'body': file.name,
    'filename': file.name,
    'info': file.info,
  });
}

/// Lets the SDK know a send for [txid] is alive behind the placeholder shown
/// for it. It marks a sending message older than its timeout as failed when
/// the message is built again (the chat reopened, rotated, resumed) unless
/// it is in the room's sending queue, and the placeholder of a clip that
/// waits or compresses for a minute is not in it until `sendFileEvent` takes
/// over. Ends with [releaseSendingPlaceholder].
void holdSendingPlaceholder(Room room, String txid) =>
    room.sendingQueueEventsByTxId.add(txid);

/// Ends [holdSendingPlaceholder]: the send is done, failed or given up.
void releaseSendingPlaceholder(Room room, String txid) =>
    room.sendingQueueEventsByTxId.remove(txid);

Future<void> _insertSendingEvent(
  Room room,
  String txid,
  Map<String, Object?> content,
) async {
  // Before the event is built, which is when the SDK looks at the queue.
  holdSendingPlaceholder(room, txid);
  await _putLocalEvent(room, txid, content, {
    messageSendingStatusKey: EventStatus.sending.intValue,
    'transaction_id': txid,
  });
}

/// Puts a message that waits its turn in the room's send queue in the
/// timeline as [txid], sending, with [content]; the real message replaces
/// it under the same transaction ID when it is sent.
Future<void> showQueuedMessage(
  Room room,
  String txid,
  Map<String, Object?> content,
) => _insertSendingEvent(room, txid, content);

/// Leaves the attachment [file] as the failed message [txid], unsent, as
/// `Room.sendFileEvent` leaves one whose upload failed: its file and
/// [thumbnail] cached under [txid] and what a retry needs ([inReplyTo],
/// [extraContent]) beside it, so `Event.sendAgain` sends it as it would
/// have gone. For a message its send queue failed with the cluster before
/// it, which tries the cluster again in order.
Future<void> parkUnsentFile(
  Room room,
  String txid,
  MatrixFile file, {
  MatrixImageFile? thumbnail,
  Event? inReplyTo,
  Map<String, Object?>? extraContent,
}) async {
  final database = room.client.database;
  final now = DateTime.now().millisecondsSinceEpoch;
  await database.storeFile(
    Uri(scheme: 'cache', host: 'file', path: txid),
    file.bytes,
    now,
  );
  if (thumbnail != null) {
    await database.storeFile(
      Uri(scheme: 'cache', host: 'thumbnail', path: txid),
      thumbnail.bytes,
      now,
    );
  }
  releaseSendingPlaceholder(room, txid);
  // The keys of the SDK's FileSendRequestCredentials, which Event.sendAgain
  // reads back.
  await _putLocalEvent(
    room,
    txid,
    {
      'msgtype': file.msgType,
      'body': file.name,
      'filename': file.name,
      'info': file.info,
      ...?extraContent,
    },
    {
      messageSendingStatusKey: EventStatus.error.intValue,
      'transaction_id': txid,
      'in_reply_to': ?inReplyTo?.eventId,
      'extra_content': ?extraContent,
    },
  );
}

/// Shows the message [txid], not sent yet, as [status]: sending again while
/// it waits its turn to be retried, failed when it cannot go.
Future<void> setSendStatus(Room room, String txid, EventStatus status) =>
    showSendStatus(room, txid, status);

/// Shows the failed message [txid], tried again, as sending at the newest
/// end of the timeline, where it stays whether it is sent or fails again,
/// and when the chat is opened again. The SDK updates a message in the
/// place it already has, in the open timeline and in the stored order of
/// unsent messages, so it is stored again as a new one, at the front, with
/// the time of the retry (which a merged contact's timeline sorts by), and
/// moved to the front of [roomTimeline], the open timeline of [room].
/// Holds its placeholder ([holdSendingPlaceholder]).
Future<void> showRetriedAtNewestEnd(
  Room room,
  String txid,
  Timeline? roomTimeline,
) async {
  final event = await room.client.database.getEventById(txid, room);
  if (event == null) return;
  holdSendingPlaceholder(room, txid);
  await room.client.database.removeEvent(txid, room.id);
  await _putLocalEvent(room, txid, event.content, {
    ...event.unsigned ?? {},
    messageSendingStatusKey: EventStatus.sending.intValue,
  });
  if (roomTimeline == null || roomTimeline.room.id != room.id) return;
  final events = roomTimeline.events;
  final index = events.indexWhere(
    (e) => e.transactionId == txid || e.eventId == txid,
  );
  if (index <= 0) return;
  events.insert(0, events.removeAt(index));
  roomTimeline.onUpdate?.call();
}

Future<void> _showSendStatus(Room room, String txid, EventStatus status) async {
  // Only as stored here: an unsent message is not on the server, and one
  // the SDK removed (a retry whose file is gone) stays removed.
  final event = await room.client.database.getEventById(txid, room);
  if (event == null) return;
  if (status.isSending) {
    holdSendingPlaceholder(room, txid);
  } else {
    releaseSendingPlaceholder(room, txid);
  }
  await _putLocalEvent(room, txid, event.content, {
    ...event.unsigned ?? {},
    messageSendingStatusKey: status.intValue,
  }, at: event.originServerTs);
}

/// Puts the message [txid], not sent yet, in the timeline with [content]
/// and [unsigned].
Future<void> _putLocalEvent(
  Room room,
  String txid,
  Map<String, Object?> content,
  Map<String, Object?> unsigned, {
  DateTime? at,
}) async {
  await room.client.handleSync(
    SyncUpdate(
      nextBatch: '',
      rooms: RoomsUpdate(
        join: {
          room.id: JoinedRoomUpdate(
            timeline: TimelineUpdate(
              events: [
                MatrixEvent(
                  content: content,
                  type: EventTypes.Message,
                  eventId: txid,
                  senderId: room.client.userID!,
                  originServerTs: at ?? DateTime.now(),
                  unsigned: unsigned,
                ),
              ],
            ),
          ),
        },
      ),
    ),
  );
}

Future<void> _removeSendingPlaceholder(Room room, String txid) async {
  final event = await room.getEventById(txid);
  if (event != null && !event.status.isSent) await event.cancelSend();
}

/// An attachment ready for `Room.sendFileEvent`, which must be given [txid]
/// so the message replaces the placeholder that showed its compression (and
/// [discard] when it ends up not sent).
class PreparedMedia {
  final AdaptedMedia adapted;
  final String txid;

  /// Whether a placeholder message for [txid] is in the timeline.
  final bool placeholder;

  const PreparedMedia(this.adapted, this.txid, {this.placeholder = false});

  /// Removes the placeholder when the attachment is not sent after all (a
  /// later check refused it). Nothing to do without one.
  Future<void> discard(Room room) async {
    if (!placeholder) return;
    releaseSendingPlaceholder(room, txid);
    releaseLocalMediaPreview(room: room, txid: txid);
    try {
      await removeSendingPlaceholder(room, txid);
    } catch (e, s) {
      Logs().w('Unable to remove the sending placeholder', e, s);
    }
  }
}

/// The one place an attachment is fitted to the room it goes to, whatever
/// sent it (composer, share sheet, inserted keyboard content, forward, a
/// failed message sent through another network): it runs
/// [adaptMediaForRoom] with the platform's compressor, so a photo, GIF or
/// video over the room's size limit is made small enough instead of
/// refused, silently. While it is compressed, the message shows in the
/// timeline as sending and its ring reads [MediaSendProgress].
///
/// Throws what [adaptMediaForRoom] throws; any placeholder is removed first.
Future<PreparedMedia> prepareMediaForRoom({
  required Room room,
  required RoomFeatures features,
  required MatrixFile file,
  MatrixImageFile? thumbnail,
  String? msgType,
  bool hasCaption = false,
  bool allowFileFallback = true,
  Future<MatrixFile?> Function()? convertVideo,
  String? sourcePath,
  String? txid,
  bool placeholderShown = false,
}) async {
  txid ??= room.client.generateUniqueTransactionId();
  // The upload is held to the homeserver's limit as well as the network's:
  // the smaller one sizes the file. An encrypted room uploads the
  // ciphertext, so 1 percent is left for what the encryption adds.
  final serverLimit = await serverUploadLimit(room.client);
  final serverMax = serverLimit == null
      ? null
      : room.encrypted
      ? serverLimit - serverLimit ~/ 100
      : serverLimit;
  final effective = effectiveSizeLimit(
    features,
    msgType: msgType ?? file.msgType,
    serverMaxBytes: serverMax,
  );
  Logs().w(
    '[media] prepare: ${msgType ?? file.msgType} ${file.mimeType} '
    '${file.bytes.length} bytes on ${networkName(room, null)}, '
    'effective limit ${effective.limit} (set by ${effective.setBy}; room '
    '${features.maxSize(msgType ?? file.msgType)}, server $serverLimit, '
    'encrypted ${room.encrypted}), restricted '
    '${!features.isUnrestricted}, source on disk ${sourcePath != null}, '
    'can transcode ${convertVideo != null}',
  );
  // A placeholder the composer put in the timeline at send (see
  // [showInstantPlaceholder]) is this message's, whatever happens next.
  var placeholder = placeholderShown;
  Future<void>? shown;
  try {
    final adapted = await adaptMediaForRoom(
      features: features,
      file: file,
      thumbnail: thumbnail,
      msgType: msgType,
      hasCaption: hasCaption,
      allowFileFallback: allowFileFallback,
      convertVideo: convertVideo,
      compressor: mediaCompressorOverride ?? const PlatformMediaCompressor(),
      sourcePath: sourcePath,
      serverMaxBytes: serverMax,
      onCompressionStart: () {
        Logs().w('[media] prepare: compression starts');
        MediaSendProgress.begin(txid!);
        if (placeholder) return;
        placeholder = true;
        // Not awaited here, so the encode starts at once; it is awaited
        // below, before the real message can replace it.
        shown = showSendingPlaceholder(room, txid, file, thumbnail).catchError((
          Object e,
          StackTrace s,
        ) {
          Logs().w('Unable to show the sending placeholder', e, s);
        });
      },
      onCompressionProgress: (progress) =>
          MediaSendProgress.update(txid!, progress),
    );
    await shown;
    Logs().w(
      '[media] prepare: ready, ${adapted.file.bytes.length} bytes, '
      'compressed: $placeholder',
    );
    return PreparedMedia(adapted, txid, placeholder: placeholder);
  } catch (e) {
    Logs().w(
      '[media] prepare: failed with ${e.runtimeType}, compression '
      'started: $placeholder',
    );
    if (placeholder) {
      try {
        await shown;
        releaseSendingPlaceholder(room, txid);
        releaseLocalMediaPreview(room: room, txid: txid);
        await removeSendingPlaceholder(room, txid);
      } catch (e, s) {
        Logs().w('Unable to remove the sending placeholder', e, s);
      }
    }
    rethrow;
  } finally {
    MediaSendProgress.finish(txid);
  }
}

/// The most a photo or video is made to weigh after the homeserver refused
/// it as too large (M_TOO_LARGE) under the limit it advertises: matrix.org,
/// for one, advertises 1 GB and takes 10 MB per file from a free account,
/// which it says only by refusing a bigger upload. An attachment refused
/// under this size is made half the size it was refused at.
const refusedUploadTarget = 10 * 1000 * 1000;

/// Makes [adapted], whose upload the homeserver refused as too large, small
/// enough for one more try under [txid]: a photo or video is compressed to
/// fit [refusedUploadTarget], or half its size when it was refused under
/// that, its message showing as sending, with its ring, meanwhile.
/// [sourcePath] is the path of [adapted]'s file when it is the picked file
/// as it is.
///
/// Throws [UploadRefusedAsTooLargeException] when the attachment is not a
/// photo or video or cannot be made that small; its message then shows as
/// not sent.
Future<AdaptedMedia> shrinkRefusedUpload({
  required Room room,
  required RoomFeatures features,
  required AdaptedMedia adapted,
  required String txid,
  String? sourcePath,
}) async {
  final file = adapted.file;
  final refused = file.bytes.length;
  final msgType = adapted.sentAsFile ? CapabilityMsgType.file : file.msgType;
  final compressible =
      (msgType == CapabilityMsgType.video && file is MatrixVideoFile) ||
      (msgType == CapabilityMsgType.image && file is MatrixImageFile);
  if (!compressible) {
    Logs().w(
      '[media] refused: a ${file.runtimeType} sent as $msgType cannot be '
      'made smaller',
    );
    throw UploadRefusedAsTooLargeException.by(room.client, refused);
  }
  final target = refused > refusedUploadTarget
      ? refusedUploadTarget
      : refused ~/ 2;
  // As in prepareMediaForRoom: the ciphertext is what is uploaded.
  final limit = room.encrypted ? target - target ~/ 100 : target;
  Logs().w(
    '[media] refused: compressing $refused bytes to fit $limit for one more '
    'try',
  );
  Future<void> show(EventStatus status) async {
    try {
      await showSendStatus(room, txid, status);
    } catch (e, s) {
      Logs().w('Unable to show the message as ${status.name}', e, s);
    }
  }

  await show(EventStatus.sending);
  MediaSendProgress.begin(txid);
  final MatrixFile? smaller;
  try {
    smaller = await compressMediaToFit(
      compressor: mediaCompressorOverride ?? const PlatformMediaCompressor(),
      file: file,
      maxBytes: limit,
      sourcePath: sourcePath,
      onProgress: (progress) => MediaSendProgress.update(txid, progress),
    );
  } finally {
    MediaSendProgress.finish(txid);
  }
  if (smaller == null || !features.acceptsMime(msgType, smaller.mimeType)) {
    Logs().w(
      '[media] refused: compression '
      '${smaller == null ? 'gave nothing' : 'produced ${smaller.mimeType}, which the room does not take'}',
    );
    await show(EventStatus.error);
    throw UploadRefusedAsTooLargeException.by(room.client, refused);
  }
  Logs().w('[media] refused: compressed to ${smaller.bytes.length} bytes');
  return AdaptedMedia(
    file: smaller,
    thumbnail: adapted.thumbnail,
    extraContent: adapted.extraContent,
    captionSeparately: adapted.captionSeparately,
  );
}
