// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';

import 'package:fluffychat/utils/composer_mentions.dart';
import 'package:material_ui/material_ui.dart';

/// The composer's text with the mentions picked into it from the
/// suggestions, each bound to its member's user ID and drawn in the theme's
/// accent colour, bold.
///
/// Every change to the text, whatever made it (a soft keyboard, which
/// changes the text rather than sending key events, a hardware key,
/// autocorrect, an input method's composing text, paste, cut or code), moves
/// the mentions after it along. A change inside a mention ends it, keeping
/// the text, with two exceptions, as iMessage deletes a mention: one
/// character deleted at its end (Backspace) takes its last word, keeping
/// the rest a mention, or the whole mention on its last word; and a longer
/// deletion at its end from the start of a word keeps the words before it.
/// The caret does not stop inside a mention: one that lands there selects
/// the mention, which typing then replaces with plain text.
///
/// A text field draws a spell checker's results instead of this styling, so
/// one with this controller checks nothing while [holdsMentions].
class MentionController extends TextEditingController {
  MentionController({super.text});

  final List<ComposerMention> _mentions = [];

  /// Whether the text holds a mention.
  final holdsMentions = ValueNotifier(false);

  /// Who a mention of a user stands for where the next message goes: the
  /// same person's member there, on another network of a merged chat, or
  /// null when they have no one there. A mention keeps the user it was
  /// picked for, so it is one again back on their network. Unset, every
  /// mention stands for that user.
  String? Function(String userId)? memberWhereSent;

  /// The mentions as the next message sends them: each for the same
  /// person's member where it goes (see [memberWhereSent]), and those with
  /// no one there left out, to go as plain text.
  List<ComposerMention> get mentionsWhereSent {
    final memberOf = memberWhereSent;
    if (memberOf == null) return mentions;
    return [
      for (final m in _mentions)
        if (memberOf(m.userId) case final member?)
          ComposerMention(m.start, m.end, member),
    ];
  }

  /// The mentions in the text, in order.
  List<ComposerMention> get mentions => List.unmodifiable(_mentions);

  /// A mention a suggestion is about to put in, added when the text next
  /// becomes the text it goes with.
  ({String text, ComposerMention mention})? _pending;

  /// Binds [mention] once the text becomes [text], as a picked suggestion
  /// is about to make it.
  void expectMention(String text, ComposerMention mention) =>
      _pending = (text: text, mention: mention);

  /// Sets the text to [text] with [mentions] in it, as a draft or a message
  /// being edited has them, the caret at the end. A mention outside the text
  /// or overlapping one before it is left out.
  void setTextWithMentions(String text, Iterable<ComposerMention> mentions) {
    _mentions
      ..clear()
      ..addAll(validMentions(text, mentions));
    holdsMentions.value = _mentions.isNotEmpty;
    super.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }

  /// The mentions as JSON, to keep with a draft.
  String get mentionsJson =>
      jsonEncode([for (final m in _mentions) m.toJson()]);

  @override
  set value(TextEditingValue newValue) {
    final pending = _pending;
    _pending = null;
    final old = super.value;
    if (newValue.text != old.text) newValue = _follow(old, newValue);
    if (pending != null && newValue.text == pending.text) {
      final mention = pending.mention;
      if (mention.end <= newValue.text.length &&
          !_mentions.any(
            (m) => m.start < mention.end && mention.start < m.end,
          )) {
        _mentions
          ..add(mention)
          ..sort((a, b) => a.start.compareTo(b.start));
      }
    }
    holdsMentions.value = _mentions.isNotEmpty;
    super.value = _outside(newValue);
  }

  @override
  void dispose() {
    holdsMentions.dispose();
    super.dispose();
  }

  /// Removes the mention that ends at the collapsed caret or holds it,
  /// whole, as Ctrl+Backspace (Alt+Backspace on macOS) does. Returns
  /// whether there was one.
  bool deleteMentionBeforeCaret() {
    final selection = this.selection;
    if (!selection.isValid) return false;
    final at = selection.isCollapsed ? selection.baseOffset : selection.end;
    final mention = _mentions
        .where((m) => m.start < at && at <= m.end)
        .firstOrNull;
    if (mention == null) return false;
    value = TextEditingValue(
      text: text.replaceRange(mention.start, mention.end, ''),
      selection: TextSelection.collapsed(offset: mention.start),
    );
    return true;
  }

