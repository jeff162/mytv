/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// Writing recommender rows ("this person recommended this show or
// recommendation"; src/lib/recommenders.ts). Rows are only added or
// removed, never edited: a friend's rename reaches them through the
// database's triggers (createRecommenderTriggers in
// database-migrations.ts), as their parent's and friend's deletes do.

import { db } from "../db";
import {
  recommenderId,
  type RecommenderParentKind,
  type RecommenderRow,
} from "../../src/lib/recommenders";
import { recordServerSyncOperation } from "./syncLog";

export interface InsertRecommenderInput {
  accountId: string;
  profileId: string;
  parentKind: RecommenderParentKind;
  parentId: string;
  contactId: string | null;
  name: string;
  createdAt?: number;
  /** The id a device sent; derived from the row when absent. */
  id?: string;
}

/**
 * Adds a row unless one with its id is there. A row linked to a friend of
 * this profile takes the friend's current name; a link to anyone else is
 * dropped and the name kept, as deleting the friend would leave it. The
 * caller checks the parent exists. Returns the row, with whether it was
 * added, or null when it has no name.
 */
export function insertRecommender(
  input: InsertRecommenderInput,
): { row: RecommenderRow; inserted: boolean } | null {
  const contact = input.contactId
    ? (db
        .prepare("SELECT id, name FROM contacts WHERE id = ? AND profileId = ?")
        .get(input.contactId, input.profileId) as { id: string; name: string } | undefined)
    : undefined;
  const name = (contact?.name ?? input.name).trim();
  if (!name) return null;
  const contactId = contact?.id ?? null;
  const row: RecommenderRow = {
    id: input.id ?? recommenderId(input.parentKind, input.parentId, contactId, name),
    profileId: input.profileId,
    parentKind: input.parentKind,
    parentId: input.parentId,
    contactId,
    name,
    createdAt: input.createdAt ?? Date.now(),
  };
  const result = db
    .prepare(
      `INSERT OR IGNORE INTO recommenders (id, userId, profileId, parentKind, parentId, contactId, name, createdAt)
       VALUES (?, ?, ?, ?, ?, ?, ?, ?)`,
    )
    .run(
      row.id,
      input.accountId,
      row.profileId,
      row.parentKind,
      row.parentId,
      row.contactId,
      row.name,
      row.createdAt,
    );
  return { row, inserted: result.changes > 0 };
}

export interface RecordRecommenderInput extends Omit<InsertRecommenderInput, "id"> {
  requestMethod: string;
  requestUrl: string;
}

/** Adds a row and logs it for device sync when it is new. */
export function recordRecommender(input: RecordRecommenderInput): RecommenderRow | null {
  const result = insertRecommender(input);
  if (result?.inserted) {
    recordServerSyncOperation({
      accountId: input.accountId,
      profileId: input.profileId,
      entityType: "recommender",
      entityId: result.row.id,
      action: "create",
      payload: { ...result.row },
      createdAt: result.row.createdAt,
      requestMethod: input.requestMethod,
      requestUrl: input.requestUrl,
    });
  }
  return result?.row ?? null;
}

/** A parent's rows, oldest first. */
export function recommendersOf(
  profileId: string,
  parentKind: RecommenderParentKind,
  parentId: string,
): RecommenderRow[] {
  return db
    .prepare(
      `SELECT id, profileId, parentKind, parentId, contactId, name, createdAt FROM recommenders
       WHERE profileId = ? AND parentKind = ? AND parentId = ? ORDER BY createdAt, id`,
    )
    .all(profileId, parentKind, parentId) as RecommenderRow[];
}
