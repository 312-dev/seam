// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/utils/background_push.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import '../pages/chat_list/chat_list_fakes.dart';

/// A homeserver that keeps the pushers it is given, as `/pushers/set` does.
class _PusherClient extends FakeChatListClient {
  _PusherClient(super.clientName, {required super.database});

  final pushers = <Pusher>[];
  var posted = 0;
  var deleted = 0;

  /// What the client knows as its device's name: null after an OIDC sign-in,
  /// which gives the device none.
  String? name;

  @override
  String? get deviceName => name;

  @override
  String? get deviceID => 'DEVICE';

  @override
  bool isLogged() => true;

  @override
  Future<List<Pusher>?> getPushers() async => [...pushers];

  @override
  Future<void> postPusher(Pusher pusher, {bool? append}) async {
    posted++;
    pushers
      ..removeWhere(
        (p) => p.appId == pusher.appId && p.pushkey == pusher.pushkey,
      )
      ..add(Pusher.fromJson({...pusher.toJson(), 'kind': 'http'}));
  }

  @override
  Future<void> deletePusher(PusherId pusher) async {
    deleted++;
    pushers.removeWhere(
      (p) => p.appId == pusher.appId && p.pushkey == pusher.pushkey,
    );
  }
}

/// The app sets its pusher up on every start. A start that finds the pusher
/// it set before has nothing to tell the homeserver.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _PusherClient client;

  setUp(() async {
    client = await setUpFakeChatList(
      'pusher setup',
      create: (name, database) => _PusherClient(name, database: database),
    );
  });

  tearDown(() => tearDownFakeChatList(client));

  Future<void> start() => BackgroundPush.clientOnly([client]).setupPusher(
    client: client,
    gatewayUrl: 'https://push.example/_matrix/push/v1/notify',
    token: 'token',
  );

  test('a second start leaves the pusher as it is', () async {
    // The name a password or SSO sign-in gives the device.
    client.name = PlatformInfos.appDisplayName;
    await start();
    await start();
    expect(client.posted, 1);
    expect(client.deleted, 0);
    expect(client.pushers, hasLength(1));
  });

  test('also for a device without a name, as after an OIDC sign-in', () async {
    client.name = null;
    await start();
    await start();
    expect(client.posted, 1);
    expect(client.deleted, 0);
    expect(client.pushers, hasLength(1));
  });

  test('also for a device the user renamed', () async {
    client.name = 'Kitchen iPad';
    await start();
    await start();
    expect(client.posted, 1);
    expect(client.deleted, 0);
  });

  test('a new token replaces the pusher', () async {
    await start();
    await BackgroundPush.clientOnly([client]).setupPusher(
      client: client,
      gatewayUrl: 'https://push.example/_matrix/push/v1/notify',
      token: 'other',
    );
    expect(client.posted, 2);
  });
}
