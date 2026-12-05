// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:fluffychat/utils/optimistic.dart';
import 'package:fluffychat/utils/stream_extension.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

/// Rebuilds [builder] whenever a sync of [client] touches a room, at most once
/// per second, whenever a quick action changes a room or is put back
/// ([Optimistic.changes], at once), and whenever this widget itself is
/// rebuilt.
///
/// The rate-limited stream is created once per client and kept in the State.
/// Handing a StreamBuilder a stream built inside `build` would subscribe a
/// fresh rate limiter on every parent rebuild, so the one-second throttle
/// would never hold.
class RoomUpdatesBuilder extends StatefulWidget {
  final Client client;
  final WidgetBuilder builder;

  /// Called right before each rebuild that a sync caused, and not before a
  /// rebuild that came from the parent.
  final VoidCallback? onUpdate;

  /// Called with every sync that touches a room, ahead of the rate limit,
  /// so a listener can collect what changed between two rebuilds.
  final void Function(SyncUpdate sync)? onSync;

  const RoomUpdatesBuilder({
    required this.client,
    required this.builder,
    this.onUpdate,
    this.onSync,
    super.key,
  });

  @override
  State<RoomUpdatesBuilder> createState() => _RoomUpdatesBuilderState();
}

class _RoomUpdatesBuilderState extends State<RoomUpdatesBuilder> {
  StreamSubscription<bool>? _subscription;
  StreamSubscription<void>? _quickActions;

  void _subscribe() {
    _subscription?.cancel();
    _subscription = widget.client.onSync.stream
        .where((s) {
          if (!s.hasRoomUpdate) return false;
          widget.onSync?.call(s);
          return true;
        })
        .rateLimit(const Duration(seconds: 1))
        .listen((_) {
          if (!mounted) return;
          widget.onUpdate?.call();
          setState(() {});
        });
  }

  @override
  void initState() {
    super.initState();
    _subscribe();
    _quickActions = Optimistic.changes.listen((_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void didUpdateWidget(covariant RoomUpdatesBuilder oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.client != widget.client) _subscribe();
  }

  @override
  void dispose() {
    _subscription?.cancel();
    _quickActions?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context);
}
