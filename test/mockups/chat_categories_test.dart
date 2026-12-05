// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

// Design mockups for automatic chat categories (Personal, Updates, Codes,
// Offers), on a 412 dp phone, light and dark, to
// build/chat_categories/<theme>_<frame>.png:
//
//   0_today          the chat list as built, for comparison
//   a_chips          option A: a filter chip row under the header, All
//   a_chips_updates  option A with the Updates chip selected
//   b_menu           option B: the title's dropdown menu with a Categories
//                    section
//   b_updates        option B after picking Updates: the title names it
//   c_tabs           option C: primary tabs under the header
//   d_move           moving a chat to another category from its menu
//   e_codes          the Codes category, with its 24-hour note
//
// The chat list, its header, pinned row and chat rows are the real widgets.
// A category is stood in for by a tag on each chat (u.Personal and so on),
// so the real tag filter narrows the list. The chip row, tab bar and notes
// are built here and spliced in under the 64 dp header: the list is
// rendered that much shorter so the result is still 412 x 915.
//
//   flutter test test/mockups/chat_categories_test.dart

import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat_list/chat_filter_menu.dart';
import 'package:fluffychat/pages/chat_list/chat_list.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:fluffychat/widgets/menu_row.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../pages/chat_list/chat_list_fakes.dart';
import '../widgets/online_status_harness.dart' show loadAppFonts;

const _width = 412.0;
const _height = 915.0;
const _dpr = 2.625;
const _header = 64.0;
const _out = 'build/chat_categories';

enum _Category {
  personal('Personal', Icons.person_outline),
  updates('Updates', Icons.local_shipping_outlined),
  codes('Codes', Icons.pin_outlined),
  offers('Offers', Icons.sell_outlined);

  const _Category(this.label, this.icon);
  final String label;
  final IconData icon;
  String get tag => 'u.$label';
}

/// One fake chat: who, on which network, what was said (the other side
/// first, then alternating), how long ago, unread count, category, pin.
typedef _Chat = ({
  String id,
  String name,
  String ghost,
  String network,
  List<String> messages,
  int minutesAgo,
  int unread,
  _Category category,
  bool pinned,
  bool group,
  String? speaker,
});

_Chat _c(
  String id,
  String name,
  String ghost,
  String network,
  List<String> messages,
  int minutesAgo,
  _Category category, {
  int unread = 0,
  bool pinned = false,
  bool group = false,
  String? speaker,
}) => (
  id: id,
  name: name,
  ghost: ghost,
  network: network,
  messages: messages,
  minutesAgo: minutesAgo,
  unread: unread,
  category: category,
  pinned: pinned,
  group: group,
  speaker: speaker,
);

