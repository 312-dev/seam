// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:typed_data';

import 'package:async/async.dart' show Result;
import 'package:cross_file/cross_file.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/utils/composer_mentions.dart';
import 'package:fluffychat/utils/encoded_image_size.dart';
import 'package:fluffychat/utils/local_media_preview.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/matrix_file_extension.dart';
import 'package:fluffychat/utils/media_adaptation.dart';
import 'package:fluffychat/utils/message_effects.dart';
import 'package:fluffychat/utils/ordered_send.dart';
import 'package:fluffychat/utils/other_party_can_receive.dart';
import 'package:fluffychat/utils/pending_pick.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/utils/prepare_media.dart';
import 'package:fluffychat/utils/resize_video.dart';
import 'package:fluffychat/utils/room_features.dart';
import 'package:fluffychat/utils/send_keep_alive.dart';
import 'package:fluffychat/utils/send_queue.dart';
import 'package:fluffychat/utils/staged_frame.dart';
import 'package:fluffychat/utils/video_poster.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart' hide Result;
import 'package:mime/mime.dart';

/// A video's poster frame on macOS and Windows ([VideoPoster.forFile]),
/// where the mobile path's thumbnail maker is not available.
Future<Uint8List?> _desktopVideoPoster(String path) =>
    PlatformInfos.isMobile || !VideoPoster.isSupported
    ? Future.value(null)
    : VideoPoster.forFile(path);

/// Upload limit assumed when the homeserver does not report `m.upload.size`.
const int _fallbackMaxUploadSize = 100 * 1000 * 1000;

/// How many files of one send are read, compressed and uploaded at once.
const int _parallelUploads = 2;

/// The end of the video conversion under way: one runs at a time, whatever
/// sends it.
Future<void> _videoConversions = Future.value();

/// Runs [convert] once every video conversion asked for before it ended.
Future<T> _oneVideoAtATime<T>(Future<T> Function() convert) {
  final result = _videoConversions.then((_) => convert());
  _videoConversions = result.then<void>((_) {}, onError: (_) {});
  return result;
}

