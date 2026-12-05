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
// In build/chat_categories/mailstyle/:
//
//   <theme>_mail_<all|updates>     option A as an Apple Mail-style category
//                                  bar: icon-only buttons, the selected one
//                                  widened to icon, label and count
//   <theme>_compare_<all|updates>  the filter chip row on the left, the
//                                  Mail-style bar on the right
//   dark_mail_personal_360         the bar on a 360 dp phone
//
// In build/chat_categories/bundles/:
//
//   <theme>_bundles           Personal chats listed, and Updates, Codes,
//                             Offers and Junk each collapsed into one row,
//                             placed by its newest message; the Codes row
//                             shows a fresh code with its Copy button
//   <theme>_bundle_updates    the Updates bundle opened
//   <theme>_bundles_mail_bar  bundles under the Mail-style bar
//
// In build/chat_categories/final/:
//
//   <theme>_bundle_icons      the bundle avatars with why each icon, and an
//                             opened bundle's title
//   <theme>_settings_chat     Settings > Chat, its Chat list section with a
//                             Categories row
//   <theme>_settings_bundles  Settings > Chat > Categories: the master
//                             switch and one switch per category, all on
//   <theme>_settings_bundles_offers_off   the same with Offers off
//   <theme>_bundles_offers_off            the chat list with Offers off: its
//                                         chats are ordinary rows again
//   <theme>_bundles_codes_later           10 minutes on: the Codes row is
//                                         an ordinary row, no Copy button
//   <theme>_bundle_codes                  the Codes list opened from its row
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
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat_list/chat_filter_menu.dart';
import 'package:fluffychat/pages/chat_list/chat_list.dart';
import 'package:fluffychat/utils/one_time_code.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:fluffychat/widgets/menu_row.dart';
import 'package:fluffychat/widgets/settings_list.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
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
  personal('Personal', Icons.person_outline, Color(0xFF1A73E8)),
  updates('Updates', Icons.receipt_long_outlined, Color(0xFF8E44AD)),
  codes('Codes', Icons.pin_outlined, Color(0xFF188038)),
  offers('Offers', Icons.sell_outlined, Color(0xFFD93025)),

  /// Likely scams: a bundle only, silent, its unread count on its row. Not
  /// offered as a filter chip, tab or menu row.
  junk('Junk', Icons.report_outlined, Color(0xFF5F6368));

  /// The categories the chip row, tabs, menu and move sheet offer.
  static List<_Category> get filters =>
      values.where((c) => c != junk).toList();

  const _Category(this.label, this.icon, this.seed);
  final String label;
  final IconData icon;

  /// The hue of the category's selected button in the Mail-style bar, made
  /// into a tonal container by [ColorScheme.fromSeed].
  final Color seed;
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
  String? brand,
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
  String? brand,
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
  brand: brand,
);

/// The people in the mockups: fictional, common US names, kept in one
/// place so they can follow the shared list the store listings use.
const _people = (
  pinned: 'Emily Carter',
  traveller: 'Jake Miller',
  hiker: 'Megan Hayes',
  reader: 'Ryan Parker',
  climber: 'Lauren',
  parent: 'Mom',
);

/// The businesses: invented names, and short codes in the 555xx block
/// (no US short code range is set aside for fiction, so these are picked
/// to read as made up, like 555 phone numbers).
const _brands = (
  bank: 'Quillfield Bank',
  pharmacy: 'Brindlewood Pharmacy',
  store: 'Larkspur Home',
  grocer: 'Pantryhop',
  insurer: 'Wexmoor Health',
  parking: 'Curbly',
  dentist: 'Fernhill Dental',
  app: 'Tandemly',
  gym: 'Kettleridge Fitness',
);

