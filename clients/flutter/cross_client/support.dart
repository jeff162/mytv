// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

// The two clients for the cross-client sync tests, which check that a change
// made in one client appears in the other after sync, against the real
// server rather than hand-written replies. The unit tests on each side test
// sync only against their own idea of the other, so a change in what the
// server sends or reads would pass them and fail on a device.
//
// - Run by `npm run test:cross-client` (scripts/crossClientTest.ts), which
//   starts the server's API on a throwaway database and passes its address
//   in MYTV_CROSS_CLIENT_URL. Without it the tests skip, so a plain
//   `flutter test` passes them by. The files run one at a time, because a
//   new profile starts on the household source list when another profile
//   uses it.
// - [WebClient] makes the web app's REST calls (src/lib/api.ts) directly;
//   [Device] is the app's own connect, join, mutation and sync services,
//   with only the widgets left out.
// - Each test makes its own profiles, so the tests share the server without
//   seeing each other's data.
// - Both clients are checked against what the test made, by what they show,
//   not only against each other: a field the server drops is missing from
//   both, and the two would still agree. What they show is compared rather
//   than their rows, which store some of it differently.
// - A sync pulls the server's changes and then refreshes from its snapshot,
//   so a field lost from only one of the two is often put back by the
//   other, on a device as here. Joining reads the snapshot alone, so the
//   join test is the one that catches a snapshot break.
// - Live rather than recorded replies: a recording has to be regenerated
//   whenever what the server sends changes, which is the drift these tests
//   are for.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:uuid/uuid.dart';

import 'package:mytv_flutter/src/generated/protocol.dart';
import 'package:mytv_flutter/src/config/client_config.dart';
import 'package:mytv_flutter/src/contacts/contact_mutation_service.dart';
import 'package:mytv_flutter/src/local/local_database.dart';
import 'package:mytv_flutter/src/local/local_models.dart';
import 'package:mytv_flutter/src/recommendations/recommendation_mutation_service.dart';
import 'package:mytv_flutter/src/server/server_connection_service.dart';
import 'package:mytv_flutter/src/session/session_bootstrap.dart';
import 'package:mytv_flutter/src/shows/fetched_titles.dart';
import 'package:mytv_flutter/src/shows/show_mutation_service.dart';
import 'package:mytv_flutter/src/shows/show_payload_helper.dart';
import 'package:mytv_flutter/src/shows/title_identity.dart';
import 'package:mytv_flutter/src/sources/household_sources_service.dart';
import 'package:mytv_flutter/src/sources/source_mutation_service.dart';
import 'package:mytv_flutter/src/sync/sync_orchestrator.dart';
import 'package:mytv_flutter/src/tmdb/tmdb_service.dart';

import '../test/support/test_database.dart';

const _serverUrl = String.fromEnvironment('MYTV_CROSS_CLIENT_URL');

/// For a test group's `skip`.
final String? skipWithoutServer = _serverUrl.isEmpty
    ? 'Needs a server: run it with `npm run test:cross-client` from the '
          'repository root.'
    : null;

/// What a client shows, by title or name: the tests use each once.
typedef ByName = Map<String, Map<String, Object?>>;

/// Opens the device's database, emptied before each test. Call it first in
/// `main`.
LocalDatabase Function() setUpCrossClient() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late LocalDatabase database;
  setUpAll(() async {
    database = await initializeTestDatabase();
    // The binding answers every real request with an error, for the unit
    // tests' sake; these tests are the ones that talk to a server.
    HttpOverrides.global = null;
  });
  setUp(() async {
    await database.resetAllData();
  });
  return () => database;
}

/// One Flutter device, wired as the app wires it (lib/main.dart) but
/// without the widgets.
class Device {
  Device._(this.database, this.profileId, {String? deviceId})
    : _deviceId = deviceId ?? const Uuid().v4();

