// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages, deprecated_member_use

import 'dart:async';
import 'dart:convert';

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/archived/archived_chats.dart';
import 'package:fluffychat/pages/chat_list/chat_list.dart';
import 'package:fluffychat/pages/chat_list/chat_list_item.dart';
import 'package:fluffychat/pages/chat_list/chat_list_selection.dart';
import 'package:fluffychat/utils/firm_press.dart';
import 'package:fluffychat/utils/matrix_features.dart';
import 'package:fluffychat/utils/merged_contacts/store.dart';
import 'package:fluffychat/utils/merged_contacts/suggestion_service.dart';
import 'package:fluffychat/utils/shown_sync_status.dart';
import 'package:fluffychat/utils/terms_acceptance.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
// The SDK does not export the chunk type a timeline is made from.
// ignore: implementation_imports
import 'package:matrix/src/models/timeline_chunk.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// A client that is never logged in but looks synced, and keeps account
/// data writes (the merged contacts) locally.
class FakeChatListClient extends Client {
  FakeChatListClient(super.clientName, {required super.database});

  final accountDataWrites = <String>[];

  /// The member lists the server returns, by room ID, and the rooms whose
  /// members were asked for. Other rooms go to the real request.
  final serverMembers = <String, List<MatrixEvent>>{};
  final memberRequests = <String>[];

  @override
  Future<List<MatrixEvent>?> getMembersByRoom(
    String roomId, {
    String? at,
    Membership? membership,
    Membership? notMembership,
  }) async {
    final members = serverMembers[roomId];
    if (members == null) {
      return super.getMembersByRoom(
        roomId,
        at: at,
        membership: membership,
        notMembership: notMembership,
      );
    }
    memberRequests.add(roomId);
    return members;
  }

  /// The member events the server returns for a single member, by room ID
  /// and user ID, once each future completes. Others go to the real
  /// request.
  final serverMemberStates = <(String, String), Future<Map<String, Object?>>>{};

  @override
  Future<Map<String, Object?>> getRoomStateWithKey(
    String roomId,
    String eventType,
    String stateKey, {
    Format? format,
  }) {
    final member = eventType == EventTypes.RoomMember
        ? serverMemberStates[(roomId, stateKey)]
        : null;
    return member ??
        super.getRoomStateWithKey(roomId, eventType, stateKey, format: format);
  }

  @override
  String? get userID => '@me:x';

  @override
  String? get prevBatch => 'synced';

  @override
  Future<void> setAccountData(
    String userId,
    String type,
    Map<String, Object?> body,
  ) async {
    accountDataWrites.add(type);
    accountData[type] = BasicEvent(type: type, content: body);
  }

  /// The room account data written, each as the room ID, the type and the
  /// content as JSON, a space apart.
  final roomAccountDataWrites = <String>[];

  /// The answers of the server to the requests of the quick actions, one
  /// per request in the order sent: each waits for its completer, as a slow
  /// server would, and an error refuses it. A request past the list is
  /// answered at once.
  final answers = <Completer<void>>[];
  var _answered = 0;

  /// Waits for the next of [answers].
  Future<void> server() async {
    if (_answered >= answers.length) return;
    await answers[_answered++].future;
  }

  @override
  Future<void> setAccountDataPerRoom(
    String userId,
    String roomId,
    String type,
    Map<String, Object?> content,
  ) async {
    final room = getRoomById(roomId);
    if (type == 'm.marked_unread' && room is FakeChatListRoom) {
      room.calls.add('unread:${content['unread']}');
    }
    await server();
    roomAccountDataWrites.add('$roomId $type ${jsonEncode(content)}');
    room?.roomAccountData[type] = BasicEvent(type: type, content: content);
  }

  @override
  Future<void> setPushRule(
    PushRuleKind kind,
    String ruleId,
    List<Object?> actions, {
    String? before,
    String? after,
    List<PushCondition>? conditions,
    String? pattern,
  }) async {
    final room = getRoomById(ruleId);
    if (room is FakeChatListRoom) {
      room.calls.add(
        'push:${kind == PushRuleKind.room ? 'mentionsOnly' : 'dontNotify'}',
      );
    }
    await server();
  }

  /// The room state sent, as `type roomId content`, in order.
  final statesSent = <String>[];

  @override
  Future<String> setRoomStateWithKey(
    String roomId,
    String eventType,
    String stateKey,
    Map<String, Object?> body,
  ) async {
    statesSent.add('$eventType $roomId ${jsonEncode(body)}');
    await server();
    return '\$state${statesSent.length}';
  }

