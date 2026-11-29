// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:math';

import 'package:fluffychat/utils/media_browser/media_browser_source.dart';
import 'package:fluffychat/utils/media_browser/media_merge.dart';
import 'package:flutter_test/flutter_test.dart';

MediaItem _item(String id, int ts, {String room = '!a:x'}) => MediaItem(
  eventId: id,
  roomId: room,
  kind: MediaKind.image,
  sentAt: DateTime.fromMillisecondsSinceEpoch(ts),
  senderId: '@a:x',
);

List<String> _ids(List<MediaItem> items) => [
  for (final item in items) item.eventId,
];

void main() {
  test('interleaves the channels by time, newest first', () {
    final merged = mergeNewestFirst([
      [_item('a9', 9), _item('a5', 5), _item('a1', 1)],
      [_item('b8', 8, room: '!b:x'), _item('b2', 2, room: '!b:x')],
      [_item('c7', 7, room: '!c:x'), _item('c6', 6, room: '!c:x')],
    ]);
    expect(_ids(merged), ['a9', 'b8', 'c7', 'c6', 'a5', 'b2', 'a1']);
  });

  test('orders items of the same millisecond the same way every time', () {
    final a = [_item('a', 5)];
    final b = [_item('b', 5, room: '!b:x')];
    expect(_ids(mergeNewestFirst([a, b])), ['b', 'a']);
    expect(_ids(mergeNewestFirst([b, a])), ['b', 'a']);
  });

  test('lists an item that two channels hold once', () {
    final merged = mergeNewestFirst([
      [_item('x9', 9), _item('same', 5), _item('x1', 1)],
      [_item('y7', 7), _item('same', 5), _item('y2', 2)],
    ]);
    expect(_ids(merged), ['x9', 'y7', 'same', 'y2', 'x1']);
  });

  test('keeps items with one event ID in different rooms apart', () {
    final merged = mergeNewestFirst([
      [_item('same', 5)],
      [_item('same', 5, room: '!b:x')],
    ]);
    expect(merged, hasLength(2));
  });

  test('stops at the horizon', () {
    final merged = mergeNewestFirst([
      [_item('a9', 9), _item('a5', 5), _item('a1', 1)],
      [_item('b8', 8, room: '!b:x'), _item('b2', 2, room: '!b:x')],
    ], horizon: 5);
    expect(_ids(merged), ['a9', 'b8', 'a5']);
  });

  test('handles empty and single channels', () {
    expect(mergeNewestFirst([]), isEmpty);
    expect(mergeNewestFirst([[], []]), isEmpty);
    final only = [_item('a', 1)];
    expect(mergeNewestFirst([[], only]), same(only));
    expect(mergeNewestFirst([only], horizon: 2), isEmpty);
  });

  test('matches a plain sort on random input', () {
    final random = Random(7);
    final channels = [
      for (var c = 0; c < 5; c++)
        [
          for (var i = 0; i < 300; i++)
            _item('c${c}_$i', random.nextInt(5000), room: '!$c:x'),
        ]..sort(compareNewestFirst),
    ];
    final expected = [for (final channel in channels) ...channel]
      ..sort(compareNewestFirst);
    expect(_ids(mergeNewestFirst(channels)), _ids(expected));
  });
}