  final LocalDatabase database;
  final String profileId;
  final String _deviceId;
  late final ServerConnectionService _connection = ServerConnectionService(
    database: database,
  );
  late final SessionBootstrapService _bootstrap = SessionBootstrapService(
    database: database,
    serverConnectionService: _connection,
  );
  late final SyncOrchestrator _sync = SyncOrchestrator(
    database: database,
    deviceIdProvider: () async => _deviceId,
    profileIdProvider: () async => profileId,
    serverConnectionService: _connection,
  );
  late final ShowMutationService showEdits = ShowMutationService(
    database: database,
    tmdbService: TmdbService(database: database),
    profileIdProvider: () async => profileId,
  );
  late final RecommendationMutationService recommendationEdits =
      RecommendationMutationService(
        database: database,
        profileIdProvider: () async => profileId,
      );
  late final SourceMutationService sourceEdits = SourceMutationService(
    database: database,
    profileIdProvider: () async => profileId,
  );
  late final ContactMutationService contactEdits = ContactMutationService(
    database: database,
    profileIdProvider: () async => profileId,
  );

  /// Connects to the server and joins [profileId], as choosing a server
  /// and then a profile on it does (`_joinProfile` in lib/main.dart).
  static Future<Device> joined(
    LocalDatabase database,
    String profileId, {
    String? deviceId,
  }) async {
    final device = Device._(database, profileId, deviceId: deviceId);
    await database.saveClientConfig(
      const ClientAppConfig(serverBaseUrl: _serverUrl, useMdnsDiscovery: false),
    );
    await device.reconnect();
    await device._sync.joinProfile(profileId);
    await device._bootstrap.setActiveProfileId(profileId);
    return device;
  }

  /// Connects again, as the app does when it starts or comes back to the
  /// foreground, which is when it learns the server's settings.
  Future<void> reconnect() => _bootstrap.connectToConfiguredServer();

  Future<void> sync() => _sync.synchronizeNow();

  /// Edit Profile → Local to device, confirmed (`_showEditProfileDialog` in
  /// lib/main.dart).
  Future<void> takeLocal() => _sync.takeProfileLocal(profileId);

  /// Whether the user still has to say what to do with this device's copy of
  /// a household source list that is gone.
  Future<bool> askedAboutHouseholdCopy() async =>
      (await SessionBootstrapService.storedProfile(
        database,
        profileId,
      ))?.householdSourcesAside !=
      null;

  /// Edit Profile → Sync with server for a Device only profile, which joins
  /// it on the sync that follows.
  Future<void> syncWithServerAgain() async {
    await SessionBootstrapService.setProfilePrivate(
      database,
      profileId,
      private: false,
    );
    await sync();
  }

  /// Answers the dialog for the one row with changes held for the user.
  Future<void> decideHeldRow({required bool keep}) async {
    final row = (await _sync.heldRows()).single;
    await (keep
        ? _sync.keepThisDevicesVersion(row)
        : _sync.useOtherVersion(row));
  }

  late final HouseholdSourcesService _householdSources =
      HouseholdSourcesService(database: database, bootstrapService: _bootstrap);

  /// Joins or leaves the household source list, as the Household switch in
  /// Options does (`_setHouseholdSources` in lib/main.dart), and syncs.
  Future<void> setHouseholdSources(bool use, {String leave = 'restore'}) async {
    final profile = await SessionBootstrapService.storedProfile(
      database,
      profileId,
    );
    if (use) {
      await _householdSources.join(profile!);
    } else {
      await _householdSources.leave(profile!, leave);
    }
    await sync();
  }

  /// The id the profile's sources are kept under here: its own, or the
  /// household list's.
  Future<String> _sourceScopeId() =>
      SessionBootstrapService.sourceScopeId(database, profileId);

  Future<LocalShow> show(String title) async => (await database.getShows(
    profileId: profileId,
  )).singleWhere((show) => show.title == title);

  Future<LocalRecommendation> recommendation(String title) async =>
      (await database.getRecommendations(
        profileId: profileId,
      )).singleWhere((recommendation) => recommendation.title == title);

  Future<LocalSource> source(String name) async => (await database.getSources(
    profileId: await _sourceScopeId(),
  )).singleWhere((source) => source.name == name);

