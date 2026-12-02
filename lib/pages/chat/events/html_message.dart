// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:collection/collection.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/events/message_detections.dart';
import 'package:fluffychat/utils/code_highlight_theme.dart';
import 'package:fluffychat/utils/data_detectors/detection.dart';
import 'package:fluffychat/utils/event_checkbox_extension.dart';
import 'package:fluffychat/utils/mention_brackets.dart';
import 'package:fluffychat/utils/room_kind.dart';
import 'package:fluffychat/widgets/avatar.dart';
import 'package:fluffychat/widgets/future_loading_dialog.dart';
import 'package:fluffychat/widgets/mxc_image.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_linkify/flutter_linkify.dart';
import 'package:highlight/highlight.dart' show highlight;
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as parser;
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import '../../../utils/url_launcher.dart';

class HtmlMessage extends StatefulWidget {
  final String html;
  final Room room;
  final Color textColor;
  final double fontSize;
  final TextStyle linkStyle;
  final void Function(LinkableElement) onOpen;
  final String? eventId;
  final Set<Event>? checkboxCheckedEvents;

  const HtmlMessage({
    super.key,
    required this.html,
    required this.room,
    required this.fontSize,
    required this.linkStyle,
    this.textColor = Colors.black,
    required this.onOpen,
    this.eventId,
    this.checkboxCheckedEvents,
  });

  /// Keep in sync with: https://spec.matrix.org/latest/client-server-api/#mroommessage-msgtypes
  static const Set<String> allowedHtmlTags = {
    'font',
    'del',
    's',
    'h1',
    'h2',
    'h3',
    'h4',
    'h5',
    'h6',
    'blockquote',
    'p',
    'a',
    'ul',
    'ol',
    'sup',
    'sub',
    'li',
    'b',
    'i',
    'u',
    'strong',
    'em',
    'strike',
    'code',
    'hr',
    'br',
    'div',
    'table',
    'thead',
    'tbody',
    'tr',
    'th',
    'td',
    'caption',
    'pre',
    'span',
    'img',
    'details',
    'summary',
    // Not in the allowlist of the matrix spec yet but should be harmless:
    'ruby',
    'rp',
    'rt',
    'html',
    'body',
  };

  static const Set<String> ignoredHtmlTags = {'mx-reply'};

  /// We add line breaks before these tags:
  static const Set<String> blockHtmlTags = {
    'p',
    'ul',
    'ol',
    'pre',
    'div',
    'table',
    'details',
    'blockquote',
  };

  /// We add line breaks before these tags:
  static const Set<String> fullLineHtmlTag = {
    'h1',
    'h2',
    'h3',
    'h4',
    'h5',
    'h6',
    'li',
  };

  @override
  State<HtmlMessage> createState() => _HtmlMessageState();
}

/// Small least-recently-used map. Parsing and highlighting are pure
/// functions of their input string, so their results can be shared between
/// messages and survive a message scrolling out of view and back.
class _LruCache<K, V> {
  final int capacity;
  final _map = <K, V>{};

  _LruCache(this.capacity);

  V putIfAbsent(K key, V Function() compute) {
    if (_map.containsKey(key)) {
      // Re-insert to mark the entry as most recently used.
      final value = _map.remove(key) as V;
      _map[key] = value;
      return value;
    }
    final value = compute();
    _map[key] = value;
    if (_map.length > capacity) _map.remove(_map.keys.first);
    return value;
  }
}

class _HtmlMessageState extends State<HtmlMessage> {
  // Parsed DOM trees are only ever read while rendering, never mutated, so
  // one tree can back every message with the same HTML.
  static final _LruCache<String, dom.Element> _parsedHtml = _LruCache(256);
  static final _LruCache<String, dom.Element?> _highlightedCode = _LruCache(
    128,
  );

  Room get room => widget.room;
  Color get textColor => widget.textColor;
  double get fontSize => widget.fontSize;
  TextStyle get linkStyle => widget.linkStyle;
  String? get eventId => widget.eventId;
  Set<Event>? get checkboxCheckedEvents => widget.checkboxCheckedEvents;

  // Looks up the callback when a link is tapped, so a cached span keeps
  // calling whatever the parent passed most recently.
  void onOpen(LinkableElement link) => widget.onOpen(link);

  /// The widget built for [_builtFor]. Returning the same instance lets
  /// Flutter skip rebuilding the whole text subtree when only an unrelated
  /// part of the message changed.
  Widget? _built;
  _HtmlInputs? _builtFor;

