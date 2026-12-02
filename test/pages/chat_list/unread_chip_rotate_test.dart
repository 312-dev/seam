// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

import 'package:fluffychat/config/routes.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'chat_list_fakes.dart';

class _Client extends FakeChatListClient {
  _Client(super.clientName, {required super.database});

  @override
  bool isLogged() => true;
}

class _Matrix extends FakeMatrix {
  _Matrix(super.fakeClient, super.prefs);

  @override
  bool get isMultiAccount => false;

  @override
  Matrix get widget => Matrix(clients: [fakeClient], store: prefs);
}

/// A phone turned to landscape while the chat list shows the unread chip
/// switches to two columns without the chip failing.
void main() {
  late _Client client;

  setUp(() async {
    client = await setUpFakeChatList<_Client>(
      'unread chip rotate',
      create: (name, database) => _Client(name, database: database),
    );
    PlatformInfos.debugOperatingSystem = 'android';
    for (var i = 0; i < 30; i++) {
      addFakeChat(
        client,
        '!c$i:x',
        'Chat $i',
        // The oldest few are unread, far below the first screen.
        notificationCount: i >= 26 ? 1 : 0,
        lastMessageTime: DateTime(2026, 1, 2).subtract(Duration(hours: i)),
      );
    }
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMessageHandler(
      'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
      (_) async => const StandardMessageCodec().encodeMessage(<Object?>[null]),
    );
    messenger.setMockMethodCallHandler(
      const MethodChannel('im.fluffychat.flutter_shortcuts_new'),
      (_) async => null,
    );
  });

  tearDown(() {
    PlatformInfos.debugOperatingSystem = null;
    tearDownFakeChatList(client);
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 40)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  // On the list, and in a chat, as when the phone turned mid-send.
  for (final location in ['/rooms', '/rooms/!c0:x']) {
    testWidgets('turning the phone at $location', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(412, 892);
      addTearDown(tester.view.reset);
      final prefs = await SharedPreferences.getInstance();
      await tester.pumpWidget(
        Provider<MatrixState>.value(
          value: _Matrix(client, prefs),
          child: MaterialApp.router(
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            builder: (context, child) => Theme(
              data: FluffyThemes.buildTheme(context, Brightness.light),
              child: child!,
            ),
            routerConfig: GoRouter(
              initialLocation: location,
              routes: AppRoutes.routes,
            ),
          ),
        ),
      );
      await settle(tester);
      // In portrait a chat covers the list.
      final onList = location == '/rooms';
      expect(find.text('4 unread'), onList ? findsOneWidget : findsNothing);

      // Turned to landscape, wide enough for two columns, where the list
      // has a scrollbar; then back.
      for (final (size, shown) in [
        (const Size(892, 412), true),
        (const Size(412, 892), onList),
      ]) {
        tester.view.physicalSize = size;
        // The chip reads the list's scroll position in the frame that
        // switches layouts.
        await tester.pump();
        expect(tester.takeException(), isNull);
        await settle(tester);
        expect(tester.takeException(), isNull);
        expect(find.text('4 unread'), shown ? findsOneWidget : findsNothing);
      }
    });
  }
}
