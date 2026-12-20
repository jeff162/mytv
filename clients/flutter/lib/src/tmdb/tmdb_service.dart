// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:http/http.dart' as http;

import '../config/dev_env.dart';
import '../local/local_database.dart';
import '../security/secure_settings_service.dart';
import '../shows/title_identity.dart';
import 'tmdb_models.dart';

class TmdbServiceException implements Exception {
  TmdbServiceException(
    this.message, {
    this.statusCode,
    this.retryAfter,
    this.keyMissing = false,
  });

  final String message;

  /// TMDB's HTTP status, when it answered with an error.
  final int? statusCode;

  /// How long TMDB asked to be left alone, when it said.
  final Duration? retryAfter;

  /// This device has no TMDB API key, so nothing was sent to TMDB.
  final bool keyMissing;

  /// Whether a refresh should go on to the next title after [error]: TMDB
  /// answered about this one title, as with an id it no longer knows. A
  /// rate limit, a refused key, TMDB failing or no connection would fail
  /// every title the same way, so the refresh stops there and tries again
  /// later rather than sending the rest of its requests.
  static bool affectsOnlyThisTitle(Object error) {
    if (error is! TmdbServiceException) return false;
    final status = error.statusCode;
    return status != null && status != 401 && status != 429 && status < 500;
  }

  @override
  String toString() => 'TmdbServiceException: $message';
}

class TmdbService {
  TmdbService({
    http.Client? httpClient,
    LocalDatabase? database,
    SecureSettingsService? secureSettings,
    DevEnv? devEnv,
  }) : _httpClient = httpClient ?? http.Client(),
       _database = database ?? LocalDatabase.instance,
       _secureSettings = secureSettings ?? SecureSettingsService(),
       _devEnv = devEnv ?? DevEnv();

  final http.Client _httpClient;
  final LocalDatabase _database;
  final SecureSettingsService _secureSettings;
  final DevEnv _devEnv;
  static const String _tmdbBase = 'https://api.themoviedb.org/3';
  static const String _tmdbImageBase = 'https://image.tmdb.org/t/p';

  /// How long TMDB may take over one request.
  static const requestTimeout = Duration(seconds: 8);

  /// The most `append_to_response` takes; TMDB refuses the whole request,
  /// with a 400, when it names more.
  static const _maxAppended = 20;

  Future<String?> _apiKey() async {
    final persisted = (await _secureSettings.readTmdbApiKey())?.trim();
    if (persisted != null && persisted.isNotEmpty) {
      return persisted;
    }

    final value =
        (await _devEnv.read('MYTV_TMDB_API_KEY'))?.trim() ??
        (await _devEnv.read('TMDB_API_KEY'))?.trim();
    if (value == null || value.isEmpty) {
      return null;
    }
    return value;
  }

  /// The country whose streaming services and release dates this device asks
  /// TMDB for.
  Future<String> watchRegion() async {
    final persisted = (await _database.getSetting(
      'tmdb.watchRegion',
    ))?.trim().toUpperCase();
    if (persisted != null && persisted.isNotEmpty) {
      return persisted;
    }

    final value =
        (await _devEnv.read('MYTV_TMDB_WATCH_REGION'))?.trim().toUpperCase() ??
        (await _devEnv.read('TMDB_WATCH_REGION'))?.trim().toUpperCase();
    if (value == null || value.isEmpty) {
      return 'US';
    }
    return value;
  }

  Future<bool> isConfigured() async => (await _apiKey()) != null;

  /// TV and movies in one list, as TMDB ranks them.
  Future<List<TmdbSearchResult>> searchTitles(String query) async {
    final apiKey = await _requireApiKey();
    final normalizedQuery = query.trim();
    if (normalizedQuery.isEmpty) {
      return const [];
    }

    final payload = await _getJson(
      '/search/multi',
      queryParameters: {
        'api_key': apiKey,
        'query': normalizedQuery,
        'language': 'en-US',
      },
    );
    return readSearchResults(payload);
  }

