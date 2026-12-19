/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// Storing what TMDB answered about a title, for every profile that has it
// (server/titles.ts). It is cache data, not a user's edit, so it leaves every
// row's updatedAt alone and logs no sync operation: a refresh would otherwise
// beat device edits made before it but pushed after. Devices get the details
// when they sync titles (services/titleSync.ts).

import { db } from "../db";
import type { SourceRow, StoredShowRow } from "../db/types";
import { getSourceScopeId } from "../sourceScope";
import {
  parseTitleDetails,
  titleFieldsFromDetails,
  withEpisodesFrom,
  type TitleDetails,
} from "../titleDetails";
import { updateTitle, usedTitle } from "../titles";
import { tmdbPosterProxyUrl } from "./tmdb";
import { availableSinceAfterRefresh } from "../../src/lib/movieAvailability";
import type { MediaType } from "../../src/lib/titleIdentity";
import type { Source } from "../../src/lib/types";
import { todayCalendarDate } from "../../src/lib/utils";

/**
 * Replaces a title's details with those TMDB gave at [fetchedAt], keeping the
 * stored episodes of any season they do not carry. Does nothing when no row
 * uses the title, as when its last one was deleted while TMDB answered.
 * [fetchedAt] is now, except for details a device sends, whose age may also
 * be unknown.
 */
export function storeFetchedDetails(
  mediaType: MediaType,
  tmdbId: number,
  fetched: TitleDetails,
  fetchedAt: number | null = Date.now(),
): void {
  db.transaction(() => {
    const stored = usedTitle(mediaType, tmdbId);
    if (!stored) return;
    const previous = parseTitleDetails(stored.tmdbData);
    const details = withEpisodesFrom(fetched, previous);
    updateTitle(mediaType, tmdbId, {
      ...titleFieldsFromDetails(details),
      posterUrl: tmdbPosterProxyUrl(details.poster_path),
      tmdbData: JSON.stringify(details),
      fetchedAt,
    });
    if (mediaType === "movie") updateAvailableSince(tmdbId, previous, details, Date.now());
  })();
}

// Each profile's own, because it depends on that profile's sources.
function updateAvailableSince(
  tmdbId: number,
  previous: TitleDetails | null,
  details: TitleDetails,
  now: number,
): void {
  const movies = db
    .prepare(
      "SELECT id, profileId, availableSince FROM shows WHERE mediaType = 'movie' AND tmdbId = ?",
    )
    .all(tmdbId) as Pick<StoredShowRow, "id" | "profileId" | "availableSince">[];
  for (const movie of movies) {
    const sources = db
      .prepare("SELECT * FROM sources WHERE profileId = ? ORDER BY name ASC")
      .all(getSourceScopeId(movie.profileId)) as SourceRow[] as unknown as Source[];
    const availableSince = availableSinceAfterRefresh({
      previousTmdbData: previous,
      nextTmdbData: details,
      availableSince: movie.availableSince,
      sources,
      now,
      today: todayCalendarDate(),
    });
    db.prepare("UPDATE shows SET availableSince = ? WHERE id = ?").run(availableSince, movie.id);
  }
}
