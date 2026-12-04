// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

/// DRAFT CONTRACT. How the iMessage bridge tells Seam which of the user's
/// addresses a chat uses, and how Seam switches it. This follows a draft
/// of the bridge's contract (seam-bridges, 2026-12-03) that is not yet
/// approved, so every name the contract defines is in this file and nowhere
/// else: a rename on the bridge's side is a change of one line here.
///
/// - Room state `net.graysons.imessage.handles`, state key "", sent by the
///   bridge bot when it changes, read by [BridgeHandleSource.stateOf].
/// - `PUT {homeserver}/_matrix/client/unstable/net.graysons.bridge/imessage/
///   net.graysons.imessage/v1/send_handle?room_id=...` with
///   `{"handle": "tel:+1..."}` (or null for the default), on the same proxy
///   and token as the provisioning API, by [BridgeHandleSource.setSendHandle].
library;

import 'package:fluffychat/utils/bridge_provisioning.dart';
import 'package:fluffychat/utils/matrix_features.dart';
import 'package:matrix/matrix.dart';

import 'handles.dart';

/// The state event's type and state key.
const handlesStateType = 'net.graysons.imessage.handles';
const handlesStateKey = '';

// The state event's fields.
const _addressedHandle = 'addressed_handle';
const _theirHandle = 'their_handle';
const _sendHandle = 'send_handle';
const _sendHandleSource = 'send_handle_source';
const _chosenBy = 'chosen_by';
const _availableHandles = 'available_handles';
const _sms = 'sms';

// The values of `send_handle_source` and `chosen_by`.
const _sources = {
  'addressed': SendHandleSource.addressed,
  'chosen': SendHandleSource.chosen,
  'default': SendHandleSource.byDefault,
};
const _choosers = {
  'client': HandleChooser.client,
  'apple_device': HandleChooser.appleDevice,
};

/// The bridge's name on the proxy, its API and the endpoint's path, query
/// parameter and body field.
const _bridgeName = 'imessage';
const _api = ['net.graysons.imessage', 'v1'];
const _sendHandlePath = ['send_handle'];
const _roomIdParameter = 'room_id';
const _handleField = 'handle';

/// Reads the content of a handles state event, or of the endpoint's answer.
HandleState handleStateFromContent(Map<String, Object?> content) {
  String? string(String key) {
    final value = content[key];
    return value is String && value.isNotEmpty ? value : null;
  }

  final available = content[_availableHandles];
  return HandleState(
    addressedHandle: string(_addressedHandle),
    theirHandle: string(_theirHandle),
    sendHandle: string(_sendHandle),
    source: _sources[content[_sendHandleSource]] ?? SendHandleSource.unknown,
    chosenBy: _choosers[content[_chosenBy]] ?? HandleChooser.unknown,
    availableHandles: available is List
        ? available.whereType<String>().toList()
        : const [],
    sms: content[_sms] == true,
  );
}

/// The handles of iMessage chats, read from their bridge's state and
/// switched through its endpoint.
class BridgeHandleSource implements HandleSource {
  /// Null while the client is not logged in, which reads state but cannot
  /// switch.
  final BridgeProvisioning? api;

  BridgeHandleSource(this.api);

  /// The state the endpoint answered with, by room, with the state event the
  /// room had when it was asked. Until the changed event syncs, that answer
  /// is the newer one.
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
  /// After a switch, the endpoint's answer stands until the event changes.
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

  /// Asks the bridge to send from [handle] in [room] and returns the
  /// state it answers with. The bridge stores the choice before it
  /// answers, and reads it for each message as it arrives, so a message
  /// sent after the answer goes out from [handle] whether or not the
  /// changed state event has synced yet; [stateOf] gives the answer until
  /// it has.
  @override
  Future<HandleState> setSendHandle(Room room, String? handle) async {
    final api = this.api;
    if (api == null) {
      throw const HandleSwitchException(HandleSwitchFailure.other);
    }
    final before = room.getState(handlesStateType, handlesStateKey);
    final Map<String, Object?> json;
    try {
      json = await api.request(
        _bridgeName,
        'PUT',
        api: _api,
        path: _sendHandlePath,
        query: {_roomIdParameter: room.id},
        body: {_handleField: handle},
      );
    } on BridgeProvisioningException catch (e) {
      throw HandleSwitchException(switch (e.statusCode) {
        400 => HandleSwitchFailure.refused,
        404 => HandleSwitchFailure.unknownChat,
        _ => HandleSwitchFailure.other,
      }, e.error ?? e.errcode);
    }
    final state = handleStateFromContent(json);
    final now = state.sendHandle;
    if (handle != null && (now == null || !sameHandle(now, handle))) {
      throw HandleSwitchException(HandleSwitchFailure.notApplied, now);
    }
    _answers[room.id] = (before, state);
    return state;
  }
}