final _chats = <_Chat>[
  _c('!emily:x', _people.pinned, '@imessage_tel=3a+13125550101:x', 'iMessage', [
    'want to grab dinner thursday?',
    'yes! the ramen place?',
    'perfect, 7pm. I will book it',
  ], 3, _Category.personal, unread: 1, pinned: true),
  _c('!jake:x', _people.traveller, '@whatsapp_13125550102:x', 'WhatsApp', [
    'landing at 6:10',
    'I will be at arrivals',
  ], 70, _Category.personal, pinned: true),
  _c('!fam:x', 'Family', '@imessage_tel=3a+13125550103:x', 'iMessage', [
    'who is bringing the pie on sunday?',
  ], 95, _Category.personal, pinned: true, group: true, speaker: _people.parent),
  _c('!otp:x', '55501', '@gmessages_tel=3a55501:x', 'Google Messages', [
    'Your ${_brands.bank} code is 482913. It expires in 10 minutes. '
        'Do not share it.',
  ], 1, _Category.codes, unread: 1, brand: _brands.bank),
  _c('!megan:x', _people.hiker, '@signal_7f3a:x', 'Signal', [
    'sent you the photos from the hike',
  ], 12, _Category.personal, unread: 2),
  _c('!rx:x', '55502', '@gmessages_tel=3a55502:x', 'Google Messages', [
    '${_brands.pharmacy}: Your prescription is ready for pickup at '
        '4120 N Broadway. Reply STOP to opt out.',
  ], 25, _Category.updates, unread: 1),
  _c('!ship:x', '55503', '@gmessages_tel=3a55503:x', 'Google Messages', [
    'Your package from ${_brands.store} arrives today by 8pm. '
        'Track: trk.example/1Z99',
  ], 41, _Category.updates, unread: 1),
  _c('!climb:x', 'Climbing crew', '@whatsapp_13125550104:x', 'WhatsApp', [
    'gym at 6 tomorrow?',
    'in',
    'same, see you there',
  ], 55, _Category.personal, group: true, speaker: _people.climber),
  _c('!promo:x', '55504', '@gmessages_tel=3a55504:x', 'Google Messages', [
    '${_brands.grocer}: 30% off your next order this weekend with code '
        'SAVE30. Reply STOP to end',
  ], 130, _Category.offers, unread: 1),
  _c('!claim:x', '55505', '@gmessages_tel=3a55505:x', 'Google Messages', [
    '${_brands.insurer}: Your claim(s) have been processed. '
        'Details at wexmoor.example/c',
  ], 190, _Category.updates),
  _c('!park:x', _brands.parking, '@gmessages_Curbly:x', 'Google Messages', [
    '${_brands.parking}: Thanks for parking at Wacker Garage. Total '
        '\$14.00. Receipt: curbly.example/r/8KQ2',
  ], 300, _Category.updates),
  _c(
    '!dent:x',
    '+1 (773) 555-0142',
    '@gmessages_tel=3a+17735550142:x',
    'Google Messages',
    [
      'Hi, this is ${_brands.dentist} confirming your cleaning Tue Dec 9 '
          'at 3:30pm. Reply C to confirm.',
    ],
    420,
    _Category.updates,
  ),
  _c('!ryan:x', _people.reader, '@signal_9b21:x', 'Signal', [
    'did you finish the book?',
    'two chapters left, no spoilers',
  ], 1300, _Category.personal),
  _c('!appcode:x', _brands.app, '@gmessages_Tandemly:x', 'Google Messages', [
    'Your ${_brands.app} verification code is 582014.',
  ], 600, _Category.codes, brand: _brands.app),
  _c('!toll:x', '+12095550133', '@gmessages_tel=3a+12095550133:x',
      'Google Messages', [
    'State Toll Services: You have an unpaid toll of \$4.15. Pay now to '
        'avoid a \$50 fee: toll-pay.example',
  ], 200, _Category.junk, unread: 1),
  _c('!linda:x', '+14085550111', '@gmessages_tel=3a+14085550111:x',
      'Google Messages', [
    'Hi Linda, are we still on for golf this Saturday?',
  ], 900, _Category.junk, unread: 1),
  _c('!gym:x', '55506', '@gmessages_tel=3a55506:x', 'Google Messages', [
    '${_brands.gym}: Your first month free when you join by Sunday! '
        'Msg&data rates may apply. Reply STOP to opt out',
  ], 1700, _Category.offers),
];