  /// The titles in a `/search/multi` response, in TMDB's order, without the
  /// people it also returns. TV and movies name their title and first date
  /// differently (`name` / `first_air_date` against `title` /
  /// `release_date`). The server's `readSearchSuggestions` reads them the
  /// same way; `test/fixtures/tmdb-search.json` holds both.
  static List<TmdbSearchResult> readSearchResults(
    Map<String, dynamic> payload,
  ) {
    final results = payload['results'];
    if (results is! List<dynamic>) {
      return const [];
    }

    final read = <TmdbSearchResult>[];
    for (final result in results.whereType<Map<String, dynamic>>()) {
      final mediaType = switch (result['media_type']) {
        'tv' => MediaType.tv,
        'movie' => MediaType.movie,
        _ => null,
      };
      final id = result['id'];
      final tmdbId = id is num && id > 0 ? id.toInt() : null;
      if (mediaType == null || tmdbId == null) continue;
      final isTv = mediaType == MediaType.tv;
      final title = (isTv ? result['name'] : result['title'])?.toString();
      final date = (isTv ? result['first_air_date'] : result['release_date'])
          ?.toString();
      final posterPath = result['poster_path']?.toString();
      read.add(
        TmdbSearchResult(
          mediaType: mediaType,
          tmdbId: tmdbId,
          title: title == null || title.isEmpty ? 'Unknown' : title,
          year: date == null || date.isEmpty ? null : date.split('-').first,
          posterUrl: posterPath == null || posterPath.isEmpty
              ? null
              : '$_tmdbImageBase/w92$posterPath',
        ),
      );
    }
    return read;
  }

  /// A title's details in one request, as a recommendation stores them: a
  /// movie's as [fetchMovieBundle] stores them, and a show's with its
  /// providers but without the episode dates [fetchShowBundle] adds. The
  /// providers say which of the profile's sources it can be watched on. The
  /// server's `fetchRecommendationDetails` stores the same.
  Future<Map<String, Object?>> fetchTitleDetails(
    MediaType mediaType,
    int tmdbId,
  ) async {
    if (mediaType == MediaType.movie) {
      return (await fetchMovieBundle(tmdbId)).rawDetails;
    }
    final region = await watchRegion();
    final details = await _getJson(
      '/tv/$tmdbId',
      queryParameters: {
        'api_key': await _requireApiKey(),
        'language': 'en-US',
        'append_to_response': 'watch/providers',
      },
    );
    final providers = details.remove('watch/providers');
    return {
      ...details,
      'watch_region': region,
      'watch_providers': providers is Map<String, dynamic>
          ? _regionalProviders(providers, region)
          : null,
    };
  }

  /// A title's details with its providers, as a show stores them. [stored]
  /// are the details held already, if any.
  Future<TmdbShowBundle> fetchTitleBundle(
    MediaType mediaType,
    int tmdbId, {
    Map<String, Object?>? stored,
  }) => mediaType == MediaType.movie
      ? fetchMovieBundle(tmdbId)
      : fetchShowBundle(tmdbId, stored: stored);

  /// A title's details for a refresh of many. [currentSeasons] are its
  /// viewers' positions, or null when it is only recommended, whose cards
  /// show no episodes. [stored] are the details held already, if any. Seasons
  /// TMDB is too busy for fail the title, so it is not stored as fetched
  /// without their dates.
  Future<TmdbShowBundle> fetchTitleForRefresh(
    MediaType mediaType,
    int tmdbId,
    List<int>? currentSeasons, {
    Map<String, Object?>? stored,
  }) async {
    if (mediaType == MediaType.movie) return fetchMovieBundle(tmdbId);
    if (currentSeasons != null) {
      return fetchShowBundle(
        tmdbId,
        currentSeasons: currentSeasons,
        stored: stored,
        stopWhenFailing: true,
      );
    }
    final details = await fetchTitleDetails(mediaType, tmdbId);
    return TmdbShowBundle(
      tmdbId: tmdbId,
      rawDetails: details,
      posterUrl: posterUrlForPath(details['poster_path']?.toString()),
    );
  }

  /// A movie's details and providers in one request, stored as
  /// [movieDetailsAsStored] shapes them.
  Future<TmdbShowBundle> fetchMovieBundle(int tmdbId) async {
    final apiKey = await _requireApiKey();
    final response = await _getJson(
      '/movie/$tmdbId',
      queryParameters: {
        'api_key': apiKey,
        'language': 'en-US',
        'append_to_response': 'release_dates,watch/providers',
      },
    );
    final posterPath = response['poster_path']?.toString();
    return TmdbShowBundle(
      tmdbId: tmdbId,
      rawDetails: movieDetailsAsStored(response, await watchRegion()),
      posterUrl: posterUrlForPath(posterPath),
    );
  }

