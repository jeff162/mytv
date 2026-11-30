/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// TMDB details stored on a recommendation (`recommendations.tmdbData`),
// from `/tv/:id` or `/movie/:id` by its media type with its providers, so
// a card can show its year, seasons, rating and where the profile can
// watch it without asking TMDB each time. Like a show's tmdbData, this is
// refreshable cache data, not something the user edits: writing it leaves
// `updatedAt` alone, so it never wins a last-write-wins race against a
// user's edit, and logs no sync operation. Devices keep and refresh their
// own copy, and take the server's from the snapshot.

import { db } from "../db";
import type { RecommendationRow } from "../db/types";
import { fetchRecommendationDetails } from "./tmdb";
import type { MediaType } from "../../src/lib/titleIdentity";

// Fetches and stores one recommendation's details. Returns them, or null
// when TMDB can't answer (no key, offline, unknown id).
export async function fillRecommendationDetails(
  id: string,
  profileId: string,
  mediaType: MediaType,
  tmdbId: number,
): Promise<unknown | null> {
  const details = await fetchRecommendationDetails(mediaType, tmdbId);
  if (!details) return null;
  db.prepare("UPDATE recommendations SET tmdbData = ? WHERE id = ? AND profileId = ?").run(
    JSON.stringify(details),
    id,
    profileId,
  );
  return details;
}

// Refreshes every recommendation in the profile that has a TMDB id.
// Serial, like the show refresh, to stay under TMDB's rate limit.
export async function refreshRecommendationDetails(profileId: string): Promise<number> {
  const recs = db
    .prepare(
      "SELECT id, mediaType, tmdbId FROM recommendations WHERE profileId = ? AND tmdbId IS NOT NULL",
    )
    .all(profileId) as Pick<RecommendationRow, "id" | "mediaType" | "tmdbId">[];
  let updatedCount = 0;
  for (const rec of recs) {
    if (rec.tmdbId == null) continue;
    if (await fillRecommendationDetails(rec.id, profileId, rec.mediaType, rec.tmdbId)) {
      updatedCount++;
    }
  }
  return updatedCount;
}

// A recommendation row as the API and sync payloads carry it: tmdbData
// parsed, as show payloads have it.
export function recommendationPayload(row: RecommendationRow): Record<string, unknown> {
  return { ...row, tmdbData: parseJsonColumn(row.tmdbData) };
}

function parseJsonColumn(value: string | null | undefined): unknown {
  if (!value) return null;
  try {
    return JSON.parse(value);
  } catch {
    return null;
  }
}
