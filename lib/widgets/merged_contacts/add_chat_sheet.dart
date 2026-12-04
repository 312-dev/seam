// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:math';

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/utils/adaptive_bottom_sheet.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/matrix_locals.dart';
import 'package:fluffychat/utils/merged_contacts/join_rules.dart';
import 'package:fluffychat/utils/merged_contacts/merged_contact.dart';
import 'package:fluffychat/utils/merged_contacts/networks.dart';
import 'package:fluffychat/utils/merged_contacts/store.dart';
import 'package:fluffychat/utils/merged_contacts/suggester.dart';
import 'package:fluffychat/utils/merged_contacts/suggestion_service.dart';
import 'package:fluffychat/utils/room_kind.dart';
import 'package:fluffychat/widgets/avatar.dart';
import 'package:fluffychat/widgets/future_loading_dialog.dart';
import 'package:fluffychat/widgets/group_avatar.dart';
import 'package:fluffychat/widgets/merged_contacts/join_chat_dialog.dart';
import 'package:fluffychat/widgets/merged_contacts/network_badges.dart';
import 'package:fluffychat/widgets/merged_contacts/unmerge_question.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

/// Lets the user pick a chat to join to the conversation [room] is part of:
/// a suggested one ([ChatJoinRules.suggestions]: the same number or name,
/// or for a group, people in common), or any other found by search. Asks
/// first where the pair calls for it (see [JoinPlan.needsConfirmation]).
/// Returns what to join, or null when cancelled.
///
/// A merged contact whose chats cannot all join is greyed with the reason,
/// and tapping it offers to unmerge it: once unmerged, the search lists its
/// chats one by one, each joining or greyed by the usual rules. A single
/// chat that cannot join is greyed and does nothing.
Future<JoinPlan?> showAddChatSheet(BuildContext context, Room room) =>
    showAdaptiveBottomSheet<JoinPlan>(
      context: context,
      showDragHandle: true,
      builder: (context) => _AddChatSheet(room),
    );

class _AddChatSheet extends StatefulWidget {
  final Room room;

  const _AddChatSheet(this.room);

  @override
  State<_AddChatSheet> createState() => _AddChatSheetState();
}

/// A chat as the search lists it, with what it is found by.
class _Entry {
  final JoinPlan plan;

  /// Names, user IDs and email addresses in lower case, a line each.
  final String text;

  /// The digits of the phone numbers, a line each.
  final String digits;

  _Entry(this.plan, MatrixLocals locals)
    : text = [
        if (plan.from case final MergedContact contact)
          contact.displayName(locals),
        for (final room in plan.incoming) ...[
          room.chatDisplayname(locals),
          ?room.oneToOnePartnerId,
          for (final identifier in MergeSuggestionService.forClient(
            room.client,
          ).identifiersOf(room))
            identifier.value,
        ],
      ].join('\n').toLowerCase(),
      digits = [
        for (final room in plan.incoming)
          ?MergeSuggestionService.forClient(
            room.client,
          ).phoneOf(room)?.value.substring(1),
      ].join('\n');

  static final _phoneQuery = RegExp(r'^[\d\s()+./-]+$');
  static final _nonDigit = RegExp(r'\D');

  /// Whether a search for [query] (lower case) finds the chat. A number is
  /// found however it is written.
  bool matches(String query) {
    if (text.contains(query)) return true;
    if (!_phoneQuery.hasMatch(query)) return false;
    final wanted = query.replaceAll(_nonDigit, '');
    return wanted.isNotEmpty && digits.contains(wanted);
  }
}

class _AddChatSheetState extends State<_AddChatSheet> {
  final _query = TextEditingController();
  late final MergedContactsStore _store = MergedContactsStore.forClient(
    widget.room.client,
  );
  late ChatJoinRules _rules = ChatJoinRules.of(widget.room);
  List<({JoinPlan plan, bool byPeople})>? _suggested;

  /// The chats to search, gathered at the first keystroke.
  List<_Entry>? _entries;
  bool _picking = false;

  @override
  void initState() {
    super.initState();
    _store.revision.addListener(_reload);
  }

  @override
  void dispose() {
    _store.revision.removeListener(_reload);
    _query.dispose();
    super.dispose();
  }