  /// Mentioned user and room ids, recorded while rendering, whose pills
  /// show names and avatars read from memory at render time.
  List<String> _pillIds = const [];
  List<Object?> _pillValues = const [];

  /// Whether the HTML has task list checkboxes, whose state depends on
  /// [HtmlMessage.checkboxCheckedEvents] and the user's power level.
  bool _hasCheckboxes = false;

  /// The message's data detections, from the [DetectionScope] around it.
  DetectionScope? _scope;

  /// Hands out the message's detections to its text runs while rendering.
  _DetectionMatcher? _matcher;

  /// How deep rendering is inside a link, where nothing is detected.
  int _inLink = 0;

  /// The tap handlers of the rendered detections, disposed when the text is
  /// rendered again.
  final List<TapGestureRecognizer> _recognizers = [];

  @override
  void dispose() {
    for (final recognizer in _recognizers) {
      recognizer.dispose();
    }
    super.dispose();
  }

  /// [text] as linkified runs, with the stretches the matcher finds in it
  /// underlined in the text colour and tappable.
  InlineSpan _detectedText(String text, BuildContext context) {
    final matcher = _matcher;
    final runs = matcher == null || _inLink > 0
        ? [(text, null)]
        : matcher.split(text);
    if (runs.length == 1 && runs.single.$2 == null) {
      return LinkifySpan(
        text: text,
        options: const LinkifyOptions(humanize: false),
        linkStyle: linkStyle,
        onOpen: onOpen,
      );
    }
    return TextSpan(
      children: [
        for (final (run, detection) in runs)
          if (detection == null)
            LinkifySpan(
              text: run,
              options: const LinkifyOptions(humanize: false),
              linkStyle: linkStyle,
              onOpen: onOpen,
            )
          else
            TextSpan(
              text: run,
              style: TextStyle(
                decoration: TextDecoration.underline,
                decorationColor: textColor,
                backgroundColor: identical(_scope?.pressed, detection)
                    ? textColor.withAlpha(46)
                    : null,
              ),
              recognizer: _recognizerFor(detection, context),
            ),
      ],
    );
  }

  TapGestureRecognizer? _recognizerFor(
    Detection detection,
    BuildContext context,
  ) {
    if (_scope?.onTap == null) return null;
    void open(Offset global) {
      final onTap = _scope?.onTap;
      if (onTap == null || !context.mounted) return;
      onTap(
        detection,
        detectionSpanRect(context, detection, global) ??
            Rect.fromCenter(center: global, width: 1, height: 1),
      );
    }

    final recognizer = TapGestureRecognizer()
      ..onTapUp = ((details) => open(details.globalPosition))
      // A right click on a desktop opens the same menu.
      ..onSecondaryTapUp = ((details) => open(details.globalPosition));
    _recognizers.add(recognizer);
    return recognizer;
  }

  /// Adding line breaks before block elements.
  List<InlineSpan> _renderWithLineBreaks(
    dom.NodeList nodes,
    BuildContext context, {
    int depth = 1,
  }) {
    final onlyElements = nodes.whereType<dom.Element>().toList();
    return [
      for (var i = 0; i < nodes.length; i++) ...[
        // Actually render the node child:
        _renderHtml(nodes[i], context, depth: depth + 1),
        // Add linebreaks between blocks:
        if (nodes[i] is dom.Element &&
            onlyElements.indexOf(nodes[i] as dom.Element) <
                onlyElements.length - 1) ...[
          if (HtmlMessage.blockHtmlTags.contains(
            (nodes[i] as dom.Element).localName,
          ))
            const TextSpan(text: '\n\n'),
          if (HtmlMessage.fullLineHtmlTag.contains(
            (nodes[i] as dom.Element).localName,
          ))
            const TextSpan(text: '\n'),
        ],
      ],
    ];
  }

  InlineSpan _renderCodeBlockNode(dom.Node node) {
    if (node is! dom.Element) {
      return TextSpan(text: node.text);
    }
    final style =
        atomOneDarkTheme[node.className.split('-').last] ??
        atomOneDarkTheme['root'];

    return TextSpan(
      children: node.nodes.map(_renderCodeBlockNode).toList(),
      style: style,
    );
  }

