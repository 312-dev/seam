// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

// Renders the per-room send queue (docs/send-order.md) on the real chat page
// of a 412 by 915 Android phone at 200%, dark and light, to
// build/send_order/<theme>_<frame>.png:
//
//   queue         four photos and two texts sent one after another: the
//                 first photo sent, the others uploading (the ring on each),
//                 and the texts typed after them waiting their turn
//                 ("Queued", the clock mark) instead of overtaking them.
//   menu          a long press on a queued text: its menu offers Copy and
//                 Cancel sending.
//   failed_timeline  the connection dropped after the first photo: the
//                 photo after it and everything sent after that in the
//                 cluster failed, unsent, each with its failed marker.
//   failed_menu   a long press on one of them: the short menu of a message
//                 the server has not accepted, Try again, Copy and Delete.
//   failed_sheet  the failed marker's sheet for the same message.
//
//   flutter test test/mockups/send_order_test.dart

import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/chat.dart';
import 'package:fluffychat/utils/android_spell_check.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/utils/send_queue.dart';
import 'package:fluffychat/widgets/app_lock.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:fluffychat/widgets/mxc_image.dart';
import 'package:flutter/foundation.dart';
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

const _out = 'build/send_order';
const _pixelRatio = 2.0;
const _size = Size(412, 915);
const _shortcuts = MethodChannel('im.fluffychat.flutter_shortcuts_new');
const _firstText = 'That last one is my favorite';
const _secondText = 'Send me yours from Saturday!';

/// The host's colour emoji font, if it has one this test knows.
final File? _emojiFont = [
  File(r'C:\Windows\Fonts\seguiemj.ttf'),
  File('/System/Library/Fonts/Apple Color Emoji.ttc'),
  File('/usr/share/fonts/truetype/noto/NotoColorEmoji.ttf'),
].where((file) => file.existsSync()).firstOrNull;

class _Matrix extends FakeMatrix {
  _Matrix(super.fakeClient, super.prefs);

  @override
  bool get isMultiAccount => false;
}

/// A 4:3 landscape stand-in for a photo: a sky in [sky] over a hill in
/// [hill], with a sun.
Uint8List _photo(int seed, ui.Color sky, ui.Color hill) {
  const width = 400, height = 300;
  final image = img.Image(width: width, height: height);
  final sunX = 80 + seed * 70, sunY = 70 + seed * 10;
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      final ridge =
          height * 0.62 + math.sin((x + seed * 90) / 55) * 22 + seed * 4;
      final ui.Color c;
      if (y > ridge) {
        c = hill;
      } else if (math.pow(x - sunX, 2) + math.pow(y - sunY, 2) < 26 * 26) {
        c = const ui.Color(0xFFFFE9A8);
      } else {
        final t = y / ridge;
        c = ui.Color.lerp(sky, const ui.Color(0xFFFFD2A6), t * 0.7)!;
      }
      image.setPixelRgb(
        x,
        y,
        (c.r * 255).round(),
        (c.g * 255).round(),
        (c.b * 255).round(),
      );
    }
  }
  return img.encodeJpg(image, quality: 85);
}

