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
  Future<HandleState> setSendHandle(Room room, String? handle) async {
    switches.add((room.id, handle));
    final now = HandleState(
      addressedHandle: states[room.id]?.addressedHandle,
      sendHandle: handle,
      source: SendHandleSource.chosen,
      chosenBy: HandleChooser.client,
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
        addressedHandle: _phone,
        sendHandle: _email,
        source: SendHandleSource.byDefault,
      );
      final warning = decide();
      expect(warning?.addressed, _phone);
      expect(warning?.send, _email);
    });

    test('not when it comes from the address they wrote to', () {
      source.states[sal.id] = const HandleState(
        addressedHandle: _phone,
        sendHandle: 'tel:+1 404 555 0112',
        source: SendHandleSource.addressed,
      );
      expect(decide(), isNull);
    });

    test('an unknown address never warns', () {
      expect(decide(), isNull);
      source.states[sal.id] = const HandleState(sendHandle: _email);
      expect(decide(), isNull);
      source.states[sal.id] = const HandleState(addressedHandle: _phone);
      expect(decide(), isNull);
    });

    test('an address a client chose is on purpose; one an Apple device '
        'chose is not', () {
      source.states[sal.id] = const HandleState(
        addressedHandle: _phone,
        sendHandle: _email,
        source: SendHandleSource.chosen,
        chosenBy: HandleChooser.client,
      );
      expect(decide(), isNull);
      source.states[sal.id] = const HandleState(
        addressedHandle: _phone,
        sendHandle: _email,
        source: SendHandleSource.chosen,
        chosenBy: HandleChooser.appleDevice,
      );
      expect(decide(), isNotNull);
    });

    test('Seam\'s own note of the address holds until they write again', () {
      source.states[sal.id] = const HandleState(
        addressedHandle: _phone,
        sendHandle: _email,
        source: SendHandleSource.chosen,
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

  group('the bridge\'s handles (draft contract)', () {
    late FakeChatListClient client;
    late FakeChatListRoom sal;
    final requests = <http.Request>[];
    var answer = http.Response('{}', 200);

    BridgeHandleSource source() => BridgeHandleSource(
      BridgeProvisioning(
        httpClient: MockClient((request) async {
          requests.add(request);
          return answer;
        }),
        homeserver: Uri.parse('https://x.example'),
        accessToken: 'token',
        userId: '@me:x',
      ),
    );

    void setHandles(Map<String, Object?> content, {String? sender}) =>
        sal.setState(
          StrippedStateEvent(
            type: handlesStateType,
            content: content,
            senderId: sender ?? '@imessagebot:x',
            stateKey: handlesStateKey,
          ),
        );

    setUp(() async {
      client = await setUpFakeChatList('handles contract');
      sal = addFakeChat(client, '!sal:x', 'Sal', partner: '@imessage_sal:x');
      addFakeBridge(sal);
      requests.clear();
    });
    tearDown(() => tearDownFakeChatList(client));

    test('reads the state the bridge bot sent', () {
      expect(source().stateOf(sal), isNull);
      setHandles({
        'addressed_handle': _phone,
        'their_handle': 'mailto:sal@example.com',
        'send_handle': _email,
        'send_handle_source': 'chosen',
        'chosen_by': 'apple_device',
        'available_handles': [_phone, _email],
        'sms': false,
      });
      final state = source().stateOf(sal)!;
      expect(state.addressedHandle, _phone);
      expect(state.theirHandle, 'mailto:sal@example.com');
      expect(state.sendHandle, _email);
      expect(state.source, SendHandleSource.chosen);
      expect(state.chosenBy, HandleChooser.appleDevice);
      expect(state.availableHandles, [_phone, _email]);
      expect(state.sms, isFalse);
    });

    test('names it does not know read as unknown, nulls as unseen', () {
      setHandles({
        'addressed_handle': null,
        'send_handle': _email,
        'send_handle_source': 'guessed',
        'chosen_by': null,
      });
      final state = source().stateOf(sal)!;
      expect(state.addressedHandle, isNull);
      expect(state.source, SendHandleSource.unknown);
      expect(state.chosenBy, HandleChooser.unknown);
      expect(addressWarningFor(state), isNull);
    });

    test('ignores the state when anyone but the bridge bot sent it', () {
      setHandles({
        'addressed_handle': _phone,
        'send_handle': _email,
      }, sender: '@imessage_sal:x');
      expect(source().stateOf(sal), isNull);
    });

    test('switching PUTs the handle with the user\'s token and room', () async {
      answer = http.Response(
        jsonEncode({
          'addressed_handle': _phone,
          'send_handle': _phone,
          'send_handle_source': 'chosen',
          'chosen_by': 'client',
        }),
        200,
      );
      final state = await source().setSendHandle(sal, _phone);
      expect(state.sendHandle, _phone);
      expect(state.chosenBy, HandleChooser.client);
      final request = requests.single;
      expect(request.method, 'PUT');
      expect(
        request.url.path,
        '/_matrix/client/unstable/net.graysons.bridge/imessage/'
        'net.graysons.imessage/v1/send_handle',
      );
      expect(request.url.queryParameters, {
        'room_id': '!sal:x',
        'user_id': '@me:x',
      });
      expect(request.headers['Authorization'], 'Bearer token');
      expect(jsonDecode(request.body), {'handle': _phone});
    });

    Future<HandleSwitchFailure?> failureFor(http.Response response) async {
      answer = response;
      try {
        await source().setSendHandle(sal, _phone);
        return null;
      } on HandleSwitchException catch (e) {
        return e.failure;
      }
    }

    test('a 400 is a refused address, a 404 an unknown chat', () async {
      expect(
        await failureFor(
          http.Response(
            jsonEncode({'errcode': 'M_BAD_JSON', 'error': 'not registered'}),
            400,
          ),
        ),
        HandleSwitchFailure.refused,
      );
      expect(
        await failureFor(
          http.Response(jsonEncode({'errcode': 'M_NOT_FOUND'}), 404),
        ),
        HandleSwitchFailure.unknownChat,
      );
      expect(
        await failureFor(http.Response('oops', 502)),
        HandleSwitchFailure.other,
      );
    });

    test('a 200 that still sends from another address is no switch', () async {
      expect(
        await failureFor(
          http.Response(jsonEncode({'send_handle': _email}), 200),
        ),
        HandleSwitchFailure.notApplied,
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
