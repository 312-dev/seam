// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

import 'dart:async';

import 'package:fluffychat/config/routes.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/chat.dart';
import 'package:fluffychat/utils/android_spell_check.dart';
import 'package:fluffychat/utils/chat_windows/chat_windows.dart';
import 'package:fluffychat/utils/early_media_picker.dart';
import 'package:fluffychat/utils/pending_pick.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/widgets/chat_windows_host.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../pages/chat_list/chat_list_fakes.dart';
import '../utils/fake_chat_windows.dart';
import '../utils/fake_early_media_picker.dart';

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

/// A gallery pick lands in the composer that opened the picker, though the
/// window crosses the two-column width while the picker covers it: a phone
/// in landscape is laid out in portrait for a moment when it sleeps or the
/// picker turns it, and a desktop chat window can be resized.
void main() {
  late _Client client;
  late FakeChatListRoom room;
  late FakeEarlyMediaPicker picker;

  setUp(() async {
    client = await setUpFakeChatList<_Client>(
      'pick layout switch',
      create: (name, database) => _Client(name, database: database),
    );
    room = addFakeChat(client, '!c0:x', 'Payton Adams', partner: '@p:x');
    room.setMessages(['Hello']);
    picker = FakeEarlyMediaPicker();
    EarlyMediaPicker.override = picker;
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
      ..setMockMethodCallHandler(
        const MethodChannel('im.fluffychat.flutter_shortcuts_new'),
        (_) async => null,
      );
  });

  tearDown(() {
    EarlyMediaPicker.override = null;
    PlatformInfos.debugOperatingSystem = null;
    removeFakeChatWindows();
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

  ChatController chat(WidgetTester tester) =>
      tester.state<ChatController>(find.byType(ChatPageWithRoom));

  /// Opens the gallery in the chat, resizes the window through [sizes]
  /// while the picker is open and picks one video, which the composer that
  /// opened the picker, still there, has staged.
  Future<void> pickWhileResizing(
    WidgetTester tester, {
    required List<Size> sizes,
    bool inChatWindow = false,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = sizes.first;
    addTearDown(tester.view.reset);
    final prefs = await SharedPreferences.getInstance();
    Widget app = MaterialApp.router(
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      builder: (context, child) => Theme(
        data: FluffyThemes.buildTheme(context, Brightness.light),
        child: child!,
      ),
      routerConfig: GoRouter(
        initialLocation: '/rooms/${room.id}',
        routes: AppRoutes.routes,
      ),
    );
    if (inChatWindow) {
      final target = ChatWindowTarget.room(room.id);
      ChatWindows.instance.open(target, title: 'Payton Adams');
      app = ChatWindowScope(
        target: target,
        handle: ChatWindows.instance.windows[target]!,
        child: app,
      );
    }
    await tester.pumpWidget(
      Provider<MatrixState>.value(value: _Matrix(client, prefs), child: app),
    );
    await settle(tester);

    // Composer + > Gallery; the picker stays open until Done.
    final opener = chat(tester);
    picker.answer = Completer();
    unawaited(opener.openGalleryAction());
    await tester.pump();
    expect(picker.pickOwners, hasLength(1));

    for (final size in sizes.skip(1)) {
      tester.view.physicalSize = size;
      await settle(tester);
    }

    // Done.
    picker.answer!.complete([
      const PickedMedia(
        id: 'v',
        uri: 'content://media/v',
        name: 'clip.mp4',
        mimeType: 'video/mp4',
      ),
    ]);
    await settle(tester);

    expect(chat(tester), same(opener), reason: 'the composer stays');
    final staged = opener.pendingAttachments;
    expect(staged, hasLength(1));
    expect((staged.single as PendingPickFile).media.id, 'v');
  }

  testWidgets('a phone in landscape, laid out in portrait for a moment', (
    tester,
  ) async {
    PlatformInfos.debugOperatingSystem = 'android';
    await pickWhileResizing(
      tester,
      sizes: const [Size(892, 412), Size(412, 892), Size(892, 412)],
    );
  });

  testWidgets('a desktop chat window resized narrow and back', (tester) async {
    PlatformInfos.debugOperatingSystem = 'windows';
    installFakeChatWindows();
    await pickWhileResizing(
      tester,
      sizes: const [Size(900, 700), Size(480, 700), Size(900, 700)],
      inChatWindow: true,
    );
  });
}
