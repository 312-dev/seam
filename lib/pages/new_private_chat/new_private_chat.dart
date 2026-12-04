// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:collection/collection.dart';
import 'package:cross_file/cross_file.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/effects/message_effect_picker.dart'
    as effects;
import 'package:fluffychat/pages/chat_list/merged_contact_actions.dart';
import 'package:fluffychat/pages/new_private_chat/new_private_chat_view.dart';
import 'package:fluffychat/pages/new_private_chat/qr_scanner_modal.dart';
import 'package:fluffychat/utils/adaptive_bottom_sheet.dart';
import 'package:fluffychat/utils/android_direct_share.dart';
import 'package:fluffychat/utils/bridge_provisioning.dart';
import 'package:fluffychat/utils/chat_visibility.dart';
import 'package:fluffychat/utils/composer_enter.dart';
import 'package:fluffychat/utils/fluffy_share.dart';
import 'package:fluffychat/utils/localized_exception_extension.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/matrix_locals.dart';
import 'package:fluffychat/utils/member_updates.dart';
import 'package:fluffychat/utils/merged_contacts/conversation.dart';
import 'package:fluffychat/utils/merged_contacts/networks.dart';
import 'package:fluffychat/utils/merged_contacts/store.dart';
import 'package:fluffychat/utils/message_effects.dart';
import 'package:fluffychat/utils/new_chat/compose.dart';
import 'package:fluffychat/utils/new_chat/new_chat_people.dart';
import 'package:fluffychat/utils/new_chat/new_chat_search.dart';
import 'package:fluffychat/utils/new_chat/new_group.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/utils/room_kind.dart';
import 'package:fluffychat/utils/send_warning/inbound.dart';
import 'package:fluffychat/utils/send_warning/network_warning.dart';
import 'package:fluffychat/utils/send_warning/send_choices.dart';
import 'package:fluffychat/utils/send_warning/send_warnings.dart';
import 'package:fluffychat/utils/share_items.dart';
import 'package:fluffychat/utils/url_launcher.dart';
import 'package:fluffychat/widgets/future_loading_dialog.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

/// The compose screen behind New chat and Create group, as in iMessage: a
/// To field of people as chips, the chat the user already has with exactly
/// those people (or an empty history), and a composer for the first
/// message. Every network is asked whether it reaches each person, and
/// when the first person is on two or more, the header's network switcher
/// picks the one the conversation is on: at first the network the user
/// last talked with them on ([defaultComposeNetwork]). Before anyone is
/// picked, the first results with a number are asked about as the user
/// types, and a person a network reaches gets a network pill at the end
/// of their row, whose menu starts the conversation on another one.
/// One person makes a direct chat there; two or more make a group there,
/// and the networks someone else is not on are faded. Sending the first message starts the chat or creates the group
/// when there is none, then opens it.
///
/// Something shared into Seam or forwarded opens here too, as [share]: its
/// files and forwarded messages are staged in the composer and its text is
/// in the text field, and until a name is typed the user's recent
/// conversations are offered as recipients.
class NewPrivateChat extends StatefulWidget {
  final String? deeplink;
  final NewChatDelivery delivery;

  /// What is being shared or forwarded, staged in the composer.
  final SharedDraft? share;

  /// Opened from Create group: an account with no bridges goes on to the
  /// Matrix group page, since every group made here is on a network.
  final bool startGroup;

  /// Shown as the share sheet over the app that shared rather than as a
  /// page (see NewPrivateChatSheetView). The share goes out as it does from
  /// the page; then [onSent] gets the chat's route and name, and the
  /// toast that says where it went ([shareSentToast]).
  final bool asSheet;
  final void Function(String route, String name, String toast)? onSent;

  /// The conversation a Direct Share picked, as its shortcut ID: a room ID,
  /// or `contact_<id>` for a merged contact. It starts in the To field.
  final String? shareTarget;

  const NewPrivateChat({
    super.key,
    required this.deeplink,
    this.delivery = const NewChatDelivery(),
    this.startGroup = false,
    this.share,
    this.asSheet = false,
    this.onSent,
    this.shareTarget,
  });

  @override
  NewPrivateChatController createState() => NewPrivateChatController();
}

class NewPrivateChatController extends State<NewPrivateChat> {
  /// The text being typed into the To field, which searches for people.
  final TextEditingController controller = TextEditingController();

  /// The To field's focus. Backspace in it while it is empty removes the
  /// last chip.
  late final FocusNode textFieldFocus = FocusNode(onKeyEvent: _onToKey);

  /// The first message.
  late final TextEditingController messageController = TextEditingController(
    text: widget.share?.text,
  );

  /// Shared files staged in the composer, sent ahead of the text.
  late final List<XFile> stagedFiles = [...?widget.share?.files];

  /// Forwarded messages staged in the composer, sent after the files.
  late final List<Map<String, Object?>> stagedContents = [
    ...?widget.share?.contents,
  ];

  /// Whether the screen holds a share that was not sent yet.
  bool get sharing => widget.share != null;

  /// The composer's focus. Enter sends when the user's settings say so, as
  /// in a chat (see ComposerEnter).
  late final FocusNode messageFocus = FocusNode(onKeyEvent: _onMessageKey);

  /// The new group's name, offered for two or more people on a network
  /// that takes one.
  final TextEditingController groupName = TextEditingController();

  Future<List<Profile>>? searchResponse;

  Timer? _searchCoolDown;

  static const Duration _coolDown = Duration(milliseconds: 500);

  /// The bridges' contact lists and searches, and the phone's address
  /// book.
  late final NewChatSources sources = NewChatSources(onChanged: _rebuildPeople);

  /// The user's bridges, once their `whoami` answered.
  List<BridgeInfo> get bridges => sources.bridges;

  /// The people in the To field, in the order they were added.
  final List<NewChatPerson<ExistingChat>> recipients = [];

  /// The group the [recipients] make once there are two of them: the
  /// network picked for it and everyone as that network knows them. Empty
  /// while there is one person or none.
  late final GroupDraft group = GroupDraft()
    ..addListener(() {
      if (mounted) setState(() {});
    });

  /// The chat the user already has with exactly the [recipients], shown
  /// above the composer and where the first message goes. Null when there
  /// is none.
  ExistingChat? conversation;

  /// The room the first message goes to in [conversation]: for one person,
  /// their chat on the selected network, which is null on a network they
  /// have no chat on yet (the message then starts one there).
  Room? get sendRoom => recipients.length == 1 && !recipients.single.group
      ? selectedNetwork?.room
      : conversation?.sendRoom;

  /// What the networks answered about each person in the To field, by
  /// [groupMemberKey].
  final Map<String, PersonReach> _reach = {};

  /// The kind of group each bridge creates, by bridge name, once it
  /// answered; null for a bridge that creates none.
  final Map<String, BridgeGroupType?> _groupTypes = {};

  /// Why each bridge failed to say which groups it creates.
  final Map<String, String> _groupTypeErrors = {};

  /// What each bridge can look a person up by, by bridge name. A bridge is
  /// asked about people only once this is known, so a number never goes
  /// to a network that cannot take one.
  final Map<String, BridgeLookups> _lookups = {};

