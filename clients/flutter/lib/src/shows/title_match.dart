// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

// Find on TMDB: giving a title entered by hand the TMDB title it is, as the
// web's `src/lib/titleMatch.ts`, which has the rule. Both are held to
// `test/fixtures/title-match.json`.

import '../tmdb/tmdb_models.dart';
import 'show_payload_helper.dart';
import 'title_identity.dart';

/// What making a show the title [bundle] is changes in its [payload], the
/// name included.
Map<String, Object?> matchedShowUpdates(
  Map<String, Object?> payload,
  TmdbShowBundle bundle,
) {
  final updates = {
    'title': ?bundle.title,
    ...ShowPayloadHelper.titleFieldsFrom(bundle),
  };
  if (ShowPayloadHelper.mediaTypeOf(payload) == MediaType.movie) return updates;
  final newest = ShowPayloadHelper.newestEpisode({...payload, ...updates});
  return {
    ...updates,
    if (newest != null)
      'lastAcknowledgedEpisode': 'S${newest.season}E${newest.episode}',
  };
}

/// Whether TMDB lists the episode a show is at, or its season when none is
/// watched. Numbers kept by hand may follow another count of the seasons.
bool isPositionListed(Map<String, Object?> payload) {
  final number = ShowPayloadHelper.asIntValue(payload['currentSeason']) ?? 1;
  final episode = ShowPayloadHelper.asIntValue(payload['currentEpisode']) ?? 0;
  final seasons = ShowPayloadHelper.extractTmdbData(payload)?['seasons'];
  if (seasons is! List) return false;
  for (final season in seasons.whereType<Map>()) {
    if (ShowPayloadHelper.asIntValue(season['season_number']) != number) {
      continue;
    }
    final episodes = season['episodes'];
    return [
      ShowPayloadHelper.asIntValue(season['episode_count']) ?? 0,
      if (episodes is List)
        for (final stored in episodes.whereType<Map>())
          ShowPayloadHelper.asIntValue(stored['episode_number']) ?? 0,
    ].any((last) => episode <= last);
  }
  return false;
}