  Future<LocalContact> contact(String name) async =>
      (await database.getContacts(
        profileId: profileId,
      )).singleWhere((contact) => contact.name == name);

  Future<ByName> shows() async {
    final shows = await database.getShows(profileId: profileId);
    return {
      for (final show in shows)
        show.title: _shown(
          ShowPayloadHelper.decodeObjectMap(show.rawJson),
          status: show.status,
          isArchived: show.isArchived,
          service: show.service,
        ),
    };
  }

  /// The stored TMDB details of a title, and when TMDB gave them.
  Future<(Map<String, Object?>?, int?)> titleDetails(int tmdbId) async {
    final title = await database.usedTitle(MediaType.tv, tmdbId);
    return (title?.details, title?.fetchedAt);
  }

  /// Stores [details] as TMDB's answer to this device.
  Future<void> fetched(Map<String, Object?> details) => storeFetchedDetails(
    database,
    mediaType: MediaType.tv,
    tmdbId: details['id']! as int,
    details: details,
  );

  /// When each show was last watched, by title. It is a time each client
  /// sets, so a test checks that the two agree rather than its value.
  Future<Map<String, int?>> lastWatched() async => {
    for (final show in await database.getShows(profileId: profileId))
      show.title: ShowPayloadHelper.asIntValue(
        ShowPayloadHelper.decodeObjectMap(show.rawJson)['lastWatchedAt'],
      ),
  };

  Future<ByName> recommendations() async {
    final recommendations = await database.getRecommendations(
      profileId: profileId,
    );
    return {
      for (final recommendation in recommendations)
        recommendation.title: _recommended(
          ShowPayloadHelper.decodeObjectMap(recommendation.rawJson),
          notes: recommendation.notes,
          service: recommendation.service,
        ),
    };
  }

  Future<ByName> sources() async {
    final sources = await database.getSources(
      profileId: await _sourceScopeId(),
    );
    final names = {for (final source in sources) source.id: source.name};
    return {
      for (final source in sources)
        source.name: {
          'type': source.type,
          'isActive': source.isActive,
          'suspended': source.suspendedAt != null,
          'aliasFor': names[source.aliasForSourceId],
          'providedBy': names[source.providedBySourceId],
        },
    };
  }

  Future<ByName> contacts() async {
    final contacts = await database.getContacts(profileId: profileId);
    return {
      for (final contact in contacts)
        contact.name: {'friendProfileId': contact.friendProfileId},
    };
  }
}

/// The web app's calls to the server, as `src/lib/api.ts` makes them.
class WebClient {
  // Made on first use, once the binding's HTTP block is lifted (see
  // [setUpCrossClient]).
  late final http.Client _client = http.Client();

  Future<Object?> _send(
    String method,
    String path, {
    String? profileId,
    Object? body,
  }) async {
    final request = http.Request(method, Uri.parse('$_serverUrl$path'));
    request.headers['content-type'] = 'application/json';
    request.headers[ApiProtocol.header] = '${ApiProtocol.version}';
    if (profileId != null) request.headers['x-profile-id'] = profileId;
    if (body != null) request.body = jsonEncode(body);
    final response = await http.Response.fromStream(
      await _client.send(request),
    );
    if (response.statusCode != 200) {
      fail('$method $path: ${response.statusCode} ${response.body}');
    }
    return response.body.isEmpty ? null : jsonDecode(response.body);
  }

  /// With [madeOnDevice], as a device adds a profile it made.
  Future<String> createProfile(String name, {String? madeOnDevice}) async {
    final profile = await _send(
      'POST',
      '/api/profiles',
      body: {
        'name': name,
        if (madeOnDevice != null) ...{
          'ownerKind': 'device',
          'ownerDeviceId': madeOnDevice,
          'ownerDeviceName': 'Test phone',
        },
      },
    );
    return (profile as Map)['id'] as String;
  }

  /// The names of the devices a profile can be given to, as the profile
  /// editor's Belongs to choice asks for them.
  Future<List<String?>> deviceNames(String profileId) async => [
    for (final device
        in (await _send('GET', '/api/profiles/$profileId/devices') as List)
            .cast<Map<String, Object?>>())
      device['name'] as String?,
  ];