  /// Transforms a Node to an InlineSpan.
  InlineSpan _renderHtml(dom.Node node, BuildContext context, {int depth = 1}) {
    // We must not render elements nested more than 100 elements deep:
    if (depth >= 100) return const TextSpan();

    if (node is dom.Element &&
        HtmlMessage.ignoredHtmlTags.contains(node.localName?.toLowerCase())) {
      return const TextSpan();
    }

    // This is a text node or not permitted node, so we render it as text:
    if (node is! dom.Element ||
        !HtmlMessage.allowedHtmlTags.contains(node.localName)) {
      var text = node.text ?? '';
      // Single linebreak nodes between Elements are ignored:
      if (text == '\n') text = '';

      return _detectedText(text, context);
    }

    switch (node.localName) {
      case 'br':
        return const TextSpan(text: '\n');
      case 'a':
        final href = node.attributes['href'];
        if (href == null) continue block;
        final matrixId = node.attributes['href']
            ?.parseIdentifierIntoParts()
            ?.primaryIdentifier;
        if (matrixId != null) {
          // A pill is labelled with the link text as written, unless that
          // is empty or a bare ID, without its "@" and without the
          // brackets of a mention written "@[Name]" (see unbracketMentions).
          final linkText = node.text.trim();
          String label(String fallback) =>
              linkText.isEmpty ||
                  linkText.isValidMatrixIdStrict() ||
                  '@$linkText'.isValidMatrixIdStrict() && linkText.contains(':')
              ? fallback
              : unbracketMentions(
                  linkText,
                  (_) => true,
                ).replaceFirst(RegExp('^@'), '');
          if (matrixId.sigil == '@') {
            _pillIds.add(matrixId);
            final user = room.unsafeGetUserFromMemoryOrFallback(matrixId);
            return WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: MatrixPill(
                key: Key('user_pill_$matrixId'),
                name: label(user.calcDisplayname()),
                avatarName: user.calcDisplayname(),
                avatar: user.avatarUrl,
                uri: href,
                outerContext: context,
                fontSize: fontSize,
                isUser: matrixId == room.client.userID,
                textColor: textColor,
              ),
            );
          }
          if (matrixId.sigil == '#' || matrixId.sigil == '!') {
            _pillIds.add(matrixId);
            final room = matrixId.sigil == '!'
                ? this.room.client.getRoomById(matrixId)
                : this.room.client.getRoomByAlias(matrixId);
            return WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: MatrixPill(
                key: Key('room_pill_$matrixId'),
                name: linkText.isEmpty || linkText == matrixId
                    ? room?.chatDisplayname() ?? matrixId
                    : linkText.replaceFirst(RegExp('^#'), ''),
                uri: href,
                outerContext: context,
                fontSize: fontSize,
                isRoom: true,
                textColor: textColor,
              ),
            );
          }
        }
        _inLink++;
        final linkText = _renderWithLineBreaks(
          node.nodes,
          context,
          depth: depth,
        );
        _inLink--;
        return WidgetSpan(
          child: Tooltip(
            message: href,
            child: InkWell(
              splashColor: Colors.transparent,
              onTap: () => UrlLauncher(context, href, node.text).launchUrl(),
              child: Text.rich(
                TextSpan(children: linkText, style: linkStyle),
                style: const TextStyle(height: 1.25),
              ),
            ),
          ),
        );
      case 'li':
        if (!{'ol', 'ul'}.contains(node.parent?.localName)) {
          continue block;
        }
        final eventId = this.eventId;

        final isCheckbox = node.className == 'task-list-item';
        if (isCheckbox) _hasCheckboxes = true;
        final checkboxIndex = isCheckbox
            ? node.rootElement
                      .getElementsByClassName('task-list-item')
                      .indexOf(node) +
                  1
            : null;
        final checkedByReaction = !isCheckbox
            ? null
            : checkboxCheckedEvents?.firstWhereOrNull(
                (event) => event.checkedCheckboxId == checkboxIndex,
              );
        final staticallyChecked =
            isCheckbox && node.children.first.attributes['checked'] == 'true';

