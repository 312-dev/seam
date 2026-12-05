// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:typed_data';

import 'package:collection/collection.dart';
import 'package:fluffychat/utils/file_description.dart';
import 'package:fluffychat/utils/media_adaptation.dart';
import 'package:fluffychat/utils/merged_contacts/merged_timeline.dart';
import 'package:fluffychat/utils/ordered_send.dart';
import 'package:fluffychat/utils/prepare_media.dart';
import 'package:fluffychat/utils/room_features.dart';
import 'package:matrix/matrix.dart';

/// What can be done with an own message that failed to send. Each is for a
/// message the user asked about, never something the app does by itself.
abstract final class FailedSend {
  static const _fileTypes = {
    MessageTypes.Image,
    MessageTypes.Video,
    MessageTypes.Audio,
    MessageTypes.File,
  };

  /// The edits of [event] that failed to send too.
  static List<Event> failedEdits(Event event, Timeline timeline) => event
      .aggregatedEvents(timeline, RelationshipTypes.edit)
      .where((edit) => edit.status.isError)
      .toList();

  /// Sends [event] again through the room it failed in, in its turn in the
  /// room's send queue, taken now (see [retryInQueue]), and then its failed
  /// edits. It moves to the newest end of [timeline] at once.
  static void retry(Event event, Timeline timeline) {
    final edits = failedEdits(event, timeline);
    final roomTimeline = timeline is MergedTimeline
        ? timeline.children.firstWhereOrNull((t) => t.room.id == event.roomId)
        : timeline;
    unawaited(() async {
      if (event.status.isError) {
        await retryInQueue(event, roomTimeline: roomTimeline);
      }
      for (final edit in edits) {
        await edit.sendAgain();
      }
    }());
  }

  /// Sends the content of [event], a message the server has but that its
  /// bridge did not deliver, as a new message in the same room, in its turn
  /// in the room's send queue ([sendMessageInOrder]). [event] itself stays:
  /// the server already has it, so it cannot go again as [retry] sends one
  /// the server never took. A reply stays one where the message it answers
  /// is still known ([contentFor]). Pass the event as it shows, edits
  /// applied (`Event.getDisplayEvent`).
  static Future<void> sendAgain(Event event) async {
    final room = event.room;
    final content = await contentFor(event, room);
    if (event.type == EventTypes.Message) {
      await sendMessageInOrder(room, content);
    } else {
      await room.sendEvent(content, type: event.type);
    }
  }

  /// Removes [event] and its failed edits without sending them.
  static Future<void> cancel(Event event, Timeline timeline) async {
    for (final edit in failedEdits(event, timeline)) {
      await edit.cancelSend();
    }
    await event.cancelSend();
  }

  /// Whether [event] can go through another network: a message of any kind
  /// (text, photo, video, file, voice message, GIF, sticker), a reply
  /// included. An edit belongs to the message it edits, so it never moves.
  static bool canMoveToOtherRoom(Event event) {
    if (event.type == EventTypes.Sticker) return true;
    if (event.type != EventTypes.Message) return false;
    final relation = event.content.tryGetMap<String, Object?>('m.relates_to');
    return relation?['rel_type'] != RelationshipTypes.edit &&
        event.content['m.new_content'] == null;
  }

  /// The content of [event] as [target] can take it: a reply keeps its
  /// relation only where the message it answers is in [target]; else it
  /// goes as a plain message, since an event ID of another room means
  /// nothing there. A thread relation is dropped the same way.
  static Future<Map<String, Object?>> contentFor(
    Event event,
    Room target,
  ) async {
    final content = event.content.copy();
    final relation = content.tryGetMap<String, Object?>('m.relates_to');
    if (relation == null) return content;
    final repliedTo = relation
        .tryGetMap<String, Object?>('m.in_reply_to')
        ?.tryGet<String>('event_id');
    final answersThread = relation['rel_type'] == RelationshipTypes.thread;
    if (!answersThread &&
        repliedTo != null &&
        await _tryGetEvent(target, repliedTo) != null) {
      return content;
    }
    content.remove('m.relates_to');
    return content;
  }

  /// Sends the content of [event] through [target] and removes the failed
  /// copy, with its failed edits. The copy is removed only once the send
  /// has gone out; any failure leaves it in place.
  ///
  /// A photo, video, file, voice message or GIF goes through [resendMedia].
  static Future<void> resendVia(
    Event event,
    Room target,
    Timeline timeline,
  ) async {
    if (_fileTypes.contains(event.messageType) &&
        event.type == EventTypes.Message) {
      await resendMedia(event, target);
    } else {
      await target.sendEvent(await contentFor(event, target), type: event.type);
    }
    await cancel(event, timeline);
  }