  /// The profile picker's lists: the household's profiles, and the private
  /// profiles registered from devices.
  Future<({List<String> household, List<String> private})> profileIds() async {
    final profiles = (await _send('GET', '/api/profiles') as List)
        .cast<Map<String, Object?>>();
    // Everyone but the profile it acts as, which is a household one.
    final recipients = (await _send('GET', '/api/share/recipients') as List)
        .cast<Map<String, Object?>>();
    return (
      household: [for (final row in profiles) row['id'] as String],
      private: [
        for (final row in recipients)
          if (row['private'] == true) row['id'] as String,
      ],
    );
  }

  /// Options → Household. Joining merges [profileId]'s sources into the
  /// household list; leaving goes back to its old list.
  Future<void> setHouseholdSources(String profileId, bool on) => _send(
    'PUT',
    '/api/profiles/$profileId/household-sources',
    profileId: profileId,
    body: {'useHouseholdSources': on, if (!on) 'householdLeave': 'restore'},
  );

  /// Options → Search for Matches When Adding Shows.
  Future<void> setSearchForMatches(String profileId, bool on) => _send(
    'PATCH',
    '/api/profiles/$profileId',
    profileId: profileId,
    body: {'searchForMatches': on},
  );

  Future<bool> searchForMatches(String profileId) async =>
      (await _send('GET', '/api/profiles') as List)
          .cast<Map<String, Object?>>()
          .singleWhere((row) => row['id'] == profileId)['searchForMatches'] ==
      1;

  /// Deletes a profile, as the profile editor's Delete does.
  Future<void> deleteProfile(String profileId) =>
      _send('DELETE', '/api/profiles/$profileId', profileId: profileId);

  /// Turns Household Sources off everywhere, so the household list is gone
  /// and a test knows who uses the next one. Private profiles are removed
  /// as the profile picker's Remove does.
  Future<void> dropHouseholdList() async {
    for (final row
        in (await _send('GET', '/api/profiles') as List)
            .cast<Map<String, Object?>>()) {
      await setHouseholdSources(row['id'] as String, false);
    }
    for (final id in (await profileIds()).private) {
      await _send('DELETE', '/api/share/private-profiles/$id');
    }
  }

  Future<String> addShow(
    String profileId, {
    required String title,
    required String status,
    MediaType mediaType = MediaType.tv,
    int currentSeason = 1,
    int currentEpisode = 0,
    Map<String, Object?> extra = const {},
  }) async {
    final id = const Uuid().v4();
    await _send(
      'POST',
      '/api/shows',
      profileId: profileId,
      body: {
        'id': id,
        'title': title,
        'mediaType': mediaType.name,
        'status': status,
        'currentSeason': currentSeason,
        'currentEpisode': currentEpisode,
        ...extra,
      },
    );
    return id;
  }

  /// With [progress], sends the progress version this page last saw, as
  /// the web app does with a change of position.
  Future<void> updateShow(
    String profileId,
    String id,
    Map<String, Object?> updates, {
    bool progress = false,
  }) async {
    final rows = await _send('GET', '/api/shows', profileId: profileId);
    final row = (rows as List).cast<Map>().singleWhere(
      (row) => row['id'] == id,
    );
    await _send(
      'PATCH',
      '/api/shows/$id',
      profileId: profileId,
      body: {
        ...updates,
        if (progress) 'baseVersions': {'progress': row['progressVersion']},
      },
    );
  }

  Future<void> deleteShow(String profileId, String id) =>
      _send('DELETE', '/api/shows/$id', profileId: profileId);

  Future<String> addRecommendation(
    String profileId, {
    required String title,
    String? notes,
    String? service,
    MediaType mediaType = MediaType.tv,
  }) async {
    final id = const Uuid().v4();
    await _send(
      'POST',
      '/api/recommendations',
      profileId: profileId,
      body: {
        'id': id,
        'title': title,
        'notes': notes,
        'service': service,
        'mediaType': mediaType.name,
      },
    );
    return id;
  }

