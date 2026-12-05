import 'package:fluffychat/utils/matrix_link_route.dart';
import 'package:flutter_test/flutter_test.dart';

const _room = '!riGcyRPPlKFYoQekMq:d.graysons.network';
const _alias = '#seam:d.graysons.network';

String? _route(
  String url, {
  Map<String, String> dms = const {'@bob:d.graysons.network': '!dm:x'},
}) => matrixToRoute(
  url,
  roomIdOf: (id) => switch (id) {
    _room => _room,
    _alias => _room,
    _ => null,
  },
  directChatOf: (id) => dms[id],
);

void main() {
  test('a joined room id opens that room', () {
    expect(_route('https://matrix.to/#/$_room'), '/rooms/$_room');
  });

  test('a joined room alias opens the room it points to', () {
    expect(_route('https://matrix.to/#/$_alias'), '/rooms/$_room');
  });

  test('an event link opens the room at the event', () {
    final route = _route(
      'https://matrix.to/#/$_room/\$ev123:d.graysons.network',
    );
    final uri = Uri.parse(route!);
    expect(uri.path, '/rooms/$_room');
    expect(uri.queryParameters['event'], '\$ev123:d.graysons.network');
  });

  test('a via query does not change the room', () {
    expect(
      _route('https://matrix.to/#/$_room?via=d.graysons.network'),
      '/rooms/$_room',
    );
  });

  test('a user with a direct chat opens that chat', () {
    expect(
      _route('https://matrix.to/#/@bob:d.graysons.network'),
      '/rooms/!dm:x',
    );
  });

  test('unknown targets have no route', () {
    expect(_route('https://matrix.to/#/!other:x.org'), isNull);
    expect(_route('https://matrix.to/#/@eve:x.org'), isNull);
    expect(_route('https://matrix.to/#/'), isNull);
    expect(_route('https://example.com/#/$_room'), isNull);
  });
}
