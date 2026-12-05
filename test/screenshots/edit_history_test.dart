// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: implementation_imports, depend_on_referenced_packages

// Renders an edited message folded and with its history unfolded, dark theme
// at phone size, to PNG files under build/edit_history, to compare with the
// design mockup without a phone:
//
//   flutter test test/screenshots/edit_history_test.dart

import 'dart:io';
import 'dart:ui' as ui;

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/events/timeline_entry.dart';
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
import '../widgets/edit_history_harness.dart';

final _out = Directory('build/edit_history');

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

  testWidgets('edited message, folded and unfolded', (tester) async {
    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final base = DateTime(2026, 11, 20, 18, 2);
    Event text(String id, String body, String sender, DateTime at) => Event(
      content: {'msgtype': 'm.text', 'body': body},
      type: EventTypes.Message,
      eventId: id,
      senderId: sender,
      originServerTs: at,
      room: room,
    );
    Event edit(String id, String body, DateTime at) => Event(
      content: {
        'msgtype': 'm.text',
        'body': '* $body',
        'm.new_content': {'msgtype': 'm.text', 'body': body},
        'm.relates_to': {
          'rel_type': RelationshipTypes.edit,
          'event_id': r'$orig',
        },
      },
      type: EventTypes.Message,
      eventId: id,
      senderId: client.userID!,
      originServerTs: at,
      room: room,
    );
    final other = text(
      r'$other',
      'What time tomorrow?',
      '@parla:example.org',
      base.subtract(const Duration(minutes: 1)),
    );
    final orig = text(
      r'$orig',
      "Let's do 7 at the Italian place",
      client.userID!,
      base,
    );
    final timeline =
        Timeline(
            room: room,
            chunk: TimelineChunk(events: [orig, other]),
          )
          ..addAggregatedEvent(
            edit(
              r'$e1',
              "Let's do 7:30 at the Italian place",
              base.add(const Duration(minutes: 1)),
            ),
          )
          ..addAggregatedEvent(
            edit(
              r'$e2',
              "Let's do 7:30 at the Italian place on Clark",
              base.add(const Duration(minutes: 3)),
            ),
          );
    final entries = TimelineEntries.of(timeline);
    String? open;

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
            home: StatefulBuilder(
              builder: (context, setState) {
                final interaction = EditHistoryInteraction(
                  open: () => open,
                  setOpen: (id) => setState(() => open = id),
                );
                return Scaffold(
                  appBar: AppBar(title: const Text('Parla Hoelter')),
                  body: Column(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      for (var i = entries.events.length - 1; i >= 0; i--)
                        TimelineEntry(
                          entries: entries,
                          index: i,
                          expandedStateGroups: {},
                          interaction: interaction,
                        ),
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await capture(tester, 'folded');

    await tester.tap(find.text('(edited)'));
    await tester.pumpAndSettle();
    await capture(tester, 'unfolded');

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 1));
  });
}
