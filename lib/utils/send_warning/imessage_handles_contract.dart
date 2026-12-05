// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

/// How the iMessage bridge tells Seam which of the user's addresses a chat
/// sends from, and how Seam switches it: the bridge's contract v1
/// (seam-bridges). Every name the contract defines is in this file and
/// nowhere else.
///
/// - Room state `net.graysons.imessage.handles`, state key "", sent by the
///   bridge bot in an iMessage direct chat when what it says changes, read
///   by [BridgeHandleSource.stateOf]. A direct chat has none until the
///   first change (a message from the other person or from the user's
///   other devices) or the first message sent from Matrix; groups never
///   have one.
/// - `GET {homeserver}/_matrix/client/unstable/net.graysons.bridge/
///   imessage/v3/send_handle/{roomId}`, the bridge's provisioning
///   `/_matrix/provision/v3/send_handle/{roomId}` through the same proxy
///   and user access token as the rest of [BridgeProvisioning], answers
///   with the same content ([BridgeHandleSource.fetch]).
/// - `PUT` on that path with `{"send_from": "tel:+1..."}`, or
///   `{"send_from": null}` to clear a choice, switches it and answers with
///   the new content ([BridgeHandleSource.setSendFrom]).
library;

import 'package:fluffychat/utils/bridge_provisioning.dart';
import 'package:fluffychat/utils/matrix_features.dart';
import 'package:fluffychat/utils/merged_contacts/network_colors.dart';
import 'package:fluffychat/utils/room_kind.dart';
import 'package:matrix/matrix.dart';

import 'handles.dart';

/// The state event's type and state key.
const handlesStateType = 'net.graysons.imessage.handles';
const handlesStateKey = '';

// The content's fields, in the state event and in the endpoint's answers.
const _sendFrom = 'send_from';
const _reason = 'reason';
const _chosenBy = 'chosen_by';
const _addressed = 'addressed';
const _theirAddress = 'their_address';
const _available = 'available';
const _changeable = 'changeable';
const _service = 'service';

// The values of `reason`, `chosen_by` and `service`.
const _reasons = {
  'addressed': SendFromReason.addressed,
  'chosen': SendFromReason.chosen,
  'default': SendFromReason.byDefault,
  'sms': SendFromReason.sms,
};
const _choosers = {
  'client': HandleChooser.client,
  'apple_device': HandleChooser.appleDevice,
};
const _smsService = 'SMS';

/// The bridge's name on the proxy and the endpoint's path under its
/// provisioning API.
const _bridgeName = 'imessage';
const _api = ['v3'];
const _sendHandle = 'send_handle';

/// The bridge's ID for its ghosts, `@imessage_...`, which names the
/// network of a direct chat (see [NetworkColors.bridgeIdOf]).
const _bridgeId = 'imessage';

/// Whether [room] is an iMessage direct chat, the only kind that has an
/// address to send from that can be shown and switched. A group always
/// sends from the account's own address, so Seam shows none.
bool isIMessageDirectChat(Room room) =>
    room.isOneToOne && NetworkColors.bridgeIdOf(room) == _bridgeId;

/// Reads the content of a handles state event, or of the endpoint's answer.
HandleState handleStateFromContent(Map<String, Object?> content) {
  String? string(String key) {
    final value = content[key];
    return value is String && value.isNotEmpty ? value : null;
  }

  final available = content[_available];
  final reason = _reasons[content[_reason]] ?? SendFromReason.unknown;
  return HandleState(
    sendFrom: string(_sendFrom),
    reason: reason,
    chosenBy: _choosers[content[_chosenBy]] ?? HandleChooser.unknown,
    addressed: string(_addressed),
    theirAddress: string(_theirAddress),
    available: available is List
        ? available.whereType<String>().toList()
        : const [],
    changeable: content[_changeable] == true,
    sms: content[_service] == _smsService || reason == SendFromReason.sms,
  );
}

