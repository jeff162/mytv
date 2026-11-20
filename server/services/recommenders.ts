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
import { clearSyncTombstone } from "./syncTombstones";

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
    // Added again after a remove: the remove no longer stands.
    clearSyncTombstone({
      accountId: input.accountId,
      profileId: input.profileId,
      entityType: "recommender",
      entityId: result.row.id,
    });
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

export interface RecommenderEntry {
  contactId: string | null;
  name: string;
}

interface ChangeContext {
  accountId: string;
  profileId: string;
  requestMethod: string;
  requestUrl: string;
}

/** Removes a row and logs the delete for device sync. */
export function removeRecommender(context: ChangeContext, id: string): void {
  const result = db
    .prepare("DELETE FROM recommenders WHERE id = ? AND profileId = ?")
    .run(id, context.profileId);
  if (result.changes === 0) return;
  recordServerSyncOperation({
    accountId: context.accountId,
    profileId: context.profileId,
    entityType: "recommender",
    entityId: id,
    action: "delete",
    payload: { id, profileId: context.profileId },
    requestMethod: context.requestMethod,
    requestUrl: context.requestUrl,
  });
}

/**
 * Makes a parent's rows the people in [entries], as the "Recommended by"
 * field saves them: rows no longer listed are removed and new ones added,
 * each logged for device sync, and a row listed again is left alone. An
 * entry is resolved as `insertRecommender` resolves it, so a link to
 * someone who is not this profile's friend is kept as the name. Returns
 * the parent's rows.
 */
export function setRecommenders(
  context: ChangeContext,
  parentKind: RecommenderParentKind,
  parentId: string,
  entries: RecommenderEntry[],
): RecommenderRow[] {
  const wanted = new Map<string, RecommenderEntry>();
  for (const entry of entries) {
    const contact = entry.contactId
      ? (db
          .prepare("SELECT id, name FROM contacts WHERE id = ? AND profileId = ?")
          .get(entry.contactId, context.profileId) as { id: string; name: string } | undefined)
      : undefined;
    const name = (contact?.name ?? entry.name).trim();
    if (!name) continue;
    const contactId = contact?.id ?? null;
    wanted.set(recommenderId(parentKind, parentId, contactId, name), { contactId, name });
  }
  for (const row of recommendersOf(context.profileId, parentKind, parentId)) {
    if (!wanted.delete(row.id)) removeRecommender(context, row.id);
  }
  for (const entry of wanted.values()) {
    recordRecommender({ ...context, parentKind, parentId, ...entry });
  }
  return recommendersOf(context.profileId, parentKind, parentId);
}

/**
 * Links rows to the friend [contactId], or with null keeps each as the
 * name it shows, for "Link to a friend…", "Unlink from friend" and the list of
 * shows offered when a friend is added. A row's id says who it is, so each
 * changed row is removed and added again under its new id. Rows of other
 * profiles, and a friend who is not this profile's, are ignored. Returns
 * the new rows.
 */
export function relinkRecommenders(
  context: ChangeContext,
  ids: string[],
  contactId: string | null,
): RecommenderRow[] {
  const contact = contactId
    ? (db
        .prepare("SELECT id, name FROM contacts WHERE id = ? AND profileId = ?")
        .get(contactId, context.profileId) as { id: string; name: string } | undefined)
    : undefined;
  if (contactId && !contact) return [];
  const relinked: RecommenderRow[] = [];
  for (const id of ids) {
    const row = db
      .prepare(
        "SELECT id, profileId, parentKind, parentId, contactId, name, createdAt FROM recommenders WHERE id = ? AND profileId = ?",
      )
      .get(id, context.profileId) as RecommenderRow | undefined;
    if (!row) continue;
    const name = contact?.name ?? row.name;
    const newContactId = contact?.id ?? null;
    if (recommenderId(row.parentKind, row.parentId, newContactId, name) === row.id) continue;
    removeRecommender(context, row.id);
    const added = recordRecommender({
      ...context,
      parentKind: row.parentKind,
      parentId: row.parentId,
      contactId: newContactId,
      name,
    });
    if (added) relinked.push(added);
  }
  return relinked;
}
