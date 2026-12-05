// SPDX-FileCopyrightText: 2026 Grayson Adams
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

/// The public UnifiedPush Matrix gateway. It can only reach distributor
/// endpoints that are on the public internet.
const publicUnifiedPushGateway =
    'https://matrix.gateway.unifiedpush.org/_matrix/push/v1/notify';

/// How long gateway discovery waits for the distributor before giving up.
const unifiedPushDiscoveryTimeout = Duration(seconds: 8);

/// Whether [host] is only reachable from a private network: RFC 1918,
/// 100.64.0.0/10 (CGNAT, which Tailscale uses), link-local, loopback, unique
/// local IPv6, or a `.ts.net`, `.local` or `.internal` name.
bool isPrivatePushHost(String host) {
  var h = host.toLowerCase();
  if (h.startsWith('[') && h.endsWith(']')) {
    h = h.substring(1, h.length - 1);
  }
  if (h.endsWith('.')) h = h.substring(0, h.length - 1);
  if (h == 'localhost' ||
      h.endsWith('.localhost') ||
      h.endsWith('.ts.net') ||
      h.endsWith('.local') ||
      h.endsWith('.internal')) {
    return true;
  }
  final ip = InternetAddress.tryParse(h);
  if (ip == null) return false;
  if (ip.isLoopback || ip.isLinkLocal) return true;
  final b = ip.rawAddress;
  if (ip.type == InternetAddressType.IPv4) {
    return b[0] == 10 ||
        (b[0] == 172 && b[1] >= 16 && b[1] <= 31) ||
        (b[0] == 192 && b[1] == 168) ||
        (b[0] == 100 && b[1] >= 64 && b[1] <= 127);
  }
  return (b[0] & 0xfe) == 0xfc; // fc00::/7
}

/// The outcome of choosing a push gateway for a UnifiedPush endpoint.
class UnifiedPushGatewayChoice {
  const UnifiedPushGatewayChoice({
    required this.gatewayUrl,
    required this.discovered,
    required this.private,
  });

  final String gatewayUrl;

  /// The endpoint's own origin answered Matrix gateway discovery.
  final bool discovered;

  /// The endpoint host is only reachable from a private network.
  final bool private;
}

/// Picks the gateway for [endpoint]. A distributor that answers discovery at
/// `<origin>/_matrix/push/v1/notify` is its own gateway. If discovery fails,
/// a private host still gets its own origin, since the public gateway cannot
/// reach it; a public host falls back to the public gateway.
Future<UnifiedPushGatewayChoice> chooseUnifiedPushGateway(
  String endpoint, {
  http.Client? httpClient,
  Duration timeout = unifiedPushDiscoveryTimeout,
}) async {
  final uri = Uri.parse(endpoint);
  final originGateway = uri
      .replace(path: '/_matrix/push/v1/notify', query: '', fragment: '')
      .toString()
      .split('?')
      .first;
  final private = isPrivatePushHost(uri.host);
  var discovered = false;
  final client = httpClient ?? http.Client();
  try {
    final response = await client
        .get(Uri.parse(originGateway))
        .timeout(timeout);
    final res = json.decode(utf8.decode(response.bodyBytes));
    discovered =
        res is Map &&
        (res['gateway'] == 'matrix' ||
            (res['unifiedpush'] is Map &&
                res['unifiedpush']['gateway'] == 'matrix'));
  } catch (_) {
    discovered = false;
  } finally {
    if (httpClient == null) client.close();
  }
  return UnifiedPushGatewayChoice(
    gatewayUrl: discovered || private
        ? originGateway
        : publicUnifiedPushGateway,
    discovered: discovered,
    private: private,
  );
}

/// Whether a registered pusher for [endpoint] points at the wrong gateway: a
/// private endpoint behind the public gateway, which cannot deliver to it.
bool unifiedPushPusherNeedsRepair({
  required String endpoint,
  required String pusherGatewayUrl,
}) =>
    endpoint.isNotEmpty &&
    isPrivatePushHost(Uri.parse(endpoint).host) &&
    pusherGatewayUrl == publicUnifiedPushGateway;
