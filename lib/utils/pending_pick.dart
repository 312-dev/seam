// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:cross_file/cross_file.dart';
import 'package:fluffychat/utils/early_media_picker.dart';
import 'package:fluffychat/utils/staged_frame.dart';
import 'package:flutter/foundation.dart';
import 'package:mime/mime.dart';

/// A photo or video chosen in the gallery whose copy into the cache is
/// still running. The composer stages it at once, showing [frame] with
/// [progress]; sending it waits for [ready], which answers the copied file
/// as an [XFile].
///
/// Until it is ready [path] is empty and reads give the frame, so nothing
/// that handles a staged file reads the original before the copy is done.
class PendingPickFile extends XFile implements StagedFrame {
  final PickedMedia media;
  final EarlyMediaPicker _picker;

  /// How much of the copy is done, 0 to 1; null while the size is unknown.
  final ValueNotifier<double?> progress = ValueNotifier(null);

  /// The picture the tile shows, once the platform has made it.
  final ValueNotifier<Uint8List?> frameNotifier = ValueNotifier(null);

  final Completer<XFile> _ready = Completer<XFile>();
  XFile? _copy;
  bool _cancelled = false;

  PendingPickFile(this.media, this._picker)
    : super(
        media.uri,
        mimeType: media.mimeType ?? lookupMimeType(media.name ?? ''),
      );

  /// Reads the thumbnail and starts the copy.
  void start() {
    unawaited(
      _picker.thumbnail(media).then((thumbnail) {
        if (thumbnail != null && !_cancelled) {
          frameNotifier.value = thumbnail.bytes;
        }
      }),
    );
    unawaited(
      _picker
          .copy(
            media,
            onProgress: (copied, total) => progress.value = total == null
                ? null
                : (copied / total).clamp(0.0, 1.0),
          )
          .then(
            (path) {
              final copy = XFile(path, mimeType: mimeType);
              _copy = copy;
              progress.value = 1;
              if (!_ready.isCompleted) _ready.complete(copy);
            },
            onError: (Object e, StackTrace s) {
              if (!_ready.isCompleted) _ready.completeError(e, s);
            },
          ),
    );
    // A copy nobody waits for (the chip was removed) is not an error.
    _ready.future.ignore();
  }

  /// The copied file; fails with [PickCancelled] or [PickCopyFailed].
  Future<XFile> get ready => _ready.future;

  bool get isReady => _copy != null;

  bool get failed => _ready.isCompleted && _copy == null && !_cancelled;

  /// Stops the copy and deletes what it wrote.
  void cancel() {
    if (_cancelled || isReady) return;
    _cancelled = true;
    unawaited(_picker.cancel(media));
    if (!_ready.isCompleted) _ready.completeError(const PickCancelled());
  }

  @override
  Uint8List? get frame => frameNotifier.value;

  @override
  String get path => _copy?.path ?? '';

  @override
  String get name => _copy?.name ?? media.name ?? 'file';

  @override
  Future<int> length() async => _copy?.length() ?? media.size ?? 0;

  @override
  Future<Uint8List> readAsBytes() async {
    final copy = _copy;
    if (copy != null) return copy.readAsBytes();
    final frame = frameNotifier.value;
    if (frame == null) throw StateError('The picked file is still copying.');
    return frame;
  }

  @override
  Stream<Uint8List> openRead([int? start, int? end]) {
    final copy = _copy;
    if (copy == null) throw StateError('The picked file is still copying.');
    return copy.openRead(start, end);
  }
}

/// [file] once it can be read: a picked file waits for its copy, any other
/// is ready.
Future<XFile> resolveStaged(XFile file) =>
    file is PendingPickFile ? file.ready : Future.value(file);

/// Cancels the copy of [file] if it is one that is still running.
void cancelStaged(XFile file) {
  if (file is PendingPickFile) file.cancel();
}