void main() {
  late FakeChatListClient client;
  late FakeChatListRoom parla;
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
    final emoji = _emojiFont;
    if (emoji != null) {
      await (FontLoader('HostEmoji')..addFont(
            Future.value(ByteData.sublistView(emoji.readAsBytesSync())),
          ))
          .load();
    }
  });

  /// Fills [parla] with the scene: everything after the first photo
  /// sending and queued, or, when [failed], everything after the first
  /// failed together.
  void scene({required bool failed}) {
    parla = addFakeChat(
      client,
      '!parla${run++}:x',
      'Parla Hoelter',
      partner: '@parla:x',
    );
    for (final (user, name) in [('@parla:x', 'Parla'), ('@me:x', 'Me')]) {
      parla.setState(
        StrippedStateEvent(
          type: EventTypes.RoomMember,
          content: {'membership': 'join', 'displayname': name},
          senderId: user,
          stateKey: user,
        ),
      );
    }
    final now = DateTime.now();
    Event text(
      String id,
      String body, {
      bool own = false,
      EventStatus status = EventStatus.synced,
    }) => Event(
      content: {'msgtype': MessageTypes.Text, 'body': body},
      type: EventTypes.Message,
      eventId: id,
      senderId: own ? '@me:x' : '@parla:x',
      originServerTs: now.subtract(const Duration(seconds: 30)),
      status: status,
      unsigned: status.isSent ? null : {'transaction_id': id},
      room: parla,
    );
    const scenes = [
      (ui.Color(0xFF6FA8DC), ui.Color(0xFF3B6E3B)),
      (ui.Color(0xFF8E7CC3), ui.Color(0xFF4A5D23)),
      (ui.Color(0xFFE69138), ui.Color(0xFF5B4636)),
      (ui.Color(0xFF45818E), ui.Color(0xFF274E13)),
    ];
    Event photo(int i, EventStatus status) {
      final id = status.isSent ? '\$photo$i' : 'txn-photo-$i';
      MxcImage.prime(
        cacheName: parla.id,
        cacheKey: id,
        bytes: _photo(i, scenes[i].$1, scenes[i].$2),
        pin: true,
      );
      return Event(
        content: {
          'msgtype': MessageTypes.Image,
          'body': 'PXL_20261204_18415$i.jpg',
          'filename': 'PXL_20261204_18415$i.jpg',
          if (status.isSent) 'url': 'mxc://x/photo$i',
          'info': {'mimetype': 'image/jpeg', 'w': 400, 'h': 300},
        },
        type: EventTypes.Message,
        eventId: id,
        senderId: '@me:x',
        originServerTs: now.subtract(const Duration(seconds: 40)),
        status: status,
        unsigned: status.isSent ? null : {'transaction_id': id},
        room: parla,
      );
    }

    final unsent = failed ? EventStatus.error : EventStatus.sending;
    parla.timelineEvents = [
      text(r'$ask', 'Did you get good ones today? 📸'),
      photo(0, EventStatus.synced),
      if (!failed) photo(1, EventStatus.sending),
      photo(2, unsent),
      photo(3, unsent),
      text('txn-text-1', _firstText, own: true, status: unsent),
      text('txn-text-2', _secondText, own: true, status: unsent),
    ];
    parla.lastEvent = parla.timelineEvents!.last;
    // The queue as the send left it: one cluster, each message waiting for
    // the one before it, or failed together after the connection dropped.
    final queue = SendQueue.of(parla);
    final sends = [
      for (final txid in [
        if (!failed) 'txn-photo-1',
        'txn-photo-2',
        'txn-photo-3',
        'txn-text-1',
        'txn-text-2',
      ])
        queue.enqueue(txid),
    ];
    if (failed) {
      for (final send in sends) {
        queue.finish(send, SendOutcome.failedTemporarily);
      }
    }
  }

  setUp(() async {
    client = await setUpFakeChatList('send order render');
    await AppSettings.sendTypingNotifications.setItem(false);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      ..setMockMessageHandler(
        'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
        (_) async =>
            const StandardMessageCodec().encodeMessage(<Object?>[null]),
      )
      ..setMockMethodCallHandler(
        const MethodChannel(AndroidSpellCheckService.channelName),
        (_) async => const <Object?>[],
      )
      ..setMockMethodCallHandler(_shortcuts, (_) async => null)
      ..setMockMethodCallHandler(
        const MethodChannel('com.ryanheise.just_audio.methods'),
        (call) async => <String, Object?>{},
      );
  });

  tearDown(() async {
    PlatformInfos.debugOperatingSystem = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      ..setMockMethodCallHandler(
        const MethodChannel(AndroidSpellCheckService.channelName),
        null,
      )
      ..setMockMethodCallHandler(_shortcuts, null);
    await AppSettings.sendTypingNotifications.setItem(true);
    tearDownFakeChatList(client);
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 60)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> save(WidgetTester tester, String name) async {
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(const ValueKey('shot')),
    );
    await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: _pixelRatio);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      File('$_out/$name.png')
        ..createSync(recursive: true)
        ..writeAsBytesSync(bytes!.buffer.asUint8List());
    });
  }

  Future<void> open(
    WidgetTester tester,
    Brightness brightness, {
    bool failed = false,
  }) async {
    scene(failed: failed);
    tester.view.physicalSize = _size * _pixelRatio;
    tester.view.devicePixelRatio = _pixelRatio;
    addTearDown(tester.view.reset);
    PlatformInfos.debugOperatingSystem = TargetPlatform.android.name;
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final prefs = await SharedPreferences.getInstance();
    final router = GoRouter(
      initialLocation: '/rooms/${parla.id}',
      routes: [
        GoRoute(
          path: '/rooms/:roomid',
          builder: (_, state) =>
              ChatPage(roomId: state.pathParameters['roomid']!),
        ),
      ],
    );
    await tester.pumpWidget(
      RepaintBoundary(
        key: const ValueKey('shot'),
        child: Provider<AppLock>.value(
          value: AppLock(),
          child: Provider<MatrixState>.value(
            value: _Matrix(client, prefs),
            child: MaterialApp.router(
              debugShowCheckedModeBanner: false,
              localizationsDelegates: L10n.localizationsDelegates,
              supportedLocales: L10n.supportedLocales,
              routerConfig: router,
              builder: (context, child) {
                final theme = FluffyThemes.buildTheme(context, brightness);
                return Theme(
                  data: theme.copyWith(
                    textTheme: theme.textTheme.apply(
                      fontFamilyFallback: const ['HostEmoji'],
                    ),
                  ),
                  child: child!,
                );
              },
            ),
          ),
        ),
      ),
    );
    await settle(tester);
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 11));
    debugDefaultTargetPlatformOverride = null;
  }

  for (final brightness in Brightness.values) {
    testWidgets('${brightness.name}_queue', skip: _emojiFont == null, (
      tester,
    ) async {
      await open(tester, brightness);
      expect(find.text('Queued'), findsWidgets);
      await save(tester, '${brightness.name}_queue');
      await close(tester);
    });

    testWidgets('${brightness.name}_menu', skip: _emojiFont == null, (
      tester,
    ) async {
      await open(tester, brightness);
      await tester.longPress(find.text(_firstText, findRichText: true));
      await settle(tester);
      expect(find.byKey(const ValueKey('message-menu')), findsOneWidget);
      expect(find.text('Cancel sending'), findsOneWidget);
      await save(tester, '${brightness.name}_menu');
      await close(tester);
    });

    testWidgets(
      '${brightness.name}_failed_timeline',
      skip: _emojiFont == null,
      (tester) async {
        await open(tester, brightness, failed: true);
        expect(find.byKey(const ValueKey('failed-send-marker')), findsWidgets);
        await save(tester, '${brightness.name}_failed_timeline');
        await close(tester);
      },
    );

    testWidgets('${brightness.name}_failed_menu', skip: _emojiFont == null, (
      tester,
    ) async {
      await open(tester, brightness, failed: true);
      await tester.longPress(find.text(_firstText, findRichText: true));
      await settle(tester);
      expect(find.text('Try again'), findsOneWidget);
      expect(find.text('Reply'), findsNothing);
      await save(tester, '${brightness.name}_failed_menu');
      await close(tester);
    });

    testWidgets('${brightness.name}_failed_sheet', skip: _emojiFont == null, (
      tester,
    ) async {
      await open(tester, brightness, failed: true);
      await tester.tap(find.byKey(const ValueKey('failed-send-marker')).last);
      await settle(tester);
      await save(tester, '${brightness.name}_failed_sheet');
      await close(tester);
    });
  }
}
