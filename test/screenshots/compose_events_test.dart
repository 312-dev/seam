// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: implementation_imports, depend_on_referenced_packages

import 'dart:io';
import 'dart:ui' as ui;

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:fluffychat/widgets/read_only_conversation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:matrix/src/models/timeline_chunk.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../utils/message_search/search_test_client.dart';
import '../utils/state_event_fixtures.dart';

class _FakeMatrix extends MatrixState {
  final Client fakeClient;

  _FakeMatrix(this.fakeClient);

  @override
  Client get client => fakeClient;
}

/// Writes the compose screen's history of a bridged chat whose bridge
/// renamed it and changed its avatar over and over, light and dark, to
/// `build/compose_events/`, for checking by eye that the runs fold.
final _out = Directory('build/compose_events');

void main() {
  late Client client;
  late BridgedChatFixture chat;

  setUpAll(() async {
    _out.createSync(recursive: true);
    SharedPreferences.setMockInitialValues({});
    await AppSettings.init(loadWebConfigFile: false);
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
  });

  setUp(() async {
    client = await createSearchTestClient();
    chat = BridgedChatFixture(
      client.rooms.firstWhere((room) => room.isDirectChat),
    );
  });

  tearDown(() => client.dispose(closeDatabase: true));

  /// Newest first: a reply, a run of eleven renames and avatar changes, a
  /// message, and an older run of six.
  List<Event> history() => [
    chat.message('Sounds good, see you then', minute: 50),
    for (var i = 48; i >= 38; i--)
      i % 3 == 0
          ? chat.gloriaRenamed(minute: i)
          : i.isEven
          ? chat.botRenamed(minute: i)
          : chat.botChangedAvatar(minute: i),
    chat.message('Are we still on for dinner?', minute: 10),
    for (var i = 6; i >= 1; i--)
      i.isEven ? chat.botRenamed(minute: i) : chat.botChangedAvatar(minute: i),
  ];

  for (final brightness in Brightness.values) {
    testWidgets('compose history ${brightness.name}', (tester) async {
      tester.view.physicalSize = const Size(1080, 2000);
      tester.view.devicePixelRatio = 2.625;
      addTearDown(tester.view.reset);
      final timeline = Timeline(
        room: chat.room,
        chunk: TimelineChunk(events: history()),
      );
      await tester.pumpWidget(
        Provider<MatrixState>.value(
          value: _FakeMatrix(client),
          child: MaterialApp(
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            home: Builder(
              builder: (context) => Theme(
                data: FluffyThemes.buildTheme(context, brightness),
                child: Builder(
                  builder: (context) => Scaffold(
                    appBar: AppBar(title: const Text('New chat')),
                    body: ReadOnlyConversation(
                      open: (_) async => timeline,
                      listKey: const ValueKey('compose-history'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      var boundary = tester.renderObject(find.byType(Scaffold));
      while (!boundary.isRepaintBoundary) {
        boundary = boundary.parent!;
      }
      final layer = boundary.debugLayer! as OffsetLayer;
      final bytes = await tester.runAsync(() async {
        final image = await layer.toImage(
          boundary.paintBounds,
          pixelRatio: tester.view.devicePixelRatio,
        );
        return image.toByteData(format: ui.ImageByteFormat.png);
      });
      File(
        '${_out.path}/compose_history_${brightness.name}.png',
      ).writeAsBytesSync(bytes!.buffer.asUint8List());
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 1));
    });
  }
}
