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

  /// Send where the message would have gone.
  sendAnyway,
}

class SendWarningAnswer {
  final SendWarningChoice choice;

  /// Whether "Don't show this again" was ticked.
  final bool dontShowAgain;

  const SendWarningAnswer(this.choice, {this.dontShowAgain = false});
}

/// Asks before a message goes out on [warning]'s `ours` while [name] last
/// wrote on its `theirs`: "Send on Google Messages?", with "Send on
/// iMessage", "Send anyway" and "Don't show this again". Null when the
/// dialog was dismissed (Escape, Back, a tap outside): nothing is to be
/// sent.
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
      title: l10n.sendOnNetworkQuestion(ours),
      body: l10n.sendOnNetworkWarning(name, theirs, ours),
      primary: l10n.sendOnNetwork(theirs),
    ),
  );
}

/// Asks before a message goes out from [warning]'s `send` address while
/// [name] last wrote to its `addressed` one: "Send from your email?", with
/// "Send from phone number", "Send anyway" and "Don't show this again".
/// Two addresses of one kind are named instead ("Send from +1 404 555
/// 0112"). Null when the dialog was dismissed: nothing is to be sent.
Future<SendWarningAnswer?> showAddressWarning(
  BuildContext context, {
  required String name,
  required AddressWarning warning,
}) {
  final l10n = L10n.of(context);
  final addressedKind = handleKindOf(warning.addressed) ?? HandleKind.email;
  final sendKind = handleKindOf(warning.send) ?? HandleKind.email;
  final addressed = displayHandle(warning.addressed);
  final send = displayHandle(warning.send);
  final sameKind = addressedKind == sendKind;
  return showDialog<SendWarningAnswer>(
    context: context,
    builder: (context) => SendWarningDialog(
      key: const ValueKey('send-warning-address'),
      title: sameKind
          ? l10n.sendFromAddressQuestion(send)
          : l10n.sendFromYourAddressQuestion(sendKind.name),
      body: l10n.sendFromAddressWarning(
        name,
        addressedKind.name,
        addressed,
        send,
      ),
      primary: sameKind
          ? l10n.sendFromAddress(addressed)
          : l10n.sendFromAddressKind(addressedKind.name),
    ),
  );
}

/// A send warning: a Material 3 basic dialog with [title], [body], a
/// "Don't show this again" checkbox, then "Send anyway" as a text button
/// and [primary] as the filled one, all plain text that names networks
/// and addresses in words. Nothing is focused when it opens, so the Enter
/// that sent the message does not answer it.
class SendWarningDialog extends StatefulWidget {
  final String title;
  final String body;
  final String primary;

  const SendWarningDialog({
    required this.title,
    required this.body,
    required this.primary,
    super.key,
  });

  @override
  State<SendWarningDialog> createState() => _SendWarningDialogState();
}

class _SendWarningDialogState extends State<SendWarningDialog> {
  bool _dontShowAgain = false;

  void _answer(SendWarningChoice choice) => Navigator.of(
    context,
  ).pop(SendWarningAnswer(choice, dontShowAgain: _dontShowAgain));

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final theme = Theme.of(context);
    final bodyStyle = theme.textTheme.bodyMedium?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    return AlertDialog(
      semanticLabel: widget.title,
      // Stacked when they do not fit side by side, the filled button on
      // top: Material puts the confirming action above the other.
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
              key: const ValueKey('send-warning-dont-show'),
              borderRadius: BorderRadius.circular(8),
              onTap: () => setState(() => _dontShowAgain = !_dontShowAgain),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: Row(
                  spacing: 10,
                  children: [
                    Checkbox(
                      value: _dontShowAgain,
                      onChanged: (value) =>
                          setState(() => _dontShowAgain = value ?? false),
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      visualDensity: const VisualDensity(
                        horizontal: VisualDensity.minimumDensity,
                        vertical: VisualDensity.minimumDensity,
                      ),
                    ),
                    Flexible(
                      child: Text(l10n.dontShowThisAgain, style: bodyStyle),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          key: const ValueKey('send-warning-anyway'),
          onPressed: () => _answer(SendWarningChoice.sendAnyway),
          child: Text(l10n.sendAnyway),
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