  /// The status messages sent, in order.
  final statusesSent = <String?>[];

  @override
  Future<CachedPresence> fetchCurrentPresence(
    String userId, {
    bool fetchOnlyFromCached = false,
  }) async => presences[userId] ?? CachedPresence.neverSeen(userId);

  @override
  Future<void> setPresence(
    String userId,
    PresenceType presence, {
    String? statusMsg,
  }) async {
    statusesSent.add(statusMsg);
    await server();
  }

  @override
  Future<void> deletePushRule(PushRuleKind kind, String ruleId) async {
    final room = getRoomById(ruleId);
    if (room is FakeChatListRoom) room.calls.add('push:notify');
    await server();
  }
}

/// A room that records the changes asked of it instead of sending them.
class FakeChatListRoom extends Room {
  FakeChatListRoom({
    required super.id,
    required super.client,
    super.notificationCount,
    super.membership,
  });

  final calls = <String>[];

  @override
  Future<void> setFavourite(bool favourite) async {
    calls.add('favourite:$favourite');
    await _server();
  }

  Future<void> _server() async {
    final client = this.client;
    if (client is FakeChatListClient) await client.server();
  }

  /// Records the favourite and low priority tags without an order as
  /// [setFavourite] and [setLowPriority] do, which the chat list's quick
  /// actions go through; a pin's order keeps its tag and order.
  void _tag(String tag, bool on, double? order) => calls.add(switch (tag) {
    TagType.favourite when order == null => 'favourite:$on',
    TagType.lowPriority when order == null => 'lowPriority:$on',
    _ => on ? 'tag:$tag:$order' : 'untag:$tag',
  });

  @override
  Future<void> addTag(String tag, {double? order}) async {
    _tag(tag, true, order);
    await _server();
  }

  @override
  Future<void> removeTag(String tag) async {
    _tag(tag, false, null);
    await _server();
  }

  @override
  Future<void> setLowPriority(bool lowPriority) async {
    calls.add('lowPriority:$lowPriority');
    await _server();
  }

  @override
  Future<void> setPushRuleState(PushRuleState newState) async {
    calls.add('push:${newState.name}');
    await _server();
  }

  @override
  Future<void> markUnread(bool unread) async {
    calls.add('unread:$unread');
    await _server();
  }

  /// The events [setReadMarker] was asked to move the read marker to.
  final readMarkers = <String?>[];

  @override
  Future<void> setReadMarker(
    String? eventId, {
    String? mRead,
    bool? public,
  }) async {
    readMarkers.add(eventId);
    calls.add('read');
    await _server();
  }

  @override
  Future<void> postReceipt(
    String eventId, {
    ReceiptType type = ReceiptType.mRead,
  }) async => calls.add('receipt');

  @override
  Future<void> leave({bool waitForSync = false}) async => calls.add('leave');

  /// Whether [sendFileEvent] records the files in [sentFiles] instead of
  /// sending them, with their local echo, as a room does.
  bool recordFiles = false;

  /// The files [sendFileEvent] was asked to send while [recordFiles], with
  /// the event each one replies to and its extra content, such as a caption.
  final sentFiles =
      <({String name, String? inReplyTo, Map<String, dynamic>? extra})>[];

  /// While set, [sendFileEvent] holds each file back until it completes, as
  /// a long upload does.
  Completer<void>? fileGate;

  @override
  Future<String?> sendFileEvent(
    MatrixFile file, {
    String? txid,
    Event? inReplyTo,
    String? editEventId,
    int? shrinkImageMaxDimension,
    MatrixImageFile? thumbnail,
    Map<String, dynamic>? extraContent,
    String? threadRootEventId,
    String? threadLastEventId,
    bool displayPendingEvent = true,
  }) async {
    if (!recordFiles) {
      return super.sendFileEvent(
        file,
        txid: txid,
        inReplyTo: inReplyTo,
        editEventId: editEventId,
        shrinkImageMaxDimension: shrinkImageMaxDimension,
        thumbnail: thumbnail,
        extraContent: extraContent,
        threadRootEventId: threadRootEventId,
        threadLastEventId: threadLastEventId,
        displayPendingEvent: displayPendingEvent,
      );
    }
    await fileGate?.future;
    sentFiles.add((
      name: file.name,
      inReplyTo: inReplyTo?.eventId,
      extra: extraContent,
    ));
    return '\$file${sentFiles.length}';
  }

