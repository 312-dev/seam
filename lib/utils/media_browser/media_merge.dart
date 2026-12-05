// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'media_browser_source.dart';

/// Orders items newest first. Items sent in the same millisecond are
/// ordered by ID, so the order of a list never depends on where its items
/// came from.
int compareNewestFirst(MediaItem a, MediaItem b) {
  final byTime = b.sentAt.compareTo(a.sentAt);
  return byTime != 0 ? byTime : b.id.compareTo(a.id);
}

/// Merges [sources], each ordered by [compareNewestFirst], into one list in
/// that order.
///
/// Only items sent at or after [horizon] (milliseconds since the epoch) are
/// taken, so the merge stops as soon as every source has reached it. An
/// item that is in more than one source is taken once.
///
/// This is a k-way merge that picks the newest head by comparing the heads
/// of all sources: O(n * k) comparisons for n items taken from k sources
/// and one allocation, the result. A linked chat has a handful of channels,
/// and for that few sources comparing the heads is faster than keeping them
/// in a heap.
List<MediaItem> mergeNewestFirst(
  List<List<MediaItem>> sources, {
  int? horizon,
}) {
  final live = [
    for (final source in sources)
      if (source.isNotEmpty) source,
  ];
  if (live.isEmpty) return const [];
  if (live.length == 1 && horizon == null) return live.single;

  final positions = List<int>.filled(live.length, 0);
  final merged = <MediaItem>[];
  MediaItem? last;
  while (true) {
    MediaItem? best;
    var bestSource = -1;
    for (var i = 0; i < live.length; i++) {
      final position = positions[i];
      if (position >= live[i].length) continue;
      final head = live[i][position];
      if (best == null || compareNewestFirst(head, best) < 0) {
        best = head;
        bestSource = i;
      }
    }
    if (best == null) break;
    if (horizon != null && best.sentAt.millisecondsSinceEpoch < horizon) break;
    positions[bestSource]++;
    // Equal items sort next to each other, so the one before is the only
    // one a duplicate can be.
    if (last != null && last == best) continue;
    merged.add(best);
    last = best;
  }
  return merged;
}
