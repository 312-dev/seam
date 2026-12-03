// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/utils/send_warning/handles.dart';
import 'package:fluffychat/utils/send_warning/network_warning.dart';
import 'package:material_ui/material_ui.dart';

/// What the user answered a send warning with.
enum SendWarningChoice {
  /// The filled button: send where the other person reached the user.
  switchTarget,

  /// Send where the message would have gone, as chosen on purpose.
  sendAsIs,
}

class SendWarningAnswer {
  final SendWarningChoice choice;

  /// Whether "Don't ask again" was ticked.
  final bool dontAskAgain;

  const SendWarningAnswer(this.choice, {this.dontAskAgain = false});
}

/// Asks before a message goes out on [warning]'s `ours` while [name] last
/// wrote on its `theirs`: "Send with Google Messages?", "Sal's last message
/// came from iMessage.", with "Send with iMessage", "Send with Google
/// Messages", Cancel and "Don't ask again". Null when the user cancelled
/// or dismissed it (Escape, Back, a tap outside): nothing is to be sent.
Future<SendWarningAnswer?> showNetworkWarning(
  BuildContext context, {
  required String name,
  required NetworkWarning warning,
}) {
  final l10n = L10n.of(context);
  final theirs = warning.theirs.name;
  final ours = warning.ours.name;
  return showDialog<SendWarningAnswer>(
    context: context,
    builder: (context) => SendWarningDialog(
      key: const ValueKey('send-warning-network'),
      title: l10n.sendWithNetworkQuestion(ours),
      body: l10n.lastMessageCameFrom(name, theirs),
      primary: l10n.sendWithNetwork(theirs),
      secondary: l10n.sendWithNetwork(ours),
    ),
  );
}

/// Asks before a message goes out from [warning]'s `send` address while
/// [name] last wrote to its `addressed` one: "Different address", "Sal
/// messaged you at (404) 555-0112, but this reply would come from
/// gray@example.com.", with "Use (404) 555-0112", "Use gray@example.com",
/// Cancel and "Don't ask again". Null when the user cancelled or dismissed
/// it: nothing is to be sent.
Future<SendWarningAnswer?> showAddressWarning(
  BuildContext context, {
  required String name,
  required AddressWarning warning,
}) {
  final l10n = L10n.of(context);
  final addressed = displayHandle(warning.addressed);
  final send = displayHandle(warning.send);
  return showDialog<SendWarningAnswer>(
    context: context,
    builder: (context) => SendWarningDialog(
      key: const ValueKey('send-warning-address'),
      title: l10n.differentAddress,
      body: l10n.differentAddressWarning(name, addressed, send),
      primary: l10n.useAddress(addressed),
      secondary: l10n.useAddress(send),
    ),
  );
}

/// A send warning: a Material 3 basic dialog with [title], [body] and a
/// "Don't ask again" checkbox, then three buttons: [primary], filled, sends
/// where the other person reached the user; [secondary] sends as it would
/// have gone; Cancel sends nothing. Side by side they read Cancel,
/// [secondary], [primary], the confirming action at the trailing edge;
/// stacked, [primary] is on top and Cancel last. All plain text, naming
/// networks and addresses in words. Nothing is focused when it opens, so
/// the Enter that sent the message does not answer it.
class SendWarningDialog extends StatefulWidget {
  final String title;
  final String body;
  final String primary;
  final String secondary;

  const SendWarningDialog({
    required this.title,
    required this.body,
    required this.primary,
    required this.secondary,
    super.key,
  });

  @override
  State<SendWarningDialog> createState() => _SendWarningDialogState();
}

class _SendWarningDialogState extends State<SendWarningDialog> {
  bool _dontAskAgain = false;

  void _answer(SendWarningChoice choice) => Navigator.of(
    context,
  ).pop(SendWarningAnswer(choice, dontAskAgain: _dontAskAgain));

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final theme = Theme.of(context);
    final bodyStyle = theme.textTheme.bodyMedium?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    return AlertDialog(
      semanticLabel: widget.title,
      // Stacked when they do not fit side by side, in reverse: the filled
      // button on top, as Material puts the confirming action above the
      // others, and Cancel last.
      actionsOverflowDirection: VerticalDirection.up,
      actionsOverflowButtonSpacing: 8,
      title: Text(widget.title),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(widget.body, style: bodyStyle),
          const SizedBox(height: 12),
          MergeSemantics(
            child: InkWell(
              key: const ValueKey('send-warning-dont-ask'),
              borderRadius: BorderRadius.circular(8),
              onTap: () => setState(() => _dontAskAgain = !_dontAskAgain),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: Row(
                  spacing: 10,
                  children: [
                    Checkbox(
                      value: _dontAskAgain,
                      onChanged: (value) =>
                          setState(() => _dontAskAgain = value ?? false),
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      visualDensity: const VisualDensity(
                        horizontal: VisualDensity.minimumDensity,
                        vertical: VisualDensity.minimumDensity,
                      ),
                    ),
                    Flexible(child: Text(l10n.dontAskAgain, style: bodyStyle)),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          key: const ValueKey('send-warning-cancel'),
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.cancel),
        ),
        TextButton(
          key: const ValueKey('send-warning-as-is'),
          onPressed: () => _answer(SendWarningChoice.sendAsIs),
          child: Text(widget.secondary),
        ),
        FilledButton(
          key: const ValueKey('send-warning-switch'),
          onPressed: () => _answer(SendWarningChoice.switchTarget),
          child: Text(widget.primary),
        ),
      ],
    );
  }
}