        return WidgetSpan(
          child: Padding(
            padding: EdgeInsetsDirectional.only(start: fontSize),
            child: Text.rich(
              TextSpan(
                children: [
                  if (!isCheckbox) ...[
                    if (node.parent?.localName == 'ul')
                      const TextSpan(text: '• '),
                    if (node.parent?.localName == 'ol')
                      TextSpan(
                        text:
                            '${(node.parent?.nodes.whereType<dom.Element>().toList().indexOf(node) ?? 0) + (int.tryParse(node.parent?.attributes['start'] ?? '1') ?? 1)}. ',
                      ),
                  ],
                  if (node.className == 'task-list-item')
                    WidgetSpan(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 8.0),
                        child: SizedBox.square(
                          dimension: fontSize + 2,
                          child: CupertinoCheckbox(
                            checkColor: textColor,
                            side: BorderSide(color: textColor),
                            activeColor: textColor.withAlpha(64),
                            value:
                                staticallyChecked || checkedByReaction != null,
                            onChanged:
                                eventId == null ||
                                    checkboxIndex == null ||
                                    staticallyChecked ||
                                    !room.canSendDefaultMessages ||
                                    (checkedByReaction != null &&
                                        checkedByReaction.senderId !=
                                            room.client.userID)
                                ? null
                                : (_) => showFutureLoadingDialog(
                                    context: context,
                                    future: () => checkedByReaction != null
                                        ? room.redactEvent(
                                            checkedByReaction.eventId,
                                          )
                                        : room.checkCheckbox(
                                            eventId,
                                            checkboxIndex,
                                          ),
                                  ),
                          ),
                        ),
                      ),
                    ),
                  ..._renderWithLineBreaks(node.nodes, context, depth: depth),
                ],
                style: TextStyle(fontSize: fontSize, color: textColor),
              ),
            ),
          ),
        );
      case 'blockquote':
        return WidgetSpan(
          child: Container(
            padding: const EdgeInsetsDirectional.only(start: 8.0),
            decoration: BoxDecoration(
              border: BorderDirectional(
                start: BorderSide(color: textColor, width: 5),
              ),
            ),
            child: Text.rich(
              TextSpan(
                children: _renderWithLineBreaks(
                  node.nodes,
                  context,
                  depth: depth,
                ),
              ),
              style: TextStyle(
                fontStyle: FontStyle.italic,
                fontSize: fontSize,
                color: textColor,
              ),
            ),
          ),
        );
      case 'code':
        final isInline = node.parent?.localName != 'pre';
        final lang =
            node.className
                .split(' ')
                .singleWhereOrNull(
                  (className) => className.startsWith('language-'),
                )
                ?.split('language-')
                .last ??
            'md';
        final code = node.text;
        final element = _highlightedCode.putIfAbsent(
          '$lang\u0000$code',
          () =>
              parser.parse(highlight.parse(code, language: lang).toHtml()).body,
        );
        if (element == null) {
          return const TextSpan(text: 'Unable to render code block!');
        }

        return WidgetSpan(
          child: Material(
            color: atomOneBackgroundColor,
            shape: RoundedRectangleBorder(
              side: const BorderSide(color: hightlightTextColor),
              borderRadius: BorderRadius.circular(4),
            ),
            child: Padding(
              padding: isInline
                  ? const EdgeInsets.symmetric(horizontal: 4.0)
                  : const EdgeInsets.symmetric(horizontal: 8.0, vertical: 4.0),
              child: Text.rich(
                TextSpan(children: [_renderCodeBlockNode(element)]),
                selectionColor: hightlightTextColor.withAlpha(128),
              ),
            ),
          ),
        );
      case 'img':
        final mxcUrl = Uri.tryParse(node.attributes['src'] ?? '');
        if (mxcUrl == null || mxcUrl.scheme != 'mxc') {
          return TextSpan(text: node.attributes['alt']);
        }

        final width = double.tryParse(node.attributes['width'] ?? '');
        final height = double.tryParse(node.attributes['height'] ?? '');
        const defaultDimension = 64.0;
        final actualWidth = width ?? height ?? defaultDimension;
        final actualHeight = height ?? width ?? defaultDimension;

        return WidgetSpan(
          child: SizedBox(
            width: actualWidth,
            height: actualHeight,
            child: MxcImage(
              uri: mxcUrl,
              width: actualWidth,
              height: actualHeight,
              isThumbnail: (actualWidth * actualHeight) > (256 * 256),
            ),
          ),
        );
      case 'table':
        return WidgetSpan(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Table(
              defaultColumnWidth: const IntrinsicColumnWidth(),
              border: TableBorder.all(color: textColor.withAlpha(100)),
              children: node.nodes
                  .whereType<dom.Element>()
                  .expand(
                    (e) =>
                        e.localName == 'thead' ||
                            e.localName == 'tbody' ||
                            e.localName == 'tfoot'
                        ? e.nodes.whereType<dom.Element>()
                        : [e],
                  )
                  .where((e) => e.localName == 'tr')
                  .map(
                    (tr) => TableRow(
                      children: tr.nodes
                          .whereType<dom.Element>()
                          .where(
                            (e) => e.localName == 'td' || e.localName == 'th',
                          )
                          .map(
                            (cell) => Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 3,
                              ),
                              child: Text.rich(
                                TextSpan(
                                  children: _renderWithLineBreaks(
                                    cell.nodes,
                                    context,
                                    depth: depth,
                                  ),
                                  style: cell.localName == 'th'
                                      ? const TextStyle(
                                          fontWeight: FontWeight.bold,
                                        )
                                      : null,
                                ),
                                style: TextStyle(
                                  fontSize: fontSize,
                                  color: textColor,
                                ),
                              ),
                            ),
                          )
                          .toList(),
                    ),
                  )
                  .toList(),
            ),
          ),
        );
      case 'thead':
      case 'tbody':
      case 'tfoot':
      case 'tr':
      case 'th':
      case 'td':
      case 'caption':
        // These are handled by the 'table' case above; if encountered
        // outside a table, render children inline as fallback.
        return TextSpan(
          children: _renderWithLineBreaks(node.nodes, context, depth: depth),
        );
      case 'hr':
        return const WidgetSpan(child: Divider());
      case 'details':
        var obscure = true;
        return WidgetSpan(
          child: StatefulBuilder(
            builder: (context, setState) => InkWell(
              splashColor: Colors.transparent,
              onTap: () => setState(() {
                obscure = !obscure;
              }),
              child: Text.rich(
                TextSpan(
                  children: [
                    WidgetSpan(
                      child: Icon(
                        obscure ? Icons.arrow_right : Icons.arrow_drop_down,
                        size: fontSize * 1.2,
                        color: textColor,
                      ),
                    ),
                    if (obscure)
                      ...node.nodes
                          .where(
                            (node) =>
                                node is dom.Element &&
                                node.localName == 'summary',
                          )
                          .map(
                            (node) => _renderHtml(node, context, depth: depth),
                          )
                    else
                      ..._renderWithLineBreaks(
                        node.nodes,
                        context,
                        depth: depth,
                      ),
                  ],
                ),
                style: TextStyle(fontSize: fontSize, color: textColor),
              ),
            ),
          ),
        );
      case 'span':
        if (!node.attributes.containsKey('data-mx-spoiler')) {
          continue block;
        }
        var obscure = true;
        return WidgetSpan(
          child: StatefulBuilder(
            builder: (context, setState) => InkWell(
              splashColor: Colors.transparent,
              onTap: () => setState(() {
                obscure = !obscure;
              }),
              child: Text.rich(
                TextSpan(
                  children: _renderWithLineBreaks(
                    node.nodes,
                    context,
                    depth: depth,
                  ),
                ),
                style: TextStyle(
                  fontSize: fontSize,
                  color: textColor,
                  backgroundColor: obscure ? textColor : null,
                ),
              ),
            ),
          ),
        );
      block:
      default:
        return TextSpan(
          style: switch (node.localName) {
            'body' => TextStyle(fontSize: fontSize, color: textColor),
            'a' => linkStyle,
            'strong' => const TextStyle(fontWeight: FontWeight.bold),
            'em' || 'i' => const TextStyle(fontStyle: FontStyle.italic),
            'del' || 's' || 'strikethrough' => const TextStyle(
              decoration: TextDecoration.lineThrough,
            ),
            'u' => const TextStyle(decoration: TextDecoration.underline),
            'h1' => TextStyle(fontSize: fontSize * 1.6, height: 2),
            'h2' => TextStyle(fontSize: fontSize * 1.5, height: 2),
            'h3' => TextStyle(fontSize: fontSize * 1.4, height: 2),
            'h4' => TextStyle(fontSize: fontSize * 1.3, height: 1.75),
            'h5' => TextStyle(fontSize: fontSize * 1.2, height: 1.75),
            'h6' => TextStyle(fontSize: fontSize * 1.1, height: 1.5),
            'span' => TextStyle(
              color:
                  node.attributes['color']?.hexToColor ??
                  node.attributes['data-mx-color']?.hexToColor ??
                  textColor,
              backgroundColor: node.attributes['data-mx-bg-color']?.hexToColor,
            ),
            'sup' => const TextStyle(
              fontFeatures: [FontFeature.superscripts()],
            ),
            'sub' => const TextStyle(fontFeatures: [FontFeature.subscripts()]),
            _ => null,
          },
          children: _renderWithLineBreaks(node.nodes, context, depth: depth),
        );
    }
  }

  /// What the rendered pills showed for each id in [ids]. Member state
  /// events are replaced, not mutated, when a member changes, so identity is
  /// enough to notice a new name or avatar without side effects.
  List<Object?> _readPillValues(List<String> ids) => [
    for (final id in ids)
      if (id.startsWith('@'))
        room.getState(EventTypes.RoomMember, id)
      else
        ...switch (id.startsWith('!')
            ? room.client.getRoomById(id)
            : room.client.getRoomByAlias(id)) {
          null => const [null, null],
          final pillRoom => [pillRoom.chatDisplayname(), pillRoom.avatar],
        },
  ];

  _HtmlInputs _currentInputs() => _HtmlInputs(
    html: widget.html,
    room: widget.room,
    textColor: widget.textColor,
    fontSize: widget.fontSize,
    linkStyle: widget.linkStyle,
    eventId: widget.eventId,
    maxLinesSetting: AppSettings.messagePreviewMaxLines.value,
    checkboxes: _hasCheckboxes
        ? [
            for (final event in widget.checkboxCheckedEvents ?? <Event>{})
              (event.eventId, event.senderId, event.checkedCheckboxId),
          ]
        : const [],
    canSendMessages: _hasCheckboxes && widget.room.canSendDefaultMessages,
    detections: _scope?.detections,
    detectionsTappable: _scope?.onTap != null,
    pressed: _scope?.pressed,
  );

  @override
  Widget build(BuildContext context) {
    _scope = DetectionScope.maybeOf(context, widget.eventId);
    final built = _built;
    if (built != null &&
        _builtFor == _currentInputs() &&
        const ListEquality<Object?>(
          _PillValueEquality(),
        ).equals(_pillValues, _readPillValues(_pillIds))) {
      return built;
    }

    _pillIds = [];
    _hasCheckboxes = false;
    for (final recognizer in _recognizers) {
      recognizer.dispose();
    }
    _recognizers.clear();
    final detections = _scope?.detections;
    _matcher = detections == null || detections.isEmpty
        ? null
        : _DetectionMatcher(detections);
    _inLink = 0;
    final result = _build(context);
    _matcher = null;
    _pillValues = _readPillValues(_pillIds);
    _built = result;
    // Taken after rendering, once it is known whether the message has
    // checkboxes whose inputs need comparing.
    _builtFor = _currentInputs();
    return result;
  }

  Widget _build(BuildContext context) {
    final html = widget.html;
    final element = _parsedHtml.putIfAbsent(
      html,
      () => parser.parse(html).body ?? dom.Element.html(''),
    );
    final configuredMaxLines = AppSettings.messagePreviewMaxLines.value;
    final maxLines = configuredMaxLines <= 0 ? null : configuredMaxLines;
    final span = _renderHtml(element, context);
    // 1.5 gives a 24 line at the default size of 16.
    final style = TextStyle(fontSize: fontSize, color: textColor, height: 1.5);

    if (maxLines == null) {
      return Text.rich(
        span,
        style: style,
        selectionColor: textColor.withAlpha(128),
      );
    }

    // Heuristic: if plain text has enough newlines or length, it will overflow.
    final plainText = element.text;
    final lineCount = '\n'.allMatches(plainText).length + 1;
    final likelyOverflows =
        lineCount > maxLines || plainText.length > maxLines * 50;

    if (!likelyOverflows) {
      return Text.rich(
        span,
        style: style,
        selectionColor: textColor.withAlpha(128),
      );
    }

    return _CollapsibleText(
      span: span,
      style: style,
      maxLines: maxLines,
      textColor: textColor,
      linkColor: linkStyle.color ?? textColor,
      fontSize: fontSize,
    );
  }
}

