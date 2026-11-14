// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'dart:convert';

import 'package:http/http.dart' as http;

import '../config/dev_env.dart';
import '../local/local_database.dart';
import '../security/secure_settings_service.dart';
import 'tmdb_models.dart';

class TmdbServiceException implements Exception {
  TmdbServiceException(this.message);

  final String message;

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

  Future<String> _watchRegion() async {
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

  Future<List<TmdbSearchResult>> searchShows(String query) async {
    final apiKey = await _requireApiKey();
    final normalizedQuery = query.trim();
    if (normalizedQuery.isEmpty) {
      return const [];
    }

    final payload = await _getJson(
      '/search/tv',
      queryParameters: {
        'api_key': apiKey,
        'query': normalizedQuery,
        'language': 'en-US',
      },
    );

    final results = payload['results'];
    if (results is! List<dynamic>) {
      return const [];
    }

    return results
        .whereType<Map<String, dynamic>>()
        .map((result) {
          final posterPath = result['poster_path']?.toString();
          return TmdbSearchResult(
            tmdbId: (result['id'] as num?)?.toInt() ?? 0,
            title: result['name']?.toString() ?? 'Unknown',
            year: result['first_air_date']?.toString().split('-').firstOrNull,
            posterUrl: posterUrlForPath(posterPath, size: 'w92'),
          );
        })
        .where((result) => result.tmdbId > 0)
        .toList();
  }

  /// TMDB's `/tv/{id}` details in one request, as a recommendation stores
  /// them. Much lighter than [fetchShowBundle], which also fetches
  /// providers and episode dates.
  Future<Map<String, Object?>> fetchShowDetails(int tmdbId) async {
    final apiKey = await _requireApiKey();
    final details = await _getJson(
      '/tv/$tmdbId',
      queryParameters: {'api_key': apiKey, 'language': 'en-US'},
    );
    return Map<String, Object?>.from(details);
  }

  Future<TmdbShowBundle> fetchShowBundle(
    int tmdbId, {
    int? currentSeason,
  }) async {
    final apiKey = await _requireApiKey();
    final watchRegion = await _watchRegion();
    final detailsFuture = _getJson(
      '/tv/$tmdbId',
      queryParameters: {'api_key': apiKey, 'language': 'en-US'},
    );
    final providersFuture = _getJson(
      '/tv/$tmdbId/watch/providers',
      queryParameters: {'api_key': apiKey},
    );

    final results = await Future.wait([detailsFuture, providersFuture]);
    final details = results[0];
    final providers = results[1];
    final suggestedService = _getSuggestedService(
      details,
      providers,
      watchRegion,
    );
    final posterPath = details['poster_path']?.toString();

    final rawDetails = await _withEpisodeDates(
      Map<String, Object?>.from(details),
      currentSeason: currentSeason,
    );
    rawDetails['service'] = suggestedService;
    rawDetails['watch_region'] = watchRegion;
    rawDetails['watch_providers'] = _extractRegionalProviders(
      providers,
      watchRegion,
    );

    return TmdbShowBundle(
      tmdbId: tmdbId,
      rawDetails: rawDetails,
      posterUrl: posterUrlForPath(posterPath),
    );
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
    if (episodes is! List<dynamic>) return const [];
    return episodes
        .whereType<Map<String, dynamic>>()
        .map(
          (episode) => <String, Object?>{
            'episode_number': episode['episode_number'],
            'name': episode['name'],
            'air_date': episode['air_date'],
          },
        )
        .toList();
  }

  Future<Map<String, Object?>> _withEpisodeDates(
    Map<String, Object?> details, {
    int? currentSeason,
  }) async {
    final tmdbId = (details['id'] as num?)?.toInt();
    final seasonsValue = details['seasons'];
    if (tmdbId == null || seasonsValue is! List<dynamic>) {
      return details;
    }

    final targets = _episodeDateSeasonTargets(details, currentSeason);
    if (targets.isEmpty) return details;

    final episodesBySeason = <int, List<Map<String, Object?>>>{};
    for (final seasonNumber in targets) {
      try {
        episodesBySeason[seasonNumber] = await fetchSeasonEpisodes(
          tmdbId,
          seasonNumber,
        );
      } catch (_) {
        // Missing season details should not prevent the show itself from saving.
      }
    }

    if (episodesBySeason.isEmpty) return details;
    details['seasons'] = seasonsValue.map((season) {
      if (season is! Map) return season;
      final seasonMap = season.cast<String, Object?>();
      final seasonNumber =
          (seasonMap['season_number'] as num?)?.toInt() ??
          (seasonMap['seasonNumber'] as num?)?.toInt();
      final episodes = episodesBySeason[seasonNumber];
      if (episodes == null) return seasonMap;
      return <String, Object?>{...seasonMap, 'episodes': episodes};
    }).toList();
    return details;
  }

  List<int> _episodeDateSeasonTargets(
    Map<String, Object?> details,
    int? currentSeason,
  ) {
    final targets = <int>{};
    void add(Object? value) {
      final number = value is num ? value.toInt() : int.tryParse('$value');
      if (number != null && number > 0) targets.add(number);
    }

    add(currentSeason);
    if (currentSeason != null) add(currentSeason + 1);
    add((details['last_episode_to_air'] as Map?)?['season_number']);
    add((details['next_episode_to_air'] as Map?)?['season_number']);

    final seasonsValue = details['seasons'];
    if (seasonsValue is List<dynamic>) {
      final now = DateTime.now();
      final seasons = seasonsValue
          .whereType<Map>()
          .map((season) => season.cast<String, Object?>())
          .where((season) {
            final number =
                (season['season_number'] as num?)?.toInt() ??
                (season['seasonNumber'] as num?)?.toInt() ??
                0;
            return number > 0;
          })
          .toList();
      final aired =
          seasons.where((season) {
            final airDate = (season['air_date'] ?? season['airDate'])
                ?.toString();
            final parsed = airDate == null ? null : DateTime.tryParse(airDate);
            return parsed != null && !parsed.isAfter(now);
          }).toList()..sort((a, b) {
            final left =
                (a['season_number'] as num?)?.toInt() ??
                (a['seasonNumber'] as num?)?.toInt() ??
                0;
            final right =
                (b['season_number'] as num?)?.toInt() ??
                (b['seasonNumber'] as num?)?.toInt() ??
                0;
            return left.compareTo(right);
          });
      if (aired.isNotEmpty) {
        add(aired.last['season_number'] ?? aired.last['seasonNumber']);
      }
      final upcoming =
          seasons.where((season) {
            final airDate = (season['air_date'] ?? season['airDate'])
                ?.toString();
            final parsed = airDate == null ? null : DateTime.tryParse(airDate);
            return parsed != null && parsed.isAfter(now);
          }).toList()..sort((a, b) {
            final left =
                (a['season_number'] as num?)?.toInt() ??
                (a['seasonNumber'] as num?)?.toInt() ??
                0;
            final right =
                (b['season_number'] as num?)?.toInt() ??
                (b['seasonNumber'] as num?)?.toInt() ??
                0;
            return left.compareTo(right);
          });
      if (upcoming.isNotEmpty) {
        add(upcoming.first['season_number'] ?? upcoming.first['seasonNumber']);
      }
    }

    return targets.take(4).toList();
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
    final response = await _httpClient.get(uri);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw TmdbServiceException(
        'TMDB request failed: ${response.statusCode} ${response.reasonPhrase}',
      );
    }

    final decoded = jsonDecode(response.body);
    if (decoded is! Map<String, dynamic>) {
      throw TmdbServiceException('TMDB returned invalid JSON for $path');
    }

    return decoded;
  }

  Map<String, dynamic>? _extractRegionalProviders(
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

extension _FirstOrNullString on List<String> {
  String? get firstOrNull => isEmpty ? null : first;
}
