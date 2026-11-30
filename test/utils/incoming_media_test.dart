import 'package:fluffychat/utils/incoming_media.dart';
import 'package:fluffychat/utils/share_items.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:receive_sharing_intent/receive_sharing_intent.dart';

void main() {
  test('an unreadable item is skipped and flagged, the rest are kept', () {
    final media = incomingMediaItems([
      SharedMediaFile(
        path: 'content://media/external/video/media/7919',
        type: SharedMediaType.error,
      ),
      SharedMediaFile(
        path: '/cache/a.png',
        type: SharedMediaType.image,
        mimeType: 'image/png',
      ),
      SharedMediaFile(path: 'hello', type: SharedMediaType.text),
    ]);
    expect(media.hadUnreadable, isTrue);
    expect(media.items, hasLength(2));
    expect(media.items[0], isA<FileShareItem>());
    expect((media.items[1] as TextShareItem).value, 'hello');
  });

  test('only unreadable items leaves nothing to share', () {
    final media = incomingMediaItems([
      SharedMediaFile(path: 'content://x', type: SharedMediaType.error),
    ]);
    expect(media.items, isEmpty);
    expect(media.hadUnreadable, isTrue);
  });

  test('the error type parses from the plugin JSON', () {
    final file = SharedMediaFile.fromMap({
      'path': 'content://media/external/video/media/7919',
      'type': 'error',
    });
    expect(file.type, SharedMediaType.error);
  });

  test('readable items raise no flag', () {
    final media = incomingMediaItems([
      SharedMediaFile(path: 'https://x.test', type: SharedMediaType.url),
    ]);
    expect(media.hadUnreadable, isFalse);
    expect(media.items, hasLength(1));
  });

  test('a matrix.to link the app was opened with is not shared text', () {
    final media = incomingMediaItems([
      SharedMediaFile(
        path: 'https://matrix.to/#/!riGcyRPPlKFYoQekMq:d.graysons.network',
        type: SharedMediaType.url,
      ),
    ]);
    expect(media.items, isEmpty);
    expect(media.matrixLinks, [
      'https://matrix.to/#/!riGcyRPPlKFYoQekMq:d.graysons.network',
    ]);
  });
}