/// Sends [files] to [room] as one file event each, in the given order.
///
/// Each file, and the caption where it follows as a message of its own,
/// takes its place in [room]'s [SendQueue] the moment this is called, so a
/// message sent while they upload goes out after them, not before. Two
/// files at a time are read, fitted to the room and uploaded ahead of their
/// turn; each one's event is sent in its turn. One cancelled before it is
/// sent is not sent (see docs/send-order.md).
///
/// This is the upload path shared by the composer and the gallery picker, and
/// it produces the same events as `SendFileDialog`: the mime type comes from
/// the picker or the file path, images and videos are sent as the original
/// (a video with its first frame as thumbnail: from the mobile thumbnail
/// maker, or elsewhere from [videoPoster], [VideoPoster.forFile] by
/// default), and anything over the homeserver's upload limit is refused
/// before it is uploaded.
///
/// Each file is then fitted to what [room]'s bridge accepts, from its
/// `com.beeper.room_features` state (see [prepareMediaForRoom]): an image type
/// the room does not take is re-encoded as PNG, a video as MP4 where the
/// platform can transcode, else either goes as `m.file` when the room takes
/// that, one the bridge would refuse is not sent, and a photo, GIF or video
/// over the room's size limit is compressed to fit (silently, its bubble's
/// ring showing "Compressing") and not sent only when it cannot be made to
/// fit. Rooms without that state are unaffected.
///
/// An image or video shows in the timeline from its own bytes while it
/// uploads (see [primeLocalMediaPreview]): an image at its own size and
/// shape, which [fillImageSize] reads from its header, and a video by its
/// poster frame.
///
/// A failure in one file is logged and the remaining files are still sent, so
/// this never throws for a single bad file. The failures are handed to
/// [onError] once every file has been tried and the progress snackbar is
/// gone, so a snackbar [onError] shows is not cleared with it. If the
/// room is encrypted and no other member has a device to decrypt with, nothing
/// is sent and [onError] receives [OtherPartyCanNotReceiveMessages].
///
/// The send goes on with the app in the background: from the first file to
/// the caption it runs under [SendKeepAlive], which on Android keeps the
/// process running with a "Sending 2 files" notification, so nothing asks
/// the user to stay in the app. The "compressing video" snackbar, for a
/// video converted to a format the room takes, is shown only when both
/// [scaffoldMessenger] and [l10n] are given, because this function has no
/// [BuildContext] of its own.
///
/// A [caption] goes on the last file's event, in the caption form of
/// MSC2530 (the caption as `body`, formatted from Markdown, beside the
/// file's own `filename`), together with [inReplyTo], so the files and
/// their text arrive as one message, the text after the pictures. The
/// caption follows as a text message of its own instead where the room's
/// bridge takes no caption on that kind of file, or the last file was
/// refused before it became an event (over a size limit, or a kind the room
/// does not take). A file whose upload fails stays in the timeline as a
/// failed event that keeps the caption and is sent again by its retry, so
/// the caption is not sent a second time on its own.
///
/// An [effect] goes on that same event only (see [withEffect]): the
/// iMessage bridge sends a captioned attachment as the attachment and then
/// its caption, and an effect on more than one event would play more than
/// once. When the caption has to go by itself and the effect found no
/// event to ride on, the caption carries it.
Future<void> sendAttachments({
  required Room room,
  required List<XFile> files,
  String? caption,
  List<ComposerMention> captionMentions = const [],
  Event? inReplyTo,
  MessageEffect? effect,
  String? threadRootEventId,
  String? threadLastEventId,
  ScaffoldMessengerState? scaffoldMessenger,
  L10n? l10n,
  void Function(Object error, StackTrace stackTrace)? onError,
  Future<Uint8List?> Function(String path)? videoPoster = _desktopVideoPoster,
  Uint8List? Function(XFile file) composerFrame = stagedFrameOf,
}) async {
  if (files.isEmpty) return;
  // From here the send owns the copies of picked files.
  files.forEach(markStagedSending);

  void report(String message, Object error, StackTrace stackTrace) {
    Logs().w(message, error, stackTrace);
    onError?.call(error, stackTrace);
  }

  final failures = <(Object, StackTrace)>[];

  if (!room.otherPartyCanReceiveMessages) {
    report(
      'Not sending attachments: no other device can decrypt them',
      OtherPartyCanNotReceiveMessages(),
      StackTrace.current,
    );
    return;
  }

  // Taken now, before anything this awaits, so nothing sent after this
  // call can go ahead of these files.
  final queue = SendQueue.of(room);
  final sends = [
    for (final _ in files)
      queue.enqueue(room.client.generateUniqueTransactionId()),
  ];
  final captionSend = caption != null && caption.trim().isNotEmpty
      ? queue.enqueue(room.client.generateUniqueTransactionId())
      : null;

  try {
    await SendKeepAlive.instance.hold(
      room: room,
      files: files.length,
      send: (fileDone) => _sendAll(
        room: room,
        files: files,
        sends: sends,
        captionSend: captionSend,
        caption: caption,
        captionMentions: captionMentions,
        inReplyTo: inReplyTo,
        effect: effect,
        threadRootEventId: threadRootEventId,
        threadLastEventId: threadLastEventId,
        scaffoldMessenger: scaffoldMessenger,
        l10n: l10n,
        videoPoster: videoPoster,
        composerFrame: composerFrame,
        failures: failures,
        fileDone: fileDone,
      ),
    );
  } finally {
    // A send that never ran (the send as a whole failed first) lets the
    // messages after it in the queue go.
    for (final send in [...sends, ?captionSend]) {
      queue.finish(send, SendOutcome.failed);
    }
    for (final (error, stackTrace) in failures) {
      onError?.call(error, stackTrace);
    }
  }
}

