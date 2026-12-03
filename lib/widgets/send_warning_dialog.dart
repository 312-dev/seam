// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/utils/send_warning/handles.dart';
import 'package:fluffychat/utils/send_warning/network_warning.dart';
import 'package:fluffychat/widgets/avatar.dart';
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

/// Stand-ins put into a localized string where a logo goes, so translators
/// keep the logo's place in the sentence. Private use characters, which no
/// translation or name holds.
const _mark0 = '';
const _mark1 = '';

/// [text] as spans, each of [marks]' keys in it replaced by its span.
List<InlineSpan> _withMarks(String text, Map<String, InlineSpan> marks) {
  final spans = <InlineSpan>[];
  final pattern = RegExp(marks.keys.map(RegExp.escape).join('|'));
  var start = 0;
  for (final match in pattern.allMatches(text)) {
    if (match.start > start) {
      spans.add(TextSpan(text: text.substring(start, match.start)));
    }
    spans.add(marks[match.group(0)]!);
    start = match.end;
  }
  if (start < text.length) spans.add(TextSpan(text: text.substring(start)));
  return spans;
}

/// [network]'s logo as the network pill draws it, set in a line of text.
WidgetSpan _logo(SendNetwork network, double size) => WidgetSpan(
  alignment: PlaceholderAlignment.middle,
  child: Avatar(
    mxContent: network.avatar,
    name: network.name,
    size: size,
    borderRadius: BorderRadius.circular(size / 4),
  ),
);

/// [network]'s logo followed by its name, kept on one line.
TextSpan _logoAndName(SendNetwork network, double size) =>
    TextSpan(children: [_logo(network, size), TextSpan(text: ' ${network.name}')]);

/// Asks before a message goes out on [warning]'s `ours` while [name] last
/// wrote on its `theirs`: "Send on [logo]?", with "Send on [their logo]",
/// "Send anyway" and "Don't show this again". Null when the dialog was
/// dismissed (Escape, Back, a tap outside): nothing is to be sent.
Future<SendWarningAnswer?> showNetworkWarning(
  BuildContext context, {
  required String name,
  required NetworkWarning warning,
}) {
  final l10n = L10n.of(context);
  final theirs = warning.theirs;
  final ours = warning.ours;
  return showDialog<SendWarningAnswer>(
    context: context,
    builder: (context) => SendWarningDialog(
      key: const ValueKey('send-warning-network'),
      titleLabel: l10n.sendOnNetworkQuestion(ours.name),
      title: _withMarks(l10n.sendOnNetworkQuestion(_mark0), {
        _mark0: _logo(ours, 24),
      }),
      bodyLabel: l10n.sendOnNetworkWarning(name, theirs.name, ours.name),
      body: _withMarks(l10n.sendOnNetworkWarning(name, _mark0, _mark1), {
        _mark0: _logoAndName(theirs, 18),
        _mark1: _logoAndName(ours, 18),
      }),
      primaryLabel: l10n.sendOnNetwork(theirs.name),
      primary: _withMarks(l10n.sendOnNetwork(_mark0), {
        _mark0: _logo(theirs, 20),
      }),
    ),
  );
}

/// Asks before a message goes out from [warning]'s `send` address while
/// [name] last wrote to its `addressed` one: "Send from your email?", with
/// "Send from phone number", "Send anyway" and "Don't show this again".
/// Two addresses of one kind are named instead ("Send from +1 404 •••• 12").
/// Null when the dialog was dismissed: nothing is to be sent.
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
  final title = sameKind
      ? l10n.sendFromAddressQuestion(send)
      : l10n.sendFromYourAddressQuestion(sendKind.name);
  final body = l10n.sendFromAddressWarning(
    name,
    addressedKind.name,
    addressed,
    send,
  );
  final primary = sameKind
      ? l10n.sendFromAddress(addressed)
      : l10n.sendFromAddressKind(addressedKind.name);
  return showDialog<SendWarningAnswer>(
    context: context,
    builder: (context) => SendWarningDialog(
      key: const ValueKey('send-warning-address'),
      titleLabel: title,
      title: [TextSpan(text: title)],
      bodyLabel: body,
      body: [TextSpan(text: body)],
      primaryLabel: primary,
      primary: [TextSpan(text: primary)],
    ),
  );
}

/// A send warning: a Material 3 basic dialog with [title], [body], a
/// "Don't show this again" checkbox, then "Send anyway" as a text button
/// and [primary] as the filled one. Title, body and button may hold
/// network logos; screen readers get the [titleLabel], [bodyLabel] and
/// [primaryLabel], which name them in words. Nothing is focused when it
/// opens, so the Enter that sent the message does not answer it.
class SendWarningDialog extends StatefulWidget {
  final List<InlineSpan> title;
  final String titleLabel;
  final List<InlineSpan> body;
  final String bodyLabel;
  final List<InlineSpan> primary;
  final String primaryLabel;

  const SendWarningDialog({
    required this.title,
    required this.titleLabel,
    required this.body,
    required this.bodyLabel,
    required this.primary,
    required this.primaryLabel,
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
      semanticLabel: widget.titleLabel,
      // Stacked when they do not fit side by side, the filled button on
      // top: Material puts the confirming action above the other.
      actionsOverflowDirection: VerticalDirection.up,
      actionsOverflowButtonSpacing: 8,
      title: Semantics(
        label: widget.titleLabel,
        excludeSemantics: true,
        child: Text.rich(TextSpan(children: widget.title)),
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            label: widget.bodyLabel,
            excludeSemantics: true,
            child: Text.rich(
              TextSpan(children: widget.body),
              style: bodyStyle,
            ),
          ),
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
          child: Semantics(
            label: widget.primaryLabel,
            excludeSemantics: true,
            child: Text.rich(TextSpan(children: widget.primary)),
          ),
        ),
      ],
    );
  }
}
