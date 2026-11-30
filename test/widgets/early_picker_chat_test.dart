// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

import 'dart:io';
import 'dart:ui' as ui;

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/chat.dart';
import 'package:fluffychat/utils/early_media_picker.dart';
import 'package:fluffychat/utils/pending_pick.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:fluffychat/widgets/mxc_image.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../pages/chat_list/chat_list_fakes.dart';
import '../utils/fake_early_media_picker.dart';

class _Matrix extends FakeMatrix {
  _Matrix(super.fakeClient, super.prefs);

  @override
  bool get isMultiAccount => false;
}

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<Uint8List> _png() async {
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder).drawRect(
    const ui.Rect.fromLTWH(0, 0, 9, 16),
    ui.Paint()..color = const ui.Color(0xFF1E88E5),
  );
  final image = await recorder.endRecording().toImage(9, 16);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  return data!.buffer.asUint8List();
}

PickedMedia _media(String id, String name, String mime) =>
    PickedMedia(id: id, uri: 'content://media/$id', name: name, mimeType: mime);

void main() {
  late FakeChatListClient client;
  late FakeChatListRoom room;
  late FakeEarlyMediaPicker picker;

  setUp(() async {
    client = await setUpFakeChatList('early picker');
    room = addFakeChat(client, '!self:x', 'Gray Adams', partner: '@gray:x');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('com.ryanheise.just_audio.methods'),
          (_) async => <String, Object?>{},
        );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler(
          'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
          (_) async =>
              const StandardMessageCodec().encodeMessage(<Object?>[null]),
        );
  });

  tearDown(() {
    EarlyMediaPicker.override = null;
    MxcImage.clearCache(room.id);
    tearDownFakeChatList(client);
  });

  Future<ChatController> pumpChat(WidgetTester tester) async {
    tester.view.physicalSize = const Size(412 * 2, 760 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    room.setMessages(['Hello']);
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
      Provider<MatrixState>.value(
        value: _Matrix(client, prefs),
        child: MaterialApp.router(
          debugShowCheckedModeBanner: false,
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          routerConfig: router,
          builder: (context, child) => Theme(
            data: FluffyThemes.buildTheme(context, Brightness.dark),
            child: child!,
          ),
        ),
      ),
    );
    await settle(tester);
    return tester.state<ChatController>(find.byType(ChatPageWithRoom));
  }

  testWidgets('the tiles come up at once, in order, each with a ring until '
      'its copy is done, and a removed tile cancels its copy', (tester) async {
    final frame = (await tester.runAsync(_png))!;
    picker = FakeEarlyMediaPicker(frame: frame);
    EarlyMediaPicker.override = picker;
    final chat = await pumpChat(tester);

    chat.stagePicked([
      _media('a', 'one.jpg', 'image/jpeg'),
      _media('b', 'two.mp4', 'video/mp4'),
    ], picker);
    await settle(tester);
    expect(chat.pendingAttachments, hasLength(2));
    expect(
      chat.pendingAttachments.map((f) => (f as PendingPickFile).media.id),
      ['a', 'b'],
    );
    expect(find.byKey(const ValueKey('copy-ring')), findsNWidgets(2));
    expect(find.byType(Image), findsWidgets, reason: 'thumbnails show');

    // The first copy finishes (a file that is really there); the second
    // tile is removed mid-copy.
    final file = File('${Directory.systemTemp.path}/early_picker_one.jpg')
      ..writeAsBytesSync(frame);
    addTearDown(file.deleteSync);
    picker.finish('a', file.path);
    chat.removePendingAttachment(chat.pendingAttachments.last);
    await settle(tester);
    expect(find.byKey(const ValueKey('copy-ring')), findsNothing);
    expect(chat.pendingAttachments, hasLength(1));
    expect(picker.cancelled, ['b']);
  });

  testWidgets('an unreadable item loses its tile and shows a notice', (
    tester,
  ) async {
    picker = FakeEarlyMediaPicker();
    EarlyMediaPicker.override = picker;
    final chat = await pumpChat(tester);
    chat.stagePicked([_media('c', 'cloud.mp4', 'video/mp4')], picker);
    await settle(tester);
    expect(chat.pendingAttachments, hasLength(1));
    picker.fail('c');
    await settle(tester);
    expect(chat.pendingAttachments, isEmpty);
    expect(find.text("Couldn't read that photo or video"), findsOneWidget);
  });

  testWidgets('leaving the chat cancels the copies of tiles still staged', (
    tester,
  ) async {
    picker = FakeEarlyMediaPicker();
    EarlyMediaPicker.override = picker;
    final chat = await pumpChat(tester);
    chat.stagePicked([
      _media('d', 'one.jpg', 'image/jpeg'),
      _media('e', 'two.jpg', 'image/jpeg'),
    ], picker);
    await settle(tester);
    await tester.pumpWidget(const SizedBox());
    await settle(tester);
    expect(picker.cancelled, ['d', 'e']);
  });

  testWidgets('a pick the activity held while it was recreated is staged '
      'only in the chat that opened the picker', (tester) async {
    final owner = pickOwnerKey(
      userId: client.userID,
      contactId: null,
      roomId: room.id,
    );
    picker = FakeEarlyMediaPicker()
      ..lost = [_media('f', 'lost.jpg', 'image/jpeg')]
      ..lostOwner = owner;
    EarlyMediaPicker.override = picker;
    final chat = await pumpChat(tester);
    await settle(tester);
    expect(picker.takeLostOwners, [owner]);
    expect(chat.pendingAttachments, hasLength(1));
    expect(picker.lost, isEmpty);
  });

  testWidgets('a pick opened for another chat is dropped, not staged here', (
    tester,
  ) async {
    picker = FakeEarlyMediaPicker()
      ..lost = [_media('g', 'other.jpg', 'image/jpeg')]
      ..lostOwner = pickOwnerKey(
        userId: client.userID,
        contactId: null,
        roomId: '!another:x',
      );
    EarlyMediaPicker.override = picker;
    final chat = await pumpChat(tester);
    await settle(tester);
    expect(chat.pendingAttachments, isEmpty);
    expect(picker.lost, isEmpty, reason: 'dropped, so no later chat gets it');
  });

  testWidgets('the gallery opens for this chat and stages its choice', (
    tester,
  ) async {
    picker = FakeEarlyMediaPicker(
      picks: [_media('h', 'chosen.jpg', 'image/jpeg')],
    );
    EarlyMediaPicker.override = picker;
    final chat = await pumpChat(tester);
    await chat.openGalleryAction();
    await settle(tester);
    expect(picker.pickOwners, [
      pickOwnerKey(userId: client.userID, contactId: null, roomId: room.id),
    ]);
    expect(chat.pendingAttachments, hasLength(1));
  });

  testWidgets('a removed tile whose copy had finished deletes the copy', (
    tester,
  ) async {
    picker = FakeEarlyMediaPicker();
    EarlyMediaPicker.override = picker;
    final chat = await pumpChat(tester);
    chat.stagePicked([_media('i', 'done.jpg', 'image/jpeg')], picker);
    final file = File('${Directory.systemTemp.path}/early_picker_done.jpg')
      ..writeAsBytesSync([1]);
    addTearDown(file.deleteSync);
    picker.finish('i', file.path);
    await settle(tester);
    chat.removePendingAttachment(chat.pendingAttachments.single);
    expect(picker.cancelled, ['i']);
  });
}
