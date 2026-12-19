/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// A recommendation's TMDB details, from `/tv/:id` or `/movie/:id` by its
// media type with its providers, so a card can show its year, seasons,
// rating and where the profile can watch it without asking TMDB each time.
// They are stored with the title, shared with any show of it
// (services/fetchedTitles.ts).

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

// A recommendation row as the API carries it, with tmdbData parsed. Sync
// carries it without (`withoutTitleFields`).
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
