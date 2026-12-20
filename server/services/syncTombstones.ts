/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import { db } from "../db";

export interface SyncTombstone {
  profileId: string;
  entityType: string;
  entityId: string;
  deletedAt: number;
  operationId: string | null;
  /**
   * The copy of the same title this row was combined into, when that is why
   * it went (services/titleCopies.ts).
   */
  mergedInto: string | null;
}

export interface RecordSyncTombstoneInput {
  profileId: string;
  entityType: string;
  entityId: string;
  deletedAt: number;
  operationId?: string | null;
  mergedInto?: string | null;
}

export function recordSyncTombstone(input: RecordSyncTombstoneInput): void {
  db.prepare(
    `
    INSERT INTO sync_tombstones (
      profileId,
      entityType,
      entityId,
      deletedAt,
      operationId,
      mergedInto
    )
    VALUES (?, ?, ?, ?, ?, ?)
    ON CONFLICT(profileId, entityType, entityId)
    DO UPDATE SET
      deletedAt = excluded.deletedAt,
      operationId = excluded.operationId,
      mergedInto = excluded.mergedInto
    WHERE excluded.deletedAt >= sync_tombstones.deletedAt
  `,
  ).run(
    input.profileId,
    normalizeEntityType(input.entityType),
    input.entityId,
    input.deletedAt,
    input.operationId ?? null,
    input.mergedInto ?? null,
  );
}

export function clearSyncTombstone(input: {
  profileId: string;
  entityType: string;
  entityId: string;
}): void {
  db.prepare(
    `
    DELETE FROM sync_tombstones
    WHERE profileId = ?
      AND entityType = ?
      AND entityId = ?
  `,
  ).run(input.profileId, normalizeEntityType(input.entityType), input.entityId);
}

export function getSyncTombstone(input: {
  profileId: string;
  entityType: string;
  entityId: string;
}): SyncTombstone | null {
  const row = db
    .prepare(
      `
      SELECT *
      FROM sync_tombstones
      WHERE profileId = ?
        AND entityType = ?
        AND entityId = ?
    `,
    )
    .get(input.profileId, normalizeEntityType(input.entityType), input.entityId) as
    SyncTombstone | undefined;
  return row ?? null;
}

export function isStaleAgainstTombstone(input: {
  profileId: string;
  entityType: string;
  entityId: string;
  incomingAt: number;
}): boolean {
  const tombstone = getSyncTombstone(input);
  if (!tombstone) return false;

  return input.incomingAt <= tombstone.deletedAt;
}

export function normalizeEntityType(entityType: string): string {
  const lowered = entityType.toLowerCase();
  if (lowered.endsWith("s")) return lowered.slice(0, -1);
  return lowered;
}