/// Compares member state events by identity and room names and avatars by
/// value.
class _PillValueEquality implements Equality<Object?> {
  const _PillValueEquality();

  @override
  bool equals(Object? e1, Object? e2) =>
      e1 is Event || e2 is Event ? identical(e1, e2) : e1 == e2;

  @override
  int hash(Object? e) => e is Event ? identityHashCode(e) : e.hashCode;

  @override
  bool isValidKey(Object? o) => true;
}

/// Everything besides pills that the rendered message depends on.
class _HtmlInputs {
  final String html;
  final Room room;
  final Color textColor;
  final double fontSize;
  final TextStyle linkStyle;
  final String? eventId;
  final int maxLinesSetting;
  final List<(String, String, int?)> checkboxes;
  final bool canSendMessages;
  final List<Detection>? detections;
  final bool detectionsTappable;
  final Detection? pressed;

  const _HtmlInputs({
    required this.html,
    required this.room,
    required this.textColor,
    required this.fontSize,
    required this.linkStyle,
    required this.eventId,
    required this.maxLinesSetting,
    required this.checkboxes,
    required this.canSendMessages,
    required this.detections,
    required this.detectionsTappable,
    required this.pressed,
  });

  @override
  bool operator ==(Object other) =>
      other is _HtmlInputs &&
      other.html == html &&
      identical(other.room, room) &&
      other.textColor == textColor &&
      other.fontSize == fontSize &&
      other.linkStyle == linkStyle &&
      other.eventId == eventId &&
      other.maxLinesSetting == maxLinesSetting &&
      other.canSendMessages == canSendMessages &&
      identical(other.detections, detections) &&
      other.detectionsTappable == detectionsTappable &&
      identical(other.pressed, pressed) &&
      const ListEquality<(String, String, int?)>().equals(
        other.checkboxes,
        checkboxes,
      );

