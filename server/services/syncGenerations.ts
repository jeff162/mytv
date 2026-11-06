/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// Sync generations: a restore or wipe on the server (Replace import,
// Delete All My Data) changes rows directly instead of through sync
// operations, so devices cannot catch up by pulling. Instead it raises
// the generation of what it replaced:
//
//   - a profile's data (its shows, recommendations, friends and its own
//     source list), keyed by the profile id;
//   - the household source list, keyed by HOUSEHOLD_SOURCE_SCOPE_ID.
//
// Devices send the generations they last synced against. A device whose
// number differs has its queued changes for that scope refused, and asks
// its user whether to reload from the server or keep its copy apart.
//
// Generations only go up. They live in their own table, which no backup
// carries, so restoring a backup cannot bring an old number back. A
// database file restored from an older copy can, which is why devices
// treat any difference as a reset. A scope with no row is generation 0.

import { db } from "../db";
import { HOUSEHOLD_SOURCE_SCOPE_ID, isHouseholdMode } from "../sourceScope";

export interface SyncGenerations {
  profile: number;
  householdSources: number;
}

export function getSyncGeneration(accountId: string, scopeId: string): number {
  const row = db
    .prepare("SELECT generation FROM sync_generations WHERE accountId = ? AND scopeId = ?")
    .get(accountId, scopeId) as { generation: number } | undefined;
  return row?.generation ?? 0;
}

export function getSyncGenerations(accountId: string, profileId: string): SyncGenerations {
  return {
    profile: getSyncGeneration(accountId, profileId),
    householdSources: getSyncGeneration(accountId, HOUSEHOLD_SOURCE_SCOPE_ID),
  };
}

/** Call inside the transaction that replaces the scope's rows. */
export function raiseSyncGeneration(accountId: string, scopeId: string): void {
  db.prepare(
    `
    INSERT INTO sync_generations (accountId, scopeId, generation, updatedAt)
    VALUES (?, ?, 1, ?)
    ON CONFLICT(accountId, scopeId) DO UPDATE SET
      generation = sync_generations.generation + 1,
      updatedAt = excluded.updatedAt
  `,
  ).run(accountId, scopeId, Date.now());
}

/**
 * The generation a pushed operation is checked against: a source change
 * belongs to the household list while the account shares one, and to the
 * profile otherwise; everything else belongs to the profile.
 */
export function generationScopeForOperation(
  accountId: string,
  entityType: string,
): keyof SyncGenerations {
  return entityType === "source" && isHouseholdMode(accountId) ? "householdSources" : "profile";
}
