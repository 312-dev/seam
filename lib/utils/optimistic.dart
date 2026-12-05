// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

/// How an optimistic change ended.
enum OptimisticResult {
  /// The server took it.
  sent,

  /// The server refused it, and it was put back.
  failed,

  /// It failed after a newer change to the same thing was made, which
  /// stands; nothing was put back.
  superseded,
}

/// Quick actions that show their result at once and send it behind it.
///
/// Each change is made locally first ([apply]'s `write`), so the screen
/// shows it on the next frame, then sent. Changes to the same thing, named
/// by a key, are sent one after another in the order they were made, so a
/// burst of toggles ends on the last one. The value the server is known to
/// hold is kept per key: when the newest change fails, the screen goes back
/// to it; when an older one fails after a newer one was made, the newer one
/// stands.
abstract final class Optimistic {
  static final _keys = <String, _Key<Object?>>{};
  static final _changes = StreamController<void>.broadcast(sync: true);

  /// Fires whenever a change is made or put back, for screens that rebuild
  /// on their own schedule otherwise (the chat list rebuilds on syncs).
  static Stream<void> get changes => _changes.stream;

  /// Whether a change to [key] is waiting for the server.
  static bool isPending(String key) => _keys.containsKey(key);

  /// Shows [value] for [key] at once through [write] and sends it with
  /// [send], which gets the value the server held before. [read] gives the
  /// value shown now, the first time [key] has a change under way.
  static Future<OptimisticResult> apply<T>({
    required String key,
    required T Function() read,
    required void Function(T value) write,
    required T value,
    required Future<void> Function(T before) send,
  }) async {
    final entry = _keys.putIfAbsent(key, () => _Key<T>(read())) as _Key<T>;
    final generation = ++entry.generation;
    write(value);
    _changes.add(null);
    final before = entry.tail;
    final done = Completer<void>();
    entry.tail = done.future;
    try {
      await before;
      await send(entry.confirmed);
      entry.confirmed = value;
      return OptimisticResult.sent;
    } catch (_) {
      if (entry.generation != generation) return OptimisticResult.superseded;
      write(entry.confirmed);
      _changes.add(null);
      return OptimisticResult.failed;
    } finally {
      done.complete();
      if (entry.generation == generation) _keys.remove(key);
    }
  }
}

class _Key<T> {
  /// The value the server is known to hold.
  T confirmed;

  /// Counts the changes made, so a change knows whether it is the newest.
  int generation = 0;

  /// Done when the last change sent so far is answered.
  Future<void>? tail;

  _Key(this.confirmed);
}
