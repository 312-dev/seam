// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

import 'dart:convert';

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/utils/custom_http_client.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:matrix/matrix.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// The requests that end a browser sign-in carry a User-Agent the Matrix
/// Authentication Service reads as the platform, so it names the session
/// "Seam on Windows" and so on rather than "Seam on Unknown device".
void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await AppSettings.init(loadWebConfigFile: false);
    PackageInfo.setMockInitialValues(
      appName: 'Seam',
      packageName: 'dev.threeonetwo.seam',
      version: '2.11.6',
      buildNumber: '1',
      buildSignature: '',
    );
    sqfliteFfiInit();
  });

  tearDown(() => PlatformInfos.debugOperatingSystem = null);

  const server = 'https://matrix.example.org';
  const auth = 'https://auth.example.org';

  /// A client whose requests reach [requests] at the bottom of the app's
  /// own HTTP client, as they would reach the network.
  Future<Client> clientRecording(List<http.BaseRequest> requests) async {
    final network = MockClient((request) async {
      requests.add(request);
      if (request.url.path.endsWith('/auth_metadata')) {
        return http.Response(
          jsonEncode({
            'issuer': '$auth/',
            'authorization_endpoint': '$auth/authorize',
            'token_endpoint': '$auth/oauth2/token',
            'registration_endpoint': '$auth/oauth2/registration',
            'revocation_endpoint': '$auth/oauth2/revoke',
            'code_challenge_methods_supported': ['S256'],
            'grant_types_supported': ['authorization_code'],
            'response_modes_supported': ['query', 'fragment'],
            'response_types_supported': ['code'],
          }),
          200,
        );
      }
      // Turned down, which ends the sign-in here: only the request matters.
      return http.Response(jsonEncode({'error': 'invalid_grant'}), 400);
    });
    final client = Client(
      'user agent test',
      database: await MatrixSdkDatabase.init(
        'user agent test',
        database: await databaseFactoryFfi.openDatabase(':memory:'),
        sqfliteFactory: databaseFactoryFfi,
      ),
      httpClient: CustomHttpClient.createHTTPClient(network: network),
    );
    client.homeserver = Uri.parse(server);
    return client;
  }

  for (final (os, platform) in [
    ('android', 'Android'),
    ('ios', 'iOS'),
    ('macos', 'macOS'),
    ('windows', 'Windows'),
    ('linux', 'Linux'),
  ]) {
    test(
      'on $platform the registration and the token request say so',
      () async {
        PlatformInfos.debugOperatingSystem = os;
        final requests = <http.BaseRequest>[];
        final client = await clientRecording(requests);
        final information = OidcClientInformation(
          clientName: 'Seam',
          clientUri: Uri.parse('https://seam.312.dev'),
          logoUri: null,
          tosUri: null,
          policyUri: null,
        );

        await expectLater(
          client.registerOidcClient(
            redirectUris: [Uri.parse('$server/callback')],
            applicationType: OidcApplicationType.native,
            clientInformation: information,
          ),
          throwsA(anything),
        );
        await expectLater(
          client.oidcLogin(
            session: OidcLoginSession(
              oidcClientData: OidcClientData(
                clientId: 'seam',
                clientIdIssuedAt: null,
                clientInformation: information,
                additionalProperties: const {},
              ),
              authenticationUri: Uri.parse('$auth/authorize'),
              redirectUri: Uri.parse('$server/callback'),
              codeVerifier: 'verifier',
              state: 'state',
            ),
            code: 'code',
            state: 'state',
          ),
          throwsA(anything),
        );

        final registration = requests.singleWhere(
          (request) => request.url.path == '/oauth2/registration',
        );
        final token = requests.singleWhere(
          (request) => request.url.path == '/oauth2/token',
        );
        // The strings MAS's parser turns into "Seam on <platform>".
        final expected = 'Seam/2.11.6 ($platform; $platform)';
        expect(token.headers['user-agent'], expected);
        expect(registration.headers['user-agent'], expected);
        await client.dispose(closeDatabase: true);
      },
    );
  }
}
