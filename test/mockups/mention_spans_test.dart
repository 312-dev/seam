// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages, implementation_imports

// A mockup, for approval, of mentions in the composer that are deleted a
// word at a time, as iMessage's are. It renders the real chat page and
// composer of an iMessage group at phone width, light and dark, with a
// stand-in controller that styles a mention's range as the feature would;
// nothing here is built yet. To build/mention_spans/<theme>_<frame>.png,
// <theme>.png and sheet.png:
//
//   flutter test test/mockups/mention_spans_test.dart

import 'dart:io';
import 'dart:ui' as ui;

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/chat.dart';
import 'package:fluffychat/pages/chat/chat_input_row.dart';
import 'package:fluffychat/pages/chat/events/html_message.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../pages/chat_list/chat_list_fakes.dart';

const _drew = '@imessage_drew:x';
const _mia = '@imessage_mia:x';
const _width = 412.0;
const _height = 915.0;
const _dpr = 2.0;

/// How much of the bottom of the screen each frame keeps: the newest
/// messages and the composer.
const _keep = 330.0;
const _caption = 44.0;

class _Matrix extends FakeMatrix {
  _Matrix(super.fakeClient, super.prefs);

  @override
  bool get isMultiAccount => false;
}

/// How a mention in the composer could look.
enum _Look {
  /// Bold, in the theme's accent colour, as iMessage draws one in bold.
  bold,

  /// The fill and text colour of a mention chip in a bubble.
  chip,
}

/// A stand-in for the composer's controller with mentions: it draws each
/// of [mentions] (start, end) as [look]. The feature would keep each range
/// bound to a user ID as the text around it changes.
class _MentionController extends TextEditingController {
  final List<(int, int)> mentions;
  final _Look look;

  _MentionController(
    String text, {
    required this.mentions,
    this.look = _Look.bold,
    TextSelection? selection,
  }) : super.fromValue(
         TextEditingValue(
           text: text,
           selection: selection ?? TextSelection.collapsed(offset: text.length),
         ),
       );

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final mention = switch (look) {
      _Look.bold => (style ?? const TextStyle()).copyWith(
        fontWeight: FontWeight.w600,
        color: scheme.primary,
      ),
      _Look.chip => (style ?? const TextStyle()).copyWith(
        fontWeight: FontWeight.w500,
        color: scheme.onSurface,
        backgroundColor: MatrixPill.neutralFill(scheme),
      ),
    };
    final children = <TextSpan>[];
    var at = 0;
    for (final (start, end) in mentions) {
      if (start > at) children.add(TextSpan(text: text.substring(at, start)));
      children.add(TextSpan(text: text.substring(start, end), style: mention));
      at = end;
    }
    if (at < text.length) children.add(TextSpan(text: text.substring(at)));
    return TextSpan(style: style, children: children);
  }
}