int _unreadChats(_Category? category) => _chats
    .where((c) => c.unread > 0 && (category == null || c.category == category))
    .length;

void main() {
  late _Client client;
  final out = Directory(_out);

  setUpAll(() async {
    await loadAppFonts();
    out.createSync(recursive: true);
  });

  setUp(() async {
    client = await setUpFakeChatList(
      'chat categories mockup',
      create: (name, database) => _Client(name, database: database),
    );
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

  void setSize(WidgetTester tester, double height, {double width = _width}) {
    tester.view.physicalSize = Size(width, height) * _dpr;
    tester.view.devicePixelRatio = _dpr;
  }

  /// [child] alone, full width and [height] tall, on the app's surface.
  Future<img.Image> strip(
    WidgetTester tester,
    Brightness brightness,
    double height,
    Widget child, {
    double width = _width,
  }) async {
    setSize(tester, height, width: width);
    await tester.pumpWidget(
      RepaintBoundary(
        key: const ValueKey('shot'),
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          // A navigator under the theme, for widgets that need an overlay
          // (tooltips, an app bar's back button).
          builder: (context, navigator) => Theme(
            data: FluffyThemes.buildTheme(context, brightness),
            child: navigator!,
          ),
          home: Builder(
            builder: (context) => Material(
              color: Theme.of(context).colorScheme.surface,
              child: child,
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

  /// Collapses Updates, Codes, Offers and Junk into one row each, as
  /// bundle rooms standing in for the rows a build would draw: named for
  /// the category, its icon as the avatar, the newest message with its
  /// sender as the preview, and the unread chats inside as the count. The
  /// chats they hold leave the list.
  ///
  /// There is only ever one Codes row. While its newest code is under 10
  /// minutes old the row shows the sender and the code, with the Copy
  /// button; tapping the row opens the Codes list. With [codesLater] it is
  /// 10 minutes on: the Copy button is gone (here the row is read, which is
  /// what hides the button in the list as built) and the preview is the
  /// message as sent.
  ///
  /// The categories in [off] are switched off in settings: their chats stay
  /// in the list as ordinary rows.
  Future<void> bundle(
    WidgetTester tester,
    Brightness brightness, {
    Set<_Category> off = const {},
    bool codesLater = false,
  }) async {
    final now = DateTime(2026, 12, 4, 9, 41);
    final media = <String, Uint8List>{};
    for (final category in _Category.values.skip(1)) {
      if (off.contains(category)) continue;
      final icon = await strip(
        tester,
        brightness,
        48,
        _BundleAvatar(category),
        width: 48,
      );
      // Keyed by theme too: the image cache outlives a test.
      final mediaId = '${category.name}-${brightness.name}';
      media[mediaId] = img.encodePng(icon);
      final inside = _chats
          .where((c) => c.category == category)
          .toList();
      if (inside.isEmpty) continue;
      final newest = inside.reduce(
        (a, b) => a.minutesAgo <= b.minutesAgo ? a : b,
      );
      client.rooms.removeWhere((room) => inside.any((c) => c.id == room.id));
      final room = addFakeChat(
        client,
        '!bundle-${category.name}:x',
        category.label,
      );
      room.setState(
        StrippedStateEvent(
          type: EventTypes.RoomAvatar,
          content: {'url': 'mxc://x/$mediaId'},
          senderId: '@me:x',
          stateKey: '',
        ),
      );
      room.setState(
        StrippedStateEvent(
          type: EventTypes.RoomMember,
          content: {
            'membership': 'join',
            'displayname': newest.brand ?? newest.name,
          },
          senderId: newest.ghost,
          stateKey: newest.ghost,
        ),
      );
      final codes = category == _Category.codes;
      final fresh = codes && !codesLater && newest.minutesAgo < 10;
      room.setMessages(
        [
          if (fresh)
            'Code ${findOneTimeCode(newest.messages.last)}'
          else
            newest.messages.last,
        ],
        partner: newest.ghost,
        end: now.subtract(Duration(minutes: newest.minutesAgo)),
      );
      room.notificationCount = codes && codesLater
          ? 0
          : inside.where((c) => c.unread > 0).length;
    }
    // The list keeps the client's order, newest first as a sync leaves it,
    // so each bundle takes the place of its newest message.
    client.rooms.sort(
      (a, b) => b.latestEventReceivedTime.compareTo(a.latestEventReceivedTime),
    );
    client.serve(media);
  }

  /// The real chat list, [height] tall, narrowed to [category] when given;
  /// [then] runs with the list on screen before it is captured.
  Future<img.Image> list(
    WidgetTester tester,
    Brightness brightness, {
    double height = _height,
    double width = _width,
    _Category? category,
    bool bundled = false,
    bool codesLater = false,
    Set<_Category> off = const {},
    Future<void> Function(BuildContext context)? then,
  }) async {
    if (bundled) {
      await bundle(tester, brightness, off: off, codesLater: codesLater);
    }
    setSize(tester, height, width: width);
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

  /// [images] side by side with a 24 px gutter, for comparing.
  img.Image beside(List<img.Image> images) {
    const gutter = 24;
    final width =
        images.fold(0, (sum, i) => sum + i.width) +
        gutter * (images.length - 1);
    final height = images
        .map((i) => i.height)
        .reduce((a, b) => a > b ? a : b);
    final result = img.Image(width: width, height: height, numChannels: 4);
    img.fill(result, color: img.ColorRgba8(128, 128, 128, 255));
    var x = 0;
    for (final image in images) {
      img.compositeImage(result, image, dstX: x);
      x += image.width + gutter;
    }
    return result;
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
      (File('${out.path}/$name.png')..parent.createSync(recursive: true))
          .writeAsBytesSync(img.encodePng(image));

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

    for (final selected in [null, _Category.updates]) {
      final name = selected?.name ?? 'all';
      testWidgets('$theme mail bar $name', (tester) async {
        const height = 56.0;
        final chips = await strip(
          tester,
          brightness,
          height,
          _ChipRow(selected: selected),
        );
        final bar = await strip(
          tester,
          brightness,
          height,
          _MailBar(selected: selected),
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
        final mail = splice(all, bar, below);
        save('mailstyle/${theme}_mail_$name', mail);
        save(
          'mailstyle/${theme}_compare_$name',
          beside([splice(all, chips, below), mail]),
        );
      });
    }

    testWidgets('$theme bundles', (tester) async {
      save(
        'bundles/${theme}_bundles',
        await list(tester, brightness, bundled: true),
      );
    });

    testWidgets('$theme bundle opened', (tester) async {
      final header = await strip(
        tester,
        brightness,
        _header,
        const _BundleHeader(_Category.updates),
      );
      final updates = await list(
        tester,
        brightness,
        category: _Category.updates,
      );
      img.compositeImage(updates, header);
      save('bundles/${theme}_bundle_updates', updates);
    });

    testWidgets('$theme bundles with mail bar', (tester) async {
      const height = 56.0;
      final bar = await strip(
        tester,
        brightness,
        height,
        const _MailBar(selected: null),
      );
      final bundles = await list(
        tester,
        brightness,
        height: _height - height,
        bundled: true,
      );
      save(
        'bundles/${theme}_bundles_mail_bar',
        splice(bundles, bar, bundles),
      );
    });

    testWidgets('$theme settings', (tester) async {
      save(
        'final/${theme}_settings_chat',
        await strip(tester, brightness, _height, const _ChatSettings()),
      );
      save(
        'final/${theme}_settings_bundles',
        await strip(tester, brightness, _height, const _BundleSettings()),
      );
      save(
        'final/${theme}_settings_bundles_offers_off',
        await strip(
          tester,
          brightness,
          _height,
          const _BundleSettings(off: {_Category.offers}),
        ),
      );
    });

    testWidgets('$theme codes 10 minutes later', (tester) async {
      save(
        'final/${theme}_bundles_codes_later',
        await list(tester, brightness, bundled: true, codesLater: true),
      );
    });

    testWidgets('$theme codes opened', (tester) async {
      final header = await strip(
        tester,
        brightness,
        _header,
        const _BundleHeader(_Category.codes),
      );
      final codes = await list(tester, brightness, category: _Category.codes);
      img.compositeImage(codes, header);
      save('final/${theme}_bundle_codes', codes);
    });

    testWidgets('$theme bundles with offers off', (tester) async {
      save(
        'final/${theme}_bundles_offers_off',
        await list(
          tester,
          brightness,
          bundled: true,
          off: {_Category.offers},
        ),
      );
    });

    testWidgets('$theme icon sheet', (tester) async {
      save(
        'final/${theme}_bundle_icons',
        await strip(tester, brightness, 420, const _IconSheet()),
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

  testWidgets('dark mail bar at 360', (tester) async {
    const width = 360.0;
    const height = 56.0;
    final bar = await strip(
      tester,
      Brightness.dark,
      height,
      const _MailBar(selected: _Category.personal),
      width: width,
    );
    final chats = await list(
      tester,
      Brightness.dark,
      width: width,
      height: _height - height,
    );
    save('mailstyle/dark_mail_personal_360', splice(chats, bar, chats));
  });
}

/// A client that serves the bundle avatars by media ID, so the bundle rows
/// load them as the app loads any room avatar. Anything else is not found.
class _Client extends FakeChatListClient {
  _Client(super.clientName, {required super.database});

  @override
  bool isLogged() => true;

  void serve(Map<String, Uint8List> media) {
    homeserver = Uri.parse('https://x.example');
    httpClient = MockClient((request) async {
      final path = request.url.path;
      if (path.endsWith('/versions')) {
        return http.Response(
          '{"versions":["v1.11"]}',
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      for (final entry in media.entries) {
        if (path.endsWith('/x/${entry.key}')) {
          return http.Response.bytes(entry.value, 200);
        }
      }
      return http.Response('{"errcode":"M_NOT_FOUND"}', 404);
    });
  }
}

/// [category]'s colours in the current brightness: its seed made into a
/// Material 3 scheme, so each category keeps one hue in light and dark.
ColorScheme _schemeOf(BuildContext context, _Category category) {
  final theme = Theme.of(context);
  final scheme = ColorScheme.fromSeed(
    seedColor: category.seed,
    brightness: theme.brightness,
  );
  // Junk takes the theme's neutral container: a grey seed comes out blue.
  if (category != _Category.junk) return scheme;
  return scheme.copyWith(
    primaryContainer: theme.colorScheme.surfaceContainerHighest,
    onPrimaryContainer: theme.colorScheme.onSurfaceVariant,
  );
}

/// Option A in the style of Apple Mail's category bar (iOS 18.2): every
/// category is a stadium-shaped button in one row that always fits; the
/// unselected ones show only their icon with an unread badge, and the
/// selected one takes the rest of the row and shows its icon, label and
/// count in its own colour. In the app the width change would animate
/// (300 ms, emphasized curve).
class _MailBar extends StatelessWidget {
  final _Category? selected;
  const _MailBar({required this.selected});

  static const double _collapsed = 44;
  static const double _gap = 4;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final items = <_Category?>[null, ..._Category.filters];

    Widget button(_Category? item) {
      final isSelected = item == selected;
      final icon = item?.icon ?? Icons.all_inbox_outlined;
      final label = item?.label ?? 'All';
      final unread = item == null ? 0 : _unreadChats(item);
      if (!isSelected) {
        return Container(
          height: 40,
          decoration: ShapeDecoration(
            shape: const StadiumBorder(),
            color: theme.colorScheme.surfaceContainerHighest,
          ),
          alignment: Alignment.center,
          child: Badge.count(
            count: unread,
            isLabelVisible: unread > 0,
            child: Icon(icon, color: theme.colorScheme.onSurfaceVariant),
          ),
        );
      }
      final scheme = item == null ? theme.colorScheme : _schemeOf(context, item);
      return Container(
        height: 40,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: ShapeDecoration(
          shape: const StadiumBorder(),
          color: scheme.primary,
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 20, color: scheme.onPrimary),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelLarge?.copyWith(
                  color: scheme.onPrimary,
                ),
              ),
            ),
            if (unread > 0) ...[
              const SizedBox(width: 6),
              Badge.count(
                count: unread,
                backgroundColor: scheme.onPrimary,
                textColor: scheme.primary,
              ),
            ],
          ],
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Row(
        children: [
          for (final (i, item) in items.indexed) ...[
            if (i > 0) const SizedBox(width: _gap),
            if (item == selected)
              Expanded(child: button(item))
            else
              SizedBox(width: _collapsed, child: button(item)),
          ],
        ],
      ),
    );
  }
}

/// A bundle row's avatar: the category's icon on its tonal container.
class _BundleAvatar extends StatelessWidget {
  final _Category category;
  const _BundleAvatar(this.category);

  @override
  Widget build(BuildContext context) {
    final scheme = _schemeOf(context, category);
    return Container(
      color: scheme.primaryContainer,
      alignment: Alignment.center,
      child: Icon(category.icon, size: 26, color: scheme.onPrimaryContainer),
    );
  }
}

/// An opened bundle's header: back, the category's name, and Mark all as
/// read for the chats inside.
class _BundleHeader extends StatelessWidget {
  final _Category category;
  const _BundleHeader(this.category);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Row(
        children: [
          IconButton(onPressed: () {}, icon: const Icon(Icons.arrow_back)),
          const SizedBox(width: 4),
          Expanded(
            child: Text(category.label, style: theme.textTheme.titleLarge),
          ),
          IconButton(
            onPressed: () {},
            icon: const Icon(Icons.mark_chat_read_outlined),
          ),
          IconButton(onPressed: () {}, icon: const Icon(Icons.more_vert)),
        ],
      ),
    );
  }
}

/// The bundle icons side by side as they would sit in the list: each
/// bundle's avatar, name and why its icon was picked, then an opened
/// bundle's title with the same icon.
class _IconSheet extends StatelessWidget {
  const _IconSheet();

  static const _bundles = [
    (
      'Updates',
      Icons.receipt_long_outlined,
      Color(0xFF8E44AD),
      'receipt_long: orders, bills, pharmacy, trips',
    ),
    (
      'Codes',
      Icons.pin_outlined,
      Color(0xFF188038),
      'pin: a number to type in; not push_pin',
    ),
    ('Offers', Icons.sell_outlined, Color(0xFFD93025), 'sell: a price tag'),
    (
      'Junk',
      Icons.report_outlined,
      null,
      'report: likely scams, silent, unread count shown',
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final (label, icon, seed, why) in _bundles)
          Builder(
            builder: (context) {
              final scheme = seed == null
                  ? _schemeOf(context, _Category.junk)
                  : ColorScheme.fromSeed(
                      seedColor: seed,
                      brightness: theme.brightness,
                    );
              return ListTile(
                minTileHeight: 72,
                leading: CircleAvatar(
                  radius: 24,
                  backgroundColor: scheme.primaryContainer,
                  child: Icon(icon, size: 26, color: scheme.onPrimaryContainer),
                ),
                title: Text(label, style: theme.textTheme.titleMedium),
                subtitle: Text(why),
              );
            },
          ),
        const Divider(),
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 4, 4, 0),
          child: Row(
            children: [
              IconButton(onPressed: () {}, icon: const Icon(Icons.arrow_back)),
              const SizedBox(width: 4),
              Icon(
                Icons.receipt_long_outlined,
                color: ColorScheme.fromSeed(
                  seedColor: const Color(0xFF8E44AD),
                  brightness: theme.brightness,
                ).primary,
              ),
              const SizedBox(width: 8),
              Text('Updates', style: theme.textTheme.titleLarge),
            ],
          ),
        ),
      ],
    );
  }
}

/// Settings > Chat as built, its Chat list section gaining a Categories row
/// that opens [_BundleSettings]. The switches of the rows already there
/// are drawn as their settings would show them by default.
class _ChatSettings extends StatelessWidget {
  const _ChatSettings();

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    SettingsTile toggle(String title, {String? subtitle, bool on = false}) =>
        SettingsTile(
          title: Text(title),
          subtitle: subtitle == null ? null : Text(subtitle),
          trailing: Switch(value: on, onChanged: (_) {}),
        );
    return SettingsPage(
      title: l10n.chat,
      nested: true,
      children: [
        SettingsSectionHeader(l10n.settingsChatList),
        SettingsGroup(
          children: [
            SettingsTile(
              leading: const Icon(Icons.receipt_long_outlined),
              title: const Text('Categories'),
              subtitle: const Text('On: Updates, Codes, Offers, Junk'),
              onTap: () {},
              trailing: SettingsTile.chevron,
            ),
            toggle(
              l10n.suggestContactsFromChats,
              subtitle: l10n.suggestContactsFromChatsDescription,
              on: true,
            ),
            toggle(
              l10n.openSpacesAsChatList,
              subtitle: l10n.openSpacesAsChatListDescription,
            ),
            toggle(l10n.hideRoomsInSpaces),
            SettingsTile(
              title: Text(l10n.mergedContacts),
              subtitle: Text(l10n.mergedContactsDescription),
              onTap: () {},
              trailing: SettingsTile.chevron,
            ),
          ],
        ),
      ],
    );
  }
}

/// Settings > Chat > Categories: a master switch, then one switch per category
/// with its icon, all on by default. A bundle switched off puts its chats
/// back in the list as ordinary rows. Synced through account data.
class _BundleSettings extends StatelessWidget {
  final Set<_Category> off;
  const _BundleSettings({this.off = const {}});

  static const _examples = {
    _Category.updates: 'Orders, deliveries, bills, pharmacy, trips',
    _Category.codes: 'Verification codes; a new one stays on top for 10 min',
    _Category.offers: 'Sales, coupons and other marketing',
    _Category.junk: 'Likely scams. Never notifies',
  };

  @override
  Widget build(BuildContext context) {
    return SettingsPage(
      title: 'Categories',
      nested: true,
      children: [
        SettingsGroup(
          children: [
            SettingsTile(
              title: const Text('Sort chats into categories'),
              subtitle: const Text(
                'Texts from businesses collapse into one row per category. '
                'People always stay in the list.',
              ),
              trailing: Switch(value: true, onChanged: (_) {}),
            ),
          ],
        ),
        const SettingsSectionHeader(
          'Categories',
          description: 'A category switched off puts its chats back in the '
              'list.',
        ),
        SettingsGroup(
          children: [
            for (final category in _Category.values.skip(1))
              Builder(
                builder: (context) {
                  final scheme = _schemeOf(context, category);
                  return SettingsTile(
                    leading: CircleAvatar(
                      radius: 20,
                      backgroundColor: scheme.primaryContainer,
                      child: Icon(
                        category.icon,
                        size: 22,
                        color: scheme.onPrimaryContainer,
                      ),
                    ),
                    title: Text(category.label),
                    subtitle: Text(_examples[category]!),
                    trailing: Switch(
                      value: !off.contains(category),
                      onChanged: (_) {},
                    ),
                  );
                },
              ),
          ],
        ),
        const SettingsCaption(
          'Synced to your other Seam devices through your Matrix account. '
          'Your homeserver can see these switches and which chats you moved, '
          'not your messages.',
        ),
      ],
    );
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
          for (final category in _Category.filters)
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
    length: _Category.filters.length + 1,
    child: TabBar(
      isScrollable: true,
      tabAlignment: TabAlignment.start,
      tabs: [
        const Tab(text: 'All'),
        for (final category in _Category.filters)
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
      for (final category in _Category.filters)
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
            child: Text('Move 55505 to', style: theme.textTheme.titleLarge),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
            child: Text(
              'Sorted as Updates because it is a short code with a claim '
              'notice. Future messages from 55505 follow your choice.',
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
                for (final category in _Category.filters)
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
