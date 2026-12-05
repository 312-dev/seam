// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/events/timeline_entry.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

/// The messages of a chat, read-only and newest at the bottom, drawn with
/// the chat's own entries ([TimelineEntry]): the same events, bubbles and
/// colours, folded runs of system events and date separators, with no
/// reader to select, reply to or mark anything. Opening the
/// timeline sends nothing: no read marker or receipt moves while it is
/// shown.
///
/// The compose screen shows one above its composer, and the chat list's
/// peek (see `showChatPeek`) shows one in its card.
class ReadOnlyConversation extends StatefulWidget {
  /// Opens the timeline to show, calling `onUpdate` when it changes: a
  /// room's own, or a merged contact's `MergedTimeline`.
  final Future<Timeline> Function(void Function() onUpdate) open;

  /// With fewer messages than this in the cache the server is asked for
  /// more, once. Zero shows what is cached and asks for nothing.
  final int fillCount;

  /// A key for the list, for tests to find it by.
  final Key? listKey;

  /// Padding around the messages inside the list.
  final EdgeInsetsGeometry padding;

  /// What a failed read logs, naming the screen.
  final String failureLog;

  /// Whether a drag scrolls the messages. Without it the newest that fit
  /// show, and drags are left to what holds the list.
  final bool scrollable;

  /// Whether a tap unfolds a folded run of system events, as in the chat.
  /// Without it taps are left to what holds the list.
  final bool unfoldGroups;

  const ReadOnlyConversation({
    required this.open,
    this.fillCount = 0,
    this.listKey,
    this.padding = const EdgeInsets.symmetric(vertical: 8),
    this.failureLog = 'Unable to read the chat',
    this.scrollable = true,
    this.unfoldGroups = true,
    super.key,
  });

  @override
  State<ReadOnlyConversation> createState() => _ReadOnlyConversationState();
}

class _ReadOnlyConversationState extends State<ReadOnlyConversation> {
  final ScrollController _scrollController = ScrollController();
  Timeline? _timeline;
  bool _failed = false;

  /// The runs of system events unfolded, by their oldest event's ID.
  final Set<String> _expandedGroups = {};

  @override
  void initState() {
    super.initState();
    _open();
  }

  Future<void> _open() async {
    try {
      final timeline = await widget.open(_update);
      if (!mounted) {
        timeline.cancelSubscriptions();
        return;
      }
      setState(() => _timeline = timeline);
      final entries = TimelineEntries.of(timeline);
      if (entries.events.length < widget.fillCount &&
          !entries.earlierDeleted &&
          timeline.canRequestHistory) {
        await timeline.requestHistory();
      }
    } catch (e, s) {
      Logs().w(widget.failureLog, e, s);
      if (mounted) setState(() => _failed = true);
    }
  }

  void _update() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _timeline?.cancelSubscriptions();
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final timeline = _timeline;
    if (timeline == null) {
      return _failed
          ? const SizedBox.shrink()
          : const Center(child: CircularProgressIndicator.adaptive());
    }
    final entries = TimelineEntries.of(timeline);
    if (entries.events.isEmpty) {
      return ConversationEmptyHistory(text: L10n.of(context).noMessagesYet);
    }
    // The chat's own entries, without a reader to act on them.
    return ListView.builder(
      key: widget.listKey,
      controller: _scrollController,
      physics: widget.scrollable ? null : const NeverScrollableScrollPhysics(),
      reverse: true,
      padding: widget.padding,
      itemCount: entries.events.length,
      itemBuilder: (context, i) => TimelineEntry(
        key: ValueKey(TimelineEntries.keyOf(entries.events[i])),
        entries: entries,
        index: i,
        expandedStateGroups: _expandedGroups,
        unfoldGroups: widget.unfoldGroups,
      ),
    );
  }
}

/// The quiet line in the middle of an empty conversation.
class ConversationEmptyHistory extends StatelessWidget {
  final String text;

  const ConversationEmptyHistory({required this.text, super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Text(
          text,
          textAlign: TextAlign.center,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}
