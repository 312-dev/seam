// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

import 'dart:async';

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/chat.dart';
import 'package:fluffychat/pages/chat/events/message_reactions.dart';
import 'package:fluffychat/utils/data_detectors/data_detections.dart';
import 'package:fluffychat/utils/data_detectors/data_detector_platform.dart';
import 'package:fluffychat/utils/data_detectors/detection.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../pages/chat_list/chat_list_fakes.dart';
import '../utils/data_detectors/data_detector_fakes.dart';

class _Matrix extends FakeMatrix {
  _Matrix(super.fakeClient, super.prefs);

  @override
  bool get isMultiAccount => false;
}

/// A detector that answers once it is [open]ed.
class _GatedDetector extends FakeDetector {
  _GatedDetector() : super(android: true);

  final _gate = Completer<void>();

  void open() => _gate.complete();

  @override
  Future<List<Detection>> detect(
    String text, {
    required DateTime referenceTime,
  }) async {
    await _gate.future;
    return super.detect(text, referenceTime: referenceTime);
  }
}

/// The chat keeps its bottom when a reaction, the chips of a detection or the
/// line under a bubble open or close under the newest message and the view
/// was at the bottom, also when the chat opened with a "Read up to here"
/// divider that it holds in place. Where a chat with unread messages lands: the "Read up to
/// here" divider just under the top of the timeline with the unread
/// messages below it, held there while what is around it changes size,
/// and at the bottom when nothing from anyone else is unread.
void main() {
  late FakeChatListClient client;
  late FakeChatListRoom room;
  late _GatedDetector detector;
  const partner = '@imessage_drew:x';
  const me = '@me:x';
  final start = DateTime(2026, 11, 27, 9);
  var serial = 0;

  setUp(() async {
    client = await setUpFakeChatList('unread landing');
    detector = _GatedDetector();
    DataDetectorPlatform.instance = detector;
    DataDetections.instance.clear();
    await AppSettings.sendTypingNotifications.setItem(false);
    room = addFakeChat(client, '!drew:x', 'Drew Andersen', partner: partner);
    for (final user in [partner, me]) {
      room.setState(
        StrippedStateEvent(
          type: EventTypes.RoomMember,
          content: {'membership': 'join'},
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
    DataDetectorPlatform.instance = null;
    tearDownFakeChatList(client);
  });

  Event message(String sender, String body, {String? type}) {
    final i = serial++;
    return Event(
      content: {'msgtype': 'm.text', 'body': body},
      type: type ?? EventTypes.Message,
      eventId: '\$e$i',
      senderId: sender,
      originServerTs: start.add(Duration(minutes: i)),
      room: room,
    );
  }

  String text(int i, {int lines = 2, String kind = 'Message'}) =>
      List.filled(lines, '$kind number $i of the chat').join('\n');

  /// Puts [events] (oldest first) in the room with the read marker on
  /// [fullyRead], as a sync leaves a chat with messages not yet read.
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

  Future<ChatController> open(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 3;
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
        ),
      ),
    );
    await tester.pumpAndSettle();
    router.push('/chat');
    await settle(tester);
    // A correction made after the last frame shows in the next one.
    await tester.pump();
    return tester.state<ChatController>(find.byType(ChatPageWithRoom));
  }

  /// Two unread messages from Drew after forty read: the chat opens at the
  /// bottom and holds the divider where that leaves it.
  Future<(ChatController, List<Event>)> openHeld(
    WidgetTester tester, {
    String? lastText,
  }) async {
    final read = [
      for (var i = 0; i < 40; i++) message(i.isEven ? partner : me, text(i)),
    ];
    final unread = [
      message(partner, text(0)),
      message(partner, lastText ?? text(1)),
    ];
    history([...read, ...unread], read.last);
    final chat = await open(tester);
    expect(chat.scrollController.position.pixels, 0);
    return (chat, unread);
  }

  /// A chat with nothing unread, at the bottom, with no divider to hold.
  Future<(ChatController, List<Event>)> openPlain(WidgetTester tester) async {
    final read = [
      for (var i = 0; i < 40; i++) message(i.isEven ? partner : me, text(i)),
    ];
    history(read, read.last);
    final chat = await open(tester);
    expect(chat.scrollController.position.pixels, 0);
    return (chat, read.reversed.take(2).toList());
  }

  Rect composer(WidgetTester tester, ChatController chat) =>
      tester.getRect(find.byKey(chat.inputBarKey));

  double pixels(ChatController chat) => chat.scrollController.position.pixels;

  /// A reaction from Drew arriving in a sync.
  Future<void> reactIncoming(WidgetTester tester, Event target) async {
    final i = serial++;
    await tester.runAsync(
      () => client.handleSync(
        SyncUpdate(
          nextBatch: 'r$i',
          rooms: RoomsUpdate(
            join: {
              room.id: JoinedRoomUpdate(
                timeline: TimelineUpdate(
                  events: [
                    MatrixEvent(
                      type: EventTypes.Reaction,
                      content: {
                        'm.relates_to': {
                          'rel_type': RelationshipTypes.reaction,
                          'event_id': target.eventId,
                          'key': '\u2764\uFE0F',
                        },
                      },
                      senderId: partner,
                      eventId: '\$r$i',
                      originServerTs: DateTime.now(),
                    ),
                  ],
                ),
              ),
            },
          ),
        ),
      ),
    );
    await settle(tester);
  }

  /// The user's own reaction, as the picker sends it (the local echo shows).
  Future<void> reactOwn(WidgetTester tester, Event target) async {
    await tester.runAsync(() async {
      room.sendReaction(target.eventId, '\u2764\uFE0F').ignore();
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    await settle(tester);
  }

  /// Drops every reaction from the open timeline, as redactions do.
  Future<void> unreact(WidgetTester tester, ChatController chat) async {
    final timeline = chat.timeline!;
    for (final event
        in timeline.events
            .where((e) => e.type == EventTypes.Reaction)
            .toList()) {
      timeline.removeAggregatedEvent(event);
      timeline.events.remove(event);
    }
    chat.updateView();
    await settle(tester);
  }

  final chipRow = find.byType(MessageReactions);

  /// The newest message's chips are whole above the composer.
  void expectChipsVisible(WidgetTester tester, ChatController chat) {
    expect(chipRow, findsOneWidget);
    expect(
      tester.getRect(chipRow).bottom,
      lessThanOrEqualTo(composer(tester, chat).top),
    );
    expect(pixels(chat), 0);
  }

  group('a chat held on its divider at the bottom', () {
    testWidgets('keeps the bottom when a reaction comes in', (tester) async {
      final (chat, unread) = await openHeld(tester);
      await reactIncoming(tester, unread.last);
      expectChipsVisible(tester, chat);
    });

    testWidgets('keeps the bottom when the user reacts', (tester) async {
      final (chat, unread) = await openHeld(tester);
      await reactOwn(tester, unread.last);
      expectChipsVisible(tester, chat);
    });

    testWidgets('keeps the bottom every frame of the chip animation', (
      tester,
    ) async {
      final (chat, unread) = await openHeld(tester);
      await tester.runAsync(() async {
        room.sendReaction(unread.last.eventId, '\u2764\uFE0F').ignore();
        await Future<void>.delayed(const Duration(milliseconds: 200));
      });
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 40));
        expect(pixels(chat), 0, reason: 'frame $i');
      }
      await settle(tester);
    });

    testWidgets('keeps the bottom, without a gap, when it goes again', (
      tester,
    ) async {
      final (chat, unread) = await openHeld(tester);
      final before = tester.getRect(find.textContaining('Message number 1'));
      await reactIncoming(tester, unread.last);
      await unreact(tester, chat);
      expect(chipRow, findsNothing);
      expect(pixels(chat), 0);
      expect(tester.getRect(find.textContaining('Message number 1')), before);
    });

    testWidgets('a reaction on the message before the newest keeps it too', (
      tester,
    ) async {
      final (chat, unread) = await openHeld(tester);
      await reactIncoming(tester, unread.first);
      expect(pixels(chat), 0);
      expect(
        tester.getRect(find.textContaining('Message number 1')).bottom,
        lessThanOrEqualTo(composer(tester, chat).top),
      );
    });

    testWidgets('the time beside the chips is whole above the composer', (
      tester,
    ) async {
      final (chat, unread) = await openHeld(tester);
      await tester.tap(find.textContaining('Message number 1'));
      await settle(tester);
      await reactIncoming(tester, unread.last);
      expectChipsVisible(tester, chat);
      final time = find.textContaining(RegExp(r'^\d{1,2}:\d\d [AP]M$'));
      expect(time, findsOneWidget);
      expect(
        tester.getRect(time).bottom,
        lessThanOrEqualTo(composer(tester, chat).top),
      );
    });

    testWidgets('chips of a detection keep the bottom', (tester) async {
      final (chat, _) = await openHeld(
        tester,
        lastText: 'Call me at (404) 555-0123 when you are close',
      );
      expect(find.byType(ActionChip), findsNothing);
      detector.open();
      for (var i = 0; i < 12; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 40));
        expect(pixels(chat), 0, reason: 'frame $i');
      }
      await tester.pumpAndSettle();
      final chips = find.byType(ActionChip);
      expect(chips, findsOneWidget);
      expect(pixels(chat), 0);
      expect(
        tester.getRect(chips).bottom,
        lessThanOrEqualTo(composer(tester, chat).top),
      );
    });

    testWidgets('scrolled up, a reaction moves nothing', (tester) async {
      final (chat, unread) = await openHeld(tester);
      await tester.drag(find.byType(Scrollable).first, const Offset(0, 300));
      await tester.pump(const Duration(milliseconds: 500));
      final scrolled = pixels(chat);
      expect(scrolled, greaterThan(0));
      await reactIncoming(tester, unread.last);
      expect(pixels(chat), scrolled);
    });
  });

  group('a chat at the bottom without a divider', () {
    testWidgets('keeps the bottom for a reaction coming and going', (
      tester,
    ) async {
      final (chat, newest) = await openPlain(tester);
      await reactIncoming(tester, newest.first);
      expectChipsVisible(tester, chat);
      await unreact(tester, chat);
      expect(chipRow, findsNothing);
      expect(pixels(chat), 0);
    });

    testWidgets('a reaction on an older message moves nothing', (tester) async {
      final (chat, newest) = await openPlain(tester);
      await reactIncoming(tester, newest.last);
      expect(pixels(chat), 0);
    });

    testWidgets('scrolled up, a reaction on the newest moves nothing', (
      tester,
    ) async {
      final (chat, newest) = await openPlain(tester);
      await tester.drag(find.byType(Scrollable).first, const Offset(0, 300));
      await tester.pump(const Duration(milliseconds: 500));
      final scrolled = pixels(chat);
      expect(scrolled, greaterThan(0));
      await reactIncoming(tester, newest.first);
      expect(pixels(chat), scrolled);
    });
  });
}
