// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:typed_data';

import 'package:fluffychat/widgets/mxc_image.dart';
import 'package:flutter_test/flutter_test.dart';

/// The downloaded image bytes stay within about 100 MB, and the images used
/// recently are the ones kept.
void main() {
  tearDown(() => MxcImage.clearCache(''));

  // An avatar thumbnail of about this size, as the chat list loads them.
  const itemSize = 64 * 1024;

  test('a long session of new images stays within the cap', () {
    final cache = MxcImage.byteCache;
    // Twice the cap's worth of avatars and wallpapers, none cleared by a
    // chat closing.
    for (var i = 0; i < 3200; i++) {
      MxcImage.prime(
        cacheName: '',
        cacheKey: 'avatar-$i',
        bytes: Uint8List(itemSize),
      );
    }
    // ignore: avoid_print
    print(
      'PERF image byte cache after 3200 x 64 KB: '
      '${(cache.bytes / (1 << 20)).toStringAsFixed(1)} MB in '
      '${cache.length} items',
    );
    expect(cache.bytes, lessThanOrEqualTo(100 * 1024 * 1024));
    // The first ones, unused since, went.
    expect(MxcImage.isCached('', 'avatar-0'), isFalse);
    expect(MxcImage.isCached('', 'avatar-3199'), isTrue);
  });

  test('an image used again is kept over older ones', () {
    final cache = MxcImage.byteCache;
    for (var i = 0; i < 3000; i++) {
      MxcImage.prime(cacheName: '', cacheKey: 'a$i', bytes: Uint8List(16));
    }
    // The chat list shows the first avatar again.
    expect(cache.get('', 'a0'), isNotNull);
    MxcImage.prime(cacheName: '', cacheKey: 'new', bytes: Uint8List(16));
    expect(cache.length, 3000);
    expect(MxcImage.isCached('', 'a0'), isTrue);
    expect(MxcImage.isCached('', 'a1'), isFalse);
  });

  test("a chat's cache is cleared on its own, the others kept", () {
    MxcImage.prime(cacheName: '!a:x', cacheKey: 'p', bytes: Uint8List(10));
    MxcImage.prime(cacheName: '!b:x', cacheKey: 'p', bytes: Uint8List(20));
    final before = MxcImage.byteCache.bytes;
    MxcImage.clearCache('!a:x');
    expect(MxcImage.isCached('!a:x', 'p'), isFalse);
    expect(MxcImage.isCached('!b:x', 'p'), isTrue);
    expect(MxcImage.byteCache.bytes, before - 10);
    MxcImage.clearCache('!b:x');
  });
}