  /// Whether [sendEvent] records the content of each event in [sentEvents]
  /// instead of sending it.
  bool recordEvents = false;

  /// The content [sendEvent] was asked to send while [recordEvents], with
  /// the event each one edits, if any.
  final sentEvents = <({Map<String, dynamic> content, String? editEventId})>[];

  @override
  Future<String?> sendEvent(
    Map<String, dynamic> content, {
    String type = EventTypes.Message,
    String? txid,
    Event? inReplyTo,
    String? editEventId,
    String? threadRootEventId,
    String? threadLastEventId,
    bool displayPendingEvent = true,
  }) async {
    if (!recordEvents) {
      final body = content['body'];
      if (recordTexts && type == EventTypes.Message && body is String) {
        sentTexts.add((text: body, editEventId: editEventId));
        return '\$text${sentTexts.length}';
      }
      return super.sendEvent(
        content,
        type: type,
        txid: txid,
        inReplyTo: inReplyTo,
        editEventId: editEventId,
        threadRootEventId: threadRootEventId,
        threadLastEventId: threadLastEventId,
        displayPendingEvent: displayPendingEvent,
      );
    }
    sentEvents.add((content: content, editEventId: editEventId));
    return '\$event${sentEvents.length}';
  }

  /// Whether text messages are recorded in [sentTexts] instead of sent:
  /// those [sendTextEvent] is asked to send, and the bodies of the messages
  /// [sendEvent] is, as the app sends text through it.
  bool recordTexts = false;

  /// The text messages sent while [recordTexts], with the event each one
  /// edits, if any.
  final sentTexts = <({String text, String? editEventId})>[];

  @override
  Future<String?> sendTextEvent(
    String message, {
    String? txid,
    Event? inReplyTo,
    String? editEventId,
    bool parseMarkdown = true,
    bool parseCommands = true,
    String msgtype = MessageTypes.Text,
    String? threadRootEventId,
    String? threadLastEventId,
    StringBuffer? commandStdout,
    bool addMentions = true,
    bool displayPendingEvent = true,
  }) async {
    if (!recordTexts) {
      return super.sendTextEvent(
        message,
        txid: txid,
        inReplyTo: inReplyTo,
        editEventId: editEventId,
        parseMarkdown: parseMarkdown,
        parseCommands: parseCommands,
        msgtype: msgtype,
        threadRootEventId: threadRootEventId,
        threadLastEventId: threadLastEventId,
        commandStdout: commandStdout,
        addMentions: addMentions,
        displayPendingEvent: displayPendingEvent,
      );
    }
    sentTexts.add((text: message, editEventId: editEventId));
    return '\$text${sentTexts.length}';
  }

  /// The messages [getTimeline] returns, oldest first, instead of the
  /// database's, when set.
  List<Event>? timelineEvents;

  @override
  Future<Timeline> getTimeline({
    void Function(int index)? onChange,
    void Function(int index)? onRemove,
    void Function(int insertID)? onInsert,
    void Function()? onNewEvent,
    void Function()? onUpdate,
    String? eventContextId,
    int? limit = Room.defaultHistoryCount,
  }) async {
    final events = timelineEvents;
    if (events == null) {
      return super.getTimeline(
        onChange: onChange,
        onRemove: onRemove,
        onInsert: onInsert,
        onNewEvent: onNewEvent,
        onUpdate: onUpdate,
        eventContextId: eventContextId,
        limit: limit,
      );
    }
    calls.add('timeline');
    // A timeline lists the newest first.
    return Timeline(
      room: this,
      chunk: TimelineChunk(events: events.reversed.toList()),
      onUpdate: onUpdate,
    );
  }

  /// Gives the chat [bodies] as its messages, oldest first, a minute apart
  /// and alternating between [partner] and the user, ending at [end].
  void setMessages(
    List<String> bodies, {
    String partner = '@someone:x',
    DateTime? end,
  }) {
    final last = end ?? DateTime(2026);
    // Members known, so the bubbles do not read them from the database.
    for (final user in [partner, '@me:x']) {
      if (getState(EventTypes.RoomMember, user) != null) continue;
      setState(
        StrippedStateEvent(
          type: EventTypes.RoomMember,
          content: {'membership': 'join'},
          senderId: user,
          stateKey: user,
        ),
      );
    }
    timelineEvents = [
      for (var i = 0; i < bodies.length; i++)
        Event(
          content: {'msgtype': 'm.text', 'body': bodies[i]},
          type: EventTypes.Message,
          eventId: '\$$id-$i',
          senderId: i.isEven ? partner : '@me:x',
          originServerTs: last.subtract(
            Duration(minutes: bodies.length - 1 - i),
          ),
          room: this,
        ),
    ];
    lastEvent = timelineEvents!.last;
  }

