// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/merged_network_menu.dart';
import 'package:fluffychat/utils/bridge_provisioning.dart';
import 'package:fluffychat/utils/new_chat/compose.dart';
import 'package:fluffychat/widgets/avatar.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:fluffychat/widgets/menu_row.dart';
import 'package:material_ui/material_ui.dart';

/// [network]'s logo, as the chat's network button and its menu show it.
Widget composeNetworkIcon(ComposeNetwork network, {double size = 20}) => Avatar(
  mxContent: network.avatar,
  name: network.name,
  size: size,
  borderRadius: BorderRadius.circular(size / 4),
);

/// The network a tap on a person's row in New Chat's results starts the
/// conversation on, at the end of every row of a person some network
/// reaches, one network or several, so the logos line up from row to row.
/// It looks like the chat's network button (ChatNetworkButton): an
/// extra-small tonal button (32 high, fully round) with the network's logo
/// (20) and a chevron (18), 10 from its start and 8 from its end, and no
/// name; a screen reader names the network. When there is another network
/// to pick or to ask again ([RowNetworks.hasOtherOptions]), a tap opens the
/// menu of the person's networks ([showNewChatNetworkMenu]): picking one
/// there starts the conversation on it ([onPick] with its
/// [ComposeNetwork.id]), and a network that failed to answer is asked again
/// ([onRetry]). While the menu is open the button takes the selected fill
/// and the chevron turns over. With nothing else to offer, the chevron is
/// drawn disabled, as a disabled icon button draws its icon, and the button
/// does not open. While networks are still being asked about the person
/// ([RowNetworks.checking]) a spinner takes the logo's place and the
/// chevron's space is kept empty, so nothing moves when they answer; the
/// button does not open until then.
class NewChatNetworkPill extends StatefulWidget {
  final RowNetworks networks;
  final void Function(String networkId) onPick;
  final void Function(BridgeInfo bridge) onRetry;

  const NewChatNetworkPill({
    required this.networks,
    required this.onPick,
    required this.onRetry,
    super.key,
  });

  static const height = 32.0;

  /// The size of the network's logo, and of the spinner's square.
  static const logoSize = 20.0;

  @override
  State<NewChatNetworkPill> createState() => _NewChatNetworkPillState();
}

class _NewChatNetworkPillState extends State<NewChatNetworkPill> {
  bool _open = false;

  Future<void> _openMenu() async {
    setState(() => _open = true);
    final picked = await showNewChatNetworkMenu(
      context,
      networks: widget.networks,
    );
    if (!mounted) return;
    setState(() => _open = false);
    switch (picked) {
      case null:
        return;
      case NetworkRetry(:final bridge):
        widget.onRetry(bridge);
      case NetworkPick(:final id):
        widget.onPick(id);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = L10n.of(context);
    final networks = widget.networks;
    final checking = networks.checking;
    final selected = checking
        ? null
        : networks.selected ?? networks.reachable.firstOrNull;
    final opens = selected != null && networks.hasOtherOptions;
    final colors = theme.colorScheme;
    final content = SizedBox(
      height: NewChatNetworkPill.height,
      child: Padding(
        padding: const EdgeInsetsDirectional.only(start: 10, end: 8),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 2,
          children: [
            SizedBox.square(
              key: const ValueKey('network-pill-logo'),
              dimension: NewChatNetworkPill.logoSize,
              child: selected != null
                  ? composeNetworkIcon(
                      selected,
                      size: NewChatNetworkPill.logoSize,
                    )
                  : const Center(
                      key: ValueKey('network-checking'),
                      child: SizedBox.square(
                        dimension: 16,
                        child: CircularProgressIndicator.adaptive(
                          strokeWidth: 2,
                        ),
                      ),
                    ),
            ),
            Opacity(
              opacity: selected == null ? 0 : 1,
              child: AnimatedRotation(
                turns: _open ? 0.5 : 0,
                duration: FluffyThemes.animationDuration,
                curve: FluffyThemes.animationCurve,
                child: Icon(
                  key: const ValueKey('network-pill-chevron'),
                  Icons.expand_more,
                  size: 18,
                  color: !opens
                      // A disabled icon button's icon (Material 3).
                      ? colors.onSurface.withValues(alpha: 0.38)
                      : _open
                      ? colors.onSecondaryContainer
                      : colors.onSurfaceVariant,
                ),
              ),
            ),
          ],
        ),
      ),
    );
    return Semantics(
      container: true,
      button: opens,
      label: selected == null
          ? l10n.checkingNetworks
          : opens
          ? l10n.networkPickerLabel(selected.name)
          : l10n.networkLabel(selected.name),
      excludeSemantics: true,
      onTap: opens ? _openMenu : null,
      child: Tooltip(
        message: selected?.name ?? l10n.checkingNetworks,
        child: Material(
          color: _open
              ? colors.secondaryContainer
              : colors.surfaceContainerHigh,
          shape: const StadiumBorder(),
          clipBehavior: Clip.antiAlias,
          // Nothing to open: no ripple, and no stop for the keyboard.
          child: opens ? InkWell(onTap: _openMenu, child: content) : content,
        ),
      ),
    );
  }
}

