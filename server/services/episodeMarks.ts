/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// Storing episode marks (src/lib/episodeMarks.ts). Deleting a show deletes
// its marks in the database (createEpisodeMarkTriggers in
// database-migrations.ts), so every path that deletes one does.

import { db } from "../db";
import {
  episodeMarkId,
  readEpisodeMark,
  type EpisodeMark,
  type EpisodeMarkEdit,
} from "../../src/lib/episodeMarks";
import { recordServerSyncOperation } from "./syncLog";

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

/** A request's edits of a show's marks, or null when one cannot be used. */
export function readEpisodeMarkEdits(showId: string, value: unknown): EpisodeMarkEdit[] | null {
  if (value === undefined) return [];
  if (!Array.isArray(value)) return null;
  const edits: EpisodeMarkEdit[] = [];
  for (const row of value) {
    const mark = readEpisodeMark(row && typeof row === "object" ? { ...row, showId } : row);
    if (!mark) return null;
    const { showId: _, ...edit } = mark;
    edits.push(edit);
  }
  return edits;
}

/**
 * Stores edits of a show's marks and logs each for devices. Call in the
 * transaction of the edit they belong to; the caller checks the show exists.
 * Returns how many a newer edit kept out.
 */
export function recordEpisodeMarks(
  accountId: string,
  profileId: string,
  showId: string,
  edits: EpisodeMarkEdit[],
  request: { method?: string; originalUrl?: string } = {},
): number {
  let refused = 0;
  for (const edit of edits) {
    const row = storeEpisodeMark(accountId, profileId, { ...edit, showId });
    if (!row) {
      refused += 1;
      continue;
    }
    recordServerSyncOperation({
      accountId,
      profileId,
      entityType: "episode_mark",
      entityId: row.id,
      action: "create",
      payload: { ...row },
      createdAt: row.updatedAt,
      requestMethod: request.method,
      requestUrl: request.originalUrl,
    });
  }
  return refused;
}