  @override
  int get hashCode => Object.hash(html, textColor, fontSize, eventId);
}

class _CollapsibleText extends StatefulWidget {
  final InlineSpan span;
  final TextStyle style;
  final int maxLines;
  final Color textColor;
  final Color linkColor;
  final double fontSize;

  const _CollapsibleText({
    required this.span,
    required this.style,
    required this.maxLines,
    required this.textColor,
    required this.linkColor,
    required this.fontSize,
  });

  @override
  State<_CollapsibleText> createState() => _CollapsibleTextState();
}

class _CollapsibleTextState extends State<_CollapsibleText> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        AnimatedSize(
          duration: FluffyThemes.animationDuration,
          curve: FluffyThemes.animationCurve,
          alignment: AlignmentDirectional.topStart,
          child: Text.rich(
            widget.span,
            style: widget.style,
            maxLines: _expanded ? null : widget.maxLines,
            overflow: _expanded ? TextOverflow.visible : TextOverflow.ellipsis,
            selectionColor: widget.textColor.withAlpha(128),
          ),
        ),
        Center(
          child: TextButton.icon(
            onPressed: () => setState(() => _expanded = !_expanded),
            style: TextButton.styleFrom(foregroundColor: widget.linkColor),
            icon: Icon(_expanded ? Icons.arrow_drop_up : Icons.arrow_drop_down),
            label: Text(_expanded ? l10n.showLess : l10n.showMore),
          ),
        ),
      ],
    );
  }
}

