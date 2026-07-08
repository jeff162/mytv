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
