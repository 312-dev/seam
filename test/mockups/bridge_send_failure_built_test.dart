// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: implementation_imports, depend_on_referenced_packages

// Renders an iMessage chat whose bridge did not deliver two of the user's
// messages (docs/send-order.md, "Not delivered by the bridge"), from the
// real timeline entries and theme, on a 412 dp wide phone at 200%, to
// build/send_status/<theme>_<frame>.png:
//
//   timeline  the two messages with the failed marker and "Not delivered.
//             Tap for options"; the bridge bot's notices about them hidden.
//   sheet     the marker's sheet: the bridge's reason and Send again.
//
//   flutter test test/mockups/bridge_send_failure_built_test.dart

import 'dart:io';
import 'dart:ui' as ui;

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/events/timeline_entry.dart';
import 'package:fluffychat/pages/chat/failed_send_sheet.dart';
import 'package:fluffychat/utils/bridge_send_status.dart';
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

const _out = 'build/send_status';
const _shot = ValueKey('shot');
const _bot = '@imessagebot:example.org';
const _sal = '@imessage_sal:example.org';
const _reason = "You're not logged in (receiver login is not logged in)";

class _FakeMatrix extends MatrixState {
  final Client fakeClient;
  _FakeMatrix(this.fakeClient);

  @override
  Client get client => fakeClient;
}

void main() {
  late Client client;
  late Room room;

  setUpAll(() async {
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
    final icons = File(
      '${File(Platform.resolvedExecutable).parent.parent.parent.path}'
      '/material_fonts/MaterialIcons-Regular.otf',
    );
    await (FontLoader(
          'MaterialIcons',
        )..addFont(Future.value(ByteData.sublistView(icons.readAsBytesSync()))))
        .load();
    client = await createSearchTestClient();
    room = Room(id: '!imessage:example.org', client: client);
    room.setState(
      StrippedStateEvent(
        type: 'm.bridge',
        content: {'bridgebot': _bot},
        senderId: _bot,
        stateKey: 'imessage',
      ),
    );
    for (final (user, name) in [(_sal, 'Sal'), (client.userID!, 'Me')]) {
      room.setState(
        StrippedStateEvent(
          type: EventTypes.RoomMember,
          content: {'membership': 'join', 'displayname': name},
          senderId: user,
          stateKey: user,
        ),
      );
    }
  });

  Future<void> save(WidgetTester tester, String name) async {
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(_shot),
    );
    await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: 2);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      File('$_out/$name.png')
        ..createSync(recursive: true)
        ..writeAsBytesSync(bytes!.buffer.asUint8List());
    });
  }

  Future<void> pump(
    WidgetTester tester,
    Brightness brightness,
    Widget Function(BuildContext context) body,
  ) async {
    tester.view.physicalSize = const Size(412 * 2, 480 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      RepaintBoundary(
        key: _shot,
        child: Provider<MatrixState>.value(
          value: _FakeMatrix(client),
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            builder: (context, child) => Theme(
              data: FluffyThemes.buildTheme(context, brightness),
              child: child!,
            ),
            home: Builder(builder: (context) => Scaffold(body: body(context))),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  final at = DateTime(2026, 12, 5, 11, 50);
  var n = 0;
  Event message(String sender, String body, {String? replyTo}) => Event(
    content: {
      'msgtype': replyTo == null ? MessageTypes.Text : MessageTypes.Notice,
      'body': body,
      if (replyTo != null)
        'm.relates_to': {
          'm.in_reply_to': {'event_id': replyTo},
        },
    },
    type: EventTypes.Message,
    eventId: '\$e${n++}',
    senderId: sender,
    originServerTs: at.add(Duration(seconds: n * 20)),
    status: EventStatus.synced,
    room: room,
  );

  for (final brightness in Brightness.values) {
    final theme = brightness.name;

    testWidgets('$theme timeline', (tester) async {
      n = 0;
      final events = [
        message(_sal, 'Are you coming tonight?'),
        message(client.userID!, 'Yes! Leaving in 10'),
      ];
      events.add(
        message(
          _bot,
          '⚠️ Your message was not bridged: $_reason',
          replyTo: events.last.eventId,
        ),
      );
      events.add(message(client.userID!, 'Want me to bring anything?'));
      events.add(
        message(
          _bot,
          '⚠️ Your message was not bridged: $_reason',
          replyTo: events.last.eventId,
        ),
      );
      final entries = TimelineEntries.of(
        Timeline(
          room: room,
          chunk: TimelineChunk(events: events.reversed.toList()),
        ),
      );
      await pump(
        tester,
        brightness,
        (context) => Align(
          alignment: Alignment.bottomCenter,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = entries.events.length - 1; i >= 0; i--)
                TimelineEntry(
                  entries: entries,
                  index: i,
                  expandedStateGroups: <String>{},
                ),
              const SizedBox(height: 16),
            ],
          ),
        ),
      );
      expect(find.textContaining('not bridged'), findsNothing);
      await save(tester, '${theme}_timeline');
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 1));
    });

    testWidgets('$theme sheet', (tester) async {
      await pump(
        tester,
        brightness,
        (context) => Align(
          alignment: Alignment.bottomCenter,
          child: Material(
            color: Theme.of(context).colorScheme.surfaceContainerLow,
            shape: const RoundedRectangleBorder(
              borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
            ),
            clipBehavior: Clip.antiAlias,
            child: const FailedSendSheet(
              preview: 'Want me to bring anything?',
              network: null,
              networkColor: null,
              bridgeFailure: BridgeSendFailure(reason: _reason),
            ),
          ),
        ),
      );
      await save(tester, '${theme}_sheet');
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 1));
    });
  }
}