/// A mention chip: a stadium-shaped tag in the text for a user or a room,
/// with a 16dp avatar (a "#" glyph for a room) before its bold label. Every
/// mention is the same chip; a mention of someone else, or of a room, is
/// drawn in the colour of the text around it on a translucent layer of that
/// colour, and a mention of the user has the accent fill, so it stands out
/// in the conversation.
class MatrixPill extends StatelessWidget {
  final String name;
  final BuildContext outerContext;
  final Uri? avatar;
  final String uri;
  final double? fontSize;

  /// Whether the chip mentions the user, which gives it the accent fill.
  final bool isUser;

  /// Whether the chip mentions a room, which shows "#" for the avatar.
  final bool isRoom;

  /// The colour of the text around the chip, the bubble's: a chip for
  /// someone else or a room is drawn in it. The theme's onSurface when null.
  final Color? textColor;

  const MatrixPill({
    super.key,
    required this.name,
    required this.outerContext,
    this.avatar,
    required this.uri,
    required this.fontSize,
    this.isUser = false,
    this.isRoom = false,
    this.avatarName,
    this.textColor,
  });

  static const double avatarSize = 16;

  /// The fill of a chip for someone else or a room: a translucent layer of
  /// the text around it, [textColor], or of the theme's onSurface.
  static Color neutralFill(ColorScheme scheme, [Color? textColor]) =>
      (textColor ?? scheme.onSurface).withAlpha(36);

