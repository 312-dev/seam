// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:collection';
import 'dart:typed_data';

/// The downloaded bytes [MxcImage] keeps, by cache name and key, capped at
/// [maxBytes] and [maxEntries]. Past either, the items used longest ago go
/// first, so only an image not shown for a long while loads again.
///
/// An image on screen keeps the bytes it drew in its own state, so letting
/// them go here never blanks it.
class MxcImageByteCache {
  final int maxBytes;
  final int maxEntries;

  MxcImageByteCache({required this.maxBytes, required this.maxEntries});

  /// Least recently used first.
  final LinkedHashMap<(String, String), Uint8List> _entries = LinkedHashMap();

  int _bytes = 0;

  /// The bytes held, for tests and the log.
  int get bytes => _bytes;

  int get length => _entries.length;

  /// The bytes under [name] and [key], which counts as a use.
  Uint8List? get(String name, String key) {
    final entryKey = (name, key);
    final data = _entries.remove(entryKey);
    if (data != null) _entries[entryKey] = data;
    return data;
  }

  bool contains(String name, String key) => _entries.containsKey((name, key));

  void put(String name, String key, Uint8List data) {
    final entryKey = (name, key);
    final previous = _entries.remove(entryKey);
    if (previous != null) _bytes -= previous.lengthInBytes;
    _entries[entryKey] = data;
    _bytes += data.lengthInBytes;
    // The newest item stays even when it alone is over the cap.
    while ((_bytes > maxBytes || _entries.length > maxEntries) &&
        _entries.length > 1) {
      final oldest = _entries.keys.first;
      _bytes -= _entries.remove(oldest)!.lengthInBytes;
    }
  }

  /// Forgets everything under [name].
  void removeName(String name) => _entries.removeWhere((entryKey, data) {
    if (entryKey.$1 != name) return false;
    _bytes -= data.lengthInBytes;
    return true;
  });
}
