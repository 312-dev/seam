// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:fluffychat/widgets/matrix.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

class PresenceBuilder extends StatefulWidget {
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
  State<PresenceBuilder> createState() => _PresenceBuilderState();
}

class _PresenceBuilderState extends State<PresenceBuilder> {
  CachedPresence? _presence;
  Client? _client;

  /// The fetch whose answer is still wanted.
  Object? _fetch;

  StreamSubscription<CachedPresence>? _sub;

  void _updatePresence(CachedPresence? presence) {
    if (!mounted) return;
    setState(() {
      _presence = presence;
    });
  }

  @override
  void initState() {
    super.initState();
    _subscribe(widget.client ?? Matrix.of(context).client);
  }

  @override
  void didUpdateWidget(covariant PresenceBuilder oldWidget) {
    super.didUpdateWidget(oldWidget);
    final client = widget.client ?? Matrix.of(context).client;
    if (widget.userId == oldWidget.userId && client == _client) return;
    _sub?.cancel();
    _sub = null;
    _presence = null;
    _fetch = null;
    _subscribe(client);
  }

  void _subscribe(Client client) {
    _client = client;
    final userId = widget.userId;
    if (userId == null) return;
    final fetch = _fetch = Object();
    _sub = client.onPresenceChanged.stream
        .where((presence) => presence.userid == userId)
        .listen((presence) {
          _fetch = null;
          _updatePresence(presence);
        });
    client.fetchCurrentPresence(userId).then((presence) {
      // Another user is followed by now, or the stream brought something
      // newer than what was asked for.
      if (!identical(_fetch, fetch)) return;
      _updatePresence(presence);
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _presence);
}