  void _reload() {
    if (!mounted) return;
    setState(() {
      _rules = ChatJoinRules.of(widget.room);
      _suggested = null;
      _entries = null;
    });
  }

  Future<void> _pick(JoinPlan shown) async {
    // A second press while the first is being dealt with would close the
    // page below the sheet, or ask twice.
    if (_picking) return;
    _picking = true;
    // What is listed may be older than the last sync.
    final rules = ChatJoinRules.of(widget.room);
    final plan = rules.planFor(shown.incoming.first);
    if (plan == null || plan.obstacle != null) {
      _picking = false;
      _reload();
      return;
    }
    if (plan.needsConfirmation) {
      final confirmed = await showJoinChatDialog(context, plan, rules.spaces);
      if (!mounted) return;
      if (!confirmed) {
        _picking = false;
        return;
      }
    }
    Navigator.of(context).pop(plan);
  }

  /// Unmerges [contact], once the user agrees, so that its chats can be
  /// picked one by one. The store's change lists them again (see
  /// [_reload]).
  Future<void> _unmergeToPick(MergedContact contact) async {
    if (_picking) return;
    _picking = true;
    try {
      if (!await askUnmerge(context, contact) || !mounted) return;
      await showFutureLoadingDialog(
        context: context,
        future: () => _store.unmerge(contact.id),
      );
    } finally {
      _picking = false;
    }
  }

  static String _networks(
    JoinPlan plan,
    Map<String, Room> spaces,
    MatrixLocals locals,
  ) => {
    for (final room in plan.incoming)
      networkName(room, spaces[room.id], locals),
  }.join(', ');

  /// How an English article goes before [network]: the networks spelled out
  /// letter by letter sound like their first letter.
  static final _takesAn = RegExp(r'^(?:[aeio]|xbox|sms|rcs)');

  String _obstacle(JoinPlan plan, String name, L10n l10n, MatrixLocals locals) {
    final network = plan.obstacleNetwork!.chatDisplayname(locals);
    if (plan.obstacle == JoinObstacle.networkTwice) {
      return l10n.hasTwoNetworkChats(network);
    }
    return l10n.alreadyHasNetworkChat(
      !_rules.isGroup && isContactName(name)
          ? name.trim().split(RegExp(r'\s+')).first
          : name,
      _takesAn.hasMatch(network.toLowerCase()) ? 'an' : 'a',
      network,
    );
  }