  Future<void> acceptRecommendation(String profileId, String id) => _send(
    'POST',
    '/api/recommendations/$id/accept',
    profileId: profileId,
    body: const {'service': null},
  );

  Future<void> deleteRecommendation(String profileId, String id) =>
      _send('DELETE', '/api/recommendations/$id', profileId: profileId);

  Future<String> addSource(
    String profileId, {
    required String name,
    String type = 'streaming',
    String? aliasForSourceId,
    String? providedBySourceId,
  }) async {
    final id = const Uuid().v4();
    await _send(
      'POST',
      '/api/sources',
      profileId: profileId,
      body: {
        'id': id,
        'name': name,
        'type': type,
        'isActive': 1,
        'networkName': null,
        'aliasForSourceId': ?aliasForSourceId,
        'providedBySourceId': ?providedBySourceId,
      },
    );
    return id;
  }

  Future<void> updateSource(
    String profileId,
    String id,
    Map<String, Object?> updates,
  ) => _send('PATCH', '/api/sources/$id', profileId: profileId, body: updates);

  /// Pausing a source on the Sources page, which also switches it off.
  Future<void> pauseSource(String profileId, String id) => updateSource(
    profileId,
    id,
    {'isActive': 0, 'suspendedAt': DateTime.now().millisecondsSinceEpoch},
  );

  Future<void> resumeSource(String profileId, String id) =>
      updateSource(profileId, id, {'isActive': 1, 'suspendedAt': null});

  Future<void> deleteSource(String profileId, String id) =>
      _send('DELETE', '/api/sources/$id', profileId: profileId);

  Future<String> addContact(
    String profileId, {
    required String name,
    String? friendProfileId,
  }) async {
    final id = const Uuid().v4();
    await _send(
      'POST',
      '/api/contacts',
      profileId: profileId,
      body: {'id': id, 'name': name, 'friendProfileId': friendProfileId},
    );
    return id;
  }

  Future<void> renameContact(String profileId, String id, String name) => _send(
    'PATCH',
    '/api/contacts/$id',
    profileId: profileId,
    body: {'name': name},
  );

  Future<void> deleteContact(String profileId, String id) =>
      _send('DELETE', '/api/contacts/$id', profileId: profileId);

  Future<ByName> shows(String profileId) async {
    final rows = await _send('GET', '/api/shows', profileId: profileId);
    return {
      for (final row in (rows as List).cast<Map<String, Object?>>())
        row['title'] as String: _shown(
          row,
          status: row['status'] as String,
          isArchived: row['isArchived'] == 1,
          service: row['service'] as String?,
        ),
    };
  }

  /// The TMDB details a show's page reads, by title.
  Future<Map<String, Object?>> showDetails(String profileId) async {
    final rows = await _send('GET', '/api/shows', profileId: profileId);
    return {
      for (final row in (rows as List).cast<Map<String, Object?>>())
        row['title'] as String: jsonDecode(
          row['tmdbData'] as String? ?? 'null',
        ),
    };
  }

  /// When each show was last watched, by title, as [Device.lastWatched].
  Future<Map<String, int?>> lastWatched(String profileId) async {
    final rows = await _send('GET', '/api/shows', profileId: profileId);
    return {
      for (final row in (rows as List).cast<Map<String, Object?>>())
        row['title'] as String: ShowPayloadHelper.asIntValue(
          row['lastWatchedAt'],
        ),
    };
  }

  Future<ByName> recommendations(String profileId) async {
    final rows = await _send(
      'GET',
      '/api/recommendations',
      profileId: profileId,
    );
    return {
      for (final row in (rows as List).cast<Map<String, Object?>>())
        row['title'] as String: _recommended(
          row,
          notes: row['notes'] as String?,
          service: row['service'] as String?,
        ),
    };
  }

