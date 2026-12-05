// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/chat.dart';
import 'package:fluffychat/pages/new_private_chat/compose_widgets.dart';
import 'package:fluffychat/pages/new_private_chat/new_chat_network_pill.dart';
import 'package:fluffychat/pages/new_private_chat/new_private_chat.dart';
import 'package:fluffychat/utils/bridge_provisioning.dart';
import 'package:fluffychat/utils/localized_exception_extension.dart';
import 'package:fluffychat/utils/matrix_features.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/matrix_locals.dart';
import 'package:fluffychat/utils/merged_contacts/networks.dart';
import 'package:fluffychat/utils/merged_contacts/phone_number.dart';
import 'package:fluffychat/utils/new_chat/compose.dart';
import 'package:fluffychat/utils/new_chat/new_chat_people.dart';
import 'package:fluffychat/utils/new_chat/new_chat_search.dart';
import 'package:fluffychat/utils/new_chat/new_group.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/utils/room_kind.dart';
import 'package:fluffychat/widgets/avatar.dart';
import 'package:fluffychat/widgets/group_avatar.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:fluffychat/widgets/merged_contacts/network_badges.dart';
import 'package:fluffychat/widgets/read_only_conversation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:pretty_qr_code/pretty_qr_code.dart';

import '../../widgets/qr_code_viewer.dart';

/// The compose screen: the To field on top, the conversation with those
/// people in the middle, the composer at the bottom. While a name is typed
/// into the To field, the suggestions cover the conversation. The header
/// holds the network switcher for a first person on two or more networks.
/// A new group on a network that takes a name is named from the title.
class NewPrivateChatView extends StatelessWidget {
  final NewPrivateChatController controller;

  const NewPrivateChatView(this.controller, {super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = L10n.of(context);
    final conversation = controller.conversation;
    final typing = controller.controller.text.isNotEmpty;
    final Widget body;
    if (conversation != null) {
      body = ComposeConversation(
        // A merged contact's history stays as the network changes.
        key: ValueKey(
          'compose-${conversation.contact?.id ?? conversation.room.id}',
        ),
        chat: conversation,
        delivery: controller.widget.delivery,
      );
    } else if (controller.recipients.isEmpty) {
      body = controller.sharing
          ? _RecentPeople(controller)
          : _StartList(controller);
    } else if (controller.unreachable) {
      body = ConversationEmptyHistory(
        text: controller.failedNetworks.isEmpty
            ? l10n.noNetworkCanReach
            : l10n.networkCheckFailedTitle,
      );
    } else {
      body = ConversationEmptyHistory(
        text: controller.group.isGroup
            ? l10n.composeNewGroupHint
            : l10n.composeNewChatHint,
      );
    }
    final hintText = _composerHint(context, controller);
    final checking =
        !controller.showNetworkSwitcher && controller.checkingNetworks;
    return Scaffold(
      appBar: AppBar(
        scrolledUnderElevation: 0,
        leading: const Center(child: BackButton()),
        // The title button's own padding lines its text up with a plain
        // title's.
        titleSpacing: controller.showGroupName ? 8 : null,
        title: controller.showGroupName
            ? GroupTitleButton(controller)
            : Text(controller.group.isGroup ? l10n.newGroupChat : l10n.newChat),
        backgroundColor: theme.scaffoldBackgroundColor,
        // A first person on two or more networks: the switcher picks the
        // one the conversation is on. While the networks are still asked
        // about them, a spinner holds its place.
        actions: [
          if (controller.showNetworkSwitcher)
            Padding(
              padding: const EdgeInsets.only(left: 8, right: 12),
              child: ComposeNetworkSwitcher(controller),
            )
          else if (checking)
            const Padding(
              padding: EdgeInsets.only(left: 8, right: 20),
              child: SizedBox.square(
                dimension: 18,
                child: CircularProgressIndicator.adaptive(strokeWidth: 2),
              ),
            ),
        ],
      ),
      body: Column(
        children: [
          RecipientField(controller),
          ComposeNetworkCheckFailed(controller),
          Divider(
            key: const ValueKey('compose-to-divider'),
            height: 1,
            color: theme.colorScheme.outlineVariant,
          ),
          Expanded(
            child: Stack(
              children: [
                Positioned.fill(
                  child: AnimatedSwitcher(
                    duration: FluffyThemes.animationDuration,
                    child: body,
                  ),
                ),
                if (typing)
                  Positioned.fill(
                    child: Material(
                      key: const ValueKey('compose-suggestions'),
                      color: theme.colorScheme.surface,
                      child: _Suggestions(controller),
                    ),
                  ),
              ],
            ),
          ),
          ComposeBar(controller, hintText: hintText),
        ],
      ),
    );
  }
}

/// What the composer says while empty: the network the message goes out
/// on, the one selected for the conversation, else the chat's bridge space.
String _composerHint(
  BuildContext context,
  NewPrivateChatController controller,
) {
  final l10n = L10n.of(context);
  final selected = controller.selectedNetwork;
  final sendRoom = controller.sendRoom;
  return (selected != null && selected.isNetwork ? selected.name : null) ??
      (sendRoom == null
          ? null
          : spacesByChild(
              Matrix.of(context).client,
            )[sendRoom.id]?.chatDisplayname(MatrixLocals(l10n))) ??
      l10n.writeAMessage;
}

/// New chat as the share sheet, over the app that shared. Its header and
/// To field stay; under them, while nobody is picked, the recent chats as a
/// row of avatars (or New chat's suggestions while a name is typed) over
/// New chat's composer. A recipient with a chat already shows that chat as
/// the chat page does, its history, network switcher (in the header) and
/// composer; a new person or group shows that the first message starts it,
/// over New chat's composer. What was shared is staged in the composer, and
/// what the composer holds goes along as the one shown changes.
class NewPrivateChatSheetView extends StatelessWidget {
  final NewPrivateChatController controller;

