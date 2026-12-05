// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

// Screenshots the attachment panel's action row as built, on an Android
// phone (412 wide) in a chat whose homeserver can schedule messages, with
// nothing typed so Schedule message is dimmed: the panel with its buttons
// alone, the panel with the embedded photo picker (placeholder tiles stand
// in for the system's view, which cannot render in a test), and the sheet
// the Camera entry opens, and the picker panel with a finger held on its
// handle. Dark and light, to build/attach_row_built/<theme>_<form>.png:
//
//   flutter test test/mockups/attach_row_built_test.dart

import 'dart:io';
import 'dart:ui' as ui;

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/chat.dart';
import 'package:fluffychat/utils/android_spell_check.dart';
import 'package:fluffychat/utils/embedded_photo_picker.dart';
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
const _pickerChannel = 'chat.fluffy.fluffychat/embedded_photo_picker';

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
      'attach row built',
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

  /// Stand-ins for the picker's tiles: three columns, 2 dp gutters.
  Widget pickerTiles(Brightness brightness) {
    const hues = [8.0, 205.0, 130.0, 40.0, 270.0, 175.0];
    final dark = brightness == Brightness.dark;
    return GridView.count(
      padding: EdgeInsets.zero,
      crossAxisCount: 3,
      mainAxisSpacing: 2,
      crossAxisSpacing: 2,
      physics: const NeverScrollableScrollPhysics(),
      children: [
        for (var i = 0; i < 12; i++)
          ColoredBox(
            color: HSLColor.fromAHSL(
              1,
              hues[i % hues.length],
              0.35,
              dark ? 0.32 : 0.72,
            ).toColor(),
          ),
      ],
    );
  }

  for (final brightness in Brightness.values) {
    for (final form in ['buttons', 'picker', 'sheet', 'handle-held']) {
      testWidgets('attach row built, ${brightness.name}, $form', (
        tester,
      ) async {
        final out = Directory('build/attach_row_built')
          ..createSync(recursive: true);
        PlatformInfos.debugOperatingSystem = 'android';
        EmbeddedPhotoPicker.resetSupported();
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
              const MethodChannel(_pickerChannel),
              (call) async => call.method == 'isSupported'
                  ? form != 'buttons' && form != 'sheet'
                  : null,
            );
        EmbeddedPhotoPicker.viewOverride = (_, _) => pickerTiles(brightness);
        addTearDown(() {
          EmbeddedPhotoPicker.viewOverride = null;
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(
                const MethodChannel(_pickerChannel),
                null,
              );
        });
        const size = Size(412, 915);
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
        expect(
          chat.embeddedPickerSupported,
          form != 'buttons' && form != 'sheet',
        );
        await tester.tap(find.byKey(const ValueKey('composer-attach')));
        await settle(tester);
        expect(chat.showAttachmentPanel, isTrue);
        if (form == 'sheet') {
          await tester.tap(find.bySemanticsLabel('Camera'));
          await settle(tester);
          expect(find.byType(BottomSheet), findsOneWidget);
        }
        TestGesture? held;
        if (form == 'handle-held') {
          held = await tester.startGesture(
            tester.getCenter(
              find.byKey(const ValueKey('attachment-panel-handle')),
            ),
          );
          // The press lands, then any ink it draws fades in.
          await tester.pump(const Duration(milliseconds: 300));
          await tester.pump(const Duration(milliseconds: 300));
        }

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
        await held?.cancel();
        await settle(tester);
      });
    }
  }
}