  /// Pins the room as a sync would, with [order] on the favourite tag when
  /// given.
  void pin([double? order]) {
    roomAccountData['m.tag'] = BasicEvent(
      type: 'm.tag',
      content: {
        'tags': {
          'm.favourite': {'order': ?order},
        },
      },
    );
  }
}

/// Stands in for the app's Matrix widget with one client and no bundles.
class FakeMatrix extends MatrixState {
  final Client fakeClient;
  final SharedPreferences prefs;

  FakeMatrix(this.fakeClient, this.prefs);

  @override
  Client get client => fakeClient;

  @override
  SharedPreferences get store => prefs;

  @override
  bool get hasComplexBundles => false;

  @override
  bool get hasClients => true;

  @override
  // Keyed by the user ID, as a lone account's bundle is, so the account
  // menu shows no bundle heading.
  Map<String?, List<Client?>> get accountBundles => {
    fakeClient.userID: [fakeClient],
  };

  @override
  List<Client?>? get currentBundle => [fakeClient];
}

/// Settings as the chat list tests expect them, and a fresh fake client
/// named [name] that looks synced, made by [create] when given.
Future<T> setUpFakeChatList<T extends FakeChatListClient>(
  String name, {
  T Function(String name, DatabaseApi database)? create,
}) async {
  SharedPreferences.setMockInitialValues({});
  await AppSettings.init(loadWebConfigFile: false);
  await AppSettings.checkForUpdates.setItem(false);
  await AppSettings.mergedContactSuggestions.setItem(false);
  await AppSettings.mergedContactsPhoneRegion.setItem('US');
  await AppSettings.matrixFeaturesMode.setItem('auto');
  await AppSettings.matrixFeatureOverrides.setItem('{}');
  // Agreed to the Terms of use, so chats show the composer.
  await TermsAcceptance.recordOnDevice();
  // The chat list stores the filter last picked.
  await AppSettings.store.remove(AppSettings.chatFilter.key);
  await AppSettings.store.remove(MatrixFeatures.scanCacheKeyFor(name));
  MatrixFeatures.scanStoredState = false;

  sqfliteFfiInit();
  final database = await MatrixSdkDatabase.init(
    name,
    database: await databaseFactoryFfi.openDatabase(':memory:'),
    sqfliteFactory: databaseFactoryFfi,
  );
  final client =
      create?.call(name, database) ??
      FakeChatListClient(name, database: database) as T;
  // Looks synced to the header, which otherwise shows a spinner.
  client.onSync.add(SyncUpdate(nextBatch: 'synced'));
  return client;
}

/// Stops what the chat list started for [client].
void tearDownFakeChatList(Client client) {
  MergeSuggestionService.disposeFor(client);
  MergedContactsStore.disposeFor(client);
  MatrixFeatures.disposeFor(client);
  ShownSyncStatus.disposeFor(client);
}

/// A space named [name] holding [children], as a bridge sets one up.
Room addFakeSpace(
  Client client,
  String id,
  String name,
  List<String> children,
) {
  final space = Room(id: id, client: client);
  space.setState(
    StrippedStateEvent(
      type: EventTypes.RoomCreate,
      content: {'type': RoomCreationTypes.mSpace},
      senderId: '@bridge:x',
      stateKey: '',
    ),
  );
  space.setState(
    StrippedStateEvent(
      type: EventTypes.RoomName,
      content: {'name': name},
      senderId: '@bridge:x',
      stateKey: '',
    ),
  );
  for (final child in children) {
    space.setState(
      StrippedStateEvent(
        type: EventTypes.SpaceChild,
        content: {
          'via': ['x'],
        },
        senderId: '@bridge:x',
        stateKey: child,
      ),
    );
  }
  client.rooms.add(space);
  return space;
}

