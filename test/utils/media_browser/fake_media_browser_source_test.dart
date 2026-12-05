// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/utils/media_browser/fake_media_browser_source.dart';
import 'package:fluffychat/utils/media_browser/media_browser_source.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('pages like a real source', () async {
    final source = FakeMediaBrowserSource.sample(images: 130);
    final images = source.items(MediaKind.image);
    expect(images.value, isEmpty);
    expect(source.knownCount(MediaKind.image), isNull);

    await source.loadMore(MediaKind.image);
    expect(images.value, hasLength(60));
    expect(source.hasMore(MediaKind.image), isTrue);
    await source.loadMore(MediaKind.image);
    await source.loadMore(MediaKind.image);
    expect(images.value, hasLength(130));
    expect(source.hasMore(MediaKind.image), isFalse);
    expect(source.knownCount(MediaKind.image), 130);
    expect(source.loadMoreCalls[MediaKind.image], 3);

    final times = [for (final item in images.value) item.sentAt];
    expect(times, [...times]..sort((a, b) => b.compareTo(a)));
    source.dispose();
    expect(source.disposed, isTrue);
  });

  test('fails on request and searches every kind', () async {
    final source = FakeMediaBrowserSource.sample()
      ..failing.add(MediaKind.video);
    await expectLater(source.loadMore(MediaKind.video), throwsStateError);
    source.failing.clear();
    await source.loadMore(MediaKind.video);
    expect(source.items(MediaKind.video).value, hasLength(12));

    final found = await source.search('example page');
    expect(found, isNotEmpty);
    expect(found.map((item) => item.kind), everyElement(MediaKind.link));
    expect(await source.search(''), isEmpty);
  });
}
