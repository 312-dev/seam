// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/chat_input_row.dart';
import 'package:fluffychat/pages/chat/composer_attachments.dart';
import 'package:fluffychat/pages/chat/network_switcher_chips.dart';
import 'package:fluffychat/pages/new_private_chat/new_private_chat.dart';
import 'package:fluffychat/utils/merged_contacts/person_photo.dart';
import 'package:fluffychat/utils/new_chat/new_chat_people.dart';
import 'package:fluffychat/utils/new_chat/new_chat_search.dart';
import 'package:fluffychat/utils/new_chat/new_group.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/widgets/avatar.dart';
import 'package:fluffychat/widgets/group_avatar.dart';
import 'package:fluffychat/widgets/read_only_conversation.dart';
import 'package:material_ui/material_ui.dart';

/// The compose screen's To field: "To:", the people picked as removable
/// chips, and the text field that searches for more, all in one wrapping
/// row. With chips, "To:" is the row's first item, so it sits on the
/// centre line of the chips beside it, and the field is only as wide as
/// its text, so it stays on the chips' line until the text needs a line of
/// its own. With none, the field fills the line beside "To:".
class RecipientField extends StatelessWidget {
  final NewPrivateChatController controller;

  const RecipientField(this.controller, {super.key});

  /// The widest a chip's name gets before it is cut short.
  static const double _chipLabelWidth = 120;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = L10n.of(context);
    final recipients = controller.recipients;
    final label = Text(
      key: const ValueKey('compose-to-label'),
      l10n.composeTo,
      style: theme.textTheme.bodyLarge?.copyWith(
        color: theme.colorScheme.onSurfaceVariant,
      ),
    );
    if (controller.groupLocked) {
      // A group chat picked from the suggestions is where the message goes:
      // no field to type more people in. Its remove button brings back the
      // empty To field and the suggestions; Back leaves the composer.
      final chat = recipients.single;
      return ConstrainedBox(
        key: const ValueKey('compose-to-locked'),
        constraints: const BoxConstraints(minHeight: 56),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 12, 8),
          child: Row(
            spacing: 8,
            children: [
              label,
              NewChatPersonAvatar(chat, size: 28),
              Flexible(
                child: Text(
                  chat.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyLarge?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              IconButton(
                key: const ValueKey('compose-to-locked-remove'),
                icon: const Icon(Icons.close),
                iconSize: 18,
                visualDensity: VisualDensity.compact,
                tooltip: l10n.remove,
                onPressed: () =>
                    controller.removeRecipient(groupMemberKey(chat)),
              ),
            ],
          ),
        ),
      );
    }
    final field = TextField(
      key: const ValueKey('compose-to'),
      controller: controller.controller,
      focusNode: controller.textFieldFocus,
      autofocus: true,
      onChanged: controller.searchUsers,
      onSubmitted: controller.submitSearch,
      // Keeps the focus here after Enter makes a chip.
      onEditingComplete: () {},
      textInputAction: TextInputAction.done,
      keyboardType: TextInputType.text,
      style: theme.textTheme.bodyLarge,
      decoration: InputDecoration(
        isDense: true,
        filled: false,
        border: InputBorder.none,
        enabledBorder: InputBorder.none,
        focusedBorder: InputBorder.none,
        contentPadding: const EdgeInsets.symmetric(vertical: 10),
        hintText: recipients.isEmpty ? l10n.newChatSearchHint : null,
        hintStyle: theme.textTheme.bodyLarge?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
    );
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: controller.textFieldFocus.requestFocus,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 56),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 12, 8),
          // The field keeps its place in the tree whichever way "To:" is
          // laid out, so it keeps its focus as the first chip comes and the
          // last one goes.
          child: Row(
            spacing: 8,
            children: [
              if (recipients.isEmpty) label,
              Expanded(
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (recipients.isNotEmpty) label,
                      for (final person in recipients)
                        InputChip(
                          key: ValueKey(
                            'recipient-chip-${groupMemberKey(person)}',
                          ),
                          // Compact, so two typical names share a line at
                          // phone width: the avatar and the remove button
                          // take only their own size, without the chip's
                          // default boxes around them.
                          padding: const EdgeInsetsDirectional.only(
                            start: 4,
                            end: 2,
                          ),
                          labelPadding: const EdgeInsetsDirectional.only(
                            start: 6,
                            end: 2,
                          ),
                          avatarBoxConstraints: BoxConstraints.tight(
                            const Size.square(20),
                          ),
                          deleteIconBoxConstraints: BoxConstraints.tight(
                            const Size.square(18),
                          ),
                          visualDensity: VisualDensity.compact,
                          materialTapTargetSize:
                              MaterialTapTargetSize.shrinkWrap,
                          avatar: Avatar(
                            mxContent: person.avatar,
                            name: person.name,
                            size: 20,
                          ),
                          label: ConstrainedBox(
                            constraints: const BoxConstraints(
                              maxWidth: _chipLabelWidth,
                            ),
                            child: Text(
                              person.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          deleteButtonTooltipMessage: l10n.remove,
                          onDeleted: () => controller.removeRecipient(
                            groupMemberKey(person),
                          ),
                        ),
                      ConstrainedBox(
                        constraints: BoxConstraints(
                          minWidth: recipients.isEmpty ? double.infinity : 24,
                        ),
                        child: IntrinsicWidth(child: field),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// [person]'s picture as the chat list draws their chat: a group chat
/// without a picture of its own shows its members, from a merged contact's
/// send room, else from the chat's own; anyone else their photo in the
/// phone's address book, else their network picture ([NewChatPerson.avatar],
/// see `person_photo.dart`).
class NewChatPersonAvatar extends StatelessWidget {
  final NewChatPerson person;
  final double size;

  const NewChatPersonAvatar(
    this.person, {
    this.size = Avatar.defaultSize,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final chat = person.chat;
    final room = chat is ExistingChat
        ? chat.contact?.sendViaRoom ?? chat.room
        : null;
    return room != null && GroupAvatar.shows(room)
        ? GroupAvatar(room: room, name: person.name, size: size)
        : Avatar(
            mxContent: person.avatar,
            photo: person.group
                ? null
                : AddressBookPhotos.photoFor([
                    ...person.phones,
                    ...person.emails,
                  ]),
            name: person.name,
            size: size,
          );
  }
}

/// The header's network switcher, for a first person in the To field on
/// two or more networks: a [NetworkSwitcherChips], the selected network
/// the one the conversation is on. In a group, the networks that cannot
/// take everyone are faded, and a tap on one says why.
class ComposeNetworkSwitcher extends StatelessWidget {
  final NewPrivateChatController controller;

  const ComposeNetworkSwitcher(this.controller, {super.key});

  @override
  Widget build(BuildContext context) {
    final networks = controller.networks;
    return NetworkSwitcherChips(
      key: const ValueKey('compose-networks'),
      networks: [
        for (final network in networks)
          NetworkSwitcherOption(
            id: network.id,
            name: network.name,
            avatar: network.avatar,
            blockedReason: controller.networkBlockOf(network),
          ),
      ],
      selectedId: controller.selectedNetwork?.id,
      onPick: controller.sending ? null : controller.selectNetwork,
      onBlockedTap: (option) => controller.explainBlockedNetwork(
        networks.firstWhere((network) => network.id == option.id),
      ),
    );
  }
}

/// Under the To field, each network that failed to answer whether it
/// reaches someone in the To field, one line each naming the person and
/// the network with the bridge's reason and a retry button, so a failing
/// network never reads as one that does not know them. The lines hide while
/// a name is typed, so they do not read as about the search.
class ComposeNetworkCheckFailed extends StatelessWidget {
  final NewPrivateChatController controller;

  const ComposeNetworkCheckFailed(this.controller, {super.key});

  /// The longest name a line shows before it is cut short.
  static const int _nameLength = 24;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = L10n.of(context);
    final failed = controller.failedNetworks;
    if (failed.isEmpty || controller.controller.text.isNotEmpty) {
      return const SizedBox.shrink();
    }
    return Padding(
      key: const ValueKey('compose-check-failed'),
      padding: const EdgeInsets.fromLTRB(16, 0, 4, 4),
      child: Column(
        children: [
          for (final (:person, :bridge, :error) in failed)
            Row(
              key: ValueKey(
                'check-failed-${bridge.name}-${groupMemberKey(person)}',
              ),
              spacing: 8,
              children: [
                Avatar(
                  mxContent: controller.networkLogo(bridge),
                  name: bridge.displayName,
                  size: 20,
                  borderRadius: BorderRadius.circular(5),
                ),
                Expanded(
                  child: Text(
                    l10n.personOnNetworkCheckFailed(
                      person.name.length > _nameLength
                          ? '${person.name.substring(0, _nameLength - 1)}…'
                          : person.name,
                      bridge.displayName,
                      error,
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: theme.colorScheme.error,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: l10n.tryAgain,
                  icon: const Icon(Icons.refresh_outlined),
                  onPressed: () => controller.retryNetwork(person, bridge),
                ),
              ],
            ),
        ],
      ),
    );
  }
}

/// The compose screen's title while it makes a new group on a network
/// that takes a name: "New group chat", or the name once one is set, with
/// a pencil. A tap opens [showGroupNameDialog].
class GroupTitleButton extends StatelessWidget {
  final NewPrivateChatController controller;

  const GroupTitleButton(this.controller, {super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = L10n.of(context);
    return ListenableBuilder(
      listenable: controller.groupName,
      builder: (context, _) {
        final name = controller.groupName.text.trim();
        return InkWell(
          key: const ValueKey('group-title'),
          borderRadius: BorderRadius.circular(8),
          onTap: () => showGroupNameDialog(context, controller),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 8,
              children: [
                Flexible(
                  child: Text(
                    name.isEmpty ? l10n.newGroupChat : name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                Icon(
                  Icons.edit_outlined,
                  size: 18,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Asks for the new group's name and puts it in the controller's
/// `groupName`. Save stays off while the field is empty on a network that
/// needs a name; an empty name elsewhere leaves the group unnamed.
Future<void> showGroupNameDialog(
  BuildContext context,
  NewPrivateChatController controller,
) async {
  final name = await showDialog<String>(
    context: context,
    builder: (_) => _GroupNameDialog(
      initial: controller.groupName.text,
      required: controller.group.network?.type.nameRequired ?? false,
      rcsOnly: controller.group.network?.bridge.name == 'gmessages',
    ),
  );
  if (name != null) controller.groupName.text = name;
}

class _GroupNameDialog extends StatefulWidget {
  final String initial;
  final bool required;

  /// Whether to say that only an RCS group keeps the name.
  final bool rcsOnly;

  const _GroupNameDialog({
    required this.initial,
    required this.required,
    required this.rcsOnly,
  });

  @override
  State<_GroupNameDialog> createState() => _GroupNameDialogState();
}

class _GroupNameDialogState extends State<_GroupNameDialog> {
  late final TextEditingController _name = TextEditingController(
    text: widget.initial,
  );

  bool get _canSave => !widget.required || _name.text.trim().isNotEmpty;

  void _save() {
    if (_canSave) Navigator.of(context).pop(_name.text.trim());
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    return AlertDialog(
      title: Text(widget.required ? l10n.groupName : l10n.groupNameOptional),
      content: TextField(
        key: const ValueKey('group-name'),
        controller: _name,
        autofocus: true,
        textCapitalization: TextCapitalization.sentences,
        textInputAction: TextInputAction.done,
        onChanged: (_) => setState(() {}),
        onSubmitted: (_) => _save(),
        decoration: InputDecoration(
          labelText: l10n.name,
          helperText: widget.rcsOnly ? l10n.groupNameRcsOnly : null,
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.cancel),
        ),
        TextButton(
          key: const ValueKey('group-name-save'),
          onPressed: _canSave ? _save : null,
          child: Text(l10n.save),
        ),
      ],
    );
  }
}

/// The messages of a chat the user already has, read-only and newest at
/// the bottom, drawn with the chat's own bubbles: what the compose screen
/// shows above the composer for the people in its To field.
class ComposeConversation extends StatelessWidget {
  final ExistingChat chat;
  final NewChatDelivery delivery;

  /// Fewer messages than this in the cache asks the server for more once,
  /// so a short screen of history is not left half empty.
  static const int _fillCount = 20;

  const ComposeConversation({
    required this.chat,
    required this.delivery,
    super.key,
  });

  @override
  Widget build(BuildContext context) => ReadOnlyConversation(
    open: (onUpdate) => delivery.openTimeline(chat, onUpdate: onUpdate),
    fillCount: _fillCount,
    listKey: const ValueKey('compose-history'),
    failureLog: 'Unable to read the chat for the compose screen',
  );
}

/// The compose screen's composer, drawn as the chat's: a pill with the
/// staged files and forwarded messages of a share, the message field and
/// the send button at its end. Sending needs someone in the To field and
/// some text or something staged; it takes the colour of the network the
/// message goes out on. A long press on send offers iMessage's effects
/// where the message goes out on iMessage.
class ComposeBar extends StatelessWidget {
  final NewPrivateChatController controller;

  /// What the field says while empty, such as the network the message
  /// goes out on.
  final String hintText;

  const ComposeBar(this.controller, {required this.hintText, super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = L10n.of(context);
    // The send button takes the colour of the network the message goes
    // out on, as in a merged chat.
    final networkColor = AppSettings.networkBubbleColors.value
        ? controller.selectedNetwork?.color
        : null;
    final (sendBackground, sendForeground) = theme.ownBubbleColors(
      networkColor,
    );
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
        child: Material(
          clipBehavior: Clip.hardEdge,
          color: theme.colorScheme.surfaceContainer,
          borderRadius: BorderRadius.circular(ChatInputRow.height / 2),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ComposerAttachmentStrip(
                files: controller.stagedFiles,
                onRemove: controller.removeStagedFile,
                videoPoster: controller.widget.delivery.videoPoster,
              ),
              if (controller.stagedContents.isNotEmpty)
                _ForwardedRow(controller),
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  const SizedBox(width: 18),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: TextField(
                        key: const ValueKey('compose-message'),
                        controller: controller.messageController,
                        focusNode: controller.messageFocus,
                        minLines: 1,
                        maxLines: 8,
                        keyboardType: TextInputType.multiline,
                        textCapitalization: TextCapitalization.sentences,
                        textInputAction: PlatformInfos.isMobile
                            ? TextInputAction.newline
                            : null,
                        decoration: InputDecoration(
                          contentPadding: const EdgeInsets.only(
                            right: 6,
                            bottom: 15,
                            top: 15,
                          ),
                          isDense: true,
                          hintText: hintText,
                          hintMaxLines: 1,
                          border: InputBorder.none,
                          enabledBorder: InputBorder.none,
                          focusedBorder: InputBorder.none,
                          filled: false,
                        ),
                      ),
                    ),
                  ),
                  ListenableBuilder(
                    listenable: Listenable.merge([
                      controller.messageController,
                      controller.groupName,
                    ]),
                    builder: (context, _) {
                      final enabled = controller.canSend;
                      return Container(
                        height: ChatInputRow.height,
                        width: 48,
                        alignment: Alignment.center,
                        child: controller.sending
                            ? const SizedBox.square(
                                dimension: 24,
                                child: CircularProgressIndicator.adaptive(
                                  strokeWidth: 2,
                                ),
                              )
                            : IconButton(
                                key: const ValueKey('compose-send'),
                                tooltip: l10n.send,
                                onPressed: enabled ? controller.send : null,
                                onLongPress: enabled
                                    ? () => controller.onSendLongPress(
                                        sendBackground,
                                        sendForeground,
                                      )
                                    : null,
                                style: IconButton.styleFrom(
                                  fixedSize: const Size.square(40),
                                  minimumSize: const Size.square(40),
                                  padding: EdgeInsets.zero,
                                  backgroundColor: sendBackground,
                                  foregroundColor: sendForeground,
                                  disabledBackgroundColor: theme
                                      .colorScheme
                                      .onSurface
                                      .withAlpha(0x1f),
                                  disabledForegroundColor: theme
                                      .colorScheme
                                      .onSurface
                                      .withAlpha(0x61),
                                ),
                                icon: const Icon(Icons.send_outlined),
                              ),
                      );
                    },
                  ),
                  const SizedBox(width: 4),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The forwarded messages staged in the composer, with a button that takes
/// them out.
class _ForwardedRow extends StatelessWidget {
  final NewPrivateChatController controller;

  const _ForwardedRow(this.controller);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = L10n.of(context);
    return Padding(
      key: const ValueKey('compose-forwarded'),
      padding: const EdgeInsets.fromLTRB(18, 8, 4, 0),
      child: Row(
        spacing: 8,
        children: [
          Icon(
            Icons.forward_outlined,
            size: 20,
            color: theme.colorScheme.onSurfaceVariant,
          ),
          Expanded(
            child: Text(
              l10n.countForwardedMessages(controller.stagedContents.length),
              style: theme.textTheme.bodyMedium,
            ),
          ),
          IconButton(
            tooltip: l10n.remove,
            icon: const Icon(Icons.close_outlined, size: 20),
            onPressed: controller.removeStagedContents,
          ),
        ],
      ),
    );
  }
}