/// The body of [sendAttachments], run while the app is held running: the
/// files two at a time, each under its place in the queue in [sends], then
/// the caption where it goes as a message of its own, under [captionSend].
/// A failure is added to [failures]; [fileDone] is called as each file is
/// through, sent or not.
Future<void> _sendAll({
  required Room room,
  required List<XFile> files,
  required List<QueuedSend> sends,
  required QueuedSend? captionSend,
  required String? caption,
  required List<ComposerMention> captionMentions,
  required Event? inReplyTo,
  required MessageEffect? effect,
  required String? threadRootEventId,
  required String? threadLastEventId,
  required ScaffoldMessengerState? scaffoldMessenger,
  required L10n? l10n,
  required Future<Uint8List?> Function(String path)? videoPoster,
  required Uint8List? Function(XFile file) composerFrame,
  required List<(Object, StackTrace)> failures,
  required void Function() fileDone,
}) async {
  // Every picture and video shows in the chat at once, sending, from the
  // frame its staged tile already holds, before anything is read or
  // compressed; the real message replaces it under the same transaction ID.
  final (:bubbles, :captionShown) = await _showInstantBubbles(
    room,
    files,
    [for (final send in sends) send.txid],
    composerFrame,
    caption: caption != null && caption.trim().isNotEmpty
        ? room.formattedContent(caption, mentions: captionMentions)
        : null,
  );

  final snackbars = scaffoldMessenger != null && l10n != null
      ? (messenger: scaffoldMessenger, l10n: l10n)
      : null;

  final clientConfig = await Result.capture(room.client.getConfig());
  final maxUploadSize =
      clientConfig.asValue?.value.mUploadSize ?? _fallbackMaxUploadSize;
  final features = await RoomFeatures.load(room);

  final hasCaption = caption != null && caption.trim().isNotEmpty;
  var captionSent = !hasCaption;
  // Whether the caption went into a file event that is in the timeline,
  // whether or not its upload then succeeded.
  var captionOnEvent = false;
  var effectSent = effect == null;
  final queue = SendQueue.of(room);
  Future<void> sendFile(int index) async {
    final xfile = files[index];
    final last = index == files.length - 1;
    final queued = sends[index];
    // Whether the file's upload had begun, so a failure is the network's
    // or the server's rather than its preparation's.
    var sending = false;
    try {
      if (queued.outcome == SendOutcome.cancelled) {
        // Cancelled while it waited: its bubble is gone and it is not sent,
        // nor the caption its bubble showed.
        releaseStaged(xfile);
        if (last && captionShown) captionOnEvent = true;
        return;
      }
      final sent = await _sendOne(
        room: room,
        queued: queued,
        onSend: () => sending = true,
        features: features,
        xfile: xfile,
        caption: last && hasCaption
            ? room.formattedContent(caption, mentions: captionMentions)
            : null,
        inReplyTo: last ? inReplyTo : null,
        effect: last ? effect : null,
        maxUploadSize: maxUploadSize,
        instantTxid: bubbles[xfile],
        threadRootEventId: threadRootEventId,
        threadLastEventId: threadLastEventId,
        onCompressStart: () {
          if (snackbars == null) return;
          snackbars.messenger.clearSnackBars();
          snackbars.messenger.showLoadingSnackBar(
            snackbars.l10n.compressingVideo,
          );
        },
        videoPoster: videoPoster,
        onCaptionOnEvent: () => captionOnEvent = true,
        onCompressEnd: () => snackbars?.messenger.clearSnackBars(),
      );
      if (last) {
        captionSent = captionSent || sent.caption;
        effectSent = true;
      }
    } catch (e, s) {
      Logs().w('Unable to send attachment (${e.runtimeType})', e, s);
      failures.add((e, s));
      queue.finish(
        queued,
        sending && isTemporarySendFailure(e)
            ? SendOutcome.failedTemporarily
            : SendOutcome.failed,
      );
    } finally {
      queue.finish(queued, SendOutcome.failed);
      fileDone();
    }
  }

  // Up to [_parallelUploads] files are read, compressed and uploaded at
  // once; their events still go in order, each in its turn.
  var next = 0;
  await Future.wait([
    for (var lane = 0; lane < _parallelUploads; lane++)
      () async {
        while (next < files.length) {
          await sendFile(next++);
        }
      }(),
  ]);
  if (captionSend == null) return;
  if (captionSent || captionOnEvent) {
    queue.finish(captionSend, SendOutcome.cancelled);
    return;
  }
  try {
    await sendQueuedMessage(
      room,
      captionSend,
      effectSent
          ? room.formattedContent(caption!, mentions: captionMentions)
          : withEffect(
              room.formattedContent(caption!, mentions: captionMentions),
              effect!,
            ),
      inReplyTo: inReplyTo,
      threadRootEventId: threadRootEventId,
      threadLastEventId: threadLastEventId,
    );
  } catch (e, s) {
    Logs().w('Unable to send the caption', e, s);
    failures.add((e, s));
  }
}

