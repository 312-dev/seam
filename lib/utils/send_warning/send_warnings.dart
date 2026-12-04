// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/utils/room_kind.dart';
import 'package:fluffychat/widgets/future_loading_dialog.dart';
import 'package:fluffychat/widgets/send_warning_dialog.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import 'handles.dart';
import 'imessage_handles_contract.dart';
import 'inbound.dart';
import 'network_warning.dart';
import 'send_choices.dart';

/// A one-to-one conversation with networks to choose from, as the network
/// warning sees it: a merged contact, or a person New chat reaches on
/// several networks.
class NetworkSubject {
  /// The key its choices are kept under ([SendChoices.conversationKey]).
  final String conversation;

  /// The other person's name.
  final String name;

  /// The networks a message to them can go out on.
  final List<SendNetwork> networks;

  const NetworkSubject({
    required this.conversation,
    required this.name,
    required this.networks,
  });

  /// The conversation's chats, one per network that has one.
  Iterable<Room> get rooms => networks.map((network) => network.room).nonNulls;
}

/// Why a request about the address a chat sends from failed, as a reason
/// the snackbars put after a colon and the "From" line gives as its
/// tooltip.
String sendFromFailureReason(L10n l10n, SendFromException e) =>
    switch (e.failure) {
      SendFromFailure.refused => l10n.sendFromAddressRefused,
      SendFromFailure.unknownChat => l10n.sendFromAddressUnknownChat,
      SendFromFailure.notChangeable => l10n.sendFromAddressNotChangeable,
      SendFromFailure.notConnected => l10n.sendFromAddressNotConnected,
      SendFromFailure.notApplied => l10n.sendFromAddressNotApplied,
      SendFromFailure.other => e.reason ?? l10n.sendFromAddressNoAnswer,
    };

/// How many times [confirmSendTarget] has run in this isolate. Tests read
/// it to show that a send without a screen (a notification or car reply)
/// never asks.
@visibleForTesting
int confirmSendTargetRuns = 0;

/// Asks the send warnings before a message goes out on [target], when "Ask
/// before switching" is on, and returns the network to send on: [target],
/// or the other person's when the user switched to it. Null when the user
/// cancelled or dismissed a warning or the address could not be switched;
/// nothing may be sent then, and the composer keeps the message.
///
/// 1. The network warning, for a new message in a one-to-one conversation
///    with several networks ([subject]; null for a group, a single chat or
///    an answer to a message): the other person last wrote on another
///    network, and the user did not choose [target] since (see
///    [networkWarningFor]). "Send with iMessage" (theirs) calls
///    [switchNetwork], which also keeps it for the next message; "Send
///    with Google Messages" (ours) notes [target] as chosen on purpose.
/// 2. The address warning, for the one-to-one chat the message then goes
///    to ([roomOf], null for a network with no chat yet): the bridge would
///    send from another address of the user's than the one the other
///    person wrote to (see [addressWarningFor]). "Use" with the address they
///    wrote to asks the bridge to clear the chosen address ("Automatic"),
///    so the chat sends from the address they write to from then on, and
///    sends once the bridge answers with that address; "Use" with the
///    other notes it as chosen.
///
/// Cancel sends nothing. Either warning's "Don't ask again" turns the
/// setting off, and the
/// address is then not asked about. [loaded] are timeline events in
/// memory, which save reading stored ones; [handles] stands in for the
/// bridge in tests.
///
/// Only the screens that send what the user just wrote ask: the chat's
/// composer and New chat. Replies from a notification (Android, including
/// Android Auto and Google Assistant, iOS, macOS, a Windows toast) and from
/// the car app, retries of failed messages and scheduled messages go out
/// without asking, as there is no screen to ask on.
Future<String?> confirmSendTarget(
  BuildContext context, {
  required String target,
  required String name,
  required Room? Function(String network) roomOf,
  required void Function(String network) switchNetwork,
  NetworkSubject? subject,
  Iterable<Event> loaded = const [],
  HandleSource? handles,
}) async {
  confirmSendTargetRuns++;
  if (!AppSettings.warnBeforeSendingElsewhere.value) return target;
  var sendOn = target;
  if (subject != null) {
    final inbound = await lastInboundMessage(subject.rooms, loaded: loaded);
    final warning = networkWarningFor(
      networks: subject.networks,
      target: target,
      inbound: inbound,
      choice: await SendChoices.network(subject.conversation, inbound),
    );
    if (warning != null) {
      if (!context.mounted) return null;
      final answer = await showNetworkWarning(
        context,
        name: subject.name,
        warning: warning,
      );
      if (answer == null) return null;
      switch (answer.choice) {
        case SendWarningChoice.sendAsIs:
          await SendChoices.recordNetwork(
            subject.conversation,
            target,
            inbound,
          );
        case SendWarningChoice.switchTarget:
          sendOn = warning.theirs.id;
          switchNetwork(sendOn);
      }
      if (answer.dontAskAgain) {
        await AppSettings.warnBeforeSendingElsewhere.setItem(false);
        return sendOn;
      }
    }
  }

  final room = roomOf(sendOn);
  if (room == null || !room.isOneToOne) return sendOn;
  final source = handles ?? BridgeHandleSource.forClient(room.client);
  final state = source.stateOf(room);
  if (state == null) return sendOn;
  final inbound = await lastInboundMessage([room], loaded: loaded);
  final warning = addressWarningFor(
    state,
    choice: await SendChoices.address(room.id, inbound),
    inbound: inbound,
  );
  if (warning == null) return sendOn;
  if (!context.mounted) return null;
  final answer = await showAddressWarning(
    context,
    name: name,
    warning: warning,
  );
  if (answer == null) return null;
  if (answer.dontAskAgain) {
    await AppSettings.warnBeforeSendingElsewhere.setItem(false);
  }
  switch (answer.choice) {
    case SendWarningChoice.sendAsIs:
      await SendChoices.recordAddress(room.id, warning.send, inbound);
      return sendOn;
    case SendWarningChoice.switchTarget:
      if (!context.mounted) return null;
      final switched = await showFutureLoadingDialog<SendFromException?>(
        context: context,
        future: () async {
          try {
            // Automatic: the address they write to, now and from then on.
            final now = await source.setSendFrom(room, null);
            final send = now.sendFrom;
            if (send == null || !sameHandle(send, warning.addressed)) {
              return SendFromException(SendFromFailure.notApplied, send);
            }
            return null;
          } on SendFromException catch (e) {
            return e;
          }
        },
      );
      final failure = switched.asValue == null
          ? const SendFromException(SendFromFailure.other)
          : switched.asValue!.value;
      if (failure != null) {
        Logs().w(
          'The bridge did not switch ${room.id} to its address: $failure',
        );
        if (context.mounted) {
          final l10n = L10n.of(context);
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                l10n.sendFromAddressFailed(
                  displayHandle(warning.addressed),
                  sendFromFailureReason(l10n, failure),
                ),
              ),
            ),
          );
        }
        return null;
      }
      await SendChoices.recordAddress(room.id, warning.addressed, inbound);
      return sendOn;
  }
}
