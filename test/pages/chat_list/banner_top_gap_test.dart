// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

import 'package:fluffychat/pages/chat_list/chat_list.dart';
import 'package:fluffychat/utils/release_notes/release_notes.dart';
import 'package:fluffychat/utils/release_notes/whats_new.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'chat_list_fakes.dart';

/// A banner over the chat list, such as What's new after an update, sits
/// below the status bar and the list's header right below the banner: the
/// status bar's height is left above the header only when no banner shows.
void main() {
  late FakeChatListClient client;

  setUp(() async {
    client = await setUpFakeChatList('banner top gap test');
    addFakeChat(client, '!grp:x', 'Squad Goals');
  });

  tearDown(() => tearDownFakeChatList(client));

  // A Pixel 10: 1080 by 2410 at density 2.625, with its 170 px status bar.
  const statusBar = 170 / 2.625;

  Future<void> pumpPhone(WidgetTester tester, {Size? size}) async {
    tester.view.devicePixelRatio = size == null ? 2.625 : 1;
    tester.view.physicalSize = size ?? const Size(1080, 2410);
    tester.view.padding = FakeViewPadding(top: size == null ? 170 : statusBar);
    addTearDown(tester.view.reset);
    await pumpFakeChatList(tester, client, brightness: Brightness.dark);
  }

  Future<void> showWhatsNew(WidgetTester tester) async {
    WhatsNew.showBanner(tester.element(find.byType(ChatList)), '2.13.0', [
      ReleaseNote(
        version: '2.13.0',
        date: DateTime(2026, 12),
        summary:
            'Pick photos right in the chat, choose which address you send '
            'from, and see sharper profile pictures.',
        sections: const [],
      ),
    ]);
    await tester.pumpAndSettle();
  }

  Rect banner(WidgetTester tester) =>
      tester.getRect(find.byKey(const ValueKey('whats-new-banner')));

  testWidgets('without a banner the header starts under the status bar', (
    tester,
  ) async {
    await pumpPhone(tester);
    final bar = tester.getRect(find.byType(AppBar));
    expect(bar.top, 0);
    expect(bar.bottom, closeTo(statusBar + 64, 0.01));
    expect(
      tester.getRect(find.text('All chats')).center.dy,
      closeTo(statusBar + 32, 0.01),
    );
    await finishFakeChatList(tester, client);
  });

  testWidgets('on a phone the header starts right below the banner', (
    tester,
  ) async {
    await pumpPhone(tester);
    await showWhatsNew(tester);

    // The banner runs from the top of the screen and keeps its content
    // clear of the status bar itself.
    expect(banner(tester).top, 0);
    final below = banner(tester).bottom;
    expect(below, greaterThan(statusBar + 64));
    final bar = tester.getRect(find.byType(AppBar));
    expect(bar.top, closeTo(below, 0.01));
    expect(bar.height, closeTo(64, 0.01));
    expect(
      tester.getRect(find.text('All chats')).center.dy,
      closeTo(below + 32, 0.01),
    );

    // Closed, the header is back under the status bar.
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    expect(tester.getRect(find.byType(AppBar)).top, 0);
    expect(
      tester.getRect(find.byType(AppBar)).bottom,
      closeTo(statusBar + 64, 0.01),
    );
    await finishFakeChatList(tester, client);
  });

  testWidgets('as the banner slides in the header never leaves a gap', (
    tester,
  ) async {
    await pumpPhone(tester);
    WhatsNew.showBanner(tester.element(find.byType(ChatList)), '2.13.0', [
      ReleaseNote(
        version: '2.13.0',
        date: DateTime(2026, 12),
        summary: 'Sharper profile pictures.',
        sections: const [],
      ),
    ]);
    await tester.pump();
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 25));
      final shown = banner(tester).height;
      final title = tester.getRect(find.text('All chats')).center.dy;
      // The title stays 32 below whichever is lower, the status bar or
      // the part of the banner shown so far.
      expect(
        title,
        closeTo((shown > statusBar ? shown : statusBar) + 32, 0.01),
      );
    }
    await tester.pumpAndSettle();
    await finishFakeChatList(tester, client);
  });

  testWidgets('in the wide layout the header starts right below the banner', (
    tester,
  ) async {
    await pumpPhone(tester, size: const Size(1280, 800));
    final noBanner = tester.getRect(find.byType(AppBar));
    expect(noBanner.top, 0);
    // The wide layout's bar is 72 high.
    expect(noBanner.height, closeTo(statusBar + 72, 0.01));

    await showWhatsNew(tester);
    final bar = tester.getRect(find.byType(AppBar));
    expect(bar.top, closeTo(banner(tester).bottom, 0.01));
    expect(bar.height, closeTo(72, 0.01));
    await finishFakeChatList(tester, client);
  });
}