  /// [value], changed from [old], with the mentions moved along it, and
  /// rewritten where Backspace takes a mention's last word.
  TextEditingValue _follow(TextEditingValue old, TextEditingValue value) {
    final before = old.text;
    final after = value.text;
    final (start, removedEnd, insertedEnd) = _changed(old, value);
    final delta = after.length - before.length;
    final removed = before.substring(start, removedEnd);
    final deletion = insertedEnd == start;
    final kept = <ComposerMention>[];
    TextEditingValue? rewritten;
    for (final m in _mentions) {
      if (removedEnd < m.start || removedEnd == m.start && start < m.start) {
        // Wholly after the change.
        kept.add(m.shifted(delta));
      } else if (start == removedEnd && start == m.start) {
        // Typed right before it.
        kept.add(m.shifted(delta));
      } else if (start >= m.end) {
        // Wholly before the change, or typed right after it.
        kept.add(m);
      } else if (deletion && removedEnd == m.end && start > m.start) {
        // Deleted at its end.
        final name = before.substring(m.start, m.end);
        if (removed.characters.length == 1) {
          // Backspace: its last word goes, or the whole mention on its last.
          final cut = name.trimRight().lastIndexOf(RegExp(r'\s'));
          final keep = cut < 0 ? '' : name.substring(0, cut).trimRight();
          final text = before.replaceRange(m.start, m.end, keep);
          rewritten = TextEditingValue(
            text: text,
            selection: TextSelection.collapsed(offset: m.start + keep.length),
          );
          if (keep.isNotEmpty) {
            kept.add(ComposerMention(m.start, m.start + keep.length, m.userId));
          }
          // Mentions after it move by what the rewrite took out.
          final taken = name.length - keep.length;
          for (final later in _mentions.where((l) => l.start >= m.end)) {
            kept.add(later.shifted(-taken));
          }
          break;
        }
        // A longer deletion from the start of a word keeps the words before.
        final rest = name.substring(0, start - m.start);
        final fromWordStart = rest.isEmpty || RegExp(r'\s$').hasMatch(rest);
        final keep = rest.trimRight();
        if (fromWordStart && keep.isNotEmpty) {
          kept.add(ComposerMention(m.start, m.start + keep.length, m.userId));
        }
      }
      // Anything else inside it ends the mention; its text stays.
    }
    _mentions
      ..clear()
      ..addAll(kept..sort((a, b) => a.start.compareTo(b.start)));
    return rewritten ?? value;
  }

  /// Where [value] differs from [old]: the start of the change and, in the
  /// old text, its end, and in the new text the end of what replaced it.
  /// A deletion or insertion at the caret counts as there, which tells
  /// apart the same letters next to each other.
  static (int, int, int) _changed(
    TextEditingValue old,
    TextEditingValue value,
  ) {
    final before = old.text;
    final after = value.text;
    final caret = old.selection;
    if (caret.isValid && caret.isCollapsed) {
      final at = caret.baseOffset.clamp(0, before.length);
      final taken = before.length - after.length;
      // Deleted before the caret (Backspace) or after it (Delete).
      if (taken > 0) {
        if (at - taken >= 0 &&
            before.replaceRange(at - taken, at, '') == after) {
          return (at - taken, at, at - taken);
        }
        if (at + taken <= before.length &&
            before.replaceRange(at, at + taken, '') == after) {
          return (at, at + taken, at);
        }
      }
      // Typed at the caret.
      if (taken < 0 &&
          after.startsWith(before.substring(0, at)) &&
          after.endsWith(before.substring(at))) {
        return (at, at, at - taken);
      }
    }
    var prefix = 0;
    final shortest = before.length < after.length
        ? before.length
        : after.length;
    while (prefix < shortest &&
        before.codeUnitAt(prefix) == after.codeUnitAt(prefix)) {
      prefix++;
    }
    var suffix = 0;
    while (suffix < shortest - prefix &&
        before.codeUnitAt(before.length - 1 - suffix) ==
            after.codeUnitAt(after.length - 1 - suffix)) {
      suffix++;
    }
    return (prefix, before.length - suffix, after.length - suffix);
  }

  /// [value] with a collapsed caret inside a mention widened to select it.
  TextEditingValue _outside(TextEditingValue value) {
    final selection = value.selection;
    if (!selection.isValid || !selection.isCollapsed) return value;
    final at = selection.baseOffset;
    for (final m in _mentions) {
      if (m.start < at && at < m.end) {
        return value.copyWith(
          selection: TextSelection(baseOffset: m.start, extentOffset: m.end),
        );
      }
    }
    return value;
  }

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    if (_mentions.isEmpty) {
      return super.buildTextSpan(
        context: context,
        style: style,
        withComposing: withComposing,
      );
    }
    final mention = (style ?? const TextStyle()).copyWith(
      color: Theme.of(context).colorScheme.primary,
      fontWeight: FontWeight.w600,
    );
    // Drawn as a mention only where the next message can mention them.
    final memberOf = memberWhereSent;
    final children = <InlineSpan>[];
    var at = 0;
    for (final m in _mentions) {
      if (m.end > text.length) break;
      if (m.start > at) {
        children.add(TextSpan(text: text.substring(at, m.start)));
      }
      final reachable = memberOf == null || memberOf(m.userId) != null;
      children.add(
        TextSpan(
          text: text.substring(m.start, m.end),
          style: reachable ? mention : null,
        ),
      );
      at = m.end;
    }
    if (at < text.length) children.add(TextSpan(text: text.substring(at)));
    return TextSpan(style: style, children: children);
  }
}

/// Gives the text field below it Ctrl+Backspace (Alt+Backspace on macOS)
/// that removes a whole mention of [controller] before the caret; elsewhere
/// the key deletes a word as it does.
class MentionActions extends StatelessWidget {
  final MentionController controller;
  final Widget child;

  const MentionActions({
    required this.controller,
    required this.child,
    super.key,
  });

  @override
  Widget build(BuildContext context) => Actions(
    actions: {DeleteToNextWordBoundaryIntent: _DeleteMention(controller)},
    child: child,
  );
}

class _DeleteMention extends ContextAction<DeleteToNextWordBoundaryIntent> {
  final MentionController controller;

  _DeleteMention(this.controller);

  @override
  bool isEnabled(
    DeleteToNextWordBoundaryIntent intent, [
    BuildContext? context,
  ]) => callingAction?.isEnabled(intent) ?? true;

  @override
  Object? invoke(
    DeleteToNextWordBoundaryIntent intent, [
    BuildContext? context,
  ]) {
    if (!intent.forward && controller.deleteMentionBeforeCaret()) return null;
    return callingAction?.invoke(intent);
  }
}
