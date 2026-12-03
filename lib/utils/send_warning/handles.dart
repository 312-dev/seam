// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/utils/merged_contacts/phone_number.dart';
import 'package:matrix/matrix.dart';

import 'inbound.dart';
import 'send_choices.dart';

/// Where the address the next message is sent from came from.
enum SendHandleSource {
  /// The address the other person last wrote to.
  addressed,

  /// An address someone chose (see [HandleChooser]).
  chosen,

  /// The account's default address.
  byDefault,

  /// Not said, or a value this build does not know.
  unknown,
}

/// Who chose the address the next message is sent from.
enum HandleChooser {
  /// A client such as Seam, or a bridge command.
  client,

  /// The user's own phone or computer, seen from a message sent there.
  appleDevice,

  /// Nobody, or a value this build does not know.
  unknown,
}

/// What an iMessage chat says about the user's addresses (handles: a
/// `tel:` phone number or a `mailto:` email address), as its bridge
/// publishes it. An address it has not seen is null.
class HandleState {
  /// The user's address the other person last wrote to.
  final String? addressedHandle;

  /// The other person's address they last wrote from.
  final String? theirHandle;

  /// The user's address the next message goes out from.
  final String? sendHandle;
  final SendHandleSource source;
  final HandleChooser chosenBy;

  /// The user's addresses the chat can send from.
  final List<String> availableHandles;

  /// Whether the chat is an SMS chat, which sends from phone numbers only.
  final bool sms;

  const HandleState({
    this.addressedHandle,
    this.theirHandle,
    this.sendHandle,
    this.source = SendHandleSource.unknown,
    this.chosenBy = HandleChooser.unknown,
    this.availableHandles = const [],
    this.sms = false,
  });

  @override
  String toString() =>
      'HandleState(addressed: $addressedHandle, send: $sendHandle, '
      'source: ${source.name}, chosenBy: ${chosenBy.name})';
}

/// Why the bridge did not switch the address a chat sends from.
enum HandleSwitchFailure {
  /// The address is not one the account can send from, or an email in an
  /// SMS chat.
  refused,

  /// The bridge does not know the chat.
  unknownChat,

  /// The bridge answered, but the chat still sends from another address.
  notApplied,

  /// Anything else: no answer, or another error.
  other,
}

class HandleSwitchException implements Exception {
  final HandleSwitchFailure failure;

  /// The bridge's own message, when it gave one.
  final String? reason;

  const HandleSwitchException(this.failure, [this.reason]);

  @override
  String toString() => 'HandleSwitchException(${failure.name}, $reason)';
}

/// Where the address warning learns a chat's addresses and switches the one
/// it sends from. The bridge's state and endpoint are read in
/// `imessage_handles_contract.dart`; tests use a fake.
abstract class HandleSource {
  /// What [room]'s bridge says about its addresses; null when it says
  /// nothing, which never warns.
  HandleState? stateOf(Room room);

  /// Makes [room] send from [handle] (null: the account's default) and
  /// returns the chat's state after the change. Throws a
  /// [HandleSwitchException] when the bridge does not switch.
  Future<HandleState> setSendHandle(Room room, String? handle);
}

/// The kind of address a handle is.
enum HandleKind { phone, email }

/// The kind of [handle], or null for neither a `tel:` nor a `mailto:` URI.
HandleKind? handleKindOf(String handle) {
  final lower = handle.toLowerCase();
  if (lower.startsWith('tel:')) return HandleKind.phone;
  if (lower.startsWith('mailto:')) return HandleKind.email;
  return null;
}

/// [handle] in the form compared: an email address lower-cased, a phone
/// number as E.164 when it reads as one.
String _comparable(String handle) => switch (handleKindOf(handle)) {
  HandleKind.email => handle.toLowerCase(),
  HandleKind.phone => normalizePhone(handle.substring(4)) ?? handle,
  null => handle,
};

/// Whether [a] and [b] are the same address.
bool sameHandle(String a, String b) => _comparable(a) == _comparable(b);

/// [handle] as the address warning shows it: an email address as written,
/// a phone number as the app shows numbers elsewhere ([formatPhoneForDisplay]
/// for [region], "(404) 555-0112" at home), its spaces no-break ones so a
/// line never breaks inside it.
String displayHandle(String handle, {String? region}) {
  switch (handleKindOf(handle)) {
    case HandleKind.email:
      return handle.substring('mailto:'.length);
    case HandleKind.phone:
      final number = handle.substring('tel:'.length);
      final e164 = normalizePhone(number);
      return e164 == null
          ? number
          : formatPhoneForDisplay(
              e164,
              region: region,
            ).replaceAll(' ', '\u00A0');
    case null:
      return handle;
  }
}

/// The address warning's question: the other person wrote to [addressed],
/// and the message would go out from [send].
class AddressWarning {
  final String addressed;
  final String send;

  const AddressWarning({required this.addressed, required this.send});
}

/// Whether a message about to go out with [state] should first ask: the
/// chat would send from another address than the one the other person last
/// wrote to, and that address was not chosen on purpose. The bridge says
/// so when a client chose it ([HandleChooser.client]); [choice] is Seam's
/// own note of the address it chose here, in case the bridge does not, and
/// stands until the other person writes ([inbound], their newest message in
/// the chat). Unknown addresses never warn.
AddressWarning? addressWarningFor(
  HandleState? state, {
  OnPurposeChoice? choice,
  InboundMessage? inbound,
}) {
  final addressed = state?.addressedHandle;
  final send = state?.sendHandle;
  if (state == null || addressed == null || send == null) return null;
  if (sameHandle(addressed, send)) return null;
  if (state.chosenBy == HandleChooser.client) return null;
  if (choice != null &&
      sameHandle(choice.value, send) &&
      !choice.clearedBy(inbound)) {
    return null;
  }
  return AddressWarning(addressed: addressed, send: send);
}
