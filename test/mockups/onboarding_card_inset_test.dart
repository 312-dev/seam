// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

// Renders two sign-in steps in the wide layout's card under the real
// Windows title bar, in a window 1440 by 810 at 200%, light and dark, to
// build/onboarding_card_inset/<stage>_<step>_<theme>.png: "Confirm it's
// you" with nine devices to confirm from (confirm) and with sixteen
// (confirm_more), and the server step (server). STAGE names
// the code being rendered (after by default); the after run puts before
// over after in compare_<step>_<theme>.png when before is there.
//
//   flutter test test/mockups/onboarding_card_inset_test.dart [--dart-define=STAGE=before]

import 'dart:io';
import 'dart:ui' as ui;

import 'package:fluffychat/config/routes.dart';
import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/bootstrap/view_model/bootstrap_view_model.dart';
import 'package:fluffychat/pages/bootstrap/widgets/bootstrap_steps.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/utils/windows_shell_ffi.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../pages/chat_list/chat_list_fakes.dart';
import '../utils/message_search/search_test_client.dart';

const _out = 'build/onboarding_card_inset';
const _stage = String.fromEnvironment('STAGE', defaultValue: 'after');

/// The names of the account's other sessions, as a long list of them reads.
const _devices = [
  'Element Desktop: Chrome on Windows',
  'app.element.io: Firefox on Linux',
  'Seam on Unknown device',
  'Element X on iPhone15,2',
  'Seam android',
  'FluffyChat linux',
  'Element on macOS',
  'Cinny: Chrome on Windows',
  'Seam on Windows',
];

class _OtherDevices extends BootstrapCrypto {
  final List<String> names;
  _OtherDevices(super.client, this.names);

  @override
  Future<CryptoIdentityState> state() async => (
    connected: false,
    crossSigningEnabled: true,
    initialized: true,
    keyBackupEnabled: true,
  );

  @override
  Future<List<DeviceKeys>> confirmedDevices() async => [
    for (final (i, name) in names.indexed)
      DeviceKeys.fromJson({
        'user_id': client.userID,
        'device_id': 'DEVICE$i',
        'algorithms': ['m.megolm.v1.aes-sha2'],
        'keys': <String, Object?>{},
        'signatures': <String, Object?>{},
        'unsigned': {'device_display_name': name},
      }, client),
  ];
}

class _Matrix extends FakeMatrix {
  _Matrix(super.fakeClient, super.prefs);

  @override
  bool get isMultiAccount => false;

  @override
  Matrix get widget => Matrix(clients: [fakeClient], store: prefs);
}

