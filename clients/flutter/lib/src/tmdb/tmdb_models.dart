// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

class TmdbSearchResult {
  const TmdbSearchResult({
    required this.tmdbId,
    required this.title,
    required this.year,
    required this.posterUrl,
  });

  final int tmdbId;
  final String title;
  final String? year;
  final String? posterUrl;
}

class TmdbShowBundle {
  const TmdbShowBundle({
    required this.tmdbId,
    required this.rawDetails,
    required this.suggestedService,
    required this.posterUrl,
  });

  final int tmdbId;
  final Map<String, Object?> rawDetails;
  final String? suggestedService;
  final String? posterUrl;
}

/// The details line on a recommendation card, as the web's `RecCard` shows
/// it, read from the recommendation's stored TMDB details.
class TmdbShowSummary {
  const TmdbShowSummary({this.year, this.seasonsCount, this.rating});

  /// Read from TMDB's `/tv/{id}` details, with the server's rules: the year
  /// of the first air date, and the vote average as a whole percentage
  /// (none when TMDB has no votes).
  factory TmdbShowSummary.fromDetails(Map<String, Object?> details) {
    final firstAirDate = details['first_air_date']?.toString() ?? '';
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
