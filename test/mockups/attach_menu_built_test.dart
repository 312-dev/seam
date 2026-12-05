// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

// Screenshots the add button's actions as built, in an open chat whose
// homeserver can schedule messages: on a Windows width (1000) the menu
// anchored to the button, on a phone width (412) the attachment panel
// sized to its buttons. Dark and light, with text typed, to
// build/attach_menu/<theme>_<form>.png:
//
//   flutter test test/mockups/attach_menu_built_test.dart

import 'dart:io';
import 'dart:ui' as ui;

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/chat.dart';
import 'package:fluffychat/utils/android_spell_check.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../pages/chat_list/chat_list_fakes.dart';

const _ghost = '@imessage_drew:x';
const _seed = Color(0xFF1A5AD7);

/// A homeserver that advertises delayed events, so Schedule message shows.
class _Client extends FakeChatListClient {
  _Client(super.clientName, {required super.database});

  @override
  Future<GetVersionsResponse> getVersions({
    Duration cacheLifetime = const Duration(days: 3),
    bool throwOnUpdateFailure = false,
  }) async => GetVersionsResponse(
    versions: ['v1.11'],
    unstableFeatures: {'org.matrix.msc4140': true},
  );
}

class _Matrix extends FakeMatrix {
  _Matrix(super.fakeClient, super.prefs);

  @override
  bool get isMultiAccount => false;
}

void main() {
  late _Client client;
  late FakeChatListRoom room;

  setUpAll(() async {
    final loader = FontLoader('GoogleSansFlex');
    for (final weight in ['Regular', 'Medium']) {
      final file = File(
        'assets/fonts/google_sans_flex/GoogleSansFlex-$weight.ttf',
      );
      loader.addFont(
        Future.value(ByteData.sublistView(file.readAsBytesSync())),
      );
    }
    await loader.load();
    final icons = File(
      '${File(Platform.resolvedExecutable).parent.parent.parent.path}'
      '/material_fonts/MaterialIcons-Regular.otf',
    );
    expect(icons.existsSync(), isTrue, reason: icons.path);
    final iconLoader = FontLoader('MaterialIcons')
      ..addFont(Future.value(ByteData.sublistView(icons.readAsBytesSync())));
    await iconLoader.load();
  });

  setUp(() async {
    client = await setUpFakeChatList(
      'attach menu built',
      create: (name, database) => _Client(name, database: database),
    );
    room = addFakeChat(client, '!imsg:x', 'Drew', partner: _ghost);
    room.setState(
      StrippedStateEvent(
        type: 'm.bridge',
        content: {
          'bridgebot': '@imessagebot:x',
          'protocol': {'id': 'imessage', 'displayname': 'iMessage'},
        },
        senderId: '@imessagebot:x',
        stateKey: 'net/${room.id}',
      ),
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      ..setMockMessageHandler(
        'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
        (_) async =>
            const StandardMessageCodec().encodeMessage(<Object?>[null]),
      )
      ..setMockMethodCallHandler(
        const MethodChannel(AndroidSpellCheckService.channelName),
        (_) async => const <Object?>[],
      );
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel(AndroidSpellCheckService.channelName),
          null,
        );
    PlatformInfos.debugOperatingSystem = null;
    tearDownFakeChatList(client);
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  for (final brightness in Brightness.values) {
    for (final phone in [false, true]) {
      final form = phone ? 'phone' : 'desktop';
      testWidgets('attach menu built, ${brightness.name}, $form', (
        tester,
      ) async {
        final out = Directory('build/attach_menu')..createSync(recursive: true);
        PlatformInfos.debugOperatingSystem = phone ? 'android' : 'windows';
        final size = phone ? const Size(412, 915) : const Size(1000, 700);
        tester.view.physicalSize = size * 2;
        tester.view.devicePixelRatio = 2;
        addTearDown(tester.view.reset);
        final prefs = await SharedPreferences.getInstance();
        final router = GoRouter(
          routes: [
            GoRoute(
              path: '/',
              builder: (_, _) => const Scaffold(body: Text('chat list')),
              routes: [
                GoRoute(
                  path: 'chat',
                  builder: (_, _) => ChatPage(roomId: room.id),
                ),
              ],
            ),
          ],
        );
        await tester.pumpWidget(
          RepaintBoundary(
            key: const ValueKey('shot'),
            child: Provider<MatrixState>.value(
              value: _Matrix(client, prefs),
              child: MaterialApp.router(
                debugShowCheckedModeBanner: false,
                localizationsDelegates: L10n.localizationsDelegates,
                supportedLocales: L10n.supportedLocales,
                routerConfig: router,
                builder: (context, child) => Theme(
                  data: FluffyThemes.buildTheme(context, brightness, _seed),
                  child: child!,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        router.push('/chat');
        await settle(tester);
        final chat = tester.state<ChatController>(
          find.byType(ChatPageWithRoom),
        );
        expect(chat.canSchedule, isTrue);
        chat.sendController.text = 'Waffle House at 9?';
        chat.inputTextIsEmpty.value = false;
        await settle(tester);
        await tester.tap(find.byKey(const ValueKey('composer-attach')));
        await settle(tester);
        expect(chat.showAttachmentPanel, phone);

        final boundary = tester.renderObject<RenderRepaintBoundary>(
          find.byKey(const ValueKey('shot')),
        );
        await tester.runAsync(() async {
          final image = await boundary.toImage(pixelRatio: 2);
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          image.dispose();
          File(
            '${out.path}/${brightness.name}_$form.png',
          ).writeAsBytesSync(bytes!.buffer.asUint8List());
        });
      });
    }
  }
}