  /// A `/movie/{id}` response, with `release_dates` and `watch/providers`
  /// appended, as a show stores it:
  /// - release dates and providers for the watch region only, since other
  ///   countries' are never read and would bloat stored data;
  /// - the providers under the keys TV details use (`watch_region`,
  ///   `watch_providers`), so availability reads one shape;
  /// - no `service`: a movie's availability is worked out from all its
  ///   providers each time rather than from one picked service
  ///   (architecture.md → Titles: TV and movies).
  ///
  /// The server's `movieDetailsAsStored` stores the same;
  /// `test/fixtures/tmdb-movie-details.json` holds both.
  static Map<String, Object?> movieDetailsAsStored(
    Map<String, dynamic> response,
    String region,
  ) {
    final details = Map<String, Object?>.from(response)
      ..remove('watch/providers');
    final providers = response['watch/providers'];
    return {
      ..._withRegionalReleaseDates(details, region),
      'watch_region': region,
      'watch_providers': providers is Map<String, dynamic>
          ? _regionalProviders(providers, region)
          : null,
    };
  }

  static Map<String, Object?> _withRegionalReleaseDates(
    Map<String, Object?> details,
    String region,
  ) {
    final releaseDates = details['release_dates'];
    final results = releaseDates is Map ? releaseDates['results'] : null;
    if (results is! List<dynamic>) return Map<String, Object?>.from(details);
    return {
      ...details,
      'release_dates': {
        'results': results
            .where((entry) => entry is Map && entry['iso_3166_1'] == region)
            .toList(),
      },
    };
  }

  /// A show's details with its providers, and with the episodes of the seasons
  /// its viewers need ([currentSeasons] are their positions, each profile that
  /// has the show being one). TMDB's details give a season only an episode
  /// count, so the seasons are appended to the same request, as the server's
  /// `requestShowDetails` does.
  /// - Which seasons are needed depends on the details, so they are picked
  ///   from the [stored] ones, with the season after the last known in case it
  ///   was announced since. A season that does not exist is left out of the
  ///   answer.
  /// - The answer is checked with the same rule, and seasons it calls for
  ///   that were not asked for take one more request. A show with nothing
  ///   stored, one being added, always takes it.
  /// - If that request fails the seasons are left without their dates, unless
  ///   [stopWhenFailing] and TMDB would fail every title the same way.
  Future<TmdbShowBundle> fetchShowBundle(
    int tmdbId, {
    List<int> currentSeasons = const [],
    Map<String, Object?>? stored,
    bool stopWhenFailing = false,
  }) async {
    final apiKey = await _requireApiKey();
    final region = await watchRegion();
    Future<Map<String, dynamic>> request(Iterable<String> appended) => _getJson(
      '/tv/$tmdbId',
      queryParameters: {
        'api_key': apiKey,
        'language': 'en-US',
        'append_to_response': appended.join(','),
      },
    );

    final episodes = <int, List<Map<String, Object?>>>{};
    void readEpisodes(Map<String, dynamic> answer, Iterable<int> seasons) {
      for (final season in seasons) {
        final answered = answer[_seasonKey(season)];
        if (answered is Map && answered['episodes'] is List) {
          episodes[season] = _storedEpisodes(answered['episodes'] as List);
        }
      }
    }

    final asked = {
      ..._episodeDateSeasonTargets(stored ?? const {}, currentSeasons),
      ..._seasonAfterLast(stored),
    }.take(_maxAppended - 1).toSet();
    final details = await request([
      'watch/providers',
      ...asked.map(_seasonKey),
    ]);
    readEpisodes(details, asked);
    details.removeWhere((key, _) => key.startsWith('season/'));
    final providersValue = details.remove('watch/providers');
    final providers = providersValue is Map<String, dynamic>
        ? providersValue
        : <String, dynamic>{};

    final listed = _seasonNumbers(details).toSet();
    final missing = [
      for (final season in _episodeDateSeasonTargets(details, currentSeasons))
        if (listed.contains(season) && !asked.contains(season)) season,
    ];
    for (var start = 0; start < missing.length; start += _maxAppended) {
      final seasons = missing.skip(start).take(_maxAppended);
      try {
        readEpisodes(await request(seasons.map(_seasonKey)), seasons);
      } catch (error) {
        if (stopWhenFailing &&
            !TmdbServiceException.affectsOnlyThisTitle(error)) {
          rethrow;
        }
      }
    }

    final seasons = details['seasons'];
    return TmdbShowBundle(
      tmdbId: tmdbId,
      rawDetails: {
        ...details,
        if (seasons is List<dynamic>)
          'seasons': [
            for (final season in seasons)
              if (season is Map && episodes[_seasonNumber(season)] != null)
                <String, Object?>{
                  ...season.cast<String, Object?>(),
                  'episodes': episodes[_seasonNumber(season)],
                }
              else
                season,
          ],
        'service': _getSuggestedService(details, providers, region),
        'watch_region': region,
        'watch_providers': _extractRegionalProviders(providers, region),
      },
      posterUrl: posterUrlForPath(details['poster_path']?.toString()),
    );
  }

