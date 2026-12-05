// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: implementation_imports, depend_on_referenced_packages

// Renders a failed message and its options sheet, dark theme at phone size,
// to PNG files under build/failed_send, to compare with the design mockup
// without a phone:
//
//   flutter test test/screenshots/failed_send_test.dart

import 'dart:io';
import 'dart:ui' as ui;

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/events/message.dart';
import 'package:fluffychat/pages/chat/failed_send_sheet.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:matrix/src/models/timeline_chunk.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../utils/message_search/search_test_client.dart';

final _out = Directory('build/failed_send');

class _FakeMatrix extends MatrixState {
  final Client fakeClient;
  _FakeMatrix(this.fakeClient);

  @override
  Client get client => fakeClient;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Client client;
  late Room room;

  setUpAll(() async {
    _out.createSync(recursive: true);
    SharedPreferences.setMockInitialValues({});
    await AppSettings.init(loadWebConfigFile: false);
    client = await createSearchTestClient();
    room = client.rooms.firstWhere((room) => !room.isSpace);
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
    if (icons.existsSync()) {
      final iconLoader = FontLoader('MaterialIcons')
        ..addFont(Future.value(ByteData.sublistView(icons.readAsBytesSync())));
      await iconLoader.load();
    }
  });

  Event event(String id, String body, EventStatus status) => Event(
    content: {'msgtype': 'm.text', 'body': body},
    type: EventTypes.Message,
    eventId: id,
    senderId: client.userID!,
    originServerTs: DateTime(2026, 11, 20, 10, 58),
    status: status,
    room: room,
  );

  const imessage = Color(0xFF1E88E5);
  final key = GlobalKey();

  Future<void> capture(WidgetTester tester, String name) async {
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(key),
    );
    await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: 2);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      File(
        '${_out.path}/$name.png',
      ).writeAsBytesSync(bytes!.buffer.asUint8List());
      image.dispose();
    });
  }

  testWidgets('failed message and options sheet', (tester) async {
    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final sent = event(
      '\$a',
      "Ugh I can't wait to see my little furballs",
      EventStatus.synced,
    );
    final failed = event(
      '\$b',
      'Incredible. Did you see that?? God I love her.',
      EventStatus.error,
    );
    final timeline = Timeline(
      room: room,
      chunk: TimelineChunk(events: [failed, sent]),
    );
    Widget message(Event e, {Event? next, Event? previous}) => Message(
      e,
      nextEvent: next,
      previousEvent: previous,
      bigEmojis: const {},
      onSelect: (_) {},
      onInfoTab: (_) {},
      scrollToEventId: (_) {},
      onSwipe: () {},
      onMention: () {},
      onEdit: () {},
      enterThread: null,
      singleSelected: false,
      hideReactionPicker: true,
      timeline: timeline,
      networkColor: imessage,
      failedNetworkName: 'iMessage',
      onToggleTime: (_) {},
      onFailedOptions: (_) {},
    );

    await tester.pumpWidget(
      Provider<MatrixState>.value(
        value: _FakeMatrix(client),
        child: RepaintBoundary(
          key: key,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: ThemeData(
              brightness: Brightness.dark,
              fontFamily: 'GoogleSansFlex',
            ),
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            home: Builder(
              builder: (context) => Scaffold(
                appBar: AppBar(title: const Text('Parla Hoelter')),
                body: Column(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    message(sent, previous: failed),
                    message(failed, next: sent),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await capture(tester, 'failed_bubble');

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 1));
  });

  testWidgets('options sheet', (tester) async {
    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      RepaintBoundary(
        key: key,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: ThemeData(
            brightness: Brightness.dark,
            fontFamily: 'GoogleSansFlex',
          ),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: Builder(
            builder: (context) => Scaffold(
              appBar: AppBar(title: const Text('Parla Hoelter')),
              body: TextButton(
                onPressed: () => showModalBottomSheet<FailedSendChoice>(
                  context: context,
                  builder: (_) => FailedSendSheet(
                    preview:
                        'Incredible. Did you see that?? '
                        'God I love her.',
                    network: 'iMessage',
                    networkColor: imessage,
                    others: [
                      FailedSendTarget(
                        room: Room(id: '!gm:x', client: client),
                        name: 'Google Messages',
                        color: const Color(0xFF2E7D32),
                      ),
                    ],
                  ),
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await capture(tester, 'options_sheet');
  });
}