  const NewPrivateChatSheetView(this.controller, {super.key});

  /// The tallest the suggestions get under a chat, so it stays in view.
  static const double suggestionsHeight = 280;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final typing = controller.controller.text.isNotEmpty;
    final conversation = controller.conversation;
    if (conversation != null) {
      return ChatPage(
        // A merged contact's chat stays as the network changes.
        key: ValueKey(
          'share-chat-${conversation.contact?.id ?? conversation.room.id}',
        ),
        roomId: conversation.room.id,
        contactId: conversation.contact?.id,
        share: controller.sheetDraft,
        sheet: ChatInSheet(
          header: (context, networkSwitcher) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _SheetHeader(controller, networkSwitcher: networkSwitcher),
              RecipientField(controller),
              ComposeNetworkCheckFailed(controller),
              if (typing)
                SizedBox(
                  key: const ValueKey('share-sheet-suggestions'),
                  height: suggestionsHeight,
                  child: _Suggestions(controller),
                ),
            ],
          ),
          onShareSent: controller.sentFromChat,
          onLeave: controller.keepChatDraft,
        ),
      );
    }
    // Without a chat yet, what shows in its place.
    final note = controller.recipients.isEmpty
        ? null
        : controller.unreachable
        ? (controller.failedNetworks.isEmpty
              ? l10n.noNetworkCanReach
              : l10n.networkCheckFailedTitle)
        : controller.group.isGroup
        ? l10n.composeNewGroupHint
        : l10n.composeNewChatHint;
    final checking =
        !controller.showNetworkSwitcher && controller.checkingNetworks;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _SheetHeader(
            controller,
            networkSwitcher: controller.showNetworkSwitcher
                ? ComposeNetworkSwitcher(controller)
                : checking
                ? const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 12),
                    child: SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator.adaptive(strokeWidth: 2),
                    ),
                  )
                : null,
          ),
          RecipientField(controller),
          ComposeNetworkCheckFailed(controller),
          Expanded(
            child: typing
                ? KeyedSubtree(
                    key: const ValueKey('share-sheet-suggestions'),
                    child: _Suggestions(controller),
                  )
                : note != null
                ? ConversationEmptyHistory(text: note)
                : Align(
                    alignment: Alignment.topCenter,
                    child: _RecentPeopleRow(controller),
                  ),
          ),
          ComposeBar(controller, hintText: _composerHint(context, controller)),
        ],
      ),
    );
  }
}

