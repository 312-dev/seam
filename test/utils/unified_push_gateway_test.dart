// SPDX-FileCopyrightText: 2026 Grayson Adams
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:io';

import 'package:fluffychat/utils/unified_push_gateway.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// Which push gateway a UnifiedPush endpoint gets, and which registered
/// pushers need re-registering because the public gateway cannot reach them.
void main() {
  const cgnat = 'http://100.85.183.28:8090';
  const cgnatGateway = '$cgnat/_matrix/push/v1/notify';
  const publicEndpoint = 'https://ntfy.example.org/upABC123?up=1';

  final failing = MockClient((_) async => throw const SocketException('x'));
  final hanging = MockClient((_) => Completer<http.Response>().future);
  final ok = MockClient(
    (_) async => http.Response('{"unifiedpush":{"gateway":"matrix"}}', 200),
  );

  group('gateway choice', () {
    test('discovery success uses the endpoint origin', () async {
      final c = await chooseUnifiedPushGateway(cgnat, httpClient: ok);
      expect(c.gatewayUrl, cgnatGateway);
      expect(c.discovered, isTrue);
    });

    test(
      'private CGNAT endpoint with failed discovery keeps its origin',
      () async {
        final c = await chooseUnifiedPushGateway(cgnat, httpClient: failing);
        expect(c.gatewayUrl, cgnatGateway);
        expect(c.discovered, isFalse);
      },
    );

    test(
      'private endpoint with a timed-out discovery keeps its origin',
      () async {
        final c = await chooseUnifiedPushGateway(
          cgnat,
          httpClient: hanging,
          timeout: const Duration(milliseconds: 20),
        );
        expect(c.gatewayUrl, cgnatGateway);
      },
    );

    test(
      'public endpoint with failed discovery uses the public gateway',
      () async {
        final c = await chooseUnifiedPushGateway(
          publicEndpoint,
          httpClient: failing,
        );
        expect(c.gatewayUrl, publicUnifiedPushGateway);
        expect(c.private, isFalse);
      },
    );

    test(
      'public endpoint that answers discovery uses its own origin',
      () async {
        final c = await chooseUnifiedPushGateway(
          publicEndpoint,
          httpClient: ok,
        );
        expect(c.gatewayUrl, 'https://ntfy.example.org/_matrix/push/v1/notify');
      },
    );
  });

  group('private hosts', () {
    test('private ranges and names', () {
      for (final h in [
        '10.0.0.1',
        '172.16.5.5',
        '172.31.255.255',
        '192.168.1.9',
        '100.64.0.1',
        '100.127.255.254',
        '169.254.1.1',
        '127.0.0.1',
        '[::1]',
        'fd00::1',
        'fe80::1',
        'box.tail1234.ts.net',
        'nas.local',
        'localhost',
      ]) {
        expect(isPrivatePushHost(h), isTrue, reason: h);
      }
    });

    test('public hosts', () {
      for (final h in [
        '8.8.8.8',
        '172.32.0.1',
        '100.128.0.1',
        '100.63.0.1',
        'ntfy.sh',
        'ntfy.example.org',
      ]) {
        expect(isPrivatePushHost(h), isFalse, reason: h);
      }
    });
  });

  group('repair', () {
    test('private endpoint behind the public gateway needs repair', () {
      expect(
        unifiedPushPusherNeedsRepair(
          endpoint: cgnat,
          pusherGatewayUrl: publicUnifiedPushGateway,
        ),
        isTrue,
      );
    });

    test('private endpoint already on its own gateway is left alone', () {
      expect(
        unifiedPushPusherNeedsRepair(
          endpoint: cgnat,
          pusherGatewayUrl: cgnatGateway,
        ),
        isFalse,
      );
    });

    test('public endpoint on the public gateway is left alone', () {
      expect(
        unifiedPushPusherNeedsRepair(
          endpoint: publicEndpoint,
          pusherGatewayUrl: publicUnifiedPushGateway,
        ),
        isFalse,
      );
    });
  });
}
