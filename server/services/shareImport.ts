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
import { recordRecommender } from "./recommenders";
import type { ShareBundleData } from "./share";
import { recordServerSyncOperation } from "./syncLog";
import { readPosterUrl } from "../../src/lib/posterUrl";
import { readMediaType, type MediaType } from "../../src/lib/titleIdentity";

export type IncomingShow = Omit<ShareBundleData["shows"][number], "mediaType"> & {
  mediaType: MediaType;
};

/**
 * A share code's shows with their media types read: TV when left out, as
 * in a code from before movies. Null when one is not a media type, so the
 * code is refused rather than a title imported as the wrong kind.
 */
export function readIncomingShows(shows: ShareBundleData["shows"]): IncomingShow[] | null {
  const read: IncomingShow[] = [];
  for (const show of shows) {
    const mediaType = readMediaType(show.mediaType);
    if (!mediaType) return null;
    read.push({ ...show, mediaType });
  }
  return read;
}

/**
 * How an import treats a show from another profile. Flutter's
 * `classifyIncomingShow` follows the same rules.
 * - `duplicate`: already a recommendation (same TMDB title, or the same
 *   title) or a library show (same TMDB title). Skipped. A TMDB title is a
 *   media type and TMDB id together, and a title matches only one of the
 *   same media type (src/lib/titleIdentity.ts).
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
      "SELECT id FROM received_recommendations WHERE profileId = ? AND friendProfileId = ? AND mediaType = ? AND ((tmdbId = ? AND tmdbId IS NOT NULL) OR match_key(title) = match_key(?))",
    )
    .get(profileId, senderProfileId, show.mediaType, show.tmdbId ?? null, show.title);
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
      .prepare("SELECT isArchived FROM shows WHERE profileId = ? AND mediaType = ? AND tmdbId = ?")
      .get(profileId, show.mediaType, show.tmdbId) as Pick<ShowRow, "isArchived"> | undefined;
    if (libraryShow) return libraryShow.isArchived ? "archived" : "watching";
  }
  return findRecommendationId(profileId, show) ? "recommendation" : null;
}

export function findRecommendationId(profileId: string, show: IncomingShow): string | undefined {
  const row = db
    .prepare(
      "SELECT id FROM recommendations WHERE profileId = ? AND mediaType = ? AND ((tmdbId = ? AND tmdbId IS NOT NULL) OR match_key(title) = match_key(?))",
    )
    .get(profileId, show.mediaType, show.tmdbId ?? null, show.title) as
    Pick<RecommendationRow, "id"> | undefined;
  return row?.id;
}

export function findLibraryShowId(profileId: string, show: IncomingShow): string | undefined {
  if (show.tmdbId == null) return undefined;
  const row = db
    .prepare("SELECT id FROM shows WHERE profileId = ? AND mediaType = ? AND tmdbId = ?")
    .get(profileId, show.mediaType, show.tmdbId) as Pick<ShowRow, "id"> | undefined;
  return row?.id;
}

export interface ImportIncomingShowsInput {
  accountId: string;
  profileId: string;
  senderProfileId: string;
  // The importing profile's contact for the sender. A household sender
  // need not be a friend, so it can be missing.
  contactId: string | null;
  // The sender's name, for the recommender row when the sender is not a
  // friend.
  recommender: string;
  shows: IncomingShow[];
  requestMethod: string;
  requestUrl: string;
}

/**
 * Records every show in the received record, creates a recommendation for
 * each one that is not a duplicate, records the sender as a recommender of
 * each new recommendation and of the recommendation or library show a
 * duplicate matched, and logs all of it for device sync. Returns how many
 * recommendations it created. Call it inside a transaction.
 */
export function importIncomingShows(input: ImportIncomingShowsInput): number {
  const { accountId, profileId, senderProfileId, contactId } = input;
  const insertRec = db.prepare(`
    INSERT INTO recommendations (id, userId, profileId, title, notes, service, mediaType, tmdbId, posterUrl)
    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
  `);
  const insertReceived = db.prepare(`
    INSERT INTO received_recommendations (id, userId, profileId, mediaType, tmdbId, contactId, receivedAt, friendProfileId, title)
    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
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
  const recordSender = (parentKind: "show" | "recommendation", parentId: string) =>
    recordRecommender({
      accountId,
      profileId,
      parentKind,
      parentId,
      contactId,
      name: input.recommender,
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
      mediaType: show.mediaType,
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
      received.mediaType,
      received.tmdbId,
      received.contactId,
      received.receivedAt,
      received.friendProfileId,
      received.title,
    );
    logCreate("received", received.id, received);

    if (kind === "duplicate") {
      const existingRecId = findRecommendationId(profileId, show);
      if (existingRecId) {
        recordSender("recommendation", existingRecId);
      } else {
        const existingShowId = findLibraryShowId(profileId, show);
        if (existingShowId) recordSender("show", existingShowId);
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
      null,
      show.service ?? null,
      show.mediaType,
      show.tmdbId ?? null,
      // The sender chose the address (src/lib/posterUrl.ts).
      readPosterUrl(show.posterUrl),
    );
    const row = db.prepare("SELECT * FROM recommendations WHERE id = ?").get(recId) as
      RecommendationRow | undefined;
    if (row) logCreate("recommendation", recId, recommendationPayload(row));
    // After the recommendation's own create, so a device pulls the parent
    // first.
    recordSender("recommendation", recId);
    importedCount++;
  }
  return importedCount;
}
