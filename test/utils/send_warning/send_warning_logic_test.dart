// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

import 'dart:convert';

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/utils/bridge_provisioning.dart';
import 'package:fluffychat/utils/send_warning/handles.dart';
import 'package:fluffychat/utils/send_warning/imessage_handles_contract.dart';
import 'package:fluffychat/utils/send_warning/inbound.dart';
import 'package:fluffychat/utils/send_warning/network_warning.dart';
import 'package:fluffychat/utils/send_warning/send_choices.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:matrix/matrix.dart';

import '../../pages/chat_list/chat_list_fakes.dart';

/// The handles of each room, set by hand: the address warning's decision
/// without the bridge.
class FakeHandleSource implements HandleSource {
  final states = <String, HandleState>{};
  final switches = <(String, String?)>[];

  @override
  HandleState? stateOf(Room room) => states[room.id];

  @override
  Future<HandleState> fetch(Room room) async =>
      states[room.id] ?? (throw const SendFromException(SendFromFailure.other));

  @override
  Future<HandleState> setSendFrom(Room room, String? address) async {
    switches.add((room.id, address));
    final addressed = states[room.id]?.addressed;
    final now = HandleState(
      addressed: addressed,
      sendFrom: address ?? addressed,
      reason: address == null
          ? SendFromReason.addressed
          : SendFromReason.chosen,
      chosenBy: address == null ? HandleChooser.unknown : HandleChooser.client,
      changeable: true,
    );
    states[room.id] = now;
    return now;
  }
}

const _phone = 'tel:+14045550112';
const _email = 'mailto:gray@example.com';

final _t0 = DateTime(2026, 12, 3, 10);

InboundMessage _inbound(String roomId, String eventId, DateTime at) =>
    InboundMessage(roomId: roomId, eventId: eventId, sentAt: at);

const _imessage = SendNetwork(id: '!im:x', room: null, name: 'iMessage');
const _gmessages = SendNetwork(
  id: '!gm:x',
  room: null,
  name: 'Google Messages',
);
const _networks = [_imessage, _gmessages];

