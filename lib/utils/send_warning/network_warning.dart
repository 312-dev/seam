// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:matrix/matrix.dart';

import 'inbound.dart';
import 'send_choices.dart';

/// One network of a one-to-one conversation, as the network warning names
/// and draws it.
class SendNetwork {
  /// The conversation's chat on this network, or for a network it has no
  /// chat on yet, `bridge:<name>` (as New chat's networks are keyed).
  final String id;

  /// The chat on this network; null when there is none yet.
  final Room? room;
  final String name;

  /// The network's logo, the avatar of its bridge space.
  final Uri? avatar;

  const SendNetwork({
    required this.id,
    required this.room,
    required this.name,
    required this.avatar,
  });
}

/// The network warning's question: the other person last wrote on [theirs],
/// and the message would go out on [ours].
class NetworkWarning {
  final SendNetwork theirs;
  final SendNetwork ours;

  const NetworkWarning({required this.theirs, required this.ours});
}

/// Whether a new message going out on [target], one of [networks], should
/// first ask: the other person's newest message ([inbound]) came in on
/// another of [networks], and the user did not choose [target] on purpose
/// since then ([choice], see [OnPurposeChoice.holdsFor]). Null when it
/// should not: they never wrote, they wrote on [target], or their network
/// is not one the message could go out on instead.
NetworkWarning? networkWarningFor({
  required List<SendNetwork> networks,
  required String target,
  required InboundMessage? inbound,
  required OnPurposeChoice? choice,
}) {
  if (inbound == null) return null;
  final ours = networks.where((network) => network.id == target).firstOrNull;
  // A network with a chat is keyed by that chat's room.
  final theirs = networks
      .where((network) => network.id == inbound.roomId)
      .firstOrNull;
  if (ours == null || theirs == null || theirs.id == ours.id) return null;
  if (choice != null && choice.holdsFor(target, inbound)) return null;
  return NetworkWarning(theirs: theirs, ours: ours);
}
