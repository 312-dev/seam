// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:async/async.dart' as async;
import 'package:fluffychat/utils/download_progress.dart';
import 'package:fluffychat/utils/localized_exception_extension.dart';
import 'package:fluffychat/utils/size_string.dart';
import 'package:fluffychat/widgets/future_loading_dialog.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import 'matrix_file_extension.dart';

extension LocalizedBody on Event {
  Future<async.Result<MatrixFile?>> _getFile(BuildContext context) =>
      showFutureLoadingDialog(
        context: context,
        futureWithProgress: (onProgress) {
          final fileSize = infoMap['size'] is int
              ? infoMap['size'] as int
              : null;
          return downloadAndDecryptAttachment(
            onDownloadProgress: fileSize == null
                ? null
                : (bytes) => onProgress(bytes / fileSize),
          );
        },
      );

  Future<void> saveFile(BuildContext context) async {
    final matrixFile = await _getFile(context);
    if (!context.mounted) return;

    matrixFile.result?.save(context);
  }

  /// Saves the file like [saveFile], but shows the download's progress on the
  /// control that asked for it instead of in a dialog: that control watches
  /// [DownloadProgressHub.saveKey]. A call while this file is already being
  /// saved does nothing. A download that fails ends with a snack bar.
  ///
  /// The save and its snack bar go through the app's [ScaffoldMessenger],
  /// taken before the download, so they finish when the control, its page or
  /// the viewer is gone by then (the user left, or a list recycled the row).
  Future<void> saveFileWithProgress(BuildContext context) async {
    final hub = DownloadProgressHub.shared;
    final key = DownloadProgressHub.saveKey(this);
    if (hub.isActive(key)) return;
    final messenger = ScaffoldMessenger.of(context);
    final MatrixFile file;
    try {
      file = await hub.track(
        key,
        total: infoMap.tryGet<int>('size'),
        body: (report) => downloadAndDecryptAttachment(
          onDownloadProgress: report,
        ),
      );
    } catch (e) {
      if (!messenger.mounted) return;
      messenger.showSnackBar(
        SnackBar(content: Text(e.toLocalizedString(messenger.context))),
      );
      return;
    }
    if (!messenger.mounted) return;
    await file.saveWith(messenger);
  }

  /// Whether the message's own bubble has a control that shows the progress
  /// of [saveFileWithProgress]: the download button of a file and the play
  /// button of a video.
  bool get showsSaveProgressOnBubble =>
      messageType == MessageTypes.File || messageType == MessageTypes.Video;

  /// Saves the file for a menu that closes at once: with its progress on the
  /// message's bubble where the bubble has a control for it, else in a
  /// dialog.
  Future<void> saveFileFromMenu(BuildContext context) =>
      showsSaveProgressOnBubble
      ? saveFileWithProgress(context)
      : saveFile(context);

  Future<void> shareFile(BuildContext context) async {
    final matrixFile = await _getFile(context);
    if (!context.mounted) return;

    matrixFile.result?.share(context);
  }

  bool get isAttachmentSmallEnough =>
      infoMap['size'] is int &&
      (infoMap['size'] as int) < room.client.database.maxFileSize;

  bool get isThumbnailSmallEnough =>
      thumbnailInfoMap['size'] is int &&
      (thumbnailInfoMap['size'] as int) < room.client.database.maxFileSize;

  bool get showThumbnail =>
      [
        MessageTypes.Image,
        MessageTypes.Sticker,
        MessageTypes.Video,
      ].contains(messageType) &&
      (kIsWeb ||
          isAttachmentSmallEnough ||
          isThumbnailSmallEnough ||
          (content['url'] is String));

  String? get sizeString => content
      .tryGetMap<String, Object?>('info')
      ?.tryGet<int>('size')
      ?.sizeString;
}
