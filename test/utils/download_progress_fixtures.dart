// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// The platform interface comes in with file_picker, which this fakes.
// ignore_for_file: depend_on_referenced_packages

import 'dart:async';
import 'dart:typed_data';

import 'package:file_picker_platform_interface/file_picker_platform_interface.dart';
import 'package:matrix/matrix.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

/// An attachment whose download waits for the test: it reports the bytes the
/// test feeds it with [emit] and ends when the test calls [finish] or
/// [fail].
class GatedDownloadEvent extends Event {
  final int? size;

  /// Downloads that asked for progress: the ones that save or play the file.
  /// A call without a progress callback (a thumbnail, the picture shown)
  /// returns at once and is not counted.
  var downloads = 0;
  final _gate = Completer<void>();
  void Function(int)? _report;

  GatedDownloadEvent({
    required String id,
    required Room room,
    this.size = 10000,
    String msgtype = MessageTypes.File,
    String body = 'report.pdf',
    Map<String, Object?> info = const {},
  }) : super(
         content: {
           'msgtype': msgtype,
           'body': body,
           'url': 'mxc://example.org/$id',
           'info': {'mimetype': 'application/pdf', 'size': ?size, ...info},
         },
         type: EventTypes.Message,
         eventId: '\$$id',
         senderId: '@test:fakeServer.notExisting',
         originServerTs: DateTime(2026, 11, 29),
         room: room,
       );

  @override
  Future<MatrixFile> downloadAndDecryptAttachment({
    bool getThumbnail = false,
    Future<Uint8List> Function(Uri)? downloadCallback,
    bool fromLocalStoreOnly = false,
    bool skipScanner = false,
    void Function(int)? onDownloadProgress,
  }) async {
    if (onDownloadProgress == null) {
      return MatrixFile(bytes: Uint8List(4), name: body);
    }
    downloads++;
    _report = onDownloadProgress;
    await _gate.future;
    return MatrixFile(bytes: Uint8List(4), name: body);
  }

  /// Completes once the download has begun, which is after the cache has
  /// looked for a stored file.
  Future<void> started() async {
    while (downloads == 0) {
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
  }

  /// The download has received [bytes] so far.
  void emit(int bytes) => _report?.call(bytes);

  void finish() {
    if (!_gate.isCompleted) _gate.complete();
  }

  void fail(Object error) {
    if (!_gate.isCompleted) _gate.completeError(error);
  }
}

/// Records what the app saves instead of opening a save dialog.
class RecordingFilePicker extends FilePickerPlatform
    with MockPlatformInterfaceMixin {
  final saved = <String>[];

  @override
  Future<Uri?> saveFile({
    String? dialogTitle,
    String? initialDirectory,
    String? fileName,
    Uint8List? bytes,
    String? mimeType,
    Function(FilePickerStatus)? onFileSaving,
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    saved.add(fileName ?? '');
    return Uri.file('/saved/${fileName ?? ''}');
  }
}
