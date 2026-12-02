import 'dart:async';
import 'dart:typed_data';

import 'package:fluffychat/utils/early_media_picker.dart';

/// A picker whose copies finish when the test says so.
class FakeEarlyMediaPicker extends EarlyMediaPicker {
  FakeEarlyMediaPicker({this.picks = const [], this.frame});

  List<PickedMedia> picks;
  List<PickedMedia> lost = [];

  /// When set, `pick` answers once the test completes it, as the platform
  /// does once the user taps Done; otherwise it answers [picks] at once.
  Completer<List<PickedMedia>>? answer;

  /// The chat the lost pick was opened for.
  String? lostOwner;

  /// The owners `pick` and `takeLost` were called with.
  final pickOwners = <String>[];
  final takeLostOwners = <String>[];

  /// The thumbnail every item gets; none when null.
  final Uint8List? frame;

  final copies = <String, Completer<String>>{};
  final progress = <String, void Function(int, int?)>{};
  final cancelled = <String>[];

  @override
  Future<List<PickedMedia>?> pick({required String owner}) async {
    pickOwners.add(owner);
    return answer?.future ?? picks;
  }

  /// As the platform does: only the chat that opened the picker gets the
  /// lost pick, and any ask drops it.
  @override
  Future<List<PickedMedia>> takeLost({required String owner}) async {
    takeLostOwners.add(owner);
    final taken = lostOwner == null || lostOwner == owner
        ? lost
        : <PickedMedia>[];
    lost = [];
    lostOwner = null;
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
    final copy = copies[media.id];
    if (copy != null && !copy.isCompleted) {
      copy.completeError(const PickCancelled());
    }
  }

  void finish(String id, String path) => copies[id]!.complete(path);

  void fail(String id) => copies[id]!.completeError(const PickCopyFailed('x'));
}
