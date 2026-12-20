/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// A profile's current rows, as the web app's list routes and a device's
// sync snapshot (`GET /api/sync/snapshot`) return them. One reader for
// both, so a device gets what the web shows; only the titles' details are
// left out of a snapshot, since they sync on their own (titleSync.ts).

import { db } from "../db";
import type { RecommendationRow, ShowRow, SourceRow } from "../db/types";
import { getSourceScopeId } from "../sourceScope";
import { RECOMMENDATION_SELECT, SHOW_SELECT, withoutTitleFields } from "../titles";
import { recommendationPayload } from "./recommendationDetails";

export function listShows(profileId: string | undefined): ShowRow[] {
  return db
    .prepare(`${SHOW_SELECT} WHERE shows.profileId = ? ORDER BY shows.updatedAt DESC`)
    .all(profileId) as ShowRow[];
}

/** A show row as a sync operation carries it: its flags as booleans. */
export function showSyncPayload(row: ShowRow): Record<string, unknown> {
  return {
    ...withoutTitleFields(row),
    isArchived: row.isArchived === 1,
    suggestToOthers: row.suggestToOthers === 1,
    watchingSpecials: row.watchingSpecials === 1,
  };
}

// The rows of each kind a device can hold a refused change to (ADR-022), by
// the log they belong to, as a snapshot carries them.
const SNAPSHOT_ROWS = {
  show: (logId: string) => listShows(logId).map(withoutTitleFields),
  source: (logId: string) => listSourceList(logId) as Record<string, unknown>[],
  recommendation: (logId: string) => listRecommendations(logId).map(withoutTitleFields),
  contact: (logId: string) => listContacts(logId) as Record<string, unknown>[],
};

/** One row as a snapshot carries it, or null when the server has none. */
export function snapshotRow(
  logId: string,
  entityType: string,
  id: string,
): Record<string, unknown> | null {
  if (!Object.hasOwn(SNAPSHOT_ROWS, entityType)) return null;
  const rows = SNAPSHOT_ROWS[entityType as keyof typeof SNAPSHOT_ROWS](logId);
  return rows.find((row) => row.id === id) ?? null;
}

/** The profile's sources: the household list while the profile uses it. */
export function listSources(profileId: string | undefined): unknown[] {
  return listSourceList(getSourceScopeId(profileId));
}

/** One source list: a profile's own, or HOUSEHOLD_SOURCE_SCOPE_ID's. */
export function listSourceList(scopeId: string): unknown[] {
  return db.prepare("SELECT * FROM sources WHERE profileId = ? ORDER BY name ASC").all(scopeId);
}

/** A source row as a sync operation carries it. */
export function sourceSyncPayload(row: SourceRow): Record<string, unknown> {
  return {
    ...row,
    isActive: row.isActive === 1,
  };
}

export function listRecommendations(profileId: string | undefined): Record<string, unknown>[] {
  const rows = db
    .prepare(
      `${RECOMMENDATION_SELECT} WHERE recommendations.profileId = ? ORDER BY recommendations.createdAt DESC`,
    )
    .all(profileId) as RecommendationRow[];
  return rows.map(recommendationPayload);
}

export function listContacts(profileId: string | undefined): unknown[] {
  return db.prepare("SELECT * FROM contacts WHERE profileId = ? ORDER BY name ASC").all(profileId);
}

export function listReceived(profileId: string | undefined): unknown[] {
  return db
    .prepare(
      "SELECT id, profileId, mediaType, tmdbId, contactId, receivedAt, friendProfileId, title FROM received_recommendations WHERE profileId = ? ORDER BY receivedAt",
    )
    .all(profileId);
}

export function listSent(profileId: string | undefined): unknown[] {
  return db
    .prepare(
      "SELECT id, profileId, friendProfileId, mediaType, tmdbId, title, sentAt FROM sent_recommendations WHERE profileId = ? ORDER BY sentAt",
    )
    .all(profileId);
}

/** The profile's recommender rows (src/lib/recommenders.ts). */
export function listRecommenders(profileId: string | undefined): unknown[] {
  return db
    .prepare(
      "SELECT id, profileId, parentKind, parentId, contactId, name, createdAt FROM recommenders WHERE profileId = ? ORDER BY createdAt, id",
    )
    .all(profileId);
}
