// SPDX-FileCopyrightText: 2019-Present, 2020, 2021 Famedly GmbH
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// [messageMarkdown] is the Matrix SDK's `markdown()` (matrix 16.0.4,
// lib/src/utils/markdown.dart) with one block syntax added, which that
// function takes no way of adding: test/utils/message_markdown_test.dart
// checks that the two still format everything else alike.

// ignore_for_file: implementation_imports

import 'package:markdown/markdown.dart';
import 'package:matrix/src/utils/markdown.dart' as sdk;

/// [text], a message, in HTML from its Markdown, as the Matrix SDK formats
/// a message it sends (`Room.sendTextEvent`), except that a line indented
/// by four spaces or a tab stays text. CommonMark makes such a line start
/// an indented code block, but nobody texting means code by indenting: it
/// reads as text with its indentation, here and on the networks the
/// bridges send it to. A fenced block (```) is still code.
String messageMarkdown(
  String text, {
  Map<String, Map<String, String>> Function()? getEmotePacks,
  String? Function(String)? getMention,
  bool convertLinebreaks = true,
  bool enableLatex = true,
}) {
  var ret = markdownToHtml(
    text
        .replaceAllMapped(
          // Replace HTML tags
          RegExp(r'<([^>]*)>'),
          (match) => '&lt;${match.group(1)}&gt;',
        )
        ._replaceNewlines(),
    extensionSet: ExtensionSet.gitHubFlavored,
    blockSyntaxes: [
      if (enableLatex) sdk.BlockLatexSyntax(),
      const _IndentedTextSyntax(),
    ],
    inlineSyntaxes: [
      StrikethroughSyntax(),
      sdk.SpoilerSyntax(),
      sdk.EmoteSyntax(getEmotePacks),
      sdk.PillSyntax(),
      sdk.MentionSyntax(getMention),
      if (enableLatex) sdk.InlineLatexSyntax(),
    ],
  );

  ret = ret.replaceAll(_indent, '&nbsp;');

  var stripPTags = '<p>'.allMatches(ret).length <= 1;
  if (stripPTags) {
    const otherBlockTags = {
      'table',
      'pre',
      'ol',
      'ul',
      'h1',
      'h2',
      'h3',
      'h4',
      'h5',
      'h6',
      'blockquote',
      'div',
    };
    for (final tag in otherBlockTags) {
      // we check for the close tag as the opening one might have attributes
      if (ret.contains('</$tag>')) {
        stripPTags = false;
        break;
      }
    }
  }
  ret = ret
      .trim()
      // Remove trailing linebreaks
      .replaceAll(RegExp(r'(<br />)+$'), '');
  if (convertLinebreaks) {
    // Only convert linebreaks which are not in <pre> blocks
    ret = ret._convertLinebreaksToBr('p');
    // Delete other linebreaks except for pre blocks:
    ret = ret._convertLinebreaksToBr('pre', exclude: true, replaceWith: '');
  }

  if (stripPTags) {
    ret = ret.replaceAll('<p>', '').replaceAll('</p>', '');
  }

  return ret;
}

/// Stands in for each column of a line's indentation in
/// [_IndentedTextSyntax] until the HTML is written: a noncharacter, which
/// no text holds, and which the renderer does not trim from the start of a
/// line as it does spaces. It comes out as `&nbsp;`.
const _indent = '\uFDD0';

/// A paragraph that begins on a line indented by four spaces or a tab,
/// which CommonMark would make an indented code block. Tried before the
/// code block, so it takes only the lines that would have become code: a
/// list's indented lines and the lines of a fenced block are read as
/// before. Its lines keep their indentation, as non-breaking spaces, a tab
/// as many as reach the next multiple of four.
class _IndentedTextSyntax extends ParagraphSyntax {
  const _IndentedTextSyntax();

  static final _indented = RegExp(r'^(?:    | {0,3}\t)');
  static final _leadingWhitespace = RegExp(r'^[ \t]+');

  @override
  RegExp get pattern => _indented;

  @override
  bool canParse(BlockParser parser) =>
      !parser.current.isBlankLine && _indented.hasMatch(parser.current.content);

  @override
  Node? parse(BlockParser parser) {
    final lines = [_keepIndent(parser.current.content)];
    parser.advance();
    // As a paragraph, until something that ends one.
    while (!parser.isDone && interruptedBy(parser) == null) {
      lines.add(_keepIndent(parser.current.content));
      parser.advance();
    }
    return Element('p', [UnparsedContent(lines.join('\n').trimRight())]);
  }

  static String _keepIndent(String line) =>
      line.replaceFirstMapped(_leadingWhitespace, (match) {
        var columns = 0;
        for (final char in match[0]!.split('')) {
          columns += char == '\t' ? 4 - columns % 4 : 1;
        }
        return _indent * columns;
      });
}

extension on String {
  String _replaceNewlines() {
    // RegEx for at least 3 following \n
    final regExp = RegExp(r'(\n{3,})');

    return replaceAllMapped(regExp, (match) {
      final newLineGroup = match.group(0)!;
      return newLineGroup
          .replaceAll('\n', '<br/>')
          .replaceFirst('<br/><br/>', '\n\n');
    });
  }

  String _convertLinebreaksToBr(
    String tagName, {
    bool exclude = false,
    String replaceWith = '<br/>',
  }) {
    final parts = split('$tagName>');
    var convertLinebreaks = exclude;
    for (var i = 0; i < parts.length; i++) {
      if (convertLinebreaks) parts[i] = parts[i].replaceAll('\n', replaceWith);
      convertLinebreaks = !convertLinebreaks;
    }
    return parts.join('$tagName>');
  }
}
