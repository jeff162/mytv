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

  Future<TmdbShowBundle> fetchShowBundle(int tmdbId) async {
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

    final rawDetails = Map<String, Object?>.from(details);
    rawDetails['service'] = suggestedService;
    rawDetails['watch_region'] = watchRegion;
    rawDetails['watch_providers'] = _extractRegionalProviders(
      providers,
      watchRegion,
    );

    return TmdbShowBundle(
      tmdbId: tmdbId,
      rawDetails: rawDetails,
      suggestedService: suggestedService,
      posterUrl: posterUrlForPath(posterPath),
    );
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
