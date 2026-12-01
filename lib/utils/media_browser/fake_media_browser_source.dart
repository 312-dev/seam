// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart';
import 'package:matrix/matrix.dart' hide MediaKind;

import 'media_browser_source.dart';

/// A [MediaBrowserSource] over lists held in memory, for widget tests and
/// mockups: no client, no database, no network.
///
/// It pages like the real sources do. Nothing is listed until [loadMore] is
/// called, and each call reveals the next `pageSize` items of that kind.
class FakeMediaBrowserSource implements MediaBrowserSource {
  /// [all] holds every item the source will ever list, per kind, in any
  /// order. With [loadDelay] each [loadMore] takes that long, which lets a
  /// test see the loading state. A [loadMore] of a kind in [failing] throws
  /// [StateError] until the kind is taken out of the set.
  FakeMediaBrowserSource(
    Map<MediaKind, List<MediaItem>> all, {
    this.loadDelay = Duration.zero,
    Set<MediaKind>? failing,
    this.events = const {},
  }) : failing = failing ?? {},
       _all = {
         for (final MapEntry(:key, :value) in all.entries)
           key: [...value]..sort((a, b) => b.sentAt.compareTo(a.sentAt)),
       };

  /// [images] images, [videos] videos and so on, one a minute going back
  /// from [newest], spread over the rooms `!a:x` (iMessage), `!b:x`
  /// (WhatsApp) and `!c:x` (plain Matrix).
  factory FakeMediaBrowserSource.sample({
    int images = 120,
    int videos = 12,
    int links = 8,
    int files = 4,
    int audio = 3,
    int locations = 2,
    DateTime? newest,
    Duration loadDelay = Duration.zero,
  }) {
    final start = newest ?? DateTime(2026, 11, 28, 19, 40);
    const rooms = ['!a:x', '!b:x', '!c:x'];
    const networks = ['imessage', 'whatsapp', null];
    const senders = ['@alice:x', '@bob:x', '@me:x'];
    var minute = 0;
    MediaItem item(MediaKind kind, int i) {
      final at = start.subtract(Duration(minutes: minute++));
      final attachment = kind != MediaKind.link && kind != MediaKind.location;
      final extension = switch (kind) {
        MediaKind.image => 'jpg',
        MediaKind.video => 'mp4',
        MediaKind.audio => 'ogg',
        _ => 'pdf',
      };
      return MediaItem(
        eventId: '\$${kind.name}$i',
        roomId: rooms[i % 3],
        networkId: networks[i % 3],
        kind: kind,
        sentAt: at,
        senderId: senders[i % 3],
        mxc: attachment ? Uri.parse('mxc://x/${kind.name}$i') : null,
        thumbnailMxc: kind == MediaKind.image || kind == MediaKind.video
            ? Uri.parse('mxc://x/${kind.name}${i}_thumb')
            : null,
        width: kind == MediaKind.image || kind == MediaKind.video ? 1600 : null,
        height: kind == MediaKind.image || kind == MediaKind.video
            ? 1200
            : null,
        duration: kind == MediaKind.video || kind == MediaKind.audio
            ? Duration(seconds: 6 + i * 3)
            : null,
        url: switch (kind) {
          MediaKind.link => Uri.parse('https://site$i.example.com/page/$i'),
          MediaKind.location => Uri.parse('geo:41.88,-87.6$i'),
          _ => null,
        },
        title: switch (kind) {
          // Every other link has no preview, so no title.
          MediaKind.link => i.isEven ? 'Example page number $i' : null,
          MediaKind.location => 'Place $i',
          _ => null,
        },
        fileName: attachment ? '${kind.name}_$i.$extension' : null,
        sizeBytes: attachment ? 40000 + i * 1000 : null,
        mimeType: switch (kind) {
          MediaKind.image => 'image/jpeg',
          MediaKind.video => 'video/mp4',
          MediaKind.audio => 'audio/ogg',
          MediaKind.file => 'application/pdf',
          _ => null,
        },
      );
    }

    return FakeMediaBrowserSource({
      MediaKind.image: [for (var i = 0; i < images; i++) item(.image, i)],
      MediaKind.video: [for (var i = 0; i < videos; i++) item(.video, i)],
      MediaKind.link: [for (var i = 0; i < links; i++) item(.link, i)],
      MediaKind.file: [for (var i = 0; i < files; i++) item(.file, i)],
      MediaKind.audio: [for (var i = 0; i < audio; i++) item(.audio, i)],
      MediaKind.location: [
        for (var i = 0; i < locations; i++) item(.location, i),
      ],
    }, loadDelay: loadDelay);
  }

  final Map<MediaKind, List<MediaItem>> _all;
  final Duration loadDelay;

  /// The kinds whose [loadMore] throws.
  final Set<MediaKind> failing;

  /// What [eventFor] answers, by event ID.
  final Map<String, Event> events;

  /// How often [loadMore] was called, per kind.
  final Map<MediaKind, int> loadMoreCalls = {};

  bool disposed = false;

  final Map<MediaKind, ValueNotifier<List<MediaItem>>> _notifiers = {};
  final Map<MediaKind, Future<void>> _loading = {};

  ValueNotifier<List<MediaItem>> _notifier(MediaKind kind) =>
      _notifiers[kind] ??= ValueNotifier(const []);

  @override
  ValueListenable<List<MediaItem>> items(MediaKind kind) => _notifier(kind);

  @override
  bool hasMore(MediaKind kind) =>
      _notifier(kind).value.length < (_all[kind]?.length ?? 0);

  @override
  Future<void> loadMore(MediaKind kind, {int pageSize = 60}) {
    loadMoreCalls[kind] = (loadMoreCalls[kind] ?? 0) + 1;
    return _loading[kind] ??= _load(kind, pageSize).whenComplete(() {
      _loading.remove(kind);
    });
  }

  Future<void> _load(MediaKind kind, int pageSize) async {
    if (loadDelay > Duration.zero) await Future<void>.delayed(loadDelay);
    if (disposed) return;
    if (failing.contains(kind)) throw StateError('Loading $kind failed');
    final all = _all[kind] ?? const <MediaItem>[];
    final notifier = _notifier(kind);
    final shown = notifier.value.length;
    if (shown >= all.length) return;
    final end = shown + pageSize < all.length ? shown + pageSize : all.length;
    notifier.value = UnmodifiableListView(all.sublist(0, end));
  }

  @override
  int? knownCount(MediaKind kind) {
    final shown = _notifier(kind).value.length;
    if (shown == 0 && hasMore(kind)) return null;
    return shown;
  }

  @override
  Future<List<MediaItem>> search(String query) async {
    final words = query.toLowerCase().split(RegExp(r'\s+'))
      ..removeWhere((word) => word.isEmpty);
    if (words.isEmpty) return const [];
    bool matches(MediaItem item) {
      final text = [
        ?item.fileName,
        ?item.title,
        ?item.url?.toString(),
        ?item.caption,
      ].join('\n').toLowerCase();
      return words.every(text.contains);
    }

    return [
      for (final list in _all.values)
        for (final item in list)
          if (matches(item)) item,
    ]..sort((a, b) => b.sentAt.compareTo(a.sentAt));
  }

  @override
  Event? eventFor(MediaItem item) => events[item.eventId];

  @override
  void dispose() {
    disposed = true;
    for (final notifier in _notifiers.values) {
      notifier.dispose();
    }
  }
}