  /// The networks of the first person in the To field, which the network
  /// switcher offers when there are two or more. Empty for a group chat or
  /// nobody.
  List<ComposeNetwork> networks = const [];

  String? _selectedNetworkId;

  /// Whether the user picked the network in the switcher, which keeps it
  /// as later answers come in.
  bool _networkPicked = false;

  /// The direct chat with the first person (every network of a merged
  /// contact), which a message to one of its rooms opens.
  ExistingChat? _personChat;

  /// The network the conversation is on: the one picked in the switcher,
  /// else the one [defaultComposeNetwork] gives for the row tapped.
  ComposeNetwork? get selectedNetwork =>
      networks.where((network) => network.id == _selectedNetworkId).firstOrNull;

  /// Whether the header shows the network switcher.
  bool get showNetworkSwitcher => networks.length >= 2;

  /// What the networks answered about the first person in the To field.
  PersonReach? get firstReach {
    final first = recipients.firstOrNull;
    return first == null || first.group ? null : _reach[groupMemberKey(first)];
  }

  /// Each network that failed to answer about someone in the To field,
  /// with the person and the reason, so the user sees it and can ask
  /// again. For the first person, a network in the switcher is left out.
  List<({NewChatPerson<ExistingChat> person, BridgeInfo bridge, String error})>
  get failedNetworks {
    final shown = {for (final network in networks) ?network.bridge?.name};
    return [
      for (final (index, person) in recipients.indexed)
        if (_reach[groupMemberKey(person)] case final reach?)
          for (final bridge in orderBridgesForSwitcher(bridges))
            if (reach.errors[bridge.name] case final error?)
              if (index > 0 || !shown.contains(bridge.name))
                (person: person, bridge: bridge, error: error),
    ];
  }

  /// Whether the networks are still being asked about the first person,
  /// or about what they look people up by.
  bool get checkingNetworks {
    final reach = firstReach;
    if (reach == null) return false;
    return reach.asking ||
        bridges.any((bridge) => !_lookups.containsKey(bridge.name));
  }

  /// Whether the first person was checked and no network reaches them.
  bool get unreachable {
    final first = recipients.firstOrNull;
    return first != null &&
        firstReach != null &&
        !isMatrixOnlyPerson(first) &&
        !checkingNetworks &&
        bridges.isNotEmpty &&
        networks.isEmpty;
  }

  /// The logo of [bridge]'s network, as the switcher shows it.
  Uri? networkLogo(BridgeInfo bridge) =>
      bridgeLogo(Matrix.of(context).client, bridge);

  /// Why [network] cannot take everyone in the To field, or null when it
  /// can. One person can be reached on any of their networks; a group
  /// needs a network that creates groups and reaches everyone.
  String? networkBlockOf(ComposeNetwork network) {
    if (recipients.length < 2) return null;
    final l10n = L10n.of(context);
    final bridge = network.bridge;
    if (bridge == null) return l10n.networkMakesNoGroups(network.name);
    if (_groupTypes.containsKey(bridge.name) &&
        _groupTypes[bridge.name] == null) {
      return l10n.networkMakesNoGroups(network.name);
    }
    for (final person in recipients) {
      final reach = _reach[groupMemberKey(person)];
      final error = reach?.errors[bridge.name];
      if (error != null) {
        return l10n.personNetworkCheckFailed(
          person.name,
          bridge.displayName,
          error,
        );
      }
      if (reach == null || !reach.users.containsKey(bridge.name)) {
        return l10n.checkingPersonOnNetwork(person.name, bridge.displayName);
      }
      if (reach.users[bridge.name] == null) {
        return '${person.name}: '
            '${groupBlockReason(l10n, GroupBlock.notOnNetwork, bridge)}';
      }
    }
    return null;
  }

  /// A network was picked in the switcher or a row's network pill: the
  /// conversation moves to it, and a group is made there. For a merged
  /// contact it becomes the contact's default, as it does in the chat. For
  /// one person it counts as chosen on purpose, which keeps the network
  /// warning quiet about it until they write again (see
  /// [confirmSendTarget]).
  void selectNetwork(String id) {
    final network = networks.where((network) => network.id == id).firstOrNull;
    if (network == null || networkBlockOf(network) != null) return;
    final conversation = _conversationKey;
    if (conversation != null) {
      SendChoices.recordNetwork(
        conversation,
        id,
        lastInboundInMemory(networks.map((network) => network.room).nonNulls),
      );
    }
    setState(() {
      _selectedNetworkId = id;
      _networkPicked = true;
      if (recipients.length >= 2) _regroupOn(network);
      _findConversation();
    });
    final contact = _personChat?.contact;
    final room = network.room;
    if (recipients.length == 1 && contact != null && room != null) {
      MergedContactsStore.forClient(
        Matrix.of(context).client,
      ).setSendVia(contact.id, room.id);
    }
  }

  /// The key the send warnings keep the conversation with the one person
  /// in the To field under ([SendChoices.conversationKey]): their merged
  /// contact, else their chat. Null for a group, or a person the user has
  /// no chat with yet.
  String? get _conversationKey {
    final chat = _personChat;
    if (recipients.length != 1 || recipients.single.group || chat == null) {
      return null;
    }
    return SendChoices.conversationKey(
      contactId: chat.contact?.id,
      roomId: chat.room.id,
    );
  }

  /// Asks the send warnings about a message to the one person in the To
  /// field on the selected network (see [confirmSendTarget]); false when
  /// nothing may be sent. "Send with" their network moves the conversation
  /// there as the switcher does. A group is never asked about.
  Future<bool> _askBeforeSending() async {
    final selected = selectedNetwork;
    if (recipients.length != 1 || recipients.single.group || selected == null) {
      return true;
    }
    final name = recipients.single.name;
    final conversation = _conversationKey;
    final sendOn = await confirmSendTarget(
      context,
      target: selected.id,
      name: name,
      roomOf: (id) =>
          networks.where((network) => network.id == id).firstOrNull?.room,
      switchNetwork: selectNetwork,
      subject: conversation == null
          ? null
          : NetworkSubject(
              conversation: conversation,
              name: name,
              networks: [
                for (final network in networks)
                  SendNetwork(
                    id: network.id,
                    room: network.room,
                    name: network.name,
                  ),
              ],
            ),
    );
    if (sendOn == null || !mounted) return false;
    if (selectedNetwork?.id == sendOn) return true;
    // An answer that came in while a warning was open moved the selection;
    // the message goes where the warning left it.
    if (!networks.any((network) => network.id == sendOn)) return false;
    setState(() {
      _selectedNetworkId = sendOn;
      _networkPicked = true;
      _findConversation();
    });
    return true;
  }

