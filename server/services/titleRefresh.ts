/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// Bringing a profile's titles up to date from TMDB, by the age of each
// (server/titleFreshness.ts). Flutter's `shows/title_refresh.dart` does the
// same on a device.
//
// - Opening the web app asks for the titles that are out of date, and
//   Settings' Refresh for all but those just fetched.
// - One refresh runs at a time, and each title is looked at again just before
//   it is fetched. So a request made during a refresh waits for it, and a
//   title is fetched once however many profiles or pages ask for it. One at a
//   time also keeps under TMDB's rate limit.
// - Each title is stored as it is fetched, so a refresh that stops partway
//   goes on from there next time.
// - When TMDB is failing, the refresh stops and says so, and opening the app
//   does not ask TMDB again for RETRY_AFTER_FAILURE_MS.

import { db } from "../db";
import { isOutOfDate, JUST_FETCHED_MS, MAX_TITLE_AGE_MS } from "../titleFreshness";
import { parseTitleDetails } from "../titleDetails";
import { listProfileTitles, usedTitle } from "../titles";
import { storeFetchedDetails } from "./fetchedTitles";
import { fetchTitleForRefresh, lacksEpisodeDates, TmdbFailure, tmdbWatchRegion } from "./tmdb";
import type { MediaType } from "../../src/lib/titleIdentity";

export const RETRY_AFTER_FAILURE_MS = 15 * 60 * 1000;

let last: Promise<unknown> = Promise.resolve();
// On the clock that only goes up, since the wall clock can step back.
let failedAt: number | null = null;

/** Returns how many titles were fetched. Throws a TmdbFailure when TMDB is failing. */
export function refreshTitles(
  profileId: string,
  { all = false }: { all?: boolean } = {},
): Promise<number> {
  const run = last.then(() => refresh(profileId, all));
  last = run.catch(() => {});
  return run;
}

async function refresh(profileId: string, all: boolean): Promise<number> {
  const maxAge = all ? JUST_FETCHED_MS : MAX_TITLE_AGE_MS;
  let updated = 0;
  for (const { mediaType, tmdbId } of listProfileTitles(profileId)) {
    const viewers = viewerSeasons(mediaType, tmdbId);
    if (!needsFetch(mediaType, tmdbId, viewers, maxAge)) continue;
    if (!all && failedAt !== null && performance.now() - failedAt < RETRY_AFTER_FAILURE_MS) {
      throw new TmdbFailure("TMDB failed a moment ago; waiting before asking again");
    }
    let details;
    try {
      details = await fetchTitleForRefresh(mediaType, tmdbId, viewers);
    } catch (e) {
      failedAt = performance.now();
      throw e;
    }
    failedAt = null;
    if (!details) continue;
    storeFetchedDetails(mediaType, tmdbId, details);
    updated++;
  }
  return updated;
}

/**
 * The season each profile with the show is on, since the stored episode
 * dates serve them all. Null when the title is only recommended.
 */
function viewerSeasons(mediaType: MediaType, tmdbId: number): number[] | null {
  const rows = db
    .prepare(
      "SELECT DISTINCT currentSeason FROM shows WHERE mediaType = ? AND tmdbId = ? ORDER BY currentSeason",
    )
    .all(mediaType, tmdbId) as Array<{ currentSeason: number | null }>;
  return rows.length === 0 ? null : rows.map((row) => row.currentSeason ?? 1);
}

function needsFetch(
  mediaType: MediaType,
  tmdbId: number,
  viewers: number[] | null,
  maxAge: number,
): boolean {
  // None when its last row was deleted while the refresh ran.
  const title = usedTitle(mediaType, tmdbId);
  if (!title) return false;
  const { watchRegion, fetchedAt } = title;
  const isOlderThan = (age: number) =>
    isOutOfDate(
      { hasDetails: title.tmdbData !== null, watchRegion, fetchedAt },
      { watchRegion: tmdbWatchRegion(), maxAge: age, now: Date.now() },
    );
  if (isOlderThan(maxAge)) return true;
  // Not when just fetched: a season TMDB lists and cannot give would
  // otherwise be asked for at every opening.
  return (
    mediaType === "tv" &&
    viewers !== null &&
    isOlderThan(JUST_FETCHED_MS) &&
    lacksEpisodeDates(parseTitleDetails(title.tmdbData), viewers)
  );
}