/// Builds the [MatrixFile] for one picked file and sends it, retrying once
/// after the server's requested delay when rate limited, and once made
/// smaller when the server refuses it as too large under the limit it
/// advertises (see [shrinkRefusedUpload]), with [caption]
/// (the content of a text message) in the caption form where the room
/// takes it. Returns whether the caption went on the file.
Future<({bool caption})> _sendOne({
  required Room room,
  required QueuedSend queued,
  required void Function() onSend,
  required RoomFeatures features,
  required XFile xfile,
  required Map<String, Object?>? caption,
  required Event? inReplyTo,
  required MessageEffect? effect,
  required int maxUploadSize,
  required String? instantTxid,
  required String? threadRootEventId,
  required String? threadLastEventId,
  required void Function() onCompressStart,
  required void Function() onCompressEnd,
  required void Function() onCaptionOnEvent,
  required Future<Uint8List?> Function(String path)? videoPoster,
}) async {
  var handedOver = false;
  try {
    final sent = await _sendOneBody(
      room: room,
      queued: queued,
      onSend: onSend,
      features: features,
      xfile: xfile,
      caption: caption,
      inReplyTo: inReplyTo,
      effect: effect,
      maxUploadSize: maxUploadSize,
      instantTxid: instantTxid,
      threadRootEventId: threadRootEventId,
      threadLastEventId: threadLastEventId,
      onCompressStart: onCompressStart,
      onCompressEnd: onCompressEnd,
      onCaptionOnEvent: onCaptionOnEvent,
      videoPoster: videoPoster,
      onHandOver: () => handedOver = true,
    );
    // Sent: nothing needs the picked file's copy any more.
    releaseStaged(xfile);
    return sent;
  } catch (_) {
    // A file that fails before it is read for sending leaves no bubble
    // behind; after that prepareMediaForRoom, or the SDK's failed message,
    // owns it.
    final txid = instantTxid;
    if (txid != null && !handedOver) {
      try {
        await removeSendingBubble(room, txid);
      } catch (e, st) {
        Logs().w('Unable to remove the sending placeholder', e, st);
      }
    }
    rethrow;
  }
}

