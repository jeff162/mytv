// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'show_payload_helper.dart';

// The season and episode pickers shared by Add Show and Update Progress,
// read from a show's stored TMDB data.

class SeasonOption {
  const SeasonOption({
    required this.number,
    required this.label,
    required this.isExtra,
  });

  final int number;
  final String label;

  /// Specials (season 0) or a season TMDB names other than "Season N".
  final bool isExtra;
}

class EpisodeOption {
  const EpisodeOption({
    required this.number,
    required this.label,
    required this.isAired,
  });

  final int number;
  final String label;
  final bool isAired;
}

/// Seasons in the web's `sortSeasonsByAirDate` order: extras first, then by
/// air date (seasons without one last), then by number.
List<SeasonOption> seasonOptions(Map<String, Object?>? tmdbData) {
  final seasonsValue = tmdbData?['seasons'];
  if (seasonsValue is! List<dynamic>) return const [];

  final defaultName = RegExp(r'^Season \d+$', caseSensitive: false);
  final entries = <({SeasonOption option, DateTime? airDate})>[];
  for (final season in seasonsValue.whereType<Map>()) {
    final seasonMap = season.cast<String, Object?>();
    final number =
        ShowPayloadHelper.asIntValue(seasonMap['season_number']) ??
        ShowPayloadHelper.asIntValue(seasonMap['seasonNumber']);
    if (number == null || number < 0) continue;
    final name = ShowPayloadHelper.asStringValue(seasonMap['name'])?.trim();
    final airDateText = ShowPayloadHelper.asStringValue(
      seasonMap['air_date'] ?? seasonMap['airDate'],
    );
    final year = airDateText?.split('-').first;
    final base = name == null || name.isEmpty ? 'Season $number' : name;
    entries.add((
      option: SeasonOption(
        number: number,
        label: year == null ? base : '$base ($year)',
        isExtra:
            number == 0 ||
            (name != null && name.isNotEmpty && !defaultName.hasMatch(name)),
      ),
      airDate: airDateText == null ? null : DateTime.tryParse(airDateText),
    ));
  }

  entries.sort((a, b) {
    if (a.option.isExtra != b.option.isExtra) {
      return a.option.isExtra ? -1 : 1;
    }
    final aDate = a.airDate;
    final bDate = b.airDate;
    if (aDate != null && bDate != null && aDate != bDate) {
      return aDate.compareTo(bDate);
    }
    if (aDate != null && bDate == null) return -1;
    if (aDate == null && bDate != null) return 1;
    return a.option.number.compareTo(b.option.number);
  });
  return [for (final entry in entries) entry.option];
}

/// Where a new show starts: the first regular season, because the list puts
/// specials and extras first.
int? firstRegularSeason(List<SeasonOption> seasons) {
  for (final season in seasons) {
    if (!season.isExtra) return season.number;
  }
  return seasons.firstOrNull?.number;
}

/// Whether the TMDB data holds the season's episode list, rather than only
/// its episode count.
bool hasStoredEpisodes(Map<String, Object?>? tmdbData, int seasonNumber) {
  final episodes = _season(tmdbData, seasonNumber)?['episodes'];
  return episodes is List<dynamic> && episodes.isNotEmpty;
}

/// The same TMDB data with [episodes] stored under the season.
Map<String, Object?> withSeasonEpisodes(
  Map<String, Object?> tmdbData,
  int seasonNumber,
  List<Map<String, Object?>> episodes,
) {
  final seasonsValue = tmdbData['seasons'];
  if (seasonsValue is! List<dynamic>) return tmdbData;
  return {
    ...tmdbData,
    'seasons': [
      for (final season in seasonsValue)
        if (season is Map && _seasonNumber(season) == seasonNumber)
          {...season.cast<String, Object?>(), 'episodes': episodes}
        else
          season,
    ],
  };
}

List<EpisodeOption> episodeOptionsForSeason(
  Map<String, Object?>? tmdbData,
  int seasonNumber,
) {
  final selectedSeason = _season(tmdbData, seasonNumber);
  if (selectedSeason == null) return const [];

  final episodes = selectedSeason['episodes'];
  if (episodes is List<dynamic> && episodes.isNotEmpty) {
    return episodes
        .whereType<Map>()
        .map((episode) => episode.cast<String, Object?>())
        .map((episode) {
          final number =
              ShowPayloadHelper.asIntValue(episode['episode_number']) ??
              ShowPayloadHelper.asIntValue(episode['episodeNumber']);
          if (number == null || number <= 0) return null;
          final name = ShowPayloadHelper.asStringValue(episode['name']);
          final airDate = ShowPayloadHelper.asStringValue(
            episode['air_date'] ?? episode['airDate'],
          );
          final defaultName = RegExp(
            r'^Episode \d+$',
            caseSensitive: false,
          ).hasMatch(name ?? '');
          final suffix = airDate != null && !_hasAiredByDate(airDate)
              ? ' - $airDate'
              : (!defaultName && name != null ? ': $name' : '');
          return EpisodeOption(
            number: number,
            label: 'Ep $number$suffix',
            isAired: _hasAiredByDate(airDate),
          );
        })
        .whereType<EpisodeOption>()
        .toList()
      ..sort((a, b) => a.number.compareTo(b.number));
  }

  final count =
      ShowPayloadHelper.asIntValue(selectedSeason['episode_count']) ??
      ShowPayloadHelper.asIntValue(selectedSeason['episodeCount']) ??
      0;
  if (count <= 0) return const [];
  final airDate = ShowPayloadHelper.asStringValue(
    selectedSeason['air_date'] ?? selectedSeason['airDate'],
  );
  final seasonHasAired = airDate == null || _hasAiredByDate(airDate);
  if (!seasonHasAired) {
    return const [];
  }
  return List.generate(
    count,
    (index) => EpisodeOption(
      number: index + 1,
      label: 'Ep ${index + 1}',
      isAired: true,
    ),
  );
}

bool containsSeason(List<SeasonOption> seasons, int seasonNumber) {
  return seasons.any((season) => season.number == seasonNumber);
}

bool containsEpisode(List<EpisodeOption> episodes, int episodeNumber) {
  return episodeNumber == 0 ||
      episodes.any((episode) => episode.number == episodeNumber);
}

int? _seasonNumber(Map season) =>
    ShowPayloadHelper.asIntValue(season['season_number']) ??
    ShowPayloadHelper.asIntValue(season['seasonNumber']);

Map<String, Object?>? _season(
  Map<String, Object?>? tmdbData,
  int seasonNumber,
) {
  final seasonsValue = tmdbData?['seasons'];
  if (seasonsValue is! List<dynamic>) return null;
  for (final season in seasonsValue.whereType<Map>()) {
    if (_seasonNumber(season) == seasonNumber) {
      return season.cast<String, Object?>();
    }
  }
  return null;
}

bool _hasAiredByDate(String? airDate) {
  if (airDate == null || airDate.isEmpty) return true;
  final parts = airDate.split('-').map(int.tryParse).toList();
  if (parts.length < 3 ||
      parts[0] == null ||
      parts[1] == null ||
      parts[2] == null) {
    return true;
  }
  final localAirDate = DateTime(parts[0]!, parts[1]!, parts[2]!);
  return !localAirDate.isAfter(DateTime.now());
}
