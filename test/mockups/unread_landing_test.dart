// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

import 'dart:io';
import 'dart:ui' as ui;

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/chat.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../pages/chat_list/chat_list_fakes.dart';

class _Matrix extends FakeMatrix {
  _Matrix(super.fakeClient, super.prefs);

  @override
  bool get isMultiAccount => false;
}

/// Frames of where a chat with unread messages lands when it opens, with
/// guide lines at the top of the timeline and at the divider: as it opens,
/// and after a link card under the divider loads late. Writes them to
/// `build/unread_landing/`.
final _out = Directory('build/unread_landing');

/// The guide lines drawn over a frame: the timeline's visible top, the
/// divider, and a caption.
class _Guides {
  final double viewportTop;
  final double divider;
  final String caption;

  const _Guides(this.viewportTop, this.divider, this.caption);
}

final _guides = ValueNotifier<_Guides?>(null);

class _GuidePainter extends CustomPainter {
  final _Guides guides;

  _GuidePainter(this.guides);

  @override
  void paint(Canvas canvas, Size size) {
    const top = Color(0xFF00E5FF);
    const mark = Color(0xFFFF4081);
    final dashed = Paint()..strokeWidth = 2;
    void hline(double y, Color color) {
      dashed.color = color;
      for (var x = 0.0; x < size.width; x += 12) {
        canvas.drawLine(Offset(x, y), Offset(x + 7, y), dashed);
      }
    }

    hline(guides.viewportTop, top);
    hline(guides.divider, mark);
    // The ruler between them, at the right edge.
    final x = size.width - 14;
    final ruler = Paint()
      ..color = mark
      ..strokeWidth = 3;
    canvas.drawLine(
      Offset(x, guides.viewportTop),
      Offset(x, guides.divider),
      ruler,
    );
    for (final y in [guides.viewportTop, guides.divider]) {
      canvas.drawLine(Offset(x - 7, y), Offset(x + 7, y), ruler);
    }
    void label(String text, Offset at, Color color, {bool right = false}) {
      final painter = TextPainter(
        text: TextSpan(
          text: text,
          style: TextStyle(
            fontFamily: 'GoogleSansFlex',
            color: Colors.black,
            fontSize: 12,
            fontWeight: FontWeight.w600,
            background: Paint()..color = color,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      painter.paint(canvas, right ? at - Offset(painter.width, 0) : at);
    }

    final gap = (guides.divider - guides.viewportTop).round();
    label(' viewport top ', Offset(4, guides.viewportTop + 2), top);
    label(' divider ', Offset(4, guides.divider + 2), mark);
    label(
      ' $gap dp ',
      Offset(x - 10, (guides.viewportTop + guides.divider) / 2 - 8),
      mark,
      right: true,
    );
    // The caption, in a band at the bottom.
    final band = Paint()..color = const Color(0xE6000000);
    canvas.drawRect(Rect.fromLTWH(0, size.height - 30, size.width, 30), band);
    final caption = TextPainter(
      text: TextSpan(
        text: guides.caption,
        style: const TextStyle(
          fontFamily: 'GoogleSansFlex',
          color: Colors.white,
          fontSize: 14,
          fontWeight: FontWeight.w600,
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
      ellipsis: '...',
    )..layout(maxWidth: size.width - 16);
    caption.paint(canvas, Offset(8, size.height - 24));
  }

  @override
  bool shouldRepaint(_GuidePainter old) => old.guides != guides;
}

void main() {
  late FakeChatListClient client;
  late FakeChatListRoom room;
  const partner = '@gmessages_15551234:x';
  const me = '@me:x';
  final start = DateTime(2026, 11, 27, 9);
  var serial = 0;
  final frameKey = GlobalKey();

  setUpAll(() async {
    _out.createSync(recursive: true);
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
    final iconFont = File(
      '${File(Platform.resolvedExecutable).parent.parent.parent.path}'
      '/material_fonts/MaterialIcons-Regular.otf',
    );
    if (iconFont.existsSync()) {
      final iconLoader = FontLoader('MaterialIcons')
        ..addFont(
          Future.value(ByteData.sublistView(iconFont.readAsBytesSync())),
        );
      await iconLoader.load();
    }
  });

  setUp(() async {
    client = await setUpFakeChatList('unread landing mockups');
    await AppSettings.sendTypingNotifications.setItem(false);
    room = addFakeChat(client, '!drew:x', 'Drew Andersen', partner: partner);
    addFakeBridge(room, bot: '@gmessagesbot:x', network: 'Google Messages');
    for (final user in [partner, me]) {
      room.setState(
        StrippedStateEvent(
          type: EventTypes.RoomMember,
          content: {'membership': 'join', 'displayname': 'Drew Andersen'},
          senderId: user,
          stateKey: user,
        ),
      );
    }
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler(
          'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
          (_) async =>
              const StandardMessageCodec().encodeMessage(<Object?>[null]),
        );
  });

  tearDown(() {
    _guides.value = null;
    tearDownFakeChatList(client);
  });

  Event event(String sender, Map<String, Object?> content, {String? type}) {
    final i = serial++;
    return Event(
      content: content,
      type: type ?? EventTypes.Message,
      eventId: '\$m$i',
      senderId: sender,
      originServerTs: start.add(Duration(minutes: i * 3)),
      room: room,
    );
  }

  Event say(String sender, String body) =>
      event(sender, {'msgtype': 'm.text', 'body': body});

  const cardLink = 'https://www.opentable.com/r/mia-francesca-chicago';
  Map<String, Object?> preview({int width = 1200, int height = 630}) => {
    'matched_url': cardLink,
    'og:url': cardLink,
    'og:title': 'Mia Francesca - Chicago, IL',
    'og:description': 'Book now at Mia Francesca in Chicago.',
    'og:site_name': 'OpenTable',
    'og:image': 'mxc://x/card',
    'og:image:width': width,
    'og:image:height': height,
  };

  /// The unread message whose link card arrives late.
  late Event lateCard;

  /// Fifteen messages read, the last of them Drew's, then six unread.
  (List<Event>, Event) conversation() {
    final read = <Event>[
      say(partner, 'Hey! Are we still doing dinner this week?'),
      say(me, 'Yes, Monday works for me'),
      say(partner, 'Perfect. Somewhere near the Loop?'),
      say(me, 'What about Mia Francesca?'),
      event(partner, {
        'msgtype': 'm.text',
        'body': 'Booked it $cardLink',
        'com.beeper.linkpreviews': [preview()],
      }),
      say(me, 'Amazing, thank you'),
      say(partner, 'Here is the menu, the gnocchi is the move'),
      event(partner, {
        'msgtype': 'm.image',
        'body': 'menu.jpg',
        'url': 'mxc://x/menu',
        'info': {'w': 1080, 'h': 1350, 'mimetype': 'image/jpeg'},
      }),
      say(me, 'Sold'),
      say(partner, 'Should we invite Sam?'),
      say(me, 'Sure, I will text him'),
      say(partner, 'Cool'),
      say(me, 'He is in'),
      say(partner, 'Great, table for three then'),
      say(partner, 'I will change the reservation tonight'),
    ];
    lateCard = say(
      partner,
      'Reservation changed. Mia Francesca for 3 on Monday 6:45 PM. '
      'See more: $cardLink',
    );
    final unread = <Event>[
      say(partner, 'Okay it is done'),
      lateCard,
      say(partner, 'Also parking is a nightmare there'),
      say(
        partner,
        'Long story but the last time I went I circled for twenty minutes, '
        'ended up in the garage on Clark that charges a fortune, and then '
        'the valet stand opened right as I walked up. So: take the train, '
        'or get there before 6:30 when the street spots on the side '
        'streets free up. Sam says he can drive us back though, so maybe '
        'we only need to get there. Let me know what you think and I can '
        'move the time if that helps.',
      ),
      say(partner, 'Anyway see you Monday'),
      say(partner, 'Oh and they moved us to the patio'),
    ];
    return ([...read, ...unread], read.last);
  }

  void history(List<Event> events, Event fullyRead) {
    room.timelineEvents = events;
    room.lastEvent = events.last;
    room.roomAccountData['m.fully_read'] = BasicEvent(
      type: 'm.fully_read',
      content: {'event_id': fullyRead.eventId},
    );
  }

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<ChatController> open(WidgetTester tester, Size size) async {
    tester.view.physicalSize = size * 2;
    tester.view.devicePixelRatio = 2;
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
      Provider<MatrixState>.value(
        value: _Matrix(client, prefs),
        child: MaterialApp.router(
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          routerConfig: router,
          builder: (context, child) => RepaintBoundary(
            key: frameKey,
            child: Theme(
              data: FluffyThemes.buildTheme(context, Brightness.dark),
              child: Stack(
                children: [
                  child!,
                  Positioned.fill(
                    child: IgnorePointer(
                      child: ValueListenableBuilder(
                        valueListenable: _guides,
                        builder: (context, guides, _) => guides == null
                            ? const SizedBox.shrink()
                            : CustomPaint(painter: _GuidePainter(guides)),
                      ),
                    ),
                  ),
                ],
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

  final divider = find.text('Read up to here');

  /// The timeline's visible top: the bottom of the app bar over it.
  double viewportTop(WidgetTester tester) =>
      tester.getRect(find.byType(AppBar).first).bottom;

  /// Gives the late message its link card, as the bridge's preview
  /// arrives after the chat has opened: the message grows by the card.
  Future<void> cardArrives(WidgetTester tester, ChatController chat) async {
    final events = chat.timeline!.events;
    final index = events.indexWhere((e) => e.eventId == lateCard.eventId);
    events[index] = Event(
      content: {
        ...lateCard.content,
        'com.beeper.linkpreviews': [preview(width: 1000, height: 1000)],
      },
      type: lateCard.type,
      eventId: lateCard.eventId,
      senderId: lateCard.senderId,
      originServerTs: lateCard.originServerTs,
      room: room,
    );
    chat.updateView();
    await settle(tester);
  }

  Future<void> shoot(WidgetTester tester, String name, String caption) async {
    _guides.value = _Guides(
      viewportTop(tester),
      tester.getRect(divider).center.dy,
      caption,
    );
    await tester.pump();
    final boundary =
        frameKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final bytes = await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: 2);
      return image.toByteData(format: ui.ImageByteFormat.png);
    });
    File(
      '${_out.path}/$name.png',
    ).writeAsBytesSync(bytes!.buffer.asUint8List());
    _guides.value = null;
    await tester.pump();
  }

  for (final (width, height, device) in [
    (412.0, 915.0, 'phone'),
    (1000.0, 760.0, 'desktop'),
  ]) {
    final size = Size(width, height);

    testWidgets('$device after', (tester) async {
      final (events, marker) = conversation();
      history(events, marker);
      final chat = await open(tester, size);
      await tester.pump();
      await shoot(
        tester,
        '${device}_4_after',
        'AFTER: the shipped landing, as it opens',
      );
      await cardArrives(tester, chat);
      await tester.pump();
      await shoot(
        tester,
        '${device}_5_after_card',
        'AFTER: the card below has loaded, divider held',
      );
    });
  }
}
