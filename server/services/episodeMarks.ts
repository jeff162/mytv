/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// Storing episode marks (src/lib/episodeMarks.ts). Deleting a show deletes
// its marks in the database (createEpisodeMarkTriggers in
// database-migrations.ts), so every path that deletes one does.

import { db } from "../db";
import { episodeMarkId, type EpisodeMark } from "../../src/lib/episodeMarks";

const COLUMNS =
  "id, profileId, showId, seasonNumber, episodeNumber, state, tmdbEpisodeId, updatedAt";

/** Whether the profile has the show a mark names. */
export function hasMarkedShow(profileId: string, showId: string): boolean {
  return Boolean(
    db.prepare("SELECT 1 FROM shows WHERE id = ? AND profileId = ?").get(showId, profileId),
  );
}

/**
 * Stores a mark unless a newer edit of it is stored. The caller checks the
 * show exists. Returns the row, or null when a newer edit stands.
 */
export function storeEpisodeMark(
  accountId: string,
  profileId: string,
  mark: Omit<EpisodeMark, "id" | "profileId">,
): EpisodeMark | null {
  const row: EpisodeMark = {
    id: episodeMarkId(mark.showId, mark.seasonNumber, mark.episodeNumber),
    profileId,
    showId: mark.showId,
    seasonNumber: mark.seasonNumber,
    episodeNumber: mark.episodeNumber,
    state: mark.state,
    tmdbEpisodeId: mark.tmdbEpisodeId,
    updatedAt: mark.updatedAt,
  };
  const result = db
    .prepare(
      `INSERT INTO episode_marks (${COLUMNS}, userId)
       VALUES (@id, @profileId, @showId, @seasonNumber, @episodeNumber, @state, @tmdbEpisodeId, @updatedAt, @userId)
       ON CONFLICT(id) DO UPDATE SET
         state = excluded.state,
         tmdbEpisodeId = COALESCE(excluded.tmdbEpisodeId, episode_marks.tmdbEpisodeId),
         updatedAt = excluded.updatedAt
       WHERE excluded.updatedAt >= episode_marks.updatedAt`,
    )
    .run({ ...row, userId: accountId });
  if (result.changes === 0) return null;
  return db.prepare(`SELECT ${COLUMNS} FROM episode_marks WHERE id = ?`).get(row.id) as EpisodeMark;
}

export function listEpisodeMarks(profileId: string | undefined): EpisodeMark[] {
  return db
    .prepare(
      `SELECT ${COLUMNS} FROM episode_marks WHERE profileId = ? ORDER BY showId, seasonNumber, episodeNumber`,
    )
    .all(profileId) as EpisodeMark[];
}