  /// The profile's sources, or the household's while household sources
  /// are on.
  Future<ByName> sources(String profileId) async {
    final rows =
        (await _send('GET', '/api/sources', profileId: profileId) as List)
            .cast<Map<String, Object?>>();
    final names = {for (final row in rows) row['id']: row['name']};
    return {
      for (final row in rows)
        row['name'] as String: {
          'type': row['type'],
          'isActive': row['isActive'] == 1,
          'suspended': row['suspendedAt'] != null,
          'aliasFor': names[row['aliasForSourceId']],
          'providedBy': names[row['providedBySourceId']],
        },
    };
  }

  Future<String> sourceId(String profileId, String name) async {
    final rows = await _send('GET', '/api/sources', profileId: profileId);
    return (rows as List).cast<Map>().singleWhere(
          (row) => row['name'] == name,
        )['id']
        as String;
  }

  Future<ByName> contacts(String profileId) async {
    final rows = await _send('GET', '/api/contacts', profileId: profileId);
    return {
      for (final row in (rows as List).cast<Map<String, Object?>>())
        row['name'] as String: {'friendProfileId': row['friendProfileId']},
    };
  }
}

/// What a show's card and details show, from a show's fields as either
/// client holds them.
Map<String, Object?> _shown(
  Map<String, Object?> fields, {
  required String status,
  required bool isArchived,
  required String? service,
}) => {
  'status': status,
  'isArchived': isArchived,
  'mediaType': ShowPayloadHelper.mediaTypeOf(fields).name,
  'service': _text(service),
  'currentSeason': ShowPayloadHelper.asIntValue(fields['currentSeason']),
  'currentEpisode': ShowPayloadHelper.asIntValue(fields['currentEpisode']),
  'lastAcknowledgedEpisode': _text(fields['lastAcknowledgedEpisode']),
  'watchingSpecials':
      ShowPayloadHelper.asBoolValue(fields['watchingSpecials']) ?? false,
  'marks': _marks(fields['marks']),
  'comments': _text(fields['comments']),
  'rating': ShowPayloadHelper.asIntValue(fields['rating']),
};

/// A show's episode marks as "S0E1 watched", in episode order.
List<String> _marks(Object? marks) => [
  for (final mark in (marks as List? ?? const []).cast<Map>())
    'S${mark['seasonNumber']}E${mark['episodeNumber']} ${mark['state']}',
]..sort();

/// What a show made by the test should show, in the shape the clients'
/// `shows()` give.
Map<String, Object?> expectedShow({
  required String status,
  MediaType mediaType = MediaType.tv,
  String? service,
  int season = 1,
  int episode = 0,
  String? lastAcknowledgedEpisode,
  bool watchingSpecials = false,
  List<String> marks = const [],
  String? comments,
  int? rating,
  bool archived = false,
}) => {
  'status': status,
  'isArchived': archived,
  'mediaType': mediaType.name,
  'service': service,
  'currentSeason': season,
  'currentEpisode': episode,
  'lastAcknowledgedEpisode': lastAcknowledgedEpisode,
  'watchingSpecials': watchingSpecials,
  'marks': marks,
  'comments': comments,
  'rating': rating,
};

Map<String, Object?> _recommended(
  Map<String, Object?> fields, {
  required String? notes,
  required String? service,
}) => {
  'notes': _text(notes),
  'service': _text(service),
  'mediaType': ShowPayloadHelper.mediaTypeOf(fields).name,
};

Map<String, Object?> expectedRecommendation({
  String? notes,
  String? service,
  MediaType mediaType = MediaType.tv,
}) => {'notes': notes, 'service': service, 'mediaType': mediaType.name};

/// What a source made by the test should show: its links by the other
/// source's name.
Map<String, Object?> expectedSource({
  String type = 'streaming',
  bool paused = false,
  String? aliasFor,
  String? providedBy,
}) => {
  'type': type,
  'isActive': !paused,
  'suspended': paused,
  'aliasFor': aliasFor,
  'providedBy': providedBy,
};

Map<String, Object?> expectedContact({String? friendProfileId}) => {
  'friendProfileId': friendProfileId,
};

/// Empty text shows as nothing in both clients.
String? _text(Object? value) {
  final text = ShowPayloadHelper.asStringValue(value)?.trim();
  return text == null || text.isEmpty ? null : text;
}
