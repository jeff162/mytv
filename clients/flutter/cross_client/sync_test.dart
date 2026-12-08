// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

// Changes made in one client appear in the other after sync, checked against
// the real server rather than hand-written replies: the unit tests on each
// side test it only against its own idea of the other, so a change in what
// the server sends would pass them and fail on a device.
//
// - Run by `npm run test:cross-client`, which starts the server's API on a
//   throwaway database and passes its address in MYTV_CROSS_CLIENT_URL.
//   Without it the tests skip, so a plain `flutter test` passes them by.
// - The web side is the web app's REST calls (src/lib/api.ts), made
//   directly; the Flutter side is the app's own connect, join, mutation and
//   sync services, with only the widgets left out.
// - Each test makes its own profile, so the tests share the server without
//   seeing each other's data.
// - Both clients are checked against what the test made, by what they show
//   (title, status, progress, notes, rating, archived, media type) rather
//   than by their rows, which store some of it differently.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:uuid/uuid.dart';

import 'package:mytv_flutter/src/auth/auth_service.dart';
import 'package:mytv_flutter/src/config/client_config.dart';
import 'package:mytv_flutter/src/local/local_database.dart';
import 'package:mytv_flutter/src/local/local_models.dart';
import 'package:mytv_flutter/src/recommendations/recommendation_mutation_service.dart';
import 'package:mytv_flutter/src/server/server_connection_service.dart';
import 'package:mytv_flutter/src/session/session_bootstrap.dart';
import 'package:mytv_flutter/src/shows/show_mutation_service.dart';
import 'package:mytv_flutter/src/shows/show_payload_helper.dart';
import 'package:mytv_flutter/src/shows/show_status.dart';
import 'package:mytv_flutter/src/shows/title_identity.dart';
import 'package:mytv_flutter/src/sync/sync_orchestrator.dart';
import 'package:mytv_flutter/src/tmdb/tmdb_service.dart';

import '../test/support/test_database.dart';

