// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

// Replacing what this device knows about a title, for every profile on it
// that has the title (see the titles comment in local_database.dart).
//
// - It is cache data, not a user's edit, so it leaves every row's updatedAt
//   alone and queues nothing.
// - TMDB's answer to this device always replaces the stored details
//   ([storeFetchedDetails]).
// - The server's copy, which comes inside each show of a snapshot, does not
//   say when it was fetched. It replaces only details this device did not
//   fetch itself ([storeServerDetails]): a device without a TMDB key has no
//   other way to learn of new episodes, and one that fetches would otherwise
//   lose a newer answer at every sync.

import 'dart:convert';

import '../local/local_database.dart';
import '../local/local_models.dart';
import '../local/title_details.dart';
import '../session/session_bootstrap.dart';
import 'movie_availability.dart';
import 'show_payload_helper.dart';
import 'title_identity.dart';

/// Stores what TMDB just answered. Returns false, and stores nothing, when
/// no row uses the title, as when its last one was deleted while TMDB
/// answered. [addedShowId] is a show just added with these details, for
/// which nothing has changed.
Future<bool> storeFetchedDetails(
  LocalDatabase database, {
  required MediaType mediaType,
  required int tmdbId,
  required TitleDetails details,
  String? posterUrl,
  String? addedShowId,
}) => database.transaction(() async {
  final stored = await database.usedTitle(mediaType, tmdbId);
  if (stored == null) return false;
  await _replaceDetails(
    database,
    stored,
    details,
    columns: {...titleColumnsFromDetails(details), 'posterUrl': posterUrl},
    fetchedAt: DateTime.now().millisecondsSinceEpoch,
    leaveShowId: addedShowId,
  );
  return true;
});

/// Takes the details inside [row], a show or recommendation from a server
/// snapshot that is already stored. The row brought the server's own
/// `availableSince`, so that is kept.
Future<void> storeServerDetails(
  LocalDatabase database,
  Map<String, Object?> row,
) async {
  final tmdbId = ShowPayloadHelper.asIntValue(row['tmdbId']);
  final offered = row['tmdbData'];
  if (tmdbId == null || offered == null) return;
  await database.transaction(() async {
    final stored = await database.usedTitle(
      ShowPayloadHelper.mediaTypeOf(row),
      tmdbId,
    );
    if (stored == null || stored.fetchedAt != null) return;
    // Most syncs bring what is stored already, so compare before parsing.
    if (offered == stored.tmdbDataText) return;
    final details = parseTitleDetails(offered);
    if (details == null || areAnotherTitles(details, tmdbId)) return;
    if (jsonEncode(withEpisodesFrom(details, stored.details)) ==
        stored.tmdbDataText) {
      return;
    }
    await _replaceDetails(
      database,
      stored,
      details,
      columns: titleColumnsFromPayload(row, details),
      fetchedAt: null,
      leaveShowId: ShowPayloadHelper.asStringValue(row['id']),
    );
  });
}

Future<void> _replaceDetails(
  LocalDatabase database,
  LocalTitle stored,
  TitleDetails incoming, {
  required Map<String, Object?> columns,
  required int? fetchedAt,
  required String? leaveShowId,
}) async {
  final previous = stored.details;
  final details = withEpisodesFrom(incoming, previous);
  // An answer without a name, poster or region says nothing about it; one
  // without a next episode says there is none.
  const keptWhenMissing = {'title', 'posterUrl', 'watchRegion'};
  await database.updateTitle(stored.mediaType, stored.tmdbId, {
    for (final MapEntry(:key, :value) in columns.entries)
      if (value != null || !keptWhenMissing.contains(key)) key: value,
    'tmdbData': jsonEncode(details),
    'fetchedAt': fetchedAt,
  });
  if (stored.mediaType != MediaType.movie) return;

  // Each profile's own, because it depends on that profile's sources.
  final now = DateTime.now().millisecondsSinceEpoch;
  for (final movie in await database.getMovieAvailability(stored.tmdbId)) {
    if (movie.id == leaveShowId) continue;
    final availableSince = MovieAvailabilityRules.availableSinceAfterRefresh(
      previousTmdbData: previous,
      nextTmdbData: details,
      availableSince: movie.availableSince,
      sources: await database.getSources(
        profileId: await SessionBootstrapService.sourceScopeId(
          database,
          movie.profileId,
        ),
      ),
      now: now,
      today: MovieAvailabilityRules.todayCalendarDate(),
    );
    if (availableSince != movie.availableSince) {
      await database.setAvailableSince(movie.id, availableSince);
    }
  }
}