  /// Sends the attachment of the failed [event] through [target], with its
  /// caption.
  ///
  /// If the upload had completed and [target] sets no limits on media, the
  /// uploaded file (its `mxc://` URL, or its encrypted form) is reused and
  /// nothing is uploaded again. Otherwise the file the failed event still
  /// holds locally is fitted to [target]'s limits (see [prepareMediaForRoom])
  /// and uploaded; where that file is gone but the upload had completed, the
  /// uploaded file is reused if [target] takes it. A caption that [target]'s
  /// bridge takes on no attachment follows as a text message.
  ///
  /// Throws [MediaTypeNotAcceptedException] or [FileTooBigForChatException]
  /// when [target] must not get the attachment, and an [Exception] when
  /// there is no file left to send.
  static Future<void> resendMedia(Event event, Room target) async {
    final features = await RoomFeatures.load(target);
    final uploaded = event.attachmentMxcUrl != null;
    final isVoice = event.content['org.matrix.msc3245.voice'] != null;
    final capability = isVoice ? CapabilityMsgType.voice : event.messageType;

    if (uploaded && features.isUnrestricted) {
      await target.sendEvent(await contentFor(event, target));
      return;
    }

    final database = event.room.client.database;
    final txid = event.transactionId ?? event.eventId;
    final bytes = await database.getFile(
      Uri(scheme: 'cache', host: 'file', path: txid),
    );
    if (bytes == null) {
      if (!uploaded) {
        throw Exception('The file of the failed message is no longer cached.');
      }
      final mimeType = event.attachmentMimetype;
      if (!features.acceptsMime(capability, mimeType)) {
        throw MediaTypeNotAcceptedException(
          mimeType: mimeType,
          msgType: capability,
          acceptedMimeTypes:
              features.featuresFor(capability)?.usableMimeTypes ?? const [],
        );
      }
      final size = event.infoMap.tryGet<int>('size');
      final limit = size == null
          ? null
          : exceededSizeLimit(features, msgType: capability, size: size);
      if (limit != null) {
        Logs().w(
          '[media] resend: rejecting without compression, the local file is '
          'gone and the uploaded one is $size bytes over the $limit limit',
        );
        throw FileTooBigForChatException(size!, limit);
      }
      await target.sendEvent(await contentFor(event, target));
      return;
    }

    final thumbnailBytes = await database.getFile(
      Uri(scheme: 'cache', host: 'thumbnail', path: txid),
    );
    final thumbnail = thumbnailBytes == null
        ? null
        : MatrixImageFile(
            bytes: thumbnailBytes,
            name: '${event.content.tryGet<String>('filename')}.thumbnail',
            mimeType: event.thumbnailMimetype,
            width: event.thumbnailInfoMap.tryGet<int>('w'),
            height: event.thumbnailInfoMap.tryGet<int>('h'),
            blurhash: event.thumbnailInfoMap.tryGet<String>(
              'xyz.amorgan.blurhash',
            ),
          );
    final prepared = await prepareMediaForRoom(
      room: target,
      features: features,
      file: _localFile(event, bytes),
      thumbnail: thumbnail,
      msgType: capability,
      hasCaption: event.fileDescription != null,
    );
    final adapted = prepared.adapted;

    // What the event was sent with: its caption, voice metadata, effect.
    final sentWith = event.unsigned?.tryGetMap<String, Object?>(
      'extra_content',
    );
    const captionKeys = {'body', 'format', 'formatted_body'};
    final caption = adapted.captionSeparately && sentWith != null
        ? {
            'msgtype': MessageTypes.Text,
            for (final key in captionKeys)
              if (sentWith[key] != null) key: sentWith[key],
          }
        : null;
    final extra = adapted.mergeExtraContent(
      caption == null || sentWith == null
          ? sentWith
          : {
              for (final entry in sentWith.entries)
                if (!captionKeys.contains(entry.key)) entry.key: entry.value,
            },
    );

    final repliedTo = event.unsigned?.tryGet<String>('in_reply_to');
    final inReplyTo = repliedTo == null
        ? null
        : await _tryGetEvent(target, repliedTo);
    await target.sendFileEvent(
      adapted.file,
      txid: prepared.txid,
      thumbnail: adapted.thumbnail,
      inReplyTo: inReplyTo,
      extraContent: extra == null || extra.isEmpty ? null : extra,
    );
    if (caption != null) await target.sendEvent(caption);
  }

  static Future<Event?> _tryGetEvent(Room room, String eventId) async {
    try {
      return await room.getEventById(eventId);
    } catch (_) {
      return null;
    }
  }

  /// The attachment of [event] from its [bytes], as the type of file its
  /// event says.
  static MatrixFile _localFile(Event event, Uint8List bytes) {
    final name = event.content.tryGet<String>('filename') ?? event.body;
    final mimeType = event.attachmentMimetype;
    final info = event.infoMap;
    return switch (event.messageType) {
      MessageTypes.Video => MatrixVideoFile(
        bytes: bytes,
        name: name,
        mimeType: mimeType,
        duration: info.tryGet<int>('duration'),
        width: info.tryGet<int>('w'),
        height: info.tryGet<int>('h'),
      ),
      MessageTypes.Audio => MatrixAudioFile(
        bytes: bytes,
        name: name,
        mimeType: mimeType,
        duration: info.tryGet<int>('duration'),
      ),
      MessageTypes.Image => MatrixImageFile(
        bytes: bytes,
        name: name,
        mimeType: mimeType,
        width: info.tryGet<int>('w'),
        height: info.tryGet<int>('h'),
        blurhash: info.tryGet<String>('xyz.amorgan.blurhash'),
      ),
      _ => MatrixFile(bytes: bytes, name: name, mimeType: mimeType),
    };
  }
}