final _chats = <_Chat>[
  _c('!maya:x', 'Maya Okafor', '@imessage_tel=3a+13125550101:x', 'iMessage', [
    'want to grab dinner thursday?',
    'yes! the ramen place?',
    'perfect, 7pm. I will book it',
  ], 3, _Category.personal, unread: 1, pinned: true),
  _c('!theo:x', 'Theo Brennan', '@whatsapp_13125550102:x', 'WhatsApp', [
    'landing at 6:10',
    'I will be at arrivals',
  ], 70, _Category.personal, pinned: true),
  _c('!fam:x', 'Family', '@imessage_tel=3a+13125550103:x', 'iMessage', [
    'who is bringing the pie on sunday?',
  ], 95, _Category.personal, pinned: true, group: true, speaker: 'Mom'),
  _c('!otp:x', '72975', '@gmessages_tel=3a72975:x', 'Google Messages', [
    'Your First Lakes Bank code is 482913. It expires in 10 minutes. '
        'Do not share it.',
  ], 1, _Category.codes, unread: 1),
  _c('!priya:x', 'Priya Raman', '@signal_7f3a:x', 'Signal', [
    'sent you the photos from the hike',
  ], 12, _Category.personal, unread: 2),
  _c('!rx:x', '22395', '@gmessages_tel=3a22395:x', 'Google Messages', [
    'Lakeview Pharmacy: Your prescription is ready for pickup at '
        '4120 N Broadway. Reply STOP to opt out.',
  ], 25, _Category.updates, unread: 1),
  _c('!ups:x', '69877', '@gmessages_tel=3a69877:x', 'Google Messages', [
    'Your package from Hearth & Home arrives today by 8pm. '
        'Track: trk.example/1Z99',
  ], 41, _Category.updates, unread: 1),
  _c('!climb:x', 'Climbing crew', '@whatsapp_13125550104:x', 'WhatsApp', [
    'gym at 6 tomorrow?',
    'in',
    'same, see you there',
  ], 55, _Category.personal, group: true, speaker: 'Ava'),
  _c('!promo:x', '88202', '@gmessages_tel=3a88202:x', 'Google Messages', [
    'FreshCart: 30% off your next order this weekend with code SAVE30. '
        'Reply STOP to end',
  ], 130, _Category.offers, unread: 1),
  _c('!claim:x', '48921', '@gmessages_tel=3a48921:x', 'Google Messages', [
    'Northshore Health: Your claim(s) have been processed. '
        'Details at nshealth.example/c',
  ], 190, _Category.updates),
  _c('!park:x', 'ParkSpot', '@gmessages_ParkSpot:x', 'Google Messages', [
    'ParkSpot: Thanks for parking at Wacker Garage. Total \$14.00. '
        'Receipt: pkspt.example/r/8KQ2',
  ], 300, _Category.updates),
  _c(
    '!dent:x',
    '+1 (773) 555-0142',
    '@gmessages_tel=3a+17735550142:x',
    'Google Messages',
    [
      'Hi, this is Northside Dental confirming your cleaning Tue Dec 9 at '
          '3:30pm. Reply C to confirm.',
    ],
    420,
    _Category.updates,
  ),
  _c('!jonah:x', 'Jonah Weiss', '@signal_9b21:x', 'Signal', [
    'did you finish the book?',
    'two chapters left, no spoilers',
  ], 1300, _Category.personal),
  _c('!gcode:x', 'Google', '@gmessages_Google:x', 'Google Messages', [
    'G-582014 is your Google verification code.',
  ], 600, _Category.codes),
  _c('!gym:x', '45678', '@gmessages_tel=3a45678:x', 'Google Messages', [
    'Brightline Fitness: Your first month free when you join by Sunday! '
        'Msg&data rates may apply. Reply STOP to opt out',
  ], 1700, _Category.offers),
];

int _unreadChats(_Category? category) => _chats
    .where((c) => c.unread > 0 && (category == null || c.category == category))
    .length;

