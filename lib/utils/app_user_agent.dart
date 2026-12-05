// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:http/http.dart' as http;

/// The User-Agent the app's requests go out with: the app, its version and
/// the platform, as `Seam/2.11.6 (Windows; Windows)`.
///
/// A server that signs in through the Matrix Authentication Service (as
/// matrix.org does) names a session started in the browser after the
/// User-Agent of the token request that ends the sign-in, as
/// `<client> on <device>`. MAS reads an app's User-Agent as
/// `name/version (device; OS ...)` and takes the first segment as the device
/// (crates/data-model/src/user_agent.rs, templates/device_name.txt), so the
/// platform stands in that place, not a device model, and the session
/// reads "Seam on Windows" with nothing about the device itself. Dart's
/// own `Dart/3.x (dart:io)` has one segment, which MAS cannot read:
/// "Seam on Unknown device".
///
/// Password and single sign-on name the session themselves (see
/// [PlatformInfos.appDisplayName]).
abstract final class AppUserAgent {
  /// The platform as the User-Agent names it, or null on the web, where
  /// the browser sends its own.
  static String? get platform {
    if (PlatformInfos.isWeb) return null;
    if (PlatformInfos.isAndroid) return 'Android';
    if (PlatformInfos.isIOS) return 'iOS';
    if (PlatformInfos.isMacOS) return 'macOS';
    if (PlatformInfos.isWindows) return 'Windows';
    if (PlatformInfos.isLinux) return 'Linux';
    return null;
  }

  static Future<String>? _version;

  /// The app's User-Agent, or null where requests keep the platform's own.
  static Future<String?> get value async {
    final platform = AppUserAgent.platform;
    if (platform == null) return null;
    // MAS splits the name at the first slash and the version at the first
    // space.
    final app = AppSettings.applicationName.value.replaceAll('/', '-');
    final version = (await (_version ??= PlatformInfos.getVersion()))
        .replaceAll(' ', '');
    return '$app/$version ($platform; $platform)';
  }
}

/// Sends each request with [AppUserAgent.value], unless it names its own.
class UserAgentHttpClient extends http.BaseClient {
  final http.Client _inner;

  UserAgentHttpClient(this._inner);

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final userAgent = await AppUserAgent.value;
    if (userAgent != null) {
      request.headers.putIfAbsent('user-agent', () => userAgent);
    }
    return _inner.send(request);
  }

  @override
  void close() => _inner.close();
}
