/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// What makes two titles the same title, across profiles, devices, share
// codes, household sends and backups. Mirrored by `title_identity.dart` in
// the Flutter client; both are held to test/fixtures/sent-summary.json.
//
// - A title is TV or a movie (`mediaType`). TMDB numbers movies and TV
//   separately, so TV 1234 and movie 1234 are unrelated: a TMDB id only
//   names a title together with its media type.
// - Missing reads as TV. Nothing before movies could hold one, so a row,
//   share code, household send or backup without a media type is TV.
// - The media type is fixed when a title is created. Nothing edits it, so
//   updates never carry it.

export type MediaType = "tv" | "movie";

export interface TitleKey {
  title: string;
  mediaType?: MediaType | null;
  tmdbId?: number | null;
}

// A stored or sent media type, missing as TV. Null when the value is not a
// media type, which the caller refuses rather than guessing.
export function readMediaType(value: unknown): MediaType | null {
  if (value === undefined || value === null) return "tv";
  return value === "tv" || value === "movie" ? value : null;
}

export function isMovie(key: Pick<TitleKey, "mediaType">): boolean {
  return key.mediaType === "movie";
}

function mediaTypeOf(key: Pick<TitleKey, "mediaType">): MediaType {
  return key.mediaType ?? "tv";
}

// The same TMDB title: the same media type and TMDB id.
export function isSameTmdbTitle(
  a: Pick<TitleKey, "mediaType" | "tmdbId">,
  b: Pick<TitleKey, "mediaType" | "tmdbId">,
): boolean {
  return a.tmdbId != null && a.tmdbId === b.tmdbId && mediaTypeOf(a) === mediaTypeOf(b);
}

// Whether two titles are the same title: the same media type, and the same
// TMDB id or the same title ignoring case and surrounding spaces, as the
// server's `match_key` compares them. The title covers titles typed in
// without a TMDB match. A series and a film of one name are two titles.
// The received record matches an incoming title the same way
// (`classifyIncomingShow`), so a title reads as a repeat on either side of
// a send by one rule.
export function isSameTitle(a: TitleKey, b: TitleKey): boolean {
  if (mediaTypeOf(a) !== mediaTypeOf(b)) return false;
  if (isSameTmdbTitle(a, b)) return true;
  return a.title.trim().toLowerCase() === b.title.trim().toLowerCase();
}