/// What [showNewChatNetworkMenu] returns: a network picked, or one to ask
/// again.
sealed class NetworkMenuChoice {
  const NetworkMenuChoice();
}

/// A network that reaches the person, by its [ComposeNetwork.id].
class NetworkPick extends NetworkMenuChoice {
  final String id;
  const NetworkPick(this.id);
}

/// A network that failed to answer, to be asked again.
class NetworkRetry extends NetworkMenuChoice {
  final BridgeInfo bridge;
  const NetworkRetry(this.bridge);
}

/// Opens the menu of a person's [networks] under [anchorContext]'s widget
/// (see [networkMenuPosition]), on the app's menu rows ([MenuRows]): each
/// network that reaches them as its logo and name on one line, the
/// selected one checked, most recent activity with them first
/// ([RowNetworks.reachable]); then the networks that do not reach them,
/// faded, "Not on" the network; and those that failed to answer, "Couldn't
/// check", which a tap asks again.
Future<NetworkMenuChoice?> showNewChatNetworkMenu(
  BuildContext anchorContext, {
  required RowNetworks networks,
}) {
  final l10n = L10n.of(anchorContext);
  final theme = Theme.of(anchorContext);
  final client = Matrix.of(anchorContext).client;
  final selectedId = networks.selected?.id;
  final menuHeight = MenuRows.menuHeight(
    networks.reachable.length,
    twoLineRows: networks.misses.length,
  );
  Widget logo(BridgeInfo bridge) => Avatar(
    mxContent: bridgeLogo(client, bridge),
    name: bridge.displayName,
    size: MenuRows.iconSize,
    borderRadius: BorderRadius.circular(MenuRows.iconSize / 4),
  );
  return showMenu<NetworkMenuChoice>(
    context: anchorContext,
    requestFocus: false,
    position: networkMenuPosition(anchorContext, menuHeight),
    constraints: const BoxConstraints(minWidth: 112, maxWidth: 280),
    items: [
      for (final network in networks.reachable)
        PopupMenuItem(
          key: ValueKey('network-menu-${network.id}'),
          value: NetworkPick(network.id),
          height: MenuRows.height,
          padding: MenuRows.padding,
          child: MenuRowContent(
            label: network.name,
            leading: composeNetworkIcon(network, size: MenuRows.iconSize),
            // Keeps every row the same width whether or not it is checked.
            trailing: SizedBox(
              width: 24,
              child: network.id == selectedId
                  ? Icon(
                      Icons.check,
                      size: 20,
                      color: theme.colorScheme.primary,
                    )
                  : null,
            ),
          ),
        ),
      for (final miss in networks.misses)
        PopupMenuItem(
          key: ValueKey('network-menu-miss-${miss.bridge.name}'),
          value: miss.error == null ? null : NetworkRetry(miss.bridge),
          enabled: miss.error != null,
          height: MenuRows.twoLineHeight,
          padding: MenuRows.padding,
          child: MenuRowContent(
            label: miss.bridge.displayName,
            leading: Opacity(
              opacity: miss.error == null ? 0.38 : 1,
              child: logo(miss.bridge),
            ),
            subtitle: miss.error == null
                ? l10n.notOnNetwork(miss.bridge.displayName)
                : l10n.couldNotCheck,
            trailing: SizedBox(
              width: 24,
              child: miss.error == null
                  ? null
                  : Tooltip(
                      message: l10n.tryAgain,
                      child: const Icon(Icons.refresh_outlined, size: 20),
                    ),
            ),
          ),
        ),
    ],
  );
}
