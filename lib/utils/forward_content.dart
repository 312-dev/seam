// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/utils/file_description.dart';
import 'package:fluffychat/utils/media_adaptation.dart';
import 'package:fluffychat/utils/prepare_media.dart';
import 'package:fluffychat/utils/room_features.dart';
import 'package:flutter/foundation.dart';
import 'package:matrix/matrix.dart';

/// Downloads (and decrypts) the attachment of a forwarded message. Tests
/// replace it.
@visibleForTesting
Future<MatrixFile> Function(Event event) downloadForwardedAttachment =
    (event) => event.downloadAndDecryptAttachment();

/// A copy of a message's [content] to forward to another chat. Its relation
/// (reply, thread, edit) points at an event of the chat it came from, so it
/// is left out.
Map<String, Object?> forwardableContent(Map<String, Object?> content) =>
    content.copy()..remove('m.relates_to');

/// Keys of a media event's content that describe the uploaded file, which a
/// forward that uploads again does not carry over.
const _uploadKeys = {
  'msgtype',
  'url',
  'file',
  'info',
  'filename',
  'm.relates_to',
  'm.new_content',
};

/// Sends the [content] of a forwarded message to [room] as it is, except a
/// photo or video the room's bridge would refuse for its size: that one is
/// downloaded, made small enough through [prepareMediaForRoom] like any
/// attachment, and uploaded again. Everything else goes through
/// [Room.sendEvent] unchanged.
///
/// Throws [FileTooBigForChatException] when the media cannot be made to fit.
Future<void> sendForwardedContent(
  Room room,
  Map<String, Object?> content,
) async {
  final msgType = content['msgtype'];
  final size = content.tryGetMap<String, Object?>('info')?.tryGet<int>('size');
  final features = await RoomFeatures.load(room);
  final exceeded = size == null || msgType is! String
      ? null
      : exceededSizeLimit(features, msgType: msgType, size: size);
  final isMedia =
      msgType == MessageTypes.Image || msgType == MessageTypes.Video;
  if (exceeded == null || !isMedia) {
    await room.sendEvent(content.copy());
    return;
  }

  final source = Event(
    content: content.copy(),
    type: EventTypes.Message,
    eventId: '\$forward-${room.client.generateUniqueTransactionId()}',
    senderId: room.client.userID ?? '',
    originServerTs: DateTime.now(),
    room: room,
  );
  final file = await downloadForwardedAttachment(source);
  final prepared = await prepareMediaForRoom(
    room: room,
    features: features,
    file: file,
    hasCaption: source.fileDescription != null,
  );
  final adapted = prepared.adapted;
  await room.sendFileEvent(
    adapted.file,
    txid: prepared.txid,
    extraContent: adapted.mergeExtraContent({
      for (final entry in content.entries)
        if (!_uploadKeys.contains(entry.key)) entry.key: entry.value,
    }),
  );
}