void main() {
  late FakeChatListClient client;
  late FakeChatListRoom room;
  final out = Directory('build/mention_spans');

  setUpAll(() async {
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
    final iconLoader = FontLoader('MaterialIcons')
      ..addFont(Future.value(ByteData.sublistView(icons.readAsBytesSync())));
    await iconLoader.load();
    out.createSync(recursive: true);
  });

  setUp(() async {
    client = await setUpFakeChatList('mention spans');
    // Typing would tell the (fake) server.
    await AppSettings.sendTypingNotifications.setItem(false);
    room = addFakeChat(client, '!squad:x', 'Squad Goals');
    addFakeBridge(room);
    room.setMessages([
      'Who is in for Sunday?',
      'Me!',
      'Pics from the hike',
      'Love that',
    ], partner: _mia);
    for (final (id, name) in [
      (_drew, 'Drew Andersen'),
      (_mia, 'Mia Chen'),
      (client.userID!, 'Gray'),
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
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler(
          'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
          (_) async =>
              const StandardMessageCodec().encodeMessage(<Object?>[null]),
        );
    EditableText.debugDeterministicCursor = true;
  });

  tearDown(() async {
    await AppSettings.sendTypingNotifications.setItem(true);
    EditableText.debugDeterministicCursor = false;
    tearDownFakeChatList(client);
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  final caption = ValueNotifier('');

  /// Opens the group's chat page in [brightness].
  Future<ChatController> open(
    WidgetTester tester,
    Brightness brightness,
  ) async {
    tester.view.physicalSize = const Size(_width * _dpr, _height * _dpr);
    tester.view.devicePixelRatio = _dpr;
    addTearDown(tester.view.reset);
    final prefs = await SharedPreferences.getInstance();
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => const Scaffold(body: Text('chat list')),
          routes: [
            GoRoute(
              path: 'chat',
              builder: (_, _) => ChatPage(roomId: room.id),
            ),
          ],
        ),
      ],
    );
    await tester.pumpWidget(
      RepaintBoundary(
        key: const ValueKey('shot'),
        child: Provider<MatrixState>.value(
          value: _Matrix(client, prefs),
          child: MaterialApp.router(
            debugShowCheckedModeBanner: false,
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            routerConfig: router,
            builder: (context, child) => Theme(
              data: FluffyThemes.buildTheme(context, brightness),
              child: Builder(
                builder: (context) => Column(
                  children: [
                    // What the frame shows, over the screen.
                    Material(
                      color: Theme.of(context).colorScheme.surfaceContainer,
                      child: SizedBox(
                        height: _caption,
                        width: double.infinity,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: ValueListenableBuilder(
                              valueListenable: caption,
                              builder: (context, text, _) => Text(
                                text,
                                maxLines: 2,
                                style: Theme.of(context).textTheme.labelMedium,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    Expanded(child: child!),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    router.push('/chat');
    await settle(tester);
    return tester.state<ChatController>(find.byType(ChatPageWithRoom));
  }

  /// Saves the caption and the bottom of the screen as
  /// build/mention_spans/<name>.png.
  Future<void> capture(WidgetTester tester, String name, String text) async {
    caption.value = text;
    await tester.pump();
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(const ValueKey('shot')),
    );
    await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: _dpr);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      final shot = img.decodePng(bytes!.buffer.asUint8List())!;
      final top = img.copyCrop(
        shot,
        x: 0,
        y: 0,
        width: shot.width,
        height: (_caption * _dpr).round(),
      );
      final bottom = img.copyCrop(
        shot,
        x: 0,
        y: shot.height - (_keep * _dpr).round(),
        width: shot.width,
        height: (_keep * _dpr).round(),
      );
      final frame = img.Image(
        width: shot.width,
        height: top.height + bottom.height,
      );
      img.compositeImage(frame, top);
      img.compositeImage(frame, bottom, dstY: top.height);
      File('${out.path}/$name.png').writeAsBytesSync(img.encodePng(frame));
    });
  }

  /// Puts [controller] in the composer of the chat page now open, focused.
  Future<void> compose(
    WidgetTester tester,
    TextEditingController controller,
  ) async {
    final chat = tester.state<ChatController>(find.byType(ChatPageWithRoom));
    // ignore: invalid_use_of_protected_member
    chat.setState(() => chat.sendController = controller);
    chat.inputFocus.requestFocus();
    await settle(tester);
  }

  /// The frames, in order, with their captions.
  const frames = [
    ('1_today_suggestions', '1. Typing "@dr": the suggestions, as today'),
    ('2_today_picked', '2. Today: picking Drew puts "@[Drew Andersen]" in'),
    ('3_proposal_a', '3. Proposal A: the mention bound to Drew, bold accent'),
    ('4_proposal_b', '4. Proposal B: the same in a bubble chip\'s colours'),
    ('5_backspace_1', '5. Backspace at its end: "Drew", still a mention'),
    ('6_backspace_2', '6. Backspace again: the mention is gone, no "@" left'),
    ('7_typed_after', '7. Typing after it: plain text, the mention stays'),
    ('8_selected', '8. A tap on it selects the whole mention'),
    ('9_sent', '9. Sent: a chip reading "Drew", mentioning Drew'),
    (
      '10_typing_and_sent_bold',
      '10. Proposal A typing; sent as a bold name, no chip (option 2)',
    ),
  ];

  for (final brightness in Brightness.values) {
    final theme = brightness.name;

    testWidgets('composer, $theme', (tester) async {
      final chat = await open(tester, brightness);
      // Today: the real suggestions and what picking one inserts.
      chat.inputFocus.requestFocus();
      await tester.enterText(
        find.descendant(
          of: find.byType(ChatComposer),
          matching: find.byType(EditableText),
        ),
        '@dr',
      );
      await settle(tester);
      await capture(tester, '${theme}_${frames[0].$1}', frames[0].$2);
      await tester.tap(
        // The suggestion, not the app bar's list of members.
        find.textContaining('Drew Andersen', findRichText: true).first,
      );
      await settle(tester);
      await capture(tester, '${theme}_${frames[1].$1}', frames[1].$2);

      // The proposal: "Drew Andersen" bound to Drew, the caret after it.
      await compose(
        tester,
        _MentionController('Drew Andersen', mentions: [(0, 13)]),
      );
      await capture(tester, '${theme}_${frames[2].$1}', frames[2].$2);
      await compose(
        tester,
        _MentionController(
          'Drew Andersen',
          mentions: [(0, 13)],
          look: _Look.chip,
        ),
      );
      await capture(tester, '${theme}_${frames[3].$1}', frames[3].$2);
      await compose(tester, _MentionController('Drew', mentions: [(0, 4)]));
      await capture(tester, '${theme}_${frames[4].$1}', frames[4].$2);
      await compose(tester, _MentionController('', mentions: []));
      await capture(tester, '${theme}_${frames[5].$1}', frames[5].$2);
      await compose(
        tester,
        _MentionController('Drew see this', mentions: [(0, 4)]),
      );
      await capture(tester, '${theme}_${frames[6].$1}', frames[6].$2);
      await compose(
        tester,
        _MentionController(
          'Drew Andersen see this',
          mentions: [(0, 13)],
          selection: const TextSelection(baseOffset: 0, extentOffset: 13),
        ),
      );
      await capture(tester, '${theme}_${frames[7].$1}', frames[7].$2);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 11));
    });

    testWidgets('sent, $theme', (tester) async {
      // The shortened mention as it would go out.
      room.timelineEvents = [
        ...room.timelineEvents!,
        Event(
          content: {
            'msgtype': MessageTypes.Text,
            'body': '@Drew see this',
            'format': 'org.matrix.custom.html',
            'formatted_body':
                '<a href="https://matrix.to/#/$_drew">Drew</a> see this',
            'm.mentions': {
              'user_ids': [_drew],
            },
          },
          type: EventTypes.Message,
          eventId: r'$sent',
          senderId: client.userID!,
          originServerTs: DateTime(2026),
          status: EventStatus.synced,
          room: room,
        ),
      ];
      await open(tester, brightness);
      await capture(tester, '${theme}_${frames[8].$1}', frames[8].$2);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 11));
    });
  }

  for (final brightness in Brightness.values) {
    final theme = brightness.name;
    testWidgets('typing and sent bold, $theme', (tester) async {
      // A sent mention drawn as a bold name in the bubble's text colour,
      // under the composer's accent mention.
      room.timelineEvents = [
        ...room.timelineEvents!,
        Event(
          content: {
            'msgtype': MessageTypes.Text,
            'body': '@Drew see this',
            'format': 'org.matrix.custom.html',
            'formatted_body': '<strong>Drew</strong> see this',
          },
          type: EventTypes.Message,
          eventId: r'$bold',
          senderId: client.userID!,
          originServerTs: DateTime(2026),
          status: EventStatus.synced,
          room: room,
        ),
      ];
      await open(tester, brightness);
      await compose(
        tester,
        _MentionController('Drew Andersen', mentions: [(0, 13)]),
      );
      await capture(tester, '${theme}_${frames[9].$1}', frames[9].$2);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 11));
    });
  }

  testWidgets('notes', (tester) async {
    tester.view.physicalSize = const Size(2 * _width * _dpr + 40, 760);
    tester.view.devicePixelRatio = _dpr;
    addTearDown(tester.view.reset);
    const notes = [
      'Bound to a user ID when picked, not looked up by name when sent: '
          '"Drew" still mentions Drew Andersen, and "@[Drew Andersen]" '
          'never appears in the composer.',
      'Backspace at a mention\'s end takes its last word, keeping the rest '
          'a mention; on its last word it takes the whole mention, leaving '
          'no "@". Ctrl+Backspace / Alt+Backspace takes the mention whole.',
      'The caret does not stop inside a mention; a tap on it selects it, '
          'and typing then replaces it with plain text.',
      'One Dart composer: the same on Android, iOS, macOS and Windows, '
          'with a hardware keyboard\'s Backspace too.',
      'Drafts keep their mentions when the chat is left and reopened.',
      'Sent: body "@Drew see this"; formatted_body <a href="matrix.to/#/'
          '$_drew">Drew</a> see this; m.mentions user_ids [$_drew].',
      'iMessage (macoun rewriteOutboundHTML, read in the repo): the link '
          'becomes <mention uri="handle">Drew</mention>, so iMessage shows '
          'the link text, "Drew". The body goes only when no HTML does '
          '(SMS, a split message, a link preview).',
    ];
    await tester.pumpWidget(
      RepaintBoundary(
        key: const ValueKey('shot'),
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          home: Builder(
            builder: (context) => Theme(
              data: FluffyThemes.buildTheme(context, Brightness.light),
              child: Builder(
                builder: (context) => Material(
                  color: Theme.of(context).colorScheme.surface,
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 6,
                      children: [
                        Text(
                          'Mentions deleted a word at a time: design notes',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        for (final note in notes)
                          Text(
                            '• $note',
                            style: Theme.of(context).textTheme.bodySmall,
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
      find.byKey(const ValueKey('shot')),
    );
    await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: _dpr);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      File(
        '${out.path}/notes.png',
      ).writeAsBytesSync(bytes!.buffer.asUint8List());
    });
  });

  test('sheet', () {
    const gap = 24;
    final notes = img.decodePng(
      File('${out.path}/notes.png').readAsBytesSync(),
    )!;
    final rows = [
      for (final (name, _) in frames)
        [
          for (final theme in ['light', 'dark'])
            img.decodePng(
              File('${out.path}/${theme}_$name.png').readAsBytesSync(),
            )!,
        ],
    ];
    final frameWidth = rows.first.first.width;
    final frameHeight = rows.first.first.height;
    final sheet = img.Image(
      width: 2 * frameWidth + 3 * gap,
      height: notes.height + rows.length * (frameHeight + gap) + 2 * gap,
    );
    img.fill(sheet, color: img.ColorRgb8(18, 18, 20));
    img.compositeImage(sheet, notes, dstX: gap, dstY: gap);
    var y = notes.height + 2 * gap;
    for (final row in rows) {
      img.compositeImage(sheet, row[0], dstX: gap, dstY: y);
      img.compositeImage(sheet, row[1], dstX: 2 * gap + frameWidth, dstY: y);
      y += frameHeight + gap;
    }
    File('${out.path}/sheet.png').writeAsBytesSync(img.encodePng(sheet));
  });
}
