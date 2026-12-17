// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

// What makes two titles the same title, as the web's
// `src/lib/titleIdentity.ts` decides it; both are held to
// `test/fixtures/sent-summary.json`.
//
// - A title is TV or a movie. TMDB numbers movies and TV separately, so TV
//   1234 and movie 1234 are unrelated: a TMDB id only names a title together
//   with its media type.
// - Missing reads as TV. Nothing before movies could hold one, so a row,
//   share code, household send or backup without a media type is TV.
// - The media type is fixed when a title is created. Nothing edits it, so
//   sync updates never carry it.

/// TV or a movie. The names are the values rows and payloads store.
enum MediaType { tv, movie }

/// A stored or sent media type, missing as TV. Null when the value is not a
/// media type, which the caller refuses rather than guessing.
MediaType? readMediaType(Object? value) {
  if (value == null) return MediaType.tv;
  for (final type in MediaType.values) {
    if (value == type.name) return type;
  }
  return null;
}

/// What identifies a title across profiles.
typedef TitleKey = ({String title, MediaType mediaType, int? tmdbId});

/// The same TMDB title: the same media type and TMDB id.
bool isSameTmdbTitle(
  ({MediaType mediaType, int? tmdbId}) a,
  ({MediaType mediaType, int? tmdbId}) b,
) => a.tmdbId != null && a.tmdbId == b.tmdbId && a.mediaType == b.mediaType;

/// A map key naming a TMDB title, or null without a TMDB id: two titles
/// have the same key exactly when [isSameTmdbTitle] holds.
String? tmdbTitleKey(MediaType mediaType, int? tmdbId) =>
    tmdbId == null ? null : '${mediaType.name}:$tmdbId';

/// Whether two titles are the same title: the same media type, and the same
/// TMDB id or the same title ignoring case and surrounding spaces, as the
/// server's `match_key` compares them. The title covers titles typed in
/// without a TMDB match. A series and a film of one name are two titles.
bool isSameTitle(TitleKey a, TitleKey b) {
  if (a.mediaType != b.mediaType) return false;
  if (isSameTmdbTitle(
    (mediaType: a.mediaType, tmdbId: a.tmdbId),
    (mediaType: b.mediaType, tmdbId: b.tmdbId),
  )) {
    return true;
  }
  return a.title.trim().toLowerCase() == b.title.trim().toLowerCase();
}
