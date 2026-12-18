/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// A recommendation's TMDB details, from `/tv/:id` or `/movie/:id` by its
// media type with its providers, so a card can show its year, seasons,
// rating and where the profile can watch it without asking TMDB each time.
// They are stored with the title, shared with any show of it
// (services/fetchedTitles.ts).

import { db } from "../db";
import type { RecommendationRow } from "../db/types";
import { storeFetchedDetails } from "./fetchedTitles";
import { fetchRecommendationDetails } from "./tmdb";
import type { MediaType } from "../../src/lib/titleIdentity";

// Fetches and stores one recommendation's details. Returns them, or null
// when TMDB can't answer (no key, offline, unknown id).
export async function fillRecommendationDetails(
  mediaType: MediaType,
  tmdbId: number,
): Promise<unknown | null> {
  const details = await fetchRecommendationDetails(mediaType, tmdbId);
  if (!details) return null;
  storeFetchedDetails(mediaType, tmdbId, details);
  return details;
}

// Refreshes every recommendation in the profile that has a TMDB id.
// Serial, like the show refresh, to stay under TMDB's rate limit.
export async function refreshRecommendationDetails(profileId: string): Promise<number> {
  const recs = db
    .prepare(
      "SELECT mediaType, tmdbId FROM recommendations WHERE profileId = ? AND tmdbId IS NOT NULL",
    )
    .all(profileId) as Pick<RecommendationRow, "mediaType" | "tmdbId">[];
  let updatedCount = 0;
  for (const rec of recs) {
    if (rec.tmdbId == null) continue;
    if (await fillRecommendationDetails(rec.mediaType, rec.tmdbId)) updatedCount++;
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
