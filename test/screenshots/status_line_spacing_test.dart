// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: implementation_imports, depend_on_referenced_packages

// Renders a run of messages from one sender with the time shown under the
// first, dark theme at phone size, to build/timestamp/<name>.png, to compare
// with the design mockup without a phone:
//
//   flutter test test/screenshots/status_line_spacing_test.dart --dart-define=SHOT=after

import 'dart:io';
import 'dart:ui' as ui;

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/events/liftable_bubble.dart';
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

const _shot = String.fromEnvironment('SHOT', defaultValue: 'after');
final _out = Directory('build/timestamp');

class _FakeMatrix extends MatrixState {
  final Client fakeClient;
  _FakeMatrix(this.fakeClient);

  @override
  Client get client => fakeClient;
}

class _Interaction implements TimelineInteraction {
  @override
  bool timeRevealed(Event event) => event.eventId == r'$1';
  @override
  void onToggleTime(Event event) {}
  @override
  Set<String> get bigEmojis => const {};
  @override
  bool animatesIn(Event event) => false;
  @override
  bool highlights(Event event) => false;
  @override
  bool showsReadMarker(Event event) => false;
  @override
  bool isSelected(Event event) => false;
  @override
  bool isSingleSelected(Event event) => false;
  @override
  Key? get readMarkerKey => null;
  @override
  bool get selecting => false;
  @override
  bool get hideReactionPicker => true;
  @override
  String? get editHistoryEventId => null;
  @override
  void onEditHistory(Event? event) {}
  @override
  void onSelect(Event event) {}
  @override
  void onFailedOptions(Event event) {}
  @override
  String? failedNetworkName(Event event) => null;
  @override
  void onContextMenu(
    Event event,
    LiftableBubbleState bubble, {
    bool byKeyboard = false,
  }) {}
  @override
  void onInfo(Event event) {}
  @override
  void onSwipe(Event event) {}
  @override
  void onMention(Event event) {}
  @override
  void onEdit() {}
  @override
  void scrollToEventId(String eventId) {}
  @override
  void Function(String eventId)? get enterThread => null;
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
    Future<void> font(String family, List<File> files) async {
      final loader = FontLoader(family);
      for (final file in files) {
        if (file.existsSync()) {
          loader.addFont(
            Future.value(ByteData.sublistView(file.readAsBytesSync())),
          );
        }
      }
      await loader.load();
    }

    await font('GoogleSansFlex', [
      for (final weight in ['Regular', 'Medium', 'SemiBold', 'Bold'])
        File('assets/fonts/google_sans_flex/GoogleSansFlex-$weight.ttf'),
    ]);
    await font('MaterialIcons', [
      File(
        '${File(Platform.resolvedExecutable).parent.parent.parent.path}'
        '/material_fonts/MaterialIcons-Regular.otf',
      ),
    ]);
  });

  Event text(String id, String body, int minute) => Event(
    content: {'msgtype': 'm.text', 'body': body},
    type: EventTypes.Message,
    eventId: id,
    senderId: '@parla:example.org',
    originServerTs: DateTime(2026, 11, 20, 20, 16 + minute),
    room: room,
  );

  testWidgets('a run with the time shown on its first message', (tester) async {
    tester.view.physicalSize = const Size(390 * 2, 560 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final events = [
      text(r'$1', 'Might put up wanted posters of her across the city.', 0),
      text(r'$2', 'On it. Printing them now.', 0),
      text(r'$3', 'Need more tape', 0),
    ];
    final timeline = Timeline(
      room: room,
      chunk: TimelineChunk(events: events.reversed.toList()),
    );
    final entries = TimelineEntries.of(timeline);
    final key = GlobalKey();
    await tester.pumpWidget(
      MediaQuery(
        data: MediaQueryData.fromView(tester.view),
        child: Provider<MatrixState>.value(
          value: _FakeMatrix(client),
          child: RepaintBoundary(
            key: key,
            child: Builder(
              builder: (context) => MaterialApp(
                debugShowCheckedModeBanner: false,
                theme: FluffyThemes.buildTheme(context, Brightness.dark),
                localizationsDelegates: L10n.localizationsDelegates,
                supportedLocales: L10n.supportedLocales,
                home: Scaffold(
                  appBar: AppBar(title: const Text('Squad Goals')),
                  body: Align(
                    alignment: Alignment.topCenter,
                    child: Column(
                      children: [
                        for (var i = events.length - 1; i >= 0; i--)
                          TimelineEntry(
                            entries: entries,
                            index: i,
                            interaction: _Interaction(),
                            expandedStateGroups: <String>{},
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(key),
    );
    await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: 2);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      File(
        '${_out.path}/$_shot.png',
      ).writeAsBytesSync(bytes!.buffer.asUint8List());
      image.dispose();
    });
    // MatrixFeatures debounces its recompute by 500 ms; let it run so the
    // test ends with no timer pending.
    await tester.pump(const Duration(seconds: 1));
  });
}
