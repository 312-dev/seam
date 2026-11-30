import 'dart:typed_data';

import 'package:fluffychat/widgets/mxc_image_byte_cache.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Uint8List bytes(int n) => Uint8List(n);

  test('a pinned entry survives eviction and removeName, then goes', () {
    final cache = MxcImageByteCache(maxBytes: 100, maxEntries: 10);
    cache.put('r', 'sending', bytes(60));
    cache.pin('r', 'sending');
    cache.put('r', 'a', bytes(60));
    cache.put('r', 'b', bytes(60));
    expect(cache.contains('r', 'sending'), isTrue);
    expect(cache.contains('r', 'a'), isFalse);
    cache.removeName('r');
    expect(cache.contains('r', 'sending'), isTrue);
    cache.unpin('r', 'sending');
    cache.removeName('r');
    expect(cache.contains('r', 'sending'), isFalse);
    expect(cache.bytes, 0);
  });

  test('pins are bounded', () {
    final cache = MxcImageByteCache(
      maxBytes: 1000,
      maxEntries: 100,
      maxPinned: 2,
    );
    for (final key in ['a', 'b', 'c']) {
      cache.put('r', key, bytes(1));
      cache.pin('r', key);
    }
    expect(cache.pinnedCount, 2);
    expect(cache.isPinned('r', 'a'), isFalse);
  });
}
