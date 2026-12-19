// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

// Reading the TMDB details a `titles` row stores, as the server's
// `server/titleDetails.ts`. Pure, so the migration that fills the table and
// the running app share it.

import 'dart:convert';

import '../shows/show_payload_helper.dart';

typedef TitleDetails = Map<String, Object?>;

/// The fields a show or recommendation carries in its payload that its
/// `titles` row holds.
const titleFields = [
  'posterUrl',
  'nextEpisodeReleaseDate',
  'lastAiredDate',
  'totalSeasons',
  'totalEpisodes',
  'tmdbData',
];

/// A show's or recommendation's payload as the sync queue keeps it: titles
/// sync on their own, so without the [titleFields].
String? withoutTitleFields(String? payloadJson) {
  final payload = ShowPayloadHelper.decodeObjectMap(payloadJson);
  if (!titleFields.any(payload.containsKey)) return payloadJson;
  return jsonEncode({
    for (final MapEntry(:key, :value) in payload.entries)
      if (!titleFields.contains(key)) key: value,
  });
}

/// Details as an object, from JSON text or a payload; null when they are
/// neither.
TitleDetails? parseTitleDetails(Object? value) {
  var details = value;
  if (details is String) {
    try {
      details = jsonDecode(details);
    } on FormatException {
      return null;
    }
  }
  return details is Map ? details.cast<String, Object?>() : null;
}

/// Whether [details] say they are another title's than [tmdbId]. Every
/// profile would see them, so they are not stored.
bool areAnotherTitles(TitleDetails details, int tmdbId) {
  final id = details['id'];
  return id is num && id != tmdbId;
}

/// The columns of a `titles` row that its details decide.
Map<String, Object?> titleColumnsFromDetails(TitleDetails details) => {
  'title': ShowPayloadHelper.asStringValue(details['name'] ?? details['title']),
  'nextEpisodeReleaseDate': _airDate(details['next_episode_to_air']),
  'lastAiredDate': _airDate(details['last_episode_to_air']),
  'totalSeasons': ShowPayloadHelper.asIntValue(details['number_of_seasons']),
  'totalEpisodes': ShowPayloadHelper.asIntValue(details['number_of_episodes']),
  'watchRegion': ShowPayloadHelper.asStringValue(details['watch_region']),
};

/// The columns a show's or recommendation's [payload] gives its title: its
/// own fields, or what its [details] decide where it has none.
Map<String, Object?> titleColumnsFromPayload(
  Map<String, Object?> payload,
  TitleDetails? details,
) {
  final decided = details == null
      ? const <String, Object?>{}
      : titleColumnsFromDetails(details);
  Object? text(String field) =>
      ShowPayloadHelper.asStringValue(payload[field]) ?? decided[field];
  Object? count(String field) {
    final value = ShowPayloadHelper.asIntValue(payload[field]);
    return value != null && value > 0 ? value : decided[field];
  }

  return {
    'title': decided['title'],
    'posterUrl': text('posterUrl'),
    'nextEpisodeReleaseDate': text('nextEpisodeReleaseDate'),
    'lastAiredDate': text('lastAiredDate'),
    'totalSeasons': count('totalSeasons'),
    'totalEpisodes': count('totalEpisodes'),
    'watchRegion': decided['watchRegion'],
  };
}

/// [details] with the episodes [other] has for any season [details] lists
/// without them. Episode dates are fetched only for the seasons around one
/// viewer's position, so each copy of a title may hold seasons the other
/// lacks, and other profiles may be on those.
TitleDetails withEpisodesFrom(TitleDetails details, TitleDetails? other) {
  final seasons = details['seasons'];
  final otherSeasons = other?['seasons'];
  if (seasons is! List || otherSeasons is! List) return details;
  final episodes = {
    for (final season in otherSeasons)
      if (season is Map && season['episodes'] is List)
        season['season_number']: season['episodes'],
  };
  return {
    ...details,
    'seasons': [
      for (final season in seasons)
        if (season is Map &&
            season['episodes'] is! List &&
            episodes.containsKey(season['season_number']))
          {...season, 'episodes': episodes[season['season_number']]}
        else
          season,
    ],
  };
}

/// The `titles` columns for several stored copies of one title, each a whole
/// show or recommendation payload, as the server's migration 50 merges them.
/// Nothing says when a copy was fetched, so the one that knows the latest
/// episode is kept, with the episodes of seasons only other copies have.
Map<String, Object?> mergedTitleColumns(List<Map<String, Object?>> payloads) {
  final copies = [
    for (final payload in payloads)
      (payload: payload, details: parseTitleDetails(payload['tmdbData'])),
  ];
  copies.sort((a, b) {
    if ((a.details == null) != (b.details == null)) {
      return a.details == null ? 1 : -1;
    }
    final fieldsA = titleColumnsFromDetails(a.details ?? const {});
    final fieldsB = titleColumnsFromDetails(b.details ?? const {});
    final byDate = (fieldsB['lastAiredDate'] as String? ?? '').compareTo(
      fieldsA['lastAiredDate'] as String? ?? '',
    );
    if (byDate != 0) return byDate;
    return (fieldsB['totalEpisodes'] as int? ?? 0).compareTo(
      fieldsA['totalEpisodes'] as int? ?? 0,
    );
  });

  var details = copies.first.details;
  for (final copy in copies.skip(1)) {
    if (details != null) details = withEpisodesFrom(details, copy.details);
  }
  // What the kept details decide comes first, then any copy's own fields.
  final merged = details == null
      ? <String, Object?>{}
      : titleColumnsFromDetails(details);
  for (final copy in copies) {
    for (final MapEntry(:key, :value) in titleColumnsFromPayload(
      copy.payload,
      null,
    ).entries) {
      merged[key] ??= value;
    }
  }
  return {...merged, 'tmdbData': details == null ? null : jsonEncode(details)};
}

String? _airDate(Object? episode) => episode is Map
    ? ShowPayloadHelper.asStringValue(episode['air_date'])
    : null;