void main() {
  late FakeChatListClient client;
  final out = Directory(_out);

  setUpAll(() async {
    await loadAppFonts();
    out.createSync(recursive: true);
  });

  setUp(() async {
    client = await setUpFakeChatList('chat categories mockup');
    final now = DateTime(2026, 12, 4, 9, 41);
    for (final chat in _chats) {
      final FakeChatListRoom room;
      if (chat.group) {
        room = addFakeChat(client, chat.id, chat.name);
        // The group's last speaker, named as the bridge names them.
        room.setState(
          StrippedStateEvent(
            type: EventTypes.RoomMember,
            content: {'membership': 'join', 'displayname': chat.speaker},
            senderId: chat.ghost,
            stateKey: chat.ghost,
          ),
        );
      } else {
        room = addFakeChat(client, chat.id, chat.name, partner: chat.ghost);
      }
      final bot = '@${chat.ghost.substring(1).split('_').first}bot:x';
      addFakeBridge(room, bot: bot, network: chat.network);
      room.setMessages(
        chat.messages,
        partner: chat.ghost,
        end: now.subtract(Duration(minutes: chat.minutesAgo)),
      );
      room.roomAccountData['m.tag'] = BasicEvent(
        type: 'm.tag',
        content: {
          'tags': {
            chat.category.tag: <String, Object?>{},
            if (chat.pinned) 'm.favourite': <String, Object?>{},
          },
        },
      );
      if (chat.unread > 0) {
        room.notificationCount = chat.unread;
      }
    }
  });

  tearDown(() => tearDownFakeChatList(client));

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<img.Image> capture(WidgetTester tester) async {
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(const ValueKey('shot')),
    );
    late img.Image image;
    await tester.runAsync(() async {
      final shot = await boundary.toImage(pixelRatio: _dpr);
      final bytes = await shot.toByteData(format: ui.ImageByteFormat.png);
      image = img.decodePng(bytes!.buffer.asUint8List())!;
      shot.dispose();
    });
    return image;
  }

  void setSize(WidgetTester tester, double height) {
    tester.view.physicalSize = Size(_width, height) * _dpr;
    tester.view.devicePixelRatio = _dpr;
  }

  /// The real chat list, [height] tall, narrowed to [category] when given;
  /// [then] runs with the list on screen before it is captured.
  Future<img.Image> list(
    WidgetTester tester,
    Brightness brightness, {
    double height = _height,
    _Category? category,
    Future<void> Function(BuildContext context)? then,
  }) async {
    setSize(tester, height);
    debugDisableShadows = false;
    final prefs = await SharedPreferences.getInstance();
    final router = GoRouter(
      initialLocation: '/rooms',
      routes: [
        GoRoute(
          path: '/rooms',
          builder: (_, _) => const ChatList(activeChat: null),
        ),
      ],
    );
    await tester.pumpWidget(
      RepaintBoundary(
        key: const ValueKey('shot'),
        child: Provider<MatrixState>.value(
          value: FakeMatrix(client, prefs),
          child: MaterialApp.router(
            debugShowCheckedModeBanner: false,
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            routerConfig: router,
            builder: (context, child) => Theme(
              data: FluffyThemes.buildTheme(context, brightness),
              child: child!,
            ),
          ),
        ),
      ),
    );
    await settle(tester);
    if (category != null) {
      tester
          .state<ChatListController>(find.byType(ChatList))
          .setActiveFilter(ActiveFilter.tag, category.tag);
      await settle(tester);
    }
    if (then != null) {
      unawaited(then(tester.element(find.byType(ChatFilterButton))));
      await settle(tester);
    }
    final image = await capture(tester);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 11));
    debugDisableShadows = true;
    return image;
  }

  /// [child] alone, full width and [height] tall, on the app's surface.
  Future<img.Image> strip(
    WidgetTester tester,
    Brightness brightness,
    double height,
    Widget child,
  ) async {
    setSize(tester, height);
    await tester.pumpWidget(
      RepaintBoundary(
        key: const ValueKey('shot'),
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          builder: (context, _) => Theme(
            data: FluffyThemes.buildTheme(context, brightness),
            child: Builder(
              builder: (context) => Material(
                color: Theme.of(context).colorScheme.surface,
                child: child,
              ),
            ),
          ),
        ),
      ),
    );
    await settle(tester);
    final image = await capture(tester);
    await tester.pumpWidget(const SizedBox());
    return image;
  }

  /// [top]'s header, then [insert], then [below] from its header down.
  img.Image splice(img.Image top, img.Image insert, img.Image below) {
    final header = (_header * _dpr).round();
    final result = img.Image(
      width: top.width,
      height: header + insert.height + below.height - header,
      numChannels: 4,
    );
    img.compositeImage(
      result,
      img.copyCrop(top, x: 0, y: 0, width: top.width, height: header),
    );
    img.compositeImage(result, insert, dstY: header);
    img.compositeImage(
      result,
      img.copyCrop(
        below,
        x: 0,
        y: header,
        width: below.width,
        height: below.height - header,
      ),
      dstY: header + insert.height,
    );
    return result;
  }

  void save(String name, img.Image image) =>
      File('${out.path}/$name.png').writeAsBytesSync(img.encodePng(image));

  for (final brightness in Brightness.values) {
    final theme = brightness.name;

    testWidgets('$theme today', (tester) async {
      save('${theme}_0_today', await list(tester, brightness));
    });

    for (final selected in [null, _Category.updates]) {
      testWidgets('$theme chips ${selected?.label ?? 'all'}', (tester) async {
        const height = 56.0;
        final chips = await strip(
          tester,
          brightness,
          height,
          _ChipRow(selected: selected),
        );
        final all = await list(tester, brightness, height: _height - height);
        final below = selected == null
            ? all
            : await list(
                tester,
                brightness,
                height: _height - height,
                category: selected,
              );
        save(
          '${theme}_a_chips${selected == null ? '' : '_updates'}',
          splice(all, chips, below),
        );
      });
    }

    testWidgets('$theme menu', (tester) async {
      save(
        '${theme}_b_menu',
        await list(tester, brightness, then: _showCategoryMenu),
      );
    });

    testWidgets('$theme menu picked', (tester) async {
      save(
        '${theme}_b_updates',
        await list(tester, brightness, category: _Category.updates),
      );
    });

    testWidgets('$theme tabs', (tester) async {
      const height = 48.0;
      final tabs = await strip(tester, brightness, height, const _TabRow());
      final all = await list(tester, brightness, height: _height - height);
      save('${theme}_c_tabs', splice(all, tabs, all));
    });

    testWidgets('$theme move', (tester) async {
      save(
        '${theme}_d_move',
        await list(
          tester,
          brightness,
          category: _Category.updates,
          then: _showMoveSheet,
        ),
      );
    });

    testWidgets('$theme codes', (tester) async {
      const height = 56.0;
      final note = await strip(tester, brightness, height, const _CodesNote());
      final codes = await list(
        tester,
        brightness,
        height: _height - height,
        category: _Category.codes,
      );
      save('${theme}_e_codes', splice(codes, note, codes));
    });
  }
}

