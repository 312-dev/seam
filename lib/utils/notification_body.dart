// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/utils/file_description.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/matrix_locals.dart';
import 'package:fluffychat/utils/mention_brackets.dart';
import 'package:fluffychat/utils/message_effects.dart';
import 'package:fluffychat/utils/notification_media.dart';
import 'package:fluffychat/utils/pending_media.dart';
import 'package:matrix/matrix.dart';

/// The text a notification shows for [event], on Android (the push helper)
/// and in the local notifications of the desktop and web apps.
///
/// An effect that hides the message keeps it out of the notification. A
/// bridge's placeholder for an attachment ([PendingMedia]) reads as the
/// photo or video it stands for, and a picture that comes as an edit of a
/// placeholder reads as the picture, not as the edit's own fallback text.
/// Media reads as what it is ([notificationMediaText]).
String notificationBodyOf(Event event, L10n l10n) {
  final hidden =
      effectPreviewOf(event, l10n) ??
      PendingMedia.of(effectiveEvent(event))?.previewText(l10n) ??
      notificationMediaText(effectiveEvent(event), l10n);
  if (hidden != null) return hidden;
  final shown = hasNotificationMedia(event) ? effectiveEvent(event) : event;
  return withPlainMentions(
    shown,
    shown.calcLocalizedBody(
      MatrixLocals(l10n),
      plaintextBody: true,
      hideReply: true,
      hideEdit: true,
      removeMarkdown: true,
    ),
  );
}

/// What a notification says for a photo, video, voice message, audio file,
/// file, sticker, GIF or location: what it is, never who sent it, as the
/// notification names the sender already (its title in a one-to-one chat,
/// its person or "Name:" in a group). A caption takes the place of the
/// label. Null for any other message.
String? notificationMediaText(Event event, L10n l10n) {
  if (event.type == EventTypes.Sticker) return l10n.previewSticker;
  if (event.type != EventTypes.Message) return null;
  final caption = event.fileDescription?.trim().replaceAll(
    RegExp(r'\s*\n\s*'),
    ' ',
  );
  String labelled(String emoji, String label) =>
      '$emoji ${caption == null || caption.isEmpty ? label : caption}';
  switch (event.messageType) {
    case MessageTypes.Image:
      final info = event.content.tryGetMap<String, Object?>('info');
      final gif =
          info?.tryGet<String>('mimetype', TryGet.silent) == 'image/gif';
      if (!gif) return labelled('🖼️', l10n.photo);
      return caption == null || caption.isEmpty ? l10n.previewGif : caption;
    case MessageTypes.Sticker:
      return l10n.previewSticker;
    case MessageTypes.Video:
      return labelled('🎥', l10n.video);
    case MessageTypes.Audio:
      if (event.content['org.matrix.msc3245.voice'] != null) {
        return '🎤 ${l10n.voiceMessage}';
      }
      return labelled('🎵', l10n.audio);
    case MessageTypes.File:
      return labelled(
        '📎',
        event.content.tryGet<String>('filename', TryGet.silent) ??
            event.content.tryGet<String>('body', TryGet.silent) ??
            '',
      );
    case MessageTypes.Location:
      return '📍 ${l10n.location}';
  }
  return null;
}

/// The body of a desktop or web notification for [event]: its
/// [notificationBodyOf], after "[sender]: " in a group, whose name is the
/// title. In a one-to-one chat the title already is the sender.
String notificationToastBody(Event event, L10n l10n, {String? sender}) {
  final body = notificationBodyOf(event, l10n);
  return sender == null ? body : l10n.senderMessage(sender, body);
}

/// Whether a notification shows [event]'s sender as a bot: a notice (an
/// `m.notice`), the message type bots send. A bridge's placeholder for an
/// attachment ([PendingMedia]) is a notice too, but its sender is a person
/// whose photo or video is on its way.
bool notificationSenderIsBot(Event event) =>
    event.messageType == MessageTypes.Notice &&
    PendingMedia.of(effectiveEvent(event)) == null;