/// Marks [room] as a portal of a bridge whose bot is [bot], as mautrix
/// bridges do with an `m.bridge` event ([type] picks the older name).
void addFakeBridge(
  Room room, {
  String bot = '@imessagebot:x',
  String network = 'iMessage',
  String type = 'm.bridge',
}) => room.setState(
  StrippedStateEvent(
    type: type,
    content: {
      'bridgebot': bot,
      'protocol': {'id': network.toLowerCase(), 'displayname': network},
    },
    senderId: bot,
    stateKey: 'net/${room.id}',
  ),
);

/// A chat named [name], joined unless [membership] says otherwise;
/// one-to-one with [partner] when given, else a group.
FakeChatListRoom addFakeChat(
  Client client,
  String id,
  String name, {
  String? partner,
  int notificationCount = 0,
  DateTime? lastMessageTime,
  Membership membership = Membership.join,
}) {
  final room = FakeChatListRoom(
    id: id,
    client: client,
    notificationCount: notificationCount,
    membership: membership,
  );
  final sender = partner ?? '@someone:x';
  room.setState(
    StrippedStateEvent(
      type: EventTypes.RoomName,
      content: {'name': name},
      senderId: sender,
      stateKey: '',
    ),
  );
  room.setState(
    StrippedStateEvent(
      type: EventTypes.RoomMember,
      content: {'membership': 'join', 'displayname': name},
      senderId: sender,
      stateKey: sender,
    ),
  );
  room.lastEvent = Event(
    content: {'msgtype': 'm.text', 'body': 'hello from $name'},
    type: EventTypes.Message,
    eventId: '\$$id-last',
    senderId: sender,
    originServerTs: lastMessageTime ?? DateTime(2026),
    room: room,
  );
  client.rooms.add(room);
  if (partner != null) {
    // Known presence, so the avatar does not read it from the database.
    client.presences[partner] = CachedPresence.neverSeen(partner);
    final direct = Map<String, Object?>.from(
      client.accountData['m.direct']?.content ?? {},
    );
    direct[partner] = [...?(direct[partner] as List?), id];
    client.accountData['m.direct'] = BasicEvent(
      type: 'm.direct',
      content: direct,
    );
  }
  return room;
}

/// A bridged group chat as a bridge sets one up: the user, [people] (user
/// ID to display name) and the bridge [bot] joined, named [name] or, with
/// none, after its people. With [groupDm] its bridge state says `dm` in the
/// legacy `com.beeper.room_type` key and `group_dm` in
/// `com.beeper.room_type.v2`, as a bridgev2 bridge writes it for a group DM
/// such as an Xbox group; without, it names no type. Listed in `m.direct`
/// under the first person when [listed].
FakeChatListRoom addFakeBridgedGroup(
  Client client,
  String id, {
  required Map<String, String> people,
  String? name,
  String bot = '@xboxbot:x',
  String network = 'Xbox',
  bool groupDm = true,
  bool listed = false,
}) {
  final room = FakeChatListRoom(id: id, client: client);
  if (name != null) {
    room.setState(
      StrippedStateEvent(
        type: EventTypes.RoomName,
        content: {'name': name},
        senderId: bot,
        stateKey: '',
      ),
    );
  }
  for (final MapEntry(key: user, value: name) in {
    ...people,
    bot: '$network bridge bot',
    client.userID!: 'Me',
  }.entries) {
    room.setState(
      StrippedStateEvent(
        type: EventTypes.RoomMember,
        content: {'membership': 'join', 'displayname': name},
        senderId: user,
        stateKey: user,
      ),
    );
  }
  room.summary = RoomSummary.fromJson({
    'm.heroes': [...people.keys, bot],
    'm.joined_member_count': people.length + 2,
    'm.invited_member_count': 0,
  });
  room.setState(
    StrippedStateEvent(
      type: 'm.bridge',
      content: {
        'bridgebot': bot,
        'protocol': {'id': network.toLowerCase(), 'displayname': network},
        if (groupDm) ...{
          'com.beeper.room_type': 'dm',
          'com.beeper.room_type.v2': 'group_dm',
        },
      },
      senderId: bot,
      stateKey: 'net/$id',
    ),
  );
  room.lastEvent = Event(
    content: {'msgtype': 'm.text', 'body': 'gg'},
    type: EventTypes.Message,
    eventId: '\$$id-last',
    senderId: people.keys.first,
    originServerTs: DateTime(2026),
    room: room,
  );
  client.rooms.add(room);
  if (listed) {
    final first = people.keys.first;
    final direct = Map<String, Object?>.from(
      client.accountData['m.direct']?.content ?? {},
    );
    direct[first] = [...?(direct[first] as List?), id];
    client.accountData['m.direct'] = BasicEvent(
      type: 'm.direct',
      content: direct,
    );
  }
  return room;
}