const _serverUrl = String.fromEnvironment('MYTV_CROSS_CLIENT_URL');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late LocalDatabase database;
  final web = _Web(_serverUrl);

  setUpAll(() async {
    database = await initializeTestDatabase();
    // The binding answers every real request with an error, for the unit
    // tests' sake; this test is the one that talks to a server.
    HttpOverrides.global = null;
  });

  setUp(() async {
    await database.resetAllData();
  });

  // Both clients against what the test made, not only against each other:
  // a field the server drops would otherwise be missing from both, and the
  // two would still agree.
  Future<void> expectBoth(
    _Device device,
    String profileId, {
    required _Titles shows,
    required _Titles recommendations,
  }) async {
    expect(await device.shows(), shows, reason: 'Flutter shows');
    expect(await web.shows(profileId), shows, reason: 'web shows');
    expect(
      await device.recommendations(),
      recommendations,
      reason: 'Flutter recommendations',
    );
    expect(
      await web.recommendations(profileId),
      recommendations,
      reason: 'web recommendations',
    );
  }

  group('cross-client sync', skip: _serverUrl.isEmpty ? _skipReason : null, () {
    test('a device joining a profile gets what the web added', () async {
      final profileId = await web.createProfile('Joining');
      await web.addShow(
        profileId,
        title: 'Severance',
        status: ShowStatus.watching,
        currentSeason: 2,
        currentEpisode: 3,
        extra: {'comments': 'Gripping', 'rating': 2},
      );
      await web.addShow(
        profileId,
        title: 'Arrival',
        mediaType: MediaType.movie,
        status: ShowStatus.wantToWatch,
      );
      await web.addShow(
        profileId,
        title: 'Halt and Catch Fire',
        status: ShowStatus.completed,
        currentSeason: 4,
        currentEpisode: 10,
        extra: {'isArchived': true},
      );
      await web.addRecommendation(
        profileId,
        title: 'Slow Horses',
        notes: 'Sid says start with season 2',
        service: 'Apple TV+',
      );

      final device = await _Device.joined(database, profileId);

      await expectBoth(
        device,
        profileId,
        shows: {
          'Severance': _show(
            status: ShowStatus.watching,
            season: 2,
            episode: 3,
            comments: 'Gripping',
            rating: 2,
          ),
          'Arrival': _show(
            status: ShowStatus.wantToWatch,
            mediaType: MediaType.movie,
          ),
          'Halt and Catch Fire': _show(
            status: ShowStatus.completed,
            season: 4,
            episode: 10,
            archived: true,
          ),
        },
        recommendations: {
          'Slow Horses': _recommendation(
            notes: 'Sid says start with season 2',
            service: 'Apple TV+',
          ),
        },
      );
    });

    test('web to Flutter: each web edit arrives on the next sync', () async {
      final profileId = await web.createProfile('Web edits');
      final device = await _Device.joined(database, profileId);
      final shows = <String, Map<String, Object?>>{};
      final recommendations = <String, Map<String, Object?>>{};
      Future<void> syncAndCheck() async {
        await device.sync();
        await expectBoth(
          device,
          profileId,
          shows: shows,
          recommendations: recommendations,
        );
      }

      final showId = await web.addShow(
        profileId,
        title: 'Severance',
        status: ShowStatus.watching,
      );
      final movieId = await web.addShow(
        profileId,
        title: 'Arrival',
        mediaType: MediaType.movie,
        status: ShowStatus.wantToWatch,
      );
      shows['Severance'] = _show(status: ShowStatus.watching);
      shows['Arrival'] = _show(
        status: ShowStatus.wantToWatch,
        mediaType: MediaType.movie,
      );
      await syncAndCheck();

      await web.updateShow(profileId, showId, {
        'currentSeason': 1,
        'currentEpisode': 1,
      }, progress: true);
      shows['Severance']!['currentEpisode'] = 1;
      await syncAndCheck();

      await web.updateShow(profileId, showId, {
        'comments': 'Watch with Pat',
        'rating': 3,
      });
      shows['Severance']!['comments'] = 'Watch with Pat';
      shows['Severance']!['rating'] = 3;
      await syncAndCheck();

      await web.updateShow(profileId, showId, {'isArchived': 1});
      shows['Severance']!['isArchived'] = true;
      await syncAndCheck();

      await web.deleteShow(profileId, movieId);
      shows.remove('Arrival');
      await syncAndCheck();

      final keptId = await web.addRecommendation(
        profileId,
        title: 'Slow Horses',
        notes: 'From Sid',
        service: 'Apple TV+',
      );
      final acceptedId = await web.addRecommendation(
        profileId,
        title: 'Past Lives',
        notes: 'Bring tissues',
        mediaType: MediaType.movie,
      );
      recommendations['Slow Horses'] = _recommendation(
        notes: 'From Sid',
        service: 'Apple TV+',
      );
      recommendations['Past Lives'] = _recommendation(
        notes: 'Bring tissues',
        mediaType: MediaType.movie,
      );
      await syncAndCheck();

      await web.acceptRecommendation(profileId, acceptedId);
      recommendations.remove('Past Lives');
      shows['Past Lives'] = _show(
        status: ShowStatus.wantToWatch,
        mediaType: MediaType.movie,
        comments: 'Bring tissues',
      );
      await syncAndCheck();

      await web.deleteRecommendation(profileId, keptId);
      recommendations.remove('Slow Horses');
      await syncAndCheck();
    });

    test(
      'Flutter to web: each Flutter edit arrives on the next sync',
      () async {
        final profileId = await web.createProfile('Flutter edits');
        final device = await _Device.joined(database, profileId);
        final shows = <String, Map<String, Object?>>{};
        final recommendations = <String, Map<String, Object?>>{};
        Future<void> syncAndCheck() async {
          await device.sync();
          await expectBoth(
            device,
            profileId,
            shows: shows,
            recommendations: recommendations,
          );
        }

        await device.showEdits.createShow(
          title: 'Severance',
          service: null,
          status: ShowStatus.watching,
          mediaType: MediaType.tv,
          payloadUpdates: const {'currentSeason': 1, 'currentEpisode': 0},
        );
        await device.showEdits.createShow(
          title: 'Arrival',
          service: null,
          status: ShowStatus.wantToWatch,
          mediaType: MediaType.movie,
          payloadUpdates: const {'currentSeason': 1, 'currentEpisode': 0},
        );
        shows['Severance'] = _show(status: ShowStatus.watching);
        shows['Arrival'] = _show(
          status: ShowStatus.wantToWatch,
          mediaType: MediaType.movie,
        );
        await syncAndCheck();

        await device.showEdits.updateProgress(
          await device.show('Severance'),
          service: null,
          status: ShowStatus.watching,
          isArchived: false,
          payloadUpdates: const {'currentSeason': 1, 'currentEpisode': 1},
        );
        shows['Severance']!['currentEpisode'] = 1;
        await syncAndCheck();

        final watched = await device.show('Severance');
        await device.showEdits.updateShow(
          watched,
          title: watched.title,
          service: watched.service,
          status: watched.status,
          isArchived: watched.isArchived,
          payloadUpdates: const {'comments': 'Watch with Pat', 'rating': 3},
        );
        shows['Severance']!['comments'] = 'Watch with Pat';
        shows['Severance']!['rating'] = 3;
        await syncAndCheck();

        final noted = await device.show('Severance');
        await device.showEdits.updateShow(
          noted,
          title: noted.title,
          service: noted.service,
          status: noted.status,
          isArchived: true,
        );
        shows['Severance']!['isArchived'] = true;
        await syncAndCheck();

        await device.showEdits.deleteShow(await device.show('Arrival'));
        shows.remove('Arrival');
        await syncAndCheck();

        await device.recommendationEdits.createRecommendation(
          title: 'Slow Horses',
          service: 'Apple TV+',
          notes: 'From Sid',
          mediaType: MediaType.tv,
        );
        await device.recommendationEdits.createRecommendation(
          title: 'Past Lives',
          service: null,
          notes: 'Bring tissues',
          mediaType: MediaType.movie,
        );
        recommendations['Slow Horses'] = _recommendation(
          notes: 'From Sid',
          service: 'Apple TV+',
        );
        recommendations['Past Lives'] = _recommendation(
          notes: 'Bring tissues',
          mediaType: MediaType.movie,
        );
        await syncAndCheck();

        await device.recommendationEdits.acceptRecommendation(
          await device.recommendation('Past Lives'),
          service: null,
        );
        recommendations.remove('Past Lives');
        shows['Past Lives'] = _show(
          status: ShowStatus.wantToWatch,
          mediaType: MediaType.movie,
          comments: 'Bring tissues',
        );
        await syncAndCheck();

        await device.recommendationEdits.deleteRecommendation(
          await device.recommendation('Slow Horses'),
        );
        recommendations.remove('Slow Horses');
        await syncAndCheck();
      },
    );

    test(
      'edits to different fields of one show on each side both survive',
      () async {
        final profileId = await web.createProfile('Both at once');
        final showId = await web.addShow(
          profileId,
          title: 'Severance',
          status: ShowStatus.watching,
        );
        final device = await _Device.joined(database, profileId);

        // Neither side has seen the other's edit when it makes its own.
        await web.updateShow(profileId, showId, {'comments': 'Watch with Pat'});
        final show = await device.show('Severance');
        await device.showEdits.updateShow(
          show,
          title: show.title,
          service: show.service,
          status: show.status,
          isArchived: show.isArchived,
          payloadUpdates: const {'rating': 2},
        );
        await device.sync();

        await expectBoth(
          device,
          profileId,
          shows: {
            'Severance': _show(
              status: ShowStatus.watching,
              comments: 'Watch with Pat',
              rating: 2,
            ),
          },
          recommendations: const {},
        );
      },
    );
  });
}

