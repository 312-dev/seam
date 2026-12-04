// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:cross_file/cross_file.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/attachment_panel.dart';
import 'package:fluffychat/pages/chat/chat.dart';
import 'package:fluffychat/utils/android_spell_check.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/widgets/app_lock.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../pages/chat_list/chat_list_fakes.dart';

/// A client whose homeserver advertises delayed events (MSC4140), the
/// scheduled messages Schedule message needs, when [schedules] is set.
class _Client extends FakeChatListClient {
  _Client(super.clientName, {required super.database});

  bool schedules = false;

  @override
  Future<GetVersionsResponse> getVersions({
    Duration cacheLifetime = const Duration(days: 3),
    bool throwOnUpdateFailure = false,
  }) async => GetVersionsResponse(
    versions: ['v1.11'],
    unstableFeatures: {'org.matrix.msc4140': schedules},
  );
}

class _Matrix extends FakeMatrix {
  _Matrix(super.fakeClient, super.prefs);

  @override
  bool get isMultiAccount => false;
}

/// The add button opens a menu on desktop and a panel on phones, both
/// offering Schedule message where the homeserver can hold a message.
void main() {
  late _Client client;
  late FakeChatListRoom room;

  setUp(() async {
    client = await setUpFakeChatList(
      'attach menu',
      create: (name, database) => _Client(name, database: database),
    );
    room = addFakeChat(client, '!grp:x', 'Squad Goals');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      ..setMockMessageHandler(
        'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
        (_) async =>
            const StandardMessageCodec().encodeMessage(<Object?>[null]),
      )
      // Android's spell checker, which finds no typos here.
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

  Future<ChatController> open(
    WidgetTester tester, {
    required bool phone,
  }) async {
    PlatformInfos.debugOperatingSystem = phone ? 'android' : 'windows';
    tester.view.physicalSize = phone
        ? const Size(412, 900)
        : const Size(1000, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final prefs = await SharedPreferences.getInstance();
    final router = GoRouter(
      initialLocation: '/chat',
      routes: [
        GoRoute(
          path: '/chat',
          builder: (_, _) => ChatPage(roomId: room.id),
        ),
      ],
    );
    await tester.pumpWidget(
      Provider<AppLock>.value(
        value: AppLock(),
        child: Provider<MatrixState>.value(
          value: _Matrix(client, prefs),
          child: MaterialApp.router(
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            routerConfig: router,
          ),
        ),
      ),
    );
    await settle(tester);
    return tester.state<ChatController>(find.byType(ChatPageWithRoom));
  }

  Future<void> tapAdd(WidgetTester tester) async {
    await tester.tap(find.byKey(const ValueKey('composer-attach')));
    await settle(tester);
  }

  Finder menuItem(String label) => find.widgetWithText(MenuItemButton, label);

  const schedule = 'Schedule message…';

  group('desktop', () {
    testWidgets('the add button opens a menu, not the panel', (tester) async {
      final chat = await open(tester, phone: false);
      await tapAdd(tester);
      expect(chat.showAttachmentPanel, isFalse);
      expect(tester.getSize(find.byType(AttachmentPanel)).height, 0);
      expect(menuItem('Gallery'), findsOneWidget);
      expect(menuItem('Files'), findsOneWidget);
      expect(menuItem('Poll'), findsOneWidget);
      expect(menuItem('Camera'), findsNothing);
      // A second press closes it.
      await tapAdd(tester);
      expect(menuItem('Gallery'), findsNothing);
    });

    testWidgets('Schedule message shows only where the homeserver can hold '
        'a message', (tester) async {
      await open(tester, phone: false);
      await tapAdd(tester);
      expect(menuItem(schedule), findsNothing);
    });

    testWidgets('Schedule message schedules the typed text', (tester) async {
      client.schedules = true;
      final chat = await open(tester, phone: false);
      chat.sendController.text = 'Waffle House at 9?';
      await settle(tester);
      await tapAdd(tester);
      await tester.tap(menuItem(schedule));
      await settle(tester);
      // The time is picked for the typed text, date first.
      expect(find.byType(DatePickerDialog), findsOneWidget);
    });

    testWidgets('Schedule message with staged files says only text can be '
        'scheduled', (tester) async {
      client.schedules = true;
      final chat = await open(tester, phone: false);
      chat.sendController.text = 'Waffle House at 9?';
      chat.addPendingAttachments([
        XFile.fromData(
          Uint8List(16),
          name: 'waffles.jpg',
          mimeType: 'image/jpeg',
        ),
      ]);
      await settle(tester);
      await tapAdd(tester);
      await tester.tap(menuItem(schedule));
      await settle(tester);
      expect(find.byType(DatePickerDialog), findsNothing);
      expect(
        find.text(
          'Only text can be scheduled. Send or remove the attachments first.',
        ),
        findsOneWidget,
      );
      expect(chat.pendingAttachments, hasLength(1));
      expect(chat.sendController.text, 'Waffle House at 9?');
    });

    testWidgets('Schedule message with nothing typed asks for text', (
      tester,
    ) async {
      client.schedules = true;
      await open(tester, phone: false);
      await tapAdd(tester);
      await tester.tap(menuItem(schedule));
      await settle(tester);
      expect(find.byType(DatePickerDialog), findsNothing);
      expect(
        find.text('Type a message first, then schedule it.'),
        findsOneWidget,
      );
    });
  });

  group('phone', () {
    testWidgets('the add button opens the panel, with Schedule message '
        'where supported', (tester) async {
      client.schedules = true;
      final chat = await open(tester, phone: true);
      chat.sendController.text = 'Waffle House at 9?';
      await settle(tester);
      await tapAdd(tester);
      expect(chat.showAttachmentPanel, isTrue);
      expect(find.byType(MenuItemButton), findsNothing);
      expect(find.bySemanticsLabel(schedule), findsOneWidget);
      await tester.tap(find.bySemanticsLabel(schedule));
      await settle(tester);
      expect(find.byType(DatePickerDialog), findsOneWidget);
    });

    testWidgets('no Schedule message where the homeserver cannot hold one', (
      tester,
    ) async {
      final chat = await open(tester, phone: true);
      await tapAdd(tester);
      expect(chat.showAttachmentPanel, isTrue);
      expect(find.bySemanticsLabel(schedule), findsNothing);
    });

    testWidgets('the panel is as tall as its buttons', (tester) async {
      // A chat without location or polls: one row of four buttons.
      room.setState(
        StrippedStateEvent(
          type: 'com.beeper.room_features',
          content: {'max_text_length': 4096},
          senderId: '@bot:x',
          stateKey: '',
        ),
      );
      final chat = await open(tester, phone: true);
      await tapAdd(tester);
      expect(chat.showAttachmentPanel, isTrue);
      final panel = tester.getRect(find.byType(AttachmentPanel));
      final buttons = tester.getRect(
        find.descendant(
          of: find.byType(AttachmentPanel),
          matching: find.byType(Wrap),
        ),
      );
      // The grid's bottom padding, then the panel ends.
      expect(panel.bottom, moreOrLessEquals(buttons.bottom + 16));
      expect(panel.height, lessThan(200));
    });
  });
}
