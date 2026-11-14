/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// Importing shows another profile sent: a friend's share code
// (`POST /api/share/import`) or a household send accepted from the inbox
// (`POST /api/share/inbox/:id/accept`). A household send is a share code
// the server delivers, so both follow the same rules. Flutter's
// `ShareImportService` follows them too; see _Importing a share code_ in
// docs/architecture.md.

import crypto from "crypto";
import { db } from "../db";
import type { RecommendationRow, ShowRow } from "../db/types";
import { recommendationPayload } from "./recommendationDetails";
import type { ShareBundleData } from "./share";
import { recordServerSyncOperation } from "./syncLog";

export type IncomingShow = ShareBundleData["shows"][number];

/**
 * How an import treats a show from another profile. Flutter's
 * `classifyIncomingShow` follows the same rules.
 * - `duplicate`: already a recommendation (same TMDB id or title) or a
 *   library show (same TMDB id). Skipped.
 * - `receivedBefore`: this sender sent it before. Imported again, because a
 *   re-send is a deliberate nudge, and the preview says so.
 * - `new`: imported.
 */
export function classifyIncomingShow(
  profileId: string,
  senderProfileId: string,
  show: IncomingShow,
): "duplicate" | "receivedBefore" | "new" {
  if (findExistingMatch(profileId, show)) return "duplicate";
  const received = db
    .prepare(
      "SELECT id FROM received_recommendations WHERE profileId = ? AND friendProfileId = ? AND ((tmdbId = ? AND tmdbId IS NOT NULL) OR LOWER(title) = LOWER(?))",
    )
    .get(profileId, senderProfileId, show.tmdbId ?? null, show.title);
  return received ? "receivedBefore" : "new";
}

/**
 * What the profile already has that makes an incoming show a duplicate: a
 * library show (watching, or archived) or a recommendation. Null when the
 * show is not a duplicate. The household inbox shows it on each show, so
 * the user sees before accepting what the accept will skip.
 */
export type ExistingMatch = "watching" | "archived" | "recommendation";

export function findExistingMatch(profileId: string, show: IncomingShow): ExistingMatch | null {
  if (show.tmdbId != null) {
    const libraryShow = db
      .prepare("SELECT isArchived FROM shows WHERE profileId = ? AND tmdbId = ?")
      .get(profileId, show.tmdbId) as Pick<ShowRow, "isArchived"> | undefined;
    if (libraryShow) return libraryShow.isArchived ? "archived" : "watching";
  }
  return findRecommendationId(profileId, show) ? "recommendation" : null;
}

export function findRecommendationId(profileId: string, show: IncomingShow): string | undefined {
  const row = db
    .prepare(
      "SELECT id FROM recommendations WHERE profileId = ? AND ((tmdbId = ? AND tmdbId IS NOT NULL) OR LOWER(title) = LOWER(?))",
    )
    .get(profileId, show.tmdbId ?? null, show.title) as Pick<RecommendationRow, "id"> | undefined;
  return row?.id;
}

export function findLibraryShowId(profileId: string, show: IncomingShow): string | undefined {
  if (show.tmdbId == null) return undefined;
  const row = db
    .prepare("SELECT id FROM shows WHERE profileId = ? AND tmdbId = ?")
    .get(profileId, show.tmdbId) as Pick<ShowRow, "id"> | undefined;
  return row?.id;
}

export interface ImportIncomingShowsInput {
  accountId: string;
  profileId: string;
  senderProfileId: string;
  // The importing profile's contact for the sender. A household sender
  // need not be a friend, so it can be missing.
  contactId: string | null;
  // Written as each new recommendation's recommender.
  recommender: string;
  shows: IncomingShow[];
  requestMethod: string;
  requestUrl: string;
}

/**
 * Records every show in the received record, creates a recommendation for
 * each one that is not a duplicate, and logs both for device sync. Returns
 * how many recommendations it created. Call it inside a transaction.
 */
export function importIncomingShows(input: ImportIncomingShowsInput): number {
  const { accountId, profileId, senderProfileId, contactId } = input;
  const insertRec = db.prepare(`
    INSERT INTO recommendations (id, userId, profileId, title, recommender, notes, service, tmdbId, posterUrl)
    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
  `);
  const insertReceived = db.prepare(`
    INSERT INTO received_recommendations (id, userId, profileId, tmdbId, contactId, receivedAt, friendProfileId, title)
    VALUES (?, ?, ?, ?, ?, ?, ?, ?)
  `);
  const insertRecRecommender = db.prepare(`
    INSERT OR IGNORE INTO recommendation_recommenders (recommendationId, contactId)
    VALUES (?, ?)
  `);
  const insertShowRecommender = db.prepare(`
    INSERT OR IGNORE INTO show_recommenders (showId, contactId)
    VALUES (?, ?)
  `);
  const logCreate = (entityType: string, entityId: string, payload: Record<string, unknown>) =>
    recordServerSyncOperation({
      accountId,
      profileId,
      entityType,
      entityId,
      action: "create",
      payload,
      requestMethod: input.requestMethod,
      requestUrl: input.requestUrl,
    });

  let importedCount = 0;
  for (const show of input.shows) {
    // Classify before recording this receipt, so the show does not match
    // its own row.
    const kind = classifyIncomingShow(profileId, senderProfileId, show);

    const received = {
      id: crypto.randomUUID(),
      profileId,
      tmdbId: show.tmdbId ?? null,
      // The column is required; an empty value means no contact. Matching
      // uses friendProfileId.
      contactId: contactId ?? "",
      receivedAt: Date.now(),
      friendProfileId: senderProfileId,
      title: show.title,
    };
    insertReceived.run(
      received.id,
      accountId,
      profileId,
      received.tmdbId,
      received.contactId,
      received.receivedAt,
      received.friendProfileId,
      received.title,
    );
    logCreate("received", received.id, received);

    if (kind === "duplicate") {
      if (contactId) {
        const existingRecId = findRecommendationId(profileId, show);
        if (existingRecId) {
          insertRecRecommender.run(existingRecId, contactId);
        } else {
          const existingShowId = findLibraryShowId(profileId, show);
          if (existingShowId) insertShowRecommender.run(existingShowId, contactId);
        }
      }
      continue;
    }

    // Incoming shows carry no notes, so notes stay empty.
    const recId = crypto.randomUUID();
    insertRec.run(
      recId,
      accountId,
      profileId,
      show.title,
      input.recommender,
      null,
      show.service ?? null,
      show.tmdbId ?? null,
      show.posterUrl ?? null,
    );
    if (contactId) insertRecRecommender.run(recId, contactId);
    const row = db.prepare("SELECT * FROM recommendations WHERE id = ?").get(recId) as
      RecommendationRow | undefined;
    if (row) logCreate("recommendation", recId, recommendationPayload(row));
    importedCount++;
  }
  return importedCount;
}