/// What each client shows, by title: the tests give every title once.
typedef _Titles = Map<String, Map<String, Object?>>;

const _skipReason =
    'Needs a server: run it with `npm run test:cross-client` from the '
    'repository root.';

/// One Flutter device, wired as the app wires it (lib/main.dart) but
/// without the widgets.
class _Device {
  _Device._(this.database, this.profileId);

  final LocalDatabase database;
  final String profileId;
  final String _deviceId = const Uuid().v4();
  late final AuthService _auth = AuthService(database: database);
  late final ServerConnectionService _connection = ServerConnectionService(
    database: database,
    authState: () => _auth.currentState,
  );
  late final SessionBootstrapService _bootstrap = SessionBootstrapService(
    database: database,
    authState: _auth.currentState,
    serverConnectionService: _connection,
  );
  late final SyncOrchestrator _sync = SyncOrchestrator(
    database: database,
    authService: _auth,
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

  /// Connects to the server and joins [profileId], as choosing a server
  /// and then a profile on it does (`_joinProfile` in lib/main.dart).
  static Future<_Device> joined(
    LocalDatabase database,
    String profileId,
  ) async {
    final device = _Device._(database, profileId);
    await device._auth.initialize();
    await database.saveClientConfig(
      const ClientAppConfig(serverBaseUrl: _serverUrl, useMdnsDiscovery: false),
    );
    await device._bootstrap.connectToConfiguredServer();
    await device._sync.joinProfile(profileId);
    await device._bootstrap.setActiveProfileId(profileId);
    return device;
  }

  Future<void> sync() => _sync.synchronizeNow();

  Future<LocalShow> show(String title) async => (await database.getShows(
    profileId: profileId,
  )).singleWhere((show) => show.title == title);

  Future<LocalRecommendation> recommendation(String title) async =>
      (await database.getRecommendations(
        profileId: profileId,
      )).singleWhere((recommendation) => recommendation.title == title);

  Future<_Titles> shows() async {
    final shows = await database.getShows(profileId: profileId);
    return {
      for (final show in shows)
        show.title: _shown(
          ShowPayloadHelper.decodeObjectMap(show.rawJson),
          status: show.status,
          isArchived: show.isArchived,
        ),
    };
  }

  Future<_Titles> recommendations() async {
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
}

/// The web app's calls to the server, as `src/lib/api.ts` makes them.
class _Web {
  _Web(this.baseUrl);

  final String baseUrl;
  // Made on first use, once the binding's HTTP block is lifted (see setUpAll).
  late final http.Client _client = http.Client();

  Future<Object?> _send(
    String method,
    String path, {
    String? profileId,
    Object? body,
  }) async {
    final request = http.Request(method, Uri.parse('$baseUrl$path'));
    request.headers['content-type'] = 'application/json';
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

  Future<String> createProfile(String name) async {
    final profile = await _send('POST', '/api/profiles', body: {'name': name});
    return (profile as Map)['id'] as String;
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

  Future<_Titles> shows(String profileId) async {
    final rows = await _send('GET', '/api/shows', profileId: profileId);
    return {
      for (final row in (rows as List).cast<Map<String, Object?>>())
        row['title'] as String: _shown(
          row,
          status: row['status'] as String,
          isArchived: row['isArchived'] == 1,
        ),
    };
  }

  Future<_Titles> recommendations(String profileId) async {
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
}

/// What a show's card and details show, from a show's fields as either
/// client holds them.
Map<String, Object?> _shown(
  Map<String, Object?> fields, {
  required String status,
  required bool isArchived,
}) => {
  'status': status,
  'isArchived': isArchived,
  'mediaType': ShowPayloadHelper.mediaTypeOf(fields).name,
  'currentSeason': ShowPayloadHelper.asIntValue(fields['currentSeason']),
  'currentEpisode': ShowPayloadHelper.asIntValue(fields['currentEpisode']),
  'comments': _text(fields['comments']),
  'rating': ShowPayloadHelper.asIntValue(fields['rating']),
};

/// What a show made by the test should show, in the shape of [_shown].
Map<String, Object?> _show({
  required String status,
  MediaType mediaType = MediaType.tv,
  int season = 1,
  int episode = 0,
  String? comments,
  int? rating,
  bool archived = false,
}) => {
  'status': status,
  'isArchived': archived,
  'mediaType': mediaType.name,
  'currentSeason': season,
  'currentEpisode': episode,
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

Map<String, Object?> _recommendation({
  String? notes,
  String? service,
  MediaType mediaType = MediaType.tv,
}) => {'notes': notes, 'service': service, 'mediaType': mediaType.name};

/// Empty text shows as nothing in both clients.
String? _text(Object? value) {
  final text = ShowPayloadHelper.asStringValue(value)?.trim();
  return text == null || text.isEmpty ? null : text;
}
