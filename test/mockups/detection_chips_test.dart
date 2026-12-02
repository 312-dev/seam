// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

// Renders a message with two Add to calendar chips in the main window,
// light and dark, to build/detection_chips/<stage>_<theme>_<window>.png:
//
//   narrow   864 wide, the chat list at its widest there: the chat card at
//            its narrowest, 380
//   normal   1300 wide, the chat list at the standard 380
//
// STAGE names the code being rendered (after by default). A layout
// overflow is drawn rather than failing the test, so the code before a fix
// renders too. The after run puts before and after side by side in
// compare_<theme>_<window>.png when both are there.
//
//   flutter test test/mockups/detection_chips_test.dart [--dart-define=STAGE=before]

import 'dart:io';
import 'dart:ui' as ui;

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/chat.dart';
import 'package:fluffychat/utils/data_detectors/data_detections.dart';
import 'package:fluffychat/utils/data_detectors/data_detector_platform.dart';
import 'package:fluffychat/utils/data_detectors/detection_actions.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/widgets/layouts/two_column_layout.dart';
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
import '../utils/data_detectors/data_detector_fakes.dart';

const _out = 'build/detection_chips';
const _stage = String.fromEnvironment('STAGE', defaultValue: 'after');
const _seed = Color(0xFF1A5AD7);

class _Matrix extends FakeMatrix {
  _Matrix(super.fakeClient, super.prefs);

  @override
  bool get isMultiAccount => false;
}

void main() {
  late FakeChatListClient client;
  var run = 0;

  setUpAll(() async {
    final loader = FontLoader('GoogleSansFlex');
    for (final weight in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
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
    await (FontLoader(
          'MaterialIcons',
        )..addFont(Future.value(ByteData.sublistView(icons.readAsBytesSync()))))
        .load();
  });

  setUp(() async {
    PlatformInfos.debugOperatingSystem = 'windows';
    client = await setUpFakeChatList('detection chips');
    run++;
    DataDetectorPlatform.instance = FakeDetector(android: false);
    DetectionActions.launcher = FakeLauncher();
    DataDetections.instance.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler(
          'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
          (_) async =>
              const StandardMessageCodec().encodeMessage(<Object?>[null]),
        );
  });

  tearDown(() async {
    PlatformInfos.debugOperatingSystem = null;
    DataDetectorPlatform.instance = null;
    DetectionActions.launcher = const DetectionLauncher();
    await AppSettings.store.remove(AppSettings.chatListWidth.key);
    tearDownFakeChatList(client);
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  for (final brightness in Brightness.values) {
    for (final (window, listWidth, name) in [
      (const Size(864, 520), 560.0, 'narrow'),
      (const Size(1300, 520), 380.0, 'normal'),
    ]) {
      testWidgets('$_stage ${brightness.name} $name', (tester) async {
        final reportError = FlutterError.onError;
        FlutterError.onError = (details) {
          if (details.exception.toString().contains('overflowed')) return;
          reportError?.call(details);
        };
        addTearDown(() => FlutterError.onError = reportError);
        const dpr = 2.0;
        tester.view.physicalSize = window * dpr;
        tester.view.devicePixelRatio = dpr;
        addTearDown(tester.view.reset);
        await AppSettings.chatListWidth.setItem(listWidth);
        final room = addFakeChat(client, '!grp$run:x', 'Squad Goals');
        final prefs = await SharedPreferences.getInstance();
        final router = GoRouter(
          routes: [
            GoRoute(
              path: '/',
              builder: (_, _) => TwoColumnLayout(
                mainView: const SizedBox.expand(),
                sideView: ChatPage(roomId: room.id),
              ),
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
        await settle(tester);
        await tester.runAsync(
          () => client.handleSync(
            SyncUpdate(
              nextBatch: 'b$run',
              rooms: RoomsUpdate(
                join: {
                  room.id: JoinedRoomUpdate(
                    timeline: TimelineUpdate(
                      events: [
                        MatrixEvent(
                          type: EventTypes.Message,
                          content: {
                            'msgtype': 'm.text',
                            'body':
                                'Moved from Friday December 4 at 3pm to '
                                'Monday December 7 at 10am',
                          },
                          senderId: '@drew:x',
                          eventId: '\$m$run',
                          originServerTs: DateTime(2026, 11, 27, 9),
                        ),
                      ],
                    ),
                  ),
                },
              ),
            ),
          ),
        );
        await settle(tester);

        final boundary = tester.renderObject<RenderRepaintBoundary>(
          find.byKey(const ValueKey('shot')),
        );
        final file = '${_stage}_${brightness.name}_$name';
        await tester.runAsync(() async {
          final image = await boundary.toImage(pixelRatio: dpr);
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          image.dispose();
          final shot = bytes!.buffer.asUint8List();
          File('$_out/$file.png')
            ..createSync(recursive: true)
            ..writeAsBytesSync(shot);
          final before = File('$_out/before_${brightness.name}_$name.png');
          if (_stage != 'after' || !before.existsSync()) return;
          final left = img.decodePng(before.readAsBytesSync())!;
          final right = img.decodePng(shot)!;
          const gap = 40;
          final sheet = img.Image(
            width: left.width + right.width + 3 * gap,
            height: left.height + 2 * gap,
          );
          img.fill(sheet, color: img.ColorRgb8(18, 18, 20));
          img.compositeImage(sheet, left, dstX: gap, dstY: gap);
          img.compositeImage(
            sheet,
            right,
            dstX: left.width + 2 * gap,
            dstY: gap,
          );
          File(
            '$_out/compare_${brightness.name}_$name.png',
          ).writeAsBytesSync(img.encodePng(sheet));
        });
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 11));
      });
    }
  }
}
