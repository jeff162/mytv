/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// Newest edit wins, field by field, for the user-edited fields of shows,
// recommendations, friends and a profile's own name and picture that no
// version decides. Devices send only
// the fields an edit changed, with the edit's time; an incoming field is
// applied only if its edit is at least as new as that field's last edit.
// Judging the whole row by its latest change instead let a Watched click on
// one device drop a rating made earlier on another, though the two touch
// different fields.
//
// Every path that edits these fields records its times here: sync push
// (syncApplier.ts), the web's edit routes, and backup Merge. A web edit made
// live is the newest and applies whole; one the web queued offline names its
// edit time (requestEditTime) and is judged field by field like a device's.
// A field with no recorded time takes any edit, which only matters for a
// path that forgot to record. TMDB refreshes do not record: that data is a
// cache, and the newest refresh wins.
//
// The times live in their own table rather than on the rows, so backups,
// which export rows whole, do not carry them.

import type { Request } from "express";
import { db } from "../db";
import { EDITED_AT_HEADER } from "../../src/lib/replayHeaders";

// A profile's own fields are recorded under the profile, with the profile's
// id as the entity.
export type FieldEditEntity = "show" | "recommendation" | "contact" | "profile";

export function fieldEditTimes(
  profileId: string,
  entityType: FieldEditEntity,
  entityId: string,
): Map<string, number> {
  const rows = db
    .prepare(
      "SELECT field, editedAt FROM sync_field_edits WHERE profileId = ? AND entityType = ? AND entityId = ?",
    )
    .all(profileId, entityType, entityId) as Array<{ field: string; editedAt: number }>;
  return new Map(rows.map((row) => [row.field, row.editedAt]));
}

/** Records that [fields] were edited at [editedAt]; a later time stays. */
export function recordFieldEdits(
  profileId: string,
  entityType: FieldEditEntity,
  entityId: string,
  fields: Iterable<string>,
  editedAt: number,
): void {
  const upsert = db.prepare(`
    INSERT INTO sync_field_edits (profileId, entityType, entityId, field, editedAt)
    VALUES (?, ?, ?, ?, ?)
    ON CONFLICT(profileId, entityType, entityId, field) DO UPDATE SET
      editedAt = MAX(sync_field_edits.editedAt, excluded.editedAt)
  `);
  for (const field of fields) upsert.run(profileId, entityType, entityId, field, editedAt);
}

/**
 * When a web edit was made: the time a replayed offline request names, never
 * later than now, or now for a live one. `replayed` says which, since only a
 * replayed edit can lose to a newer one.
 */
export function requestEditTime(req: Request): { editedAt: number; replayed: boolean } {
  const now = Date.now();
  const named = Number(req.get(EDITED_AT_HEADER));
  if (!Number.isSafeInteger(named) || named <= 0) return { editedAt: now, replayed: false };
  return { editedAt: Math.min(named, now), replayed: true };
}

/**
 * The fields of [updates] whose edit at [editedAt] is at least as new as
 * their last recorded edit. [decidedElsewhere] are kept whatever their
 * time, because another rule decides them (a progress version).
 */
export function newerFields(
  updates: Record<string, unknown>,
  times: Map<string, number>,
  editedAt: number,
  decidedElsewhere: ReadonlySet<string> = new Set(),
): Record<string, unknown> {
  return Object.fromEntries(
    Object.entries(updates).filter(
      ([field]) => decidedElsewhere.has(field) || editedAt >= (times.get(field) ?? 0),
    ),
  );
}

/**
 * The fields of [updates] that [kept] left out: they lost to a newer edit
 * made elsewhere, and the device is told so it can tell its user.
 */
export function lostFields(
  updates: Record<string, unknown>,
  kept: Record<string, unknown>,
): string[] {
  return Object.keys(updates).filter((field) => !Object.hasOwn(kept, field));
}

/**
 * The user-edited fields an update writes: its keys that are [columns],
 * leaving out the progress version, which the server sets and versions.
 */
export function editedFields(
  updates: Record<string, unknown>,
  columns: ReadonlySet<string>,
): string[] {
  return Object.keys(updates).filter((key) => columns.has(key) && key !== "progressVersion");
}

/** Forgets a row's times, for a row created again under a deleted id. */
export function clearFieldEdits(
  profileId: string,
  entityType: FieldEditEntity,
  entityId: string,
): void {
  db.prepare(
    "DELETE FROM sync_field_edits WHERE profileId = ? AND entityType = ? AND entityId = ?",
  ).run(profileId, entityType, entityId);
}

/** Removes the profile's times for rows that no longer exist. */
export function pruneFieldEdits(profileId: string): void {
  db.prepare(
    `
    DELETE FROM sync_field_edits
    WHERE profileId = ?
      AND NOT (
        (entityType = 'show' AND entityId IN (SELECT id FROM shows WHERE profileId = ?))
        OR (entityType = 'recommendation'
            AND entityId IN (SELECT id FROM recommendations WHERE profileId = ?))
        OR (entityType = 'contact' AND entityId IN (SELECT id FROM contacts WHERE profileId = ?))
        OR (entityType = 'profile' AND entityId = profileId)
      )
  `,
  ).run(profileId, profileId, profileId, profileId);
}