Future<({bool caption})> _sendOneBody({
  required Room room,
  required QueuedSend queued,
  required void Function() onSend,
  required RoomFeatures features,
  required XFile xfile,
  required Map<String, Object?>? caption,
  required Event? inReplyTo,
  required MessageEffect? effect,
  required int maxUploadSize,
  required String? instantTxid,
  required String? threadRootEventId,
  required String? threadLastEventId,
  required void Function() onCompressStart,
  required void Function() onCompressEnd,
  required void Function() onCaptionOnEvent,
  required Future<Uint8List?> Function(String path)? videoPoster,
  required void Function() onHandOver,
}) async {
  // A picked file still being copied is waited for here, not in the
  // composer: sending does not block and nothing staged is lost.
  xfile = await resolveStaged(xfile);
  final mimeType = xfile.mimeType ?? lookupMimeType(xfile.path);
  Logs().w(
    '[media] send: picked mime ${xfile.mimeType} (guessed from the path: '
    '${lookupMimeType(xfile.path)}), upload limit $maxUploadSize',
  );
  final isMobileVideo =
      PlatformInfos.isMobile &&
      mimeType != null &&
      mimeType.startsWith('video');

  final MatrixFile file;
  MatrixImageFile? thumbnail;
  if (isMobileVideo) {
    thumbnail = await xfile.getVideoThumbnail();
    file = await xfile.getVideoInfo(compress: false);
  } else {
    file = MatrixFile(
      bytes: await xfile.readAsBytes(),
      name: xfile.name,
      mimeType: mimeType,
    ).detectFileType;
    // Elsewhere a video's first frame, which the composer already made for
    // its preview, goes as its thumbnail: without one its bubble, here and
    // in every other client, has only a blur hash to show.
    if (file is MatrixVideoFile && videoPoster != null) {
      final frame = await videoPoster(xfile.path);
      if (frame != null) {
        thumbnail = await videoThumbnailFile(frame, xfile.name);
      }
    }
  }

  // From here prepareMediaForRoom and the checks after it take the
  // bubble down when the file is not sent.
  onHandOver();
  final prepared = await prepareMediaForRoom(
    room: room,
    features: features,
    file: file,
    thumbnail: thumbnail,
    hasCaption: caption != null,
    sourcePath: PlatformInfos.isWeb ? null : xfile.path,
    txid: queued.txid,
    placeholderShown: instantTxid != null,
    convertVideo: canTranscodeVideo
        ? () => _oneVideoAtATime(() async {
            onCompressStart();
            try {
              return await xfile.getVideoInfo(compress: true);
            } finally {
              onCompressEnd();
            }
          })
        : null,
  );
  final adapted = prepared.adapted;
  Logs().w(
    '[media] send: prepared ${adapted.file.runtimeType} '
    '${adapted.file.bytes.length} bytes (${adapted.file.mimeType})',
  );

  if (adapted.file.bytes.length > maxUploadSize) {
    Logs().w(
      '[media] send: rejecting, ${adapted.file.bytes.length} bytes over the '
      'server upload limit $maxUploadSize',
    );
    await prepared.discard(room);
    throw FileTooBigMatrixException(adapted.file.bytes.length, maxUploadSize);
  }
  await fillImageSize(adapted.file);

  final captioned = caption != null && !adapted.captionSeparately;
  final content = adapted.mergeExtraContent({
    if (captioned) ...{
      for (final MapEntry(:key, :value) in caption.entries)
        if (key != 'msgtype') key: value,
    },
    if (effect != null) messageEffectKey: effect.id,
  });
  Future<String?> send(AdaptedMedia media) {
    final txid = prepared.txid;
    primeLocalMediaPreview(
      room: room,
      txid: txid,
      file: media.file,
      thumbnail: media.thumbnail,
    );
    return room.sendFileEvent(
      media.file,
      txid: txid,
      thumbnail: media.thumbnail,
      inReplyTo: inReplyTo,
      extraContent: content == null || content.isEmpty ? null : content,
      threadRootEventId: threadRootEventId,
      threadLastEventId: threadLastEventId,
    );
  }

  // Once more after the delay the server asks for when it is rate limited.
  Future<String?> sendPaced(AdaptedMedia media) async {
    try {
      return await send(media);
    } on MatrixException catch (e) {
      final retryAfterMs = e.retryAfterMs;
      if (e.error != MatrixError.M_LIMIT_EXCEEDED || retryAfterMs == null) {
        rethrow;
      }
      await Future.delayed(Duration(milliseconds: retryAfterMs + 1000));
      return await send(media);
    }
  }

  // Ready. It uploads now, ahead of its turn, and its event goes once
  // everything sent before it in its cluster has (see SendQueue).
  final queue = SendQueue.of(room);
  if (queued.outcome == SendOutcome.cancelled || queued.cancelRequested) {
    // Cancelled while it was made ready.
    await prepared.discard(room);
    queue.finish(queued, SendOutcome.cancelled);
    return (caption: captioned);
  }
  // An earlier message of its cluster failed on the connection: this one
  // fails with it, unsent, for the cluster to be tried again in order.
  Future<({bool caption})> failWithCluster() async {
    await parkUnsentFile(
      room,
      prepared.txid,
      adapted.file,
      thumbnail: adapted.thumbnail,
      inReplyTo: inReplyTo,
      extraContent: content,
    );
    queue.finish(queued, SendOutcome.failedTemporarily);
    if (captioned) onCaptionOnEvent();
    return (caption: captioned);
  }

  if (queued.turnNow == SendTurn.clusterFailed) return failWithCluster();
  onSend();
  final uploadStarted = DateTime.now();
  String? eventId;

  if (captioned) onCaptionOnEvent();
  try {
    try {
      eventId = await runAheadOfTurn(queued, () => sendPaced(adapted));
    } on SendHeldException {
      rethrow;
    } on MatrixException catch (e) {
      if (e.error != MatrixError.M_TOO_LARGE) rethrow;
      Logs().w(
        '[media] send: the server refused ${adapted.file.bytes.length} bytes '
        'as too large, under the $maxUploadSize it advertises',
      );
      final smaller = await shrinkRefusedUpload(
        room: room,
        features: features,
        adapted: adapted,
        txid: prepared.txid,
        sourcePath: identical(adapted.file, file) && !PlatformInfos.isWeb
            ? xfile.path
            : null,
      );
      try {
        eventId = await runAheadOfTurn(queued, () => sendPaced(smaller));
      } on SendHeldException {
        rethrow;
      } on MatrixException catch (e) {
        if (e.error != MatrixError.M_TOO_LARGE) rethrow;
        Logs().w(
          '[media] send: refused again at ${smaller.file.bytes.length} bytes',
        );
        throw UploadRefusedAsTooLargeException.by(
          room.client,
          smaller.file.bytes.length,
        );
      }
    }
  } on SendHeldException catch (e) {
    // Uploaded, and held back from being sent (SeamClient.uploadContent).
    releaseSendingPlaceholder(room, prepared.txid);
    if (e.turn == SendTurn.clusterFailed) return failWithCluster();
    // Cancelled before or while it uploaded: the SDK left it failed.
    await removeSendingBubble(room, prepared.txid);
    releaseLocalMediaPreview(room: room, txid: prepared.txid);
    queue.finish(queued, SendOutcome.cancelled);
    return (caption: captioned);
  } finally {
    // The SDK's own send ended, sent or failed.
    releaseSendingPlaceholder(room, prepared.txid);
  }
  queue.finish(
    queued,
    eventId != null
        ? SendOutcome.sent
        : outcomeOfUnsent(
            room.client,
            DateTime.now().difference(queued.sendingSince ?? uploadStarted),
          ),
  );
  await settleCancelRequest(room, queued, eventId);
  releaseLocalMediaPreview(room: room, txid: prepared.txid);
  return (caption: captioned);
}