/// A count after a chip or tab label, as a small Material badge.
Widget _count(int count, {required bool selected}) => count == 0
    ? const SizedBox.shrink()
    : Padding(
        padding: const EdgeInsetsDirectional.only(start: 6),
        child: Badge.count(count: count),
      );

/// Option A: a row of filter chips, All then each category with its
/// unread chats counted; scrolls sideways when it does not fit.
class _ChipRow extends StatelessWidget {
  final _Category? selected;
  const _ChipRow({required this.selected});

  @override
  Widget build(BuildContext context) {
    Widget chip(String label, _Category? category) {
      final isSelected = category == selected;
      final unread = category == null ? 0 : _unreadChats(category);
      return Padding(
        padding: const EdgeInsetsDirectional.only(end: 8),
        child: FilterChip(
          selected: isSelected,
          showCheckmark: false,
          onSelected: (_) {},
          label: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(label),
              _count(unread, selected: isSelected),
            ],
          ),
        ),
      );
    }

    return SizedBox(
      height: 56,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        children: [
          chip('All', null),
          for (final category in _Category.values)
            chip(category.label, category),
        ],
      ),
    );
  }
}

/// Option C: primary tabs, All then each category, with unread badges.
class _TabRow extends StatelessWidget {
  const _TabRow();

  @override
  Widget build(BuildContext context) => DefaultTabController(
    length: _Category.values.length + 1,
    child: TabBar(
      isScrollable: true,
      tabAlignment: TabAlignment.start,
      tabs: [
        const Tab(text: 'All'),
        for (final category in _Category.values)
          Tab(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(category.label),
                _count(_unreadChats(category), selected: false),
              ],
            ),
          ),
      ],
    ),
  );
}

