// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages, implementation_imports

import 'dart:async';

import 'package:cross_file/cross_file.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/composer_attachments.dart';
import 'package:fluffychat/pages/chat/events/link_preview_card.dart';
import 'package:fluffychat/pages/new_private_chat/compose_widgets.dart';
import 'package:fluffychat/pages/share_sheet/share_sheet_page.dart';
import 'package:fluffychat/utils/link_preview.dart';
import 'package:fluffychat/utils/message_effects.dart';
import 'package:fluffychat/utils/new_chat/new_chat_search.dart';
import 'package:fluffychat/utils/new_chat/new_group.dart';
import 'package:fluffychat/utils/share_items.dart';
import 'package:fluffychat/utils/share_sheet.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:matrix/src/models/timeline_chunk.dart';
import 'package:provider/provider.dart';
import 'package:receive_sharing_intent/receive_sharing_intent.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat_list/chat_list_fakes.dart';

/// New chat with nothing to load and a send that only notes what went.
class _Delivery extends NewChatDelivery {
  final List<String> sent = [];

  @override
  Future<void> loadSources(Client client, NewChatSources sources) async =>
      sources.onChanged();

  @override
  Future<bool> hasBridges(Client client) async => false;

  @override
  Future<Timeline> openTimeline(
    ExistingChat chat, {
    void Function()? onUpdate,
  }) async => Timeline(
    room: chat.room,
    chunk: TimelineChunk(events: []),
  );

  @override
  Future<LinkPreviewData?> linkPreview(Client client, Uri url) async =>
      LinkPreviewData(
        url: url,
        title: 'The 14 best bowls of ramen in Chicago',
        siteName: 'chicago.eater.com',
      );

  @override
  Future<void> sendShare(
    BuildContext context,
    Room room,
    SharePayload payload, {
    MessageEffect? effect,
    void Function()? onSending,
  }) async {
    onSending?.call();
    sent.add('${room.id}: ${payload.files.length} "${payload.text}"');
  }
}

const _link = 'https://chicago.eater.com/ramen';

void main() {
  late FakeChatListClient client;
  late _Delivery delivery;
  final calls = <MethodCall>[];
  const channel = MethodChannel('chat.fluffy.fluffychat/share_sheet');

  setUp(() async {
    client = await setUpFakeChatList('share sheet page');
    addFakeChat(client, '!mia:x', 'Mia Chen', partner: '@imessage_mia:x');
    addFakeChat(client, '!jordan:x', 'Jordan Lee', partner: '@jordan:x');
    delivery = _Delivery();
    calls.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          return null;
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    ShareSheet.target = null;
    tearDownFakeChatList(client);
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  /// The share page with [shared] as what another app shared, sent to the
  /// chat [target] picked in Android's Direct Share, if any.
  Future<void> open(
    WidgetTester tester,
    List<SharedMediaFile> shared, {
    String? target,
  }) async {
    ReceiveSharingIntent.setMockValues(
      initialMedia: shared,
      mediaStream: const Stream.empty(),
    );
    ShareSheet.target = target;
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      Provider<MatrixState>.value(
        value: FakeMatrix(client, prefs),
        child: MaterialApp(
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: ShareSheetPage(delivery: delivery),
        ),
      ),
    );
    await settle(tester);
    await settle(tester);
  }

  Future<void> done(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 11));
  }

  testWidgets('a link sent with Direct Share opens with the person and its '
      'preview', (tester) async {
    await open(tester, [
      SharedMediaFile(path: _link, type: SharedMediaType.url),
    ], target: '!mia:x');
    expect(find.text('Send to'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(RecipientField),
        matching: find.text('Mia Chen'),
      ),
      findsOneWidget,
    );
    expect(find.byType(LinkPreviewCard), findsOneWidget);
    expect(find.byKey(const ValueKey('share-sheet-recent')), findsOneWidget);
    expect(find.byType(ComposeBar), findsOneWidget);
    await done(tester);
  });

  testWidgets('a photo is staged in the composer, text is in its field', (
    tester,
  ) async {
    await open(tester, [
      SharedMediaFile(
        path: 'C:/shared/ramen.png',
        type: SharedMediaType.image,
        mimeType: 'image/png',
      ),
      SharedMediaFile(path: 'Look at this', type: SharedMediaType.text),
    ]);
    final strip = tester.widget<ComposerAttachmentStrip>(
      find.byType(ComposerAttachmentStrip),
    );
    expect(
      [for (final XFile file in strip.files) file.path.split('/').last],
      ['ramen.png'],
    );
    expect(find.text('Look at this'), findsOneWidget);
    await done(tester);
  });

  testWidgets('sending folds the sheet away and confirms over the app that '
      'shared', (tester) async {
    await open(tester, [
      SharedMediaFile(path: _link, type: SharedMediaType.url),
    ], target: '!mia:x');
    await tester.tap(find.byKey(const ValueKey('compose-send')));
    await settle(tester);
    expect(delivery.sent, ['!mia:x: 0 "$_link"']);
    expect(find.byType(ComposeBar), findsNothing);
    expect(calls.map((c) => c.method), ['confirm']);
    expect(find.text('Sent to Mia Chen'), findsOneWidget);
    await tester.tap(find.text('View'));
    await settle(tester);
    expect(calls.last.method, 'openChat');
    expect(calls.last.arguments, startsWith('/rooms/'));
    await done(tester);
  });

  testWidgets('closing the sheet sends nothing and closes the window', (
    tester,
  ) async {
    await open(tester, [
      SharedMediaFile(path: _link, type: SharedMediaType.url),
    ], target: '!mia:x');
    await tester.tap(find.byKey(const ValueKey('share-sheet-close')));
    await settle(tester);
    expect(delivery.sent, isEmpty);
    expect(calls.map((c) => c.method), ['finish']);
    await done(tester);
  });

  testWidgets('swiping the sheet down sends nothing and closes the window', (
    tester,
  ) async {
    await open(tester, [
      SharedMediaFile(path: _link, type: SharedMediaType.url),
    ], target: '!mia:x');
    await tester.fling(find.text('Send to'), const Offset(0, 600), 2000);
    await settle(tester);
    expect(delivery.sent, isEmpty);
    expect(calls.map((c) => c.method), ['finish']);
    await done(tester);
  });
}
