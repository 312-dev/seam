// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: implementation_imports, depend_on_referenced_packages

import 'dart:ui' as ui;

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/events/message.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:matrix/src/models/timeline_chunk.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../utils/message_search/search_test_client.dart';

/// Stands in for the app's Matrix widget, which widgets only ask for its
/// client.
class _FakeMatrix extends MatrixState {
  final Client fakeClient;

  _FakeMatrix(this.fakeClient);

  @override
  Client get client => fakeClient;
}

/// In selection mode a selected message shows as selected by the filled
/// check at its start alone: its row gets no background.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Client client;
  late Room room;
  const background = Color(0xFF101014);

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await AppSettings.init(loadWebConfigFile: false);
    client = await createSearchTestClient();
    room = client.rooms.firstWhere((room) => !room.isSpace);
  });

  Event textEvent(String id, String body) => Event(
    content: {'msgtype': 'm.text', 'body': body},
    type: EventTypes.Message,
    eventId: id,
    senderId: '@alice:example.org',
    originServerTs: DateTime(2026, 12, 2, 19, 30),
    room: room,
  );

  testWidgets('a selected row has no background, only its check filled', (
    tester,
  ) async {
    final selected = textEvent(r'$selected', 'Picked');
    final other = textEvent(r'$other', 'Not picked');
    final timeline = Timeline(
      room: room,
      chunk: TimelineChunk(events: [other, selected]),
    );
    final shot = GlobalKey();
    Widget message(Event event, {required bool isSelected}) => KeyedSubtree(
      key: ValueKey('row-${event.eventId}'),
      child: Message(
        event,
        bigEmojis: const {},
        onSelect: (_) {},
        selected: isSelected,
        longPressSelect: true,
        onInfoTab: (_) {},
        scrollToEventId: (_) {},
        onSwipe: () {},
        onMention: () {},
        onEdit: () {},
        enterThread: null,
        singleSelected: false,
        hideReactionPicker: true,
        timeline: timeline,
      ),
    );
    await tester.pumpWidget(
      Provider<MatrixState>.value(
        value: _FakeMatrix(client),
        child: MaterialApp(
          theme: ThemeData(brightness: Brightness.dark),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: Scaffold(
            body: RepaintBoundary(
              key: shot,
              child: ColoredBox(
                color: background,
                child: Column(
                  children: [
                    message(selected, isSelected: true),
                    message(other, isSelected: false),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    Finder inRow(Event event, Finder finder) => find.descendant(
      of: find.byKey(ValueKey('row-${event.eventId}')),
      matching: finder,
    );
    expect(inRow(selected, find.byIcon(Icons.check_circle)), findsOneWidget);
    expect(inRow(other, find.byIcon(Icons.circle_outlined)), findsOneWidget);

    // A point in the selected row, past its bubble and beside its check.
    final row = tester.getRect(find.byKey(ValueKey('row-${selected.eventId}')));
    final probe = Offset(row.right - 24, row.center.dy);
    final color = await tester.runAsync(() async {
      final boundary =
          shot.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage();
      final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      final i = (probe.dy.round() * image.width + probe.dx.round()) * 4;
      final rgba = data!.buffer.asUint8List();
      image.dispose();
      return Color.fromARGB(rgba[i + 3], rgba[i], rgba[i + 1], rgba[i + 2]);
    });
    expect(color, background);
    // Reading the pixels runs real time, in which the bubble may ask for
    // its sender; let that request's timer run out.
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 1));
  });
}
