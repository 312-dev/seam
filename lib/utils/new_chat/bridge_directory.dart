// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/utils/bridge_provisioning.dart';
import 'package:fluffychat/utils/new_chat/new_chat_people.dart';
import 'package:http/http.dart' as http;
import 'package:matrix/matrix.dart';

/// The user's bridges, their contact lists and searches, the groups they
/// create and what they look people up by, for New Chat, one per client.
/// Bridges, contacts and whether a bridge reaches someone are kept for
/// [lifetime] so reopening New Chat does not ask every bridge again.
class BridgeDirectory {
  final BridgeProvisioning api;

  BridgeDirectory(this.api);

  static const Duration lifetime = Duration(minutes: 10);

  /// How long one bridge's search may take before it counts as finding
  /// no one.
  static const Duration searchTimeout = Duration(seconds: 8);

  /// The networks whose `search_users` [search] asks, by bridge name or
  /// network ID. mautrix-go stores what a search returns on each person's
  /// ghost, and the LinkedIn bridge returns " (LinkedIn)" for a profile
  /// without a first or last name, so searching it renames ghosts the user
  /// already has. A network is added only once its search is known to give
  /// real names; Xbox's matches the friends list it already holds.
  static const searchNetworks = {'xbox'};

  /// Whether [search] asks [bridge] ([searchNetworks]).
  static bool searches(BridgeInfo bridge) =>
      searchNetworks.contains(bridge.name) ||
      searchNetworks.contains(bridge.networkId);

  static final Expando<BridgeDirectory> _directories = Expando();

  /// The directory of [client]; null while it is not logged in.
  static BridgeDirectory? forClient(Client client) {
    final homeserver = client.homeserver;
    final accessToken = client.accessToken;
    final userId = client.userID;
    if (homeserver == null || accessToken == null || userId == null) {
      return null;
    }
    final known = _directories[client];
    if (known != null &&
        known.api.accessToken == accessToken &&
        known.api.homeserver == homeserver) {
      return known;
    }
    return _directories[client] = BridgeDirectory(
      BridgeProvisioning(
        httpClient: client.httpClient,
        homeserver: homeserver,
        accessToken: accessToken,
        userId: userId,
      ),
    );
  }

  Future<List<BridgeInfo>>? _bridges;
  Future<List<BridgeContactInput>>? _contacts;
  final Map<String, Future<List<BridgeContactInput>>> _contactsOf = {};
  DateTime? _fetched;

  bool get _stale =>
      _fetched == null || DateTime.now().difference(_fetched!) > lifetime;

  /// The bridges the user is logged in to.
  Future<List<BridgeInfo>> bridges() {
    if (_stale) {
      _fetched = DateTime.now();
      _contacts = null;
      _contactsOf.clear();
      _cannotSearch.clear();
      _bridges = api.discover();
    }
    return _bridges!;
  }

  final Map<String, Future<Map<String, Object?>?>> _capabilities = {};

  /// [bridge]'s capabilities, asked once per directory; null when they
  /// cannot be read, which is asked again next time.
  Future<Map<String, Object?>?> _capabilitiesOf(BridgeInfo bridge) =>
      _capabilities[bridge.name] ??= api
          .capabilities(bridge)
          .then<Map<String, Object?>?>((json) => json)
          .catchError((Object e) {
            Logs().w('Unable to read the capabilities of ${bridge.name}', e);
            _capabilities.remove(bridge.name);
            return null;
          });

  /// The kinds of group [bridge] can create. A bridge whose capabilities
  /// cannot be read creates none.
  Future<List<BridgeGroupType>> groupTypes(BridgeInfo bridge) async {
    final capabilities = await _capabilitiesOf(bridge);
    return capabilities == null ? const [] : groupTypesOf(capabilities);
  }

  /// What [bridge] can look a person up by: what its capabilities
  /// declare, else what its network is known to take.
  Future<BridgeLookups> lookups(BridgeInfo bridge) async {
    final capabilities = await _capabilitiesOf(bridge);
    return (capabilities == null
            ? null
            : BridgeLookups.fromCapabilities(capabilities)) ??
        BridgeLookups.knownFor(bridge);
  }

  /// Every contact of every bridge that lists them, once all have
  /// answered; [contactsOf] has each bridge's as soon as it answers.
  Future<List<BridgeContactInput>> contacts() async {
    final bridges = await this.bridges();
    return _contacts ??= Future.wait(
      bridges.map(contactsOf),
    ).then((lists) => [for (final list in lists) ...list]);
  }

  /// [bridge]'s contacts, asked once per directory. A bridge that fails or
  /// has no contact list has none.
  Future<List<BridgeContactInput>> contactsOf(BridgeInfo bridge) =>
      _contactsOf[bridge.name] ??= () async {
        try {
          final contacts = await api.contacts(bridge) ?? const [];
          return [
            for (final user in contacts) BridgeContactInput(bridge, user),
          ];
        } catch (e) {
          Logs().w('Unable to list the contacts of ${bridge.name}', e);
          return const <BridgeContactInput>[];
        }
      }();

  /// What `resolve_identifier` answered, by bridge name and identifier, with
  /// when it was asked. An answer, "not found" included, is reused for
  /// [lifetime]; a failure is not kept, so the next ask goes to the bridge.
  final Map<String, ({DateTime asked, Future<BridgeUser?> answer})> _resolved =
      {};

  /// Whether [bridge] reaches [identifier] (see
  /// [BridgeProvisioning.resolveIdentifier]), asked once per [lifetime]:
  /// New Chat asks about the people it lists as the user types, and again
  /// once one is picked, and the iMessage bridge asks Apple each time. Two
  /// asks at once share one request.
  Future<BridgeUser?> resolve(BridgeInfo bridge, String identifier) {
    final key = '${bridge.name} $identifier';
    final known = _resolved[key];
    if (known != null && DateTime.now().difference(known.asked) <= lifetime) {
      return known.answer;
    }
    final answer = api.resolveIdentifier(bridge, identifier);
    final entry = (asked: DateTime.now(), answer: answer);
    _resolved[key] = entry;
    answer.catchError((Object _) {
      if (_resolved[key] == entry) _resolved.remove(key);
      return null;
    });
    return answer;
  }

  /// The bridges that answered `search_users` with `M_UNRECOGNIZED`, which
  /// are not asked again until [bridges] reads them anew, so a bridge
  /// updated to search is asked again once [lifetime] has passed.
  final Set<String> _cannotSearch = {};

  /// The people [bridge] finds for [query] through `search_users`, asked
  /// only of [searchNetworks] but whatever their capabilities say, since
  /// bridges under-declare. None for any other bridge, and when it cannot
  /// search, fails, takes longer than [searchTimeout], or is dropped by
  /// completing [cancel].
  Future<List<BridgeContactInput>> search(
    BridgeInfo bridge,
    String query, {
    Future<void>? cancel,
  }) async {
    if (!searches(bridge) || _cannotSearch.contains(bridge.name)) {
      return const [];
    }
    try {
      final users = await api.searchUsers(
        bridge,
        query,
        limit: searchTimeout,
        abortTrigger: cancel,
      );
      if (users == null) {
        _cannotSearch.add(bridge.name);
        return const [];
      }
      return [for (final user in users) BridgeContactInput(bridge, user)];
    } on http.RequestAbortedException {
      return const [];
    } catch (e) {
      Logs().w('Unable to search the contacts of ${bridge.name}', e);
      return const [];
    }
  }
}