/// The Codes category's note: codes leave the list a day after they come.
class _CodesNote extends StatelessWidget {
  const _CodesNote();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 8, 4),
      child: Row(
        children: [
          Icon(
            Icons.timer_outlined,
            size: 20,
            color: theme.colorScheme.onSurfaceVariant,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              'Codes are hidden 24 hours after they arrive',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          TextButton(onPressed: () {}, child: const Text('Settings')),
        ],
      ),
    );
  }
}

/// Option B: the title's dropdown menu as it is, with a Categories section
/// between the kinds of chat and the networks.
Future<void> _showCategoryMenu(BuildContext anchor) async {
  final theme = Theme.of(anchor);
  final box = anchor.findRenderObject()! as RenderBox;
  final origin = box.localToGlobal(Offset(0, box.size.height + 4));
  final overlay =
      Navigator.of(anchor).overlay!.context.findRenderObject()! as RenderBox;

  PopupMenuEntry<String> heading(String text) => PopupMenuItem(
    enabled: false,
    height: 32,
    padding: const EdgeInsets.symmetric(horizontal: 12),
    child: Text(
      text,
      style: theme.textTheme.labelSmall?.copyWith(
        color: theme.colorScheme.onSurfaceVariant,
      ),
    ),
  );

  PopupMenuItem<String> row(IconData icon, String label, int count) =>
      PopupMenuItem(
        value: label,
        height: MenuRows.height,
        padding: MenuRows.padding,
        child: MenuRowContent(
          leading: Icon(icon),
          label: label,
          trailing: SizedBox(
            width: 24,
            child: count == 0
                ? null
                : Text(
                    '$count',
                    textAlign: TextAlign.end,
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: theme.colorScheme.primary,
                    ),
                  ),
          ),
        ),
      );

  await showMenu<String>(
    context: anchor,
    position: RelativeRect.fromLTRB(
      origin.dx,
      origin.dy,
      overlay.size.width - origin.dx,
      0,
    ),
    constraints: const BoxConstraints(minWidth: 112, maxWidth: 280),
    items: [
      chatMenuItem(
        value: 'all',
        leading: const Icon(Icons.forum_outlined),
        label: 'All chats',
        checked: true,
      ),
      chatMenuItem(
        value: 'unread',
        leading: const Icon(Icons.mark_chat_unread_outlined),
        label: 'Unread',
        checked: false,
      ),
      chatMenuItem(
        value: 'groups',
        leading: const Icon(Icons.group_outlined),
        label: 'Groups',
        checked: false,
      ),
      const PopupMenuDivider(),
      heading('Categories'),
      for (final category in _Category.values)
        row(category.icon, category.label, _unreadChats(category)),
      const PopupMenuDivider(),
      heading('Networks'),
      for (final network in ['iMessage', 'WhatsApp', 'Signal'])
        chatMenuItem(
          value: network,
          leading: const Icon(Icons.chat_bubble_outline),
          label: network,
          checked: false,
        ),
    ],
  );
}

/// Correcting a category: the chat's menu offers Move to, which opens this
/// sheet. The pick sticks to the sender.
Future<void> _showMoveSheet(BuildContext context) => showModalBottomSheet<void>(
  context: context,
  showDragHandle: true,
  builder: (context) {
    final theme = Theme.of(context);
    return SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 4),
            child: Text('Move 48921 to', style: theme.textTheme.titleLarge),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
            child: Text(
              'Sorted as Updates because it is a short code with a claim '
              'notice. Future messages from 48921 follow your choice.',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          RadioGroup<_Category>(
            groupValue: _Category.updates,
            onChanged: (_) {},
            child: Column(
              children: [
                for (final category in _Category.values)
                  RadioListTile<_Category>(
                    value: category,
                    secondary: Icon(category.icon),
                    title: Text(category.label),
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 24,
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 8),
        ],
      ),
    );
  },
);
