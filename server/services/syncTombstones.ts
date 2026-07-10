/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import { db } from "../db";

export interface SyncTombstone {
  accountId: string;
  profileId: string;
  entityType: string;
  entityId: string;
  deletedAt: string;
  operationId: string | null;
}

export interface RecordSyncTombstoneInput {
  accountId: string;
  profileId: string;
  entityType: string;
  entityId: string;
  deletedAt: string;
  operationId?: string | null;
}

export function recordSyncTombstone(input: RecordSyncTombstoneInput): void {
  db.prepare(
    `
    INSERT INTO sync_tombstones (
      accountId,
      profileId,
      entityType,
      entityId,
      deletedAt,
      operationId
    )
    VALUES (?, ?, ?, ?, ?, ?)
    ON CONFLICT(accountId, profileId, entityType, entityId)
    DO UPDATE SET
      deletedAt = excluded.deletedAt,
      operationId = excluded.operationId
    WHERE excluded.deletedAt >= sync_tombstones.deletedAt
  `,
  ).run(
    input.accountId,
    input.profileId,
    normalizeEntityType(input.entityType),
    input.entityId,
    input.deletedAt,
    input.operationId ?? null,
  );
}

export function clearSyncTombstone(input: {
  accountId: string;
  profileId: string;
  entityType: string;
  entityId: string;
}): void {
  db.prepare(
    `
    DELETE FROM sync_tombstones
    WHERE accountId = ?
      AND profileId = ?
      AND entityType = ?
      AND entityId = ?
  `,
  ).run(
    input.accountId,
    input.profileId,
    normalizeEntityType(input.entityType),
    input.entityId,
  );
}

export function getSyncTombstone(input: {
  accountId: string;
  profileId: string;
  entityType: string;
  entityId: string;
}): SyncTombstone | null {
  const row = db
    .prepare(
      `
      SELECT *
      FROM sync_tombstones
      WHERE accountId = ?
        AND profileId = ?
        AND entityType = ?
        AND entityId = ?
    `,
    )
    .get(
      input.accountId,
      input.profileId,
      normalizeEntityType(input.entityType),
      input.entityId,
    ) as SyncTombstone | undefined;
  return row ?? null;
}

export function isStaleAgainstTombstone(input: {
  accountId: string;
  profileId: string;
  entityType: string;
  entityId: string;
  incomingAt: string;
}): boolean {
  const tombstone = getSyncTombstone(input);
  if (!tombstone) return false;

  const deletedAt = Date.parse(tombstone.deletedAt);
  const incomingAt = Date.parse(input.incomingAt);
  if (Number.isNaN(deletedAt) || Number.isNaN(incomingAt)) {
    return input.incomingAt <= tombstone.deletedAt;
  }

  return incomingAt <= deletedAt;
}

export function normalizeEntityType(entityType: string): string {
  const lowered = entityType.toLowerCase();
  if (lowered.endsWith("s")) return lowered.slice(0, -1);
  return lowered;
}