  /// The name the avatar's initial and colour come from, when it differs
  /// from the label: the member's display name for a label written as
  /// "harrison".
  final String? avatarName;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // The neutral fill is a translucent layer of the bubble's text colour,
    // and the label that colour, rather than a surface tone: incoming
    // bubbles already are a surface tone, and an outgoing one can be any
    // network's colour, with white text on it.
    final text = textColor ?? scheme.onSurface;
    final fill = isUser ? scheme.primaryContainer : neutralFill(scheme, text);
    final onFill = isUser ? scheme.onPrimaryContainer : text;
    final fontSize = this.fontSize;
    const height = avatarSize + 4;
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        splashColor: Colors.transparent,
        borderRadius: BorderRadius.circular(height / 2),
        onTap: UrlLauncher(outerContext, uri).launchUrl,
        child: DecoratedBox(
          key: const ValueKey('mention_chip'),
          decoration: BoxDecoration(
            color: fill,
            borderRadius: BorderRadius.circular(height / 2),
          ),
          child: SizedBox(
            height: height,
            child: Padding(
              padding: const EdgeInsetsDirectional.only(start: 2, end: 8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 4,
                children: [
                  if (isRoom)
                    SizedBox.square(
                      key: const ValueKey('mention_room_glyph'),
                      dimension: avatarSize,
                      child: Center(
                        child: Text(
                          '#',
                          style: TextStyle(
                            color: onFill,
                            fontSize: 12,
                            height: 1,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    )
                  else
                    Avatar(
                      mxContent: avatar,
                      name: avatarName ?? name,
                      size: avatarSize,
                    ),
                  Flexible(
                    child: Text(
                      name,
                      key: const ValueKey('mention_label'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: onFill,
                        fontSize: fontSize == null ? null : fontSize * 0.9,
                        // As bold text in a bubble is.
                        fontWeight: FontWeight.bold,
                        height: 1.25,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

extension on String {
  Color? get hexToColor {
    var hexCode = this;
    if (hexCode.startsWith('#')) hexCode = hexCode.substring(1);
    if (hexCode.length == 6) hexCode = 'FF$hexCode';
    final colorValue = int.tryParse(hexCode, radix: 16);
    return colorValue == null ? null : Color(colorValue);
  }
}

extension on dom.Element {
  dom.Element get rootElement => parent?.rootElement ?? this;
}

/// Hands out a message's data detections to its runs of text in reading
/// order. A detection written over several lines, such as an address, is
/// looked for line by line, since each line is its own run.
///
/// The detections were found in the message's plain body, while the runs
/// come from its rendered HTML, which can differ (a reply quote, markup).
/// A line not found in one run is looked for in the next; one never found
/// is passed over once a later detection turns up first.
class _DetectionMatcher {
  _DetectionMatcher(List<Detection> detections)
    : _pieces = [
        for (final detection in detections)
          for (final piece in detection.pieces) (detection, piece),
      ];

  final List<(Detection, String)> _pieces;
  int _next = 0;

  /// How many lines ahead a missing one may be passed over for.
  static const _lookahead = 3;

  /// [text] cut into runs, each with the detection it belongs to or null.
  List<(String, Detection?)> split(String text) {
    final runs = <(String, Detection?)>[];
    var cursor = 0;
    while (_next < _pieces.length) {
      var found = -1;
      var index = -1;
      for (var k = _next; k < _pieces.length && k <= _next + _lookahead; k++) {
        final at = _find(text, _pieces[k].$2, cursor);
        if (at >= 0 && (found < 0 || at < found)) {
          found = at;
          index = k;
        }
        if (k == _next && at >= 0) break;
      }
      if (found < 0) break;
      final (detection, piece) = _pieces[index];
      if (found > cursor) runs.add((text.substring(cursor, found), null));
      runs.add((piece, detection));
      cursor = found + piece.length;
      _next = index + 1;
    }
    if (cursor < text.length) runs.add((text.substring(cursor), null));
    return runs;
  }

  /// Where [piece] is in [text] from [from], outside any link or email
  /// address the run's linkifier will turn into a link.
  static int _find(String text, String piece, int from) {
    var at = text.indexOf(piece, from);
    while (at >= 0) {
      var start = at;
      while (start > 0 && !_space.hasMatch(text[start - 1])) {
        start--;
      }
      var end = at + piece.length;
      while (end < text.length && !_space.hasMatch(text[end])) {
        end++;
      }
      final word = text.substring(start, end);
      if (!word.contains('://') &&
          !word.contains('www.') &&
          !word.contains('@')) {
        return at;
      }
      at = text.indexOf(piece, at + 1);
    }
    return -1;
  }

  static final _space = RegExp(r'\s');
}