/// The share sheet's header: its title, or a new group's name, then the
/// network switcher and the close button.
class _SheetHeader extends StatelessWidget {
  final NewPrivateChatController controller;
  final Widget? networkSwitcher;

  const _SheetHeader(this.controller, {this.networkSwitcher});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = L10n.of(context);
    final networkSwitcher = this.networkSwitcher;
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(24, 8, 8, 0),
      child: Row(
        children: [
          Expanded(
            child: controller.showGroupName
                ? Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: GroupTitleButton(controller),
                  )
                : Text(
                    controller.group.isGroup
                        ? l10n.newGroupChat
                        : l10n.shareSheetTitle,
                    style: theme.textTheme.titleLarge,
                  ),
          ),
          if (networkSwitcher != null)
            Padding(
              padding: const EdgeInsets.only(left: 8),
              child: networkSwitcher,
            ),
          IconButton(
            key: const ValueKey('share-sheet-close'),
            tooltip: l10n.close,
            icon: const Icon(Icons.close),
            onPressed: () => Navigator.of(context).maybePop(),
          ),
        ],
      ),
    );
  }
}

/// The recent chats of the share sheet while nobody is picked: each one's
/// avatar, with its network in the corner when the chat list shows those
/// ([AppSettings.chatListNetworkBadges]), and its name in up to two lines.
/// A tap puts the chat in the To field.
class _RecentPeopleRow extends StatelessWidget {
  final NewPrivateChatController controller;

  const _RecentPeopleRow(this.controller);

  @override
  Widget build(BuildContext context) {
    final people = controller.recentPeople;
    if (people.isEmpty) return const SizedBox.shrink();
    // As tall as two lines of name, so the row keeps its height whatever
    // the names.
    final label = _RecentPerson.labelStyle(context);
    final lines = MediaQuery.textScalerOf(
      context,
    ).scale(label.fontSize! * (label.height ?? 1.2) * 2);
    return SizedBox(
      key: const ValueKey('share-sheet-recent'),
      height: 8 + Avatar.defaultSize + 6 + lines.ceilToDouble() + 4,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
        children: [
          for (final person in people)
            _RecentPerson(
              person: person,
              onTap: () => controller.pickPerson(person),
            ),
        ],
      ),
    );
  }
}

class _RecentPerson extends StatelessWidget {
  final NewChatPerson<ExistingChat> person;
  final void Function() onTap;

  const _RecentPerson({required this.person, required this.onTap});

