// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';

/// Where an outgoing photo, GIF or video is while it is made small enough
/// for its chat, by transaction ID: the sending ring on its bubble reads it
/// to show "Compressing" with the progress, then goes back to the upload
/// ring when [finish] runs.
abstract final class MediaSendProgress {
  static final _progress = <String, double>{};

  /// Notifies whenever any message's compression begins, advances or ends.
  /// Few media are compressing at once, so a bubble simply reads
  /// [progressOf] again on each change.
  static final Listenable changes = _Changes();

  /// The compression progress (0 to 1) of the message sent as [txid], or
  /// null while it is not compressing.
  static double? progressOf(String? txid) =>
      txid == null ? null : _progress[txid];

  /// Marks [txid] as compressing, at 0.
  static void begin(String txid) => _set(txid, 0);

  /// Sets the progress of [txid], 0 to 1, when it is compressing.
  static void update(String txid, double progress) {
    if (_progress.containsKey(txid)) _set(txid, progress.clamp(0.0, 1.0));
  }

  /// Ends compression for [txid]: its ring shows the upload from here.
  static void finish(String txid) {
    if (_progress.remove(txid) != null) (changes as _Changes).notify();
  }

  static void _set(String txid, double progress) {
    _progress[txid] = progress;
    (changes as _Changes).notify();
  }
}

class _Changes extends ChangeNotifier {
  void notify() => notifyListeners();
}