extension on ScaffoldMessengerState {
  /// A persistent snackbar with a small spinner, matching the one
  /// `SendFileDialog` shows while a video is converted.
  void showLoadingSnackBar(String title) => showSnackBar(
    SnackBar(
      showCloseIcon: false,
      persist: true,
      content: Row(
        spacing: 8,
        children: [
          Expanded(child: Text(title, overflow: .ellipsis, maxLines: 1)),
          SizedBox.square(
            dimension: 16,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: Theme.of(context).colorScheme.onInverseSurface,
            ),
          ),
        ],
      ),
    ),
  );
}

/// The picture the composer's tile for [file] already holds: a picked
/// video's or photo's thumbnail, or a video's first frame once its tile
/// read it. Null when the tile has none yet.
Uint8List? stagedFrameOf(XFile file) => file is StagedFrame
    ? (file as StagedFrame).frame
    : VideoPoster.peek(file.path);

/// Puts a sending bubble in the timeline for each picture and video of
/// [files], in order, under the transaction ID [txids] holds for it, and
/// returns the files that have one, and whether the last one shows the
/// caption. A file whose bubble could not be shown has none and sends as it
/// always did.
Future<({Map<XFile, String> bubbles, bool captionShown})> _showInstantBubbles(
  Room room,
  List<XFile> files,
  List<String> txids,
  Uint8List? Function(XFile file) frameOf, {
  Map<String, Object?>? caption,
}) async {
  final bubbles = Map<XFile, String>.identity();
  var captionShown = false;
  for (final (index, file) in files.indexed) {
    final mimeType = file.mimeType ?? lookupMimeType(file.name) ?? '';
    final msgType = mimeType.startsWith('video/')
        ? MessageTypes.Video
        : mimeType.startsWith('image/')
        ? MessageTypes.Image
        : null;
    if (msgType == null) continue;
    final txid = txids[index];
    try {
      final frame = frameOf(file);
      final size = frame == null ? null : await encodedImageSize(frame);
      // The caption goes on the last file, where the room takes one on a
      // file (else it follows as a message of its own).
      final shownCaption =
          file == files.last &&
              !captionNeedsOwnMessage(
                RoomFeatures.of(room),
                msgType: msgType == MessageTypes.Video
                    ? CapabilityMsgType.video
                    : CapabilityMsgType.image,
                hasCaption: caption != null,
              )
          ? caption
          : null;
      await showSendingBubble(
        room,
        txid,
        InstantPlaceholder(
          msgType: msgType,
          mimeType: mimeType,
          name: file.name,
          frame: frame,
          width: size?.width,
          height: size?.height,
          caption: shownCaption,
        ),
      );
      bubbles[file] = txid;
      if (shownCaption != null) captionShown = true;
    } catch (e, s) {
      Logs().w('Unable to show the sending bubble', e, s);
    }
  }
  return (bubbles: bubbles, captionShown: captionShown);
}