void main() {
  late Client client;
  late FakeChatListClient signedOut;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await AppSettings.init(loadWebConfigFile: false);
    final loader = FontLoader('GoogleSansFlex');
    for (final weight in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
      loader.addFont(
        Future.value(
          ByteData.sublistView(
            File(
              'assets/fonts/google_sans_flex/GoogleSansFlex-$weight.ttf',
            ).readAsBytesSync(),
          ),
        ),
      );
    }
    await loader.load();
    final icons = File(
      '${File(Platform.resolvedExecutable).parent.parent.parent.path}'
      '/material_fonts/MaterialIcons-Regular.otf',
    );
    await (FontLoader(
          'MaterialIcons',
        )..addFont(Future.value(ByteData.sublistView(icons.readAsBytesSync()))))
        .load();
  });

  setUp(() async {
    signedOut = await setUpFakeChatList('onboarding card render');
    client = await createSearchTestClient();
    PlatformInfos.debugOperatingSystem = 'windows';
  });

  tearDown(() async {
    PlatformInfos.debugOperatingSystem = null;
    tearDownFakeChatList(signedOut);
    await client.dispose(closeDatabase: true);
  });

  Future<void> shoot(WidgetTester tester, String name) async {
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(const ValueKey('shot')),
    );
    await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: 1);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      final shot = img.decodePng(bytes!.buffer.asUint8List())!;
      Directory(_out).createSync(recursive: true);
      File('$_out/${_stage}_$name.png').writeAsBytesSync(img.encodePng(shot));
      final before = File('$_out/before_$name.png');
      if (_stage != 'after' || !before.existsSync()) return;
      final top = img.decodePng(before.readAsBytesSync())!;
      const gap = 24;
      final sheet = img.Image(
        width: shot.width + 2 * gap,
        height: top.height + shot.height + 3 * gap,
      );
      img.fill(sheet, color: img.ColorRgb8(128, 128, 128));
      img.compositeImage(sheet, top, dstX: gap, dstY: gap);
      img.compositeImage(sheet, shot, dstX: gap, dstY: top.height + 2 * gap);
      File('$_out/compare_$name.png').writeAsBytesSync(img.encodePng(sheet));
    });
  }

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  for (final brightness in Brightness.values) {
    for (final (step, names) in [
      ('confirm', _devices),
      // Taller than the card even with the inset gone: the scroll bar shows.
      ('confirm_more', [..._devices, ..._devices.take(7)]),
    ]) {
      testWidgets('$_stage $step ${brightness.name}', (tester) async {
        tester.view.physicalSize = const Size(2880, 1620);
        tester.view.devicePixelRatio = 2;
        addTearDown(tester.view.reset);
        final viewModel = (await tester.runAsync(() async {
          final viewModel = BootstrapViewModel(
            client: client,
            reset: false,
            crypto: _OtherDevices(client, names),
          );
          while (viewModel.step == BootstrapStep.loading ||
              viewModel.value.connectedDevices == null) {
            await Future<void>.delayed(const Duration(milliseconds: 10));
          }
          await Future<void>.delayed(const Duration(milliseconds: 50));
          return viewModel;
        }))!;
        addTearDown(viewModel.dispose);
        final prefs = await SharedPreferences.getInstance();
        await tester.pumpWidget(
          RepaintBoundary(
            key: const ValueKey('shot'),
            child: Provider<MatrixState>.value(
              value: _Matrix(client, prefs),
              child: Builder(
                builder: (context) => MaterialApp(
                  debugShowCheckedModeBanner: false,
                  theme: FluffyThemes.buildTheme(context, brightness),
                  localizationsDelegates: L10n.localizationsDelegates,
                  supportedLocales: L10n.supportedLocales,
                  builder: (context, child) =>
                      WindowsChrome(showChatList: () {}, child: child!),
                  // As its route builds it: a sign-in step the bar is clear
                  // over.
                  home: WindowsTitleBarSeeThrough(
                    child: ConfirmIdentityStep(viewModel),
                  ),
                ),
              ),
            ),
          ),
        );
        await settle(tester);
        await shoot(tester, '${step}_${brightness.name}');
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 2));
      });
    }

    testWidgets('$_stage server ${brightness.name}', (tester) async {
      tester.view.physicalSize = const Size(2880, 1620);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      final prefs = await SharedPreferences.getInstance();
      final router = GoRouter(
        initialLocation: '/home/sign_in',
        routes: AppRoutes.routes,
      );
      await tester.pumpWidget(
        RepaintBoundary(
          key: const ValueKey('shot'),
          child: Provider<MatrixState>.value(
            value: _Matrix(signedOut, prefs),
            child: Builder(
              builder: (context) => MaterialApp.router(
                debugShowCheckedModeBanner: false,
                theme: FluffyThemes.buildTheme(context, brightness),
                localizationsDelegates: L10n.localizationsDelegates,
                supportedLocales: L10n.supportedLocales,
                routerConfig: router,
                builder: (context, child) =>
                    WindowsChrome(showChatList: () {}, child: child!),
              ),
            ),
          ),
        ),
      );
      await settle(tester);
      await shoot(tester, 'server_${brightness.name}');
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 2));
    });
  }
}