  /// The avatar of [plan]'s row: a group without a picture shows its
  /// members ([GroupAvatar]), as in the chat list, else the picture or
  /// initials of [title]. Its networks are always in the bottom right
  /// corner, even with the chat list's network badges turned off, as which
  /// network a chat is on is what this sheet is about. [background] is
  /// the sheet's colour, which the badge is outlined in.
  Widget _avatar(JoinPlan plan, String title, Color background) {
    final contact = plan.from;
    final room = contact?.sendViaRoom ?? plan.incoming.first;
    const size = 48.0;
    return SizedBox.square(
      dimension: size,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          GroupAvatar.shows(room)
              ? GroupAvatar(room: room, name: title, size: size)
              : Avatar(
                  name: title,
                  mxContent: contact?.avatar ?? room.chatAvatar,
                  size: size,
                ),
          Positioned(
            right: -4,
            bottom: -4,
            child: NetworkBadges(
              networks: [
                for (final room in plan.incoming) _rules.spaces[room.id],
              ],
              size: size * 0.42,
              outlineColor: background,
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final theme = Theme.of(context);
    final locals = MatrixLocals(l10n);
    final name =
        _rules.into?.displayName(locals) ?? widget.room.chatDisplayname(locals);
    final query = _query.text.trim().toLowerCase();

    // As adaptive_bottom_sheet.dart shows the sheet: a dialog in a wide
    // window, else a modal bottom sheet.
    final background = FluffyThemes.isColumnMode(context)
        ? theme.scaffoldBackgroundColor
        : theme.bottomSheetTheme.modalBackgroundColor ??
              theme.bottomSheetTheme.backgroundColor ??
              theme.colorScheme.surfaceContainerLow;
    final List<JoinPlan> plans;
    final byPeople = <JoinPlan>{};
    if (query.isEmpty) {
      final suggested = _suggested ??= _rules.suggestions();
      plans = [for (final s in suggested) s.plan];
      byPeople.addAll([
        for (final s in suggested)
          if (s.byPeople) s.plan,
      ]);
    } else {
      final entries = _entries ??= [
        for (final plan in _rules.plans()) _Entry(plan, locals),
      ];
      plans = [
        for (final entry in entries)
          if (entry.matches(query)) entry.plan,
      ];
    }

    Widget row(JoinPlan plan) {
      final contact = plan.from;
      final room = plan.incoming.first;
      final title =
          contact?.displayName(locals) ?? room.chatDisplayname(locals);
      final networks = _networks(plan, _rules.spaces, locals);
      final blocked = plan.obstacle != null;
      final unmergeable = blocked ? contact : null;
      final tile = ListTile(
        key: ValueKey('join-${room.id}'),
        enabled: !blocked || unmergeable != null,
        onTap: unmergeable == null ? null : () => _unmergeToPick(unmergeable),
        minTileHeight: 72,
        horizontalTitleGap: 16,
        contentPadding: const EdgeInsets.symmetric(horizontal: 24),
        leading: _avatar(plan, title, background),
        title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
        // A group suggested for the people it shares has no line under its
        // name: its network is in the avatar's corner.
        subtitle: !blocked && query.isEmpty && byPeople.contains(plan)
            ? null
            : Text(
                blocked
                    ? _obstacle(plan, name, l10n, locals)
                    : query.isNotEmpty
                    ? networks
                    : _rules.isGroup
                    ? l10n.networkSameName(networks)
                    : l10n.networkSameNumber(networks),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
        titleTextStyle: theme.textTheme.bodyLarge?.copyWith(
          color: theme.colorScheme.onSurface,
        ),
        subtitleTextStyle: theme.textTheme.bodyMedium?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
        trailing: blocked
            ? null
            : FilledButton.tonal(
                onPressed: () => _pick(plan),
                child: Text(l10n.addChat),
              ),
      );
      return blocked ? Opacity(opacity: 0.45, child: tile) : tile;
    }

    return Padding(
      padding: EdgeInsets.only(
        top: FluffyThemes.isColumnMode(context) ? 24 : 0,
        bottom: max(
          MediaQuery.viewInsetsOf(context).bottom,
          MediaQuery.paddingOf(context).bottom,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 4),
            child: Text(
              l10n.addChatToNamed(name),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleMedium,
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 8, 24, 12),
            child: SearchBar(
              controller: _query,
              hintText: l10n.searchAllChats,
              textInputAction: TextInputAction.search,
              onChanged: (_) => setState(() {}),
              elevation: const WidgetStatePropertyAll(0),
              backgroundColor: WidgetStatePropertyAll(
                theme.colorScheme.surfaceContainerHighest,
              ),
              constraints: const BoxConstraints(minHeight: 48, maxHeight: 48),
              padding: const WidgetStatePropertyAll(
                EdgeInsets.only(left: 16, right: 4),
              ),
              leading: const Icon(Icons.search_outlined, size: 20),
              trailing: [
                if (_query.text.isNotEmpty)
                  IconButton(
                    tooltip: l10n.clear,
                    icon: const Icon(Icons.close_rounded, size: 20),
                    onPressed: () => setState(_query.clear),
                  ),
              ],
            ),
          ),
          if (plans.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 8, 24, 4),
              child: Text(
                query.isEmpty ? l10n.suggestedChats : l10n.allChats,
                style: theme.textTheme.titleSmall?.copyWith(
                  color: theme.colorScheme.primary,
                ),
              ),
            ),
          Expanded(
            child: plans.isEmpty
                ? Padding(
                    padding: const EdgeInsets.fromLTRB(24, 8, 24, 0),
                    child: Text(
                      query.isEmpty ? l10n.noSuggestedChats : l10n.noChatsMatch,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  )
                : ListView.builder(
                    padding: EdgeInsets.zero,
                    itemCount: plans.length,
                    itemBuilder: (context, i) => row(plans[i]),
                  ),
          ),
        ],
      ),
    );
  }
}
