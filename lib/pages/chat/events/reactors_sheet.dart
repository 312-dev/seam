// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:collection/collection.dart' show IterableExtension;
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/events/sender_user_builder.dart';
import 'package:fluffychat/utils/adaptive_bottom_sheet.dart';
import 'package:fluffychat/widgets/avatar.dart';
import 'package:fluffychat/widgets/mxc_image.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

/// The key (the emoji, or an `mxc://` URI for a custom emoji) of a reaction
/// event, or null when the event does not carry one.
String? reactionKeyOf(Event event) => event.content
    .tryGetMap<String, Object?>('m.relates_to')
    ?.tryGet<String>('key');

/// Whether the signed-in user sent [reaction]. The tint of a reaction chip
/// and the "You" row of the [ReactorsSheet] both follow this, so they never
/// disagree.
bool isOwnReaction(Event reaction) =>
    reaction.senderId == reaction.room.client.userID;

/// Every reaction of one key on a message: one event per reactor and room.
class ReactionGroup {
  final String key;
  final List<Event> events = [];

  ReactionGroup(this.key);

  /// How many reactions the chip counts.
  int get count => events.length;

  /// Whether the user is one of the reactors.
  bool get reacted => events.any(isOwnReaction);
}

/// The reactions to [event] grouped by key, in the order the chips show them.
List<ReactionGroup> reactionGroups(Event event, Timeline timeline) {
  final groups = <String, ReactionGroup>{};
  for (final reaction in event.aggregatedEvents(
    timeline,
    RelationshipTypes.reaction,
  )) {
    final key = reactionKeyOf(reaction);
    if (key == null) continue;
    (groups[key] ??= ReactionGroup(key)).events.add(reaction);
  }
  return groups.values.toList()..sort((a, b) => b.count - a.count > 0 ? 1 : -1);
}

/// Tells open [ReactorsSheet]s that their [Timeline] changed. The chat
/// screen owns the timeline's single update callback and calls [notify] from
/// it: a sheet lives in its own route, so the message rebuilding underneath
/// does not reach it.
class ReactionChanges extends ChangeNotifier {
  static final _all = Expando<ReactionChanges>();

  static ReactionChanges of(Timeline timeline) =>
      _all[timeline] ??= ReactionChanges();

  /// Tells the sheets listening to [timeline], if there are any.
  static void notify(Timeline? timeline) {
    if (timeline != null) _all[timeline]?.notifyListeners();
  }
}

/// A reaction as it is drawn on a chip and in the sheet: the emoji as text
/// (cut off past ten characters), or the image of a custom emoji.
class ReactionGlyph extends StatelessWidget {
  final String reactionKey;
  final double fontSize;
  final double imageSize;

  const ReactionGlyph(
    this.reactionKey, {
    super.key,
    this.fontSize = 14,
    this.imageSize = 20,
  });

  @override
  Widget build(BuildContext context) {
    if (reactionKey.startsWith('mxc://')) {
      return MxcImage(
        uri: Uri.parse(reactionKey),
        width: imageSize,
        height: imageSize,
        animated: false,
        isThumbnail: false,
      );
    }
    var renderKey = Characters(reactionKey);
    if (renderKey.length > 10) {
      renderKey = renderKey.getRange(0, 9) + Characters('…');
    }
    return Text(renderKey.toString(), style: TextStyle(fontSize: fontSize));
  }
}

/// Opens the sheet that lists who reacted to [event], on the tab of
/// [initialKey].
Future<void> showReactorsSheet({
  required BuildContext context,
  required Event event,
  required Timeline timeline,
  required String initialKey,
}) => showAdaptiveBottomSheet<void>(
  context: context,
  builder: (context) =>
      ReactorsSheet(event: event, timeline: timeline, initialKey: initialKey),
);

/// Who reacted to a message, as a bottom sheet (a dialog in a wide layout,
/// see showAdaptiveBottomSheet). A tab per reaction, behind one for all of
/// them, filters the rows; each row is a person and the emoji they used,
/// with the user's own first. The user's own rows are the only ones that do
/// anything: they remove the reaction.
///
/// It follows the timeline while open (see [ReactionChanges]), falls back to
/// the "All" tab when the reaction it shows disappears, and closes when no
/// reaction is left.
class ReactorsSheet extends StatefulWidget {
  final Event event;
  final Timeline timeline;

  /// The reaction whose tab opens first.
  final String initialKey;

  const ReactorsSheet({
    super.key,
    required this.event,
    required this.timeline,
    required this.initialKey,
  });

  @override
  State<ReactorsSheet> createState() => _ReactorsSheetState();
}

class _ReactorsSheetState extends State<ReactorsSheet> {
  late final ReactionChanges _changes = ReactionChanges.of(widget.timeline);

  /// The tab shown: a reaction key, or null for all of them.
  late String? _selected = widget.initialKey;

  final _selectedTab = GlobalKey();
  bool _closing = false;

  @override
  void initState() {
    super.initState();
    _changes.addListener(_onChanged);
    _revealSelectedTab();
  }

