// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';

import 'package:fluffychat/config/setting_keys.dart';
import 'package:matrix/matrix.dart';

import 'inbound.dart';

/// A network or send address the user chose in Seam for a conversation:
/// picked in the chat's network switcher or New chat's network pill, sent
/// with the warning's button that sends as is ("Send with Google Messages",
/// "Use gray@example.com"), or switched to with the address warning's
/// filled button. It keeps the send warnings quiet about [value] until the
/// other person next writes ([clearedBy]).
class OnPurposeChoice {
  /// The network (a `SendNetwork.id`) or the send address (a `tel:` or
  /// `mailto:` handle) chosen.
  final String value;

  /// When the choice was made, by this device's clock.
  final DateTime chosenAt;

  /// The other person's newest message known when the choice was made, or
  /// null when none was known.
  final String? afterEventId;
  final DateTime? afterSentAt;

  const OnPurposeChoice({
    required this.value,
    required this.chosenAt,
    this.afterEventId,
    this.afterSentAt,
  });

  /// A choice of [value] made now, after [inbound].
  factory OnPurposeChoice.now(String value, InboundMessage? inbound) =>
      OnPurposeChoice(
        value: value,
        chosenAt: DateTime.now(),
        afterEventId: inbound?.eventId,
        afterSentAt: inbound?.sentAt,
      );

  /// Whether [inbound], the other person's newest message now, came after
  /// the choice: a message other than the one known then and newer than it,
  /// or, when none was known, sent after the choice was made. Comparing with
  /// the message known at the time rather than with the clock keeps a
  /// message that took a while to arrive from passing as older.
  bool clearedBy(InboundMessage? inbound) {
    if (inbound == null || inbound.eventId == afterEventId) return false;
    return inbound.sentAt.isAfter(afterSentAt ?? chosenAt);
  }

  /// Whether this choice still stands for [value]: it chose [value], and the
  /// other person has not written since ([clearedBy]).
  bool holdsFor(String value, InboundMessage? inbound) =>
      this.value == value && !clearedBy(inbound);

  Map<String, Object?> toJson() => {
    'value': value,
    'at': chosenAt.millisecondsSinceEpoch,
    'after': ?afterEventId,
    'after_ts': ?afterSentAt?.millisecondsSinceEpoch,
  };

  static OnPurposeChoice? fromJson(Object? json) {
    if (json is! Map) return null;
    final value = json['value'];
    final at = json['at'];
    if (value is! String || at is! int) return null;
    final after = json['after'];
    final afterTs = json['after_ts'];
    return OnPurposeChoice(
      value: value,
      chosenAt: DateTime.fromMillisecondsSinceEpoch(at),
      afterEventId: after is String ? after : null,
      afterSentAt: afterTs is int
          ? DateTime.fromMillisecondsSinceEpoch(afterTs)
          : null,
    );
  }
}

/// The choices the send warnings respect, kept on this device in
/// [AppSettings.sendWarningChoices] as one JSON object. Network choices are
/// per conversation ([conversationKey]); address choices are per room, as
/// the bridge keeps the address per chat. A choice the other person has
/// written since is dropped when next read.
abstract final class SendChoices {
  /// The key of a conversation: its merged contact, or its room when it is
  /// not merged.
  static String conversationKey({String? contactId, required String roomId}) =>
      contactId == null ? 'room:$roomId' : 'contact:$contactId';

  static String _networkKey(String conversation) => 'network:$conversation';
  static String _addressKey(String roomId) => 'address:$roomId';

  static Map<String, Object?> _read() {
    try {
      final json = jsonDecode(AppSettings.sendWarningChoices.value);
      return json is Map<String, Object?> ? json : {};
    } catch (e, s) {
      Logs().w('Unable to read the send warning choices', e, s);
      return {};
    }
  }

  static Future<void> _write(Map<String, Object?> choices) =>
      AppSettings.sendWarningChoices.setItem(jsonEncode(choices));

  static Future<OnPurposeChoice?> _get(
    String key,
    InboundMessage? inbound,
  ) async {
    final choices = _read();
    final choice = OnPurposeChoice.fromJson(choices[key]);
    if (choice == null) return null;
    if (!choice.clearedBy(inbound)) return choice;
    choices.remove(key);
    await _write(choices);
    return null;
  }

  static Future<void> _set(String key, OnPurposeChoice choice) async {
    final choices = _read();
    choices[key] = choice.toJson();
    await _write(choices);
  }

  /// The network chosen on purpose for [conversation], unless the other
  /// person has written since ([inbound] is their newest message).
  static Future<OnPurposeChoice?> network(
    String conversation,
    InboundMessage? inbound,
  ) => _get(_networkKey(conversation), inbound);

  /// Notes that the user chose [network] for [conversation] after
  /// [inbound], the other person's newest message known now.
  static Future<void> recordNetwork(
    String conversation,
    String network,
    InboundMessage? inbound,
  ) => _set(_networkKey(conversation), OnPurposeChoice.now(network, inbound));

  /// The send address chosen in Seam for [roomId], unless the other person
  /// has written there since.
  static Future<OnPurposeChoice?> address(
    String roomId,
    InboundMessage? inbound,
  ) => _get(_addressKey(roomId), inbound);

  /// Notes that the user chose to send from [handle] in [roomId] after
  /// [inbound].
  static Future<void> recordAddress(
    String roomId,
    String handle,
    InboundMessage? inbound,
  ) => _set(_addressKey(roomId), OnPurposeChoice.now(handle, inbound));
}