/// A one-to-one chat with [partner] that has no name of its own, so it is
/// named after [partner], its summary's hero, whose member event is neither
/// in memory nor in the database: as lazy loading leaves a chat whose
/// recent messages are all the user's. The last message is the user's.
FakeChatListRoom addFakeUnloadedDirectChat(
  Client client,
  String id,
  String partner,
) {
  final room = FakeChatListRoom(id: id, client: client);
  room.summary = RoomSummary.fromJson({
    'm.heroes': [partner],
    'm.joined_member_count': 2,
    'm.invited_member_count': 0,
  });
  room.lastEvent = Event(
    content: {'msgtype': 'm.text', 'body': 'see you there'},
    type: EventTypes.Message,
    eventId: '\$$id-last',
    senderId: client.userID!,
    originServerTs: DateTime.now(),
    room: room,
  );
  client.rooms.add(room);
  client.presences[partner] = CachedPresence.neverSeen(partner);
  final direct = Map<String, Object?>.from(
    client.accountData['m.direct']?.content ?? {},
  );
  direct[partner] = [...?(direct[partner] as List?), id];
  client.accountData['m.direct'] = BasicEvent(
    type: 'm.direct',
    content: direct,
  );
  return room;
}

/// Shows the chat list of [client] at `/rooms`, with chat and merged contact
/// routes that name what they opened. Returns the router to read the
/// location from.
///
/// [matrix] stands in for the app's account state, as several accounts do;
/// a single account of [client] by default. With [brightness] the app's own
/// theme in that brightness applies, else a plain light one.
Future<GoRouter> pumpFakeChatList(
  WidgetTester tester,
  Client client, {
  MatrixState? matrix,
  Brightness? brightness,
}) async {
  final prefs = await SharedPreferences.getInstance();
  final router = GoRouter(
    initialLocation: '/rooms',
    routes: [
      GoRoute(
        path: '/rooms',
        builder: (context, state) => const ChatList(activeChat: null),
        routes: [
          // A merged contact's screen, naming the message it opened at and
          // the room that message is in.
          GoRoute(
            path: 'contact/:contactid',
            builder: (context, state) {
              final query = state.uri.queryParameters;
              final at = query['event'] == null
                  ? ''
                  : ' at ${query['event']} in ${query['room']}';
              return Text(
                'opened contact ${state.pathParameters['contactid']}$at',
              );
            },
          ),
          GoRoute(
            path: 'archived',
            builder: (context, state) => const ArchivedChats(),
          ),
          GoRoute(
            path: ':roomid',
            builder: (context, state) =>
                Text('opened ${state.pathParameters['roomid']}'),
            routes: [
              GoRoute(
                path: 'details',
                builder: (context, state) =>
                    Text('details of ${state.pathParameters['roomid']}'),
              ),
            ],
          ),
        ],
      ),
    ],
  );
  await tester.pumpWidget(
    Provider<MatrixState>.value(
      value: matrix ?? FakeMatrix(client, prefs),
      child: MaterialApp.router(
        theme: ThemeData(
          appBarTheme: const AppBarTheme(
            systemOverlayStyle: SystemUiOverlayStyle.dark,
          ),
        ),
        builder: brightness == null
            ? null
            : (context, child) => Theme(
                data: FluffyThemes.buildTheme(context, brightness),
                child: child!,
              ),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        routerConfig: router,
      ),
    ),
  );
  await tester.pumpAndSettle();
  return router;
}

/// Ends a test with nothing pending: the list is taken down and the merge
/// suggestion service, which it starts, is stopped.
Future<void> finishFakeChatList(WidgetTester tester, Client client) async {
  await tester.pumpWidget(const SizedBox());
  MergeSuggestionService.disposeFor(client);
  MatrixFeatures.disposeFor(client);
  await tester.pump(const Duration(seconds: 5));
}

/// The avatar of the chat row that shows [name]. A long press on it, like
/// one elsewhere on the row, selects the chat; a firm press peeks at it.
Finder chatRowAvatar(String name) => find
    .descendant(
      of: find
          .ancestor(of: find.text(name), matching: find.byType(ChatListItem))
          .first,
      matching: find.byType(SelectableAvatar),
    )
    .first;