  @override
  void dispose() {
    _changes.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  void _select(String? key) {
    setState(() => _selected = key);
    _revealSelectedTab();
  }

  /// Scrolls the tab row so the selected tab is in view, as the tapped
  /// reaction's tab may be past the edge of a long row.
  void _revealSelectedTab() =>
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final tab = _selectedTab.currentContext;
        if (tab == null) return;
        Scrollable.ensureVisible(tab, alignment: 0.5, duration: Duration.zero);
      });

  void _close() {
    if (_closing) return;
    _closing = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final route = ModalRoute.of(context);
      if (route == null) return;
      // A route still on top of the sheet, such as a dialog, would take
      // the pop.
      if (route.isCurrent) {
        Navigator.of(context).pop();
      } else {
        route.navigator?.removeRoute(route);
      }
    });
  }

  /// Takes the user's [reaction] off at once and redacts it behind; if the
  /// server refuses, it comes back and a snack bar says so. One still being
  /// sent is only cancelled, which needs no server.
  Future<void> _remove(Event reaction) async {
    if (!reaction.status.isSent) return reaction.cancelSend();
    final messenger = ScaffoldMessenger.of(context);
    final failure = L10n.of(context).couldntRemoveReaction;
    final timeline = widget.timeline;
    void changed() {
      ReactionChanges.notify(timeline);
      timeline.onUpdate?.call();
    }

    timeline.removeAggregatedEvent(reaction);
    changed();
    try {
      await reaction.redactEvent();
    } catch (e, s) {
      Logs().w('Unable to remove the reaction', e, s);
      timeline.addAggregatedEvent(reaction);
      changed();
      messenger.showSnackBar(SnackBar(content: Text(failure)));
    }
  }

  Widget _tab({
    required Key key,
    required Widget label,
    required bool selected,
    required VoidCallback onSelected,
  }) => Padding(
    key: selected ? _selectedTab : null,
    padding: const EdgeInsetsDirectional.only(end: 8),
    child: ChoiceChip(
      key: key,
      showCheckmark: false,
      selected: selected,
      onSelected: (_) => onSelected(),
      label: label,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = L10n.of(context);
    final groups = reactionGroups(widget.event, widget.timeline);
    if (groups.isEmpty) {
      _close();
      return const SizedBox(height: 0);
    }
    if (_selected != null && groups.every((g) => g.key != _selected)) {
      _selected = null;
    }
    final total = groups.fold(0, (sum, group) => sum + group.count);
    final shown = _selected == null
        ? groups.expand((group) => group.events)
        : groups.firstWhere((group) => group.key == _selected).events;
    // The user's own reactions first, each group in the order it was sent.
    final rows = [
      ...shown.where(isOwnReaction),
      ...shown.whereNot(isOwnReaction),
    ];

    return SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!FluffyThemes.isColumnMode(context))
            Center(
              child: Container(
                key: const ValueKey('reactors-handle'),
                margin: const EdgeInsets.only(top: 12, bottom: 4),
                width: 32,
                height: 4,
                decoration: BoxDecoration(
                  color: theme.colorScheme.onSurfaceVariant.withAlpha(102),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
          Padding(
            padding: const EdgeInsets.only(top: 16, bottom: 8),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: Row(
                children: [
                  _tab(
                    key: const ValueKey('reactors-tab-all'),
                    selected: _selected == null,
                    onSelected: () => _select(null),
                    label: Text(l10n.reactorsAll(total)),
                  ),
                  for (final group in groups)
                    _tab(
                      key: ValueKey('reactors-tab-${group.key}'),
                      selected: _selected == group.key,
                      onSelected: () => _select(group.key),
                      label: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          ReactionGlyph(group.key),
                          const SizedBox(width: 4),
                          Text('${group.count}'),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
          Flexible(
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.only(bottom: 8),
              children: [
                for (final reaction in rows)
                  _ReactorTile(
                    key: ValueKey(
                      'reactor-${reaction.transactionId ?? reaction.eventId}',
                    ),
                    reaction: reaction,
                    onRemove: () => _remove(reaction),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// One person's reaction: their avatar and name, and the reaction itself at
/// the end. For the user's own, "You" and a hint, and tapping it removes
/// the reaction.
class _ReactorTile extends StatelessWidget {
  final Event reaction;
  final VoidCallback onRemove;

  const _ReactorTile({
    super.key,
    required this.reaction,
    required this.onRemove,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = L10n.of(context);
    final own = isOwnReaction(reaction);
    return SenderUserBuilder(
      event: reaction,
      builder: (context, fetchedUser) {
        final user = fetchedUser ?? reaction.senderFromMemoryOrFallback;
        final name = user.calcDisplayname();
        return ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 24),
          leading: Avatar(
            mxContent: user.avatarUrl,
            name: name,
            client: reaction.room.client,
            presenceUserId: reaction.senderId,
            size: 40,
          ),
          title: Text(
            own ? l10n.you : name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: own
              ? Text(
                  l10n.tapToRemove,
                  style: TextStyle(color: theme.colorScheme.primary),
                )
              : null,
          trailing: ReactionGlyph(
            reactionKeyOf(reaction) ?? '',
            fontSize: 24,
            imageSize: 28,
          ),
          onTap: own ? onRemove : null,
        );
      },
    );
  }
}