  static String _seasonKey(int season) => 'season/$season';

  static int? _seasonNumber(Map<dynamic, dynamic> season) =>
      (season['season_number'] as num?)?.toInt();

  static List<int> _seasonNumbers(Map<String, Object?>? details) {
    final seasons = details?['seasons'];
    if (seasons is! List<dynamic>) return const [];
    return seasons.whereType<Map>().map(_seasonNumber).nonNulls.toList();
  }

  static List<int> _seasonAfterLast(Map<String, Object?>? details) {
    final numbers = _seasonNumbers(details);
    return numbers.isEmpty ? const [] : [numbers.reduce(math.max) + 1];
  }

  /// One season's episodes, in the shape stored under a season's
  /// `episodes` in a show's TMDB data.
  Future<List<Map<String, Object?>>> fetchSeasonEpisodes(
    int tmdbId,
    int seasonNumber,
  ) async {
    final seasonDetails = await _getJson(
      '/tv/$tmdbId/season/$seasonNumber',
      queryParameters: {'api_key': await _requireApiKey(), 'language': 'en-US'},
    );
    final episodes = seasonDetails['episodes'];
    return episodes is List<dynamic> ? _storedEpisodes(episodes) : const [];
  }

  /// Without the cast and crew, which are most of a season's answer.
  static List<Map<String, Object?>> _storedEpisodes(List<dynamic> episodes) => [
    for (final episode in episodes.whereType<Map<String, dynamic>>())
      {
        'id': episode['id'],
        'episode_number': episode['episode_number'],
        'name': episode['name'],
        'air_date': episode['air_date'],
      },
  ];

  /// Whether stored [details] list a season they would be fetched with the
  /// episodes of and lack them, as when they were fetched for a
  /// recommendation, or before a viewer reached that season.
  static bool lacksEpisodeDates(
    Map<String, Object?>? details,
    List<int> currentSeasons,
  ) {
    final seasons = details?['seasons'];
    if (details == null || seasons is! List<dynamic>) return false;
    final wanted = _episodeDateSeasonTargets(details, currentSeasons);
    return seasons.whereType<Map<dynamic, dynamic>>().any(
      (season) =>
          wanted.contains((season['season_number'] as num?)?.toInt()) &&
          season['episodes'] is! List<dynamic>,
    );
  }

  /// The seasons a show's details carry episode dates for, as the server's
  /// `episodeDateSeasonTargets` picks them: the one each viewer is on and the
  /// next, then those airing around now.
  static List<int> _episodeDateSeasonTargets(
    Map<String, Object?> details,
    List<int> currentSeasons,
  ) {
    final targets = <int>{};
    void add(Object? value) {
      final number = value is num ? value.toInt() : int.tryParse('$value');
      if (number != null && number > 0) targets.add(number);
    }

    for (final season in currentSeasons) {
      add(season);
      add(season + 1);
    }
    add((details['last_episode_to_air'] as Map?)?['season_number']);
    add((details['next_episode_to_air'] as Map?)?['season_number']);

    final seasonsValue = details['seasons'];
    if (seasonsValue is List<dynamic>) {
      final now = DateTime.now();
      final seasons = seasonsValue
          .whereType<Map>()
          .map((season) => season.cast<String, Object?>())
          .where((season) {
            final number = (season['season_number'] as num?)?.toInt() ?? 0;
            return number > 0;
          })
          .toList();
      final aired =
          seasons.where((season) {
            final airDate = season['air_date']?.toString();
            final parsed = airDate == null ? null : DateTime.tryParse(airDate);
            return parsed != null && !parsed.isAfter(now);
          }).toList()..sort((a, b) {
            final left = (a['season_number'] as num?)?.toInt() ?? 0;
            final right = (b['season_number'] as num?)?.toInt() ?? 0;
            return left.compareTo(right);
          });
      if (aired.isNotEmpty) {
        add(aired.last['season_number']);
      }
      final upcoming =
          seasons.where((season) {
            final airDate = season['air_date']?.toString();
            final parsed = airDate == null ? null : DateTime.tryParse(airDate);
            return parsed != null && parsed.isAfter(now);
          }).toList()..sort((a, b) {
            final left = (a['season_number'] as num?)?.toInt() ?? 0;
            final right = (b['season_number'] as num?)?.toInt() ?? 0;
            return left.compareTo(right);
          });
      if (upcoming.isNotEmpty) {
        add(upcoming.first['season_number']);
      }
    }

    // Specials have a timeline of their own, so which have aired, and which
    // is newest, needs all their dates.
    final hasSpecials =
        seasonsValue is List<dynamic> &&
        seasonsValue.whereType<Map>().any(
          (season) => ((season['season_number']) as num?)?.toInt() == 0,
        );
    return [...targets, if (hasSpecials) 0];
  }

