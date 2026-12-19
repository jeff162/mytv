// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

// Replacing what this device knows about a title, for every profile on it
// that has the title (see the titles comment in local_database.dart).
//
// - It is cache data, not a user's edit, so it leaves every row's updatedAt
//   alone and queues nothing.
// - TMDB's answer to this device always replaces the stored details
//   ([storeFetchedDetails]).
// - The server's copy replaces them when it is the newer
//   ([storeServerTitle]), as `sync/title_sync.dart` decides.

import 'dart:convert';

import '../local/local_database.dart';
import '../local/local_models.dart';
import '../local/title_details.dart';
import '../local/title_freshness.dart';
import '../session/session_bootstrap.dart';
import '../sync/sync_types.dart';
import 'movie_availability.dart';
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

/// Stores the server's copy of a title, if it is still newer than the one
/// here. [profileId] is the profile being synced, whose shows brought the
/// server's own `availableSince`, so those are left alone.
Future<void> storeServerTitle(
  LocalDatabase database,
  ServerTitle title, {
  required TitleHolder device,
  required String profileId,
}) => database.transaction(() async {
  final stored = await database.usedTitle(title.mediaType, title.tmdbId);
  if (stored == null || !isNewerCopy(title.copy, stored.copy, device)) return;
  final details = title.details;
  if (details == null) {
    await database.updateTitle(title.mediaType, title.tmdbId, {
      'posterUrl': title.posterUrl,
    });
    return;
  }
  if (areAnotherTitles(details, title.tmdbId)) return;
  await _replaceDetails(
    database,
    stored,
    details,
    columns: {
      ...titleColumnsFromDetails(details),
      'posterUrl': title.posterUrl,
    },
    fetchedAt: title.fetchedAt,
    leaveProfileId: profileId,
  );
});

Future<void> _replaceDetails(
  LocalDatabase database,
  LocalTitle stored,
  TitleDetails incoming, {
  required Map<String, Object?> columns,
  required int? fetchedAt,
  String? leaveShowId,
  String? leaveProfileId,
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
    if (movie.id == leaveShowId || movie.profileId == leaveProfileId) continue;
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