  /// A faded network was tapped: says why it cannot be picked, with a retry
  /// where a network failed to answer.
  void explainBlockedNetwork(ComposeNetwork network) {
    final reason = networkBlockOf(network);
    if (reason == null) return;
    final bridge = network.bridge;
    final failed = bridge == null
        ? const <NewChatPerson<ExistingChat>>[]
        : [
            for (final person in recipients)
              if (_reach[groupMemberKey(person)]?.errors[bridge.name] != null)
                person,
          ];
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(reason),
        // A snack bar with an action stays until dismissed unless told.
        persist: false,
        action: failed.isEmpty
            ? null
            : SnackBarAction(
                label: L10n.of(context).tryAgain,
                onPressed: () => failed.forEach(_recheck),
              ),
      ),
    );
  }

  /// Asks [bridge] again about [person] after it failed to answer, or after
  /// it was not asked because the user left their chat on it (see
  /// [_check]): Try again is the user's go-ahead.
  void retryNetwork(NewChatPerson<ExistingChat> person, BridgeInfo bridge) {
    _askDespiteLeftChat.add('${groupMemberKey(person)} ${bridge.name}');
    _recheck(person, bridge: bridge.name);
  }

  /// The people and networks, each as the person's key and the bridge's
  /// name with a space between, that the user asked to be checked although
  /// they left their chat with the person there.
  final Set<String> _askDespiteLeftChat = {};

  /// Forgets the failed answers about [person], of [bridge] or of every
  /// network, and asks again.
  void _recheck(NewChatPerson<ExistingChat> person, {String? bridge}) {
    final reach = _reach[groupMemberKey(person)];
    if (reach == null) return;
    setState(() {
      if (bridge == null) {
        reach.errors.clear();
      } else {
        reach.errors.remove(bridge);
      }
      _check(person);
    });
  }

  /// Asks each network that has not answered yet whether it reaches
  /// [person], who is in the To field. What the networks answered while
  /// the user typed (see [_lookUpRows]) is kept, so only the rest are
  /// asked.
  void _check(NewChatPerson<ExistingChat> person) {
    if (person.group) return;
    final key = groupMemberKey(person);
    _askAbout(person, _reach.putIfAbsent(key, () => _rowReachOf(person)));
  }

  /// What the networks answered about each person in the results as the
  /// user typed, by [groupMemberKey], each with the bridges that list them
  /// already in. A person picked takes theirs into the To field.
  final Map<String, PersonReach> _rowReach = {};

  /// The people in the results whose networks were asked about as the user
  /// typed, by [groupMemberKey].
  final Set<String> _lookedUp = {};

  /// How many of the results with a phone number [_lookUpRows] asks about.
  static const int lookupRows = 3;

  /// The user's direct chats, for finding each result's chat; read once
  /// per search.
  List<ExistingChat>? _directChats;

  PersonReach _rowReachOf(NewChatPerson<ExistingChat> person) {
    final reach = _rowReach.putIfAbsent(
      groupMemberKey(person),
      PersonReach.new,
    );
    for (final bridge in bridges) {
      final known = person.bridgeUsers[bridge.name];
      if (known != null && !reach.handled(bridge.name)) {
        reach.users[bridge.name] = known;
      }
    }
    return reach;
  }

  /// Asks every network that takes phone numbers whether it reaches each
  /// of the first [lookupRows] people in the results with a number, once
  /// the search has at least [NewChatSources.searchMinLength] characters,
  /// so a row shows the networks that reach the person before it is
  /// tapped. Only while the To field is empty: a second person goes on the
  /// network the first is on. Someone only the phone's address book knows
  /// is left for the pick, as a number from it goes to the bridges only
  /// for a person picked (see `PhoneContacts`).
  ///
  /// The results are made once typing pauses (see [searchUsers]), so a
  /// number is never asked about while it is being typed; and the bridges'
  /// answers are reused (`BridgeDirectory.resolve`), so going back a
  /// character asks nothing again.
  void _lookUpRows() {
    if (recipients.isNotEmpty) return;
    if (_peopleQuery.trim().length < NewChatSources.searchMinLength) return;
    final rows = people
        .where(
          (person) =>
              !person.group && !person.onlyInPhoneBook && person.phone != null,
        )
        .take(lookupRows);
    for (final person in rows) {
      _lookedUp.add(groupMemberKey(person));
      _askAbout(person, _rowReachOf(person), phoneOnly: true);
    }
  }

  /// The networks of [person], a row of the results, for the network pill
  /// at the end of the row: what their chats, the bridges that list them
  /// and, for a row asked about as the user typed, the other networks
  /// answered. Null while someone is in the To field already, and for a
  /// group chat, whose rows show the logos of [NewChatPerson.networks].
  RowNetworks? rowNetworksOf(NewChatPerson<ExistingChat> person) {
    if (recipients.isNotEmpty || person.group) return null;
    final lookedUp = _lookedUp.contains(groupMemberKey(person));
    final client = Matrix.of(context).client;
    final reach = _rowReachOf(person);
    final chat = existingDirectChatOf(
      client,
      person,
      chats: _directChats ??= directChatsOf(client),
    );
    final picked = person.chat;
    return networksOfRow(
      client,
      bridges,
      chat,
      reach,
      MatrixLocals(L10n.of(context)),
      picked: picked is ExistingChat ? picked : null,
      checking:
          lookedUp &&
          (reach.asking ||
              bridges.any((bridge) => !_lookups.containsKey(bridge.name))),
    );
  }

  /// A network was picked in the network menu of [person]'s row: [person]
  /// goes into the To field with the conversation on that network, as if
  /// picked in the header's switcher next.
  Future<void> pickPersonOn(
    NewChatPerson<ExistingChat> person,
    String networkId,
  ) async {
    await pickPerson(person);
    if (!mounted || !isRecipient(person)) return;
    selectNetwork(networkId);
  }

  /// Asks [bridge] again about [person], a row of the results, after it
  /// failed to answer or was not asked because the user left their chat
  /// with them there: Try again is the user's go-ahead.
  void retryRowNetwork(NewChatPerson<ExistingChat> person, BridgeInfo bridge) {
    _askDespiteLeftChat.add('${groupMemberKey(person)} ${bridge.name}');
    final reach = _rowReachOf(person);
    setState(() {
      reach.errors.remove(bridge.name);
      _askAbout(person, reach, phoneOnly: true);
    });
  }

  /// Asks each network that has not answered yet in [reach] whether it
  /// reaches [person]: a bridge that lists them answers without being
  /// asked, and one with nothing it can look them up by does not reach
  /// them. With [phoneOnly], for a row of the results, only their number is
  /// asked about, and a bridge that cannot take it is left for the pick. A
  /// bridge whose lookups are not known yet is asked once they are.
  ///
  /// A bridge is not asked about someone whose one-to-one chat on it the
  /// user left (see [LeftPortals]): on some networks the question alone
  /// makes the bridge drop that chat and start a new one. The network shows
  /// as one that could not be checked until the user taps Try again.
  void _askAbout(
    NewChatPerson<ExistingChat> person,
    PersonReach reach, {
    bool phoneOnly = false,
  }) {
    final client = Matrix.of(context).client;
    final chat = phoneOnly ? null : existingDirectChatOf(client, person);
    for (final bridge in bridges) {
      final lookups = _lookups[bridge.name];
      if (lookups == null) continue;
      final known = person.bridgeUsers[bridge.name];
      if (known != null) {
        reach.users[bridge.name] = known;
        final identifier =
            identifierForBridge(person, bridge, lookups: lookups) ??
            ghostOnBridge(bridges, chat, bridge);
        if (identifier != null) reach.identifiers[bridge.name] = identifier;
        continue;
      }
      if (reach.handled(bridge.name)) continue;
      final identifier = phoneOnly
          ? (lookups.phone ? person.phone : null)
          : identifierForBridge(person, bridge, lookups: lookups) ??
                ghostOnBridge(bridges, chat, bridge);
      if (identifier == null) {
        // A row is asked about by its number only; the rest wait for the
        // pick.
        if (!phoneOnly) reach.users[bridge.name] = null;
        continue;
      }
      reach.identifiers[bridge.name] = identifier;
      final left =
          !_askDespiteLeftChat.contains(
            '${groupMemberKey(person)} ${bridge.name}',
          ) &&
          LeftPortals.matching(
                client,
                bot: bridge.bridgeBot,
                identifier: identifier,
                userIds: person.userIds,
                phones: person.phones,
                emails: person.emails,
              ) !=
              null;
      if (left) {
        reach.errors[bridge.name] = L10n.of(context).leftChatCheckSkipped;
        continue;
      }
      reach
          .ask(
            bridge.name,
            () => widget.delivery.resolveOnNetwork(client, bridge, identifier),
          )
          .then((_) {
            if (mounted) setState(_findConversation);
          });
    }
  }

  /// Asks each bridge that has not answered yet what it looks people up
  /// by and which groups it creates, once at a time. The people in the To
  /// field are then asked about on it.
  Future<void> _askCapabilities() {
    if (bridges.every(
      (bridge) =>
          _lookups.containsKey(bridge.name) &&
          _groupTypes.containsKey(bridge.name),
    )) {
      return Future.value();
    }
    return _askingCapabilities ??= _fetchCapabilities().whenComplete(
      () => _askingCapabilities = null,
    );
  }

  Future<void>? _askingCapabilities;

  Future<void> _fetchCapabilities() async {
    final client = Matrix.of(context).client;
    final pending = [
      for (final bridge in bridges)
        if (!_lookups.containsKey(bridge.name) ||
            !_groupTypes.containsKey(bridge.name))
          bridge,
    ];
    await Future.wait(
      pending.map((bridge) async {
        try {
          _lookups[bridge.name] = await widget.delivery.lookupsOn(
            client,
            bridge,
          );
        } catch (e, s) {
          Logs().w('${bridge.name} did not say what it looks up', e, s);
          _lookups[bridge.name] = BridgeLookups.knownFor(bridge);
        }
        if (_groupTypes.containsKey(bridge.name)) return;
        try {
          _groupTypes[bridge.name] = await widget.delivery.groupTypeOn(
            client,
            bridge,
          );
          _groupTypeErrors.remove(bridge.name);
        } catch (e, s) {
          Logs().w('${bridge.name} did not say which groups it creates', e, s);
          _groupTypeErrors[bridge.name] = bridgeErrorReason(e);
        }
      }),
    );
    if (!mounted) return;
    setState(() {
      recipients.forEach(_check);
      _lookUpRows();
      _findConversation();
    });
  }

  /// Makes the group again on [network], with everyone as its bridge
  /// knows them. Only a network [networkBlockOf] lets through is passed.
  void _regroupOn(ComposeNetwork network) {
    final bridge = network.bridge!;
    final type = _groupTypes[bridge.name]!;
    group.start(
      GroupNetwork(bridge, type),
      GroupMember(recipients.first, network.user!),
    );
    group.lookups = _lookups[bridge.name];
    for (final person in recipients.skip(1)) {
      group.add(
        GroupMember(
          person,
          _reach[groupMemberKey(person)]!.users[bridge.name]!,
        ),
      );
    }
  }

  /// Takes the staged [file] out of the composer.
  void removeStagedFile(XFile file) => setState(() => stagedFiles.remove(file));

  /// Takes the staged forwarded messages out of the composer.
  void removeStagedContents() => setState(stagedContents.clear);

  /// The user's most recent chats, offered as recipients for a share while
  /// nothing is typed into the To field. Each is joined, as in the search,
  /// by the bridge contacts and phone contacts that are the same person, so
  /// their number reaches the networks the chat is not on.
  List<NewChatPerson<ExistingChat>> get recentPeople {
    final locals = MatrixLocals(L10n.of(context));
    final chats = _sendableChats().take(recentCount).toList();
    _recentRoomIds = {
      for (final chat in chats)
        for (final room in chat.contact?.rooms ?? [chat.room]) room.id,
    };
    return [for (final chat in chats) _personOf(chat, locals)];
  }

  /// The rooms of the chats [recentPeople] offered last.
  Set<String> _recentRoomIds = const {};

  /// Redraws the recent chats when a member of one of their rooms changes
  /// in memory, as the name of a chat with no name of its own comes from
  /// its members.
  StreamSubscription<String>? _memberUpdates;
  Client? _memberUpdatesClient;

  /// The chats a share can go to, most recent first.
  Iterable<ExistingChat> _sendableChats() {
    final client = Matrix.of(context).client;
    return existingChatsOf(
      client,
      client.rooms
          .where(
            (room) =>
                room.membership == Membership.join &&
                !room.isSpace &&
                room.canSendDefaultMessages,
          )
          .toList(),
      (_) => true,
    );
  }

  /// [chat] as a person for the To field. A search by the chat's name
  /// brings the contacts that join its row.
  NewChatPerson<ExistingChat> _personOf(
    ExistingChat chat,
    MatrixLocals locals,
  ) => sources
      .people(
        chat.contact?.displayName(locals) ?? chat.room.chatDisplayname(locals),
        [chatPersonInput(chat, locals)],
      )
      .firstWhere((person) => person.chat == chat);

  /// Puts the conversation a Direct Share picked ([NewPrivateChat.shareTarget])
  /// in the To field.
  void _pickShareTarget() {
    final target = widget.shareTarget;
    if (target == null || !mounted) return;
    final contactId = contactIdOfConversation(target);
    final chat = _sendableChats().firstWhereOrNull(
      (chat) => contactId != null
          ? chat.contact?.id == contactId
          : chat.room.id == target ||
                (chat.contact?.roomIds.contains(target) ?? false),
    );
    if (chat == null) {
      Logs().w('Direct Share target $target is not a chat to send to');
      return;
    }
    pickPerson(_personOf(chat, MatrixLocals(L10n.of(context))));
  }

  /// How many recent chats [recentPeople] offers.
  static const int recentCount = 8;

  /// Whether the first message is on its way, which keeps a second tap on
  /// send from starting a second chat.
  bool sending = false;

  /// Whether to show the row that asks to read the phone's contacts.
  bool get offerPhoneContacts => sources.offerPhoneContacts;

  /// The search's results from chats, bridge contacts and the phone's
  /// contacts, one row per person. Directory results follow them.
  List<NewChatPerson<ExistingChat>> people = const [];

  /// The [people] the suggestions list. Once someone is in the To field,
  /// group chats are left out, since only people can join them, and so is
  /// anyone the network a second person goes on ([addingOn]) cannot reach,
  /// unless the user asked to see them ([showUnreachable]); they then show
  /// with the reason, and cannot be picked.
  List<NewChatPerson<ExistingChat>> get suggestedPeople => recipients.isEmpty
      ? people
      : [
          for (final person in people)
            if (!person.group &&
                (showUnreachable || !_unreachableOnAddingNetwork(person)))
              person,
        ];

  /// The people [suggestedPeople] leaves out as out of [addingOn]'s reach.
  List<NewChatPerson<ExistingChat>> get unreachablePeople => recipients.isEmpty
      ? const []
      : [
          for (final person in people)
            if (!person.group && _unreachableOnAddingNetwork(person)) person,
        ];

  /// Whether the people out of [addingOn]'s reach show, disabled.
  bool showUnreachable = false;

  /// Shows the people [suggestedPeople] left out.
  void revealUnreachable() => setState(() => showUnreachable = true);

  /// Whether the directory's Matrix users are left out: on a network a
  /// second person must be reached on, none of them is.
  bool get hidesMatrixUsers => addingOn != null && !showUnreachable;

  /// The network a second person in the To field goes on: the group's,
  /// once it has started, else the one selected for the first person.
  BridgeInfo? get addingOn {
    final first = recipients.firstOrNull;
    if (first == null || first.group || groupLocked) return null;
    return group.bridge ?? selectedNetwork?.bridge;
  }

  bool _unreachableOnAddingNetwork(NewChatPerson person) {
    if (isRecipient(person)) return false;
    if (!group.isEmpty) return group.blockOf(person) == GroupBlock.notOnNetwork;
    final bridge = addingOn;
    if (bridge == null || person.bridgeUsers.containsKey(bridge.name)) {
      return false;
    }
    return identifierForBridge(
          person,
          bridge,
          lookups: _lookups[bridge.name],
        ) ==
        null;
  }

  /// The search [people] was built for, and its chats, for rebuilding
  /// [people] when a slower source arrives.
  String _peopleQuery = '';
  List<ChatPersonInput<ExistingChat>> _chatInputs = const [];

  @override
  void initState() {
    super.initState();

    final deeplink = widget.deeplink;
    if (deeplink != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        UrlLauncher(context, deeplink).openMatrixToUrl();
      });
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _pickShareTarget();
      _loadSources();
    });
  }

  /// Starts reading the bridges and, when allowed, the phone's contacts.
  /// Each updates the results when it arrives.
  Future<void> _loadSources() async {
    final client = Matrix.of(context).client;
    final locals = MatrixLocals(L10n.of(context));
    sources.networkOf = (bridge) => bridgeNetworkRef(client, bridge);
    sources.nameOf = (userId) => nameInChats(client, userId, locals);
    if (widget.startGroup) {
      final hasBridges = await widget.delivery.hasBridges(client);
      if (!mounted) return;
      if (!hasBridges) {
        context.go('/rooms/newgroup');
        return;
      }
    }
    await widget.delivery.loadSources(client, sources);
  }

  /// Asks for the contacts permission from the offer row.
  Future<void> allowPhoneContacts() => sources.allowPhoneContacts();

  /// Hides the offer row for good.
  Future<void> declinePhoneContacts() => sources.declinePhoneContacts();

  List<NewChatPerson<ExistingChat>> _mergePeople() =>
      sources.people(_peopleQuery, _chatInputs);

  void _rebuildPeople() {
    if (!mounted) return;
    // The bridges' list may be what came: the people in the To field are
    // asked about on each new one, and the group lookup reads it.
    recipients.forEach(_check);
    _askCapabilities();
    _findConversation();
    if (searchResponse == null || _peopleQuery.isEmpty) {
      setState(() {});
      return;
    }
    setState(() {
      people = _mergePeople();
      _directChats = null;
      _lookUpRows();
    });
  }

  Future<void> searchUsers([String? input]) async {
    final searchTerm = input ?? controller.text;
    sources.search(searchTerm);
    if (searchTerm.isEmpty) {
      _searchCoolDown?.cancel();
      setState(() {
        searchResponse = _searchCoolDown = null;
      });
      return;
    }

    _searchCoolDown?.cancel();
    // The suggestions cover the conversation from the first letter.
    setState(() {
      showUnreachable = false;
      _searchCoolDown = Timer(_coolDown, () {
        setState(() {
          searchResponse = _searchUser(searchTerm);
        });
      });
    });
  }

  /// The chats you already have that the search found, newest first. A
  /// merged contact is one entry, like in the chat list.
  List<ExistingChat> existingChats = const [];

  /// The Matrix IDs of [people], who are left out of the directory results.
  final Set<String> _knownUserIds = {};

  /// The chats that match [searchTerm], when chats are suggested.
  List<ExistingChat> _chatsFor(String searchTerm) =>
      AppSettings.suggestContactsFromChats.value
      ? searchExistingChats(
          Matrix.of(context).client,
          searchTerm,
          MatrixLocals(L10n.of(context)),
        )
      : const [];

  Future<List<Profile>> _searchUser(String searchTerm) async {
    _knownUserIds.clear();
    existingChats = _chatsFor(searchTerm);
    final locals = MatrixLocals(L10n.of(context));
    _peopleQuery = searchTerm;
    _chatInputs = [
      for (final chat in existingChats) chatPersonInput(chat, locals),
    ];
    people = _mergePeople();
    _directChats = null;
    _lookUpRows();
    for (final person in people) {
      _knownUserIds.addAll(person.userIds);
    }
    final List<Profile> fromDirectory;
    try {
      fromDirectory = (await Matrix.of(
        context,
      ).client.searchUserDirectory(searchTerm)).results;
    } catch (e, s) {
      if (people.isEmpty) rethrow;
      Logs().w('User directory search failed', e, s);
      return [];
    }
    final profiles = fromDirectory
        .where((profile) => !_knownUserIds.contains(profile.userId))
        .toList();

    if (searchTerm.isValidMatrixIdStrict() &&
        searchTerm.sigil == '@' &&
        !_knownUserIds.contains(searchTerm) &&
        !profiles.any((profile) => profile.userId == searchTerm)) {
      profiles.add(Profile(userId: searchTerm));
    }

    return profiles;
  }

  void inviteAction() => FluffyShare.shareInviteLink(context);

  Future<void> openScannerAction() async {
    final l10n = L10n.of(context);
    final scaffoldMessenger = ScaffoldMessenger.of(context);
    if (PlatformInfos.isAndroid) {
      final info = await DeviceInfoPlugin().androidInfo;
      if (!mounted) return;
      if (info.version.sdkInt < 21) {
        scaffoldMessenger.showSnackBar(
          SnackBar(content: Text(l10n.unsupportedAndroidVersionLong)),
        );
        return;
      }
    }
    if (!mounted) return;
    await showAdaptiveBottomSheet(
      context: context,
      builder: (_) => QrScannerModal(
        onScan: (link) => UrlLauncher(context, link).openMatrixToUrl(),
      ),
    );
  }

  Future<void> copyUserId() async {
    final scaffoldMessenger = ScaffoldMessenger.of(context);
    final l10n = L10n.of(context);
    await Clipboard.setData(
      ClipboardData(text: Matrix.of(context).client.userID!),
    );
    if (!mounted) return;
    scaffoldMessenger.showSnackBar(
      SnackBar(content: Text(l10n.copiedToClipboard)),
    );
  }

  /// The route of [chat]: the merged conversation for a merged contact.
  String _routeOf(ExistingChat chat) {
    final contact = chat.contact;
    return contact == null
        ? '/rooms/${chat.room.id}'
        : mergedContactRoute(contact.id);
  }

  bool isRecipient(NewChatPerson person) {
    final key = groupMemberKey(person);
    return recipients.any((recipient) => groupMemberKey(recipient) == key);
  }

  /// Whether the To field holds a group chat picked from the suggestions,
  /// which is then where the message goes: the field shows it locked, and
  /// nobody can be added or typed in until the composer closes.
  bool get groupLocked => recipients.length == 1 && recipients.single.group;

  /// A suggestion was tapped: adds [person] to the To field, or takes them
  /// out when they are in it. A group chat is not a person: with nobody in
  /// the To field it becomes the locked recipient ([groupLocked]), and the
  /// message field takes the focus.
  Future<void> pickPerson(NewChatPerson<ExistingChat> person) async {
    if (groupLocked) return;
    if (isRecipient(person)) {
      removeRecipient(groupMemberKey(person));
      _clearSearch();
      return;
    }
    if (person.group) {
      final chat = person.chat;
      if (recipients.isEmpty && chat != null) {
        setState(() {
          recipients.add(person);
          _findConversation();
        });
        _clearSearch();
        messageFocus.requestFocus();
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(L10n.of(context).groupChatNotAPerson)),
      );
      return;
    }
    await addRecipient(person);
  }

  /// A Matrix user from the directory, as a person for the To field.
  void pickProfile(Profile profile) {
    final person =
        NewChatPerson<ExistingChat>(
            profile.displayName ?? profile.userId.localpart ?? profile.userId,
          )
          ..avatar = profile.avatarUrl
          ..userIds.add(profile.userId);
    pickPerson(person);
  }

  /// Puts [person] in the To field, and asks every network about them. The
  /// first person goes in as they are. Anyone after makes a group on the
  /// selected network, which must reach them: they go through the bridge
  /// as in [toggleGroupMember], and someone it cannot reach stays out,
  /// with the reason in a snackbar.
  Future<void> addRecipient(NewChatPerson<ExistingChat> person) async {
    if (sending || groupLocked) return;
    if (recipients.isNotEmpty && !await _addToGroup(person)) return;
    setState(() {
      recipients.add(person);
      _check(person);
      _findConversation();
    });
    _clearSearch();
    textFieldFocus.requestFocus();
  }

  /// Adds [person] to the [group] on the selected network, starting it
  /// with the first person when [person] is the second. False, with the
  /// reason in a snackbar, when the network cannot take them.
  Future<bool> _addToGroup(NewChatPerson<ExistingChat> person) async {
    final client = Matrix.of(context).client;
    final l10n = L10n.of(context);
    final messenger = ScaffoldMessenger.of(context);
    void say(String text) =>
        messenger.showSnackBar(SnackBar(content: Text(text)));
    if (group.isEmpty) {
      final first = recipients.first;
      if (first.group || person.group) {
        say(l10n.groupChatNotAPerson);
        return false;
      }
      // The first person's network is needed: wait for the answers.
      final reach = _reach[groupMemberKey(first)];
      await showFutureLoadingDialog(
        context: context,
        future: () async {
          await _askCapabilities();
          await reach?.settled();
        },
      );
      if (!mounted) return false;
      setState(_findConversation);
      final network = selectedNetwork;
      final bridge = network?.bridge;
      if (network == null || bridge == null) {
        say(
          network == null
              ? '${first.name}: ${l10n.noNetworkCanReach}'
              : l10n.networkMakesNoGroups(network.name),
        );
        return false;
      }
      final typeError = _groupTypeErrors[bridge.name];
      final type = _groupTypes[bridge.name];
      if (type == null) {
        say(
          typeError == null
              ? l10n.networkMakesNoGroups(network.name)
              : l10n.networkCheckFailed(typeError),
        );
        return false;
      }
      final user = network.user;
      if (user == null) {
        final error = reach?.errors[bridge.name];
        say(
          error == null
              ? '${first.name}: '
                    '${groupBlockReason(l10n, GroupBlock.notOnNetwork, bridge)}'
              : l10n.personNetworkCheckFailed(
                  first.name,
                  bridge.displayName,
                  error,
                ),
        );
        return false;
      }
      group.start(GroupNetwork(bridge, type), GroupMember(first, user));
      group.lookups = _lookups[bridge.name];
    }
    final added = await toggleGroupMember(
      context,
      client,
      widget.delivery,
      group,
      person,
    );
    if (!mounted) return false;
    if (!added) {
      // Only the first person is in: still a direct chat.
      if (group.members.length < 2) group.clear();
      return false;
    }
    final bridge = group.bridge!;
    // The selected network just answered about them.
    _reach
            .putIfAbsent(groupMemberKey(person), PersonReach.new)
            .users[bridge.name] =
        group.members.last.user;
    return true;
  }

  /// Takes the person with [key] out of the To field. With one person
  /// left, the group goes back to being a direct chat.
  void removeRecipient(String key) {
    setState(() {
      recipients.removeWhere((person) => groupMemberKey(person) == key);
      if (recipients.length < 2) {
        group.clear();
      } else {
        group.remove(key);
      }
      if (recipients.isEmpty) _networkPicked = false;
      _findConversation();
    });
  }

  void _clearSearch() {
    controller.clear();
    searchUsers();
  }

  /// Finds the first person's [networks] and the selected one, and
  /// [conversation] for the people in the To field: one person's direct
  /// chat on the selected network, a group chat picked as the recipient,
  /// or the most recent group on the group's network whose people are
  /// exactly them.
  void _findConversation() {
    final client = Matrix.of(context).client;
    final first = recipients.firstOrNull;
    final reach = firstReach;
    if (first == null || reach == null) {
      networks = const [];
      _personChat = null;
    } else {
      _personChat = existingDirectChatOf(client, first);
      networks = composeNetworksOf(
        client,
        bridges,
        _personChat,
        reach,
        MatrixLocals(L10n.of(context)),
      );
    }
    final groupBridge = group.isGroup ? group.bridge : null;
    if (groupBridge != null) {
      // A group is on its own network, whoever is first.
      _selectedNetworkId = networks
          .where((network) => network.bridge?.name == groupBridge.name)
          .firstOrNull
          ?.id;
    } else if (!_networkPicked ||
        !networks.any((network) => network.id == _selectedNetworkId)) {
      // The network of the row the user tapped, so a chat on one network
      // does not turn into another of the person's.
      final picked = first?.chat;
      _selectedNetworkId = defaultComposeNetwork(
        networks,
        picked: picked is ExistingChat ? picked : null,
      )?.id;
    }
    if (first == null) {
      conversation = null;
    } else if (first.group) {
      conversation = recipients.length == 1 ? first.chat : null;
    } else if (recipients.length == 1) {
      // A merged contact shows every network's messages in one whichever
      // network is picked; the pick changes only where the message goes
      // (see [sendRoom]).
      final contact = _personChat?.contact;
      final room =
          selectedNetwork?.room ?? (contact == null ? null : _personChat?.room);
      conversation = room == null
          ? null
          : ExistingChat(
              room: room,
              contact: contact,
              networks: [?spacesByChild(client)[room.id]],
            );
    } else if (groupBridge != null) {
      final room = existingGroupOf(client, bridges, groupBridge, group.members);
      conversation = room == null
          ? null
          : ExistingChat(room: room, contact: null, networks: const []);
    } else {
      conversation = null;
    }
  }

  /// Enter in the To field: the top suggestion for the typed text becomes
  /// a chip (a typed number or email is one), else a typed Matrix ID does.
  /// With nothing typed, moves on to the composer.
  void submitSearch(String text) {
    final query = text.trim();
    if (query.isEmpty) {
      if (recipients.isNotEmpty) messageFocus.requestFocus();
      return;
    }
    final locals = MatrixLocals(L10n.of(context));
    final candidates = sources.people(query, [
      for (final chat in _chatsFor(query)) chatPersonInput(chat, locals),
    ], typedEmail: true);
    final person = candidates
        .where(
          (person) =>
              !isRecipient(person) &&
              (recipients.isEmpty || groupBlockOf(person) == null) &&
              !person.group,
        )
        .firstOrNull;
    if (person != null) {
      addRecipient(person);
      return;
    }
    if (query.isValidMatrixIdStrict() && query.sigil == '@') {
      pickProfile(Profile(userId: query));
    }
  }

  KeyEventResult _onToKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.backspace ||
        controller.text.isNotEmpty ||
        recipients.isEmpty) {
      return KeyEventResult.ignored;
    }
    removeRecipient(groupMemberKey(recipients.last));
    return KeyEventResult.handled;
  }

  KeyEventResult _onMessageKey(FocusNode node, KeyEvent event) {
    if (!ComposerEnter.sends(event)) return KeyEventResult.ignored;
    if (event is KeyDownEvent) send();
    return KeyEventResult.handled;
  }

  /// Why [person] cannot be added to the To field, or null. Once there are
  /// people in it a group chat cannot be; once the group's network is
  /// fixed, anyone it cannot reach cannot be either.
  String? groupBlockOf(NewChatPerson person) {
    if (recipients.isEmpty || isRecipient(person)) return null;
    if (person.group || recipients.first.group) {
      return L10n.of(context).groupChatNotAPerson;
    }
    if (group.isEmpty) {
      // Before the group starts, its network is the one selected.
      return _unreachableOnAddingNetwork(person)
          ? groupBlockReason(
              L10n.of(context),
              GroupBlock.notOnNetwork,
              addingOn,
            )
          : null;
    }
    final block = group.blockOf(person);
    return block == null
        ? null
        : groupBlockReason(L10n.of(context), block, group.bridge);
  }

  /// Whether the title can name the group: two or more people, no group
  /// with them yet, and a network that takes a name.
  bool get showGroupName =>
      group.isGroup &&
      conversation == null &&
      (group.network?.type.nameAllowed ?? false);

  /// Whether the send button works: someone in the To field (a whole group
  /// once there are two) and a network that reaches them, a message or
  /// something staged, and a name when the network needs one.
  bool get canSend {
    if (sending || recipients.isEmpty) return false;
    if (_payload.isEmpty) return false;
    if (recipients.length >= 2 && !group.isGroup) return false;
    if (recipients.length == 1 && _newChatChoice == null) {
      final person = recipients.single;
      if (sendRoom == null && !isMatrixOnlyPerson(person)) return false;
    }
    final type = group.network?.type;
    if (conversation == null &&
        group.isGroup &&
        (type?.nameRequired ?? false) &&
        groupName.text.trim().isEmpty) {
      return false;
    }
    return true;
  }

  /// What the composer holds: the staged files and forwarded messages and
  /// the typed text.
  SharePayload get _payload => SharePayload(
    files: stagedFiles,
    contents: stagedContents,
    text: messageController.text.trim(),
  );

  /// The network a new direct chat with the one person in the To field
  /// starts on: the selected network, once its bridge answered that it
  /// reaches them. Null when there is a chat already, or none reaches them.
  StartChatChoice? get _newChatChoice {
    final network = selectedNetwork;
    final bridge = network?.bridge;
    final user = network?.user;
    if (network == null || bridge == null || user == null) return null;
    if (network.room != null) return null;
    final identifier = firstReach?.identifiers[bridge.name];
    return identifier == null
        ? null
        : StartChatChoice(bridge, identifier, user);
  }

  /// Sends the first message and opens the chat: in the [conversation]
  /// there is; else for one person a direct chat started on the selected
  /// network (or on Matrix for a Matrix user), and for two or more the
  /// group created through the selected network's bridge, named when a name
  /// was typed. The message is sent once the
  /// room is there. A share waits until everything staged went out; one
  /// from the Android share sheet then returns to the app that shared. For
  /// one person the send warnings are asked first ([_askBeforeSending]).
  Future<void> send({MessageEffect? effect}) async {
    if (!canSend) return;
    if (!await _askBeforeSending() || !mounted || !canSend) return;
    final payload = _payload;
    final client = Matrix.of(context).client;
    final personChat = _personChat;
    // A direct chat opens as the person's whole conversation, every
    // network of a merged contact in one.
    final existing = recipients.length == 1 && !recipients.single.group
        ? personChat
        : conversation;
    final room = sendRoom;
    if (existing != null && room != null) {
      if (!sharing) {
        _sendText(room, payload.text, effect);
        context.go(_routeOf(existing));
        return;
      }
      setState(() => sending = true);
      final locals = MatrixLocals(L10n.of(context));
      final route = _routeOf(existing);
      final name =
          existing.contact?.displayName(locals) ??
          existing.room.chatDisplayname(locals);
      try {
        await widget.delivery.sendShare(
          context,
          room,
          payload,
          effect: effect,
          // The sheet folds away as the share starts going out; big files
          // go on uploading behind it (see SendKeepAlive).
          onSending: widget.asSheet
              ? () => _afterSend(route, room, name)
              : null,
        );
      } catch (e, s) {
        Logs().w('Unable to send the share', e, s);
        if (mounted) {
          setState(() => sending = false);
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text(e.toLocalizedString(context))));
        }
        return;
      }
      if (!mounted || widget.asSheet) return;
      await _afterSend(route, room, name);
      return;
    }
    setState(() => sending = true);
    try {
      if (recipients.length == 1) {
        await _startChatAndSend(client, recipients.single, payload, effect);
      } else {
        await _createGroupAndSend(client, payload, effect);
      }
    } finally {
      if (mounted) setState(() => sending = false);
    }
  }

  /// Opens the chat at [route] once a message went to [room], named [name]
  /// in the toast. A share from the Android share sheet then puts Seam
  /// behind the app that shared.
  Future<void> _afterSend(String route, Room room, String name) async {
    final l10n = L10n.of(context);
    _sent = true;
    if (widget.asSheet) {
      widget.onSent?.call(route, name, shareSentToast(l10n, room, name));
      return;
    }
    context.go(route);
    if (widget.share?.fromShareIntent ?? false) {
      await AndroidDirectShare.returnToSourceApp(
        toast: shareSentToast(l10n, room, name),
      );
    }
  }

  /// Whether the message went out, so leaving the screen does not count as
  /// abandoning the share.
  bool _sent = false;

  /// What New chat's composer holds, for the share sheet's chat page
  /// ([conversation]) to stage in its own.
  SharedDraft get sheetDraft => SharedDraft([
    for (final file in stagedFiles) FileShareItem(file),
    if (messageController.text.isNotEmpty)
      TextShareItem(messageController.text),
  ], fromShareIntent: widget.share?.fromShareIntent ?? false);

  /// The share sheet's chat page left with nothing sent, its composer
  /// holding [text] and [files], which come back to New chat's.
  void keepChatDraft(String text, List<XFile> files) {
    // The chat page goes while the sheet is rebuilt; take them after.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      setState(() {
        messageController.text = text;
        stagedFiles
          ..clear()
          ..addAll(files);
      });
    });
  }

  /// The share sheet's chat ([conversation], shown as the chat page) sent
  /// the share to [target], the chat named [name].
  void sentFromChat(Room target, String name) {
    _sent = true;
    final chat = conversation;
    widget.onSent?.call(
      chat == null ? '/rooms/${target.id}' : _routeOf(chat),
      name,
      shareSentToast(L10n.of(context), target, name),
    );
  }

  /// Sends [payload] to the new room [roomId]: a share waits until all of it
  /// went out; plain text is sent as the chat shows it, without waiting.
  Future<Room> _sendNew(
    Client client,
    String roomId,
    SharePayload payload,
    MessageEffect? effect,
  ) async {
    final room = client.getRoomById(roomId);
    if (room == null) throw StateError('Room $roomId is not known');
    if (sharing) {
      await widget.delivery.sendShare(context, room, payload, effect: effect);
    } else {
      _sendText(room, payload.text, effect);
    }
    return room;
  }

  Future<void> _startChatAndSend(
    Client client,
    NewChatPerson<ExistingChat> person,
    SharePayload payload,
    MessageEffect? effect,
  ) async {
    final ({String route, Room room})? sent;
    if (isMatrixOnlyPerson(person)) {
      final result = await showFutureLoadingDialog<({String route, Room room})>(
        context: context,
        future: () async {
          final roomId = await widget.delivery.startMatrixChat(
            client,
            person.userIds.first,
          );
          final room = await _sendNew(client, roomId, payload, effect);
          return (route: '/rooms/$roomId', room: room);
        },
      );
      sent = result.asValue?.value;
    } else {
      final choice = _newChatChoice;
      if (choice == null) return;
      final result = await showFutureLoadingDialog<({String route, Room room})>(
        context: context,
        future: () async {
          final roomId = await widget.delivery.startChat(client, choice);
          final room = await _sendNew(client, roomId, payload, effect);
          final contactId = await addNewChatToMergedContact(
            client,
            person,
            roomId,
          );
          return (
            route: contactId == null
                ? '/rooms/$roomId'
                : mergedContactRoute(contactId),
            room: room,
          );
        },
      );
      sent = result.asValue?.value;
    }
    if (sent == null || !mounted) return;
    await _afterSend(sent.route, sent.room, person.name);
  }

  Future<void> _createGroupAndSend(
    Client client,
    SharePayload payload,
    MessageEffect? effect,
  ) async {
    final network = group.network;
    if (network == null) return;
    final members = group.members;
    final name = groupName.text.trim();
    final result = await showFutureLoadingDialog<(CreatedGroup, Room)>(
      context: context,
      future: () async {
        final created = await widget.delivery.createGroup(
          client,
          network,
          members,
          network.type.nameAllowed && name.isNotEmpty ? name : null,
        );
        final room = await _sendNew(client, created.roomId, payload, effect);
        return (created, room);
      },
    );
    final sent = result.asValue?.value;
    if (sent == null || !mounted) return;
    final (created, room) = sent;
    showGroupMembersNotAdded(context, members, created);
    await _afterSend(
      '/rooms/${created.roomId}',
      room,
      name.isNotEmpty
          ? name
          : members.map((member) => member.person.name).join(', '),
    );
  }

  /// Sends [text] without waiting for the server: the chat it opens shows
  /// the message as sending, and as failed with a retry if it does not go.
  void _sendText(Room room, String text, MessageEffect? effect) {
    widget.delivery.sendText(room, text, effect: effect).catchError((
      Object e,
      StackTrace s,
    ) {
      Logs().w('Unable to send the first message', e, s);
    });
  }

  /// Whether a long press on send offers iMessage's effects: a typed
  /// message or staged files, or both, with no forwarded messages, going
  /// out on iMessage. That is the chat's network when there is one, else
  /// the new group's or the new direct chat's.
  bool get effectsAvailable {
    if (stagedContents.isNotEmpty) return false;
    if (messageController.text.trim().isEmpty && stagedFiles.isEmpty) {
      return false;
    }
    final room = sendRoom;
    if (room != null) return canSendMessageEffects(room);
    if (group.isGroup) return group.bridge?.name == 'imessage';
    return _newChatChoice?.bridge.name == 'imessage';
  }

  /// A long press on send: where [effectsAvailable], the effect picker,
  /// whose pick sends the message with it. [bubbleColor] and
  /// [onBubbleColor] are the send button's.
  Future<void> onSendLongPress(Color bubbleColor, Color onBubbleColor) async {
    if (!canSend || !effectsAvailable) return;
    final effect = await effects.showMessageEffectPicker(
      context,
      text: messageController.text,
      media: List.of(stagedFiles),
      bubbleColor: bubbleColor,
      onBubbleColor: onBubbleColor,
    );
    if (effect != null && mounted) await send(effect: effect);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final client = Matrix.of(context).client;
    if (client == _memberUpdatesClient) return;
    _memberUpdatesClient = client;
    _memberUpdates?.cancel();
    _memberUpdates = client.memberUpdates.listen((id) {
      if (mounted && _recentRoomIds.contains(id)) setState(() {});
    });
  }

  @override
  void dispose() {
    _memberUpdates?.cancel();
    _searchCoolDown?.cancel();
    group.dispose();
    sources.dispose();
    controller.dispose();
    textFieldFocus.dispose();
    messageController.dispose();
    messageFocus.dispose();
    groupName.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // The sheet's host returns to the app that shared, sent or not.
    if (widget.asSheet) return NewPrivateChatSheetView(this);
    final view = NewPrivateChatView(this);
    if (!(widget.share?.fromShareIntent ?? false)) return view;
    // Leaving a share from the share sheet unsent drops it with the screen
    // and goes back to the app that shared.
    return PopScope(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop && !_sent) AndroidDirectShare.returnToSourceApp();
      },
      child: view,
    );
  }
}
