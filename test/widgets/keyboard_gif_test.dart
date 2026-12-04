// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/chat.dart';
import 'package:fluffychat/widgets/app_lock.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../pages/chat_list/chat_list_fakes.dart';

class _Matrix extends FakeMatrix {
  _Matrix(super.fakeClient, super.prefs);

  @override
  bool get isMultiAccount => false;
}

/// A GIF the keyboard inserts (Gboard's GIF tab, through Android's rich
/// content insertion) is staged as an attachment chip like a picked photo,
/// and goes out only when the composer is sent.
void main() {
  late FakeChatListClient client;
  late FakeChatListRoom room;

  setUp(() async {
    client = await setUpFakeChatList('keyboard gif');
    room = addFakeChat(client, '!grp:x', 'Squad Goals')..recordFiles = true;
  });

  tearDown(() => tearDownFakeChatList(client));

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<ChatController> open(WidgetTester tester) async {
    tester.view.physicalSize = const Size(400, 900);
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

  /// Inserts a GIF into the composer as a keyboard does.
  Future<void> insertGif(WidgetTester tester) async {
    final field = tester.widget<TextField>(
      find.descendant(
        of: find.byType(ChatPageWithRoom),
        matching: find.byWidgetPredicate(
          (w) => w is TextField && w.contentInsertionConfiguration != null,
        ),
      ),
    );
    await tester.runAsync(
      () async => field.contentInsertionConfiguration!.onContentInserted(
        KeyboardInsertedContent(
          mimeType: 'image/gif',
          uri: 'content://com.google.android.inputmethod.latin/gif/123',
          data: Uint8List.fromList(const [0x47, 0x49, 0x46, 0x38]),
        ),
      ),
    );
    await settle(tester);
  }

  testWidgets('a keyboard GIF is staged as a chip, not sent', (tester) async {
    final chat = await open(tester);
    chat.sendController.text = 'look at this';
    await insertGif(tester);

    expect(room.sentFiles, isEmpty, reason: 'nothing sent at insert');
    expect(chat.pendingAttachments.map((f) => f.name), [
      '123.gif',
    ], reason: 'staged as a chip');
    expect(chat.sendController.text, 'look at this');
  });

  testWidgets('the staged GIF goes out when the composer is sent', (
    tester,
  ) async {
    final chat = await open(tester);
    await insertGif(tester);
    expect(room.sentFiles, isEmpty);

    await tester.runAsync(chat.send);
    await settle(tester);

    expect(room.sentFiles.map((f) => f.name), ['123.gif']);
    expect(chat.pendingAttachments, isEmpty);
  });
}
