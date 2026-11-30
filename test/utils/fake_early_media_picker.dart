import 'dart:async';
import 'dart:typed_data';

import 'package:fluffychat/utils/early_media_picker.dart';

/// A picker whose copies finish when the test says so.
class FakeEarlyMediaPicker extends EarlyMediaPicker {
  FakeEarlyMediaPicker({this.picks = const [], this.frame});

  List<PickedMedia> picks;
  List<PickedMedia> lost = [];

  /// The thumbnail every item gets; none when null.
  final Uint8List? frame;

  final copies = <String, Completer<String>>{};
  final progress = <String, void Function(int, int?)>{};
  final cancelled = <String>[];

  @override
  Future<List<PickedMedia>?> pick() async => picks;

  @override
  Future<List<PickedMedia>> takeLost() async {
    final taken = lost;
    lost = [];
    return taken;
  }

  @override
  Future<PickedThumbnail?> thumbnail(PickedMedia media) async =>
      frame == null ? null : PickedThumbnail(frame!, 1, 1);

  @override
  Future<String> copy(
    PickedMedia media, {
    required void Function(int copied, int? total) onProgress,
  }) {
    progress[media.id] = onProgress;
    return (copies[media.id] = Completer<String>()).future;
  }

  @override
  Future<void> cancel(PickedMedia media) async {
    cancelled.add(media.id);
    copies[media.id]?.completeError(const PickCancelled());
  }

  void finish(String id, String path) => copies[id]!.complete(path);

  void fail(String id) => copies[id]!.completeError(const PickCopyFailed('x'));
}
