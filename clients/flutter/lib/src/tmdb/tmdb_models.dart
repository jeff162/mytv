// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import '../shows/title_identity.dart';

/// Fetches a title's TMDB details as a recommendation stores them
/// (`TmdbService.fetchTitleDetails`).
typedef TmdbDetailsFetcher =
    Future<Map<String, Object?>> Function(MediaType mediaType, int tmdbId);

/// Fetches a title's details with providers as a show stores them
/// (`TmdbService.fetchTitleBundle`).
typedef TmdbBundleFetcher =
    Future<TmdbShowBundle> Function(MediaType mediaType, int tmdbId);

class TmdbSearchResult {
  const TmdbSearchResult({
    required this.mediaType,
    required this.tmdbId,
    required this.title,
    required this.year,
    required this.posterUrl,
  });

  final MediaType mediaType;
  final int tmdbId;
  final String title;
  final String? year;
  final String? posterUrl;
}

class TmdbShowBundle {
  const TmdbShowBundle({
    required this.tmdbId,
    required this.rawDetails,
    required this.posterUrl,
  });

  final int tmdbId;
  final Map<String, Object?> rawDetails;
  final String? posterUrl;

  /// TV details name the title `name`, movie details `title`.
  String? get title => switch (rawDetails['name'] ?? rawDetails['title']) {
    final String title when title.trim().isNotEmpty => title,
    _ => null,
  };
}

/// The details line on a recommendation card, as the web's `RecCard` shows
/// it, read from the recommendation's stored TMDB details.
class TmdbShowSummary {
  const TmdbShowSummary({this.year, this.seasonsCount, this.rating});

  /// Read from TMDB's `/tv/{id}` or `/movie/{id}` details, with the web's
  /// rules (`getRecommendationDetails`): the year of the first air date or
  /// release date, and the vote average as a whole percentage (none when
  /// TMDB has no votes).
  factory TmdbShowSummary.fromDetails(Map<String, Object?> details) {
    final firstAirDate =
        (details['first_air_date'] ?? details['release_date'])?.toString() ??
        '';
    final seasons = details['number_of_seasons'];
    final voteAverage = details['vote_average'];
    return TmdbShowSummary(
      year: firstAirDate.isEmpty ? null : firstAirDate.split('-').first,
      seasonsCount: seasons is num && seasons > 0 ? seasons.toInt() : null,
      rating: voteAverage is num && voteAverage > 0
          ? (voteAverage * 10).round()
          : null,
    );
  }

  final String? year;
  final int? seasonsCount;

  /// TMDB's vote average as a percentage.
  final int? rating;
}