void main() {
  group('OnPurposeChoice', () {
    final choice = OnPurposeChoice(
      value: '!gm:x',
      chosenAt: _t0.add(const Duration(minutes: 5)),
      afterEventId: r'$lunch',
      afterSentAt: _t0,
    );

    test('a message they sent after the one known when choosing clears it', () {
      expect(
        choice.clearedBy(
          _inbound('!im:x', r'$sure', _t0.add(const Duration(hours: 6))),
        ),
        isTrue,
      );
      // One that took a while to arrive counts too: it is newer than the
      // message known, though older than the choice.
      expect(
        choice.clearedBy(
          _inbound('!gm:x', r'$late', _t0.add(const Duration(minutes: 1))),
        ),
        isTrue,
      );
    });

    test('the message known then, or an older one, does not', () {
      expect(choice.clearedBy(_inbound('!im:x', r'$lunch', _t0)), isFalse);
      expect(
        choice.clearedBy(
          _inbound('!im:x', r'$old', _t0.subtract(const Duration(days: 1))),
        ),
        isFalse,
      );
      expect(choice.clearedBy(null), isFalse);
    });

    test('with no message known then, one sent after the choice clears it', () {
      final first = OnPurposeChoice(value: '!gm:x', chosenAt: _t0);
      expect(
        first.clearedBy(
          _inbound('!im:x', r'$a', _t0.subtract(const Duration(minutes: 1))),
        ),
        isFalse,
      );
      expect(
        first.clearedBy(
          _inbound('!im:x', r'$b', _t0.add(const Duration(minutes: 1))),
        ),
        isTrue,
      );
    });

    test('holds only for the value chosen', () {
      final inbound = _inbound('!im:x', r'$lunch', _t0);
      expect(choice.holdsFor('!gm:x', inbound), isTrue);
      expect(choice.holdsFor('!wa:x', inbound), isFalse);
    });

    test('is stored and read back', () {
      final back = OnPurposeChoice.fromJson(
        jsonDecode(jsonEncode(choice.toJson())),
      )!;
      expect(back.value, choice.value);
      expect(back.chosenAt, choice.chosenAt);
      expect(back.afterEventId, choice.afterEventId);
      expect(back.afterSentAt, choice.afterSentAt);
    });
  });

  group('networkWarningFor', () {
    final lunch = _inbound('!im:x', r'$lunch', _t0);

    test('warns when they last wrote on another network than the target', () {
      final warning = networkWarningFor(
        networks: _networks,
        target: '!gm:x',
        inbound: lunch,
        choice: null,
      );
      expect(warning?.theirs.name, 'iMessage');
      expect(warning?.ours.name, 'Google Messages');
    });

    test('not when the message goes out on their network', () {
      expect(
        networkWarningFor(
          networks: _networks,
          target: '!im:x',
          inbound: lunch,
          choice: null,
        ),
        isNull,
      );
    });

    test('not when they never wrote, or wrote on no network offered', () {
      expect(
        networkWarningFor(
          networks: _networks,
          target: '!gm:x',
          inbound: null,
          choice: null,
        ),
        isNull,
      );
      expect(
        networkWarningFor(
          networks: _networks,
          target: '!gm:x',
          inbound: _inbound('!left:x', r'$x', _t0),
          choice: null,
        ),
        isNull,
      );
    });

    test('a choice of the target keeps it quiet until they write again', () {
      final choice = OnPurposeChoice(
        value: '!gm:x',
        chosenAt: _t0.add(const Duration(minutes: 5)),
        afterEventId: r'$lunch',
        afterSentAt: _t0,
      );
      expect(
        networkWarningFor(
          networks: _networks,
          target: '!gm:x',
          inbound: lunch,
          choice: choice,
        ),
        isNull,
      );
      expect(
        networkWarningFor(
          networks: _networks,
          target: '!gm:x',
          inbound: _inbound(
            '!im:x',
            r'$sure',
            _t0.add(const Duration(hours: 6)),
          ),
          choice: choice,
        ),
        isNotNull,
      );
    });

    test('a choice of another network does not cover the target', () {
      expect(
        networkWarningFor(
          networks: _networks,
          target: '!gm:x',
          inbound: lunch,
          choice: OnPurposeChoice(
            value: '!wa:x',
            chosenAt: _t0.add(const Duration(minutes: 5)),
            afterEventId: r'$lunch',
            afterSentAt: _t0,
          ),
        ),
        isNotNull,
      );
    });
  });

  group('addresses', () {
    test('a phone number shows in full, as the app formats numbers', () {
      // With no-break spaces, so it stays on one line.
      expect(displayHandle(_phone, region: 'US'), '(404)\u00A0555-0112');
      expect(
        displayHandle('tel:(404) 555-0112', region: 'US'),
        '(404)\u00A0555-0112',
      );
      expect(displayHandle(_phone, region: 'GB'), '+1\u00A0404-555-0112');
      expect(
        displayHandle('tel:+447700900123', region: 'US'),
        '+44\u00A07700900123',
      );
      expect(displayHandle(_email), 'gray@example.com');
    });

    test('are compared as addresses, not as text', () {
      expect(sameHandle('mailto:Gray@Example.com', _email), isTrue);
      expect(sameHandle('tel:+1 (404) 555-0112', _phone), isTrue);
      expect(sameHandle(_phone, _email), isFalse);
    });
  });

  group('addressWarningFor, against a fake source', () {
    late FakeChatListClient client;
    late Room sal;
    final source = FakeHandleSource();

    setUp(() async {
      client = await setUpFakeChatList('address warning logic');
      sal = addFakeChat(client, '!sal:x', 'Sal', partner: '@imessage_sal:x');
      source.states.clear();
    });
    tearDown(() => tearDownFakeChatList(client));

    AddressWarning? decide({
      OnPurposeChoice? choice,
      InboundMessage? inbound,
    }) => addressWarningFor(
      source.stateOf(sal),
      choice: choice,
      inbound: inbound,
    );

    test('warns when the reply would come from another address', () {
      source.states[sal.id] = const HandleState(
        changeable: true,
        addressed: _phone,
        sendFrom: _email,
        reason: SendFromReason.byDefault,
      );
      final warning = decide();
      expect(warning?.addressed, _phone);
      expect(warning?.send, _email);
    });

    test('not when it comes from the address they wrote to', () {
      source.states[sal.id] = const HandleState(
        changeable: true,
        addressed: _phone,
        sendFrom: 'tel:+1 404 555 0112',
        reason: SendFromReason.addressed,
      );
      expect(decide(), isNull);
    });

    test('an unknown address never warns', () {
      expect(decide(), isNull);
      source.states[sal.id] = const HandleState(
        sendFrom: _email,
        changeable: true,
      );
      expect(decide(), isNull);
      source.states[sal.id] = const HandleState(
        addressed: _phone,
        changeable: true,
      );
      expect(decide(), isNull);
    });

    test('a chat that cannot change its address never warns', () {
      source.states[sal.id] = const HandleState(
        addressed: _phone,
        sendFrom: _email,
        reason: SendFromReason.chosen,
        chosenBy: HandleChooser.appleDevice,
      );
      expect(decide(), isNull);
    });

    test('an address a client chose is on purpose; one an Apple device '
        'chose is not', () {
      source.states[sal.id] = const HandleState(
        changeable: true,
        addressed: _phone,
        sendFrom: _email,
        reason: SendFromReason.chosen,
        chosenBy: HandleChooser.client,
      );
      expect(decide(), isNull);
      source.states[sal.id] = const HandleState(
        changeable: true,
        addressed: _phone,
        sendFrom: _email,
        reason: SendFromReason.chosen,
        chosenBy: HandleChooser.appleDevice,
      );
      expect(decide(), isNotNull);
    });

    test('Seam\'s own note of the address holds until they write again', () {
      source.states[sal.id] = const HandleState(
        changeable: true,
        addressed: _phone,
        sendFrom: _email,
        reason: SendFromReason.chosen,
      );
      final known = _inbound(sal.id, r'$late', _t0);
      final choice = OnPurposeChoice(
        value: _email,
        chosenAt: _t0.add(const Duration(minutes: 1)),
        afterEventId: known.eventId,
        afterSentAt: known.sentAt,
      );
      expect(decide(choice: choice, inbound: known), isNull);
      expect(
        decide(
          choice: choice,
          inbound: _inbound(
            sal.id,
            r'$next',
            _t0.add(const Duration(hours: 1)),
          ),
        ),
        isNotNull,
      );
    });
  });

  group('the bridge\'s handles (contract v1)', () {
    late FakeChatListClient client;
    late FakeChatListRoom sal;
    final requests = <http.Request>[];
    var answers = <http.Response>[];

    BridgeHandleSource source() => BridgeHandleSource(
      BridgeProvisioning(
        httpClient: MockClient((request) async {
          requests.add(request);
          return answers.length > 1 ? answers.removeAt(0) : answers.single;
        }),
        homeserver: Uri.parse('https://x.example'),
        accessToken: 'token',
        userId: '@me:x',
      ),
    );

    /// Contract v1 content: Sal wrote to the phone number, and the user last
    /// sent from the email on their Mac.
    Map<String, Object?> v1({
      String? sendFrom = _email,
      String reason = 'chosen',
      String? chosenBy = 'apple_device',
      String? addressed = _phone,
      bool changeable = true,
      String service = 'iMessage',
    }) => {
      'version': 1,
      'service': service,
      'send_from': sendFrom,
      'reason': reason,
      'chosen_by': chosenBy,
      'addressed': addressed,
      'their_address': 'mailto:sal@example.com',
      'available': [_phone, _email],
      'changeable': changeable,
    };

    void setHandles(Map<String, Object?> content, {String? sender}) =>
        sal.setState(
          StrippedStateEvent(
            type: handlesStateType,
            content: content,
            senderId: sender ?? '@imessagebot:x',
            stateKey: handlesStateKey,
          ),
        );

    /// The proxy's path for Sal's chat, its segments decoded: the room ID
    /// goes in whole, escaped on the wire.
    const path = [
      '_matrix',
      'client',
      'unstable',
      'net.graysons.bridge',
      'imessage',
      'v3',
      'send_handle',
      '!sal:x',
    ];

    setUp(() async {
      client = await setUpFakeChatList('handles contract');
      sal = addFakeChat(client, '!sal:x', 'Sal', partner: '@imessage_sal:x');
      addFakeBridge(sal);
      requests.clear();
      answers = [http.Response(jsonEncode(v1()), 200)];
    });
    tearDown(() => tearDownFakeChatList(client));

    test('a contract v1 event whose reply would come from another address '
        'warns', () {
      setHandles(v1());
      final warning = addressWarningFor(source().stateOf(sal));
      expect(warning?.addressed, _phone);
      expect(warning?.send, _email);
    });

    test('reads the state the bridge bot sent', () {
      expect(source().stateOf(sal), isNull);
      setHandles(v1());
      final state = source().stateOf(sal)!;
      expect(state.sendFrom, _email);
      expect(state.reason, SendFromReason.chosen);
      expect(state.chosenBy, HandleChooser.appleDevice);
      expect(state.addressed, _phone);
      expect(state.theirAddress, 'mailto:sal@example.com');
      expect(state.available, [_phone, _email]);
      expect(state.changeable, isTrue);
      expect(state.sms, isFalse);
      expect(state.automatic, isFalse);
    });

    test('an SMS chat reads as SMS and never warns', () {
      setHandles(
        v1(
          service: 'SMS',
          reason: 'sms',
          chosenBy: null,
          addressed: null,
          changeable: false,
        ),
      );
      final state = source().stateOf(sal)!;
      expect(state.sms, isTrue);
      expect(state.changeable, isFalse);
      expect(state.reason, SendFromReason.sms);
      expect(addressWarningFor(state), isNull);
    });

    test('a chat that cannot change its address never warns', () {
      setHandles(v1(changeable: false));
      expect(addressWarningFor(source().stateOf(sal)), isNull);
    });

    test('names it does not know read as unknown, nulls as unseen', () {
      setHandles(v1(reason: 'guessed', chosenBy: 'robot', addressed: null));
      final state = source().stateOf(sal)!;
      expect(state.addressed, isNull);
      expect(state.reason, SendFromReason.unknown);
      expect(state.chosenBy, HandleChooser.unknown);
      expect(addressWarningFor(state), isNull);
    });

    test('ignores the state when anyone but the bridge bot sent it', () {
      setHandles(v1(), sender: '@imessage_sal:x');
      expect(source().stateOf(sal), isNull);
    });

    test('fetch GETs the chat\'s state with the user\'s token, and it stands '
        'until an event comes', () async {
      final handles = source();
      final state = await handles.fetch(sal);
      expect(state.sendFrom, _email);
      final request = requests.single;
      expect(request.method, 'GET');
      expect(request.url.pathSegments, path);
      expect(request.url.queryParameters, {'user_id': '@me:x'});
      expect(request.headers['Authorization'], 'Bearer token');
      expect(handles.stateOf(sal)?.sendFrom, _email);
      setHandles(v1(sendFrom: _phone, reason: 'addressed', chosenBy: null));
      expect(handles.stateOf(sal)?.sendFrom, _phone);
    });

    test('switching PUTs send_from, and null clears the choice', () async {
      answers = [
        http.Response(
          jsonEncode(
            v1(sendFrom: _phone, reason: 'chosen', chosenBy: 'client'),
          ),
          200,
        ),
      ];
      final state = await source().setSendFrom(sal, _phone);
      expect(state.sendFrom, _phone);
      expect(state.chosenBy, HandleChooser.client);
      expect(requests.single.method, 'PUT');
      expect(requests.single.url.pathSegments, path);
      expect(requests.single.headers['Authorization'], 'Bearer token');
      expect(jsonDecode(requests.single.body), {'send_from': _phone});
      requests.clear();
      answers = [
        http.Response(
          jsonEncode(v1(sendFrom: _phone, reason: 'addressed', chosenBy: null)),
          200,
        ),
      ];
      final cleared = await source().setSendFrom(sal, null);
      expect(cleared.automatic, isTrue);
      expect(jsonDecode(requests.single.body), {'send_from': null});
    });

    Future<SendFromFailure?> failureFor(http.Response response) async {
      answers = [response];
      try {
        await source().setSendFrom(sal, _phone);
        return null;
      } on SendFromException catch (e) {
        return e.failure;
      }
    }

    test('errors read by status', () async {
      for (final (status, errcode, failure) in [
        (400, 'M_BAD_JSON', SendFromFailure.refused),
        (
          400,
          'NET.GRAYSONS.IMESSAGE.NOT_YOUR_ADDRESS',
          SendFromFailure.refused,
        ),
        (404, 'M_NOT_FOUND', SendFromFailure.unknownChat),
        (
          503,
          'NET.GRAYSONS.IMESSAGE.NOT_CONNECTED',
          SendFromFailure.notConnected,
        ),
        (403, 'M_FORBIDDEN', SendFromFailure.other),
      ]) {
        expect(
          await failureFor(
            http.Response(jsonEncode({'errcode': errcode}), status),
          ),
          failure,
          reason: '$status $errcode',
        );
      }
      expect(
        await failureFor(http.Response('oops', 502)),
        SendFromFailure.other,
      );
    });

    test('a 409 asks again, so the chat reads as not changeable', () async {
      final handles = source();
      answers = [
        http.Response(
          jsonEncode({'errcode': 'NET.GRAYSONS.IMESSAGE.NOT_CHANGEABLE'}),
          409,
        ),
        http.Response(jsonEncode(v1(changeable: false)), 200),
      ];
      await expectLater(
        handles.setSendFrom(sal, _phone),
        throwsA(
          isA<SendFromException>().having(
            (e) => e.failure,
            'failure',
            SendFromFailure.notChangeable,
          ),
        ),
      );
      expect([for (final r in requests) r.method], ['PUT', 'GET']);
      expect(handles.stateOf(sal)?.changeable, isFalse);
    });

    test('a 200 that still sends from another address is no switch', () async {
      expect(
        await failureFor(http.Response(jsonEncode(v1()), 200)),
        SendFromFailure.notApplied,
      );
    });
  });

  group('lastInboundMessage', () {
    late FakeChatListClient client;
    late FakeChatListRoom im;
    late FakeChatListRoom gm;

    Event message(Room room, String id, String sender, DateTime at) => Event(
      content: {'msgtype': 'm.text', 'body': id},
      type: EventTypes.Message,
      eventId: id,
      senderId: sender,
      originServerTs: at,
      room: room,
    );

    setUp(() async {
      client = await setUpFakeChatList('inbound');
      im = addFakeChat(client, '!im:x', 'Sal', partner: '@imessage_sal:x');
      addFakeBridge(im);
      gm = addFakeChat(client, '!gm:x', 'Sal', partner: '@gmessages_sal:x');
      addFakeBridge(gm, bot: '@gmessagesbot:x', network: 'Google Messages');
    });
    tearDown(() => tearDownFakeChatList(client));

    test('the newest of theirs across the rooms, not the user\'s or the '
        'bot\'s', () async {
      im.lastEvent = message(im, r'$im', '@imessage_sal:x', _t0);
      gm.lastEvent = message(
        gm,
        r'$gm',
        '@me:x',
        _t0.add(const Duration(hours: 1)),
      );
      expect((await lastInboundMessage([im, gm]))?.eventId, r'$im');
      im.lastEvent = message(
        im,
        r'$bot',
        '@imessagebot:x',
        _t0.add(const Duration(hours: 2)),
      );
      expect(await lastInboundMessage([im, gm]), isNull);
    });

    test('a reply the user wrote last does not hide the message it '
        'answered', () async {
      im.lastEvent = message(
        im,
        r'$reply',
        '@me:x',
        _t0.add(const Duration(minutes: 2)),
      );
      gm.lastEvent = message(gm, r'$gm', '@gmessages_sal:x', _t0);
      final loaded = [
        im.lastEvent!,
        message(
          im,
          r'$asked',
          '@imessage_sal:x',
          _t0.add(const Duration(minutes: 1)),
        ),
      ];
      expect(lastInboundInMemory([im, gm], loaded: loaded)?.eventId, r'$asked');
      // Without the timeline, the stored events have it.
      await client.database.storeEventUpdate(
        im.id,
        loaded.last,
        EventUpdateType.timeline,
        client,
      );
      expect((await lastInboundMessage([im, gm]))?.eventId, r'$asked');
      expect(lastInboundInMemory([im, gm])?.eventId, r'$gm');
    });
  });

  group('SendChoices', () {
    late FakeChatListClient client;

    setUp(() async {
      client = await setUpFakeChatList('send choices');
    });
    tearDown(() => tearDownFakeChatList(client));

    test('keeps a choice until they write, then drops it', () async {
      final key = SendChoices.conversationKey(contactId: 'c_1', roomId: '!x');
      expect(key, 'contact:c_1');
      final lunch = _inbound('!im:x', r'$lunch', _t0);
      await SendChoices.recordNetwork(key, '!gm:x', lunch);
      expect((await SendChoices.network(key, lunch))?.value, '!gm:x');
      expect(
        await SendChoices.network(
          key,
          _inbound('!im:x', r'$sure', _t0.add(const Duration(hours: 6))),
        ),
        isNull,
      );
      // Dropped from the store, so the older message does not bring it back.
      expect(await SendChoices.network(key, lunch), isNull);
      expect(AppSettings.sendWarningChoices.value, '{}');
    });

    test('keeps addresses per room, apart from networks', () async {
      await SendChoices.recordAddress('!sal:x', _email, null);
      expect((await SendChoices.address('!sal:x', null))?.value, _email);
      expect(await SendChoices.network('room:!sal:x', null), isNull);
    });
  });
}