/// The handles of iMessage chats, read from their bridge's state and
/// endpoint and switched through it.
class BridgeHandleSource implements HandleSource {
  /// Null while the client is not logged in, which reads state but cannot
  /// ask the bridge.
  final BridgeProvisioning? api;

  BridgeHandleSource(this.api);

  /// The state the endpoint answered with, by room, with the state event the
  /// room had when it was asked. Until the event changes, that answer is
  /// the newer one.
  final _answers = <String, (StrippedStateEvent?, HandleState)>{};

  static final Expando<BridgeHandleSource> _sources = Expando();

  /// The source for [client], made again when its login changes.
  static BridgeHandleSource forClient(Client client) {
    final homeserver = client.homeserver;
    final accessToken = client.accessToken;
    final userId = client.userID;
    final known = _sources[client];
    if (known != null &&
        known.api?.accessToken == accessToken &&
        known.api?.homeserver == homeserver) {
      return known;
    }
    return _sources[client] = BridgeHandleSource(
      homeserver == null || accessToken == null || userId == null
          ? null
          : BridgeProvisioning(
              httpClient: client.httpClient,
              homeserver: homeserver,
              accessToken: accessToken,
              userId: userId,
            ),
    );
  }

  /// [room]'s handles state, when its bridge bot sent it. An event from
  /// anyone else, or a room whose bridge bot is not known, is ignored.
  /// After the endpoint answered, its answer stands until the event
  /// changes.
  @override
  HandleState? stateOf(Room room) {
    final event = room.getState(handlesStateType, handlesStateKey);
    final answered = _answers[room.id];
    if (answered != null && identical(answered.$1, event)) return answered.$2;
    if (event == null) return null;
    final bot =
        RoomBridge.fromState(room)?.bot ??
        MatrixFeatures.startedFor(room.client)?.bridgeOf(room)?.bot;
    if (bot == null || event.senderId != bot) return null;
    return handleStateFromContent(event.content);
  }

  Future<HandleState> _ask(Room room, String method, {Object? body}) async {
    final api = this.api;
    if (api == null) throw const SendFromException(SendFromFailure.other);
    final before = room.getState(handlesStateType, handlesStateKey);
    final Map<String, Object?> json;
    try {
      json = await api.request(
        _bridgeName,
        method,
        api: _api,
        path: [_sendHandle, room.id],
        body: body,
      );
    } on BridgeProvisioningException catch (e) {
      throw SendFromException(switch (e.statusCode) {
        400 => SendFromFailure.refused,
        404 => SendFromFailure.unknownChat,
        409 => SendFromFailure.notChangeable,
        503 => SendFromFailure.notConnected,
        _ => SendFromFailure.other,
      }, e.error ?? e.errcode);
    }
    final state = handleStateFromContent(json);
    _answers[room.id] = (before, state);
    return state;
  }

  @override
  Future<HandleState> fetch(Room room) => _ask(room, 'GET');

  /// Asks the bridge to send from [address] in [room] (null: from the one
  /// the other person writes to) and returns the state it answers with.
  /// The bridge stores the choice before it answers and reads it for each
  /// message as it arrives, so a message sent after the answer goes out
  /// from the new address whether or not the changed state event has
  /// synced yet; [stateOf] gives the answer until it has. A chat that
  /// cannot change its address (409) is asked again, so that [stateOf]
  /// says so.
  @override
  Future<HandleState> setSendFrom(Room room, String? address) async {
    final HandleState state;
    try {
      state = await _ask(room, 'PUT', body: {_sendFrom: address});
    } on SendFromException catch (e) {
      if (e.failure == SendFromFailure.notChangeable) {
        try {
          await fetch(room);
        } on SendFromException catch (_) {}
      }
      rethrow;
    }
    final now = state.sendFrom;
    if (address != null && (now == null || !sameHandle(now, address))) {
      throw SendFromException(SendFromFailure.notApplied, now);
    }
    return state;
  }
}
