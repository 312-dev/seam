// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: implementation_imports, depend_on_referenced_packages

// Renders a message with reactions and the sheet that lists who reacted,
// dark theme at phone size and as a dialog in a wide window, to PNG files
// under build/reactors, to compare with the design mockup without a phone:
//
//   flutter test test/screenshots/reactors_sheet_test.dart

import 'dart:io';
import 'dart:ui' as ui;

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/events/message.dart';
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

final _out = Directory('build/reactors');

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
  const nick = '@nick:example.org';
  const drew = '@drew:example.org';

  setUpAll(() async {
    _out.createSync(recursive: true);
    SharedPreferences.setMockInitialValues({});
    await AppSettings.init(loadWebConfigFile: false);
    client = await createSearchTestClient();
    room = client.rooms.firstWhere((room) => !room.isSpace);
    for (final (id, name) in [
      (nick, 'Nick Andrist'),
      (drew, 'Drew Andersen'),
      (client.userID!, 'Grayson Adams'),
    ]) {
      room.setState(
        StrippedStateEvent(
          type: EventTypes.RoomMember,
          content: {'membership': 'join', 'displayname': name},
          senderId: id,
          stateKey: id,
        ),
      );
    }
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
    await font('SegoeEmoji', [File(r'C:\Windows\Fonts\seguiemj.ttf')]);
    await font('MaterialIcons', [
      File(
        '${File(Platform.resolvedExecutable).parent.parent.parent.path}'
        '/material_fonts/MaterialIcons-Regular.otf',
      ),
    ]);
  });

  Event reaction(String id, String key, String sender) => Event(
    content: {
      'm.relates_to': {
        'rel_type': RelationshipTypes.reaction,
        'event_id': '\$msg',
        'key': key,
      },
    },
    type: EventTypes.Reaction,
    eventId: id,
    senderId: sender,
    originServerTs: DateTime(2026, 11, 20, 10, 59),
    room: room,
  );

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

  Future<void> open(WidgetTester tester, Size size) async {
    tester.view.physicalSize = size * 2;
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final message = Event(
      content: {
        'msgtype': 'm.text',
        'body': 'Still have family in town until Tuesday',
      },
      type: EventTypes.Message,
      eventId: '\$msg',
      senderId: nick,
      originServerTs: DateTime(2026, 11, 20, 10, 58),
      room: room,
    );
    final timeline = Timeline(
      room: room,
      chunk: TimelineChunk(
        events: [
          message,
          reaction('\$r1', '👍', client.userID!),
          reaction('\$r2', '👍', drew),
          reaction('\$r3', '😂', nick),
        ],
      ),
    );
    await tester.pumpWidget(
      MediaQuery(
        data: MediaQueryData.fromView(tester.view),
        child: Provider<MatrixState>.value(
          value: _FakeMatrix(client),
          child: RepaintBoundary(
            key: key,
            child: Builder(
              builder: (context) {
                final theme = FluffyThemes.buildTheme(context, Brightness.dark);
                return MaterialApp(
                  debugShowCheckedModeBanner: false,
                  theme: theme.copyWith(
                    textTheme: theme.textTheme.apply(
                      fontFamilyFallback: const ['SegoeEmoji'],
                    ),
                  ),
                  localizationsDelegates: L10n.localizationsDelegates,
                  supportedLocales: L10n.supportedLocales,
                  home: Scaffold(
                    appBar: AppBar(title: const Text('Squad Goals')),
                    body: Align(
                      alignment: Alignment.topLeft,
                      child: Padding(
                        padding: const EdgeInsets.only(top: 24),
                        child: Message(
                          message,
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
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> finish(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 1));
  }

  Finder chip(String emoji) =>
      find.ancestor(of: find.text(emoji), matching: find.byType(InkWell));

  testWidgets('the chat, then the sheet on a tab and on All', (tester) async {
    await open(tester, const Size(390, 844));
    await capture(tester, 'chat');

    await tester.tap(chip('👍'));
    await tester.pumpAndSettle();
    await capture(tester, 'sheet');

    await tester.tap(find.byKey(const ValueKey('reactors-tab-all')));
    await tester.pumpAndSettle();
    await capture(tester, 'sheet_all');
    await finish(tester);
  });

  testWidgets('the sheet in a wide window', (tester) async {
    await open(tester, const Size(1000, 700));
    await tester.tap(chip('👍'));
    await tester.pumpAndSettle();
    await capture(tester, 'dialog');
    await finish(tester);
  });
}
