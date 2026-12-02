// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

import 'dart:io';

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/chat.dart';
import 'package:fluffychat/pages/chat/events/message_detections.dart';
import 'package:fluffychat/utils/data_detectors/data_detections.dart';
import 'package:fluffychat/utils/data_detectors/data_detector_platform.dart';
import 'package:fluffychat/utils/data_detectors/detection.dart';
import 'package:fluffychat/utils/data_detectors/detection_actions.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/widgets/layouts/two_column_layout.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../pages/chat_list/chat_list_fakes.dart';
import '../utils/data_detectors/data_detector_fakes.dart';

class _Matrix extends FakeMatrix {
  _Matrix(super.fakeClient, super.prefs);

  @override
  bool get isMultiAccount => false;
}

/// The assist chips under the newest message with detections fit the chat
/// card however narrow the chat list's handle leaves it: a pair too wide
/// for one line takes two. A layout overflow fails the test on its own.
void main() {
  late FakeChatListClient client;
  var run = 0;

  // The app's font and icons, so the chips are as wide as they are in the
  // app.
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
    await (FontLoader(
          'MaterialIcons',
        )..addFont(Future.value(ByteData.sublistView(icons.readAsBytesSync()))))
        .load();
  });

  setUp(() async {
    PlatformInfos.debugOperatingSystem = 'windows';
    client = await setUpFakeChatList('detection chips overflow');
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

  /// [body] from [sender], the newest message of a chat open in an 864
  /// wide window, beside a chat list [listWidth] wide.
  Future<void> open(
    WidgetTester tester, {
    required double? listWidth,
    required String sender,
    required String body,
    Size window = const Size(864, 820),
  }) async {
    tester.view.physicalSize = window;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    if (listWidth != null) await AppSettings.chatListWidth.setItem(listWidth);
    final room = addFakeChat(client, '!grp$run:x', 'Squad Goals');
    final prefs = await SharedPreferences.getInstance();
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => listWidth == null
              // A chat window: the chat on its own.
              ? ChatPage(roomId: room.id)
              : TwoColumnLayout(
                  mainView: const SizedBox.expand(),
                  sideView: ChatPage(roomId: room.id),
                ),
        ),
      ],
    );
    await tester.pumpWidget(
      Provider<MatrixState>.value(
        value: _Matrix(client, prefs),
        child: MaterialApp.router(
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          routerConfig: router,
          builder: (context, child) => Theme(
            data: FluffyThemes.buildTheme(context, Brightness.light),
            child: child!,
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
                      content: {'msgtype': 'm.text', 'body': body},
                      senderId: sender,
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
  }

  List<String> chipLabels(WidgetTester tester) => [
    for (final chip in tester.widgetList<ActionChip>(find.byType(ActionChip)))
      (chip.label as Text).data!,
  ];

  /// The chat card.
  Rect card(WidgetTester tester) => tester.getRect(
    find
        .ancestor(
          of: find.byType(ChatPageWithRoom),
          matching: find.byType(ClipRRect),
        )
        .first,
  );

  List<Rect> chipRects(WidgetTester tester) => [
    for (final chip in tester.widgetList<ActionChip>(find.byType(ActionChip)))
      tester.getRect(find.byWidget(chip)),
  ];

  const twoDates =
      'Moved from Friday December 4 at 3pm to Monday December 7 at 10am';
  const placeAndDate =
      'See you at 3456 Chelsea Park Lane Apt D, Peachtree Corners GA 30092 '
      'on Monday December 7 at 10am';
  const flightAndDate = 'Landing on DL 1234 on Monday December 7 at 10am';

  for (final (listWidth, what) in [
    // The card at its narrowest: 864 - 80 - 396 - 8.
    (560.0, 'at its narrowest, 380'),
    (380.0, 'at 396'),
    (300.0, 'at 476'),
  ]) {
    for (final (sender, side) in [
      ('@drew:x', 'from someone else'),
      ('@me:x', 'of my own'),
    ]) {
      for (final (body, labels) in [
        (twoDates, ['Add to calendar', 'Add to calendar']),
        (placeAndDate, ['Map', 'Add to calendar']),
        (flightAndDate, ['Track flight', 'Add to calendar']),
      ]) {
        testWidgets('${labels.join(' and ')} chips fit a chat card $what, '
            'under a message $side', (tester) async {
          await open(tester, listWidth: listWidth, sender: sender, body: body);
          expect(chipLabels(tester), labels);
          final bounds = card(tester);
          final rects = chipRects(tester);
          for (final rect in rects) {
            expect(rect.left, greaterThanOrEqualTo(bounds.left));
            expect(rect.right, lessThanOrEqualTo(bounds.right));
          }
          if (listWidth == 300) {
            // Room for both: side by side, 8 apart, as ever.
            expect(rects[1].top, rects[0].top);
            expect(rects[1].left - rects[0].right, 8);
          }
        });
      }
    }
  }

  group('in a chat window at its narrowest, 320', () {
    for (final (sender, end) in [('@drew:x', false), ('@me:x', true)]) {
      testWidgets('two chips go one under the other, 8 apart, lined up on '
          'the ${end ? 'right under my own message' : 'left'}', (tester) async {
        await open(
          tester,
          listWidth: null,
          sender: sender,
          body: twoDates,
          window: const Size(320, 720),
        );
        final rects = chipRects(tester);
        expect(rects, hasLength(2));
        expect(rects[1].top - rects[0].bottom, 8);
        if (end) {
          expect(rects[1].right, rects[0].right);
        } else {
          expect(rects[1].left, rects[0].left);
        }
      });
    }
  });

  group('DetectionChips in a box too narrow for both', () {
    const detections = [
      Detection(type: DetectionType.address, start: 0, end: 4, text: 'here'),
      Detection(type: DetectionType.dateTime, start: 5, end: 9, text: 'then'),
    ];
    DetectionAction actionOf(Detection detection) => DetectionAction(
      title: detection.type == DetectionType.address
          ? 'Map'
          : 'Add to calendar',
      icon: Icons.event_outlined,
    );

    for (final alignEnd in [false, true]) {
      testWidgets('line up on the ${alignEnd ? 'right' : 'left'}', (
        tester,
      ) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Material(
              child: Align(
                alignment: Alignment.topLeft,
                child: SizedBox(
                  width: 200,
                  child: DetectionChips(
                    detections: detections,
                    actionOf: actionOf,
                    onPressed: (_, _) {},
                    alignEnd: alignEnd,
                  ),
                ),
              ),
            ),
          ),
        );
        final rects = chipRects(tester);
        expect(rects[1].top - rects[0].bottom, 8);
        // Map is the narrower.
        expect(rects[0].width, lessThan(rects[1].width));
        if (alignEnd) {
          expect(rects[0].right, rects[1].right);
        } else {
          expect(rects[0].left, rects[1].left);
        }
      });
    }
  });
}