  String? posterUrlForPath(String? posterPath, {String size = 'w500'}) {
    if (posterPath == null || posterPath.isEmpty) {
      return null;
    }
    return '$_tmdbImageBase/$size$posterPath';
  }

  Future<String> _requireApiKey() async {
    final apiKey = await _apiKey();
    if (apiKey == null) {
      throw TmdbServiceException(
        'TMDB API key is not configured. Save it in Settings on this device, or provide MYTV_TMDB_API_KEY/TMDB_API_KEY in .env for development.',
        keyMissing: true,
      );
    }
    return apiKey;
  }

  Future<Map<String, dynamic>> _getJson(
    String path, {
    Map<String, String>? queryParameters,
  }) async {
    final uri = Uri.parse(
      '$_tmdbBase$path',
    ).replace(queryParameters: queryParameters);
    final http.Response response;
    try {
      response = await _httpClient.get(uri).timeout(requestTimeout);
    } on TimeoutException {
      throw TmdbServiceException('TMDB took too long to answer.');
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw TmdbServiceException(
        'TMDB request failed: ${response.statusCode} ${response.reasonPhrase}',
        statusCode: response.statusCode,
        retryAfter: _readRetryAfter(response.headers['retry-after']),
      );
    }

    final decoded = jsonDecode(response.body);
    if (decoded is! Map<String, dynamic>) {
      throw TmdbServiceException('TMDB returned invalid JSON for $path');
    }

    return decoded;
  }

  /// A `Retry-After` header in seconds. Its other form, a date, is not read:
  /// the wait after any failure covers it.
  static Duration? _readRetryAfter(String? value) {
    final seconds = int.tryParse(value ?? '');
    return seconds == null || seconds < 0 ? null : Duration(seconds: seconds);
  }

  Map<String, dynamic>? _extractRegionalProviders(
    Map<String, dynamic> providers,
    String region,
  ) => _regionalProviders(providers, region);

  static Map<String, dynamic>? _regionalProviders(
    Map<String, dynamic> providers,
    String region,
  ) {
    final results = providers['results'];
    if (results is! Map<String, dynamic>) {
      return null;
    }

    final regional = results[region];
    if (regional is! Map<String, dynamic>) {
      return null;
    }

    return regional;
  }

  String? _getSuggestedService(
    Map<String, dynamic> details,
    Map<String, dynamic> providers,
    String region,
  ) {
    final regionalProviders = _extractRegionalProviders(providers, region);
    final currentProvider =
        _pickFirstProvider(regionalProviders?['flatrate']) ??
        _pickFirstProvider(regionalProviders?['ads']) ??
        _pickFirstProvider(regionalProviders?['free']);
    if (currentProvider != null && currentProvider.isNotEmpty) {
      return currentProvider;
    }

    final networks = details['networks'];
    if (networks is List<dynamic> && networks.isNotEmpty) {
      final first = networks.first;
      if (first is Map<String, dynamic>) {
        final name = first['name']?.toString().trim();
        if (name != null && name.isNotEmpty) {
          return name;
        }
      }
    }

    return null;
  }

  String? _pickFirstProvider(Object? providers) {
    if (providers is! List<dynamic> || providers.isEmpty) {
      return null;
    }

    final normalized = providers.whereType<Map<String, dynamic>>().toList()
      ..sort((a, b) {
        final left = (a['display_priority'] as num?)?.toInt() ?? 1 << 30;
        final right = (b['display_priority'] as num?)?.toInt() ?? 1 << 30;
        return left.compareTo(right);
      });

    if (normalized.isEmpty) {
      return null;
    }

    return normalized.first['provider_name']?.toString();
  }
}
