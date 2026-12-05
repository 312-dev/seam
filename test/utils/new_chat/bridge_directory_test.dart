// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

import 'dart:async';
import 'dart:convert';

import 'package:fake_async/fake_async.dart';
import 'package:fluffychat/utils/bridge_provisioning.dart';
import 'package:fluffychat/utils/new_chat/bridge_directory.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _xbox = BridgeInfo(
  name: 'xbox',
  networkId: 'xbox',
  displayName: 'Xbox',
  icon: null,
  loginId: 'login-xbox',
);

http.Response _json(int status, Object body) => http.Response(
  jsonEncode(body),
  status,
  headers: {'content-type': 'application/json'},
);

/// A client that holds every request until its abort trigger fires, then
/// fails it as an aborted request does.
class _HoldingClient extends http.BaseClient {
  final List<http.BaseRequest> requests = [];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    requests.add(request);
    final held = Completer<http.StreamedResponse>();
    if (request case http.Abortable(:final abortTrigger?)) {
      abortTrigger.whenComplete(
        () => held.completeError(http.RequestAbortedException(request.url)),
      );
    }
    return held.future;
  }
}

void main() {
  late List<http.Request> requests;

  BridgeDirectory directory(
    Future<http.Response> Function(http.Request) handler,
  ) => BridgeDirectory(
    BridgeProvisioning(
      httpClient: MockClient((request) {
        requests.add(request);
        return handler(request);
      }),
      homeserver: Uri.parse('https://matrix.example.com'),
      accessToken: 'token',
      userId: '@me:example.com',
    ),
  );

  setUp(() => requests = []);

  test('search posts the query and lists who the bridge found', () async {
    final found = await directory(
      (_) async => _json(200, {
        'results': [
          {
            'id': '2535400000000001',
            'name': 'runnerkid#777',
            'mxid': '@xbox_2535400000000001:example.com',
          },
        ],
      }),
    ).search(_xbox, 'runnerkid777');
    final request = requests.single;
    expect(request.method, 'POST');
    expect(
      request.url.path,
      '/_matrix/client/unstable/net.graysons.bridge/xbox/v3/search_users',
    );
    expect(request.url.queryParameters['login_id'], 'login-xbox');
    expect(jsonDecode(request.body), {'query': 'runnerkid777'});
    expect(found.single.bridge.name, 'xbox');
    expect(found.single.user.id, '2535400000000001');
    expect(found.single.user.name, 'runnerkid#777');
  });

  test('only Xbox is searched', () async {
    final bridges = directory((_) async => _json(200, {'results': []}));
    for (final name in ['linkedin', 'telegram', 'gmessages', 'imessage']) {
      final bridge = BridgeInfo(
        name: name,
        networkId: name,
        displayName: name,
        icon: null,
        loginId: 'login-$name',
      );
      expect(await bridges.search(bridge, 'priya'), isEmpty);
    }
    expect(requests, isEmpty);
    await bridges.search(_xbox, 'priya');
    expect(requests, hasLength(1));
  });

  test('a bridge that cannot search is not asked again', () async {
    final bridges = directory(
      (_) async => _json(404, {
        'errcode': 'M_UNRECOGNIZED',
        'error': 'This bridge does not support searching for users',
      }),
    );
    expect(await bridges.search(_xbox, 'ru'), isEmpty);
    expect(await bridges.search(_xbox, 'run'), isEmpty);
    expect(requests, hasLength(1));
  });

  test('a failed search finds no one and is asked again next time', () async {
    final bridges = directory(
      (_) async => _json(400, {
        'errcode': 'FI.MAU.NOT_LOGGED_IN',
        'error': 'Not logged in',
      }),
    );
    expect(await bridges.search(_xbox, 'ru'), isEmpty);
    expect(await bridges.search(_xbox, 'run'), isEmpty);
    expect(requests, hasLength(2));
  });

  test('a search that takes too long finds no one', () {
    fakeAsync((async) {
      List<Object>? found;
      directory(
        (_) => Completer<http.Response>().future,
      ).search(_xbox, 'runner').then((value) => found = value);
      async.elapse(
        BridgeDirectory.searchTimeout - const Duration(milliseconds: 1),
      );
      expect(found, isNull);
      async.elapse(const Duration(milliseconds: 2));
      expect(found, isEmpty);
    });
  });

  test('completing cancel drops the request under way', () async {
    final client = _HoldingClient();
    final bridges = BridgeDirectory(
      BridgeProvisioning(
        httpClient: client,
        homeserver: Uri.parse('https://matrix.example.com'),
        accessToken: 'token',
        userId: '@me:example.com',
      ),
    );
    final cancel = Completer<void>();
    final found = bridges.search(_xbox, 'runner', cancel: cancel.future);
    await Future<void>.delayed(Duration.zero);
    expect(
      client.requests.single,
      isA<http.Abortable>().having(
        (request) => request.abortTrigger,
        'abortTrigger',
        isNotNull,
      ),
    );
    cancel.complete();
    // Long before the search's own timeout.
    expect(await found.timeout(const Duration(seconds: 1)), isEmpty);
  });

  group('resolve', () {
    const imessage = BridgeInfo(
      name: 'imessage',
      networkId: 'imessage',
      displayName: 'iMessage',
      icon: null,
      loginId: 'login-imessage',
    );

    test('asks a bridge about a number once, two asks at once sharing the '
        'request, "not found" included', () async {
      final bridges = directory((request) async {
        await Future<void>.delayed(Duration.zero);
        return request.url.path.endsWith('%2B14045550168')
            ? _json(200, {'id': 'tel:+14045550168'})
            : _json(404, {'errcode': 'M_NOT_FOUND'});
      });
      final both = await Future.wait([
        bridges.resolve(imessage, '+14045550168'),
        bridges.resolve(imessage, '+14045550168'),
      ]);
      expect(
        [for (final user in both) user?.id],
        ['tel:+14045550168', 'tel:+14045550168'],
      );
      expect(await bridges.resolve(imessage, '+14045550168'), isNotNull);
      expect(await bridges.resolve(imessage, '+14045550100'), isNull);
      expect(await bridges.resolve(imessage, '+14045550100'), isNull);
      expect(requests, hasLength(2));
    });

    test('a failure is not kept: the next ask goes to the bridge', () async {
      var fail = true;
      final bridges = directory(
        (_) async => fail
            ? _json(500, {'errcode': 'M_UNKNOWN', 'error': 'boom'})
            : _json(200, {'id': 'tel:+14045550168'}),
      );
      await expectLater(
        bridges.resolve(imessage, '+14045550168'),
        throwsA(isA<BridgeProvisioningException>()),
      );
      fail = false;
      expect(await bridges.resolve(imessage, '+14045550168'), isNotNull);
      expect(requests, hasLength(2));
    });
  });
}