  /// The style of the name under the avatar.
  static TextStyle labelStyle(BuildContext context) =>
      Theme.of(context).textTheme.labelMedium!;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // Read on each build, as the chat list does.
    final badges = AppSettings.chatListNetworkBadges.value;
    final chat = person.chat;
    final room = chat?.room;
    final contact = chat?.contact;
    // The sheet's colour, which the badge is outlined in.
    final background = theme.colorScheme.surfaceContainerLow;
    final space = room == null
        ? null
        : spacesByChild(Matrix.of(context).client)[room.id];
    final avatar = room != null && contact == null && GroupAvatar.shows(room)
        ? GroupAvatar(room: room, name: person.name)
        : Avatar(
            mxContent: person.avatar,
            name: person.name,
            size: Avatar.defaultSize,
          );
    return Semantics(
      button: true,
      label: person.name,
      excludeSemantics: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: SizedBox(
          width: 72,
          child: Column(
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  avatar,
                  if (!badges)
                    const SizedBox.shrink()
                  else if (contact != null && contact.spansNetworks)
                    Positioned(
                      right: -4,
                      bottom: -4,
                      child: MergedBadge(
                        contact: contact,
                        size: Avatar.defaultSize * 0.42,
                        outlineColor: background,
                      ),
                    )
                  else if (space != null)
                    Positioned(
                      right: -4,
                      bottom: -4,
                      child: Avatar(
                        shapeBorder: RoundedSuperellipseBorder(
                          side: BorderSide(width: 2, color: background),
                          borderRadius: BorderRadius.circular(
                            AppConfig.spaceBorderRadius * 0.5,
                          ),
                        ),
                        borderRadius: BorderRadius.circular(
                          AppConfig.spaceBorderRadius * 0.5,
                        ),
                        mxContent: space.avatar,
                        size: Avatar.defaultSize * 0.42,
                        name: space.chatDisplayname(),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                person.name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: labelStyle(context),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// What the conversation area shows for a share before anyone is in the
/// To field: the user's recent chats, a tap putting one in it.
class _RecentPeople extends StatelessWidget {
  final NewPrivateChatController controller;

  const _RecentPeople(this.controller);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final people = controller.recentPeople;
    return ListView(
      key: const ValueKey('compose-recent'),
      padding: const EdgeInsets.symmetric(vertical: 8),
      children: [
        if (controller.offerPhoneContacts) PhoneContactsOfferTile(controller),
        if (people.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
            child: Text(
              L10n.of(context).recentConversations,
              style: theme.textTheme.labelLarge?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        for (final person in people)
          NewChatPersonTile(
            person: person,
            onTap: () => controller.pickPerson(person),
          ),
      ],
    );
  }
}

/// What the conversation area shows before anyone is in the To field: the
/// offer to read the phone's contacts, and the ways to reach someone that
/// the To field cannot (an invite link, a QR code).
class _StartList extends StatelessWidget {
  final NewPrivateChatController controller;

  const _StartList(this.controller);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final client = Matrix.of(context).client;
    final userId = client.userID!;
    final features = MatrixFeatures.forClient(client);
    final showIdentity = features.isRelevant(MatrixFeature.identity);
    return ListView(
      padding: const EdgeInsets.symmetric(vertical: 8),
      children: [
        if (showIdentity) ...[
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18.0),
            child: SelectableText.rich(
              TextSpan(
                children: [
                  TextSpan(text: L10n.of(context).yourGlobalUserIdIs),
                  TextSpan(
                    text: userId,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ],
              ),
              style: TextStyle(
                color: theme.colorScheme.onSurface,
                fontSize: 12,
              ),
            ),
          ),
          const SizedBox(height: 8),
        ],
        if (controller.offerPhoneContacts) PhoneContactsOfferTile(controller),
        if (showIdentity)
          ListTile(
            leading: CircleAvatar(
              backgroundColor: theme.colorScheme.secondaryContainer,
              foregroundColor: theme.colorScheme.onSecondaryContainer,
              child: Icon(Icons.adaptive.share_outlined),
            ),
            title: Text(L10n.of(context).shareInviteLink),
            onTap: controller.inviteAction,
          ),
        if (PlatformInfos.isMobile && showIdentity)
          ListTile(
            leading: CircleAvatar(
              backgroundColor: theme.colorScheme.primaryContainer,
              foregroundColor: theme.colorScheme.onPrimaryContainer,
              child: const Icon(Icons.qr_code_scanner_outlined),
            ),
            title: Text(L10n.of(context).scanQrCode),
            onTap: controller.openScannerAction,
          ),
        if (showIdentity)
          Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: 64.0,
                vertical: 24.0,
              ),
              child: Material(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppConfig.borderRadius),
                  side: BorderSide(width: 3, color: theme.colorScheme.primary),
                ),
                color: Colors.transparent,
                clipBehavior: Clip.hardEdge,
                child: InkWell(
                  borderRadius: BorderRadius.circular(AppConfig.borderRadius),
                  onTap: () => showQrCodeViewer(context, userId),
                  child: Padding(
                    padding: const EdgeInsets.all(16.0),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 200),
                      child: PrettyQrView.data(
                        data: 'https://matrix.to/#/$userId',
                        decoration: PrettyQrDecoration(
                          shape: PrettyQrSmoothSymbol(
                            roundFactor: 1,
                            color: theme.colorScheme.primary,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// The people the To field's text finds: chats, bridge contacts and phone
/// contacts one row each, then Matrix users from the directory. A tap puts
/// one in the To field; someone already there shows a tick, and someone
/// who cannot join the people picked so far is greyed out with the reason.
/// Once someone is picked, group chats are not listed.
class _Suggestions extends StatelessWidget {
  final NewPrivateChatController controller;

  const _Suggestions(this.controller);

  /// Space above the first row and below the last: a two-line row is 72
  /// high around a 48 avatar, 12 above and below it, so 12 more puts the
  /// first avatar as far below the To field's line as each avatar is below
  /// the one above.
  static const double listInset = 12;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final searchResponse = controller.searchResponse;
    final client = Matrix.of(context).client;
    final features = MatrixFeatures.forClient(client);
    if (searchResponse == null) {
      return const Center(child: CircularProgressIndicator.adaptive());
    }
    return FutureBuilder(
      future: searchResponse,
      builder: (context, snapshot) {
        final result = snapshot.data;
        final error = snapshot.error;
        if (error != null) {
          return Column(
            mainAxisAlignment: .center,
            children: [
              Text(
                error.toLocalizedString(context),
                textAlign: TextAlign.center,
                style: TextStyle(color: theme.colorScheme.error),
              ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: controller.searchUsers,
                icon: const Icon(Icons.refresh_outlined),
                label: Text(L10n.of(context).tryAgain),
              ),
            ],
          );
        }
        if (result == null) {
          return const Center(child: CircularProgressIndicator.adaptive());
        }
        final people = controller.suggestedPeople;
        final offer = controller.offerPhoneContacts ? 1 : 0;
        // Matrix users and people the network a second person goes on
        // cannot reach are left out, with a line that says how many and
        // shows them when tapped.
        final hidesMatrixUsers = controller.hidesMatrixUsers;
        final profiles = hidesMatrixUsers ? const <Profile>[] : result;
        final hidden = controller.showUnreachable
            ? 0
            : controller.unreachablePeople.length +
                  (hidesMatrixUsers ? result.length : 0);
        final hiddenLine = hidden == 0 ? 0 : 1;
        if (profiles.isEmpty &&
            people.isEmpty &&
            offer == 0 &&
            hiddenLine == 0) {
          return Column(
            mainAxisAlignment: .center,
            children: [
              const Icon(Icons.search_outlined, size: 86),
              Padding(
                padding: const EdgeInsets.all(16.0),
                child: Text(
                  L10n.of(
                    context,
                  ).noUsersFoundWithQuery(controller.controller.text),
                  style: TextStyle(color: theme.colorScheme.primary),
                  textAlign: TextAlign.center,
                ),
              ),
            ],
          );
        }
        return ListView.builder(
          padding: const EdgeInsets.symmetric(vertical: listInset),
          itemCount: offer + people.length + profiles.length + hiddenLine,
          itemBuilder: (context, i) {
            if (i < offer) {
              return PhoneContactsOfferTile(controller);
            }
            i -= offer;
            if (i < people.length) {
              final person = people[i];
              return NewChatPersonTile(
                person: person,
                onTap: () => controller.pickPerson(person),
                picked: controller.isRecipient(person),
                blockedReason: controller.groupBlockOf(person),
                networks: controller.rowNetworksOf(person),
                onPickNetwork: (id) => controller.pickPersonOn(person, id),
                onRetryNetwork: (bridge) =>
                    controller.retryRowNetwork(person, bridge),
              );
            }
            i -= people.length;
            if (i == profiles.length) {
              return _HiddenPeopleLine(
                count: hidden,
                network: controller.addingOn?.displayName ?? '',
                onTap: controller.revealUnreachable,
              );
            }
            final contact = profiles[i];
            final displayname =
                contact.displayName ??
                contact.userId.localpart ??
                contact.userId;
            // A Matrix user is on none of the networks a group starts on.
            final groupNetwork = controller.addingOn;
            final detail = groupNetwork == null
                ? features.userLabel(contact.userId)
                : L10n.of(context).notOnNetwork(groupNetwork.displayName);
            // One stop for a screen reader, as NewChatPersonTile is.
            return Semantics(
              container: true,
              button: true,
              enabled: groupNetwork == null,
              label: '$displayname, $detail',
              onTap: groupNetwork == null
                  ? () => controller.pickProfile(contact)
                  : null,
              excludeSemantics: true,
              child: ListTile(
                enabled: groupNetwork == null,
                leading: Avatar(
                  name: displayname,
                  mxContent: contact.avatarUrl,
                  presenceUserId: contact.userId,
                ),
                title: Text(displayname),
                subtitle: Text(detail),
                onTap: () => controller.pickProfile(contact),
              ),
            );
          },
        );
      },
    );
  }
}

/// The quiet line under New Chat's results that says how many people the
/// network a second person goes on cannot reach were left out, and shows
/// them when tapped.
class _HiddenPeopleLine extends StatelessWidget {
  final int count;
  final String network;
  final void Function() onTap;

  const _HiddenPeopleLine({
    required this.count,
    required this.network,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: TextButton(
          onPressed: onTap,
          style: TextButton.styleFrom(
            foregroundColor: theme.colorScheme.onSurfaceVariant,
          ),
          child: Text(L10n.of(context).peopleNotOnNetwork(count, network)),
        ),
      ),
    );
  }
}

/// One person in New Chat's or Add people's results: their chat, or
/// someone the user's networks or phone contacts know, with their number
/// (else their email) under the name, chat or not, and the networks that
/// reach them at the end. A group chat without a picture shows its
/// members, as in the chat list.
///
/// With [networks], the end of the row is a [NewChatNetworkPill] for a
/// person one or more networks reach, in the same place on every row so
/// the logos line up: the network a tap starts on, whose menu starts the
/// chat on another one ([onPickNetwork]), or a spinner while networks are
/// still being asked. When none reaches the person, the second line says
/// why: "Not on your networks", or "Couldn't check" with a Try again
/// button ([onRetryNetwork]). Without [networks] (a group chat, or anyone
/// once someone is in the To field) the row shows the logos of the
/// networks the person is known on ([NewChatPerson.networks]).
///
/// A person already picked shows a tick, and one who cannot join the
/// people picked so far is greyed out with [blockedReason] as the second
/// line.
class NewChatPersonTile extends StatelessWidget {
  final NewChatPerson person;
  final void Function() onTap;
  final bool picked;
  final String? blockedReason;
  final RowNetworks? networks;
  final void Function(String networkId)? onPickNetwork;
  final void Function(BridgeInfo bridge)? onRetryNetwork;

  const NewChatPersonTile({
    required this.person,
    required this.onTap,
    this.picked = false,
    this.blockedReason,
    this.networks,
    this.onPickNetwork,
    this.onRetryNetwork,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // Read only where a text needs it, so a row of a name and logos needs
    // no localizations.
    L10n l10n() => L10n.of(context);
    final phone = person.phone;
    final typedEmail = person.typed && phone == null;
    final detail = person.typed
        ? typedEmail
              ? l10n().emailAddress
              : l10n().phoneNumber
        : person.group
        ? null
        : phone != null
        ? formatPhoneForDisplay(phone)
        : person.email;
    final reason = blockedReason;
    final networks = picked || reason != null ? null : this.networks;
    final reachable = networks?.reachable ?? const <ComposeNetwork>[];
    final onPickNetwork = this.onPickNetwork;
    final checking = networks?.checking ?? false;
    final pill = onPickNetwork != null && (reachable.isNotEmpty || checking);
    final failed = checking
        ? const <NetworkMiss>[]
        : networks?.failedWithNoMatch ?? const <NetworkMiss>[];
    final onRetryNetwork = this.onRetryNetwork;
    final retry = onRetryNetwork != null && failed.isNotEmpty;
    final status = failed.isNotEmpty
        ? l10n().couldNotCheck
        : networks != null && networks.noMatch
        ? l10n().notOnYourNetworks
        : null;
    final logos = networks != null
        ? [
            for (final network in reachable)
              (icon: network.avatar, name: network.name),
          ]
        : [
            for (final network in person.networks)
              (icon: network.icon, name: network.name),
          ];
    final second = reason ?? status ?? (detail == person.name ? null : detail);
    // One stop for a screen reader: the name, then why the person cannot
    // be picked, how they are reached or why no network does, then their
    // networks. The avatar's initials and the network logos only repeat
    // these. The network pill and Try again are stops of their own.
    final label = [
      person.name,
      second,
      if (checking) l10n().checkingNetworks,
      for (final network in logos) network.name,
    ].whereType<String>().join(', ');
    final trailing = picked
        ? const Icon(Icons.check_circle)
        : pill || retry
        ? null
        : logos.isEmpty
        ? null
        : NetworkLogos.icons(icons: logos);
    final tile = Semantics(
      container: true,
      button: true,
      enabled: reason == null,
      selected: picked,
      label: label,
      onTap: reason == null ? onTap : null,
      excludeSemantics: true,
      child: ListTile(
        enabled: reason == null,
        selected: picked,
        // The pill or Try again follows the tile, at the tile's own end
        // padding.
        contentPadding: pill || retry
            ? const EdgeInsetsDirectional.only(start: 16, end: 8)
            : null,
        leading: person.typed
            ? CircleAvatar(
                backgroundColor: theme.colorScheme.secondaryContainer,
                foregroundColor: theme.colorScheme.onSecondaryContainer,
                child: Icon(
                  typedEmail
                      ? Icons.alternate_email_outlined
                      : Icons.dialpad_outlined,
                ),
              )
            : NewChatPersonAvatar(person),
        title: Text(person.name, maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: second == null
            ? null
            : Text(
                second,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: reason == null && failed.isNotEmpty
                    ? TextStyle(color: theme.colorScheme.error)
                    : null,
              ),
        trailing: trailing,
        onTap: onTap,
      ),
    );
    if (!pill && !retry) return tile;
    return Row(
      children: [
        Expanded(child: tile),
        if (pill)
          Padding(
            padding: const EdgeInsetsDirectional.only(end: 24),
            child: NewChatNetworkPill(
              key: ValueKey('network-pill-${groupMemberKey(person)}'),
              networks: networks!,
              onPick: onPickNetwork,
              onRetry: (bridge) => onRetryNetwork?.call(bridge),
            ),
          )
        else
          Padding(
            padding: const EdgeInsetsDirectional.only(end: 12),
            child: IconButton(
              key: ValueKey('network-retry-${groupMemberKey(person)}'),
              tooltip: l10n().tryAgain,
              icon: const Icon(Icons.refresh_outlined),
              onPressed: () {
                for (final miss in failed) {
                  onRetryNetwork!(miss.bridge);
                }
              },
            ),
          ),
      ],
    );
  }
}

/// The row that offers to list the phone's contacts, on Android and iPhone
/// until the user answers (`PhoneContacts.shouldOffer`).
class PhoneContactsOfferTile extends StatelessWidget {
  final NewPrivateChatController controller;

  const PhoneContactsOfferTile(this.controller, {super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = L10n.of(context);
    return ListTile(
      leading: CircleAvatar(
        backgroundColor: theme.colorScheme.primaryContainer,
        foregroundColor: theme.colorScheme.onPrimaryContainer,
        child: const Icon(Icons.contacts_outlined),
      ),
      title: Text(l10n.showPhoneContacts),
      subtitle: Text(l10n.showPhoneContactsMatchHint),
      trailing: IconButton(
        icon: const Icon(Icons.close_outlined),
        tooltip: l10n.notNow,
        onPressed: controller.declinePhoneContacts,
      ),
      onTap: controller.allowPhoneContacts,
    );
  }
}