/// Starts a fresh firm press service whose mocked platform channel answers
/// [supported] to `isDeepPressSupported`, as a phone that can (or cannot)
/// classify a deep press would. Call it before the list is pumped.
Future<void> setUpFirmPress(WidgetTester tester, {bool supported = true}) {
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    const MethodChannel(FirmPress.channelName),
    (call) async => call.method == 'isDeepPressSupported' ? supported : null,
  );
  FirmPress.instance = FirmPress();
  return FirmPress.instance.ensureInitialized();
}

/// What the Android side sends when the touch at [at] turns into a deep
/// press.
Future<void> sendFirmPress(WidgetTester tester, Offset at) async {
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    FirmPress.channelName,
    const StandardMethodCodec().encodeMethodCall(
      MethodCall('deepPress', {'x': at.dx, 'y': at.dy}),
    ),
    (_) {},
  );
  await tester.pump();
}

/// Pressures of 255 at (ms after touch-down) as a Pixel 10 Pro reported
/// them: a firm press held on, one eased off at 600 ms, and a normal long
/// press (the hardest of the three measured).
const firmCurve = [
  (0, 60),
  (150, 170),
  (300, 190),
  (450, 210),
  (600, 218),
  (800, 205),
];
const easedCurve = [(0, 60), (150, 170), (300, 190), (450, 200), (600, 120)];
const normalCurve = [(0, 50), (150, 131), (300, 157), (500, 165), (675, 178)];

/// A finger whose touches carry a pressure, moving the test clock along
/// with the events' own.
class PressingFinger {
  PressingFinger(this.tester, this.position, {this.pointer = 900});

  final WidgetTester tester;
  final int pointer;

  /// Where the next event puts the finger; a test may move it between
  /// presses.
  Offset position;
  int _now = 0;
  bool _down = false;

  /// Where the last event put the finger, for the next move's delta, which
  /// the drag recognizers go by.
  Offset? _sent;

  /// Lets time pass, without an event, until [ms] after touch-down.
  Future<void> waitUntil(int ms) async {
    await tester.pump(Duration(milliseconds: ms - _now));
    _now = ms;
    await tester.pump();
  }

  /// Reports [pressure], of 255, at [ms], with the finger at [position].
  Future<void> press(int ms, int pressure) async {
    await waitUntil(ms);
    final time = Duration(milliseconds: ms);
    await tester.sendEventToBinding(
      _down
          ? PointerMoveEvent(
              pointer: pointer,
              position: position,
              delta: position - (_sent ?? position),
              timeStamp: time,
              pressure: pressure / 255,
              pressureMin: 0,
            )
          : PointerDownEvent(
              pointer: pointer,
              position: position,
              timeStamp: time,
              pressure: pressure / 255,
              pressureMin: 0,
            ),
    );
    _down = true;
    _sent = position;
    await tester.pump();
  }

  /// Plays [samples], (ms after touch-down, how far the finger has moved
  /// from [from], pressure of 255), with [press].
  Future<void> trace(Offset from, List<(int, Offset, int)> samples) async {
    for (final (ms, moved, pressure) in samples) {
      position = from + moved;
      await press(ms, pressure);
    }
  }

  Future<void> play(List<(int, int)> curve) async {
    for (final (ms, pressure) in curve) {
      await press(ms, pressure);
    }
  }

  /// Moves by [delta] in ten steps 16 ms apart, at [pressure].
  Future<void> drag(Offset delta, {int pressure = 120}) async {
    for (var i = 0; i < 10; i++) {
      position += delta / 10;
      await tester.sendEventToBinding(
        PointerMoveEvent(
          pointer: pointer,
          position: position,
          delta: delta / 10,
          timeStamp: Duration(milliseconds: _now),
          pressure: pressure / 255,
          pressureMin: 0,
        ),
      );
      _sent = position;
      await tester.pump(const Duration(milliseconds: 16));
      _now += 16;
    }
  }

  Future<void> lift() async {
    await tester.sendEventToBinding(
      PointerUpEvent(
        pointer: pointer,
        position: position,
        timeStamp: Duration(milliseconds: _now),
      ),
    );
    _down = false;
    await tester.pumpAndSettle();
  }

  Future<void> cancel() async {
    await tester.sendEventToBinding(
      PointerCancelEvent(pointer: pointer, position: position),
    );
    _down = false;
    await tester.pumpAndSettle();
  }
}
