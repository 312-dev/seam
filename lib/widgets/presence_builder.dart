// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:fluffychat/utils/online_status.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

/// The presence of one user, or null while it is not known.
class PresenceBuilder extends StatelessWidget {
  final Widget Function(BuildContext context, CachedPresence? presence) builder;
  final String? userId;
  final Client? client;

  const PresenceBuilder({
    required this.builder,
    this.userId,
    this.client,
    super.key,
  });

  @override
  Widget build(BuildContext context) => PresencesBuilder(
    userIds: {?userId},
    client: client,
    builder: (context, presences) => builder(context, presences[userId]),
  );
}

/// The presences of [userIds] by user ID, without those not known yet. Each
/// user is fetched once and then followed. [userIds] may change: users in
/// both sets keep their presence. Nobody is followed, and nothing known,
/// while online status is off in the settings.
class PresencesBuilder extends StatefulWidget {
  final Widget Function(
    BuildContext context,
    Map<String, CachedPresence> presences,
  )
  builder;
  final Set<String> userIds;
  final Client? client;

  const PresencesBuilder({
    required this.builder,
    required this.userIds,
    this.client,
    super.key,
  });

  @override
  State<PresencesBuilder> createState() => _PresencesBuilderState();
}

class _PresencesBuilderState extends State<PresencesBuilder> {
  final Map<String, CachedPresence> _presences = {};
  Client? _client;
  Set<String> _followed = const {};

  /// The fetches whose answer is still wanted, by user ID.
  final Map<String, Object> _fetches = {};

  StreamSubscription<CachedPresence>? _sub;

  @override
  void initState() {
    super.initState();
    OnlineStatus.changes.addListener(_onSetting);
    _follow();
  }

  void _onSetting() => setState(_follow);

  @override
  void didUpdateWidget(covariant PresencesBuilder oldWidget) {
    super.didUpdateWidget(oldWidget);
    _follow();
  }

  /// Follows the users asked for now, and nobody else.
  void _follow() {
    final client = widget.client ?? Matrix.of(context).client;
    if (client != _client) {
      _drop();
      _client = client;
    }
    final users = {if (OnlineStatus.isEnabled) ...widget.userIds};
    if (setEquals(users, _followed)) return;
    final added = users.difference(_followed);
    _followed = users;
    _presences.removeWhere((user, _) => !users.contains(user));
    _fetches.removeWhere((user, _) => !users.contains(user));
    if (users.isEmpty) return _drop();
    _sub ??= client.onPresenceChanged.stream
        .where((presence) => _followed.contains(presence.userid))
        .listen((presence) {
          _fetches.remove(presence.userid);
          setState(() => _presences[presence.userid] = presence);
        });
    for (final user in added) {
      final fetch = _fetches[user] = Object();
      client.fetchCurrentPresence(user).then((presence) {
        // The user is not followed anymore, or was asked for again, or the
        // stream brought something newer than what was asked for.
        if (!mounted || !identical(_fetches[user], fetch)) return;
        _fetches.remove(user);
        setState(() => _presences[user] = presence);
      });
    }
  }

  void _drop() {
    _sub?.cancel();
    _sub = null;
    _followed = const {};
    _presences.clear();
    _fetches.clear();
  }

  @override
  void dispose() {
    OnlineStatus.changes.removeListener(_onSetting);
    _drop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      widget.builder(context, Map.unmodifiable(_presences));
}
